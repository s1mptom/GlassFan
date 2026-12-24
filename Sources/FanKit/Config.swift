import Foundation

public enum FanMode: String, Codable, Sendable, CaseIterable {
    /// Hand the fan back to the system's own controller.
    case auto
    /// Hold a constant rpm.
    case fixed
    /// Follow the curve against the assigned sensors.
    case curve
}

/// How hard every fan follows its curves: one choice over all of them, for when the
/// curves are right and the evening is quiet, or the lap is hot.
public enum FanProfile: String, Codable, Sendable, CaseIterable {
    case quiet, normal, cold

    /// What a curve's speeds are multiplied by. A share, not a shift in degrees: a palm
    /// rest's curve spans ten degrees and a CPU's thirty, and a stop stays a stop.
    public var share: Double {
        switch self {
        case .quiet:  0.7
        case .normal: 1
        case .cold:   1.35
        }
    }
}

/// The rpm range the SMC itself reports for a fan. The maximum is enforced; the
/// minimum is what the SMC recommends - see `clamp`.
public struct FanLimits: Codable, Equatable, Sendable {
    public var minRPM: Double
    public var maxRPM: Double

    public init(minRPM: Double, maxRPM: Double) {
        self.minRPM = minRPM
        self.maxRPM = maxRPM
    }

    /// Into what the hardware will actually take: zero up to the maximum.
    ///
    /// `minRPM` is what the SMC declares, and it used to be the floor here. It
    /// is advice. Tested on an M1 Max with the daemon stopped: asked for 1000
    /// the fan ran at about 1300, asked for 500 at about 1190, asked for 0 it
    /// stopped - and the SMC kept every one of those targets as written. Held
    /// for forty seconds at 1300, 1000 and 600 the fans sat at their own floor
    /// (about 1230 and 1195 rpm, plus or minus fifteen) with no stops and no
    /// restarts: below the declared minimum they are slow, not unstable. So a
    /// curve may go to zero, which is what lets a fan rest when the machine is
    /// cool, the way the system's own controller rests it.
    ///
    /// A curve of absurd numbers overflows to NaN, which min and max let through to the
    /// SMC. It says nothing about the speed wanted, so the fan gets the safe one.
    public func clamp(_ rpm: Double) -> Double {
        guard rpm.isFinite else { return maxRPM }
        return Swift.min(Swift.max(rpm, 0), maxRPM)
    }
}

/// One of a fan's curves: a group of sensors, the hottest of which is read against
/// `curve`. A fan runs at the fastest of its curves.
public struct CurveRule: Codable, Equatable, Sendable {
    public var sensorKeys: [String]
    public var curve: FanCurve

    public init(sensorKeys: [String] = [], curve: FanCurve) {
        self.sensorKeys = sensorKeys
        self.curve = curve
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sensorKeys = try c.decodeIfPresent([String].self, forKey: .sensorKeys) ?? []
        curve = try c.decodeIfPresent(FanCurve.self, forKey: .curve) ?? FanCurve(points: [])
    }
}

public struct FanSettings: Codable, Equatable, Sendable, Identifiable {
    public static let maxCurves = 3
    public static let defaultSmoothing = 0.9

    public var id: Int
    public var mode: FanMode
    public var fixedRPM: Double
    /// One to three, each over its own sensors. Never empty.
    public var curves: [CurveRule] {
        didSet { curves = Self.normalised(curves) }
    }
    /// How far the temperature must fall before the target follows it down, in degrees.
    public var hysteresis: Double
    /// The share of the way still to go after a second. 0 applies the demand at once;
    /// values towards 1 ease into it, and out of it over three times as long.
    public var smoothing: Double

    /// Every sensor any of the curves reads, each once, in the order first met.
    public var allSensorKeys: [String] {
        var seen = Set<String>()
        return curves.flatMap(\.sensorKeys).filter { seen.insert($0).inserted }
    }

    public init(id: Int, mode: FanMode, fixedRPM: Double, curves: [CurveRule],
                hysteresis: Double, smoothing: Double) {
        self.id = id
        self.mode = mode
        self.fixedRPM = fixedRPM
        self.curves = Self.normalised(curves)
        self.hysteresis = hysteresis
        self.smoothing = smoothing
    }

    /// A fan with one curve, as every fan had before curves were grouped.
    public init(id: Int, mode: FanMode, fixedRPM: Double, sensorKeys: [String],
                curve: FanCurve, hysteresis: Double, smoothing: Double) {
        self.init(id: id, mode: mode, fixedRPM: fixedRPM,
                  curves: [CurveRule(sensorKeys: sensorKeys, curve: curve)],
                  hysteresis: hysteresis, smoothing: smoothing)
    }

