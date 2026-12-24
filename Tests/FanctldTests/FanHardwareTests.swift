import Foundation
import Testing
@testable import fanctld

/// An SMC with two fans, behaving the way the measured machines do, on a clock
/// that only moves when it is told to.
private final class FakeSMC: FanSMC {
    enum Habit {
        /// An M1 takes a write on its next pass: a read straight after shows the old value.
        case late
        /// An M3 refuses manual mode until `Ftst` has been up for this long without a
        /// break, and takes the fans back when it goes down.
        case guarded(letsGoAfter: Double)
    }

    var habit: Habit
    /// Late, and by how much.
    var lag = 0.1
    /// Late, and a write of the value already showing is dropped instead of queued.
    var dropsUnchanged = false
    /// Late, and no target is taken before this.
    var ignoresTargetsUntil = 0.0
    /// Nothing is answered before this.
    var silentUntil = 0.0

    var time = 0.0
    private var values: [String: Double]
    private var queue: [(due: Double, key: String, value: Double)] = []
    private var testKeyUpSince: Double?
    private(set) var testKeyRaised = 0

    init(_ habit: Habit, testKey: Bool) {
        self.habit = habit
        values = ["FNum": 2]
        for fan in 0..<2 {
            values["F\(fan)Mn"] = 1499
            values["F\(fan)Mx"] = 5348
            values["F\(fan)Md"] = 0
            values["F\(fan)Tg"] = 0
        }
        if testKey { values["Ftst"] = 0 }
        if case .guarded = habit {
            values["Ftst"] = 0
            for fan in 0..<2 { values["F\(fan)Md"] = 3 }
        }
    }

    subscript(key: String) -> Double? { read(key)?.value }

    /// What a sleep does: the firmware has the fans again, and starts over with `Ftst`.
    func takeBack(letsGoAfter: Double) {
        habit = .guarded(letsGoAfter: letsGoAfter)
        for fan in 0..<2 { values["F\(fan)Md"] = 3 }
        if values["Ftst"] == 1 { testKeyUpSince = time }
    }

    func read(_ key: String) -> (value: Double, type: String)? {
        guard time >= silentUntil else { return nil }
        for write in queue where write.due <= time { values[write.key] = write.value }
        queue.removeAll { $0.due <= time }
        return values[key].map { ($0, "flt ") }
    }

    func write(_ key: String, value: Double) throws {
        guard let current = self[key] else { throw SMCDevice.Failure.unwritable(key) }
        switch habit {
        case .late:
            if key == "Ftst", value == 1 { testKeyRaised += 1 }
            if key.hasSuffix("Tg"), time < ignoresTargetsUntil { return }
            if dropsUnchanged, current == value { return }
            queue.append((time + lag, key, value))
        case .guarded(let needed):
            if key == "Ftst" {
                if value == 1, current == 0 { testKeyUpSince = time; testKeyRaised += 1 }
                if value == 0 {
                    testKeyUpSince = nil
                    for fan in 0..<2 { values["F\(fan)Md"] = 3 }
                }
            } else if testKeyUpSince.map({ time - $0 < needed }) ?? true {
                throw SMCDevice.Failure.rejected(key: key, status: 0x82)
            }
            values[key] = value
        }
    }

    func writeAndVerify(_ key: String, value: Double) -> Bool {
        for _ in 0..<20 {
            try? write(key, value: value)
            if self[key] == value { return true }
            time += 0.1
        }
        return false
    }
}

/// `FanHardware` on one of those, driven the way the control loop drives it.
private final class Machine {
    let smc: FakeSMC
    let hardware: FanHardware
    var interval = 1.0

    init(_ habit: FakeSMC.Habit, testKey: Bool = false) {
        let smc = FakeSMC(habit, testKey: testKey)
        self.smc = smc
        hardware = FanHardware(smc: smc, now: { Date(timeIntervalSinceReferenceDate: smc.time) })
    }

