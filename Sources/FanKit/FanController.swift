import Foundation

/// Turns sensor readings into a target rpm for one fan.
///
/// Pure state machine: the same inputs always give the same decision, so the whole
/// policy is testable without touching hardware. Returning nil means "release this
/// fan back to the system".
public struct FanController {
    public var settings: FanSettings {
        didSet {
            // Holds are kept by curve number. Remove a curve and the ones after it move
            // up a place; a hold carried over would be another group's temperature.
            if oldValue.curves.map(\.sensorKeys) != settings.curves.map(\.sensorKeys) { heldTemps = [:] }
            // A speed just set by hand is given at once; only the way back from an
            // emergency is eased.
            if settings.mode == .fixed,
               oldValue.mode != .fixed || oldValue.fixedRPM != settings.fixedRPM { eased = nil }
            fixedWatch = Self.watchedWhenFixed(settings, sensors)
        }
    }
    public var limits: FanLimits
    /// The sensors this Mac has. Not told of any, a fixed speed has no emergency to go by.
    private let sensors: [String]
    /// What the emergency threshold goes by at a fixed speed.
    private var fixedWatch: [String]

    /// Per curve: the temperature that produced the demand it is holding, for hysteresis.
    /// Per curve because a cooling group must not drag another group's hold down with it.
    private var heldTemps: [Int: Double] = [:]
    /// Last target handed out, and the eased demand behind it: the two part while a
    /// stopped fan waits to see whether the heat stays.
    private var lastTarget: Double?
    private var eased: Double?

    public private(set) var lastDrivingTemp: Double?
    /// Which curve set the last target, while following curves.
    public private(set) var lastDrivingCurve: Int?
    public var isEmergency: Bool { !overheated.isEmpty }
    /// The sensors that keep the emergency going.
    private var overheated: Set<String> = []
    /// How far below the threshold everything has to be before an emergency is over. A fan
    /// at full speed cools the Mac below the threshold itself within seconds, and would be
    /// let go only to be called back.
    static let emergencyBand = 5.0

    public init(settings: FanSettings, limits: FanLimits, sensors: [String] = []) {
        self.settings = settings
        self.limits = limits
        self.sensors = sensors
        fixedWatch = Self.watchedWhenFixed(settings, sensors)
    }

    /// The sensors of the fan's own curves. A fan that never followed one has none, and
    /// may be held at a stop: it goes by the CPU, by its sensors charted out of the box and
    /// every part of it the catalogue names - without a sensor for the CPU's maximum the
    /// charted ones are two of its cores. Not by everything filed under the CPU: on a chip
    /// nobody measured, one key there that always reads high would hold the fan at full
    /// speed for good.
    private static func watchedWhenFixed(_ settings: FanSettings, _ sensors: [String]) -> [String] {
        let own = settings.allSensorKeys.filter(sensors.contains)
        guard own.isEmpty else { return own }
        let charted = SensorCatalog.trackedDefaults(available: sensors)
        return sensors.filter {
            let info = SensorCatalog.info(for: $0)
            return info.group == .cpu && (info.essential || charted.contains($0))
        }
    }

    public mutating func reset() {
        heldTemps = [:]
        lastDrivingCurve = nil
        lastTarget = nil
        eased = nil
        overheated = []
    }

