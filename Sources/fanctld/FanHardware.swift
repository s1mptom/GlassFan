import Foundation
import FanKit

/// What holding a fan needs of the SMC. A protocol only so that the tests can stand in
/// for machines that are not here: one that takes a write late, one that refuses it.
protocol FanSMC: AnyObject {
    func read(_ key: String) -> (value: Double, type: String)?
    func write(_ key: String, value: Double) throws
    @discardableResult func writeAndVerify(_ key: String, value: Double) -> Bool
}

extension SMCDevice: FanSMC {}

/// The fans this Mac actually has, and the only place that writes to them.
///
/// Ownership is what this daemon took, and it is kept by what the SMC reads back:
/// the manual-mode key after asking for it, and each target after writing it (see
/// `setTarget`). A fan whose writes the SMC keeps discarding is no longer counted as
/// held. The mode key alone is not a "forced" flag - the system writes its own values
/// into it (3 was observed while the fans were idle and stopped) - so a fan is never
/// taken or released on its say-so; we only ever release what we ourselves asked for.
final class FanHardware {
    struct Fan {
        let index: Int
        let limits: FanLimits
    }

    private let smc: FanSMC
    private let now: () -> Date
    private(set) var fans: [Fan] = []
    /// Fans this daemon has taken control of.
    private var owned: Set<Int> = []
    /// Fans it has asked for since they were last released, whether or not it got them.
    /// Handing back goes by this one: a fan it gave up on, or asked for a moment ago,
    /// can be in manual mode just as an owned one is.
    private var wanted: Set<Int> = []
    /// The control loop, the watchdog and the signal handler come here on queues of
    /// their own. Recursive, because releasing them all releases each.
    private let lock = NSRecursiveLock()
    /// Set on the way out, after which no fan is taken again.
    private var closed = false
    /// Ticks since forced mode was last re-asserted, per fan.
    private var sinceAssert: [Int: Int] = [:]
    private let reassertEvery = 10

    init(smc: FanSMC, now: @escaping () -> Date = Date.init) {
        self.smc = smc
        self.now = now
        discover()
    }

    private func discover() {
        guard let count = smc.read("FNum")?.value else { return }
        fans = (0..<Int(count)).compactMap { index in
            guard let minRPM = smc.read("F\(index)Mn")?.value,
                  let maxRPM = smc.read("F\(index)Mx")?.value,
                  maxRPM > minRPM else { return nil }
            return Fan(index: index, limits: FanLimits(minRPM: minRPM, maxRPM: maxRPM))
        }
    }

    func actualRPM(_ index: Int) -> Double? { smc.read("F\(index)Ac")?.value }
    func targetRPM(_ index: Int) -> Double? { smc.read("F\(index)Tg")?.value }

    /// Whether this daemon is holding the fan. Not a reading of the SMC mode key.
    func isOwned(_ index: Int) -> Bool { lock.withLock { owned.contains(index) } }

    /// Raw mode byte, for diagnostics only.
    func rawMode(_ index: Int) -> Double? { smc.read("F\(index)Md")?.value }