    /// One turn of the loop: a target for a fan that is driven, a release for one on
    /// System. Returns the fans whose turn failed.
    @discardableResult
    func tick(_ targets: Double?...) -> [Int] {
        defer { smc.time += interval }
        return targets.indices.filter { fan in
            do {
                if let target = targets[fan] {
                    try hardware.setTarget(fan, rpm: target)
                } else {
                    try hardware.release(fan)
                }
                return false
            } catch {
                return true
            }
        }
    }

    /// Nobody holds anything: no fan in manual mode, and the machine cooling itself.
    var isHandedBack: Bool {
        hardware.fans.allSatisfy { smc["F\($0.index)Md"] != 1 } && (smc["Ftst"] ?? 0) == 0
    }
}

/// Taking fans and handing them back, against machines that are not here. Whatever
/// happened on the way, a fan nobody wants any more must not be left in manual mode,
/// nor `Ftst` left raised.
@Suite("Fan hardware")
struct FanHardwareTests {
    @Test("a mode that lands a pass late is not a refusal", arguments: [false, true])
    func lateMode(testKey: Bool) {
        let mac = Machine(.late, testKey: testKey)
        for _ in 0..<30 {
            #expect(mac.tick(2000, 2100).isEmpty)
            #expect(!mac.hardware.isAcquiring)
        }
        #expect(mac.smc["F0Md"] == 1 && mac.smc["F0Tg"] == 2000)
        #expect(mac.smc["F1Md"] == 1 && mac.smc["F1Tg"] == 2100)
        #expect(mac.smc.testKeyRaised == 0)
    }