    /// `interval` is how many seconds of heat this reading stands for.
    public mutating func update(temperatures: [String: Double], emergencyTemp: Double,
                                profile: FanProfile = .normal, interval: Double = 1) -> Double? {
        switch settings.mode {
        case .auto:
            overheated = []
            heldTemps = [:]
            lastTarget = nil
            eased = nil
            lastDrivingTemp = hottest(of: settings.allSensorKeys, in: temperatures)
            lastDrivingCurve = nil
            return nil

        case .fixed:
            lastDrivingTemp = hottest(of: fixedWatch, in: temperatures)
            lastDrivingCurve = nil
            if overheats(fixedWatch, in: temperatures, threshold: emergencyTemp) { return fullSpeed() }
            // Down from an emergency as gently as a curve comes down: dropped at once to a
            // speed that has just proved too low, the fan would be called back in no time.
            let target = applySmoothing(to: limits.clamp(settings.fixedRPM), over: interval)
            lastTarget = target
            return target

        case .curve:
            let temps = settings.curves.map { hottest(of: $0.sensorKeys, in: temperatures) }
            let hottestAnywhere = temps.compactMap { $0 }.max()
            if overheats(settings.allSensorKeys, in: temperatures, threshold: emergencyTemp) {
                lastDrivingTemp = hottestAnywhere
                if let hottestAnywhere {
                    let index = temps.firstIndex { $0 == hottestAnywhere }!
                    heldTemps[index] = hottestAnywhere
                    lastDrivingCurve = index
                }
                return fullSpeed()
            }
            guard hottestAnywhere != nil else {
                // Nothing to steer by - safer to let the system have the fan back.
                heldTemps = [:]
                lastTarget = nil
                eased = nil
                lastDrivingTemp = nil
                lastDrivingCurve = nil
                return nil
            }

            // Each curve asks for a speed; the fan runs at the fastest. A tie goes to
            // the earlier curve, so the one reported does not flicker between equals.
            var winner: (index: Int, demand: Double)?
            for (index, rule) in settings.curves.enumerated() {
                guard let temp = temps[index] else { heldTemps[index] = nil; continue }
                let effective = applyHysteresis(to: temp, curve: index)
                guard let demand = rule.curve.rpm(at: effective) else { continue }
                if winner.map({ demand > $0.demand }) ?? true { winner = (index, demand) }
            }
            guard let winner else {
                heldTemps = [:]
                lastTarget = nil
                eased = nil
                lastDrivingTemp = nil
                lastDrivingCurve = nil
                return nil
            }
            lastDrivingCurve = winner.index
            lastDrivingTemp = temps[winner.index]

            let target = applySmoothing(to: limits.clamp(winner.demand * profile.share), over: interval)
            lastTarget = target
            return target
        }
    }

    private func hottest(of keys: [String], in temperatures: [String: Double]) -> Double? {
        keys.compactMap { temperatures[$0] }.max()
    }

    /// Whether the fan belongs at full speed, whatever its settings say: from the first
    /// sensor at the threshold until all of them are `emergencyBand` below it.
    ///
    /// A sensor that cannot be read, or reads what no part of a running Mac does, neither
    /// starts an emergency nor ends one: it counts for what it last was.
    private mutating func overheats(_ keys: [String], in temperatures: [String: Double],
                                    threshold: Double) -> Bool {
        let already = isEmergency
        overheated = Set(keys.filter { key in
            guard let temp = temperatures[key], temp > 0, temp < 150 else { return overheated.contains(key) }
            return already ? temp > threshold - Self.emergencyBand : temp >= threshold
        })
        return isEmergency
    }

    private mutating func fullSpeed() -> Double {
        lastTarget = limits.maxRPM
        eased = limits.maxRPM
        return limits.maxRPM
    }

    /// Rises follow the temperature at once; falls wait until it has dropped past the band.
    private mutating func applyHysteresis(to temp: Double, curve: Int) -> Double {
        guard let held = heldTemps[curve] else {
            heldTemps[curve] = temp
            return temp
        }
        if temp > held || held - temp >= settings.hysteresis {
            heldTemps[curve] = temp
            return temp
        }
        return held
    }

    /// Eases into the demand: a rise at the pace set, a fall over three times as long. A
    /// busy core jumps ten degrees and back within seconds, and a fan that follows it
    /// both ways is heard; one that is slow to let go rides over the dips, and cools
    /// slightly better for it. Paced by the clock: at a slow sampling interval each
    /// reading covers more seconds, and the fan must not answer heat later for that.
    private mutating func applySmoothing(to demand: Double, over interval: Double) -> Double {
        guard settings.smoothing > 0, let previous = eased else {
            eased = demand
            return demand
        }
        let kept = pow(settings.smoothing, demand < previous ? interval / 3 : interval)
        var next = previous + (demand - previous) * (1 - kept)
        // Easing only ever approaches. For a speed that does not matter; for a stop it
        // does: a target of 1e-23 rpm is not zero, the SMC runs a fan at its floor for
        // any target above zero, and a fan whose curve said stop kept turning.
        if abs(next - demand) < 1 { next = demand }
        // And under the fan's minimum a smaller target does not slow it - it sits at its
        // floor - so on the way down to a stop there is a point to stop at. For a running
        // fan it is well below the minimum: one that has just started is still under it,
        // and a single cool reading would stop it again. A stopped fan has nothing to
        // ride out, and must not be started by heat that is leaving.
        if demand == 0, next < (lastTarget == 0 ? limits.minRPM : limits.minRPM / 4) { next = 0 }
        eased = next
        // The same the other way: any target at all starts a stopped fan at its floor, so
        // it waits until the eased demand has come most of the way. A spike never does,
        // not even one that a slow sampling interval counts as ten seconds of heat; and
        // heat on its way out asks for so little that what is left of it would pass for
        // most of the way.
        if lastTarget == 0,
           previous == 0 || previous > demand || next < 0.9 * min(demand, limits.minRPM) { return 0 }
        return next
    }
}