    /// Holds a fan at `rpm`. Forced mode is re-asserted periodically because sleep and
    /// wake can hand control back to the system behind our back.
    ///
    /// The target is read back afterwards, because a write returning `SMC_OK` does not
    /// mean the SMC kept it. Measured on an M3 Pro: with both fans set to a fixed
    /// maximum, `F0Md` sat at 3 and `F0Tg` at 0 while this wrote 1 and 5349 into them
    /// every second, every write succeeding and the fans stopped. Without the read
    /// back, the daemon reported that it was holding both fans and the interface said
    /// "fixed, 5349 rpm" over a machine whose fans were not turning - the one thing
    /// this code is otherwise careful never to do.
    func setTarget(_ index: Int, rpm: Double) throws {
        lock.lock()
        defer { lock.unlock() }
        guard !closed else { return }
        wanted.insert(index)
        let ticks = sinceAssert[index] ?? reassertEvery
        if !owned.contains(index) || ticks >= reassertEvery {
            guard try takeManualMode(index) else {
                // The target goes in right behind the mode. Neither a refusal nor what
                // it reads back means anything yet; a later tick is the judge of both.
                try? smc.write("F\(index)Tg", value: rpm)
                lastAsked[index] = rpm
                sinceAssert[index] = nil
                owned.insert(index)
                return
            }
            lateModes[index] = nil
            unlockDeadline = nil
            sinceAssert[index] = 0
        } else {
            sinceAssert[index] = ticks + 1
        }
        // What the key holds before this write is the verdict on the last one: an M1
        // takes a target on its next pass, so straight after a write it still reads
        // the one before. See `TargetReadBack`.
        let before = targetRPM(index)
        try smc.write("F\(index)Tg", value: rpm)

        // A single mismatch is not a verdict: the system writes into these keys too,
        // and one tick can land between our write and its own. Three in a row is the
        // SMC keeping its own value, not a race.
        let read = targetRPM(index)
        let kept = read ?? .nan
        let taken = TargetReadBack.took(asked: rpm, readAfter: read, readBefore: before,
                                        lastAsked: lastAsked[index])
        lastAsked[index] = rpm
        guard !taken else {
            ignoredWrites[index] = 0
            owned.insert(index)
            return
        }
        let misses = (ignoredWrites[index] ?? 0) + 1
        ignoredWrites[index] = misses
        guard misses >= Self.ignoredBeforeGivingUp else {
            owned.insert(index)
            return
        }
        // Not held, but still wanted: manual mode may well be on, and has to be handed
        // back. What was asked stays known too, or a target taken a pass late could
        // never be told from an ignored one again.
        owned.remove(index)
        sinceAssert[index] = nil
        throw SMCDevice.Failure.ignored(key: "F\(index)Tg", asked: rpm, kept: kept)
    }

    // MARK: Getting past the thermal manager

    /// Asks for manual control of a fan, unlocking it first if the firmware refuses.
    ///
    /// On an M1 the plain write is the whole story. From the M3 on, thermalmonitord
    /// holds the fans in mode 3 and the SMC answers a manual-mode write with status
    /// 0x82. Raising `Ftst` asks the thermal manager to stand down, and after some
    /// seconds it does - measured here at 7.6 and 12.6 seconds on two runs, against
    /// the 3 the research describes.
    ///
    /// One attempt per tick, not a tight retry loop. The retries are not what wins:
    /// nothing is being battered into submission, we are waiting for a daemon to let
    /// go and polling to notice when it has. A hundred and twenty writes a second
    /// achieve exactly what thirteen a second apart do, and the control loop has a
    /// watchdog that would fire long before a blocking retry finished.
    ///
    /// False when the mode was written and does not show yet, which on an M1 is every
    /// first time: it takes the mode on its next pass, as it does a target.
    private func takeManualMode(_ index: Int) throws -> Bool {
        // The key, not the call. A write to F<n>Md that returns 0x82 has not
        // necessarily failed to do anything: the SMC refuses the write when the mode
        // is already 1, so re-asserting a mode we are holding came back as a refusal
        // and the daemon concluded it had never got control. It then never wrote a
        // target, and two fans it *was* holding sat at zero while the interface said
        // it was still taking them. Same lesson as the target, one key along: believe
        // what the controller reads back, not what the call returned.
        if manualModeHeld(index) { return true }

        let failure: SMCDevice.Failure
        do {
            try smc.write("F\(index)Md", value: 1)
            failure = .ignored(key: "F\(index)Md", asked: 1, kept: rawMode(index) ?? .nan)
        } catch let error as SMCDevice.Failure {
            guard case .rejected(_, 0x82) = error else { throw error }
            failure = error
        }
        if manualModeHeld(index) { return true }
        // Late is not refused. Reading it as a refusal raised `Ftst` on machines that
        // never needed it. Counted per fan, or the second fan would find the first
        // one's mark in the very same tick. Without the key there is nothing to do but
        // wait, and a mode gets the three ticks a target gets.
        if case .ignored = failure {
            let late = (lateModes[index] ?? 0) + 1
            lateModes[index] = late
            if late < (hasTestKey ? 2 : Self.ignoredBeforeGivingUp) { return false }
        }

        // Really refused. Is there a key that asks the thermal manager to let go, and
        // has it not already been tried in vain?
        owned.remove(index)
        guard hasTestKey, !unlockTimedOut else {
            // The key was left up for this fan alone, if the other one timed out.
            if owned.isEmpty { releaseTestKey() }
            throw failure
        }
        let deadline = unlockDeadline ?? now().addingTimeInterval(Self.unlockTimeout)
        if unlockDeadline == nil {
            try? smc.write("Ftst", value: 1)
            raisedTestKey = true
            unlockDeadline = deadline
        }
        try? smc.write("F\(index)Md", value: 1)
        if manualModeHeld(index) { return true }

        if now() > deadline {
            // It is not coming. Put the machine's own management back rather than
            // leaving it switched off while we wait for something that will not happen,
            // and do not start over on the next tick. Unless the other fan is held:
            // then the key is up for that one.
            Log.error("the thermal manager did not let go in \(Int(Self.unlockTimeout))s - not asking again until a fan is released")
            unlockTimedOut = true
            unlockDeadline = nil
            if owned.isEmpty { releaseTestKey() }
        }
        throw failure
    }