    @Test("nor is one that takes two passes, with no key to raise about it")
    func slowMode() {
        let mac = Machine(.late)
        mac.smc.lag = 1.5
        for _ in 0..<10 { #expect(mac.tick(2000, 2000).isEmpty) }
        #expect(mac.smc["F0Md"] == 1 && mac.smc["F0Tg"] == 2000)
    }

    @Test("System chosen before the mode has landed", arguments: [false, true])
    func systemInTheFirstSecond(dropsUnchanged: Bool) {
        let mac = Machine(.late)
        mac.smc.dropsUnchanged = dropsUnchanged
        mac.tick(2000, 2000)
        mac.smc.time = 0.05
        mac.tick(nil, nil)
        mac.tick(nil, nil)
        mac.smc.time += 1
        #expect(mac.isHandedBack)
    }

    @Test("leaving before the mode has landed, and the tick that comes after")
    func quitInTheFirstSecond() {
        let mac = Machine(.late)
        mac.tick(2000, 2000)
        mac.smc.time = 0.05
        mac.hardware.close()
        mac.tick(2000, 2000)
        #expect(mac.isHandedBack)
        #expect(!mac.hardware.isOwned(0))
    }

    @Test("a fan given up on is still handed back, and can be taken again")
    func giveUpThenSystem() {
        let mac = Machine(.late)
        mac.smc.ignoresTargetsUntil = 6
        for _ in 0..<5 { mac.tick(2000, nil) }
        #expect(!mac.hardware.isOwned(0) && mac.smc["F0Md"] == 1)
        mac.tick(nil, nil)
        #expect(mac.isHandedBack)
        for _ in 0..<5 { #expect(mac.tick(2000, nil).isEmpty) }
        #expect(mac.smc["F0Tg"] == 2000)
    }

    @Test("after giving up, a moving target taken a pass late is seen to be taken")
    func recoversOnAMovingCurve() {
        let mac = Machine(.late)
        mac.smc.ignoresTargetsUntil = 5
        for second in 0..<6 { mac.tick(2000 + 25 * Double(second), nil) }
        for second in 6..<30 { #expect(mac.tick(2000 + 25 * Double(second), nil).isEmpty) }
        #expect(mac.hardware.isOwned(0))
    }

    @Test("the thermal manager lets go, with both fans driven or only one",
          arguments: [[2000, 2000], [2000, nil], [nil, 2000]] as [[Double?]])
    func unlock(targets: [Double?]) {
        let mac = Machine(.guarded(letsGoAfter: 8))
        let driven = targets.indices.filter { targets[$0] != nil }
        for _ in 0..<8 {
            #expect(mac.tick(targets[0], targets[1]) == driven)
            #expect(mac.hardware.isAcquiring)
        }
        for _ in 0..<10 { #expect(mac.tick(targets[0], targets[1]).isEmpty) }
        #expect(!mac.hardware.isAcquiring)
        #expect(mac.smc.testKeyRaised == 1)
        for fan in driven { #expect(mac.smc["F\(fan)Tg"] == 2000) }
        mac.tick(nil, nil)
        #expect(mac.isHandedBack)
    }

    @Test("leaving while the thermal manager is still being waited for")
    func quitWhileAcquiring() {
        let mac = Machine(.guarded(letsGoAfter: 8))
        for _ in 0..<3 { mac.tick(2000, 2000) }
        #expect(mac.smc["Ftst"] == 1)
        mac.hardware.close()
        #expect(mac.isHandedBack)
        for _ in 0..<12 { mac.tick(2000, 2000) }
        #expect(mac.isHandedBack)
    }

    @Test("a thermal manager that never lets go is asked once, until a fan is released")
    func unlockInVain() {
        let mac = Machine(.guarded(letsGoAfter: .infinity))
        for _ in 0..<120 { mac.tick(2000, nil) }
        #expect(mac.smc.testKeyRaised == 1)
        #expect(mac.isHandedBack)
        #expect(!mac.hardware.isAcquiring)
        #expect(mac.tick(2000, nil) == [0])
        mac.tick(nil, nil)
        mac.tick(2000, nil)
        #expect(mac.smc.testKeyRaised == 2)
    }

    @Test("asleep past the deadline: handed back on the wake, the fans are taken again")
    func sleepWhileAcquiring() {
        let mac = Machine(.guarded(letsGoAfter: 8))
        for _ in 0..<3 { mac.tick(2000, 2000) }
        mac.smc.time += 3600
        mac.smc.takeBack(letsGoAfter: 8)
        mac.hardware.releaseAll()
        for _ in 0..<9 { mac.tick(2000, 2000) }
        #expect(mac.tick(2000, 2000).isEmpty)
        #expect(mac.hardware.isOwned(0) && mac.hardware.isOwned(1))
    }

    @Test("an SMC that does not answer for a moment, just as the fans are handed back")
    func silentAtRelease() {
        for mac in [Machine(.late), Machine(.guarded(letsGoAfter: 0))] {
            for _ in 0..<3 { mac.tick(0, 2000) }
            mac.smc.silentUntil = mac.smc.time + 0.05
            mac.hardware.releaseAll()
            mac.smc.time += 1
            #expect(mac.isHandedBack)
        }
    }

    @Test("leaving before the raised key shows")
    func quitAsTheKeyGoesUp() {
        let mac = Machine(.late, testKey: true)
        mac.smc.lag = 1.5
        mac.tick(2000, nil)
        mac.tick(2000, nil)
        mac.smc.time = 1.05
        #expect(mac.smc.testKeyRaised == 1 && mac.smc["Ftst"] == 0)
        mac.hardware.close()
        mac.smc.time += 3
        #expect(mac.isHandedBack)
    }

    @Test("the key left up for the other fan goes down when that one is lost too")
    func keyGoesDownWithTheLastFan() {
        let mac = Machine(.guarded(letsGoAfter: 8))
        mac.interval = 10
        for _ in 0..<7 { mac.tick(2000, nil) }
        mac.tick(2000, 2000)
        #expect(mac.hardware.isOwned(0) && mac.hardware.isOwned(1))
        mac.smc.takeBack(letsGoAfter: .infinity)
        for _ in 0..<30 { mac.tick(2000, 2000) }
        #expect(mac.isHandedBack && !mac.hardware.isAcquiring)
    }
}