    /// The same settings for another fan, its speeds in proportion to what each can do:
    /// two fans in one Mac rarely share a maximum.
    public func adapted(to id: Int, from: FanLimits, to: FanLimits) -> FanSettings {
        let share = to.maxRPM / max(from.maxRPM, 1)
        var copy = self
        copy.id = id
        copy.fixedRPM = (fixedRPM * share).rounded()
        copy.curves = curves.map { rule in
            CurveRule(sensorKeys: rule.sensorKeys, curve: FanCurve(points: rule.curve.points.map {
                CurvePoint(temperature: $0.temperature, rpm: ($0.rpm * share).rounded())
            }))
        }
        return copy
    }

    private static func normalised(_ curves: [CurveRule]) -> [CurveRule] {
        let kept = Array(curves.prefix(maxCurves))
        return kept.isEmpty ? [CurveRule(curve: FanCurve(points: []))] : kept
    }

    private enum CodingKeys: String, CodingKey {
        case id, mode, fixedRPM, curves, sensorKeys, curve, hysteresis, smoothing
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        // A mode from a later version must not cost the user the whole config: the fan is
        // left to the system.
        mode = (try? c.decodeIfPresent(FanMode.self, forKey: .mode)) ?? .auto
        fixedRPM = try c.decodeIfPresent(Double.self, forKey: .fixedRPM) ?? 2000
        // Written before curves were grouped: the one curve and its sensors are curve one.
        if let grouped = try c.decodeIfPresent([CurveRule].self, forKey: .curves), !grouped.isEmpty {
            curves = Self.normalised(grouped)
        } else {
            curves = [CurveRule(
                sensorKeys: try c.decodeIfPresent([String].self, forKey: .sensorKeys) ?? [],
                curve: try c.decodeIfPresent(FanCurve.self, forKey: .curve) ?? FanCurve(points: []))]
        }
        hysteresis = min(max(try c.decodeIfPresent(Double.self, forKey: .hysteresis) ?? 2, 0), 20)
        smoothing = min(max(try c.decodeIfPresent(Double.self, forKey: .smoothing) ?? 0.3, 0), 0.95)
    }

    /// Curve one goes out a second time under the old keys. A daemon from before groups
    /// reads only those, and drives by curve one instead of by nothing.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(mode, forKey: .mode)
        try c.encode(fixedRPM, forKey: .fixedRPM)
        try c.encode(curves, forKey: .curves)
        try c.encode(curves[0].sensorKeys, forKey: .sensorKeys)
        try c.encode(curves[0].curve, forKey: .curve)
        try c.encode(hysteresis, forKey: .hysteresis)
        try c.encode(smoothing, forKey: .smoothing)
    }
}

public struct AppConfig: Codable, Equatable, Sendable {
    public var fans: [FanSettings]
    /// At this temperature the curve or the fixed speed is abandoned and the fan goes to
    /// full speed.
    public var emergencyTemp: Double
    /// Seconds between control ticks.
    public var pollInterval: Double
    /// Sensors the daemon records history for, beyond those assigned to fans.
    public var trackedSensors: [String]
    public var profile: FanProfile

    public static let emergencyRange: ClosedRange<Double> = 60...105
    public static let pollRange: ClosedRange<Double> = 0.25...10

    public init(fans: [FanSettings], emergencyTemp: Double, pollInterval: Double,
                trackedSensors: [String] = [], profile: FanProfile = .normal) {
        self.fans = fans
        self.emergencyTemp = emergencyTemp.clamped(to: Self.emergencyRange)
        self.pollInterval = pollInterval.clamped(to: Self.pollRange)
        self.trackedSensors = trackedSensors
        self.profile = profile
    }

    /// Replaces the settings of the fan they are for, or adds them.
    public mutating func set(_ settings: FanSettings) {
        if let index = fans.firstIndex(where: { $0.id == settings.id }) {
            fans[index] = settings
        } else {
            fans.append(settings)
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            fans: try c.decodeIfPresent([FanSettings].self, forKey: .fans) ?? [],
            emergencyTemp: try c.decodeIfPresent(Double.self, forKey: .emergencyTemp) ?? 95,
            pollInterval: try c.decodeIfPresent(Double.self, forKey: .pollInterval) ?? 1,
            trackedSensors: try c.decodeIfPresent([String].self, forKey: .trackedSensors) ?? [],
            // A profile from a later version must not cost the user the whole config.
            profile: (try? c.decodeIfPresent(FanProfile.self, forKey: .profile)) ?? .normal
        )
    }

    public static func `default`(fanCount: Int) -> AppConfig {
        AppConfig(
            fans: (0..<fanCount).map {
                FanSettings(id: $0, mode: .auto, fixedRPM: 2000, sensorKeys: [],
                            curve: FanCurve(points: []), hysteresis: 2, smoothing: FanSettings.defaultSmoothing)
            },
            emergencyTemp: 95,
            pollInterval: 1,
            trackedSensors: SensorCatalog.defaultTracked
        )
    }
}

extension Double {
    func clamped(to range: ClosedRange<Double>) -> Double {
        Swift.min(Swift.max(self, range.lowerBound), range.upperBound)
    }
}