    /// Manual mode, as the controller has it rather than as we asked for it.
    private func manualModeHeld(_ index: Int) -> Bool { rawMode(index) == 1 }

    /// Ticks a fan's manual mode has been written and not seen since, per fan.
    private var lateModes: [Int: Int] = [:]

    /// How long to wait for the thermal manager after `Ftst` goes up. Generous against
    /// the 13 seconds measured, because the cost of waiting is a fan that has not sped
    /// up yet and the cost of giving up early is a feature that works on a fast day.
    private static let unlockTimeout: TimeInterval = 45
    private var unlockDeadline: Date?
    /// The deadline passed with nothing to show for it. Cleared when a fan goes to
    /// System and on a wake, and not on every tick: that would be the endless wait again.
    private var unlockTimedOut = false
    /// Waiting for the thermal manager to let go. What separates "cannot" from
    /// "not yet", and the interface needs the difference more than the log does.
    var isAcquiring: Bool { lock.withLock { unlockDeadline != nil } }
    /// Whether this Mac has the key at all. An M1 Max does not and does not need it;
    /// some M3s reportedly do not either, and there a refusal is final.
    private lazy var hasTestKey = smc.read("Ftst") != nil

    /// Whether the key standing raised is ours.
    private var raisedTestKey = false

    /// Hands the machine's own thermal management back - ours, and only ours.
    ///
    /// Called on every path that stops holding a fan, because `Ftst` left raised is
    /// the Mac's automatic cooling left switched off, which is a far worse thing to
    /// leave behind than a fan stuck at one speed.
    ///
    /// Only if we raised it, though. This used to run on every tick a fan was not held,
    /// and a daemon sitting in System mode was therefore clearing the key once a second -
    /// including a key raised by something else entirely, which is how it stopped a
    /// diagnostic running beside it from ever taking a fan. Clearing what another
    /// process is relying on is not this one's business; clearing what is left over
    /// from a dead one is, and that is `clearForeignForcedState` at startup.
    func releaseTestKey() {
        unlockDeadline = nil
        guard hasTestKey, raisedTestKey else { return }
        raisedTestKey = false
        // Whatever it reads: raised a moment ago, it may still show the old 0.
        if !smc.writeAndVerify("Ftst", value: 0) {
            Log.error("Ftst is still raised: the Mac's own thermal management is off")
        }
    }

    /// Drops the key whoever raised it. Startup only: at that point anything raised is
    /// either a previous run of this daemon that was killed, or a tool long gone, and
    /// in both cases the machine is cooling itself by nobody's rules.
    func clearAnyTestKey() {
        raisedTestKey = false
        unlockDeadline = nil
        guard hasTestKey, (smc.read("Ftst")?.value ?? 0) != 0 else { return }
        if !smc.writeAndVerify("Ftst", value: 0) {
            Log.error("Ftst is still raised: the Mac's own thermal management is off")
        }
    }

    private static let ignoredBeforeGivingUp = 3
    /// The last target written to each fan, for judging whether it was taken.
    private var lastAsked: [Int: Double] = [:]
    /// Consecutive writes the SMC accepted and discarded, per fan.
    private var ignoredWrites: [Int: Int] = [:]

    /// Gives a fan back to the system, but only one we actually asked for.
    ///
    /// The test key goes down with the last fan that wants it. Not with the last one
    /// held: this runs on every tick for a fan on System, and going by `owned` it
    /// lowered the key each second under the other fan, which was still waiting for
    /// the thermal manager to let go and so never got there.
    func release(_ index: Int) throws {
        lock.lock()
        defer { lock.unlock() }
        guard wanted.contains(index) else { return }
        defer { if wanted.isEmpty { releaseTestKey() } }
        owned.remove(index)
        sinceAssert[index] = nil
        lastAsked[index] = nil
        ignoredWrites[index] = nil
        unlockTimedOut = false
        let pending = lateModes.removeValue(forKey: index) != nil
        // A mode that cannot be read counts as held: struck off unchecked, the fan would
        // stay at its last target, a stop included, with nobody looking after it.
        guard (rawMode(index) ?? 1) == 1 else {
            // Nothing to check a write against. It is still made: a mode asked for a
            // moment ago may be about to land, and this lands after it. In case it
            // does not, the fan stays on the list for one more look on the next tick.
            try? smc.write("F\(index)Md", value: 0)
            if !pending { wanted.remove(index) }
            return
        }
        // Verified, because handing a fan back is the half of this that must not fail
        // quietly. The mode key can take a moment to settle, and the system writes into
        // it too, so a single write and an immediate read disagree often enough to
        // matter. The fan is struck off either way, or a key that will not budge would
        // hold up every tick from here on.
        wanted.remove(index)
        guard smc.writeAndVerify("F\(index)Md", value: 0) else {
            throw SMCDevice.Failure.ignored(key: "F\(index)Md", asked: 0,
                                            kept: rawMode(index) ?? .nan)
        }
    }

    /// Clears any forced state left behind by whoever ran before us - a previous run of
    /// this daemon, or another fan utility - so the daemon always starts from auto.
    /// Done once at startup and logged, never as part of the control loop.
    func clearForeignForcedState() -> [Int: Double] {
        // Including the test key, which a previous run that was killed rather than
        // asked to stop would have left raised - and with it the Mac's automatic
        // cooling switched off until something turned it back on.
        clearAnyTestKey()
        var found: [Int: Double] = [:]
        for fan in fans {
            guard let mode = rawMode(fan.index), mode != 0 else { continue }
            found[fan.index] = mode
            try? smc.write("F\(fan.index)Md", value: 0)
        }
        owned.removeAll()
        sinceAssert.removeAll()
        return found
    }

    @discardableResult
    func releaseAll() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var allReleased = true
        for index in wanted {
            do { try release(index) } catch { allReleased = false }
        }
        // Last, and unconditionally: whether or not every fan went back cleanly, the
        // machine's own thermal management must not be left switched off.
        releaseTestKey()
        return allReleased
    }

    /// Hands everything back for good. For the way out only: the control loop is still
    /// running then, and without this its next tick took the fans again just before the
    /// process ended, with nobody left to release them.
    func close() {
        lock.lock()
        defer { lock.unlock() }
        closed = true
        releaseAll()
    }
}
