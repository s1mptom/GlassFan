import Foundation
import FanKit

/// Where a fan has been over the last three minutes: the temperature that drove it and
/// the speed it really ran at. The curve editor's live dot draws it behind itself.
///
/// The client keeps it as readings come. The history has the temperatures and the speeds
/// but not the fan's mode, nor which of its curves was in charge.
enum FanTrail {
    static let span: TimeInterval = 180

    struct Point: Equatable {
        var t: TimeInterval
        var temperature: Double
        var rpm: Double
        /// Whether the fan came here from the point before. Not after a sleep or a lost
        /// connection, nor when other sensors took over or the fan was in another mode.
        var joined: Bool
    }

    /// Every fan's trail with one more reading.
    ///
    /// Eased over ten seconds, for the hottest core of a busy processor jumps five degrees
    /// and back every second, and three minutes of that drawn as it was is a scribble. And
    /// thinned: a fan at rest wanders by tenths of a degree, so the last point only follows
    /// it until it is far enough from the one before to be worth keeping. What is kept never
    /// moves again.
    static func extended(_ trails: [Int: [Point]], from old: Snapshot?, to new: Snapshot) -> [Int: [Point]] {
        let step = new.time - (old?.time ?? -.infinity)
        let gap = ChartSampling.breakGap(window: span, limit: Int(span), pollInterval: new.config.pollInterval)
        let share = 1 - exp(-step / 10)
        // Either way from now: a clock that is put back leaves points in the future.
        var trails = trails.mapValues { $0.filter { abs(new.time - $0.t) < span } }
        for fan in new.fans {
            guard let temperature = fan.drivingTemp, let sensors = drivers(of: fan, in: new.config) else { continue }
            var point = Point(t: new.time, temperature: temperature, rpm: fan.actualRPM, joined: false)
            var trail = trails[fan.index] ?? []
            if let old, (0...gap).contains(step), let last = trail.last,
               let before = old.fans.first(where: { $0.index == fan.index }), drivers(of: before, in: old.config) == sensors {
                point.temperature = last.temperature + (temperature - last.temperature) * share
                point.rpm = last.rpm + (fan.actualRPM - last.rpm) * share
                point.joined = true
                // On the plot a degree is about as wide as a thirty-fifth of the top speed is high.
                if last.joined, let kept = trail.dropLast().last,
                   hypot(last.temperature - kept.temperature, (last.rpm - kept.rpm) / fan.limits.maxRPM * 35) < 1 {
                    trail.removeLast()
                }
            }
            trails[fan.index] = trail + [point]
        }
        return trails
    }

    /// The sensors of the curve in charge, or nil when the fan follows none.
    private static func drivers(of fan: FanReading, in config: AppConfig) -> [String]? {
        // Without a temperature none of its sensors could be read, and the system had the fan.
        guard fan.mode == .curve, fan.drivingTemp != nil,
              let curves = config.fans.first(where: { $0.id == fan.index })?.curves else { return nil }
        let driving = fan.drivingCurve ?? 0
        return curves.indices.contains(driving) ? curves[driving].sensorKeys : nil
    }

    /// A point as it is drawn.
    struct Mark: Equatable {
        var at: CGPoint
        /// 1 at the dot, 0 three minutes back.
        var freshness: Double
        var joined: Bool
    }

    static func marks(_ trail: [Point], at place: (Point) -> CGPoint) -> [Mark] {
        trail.map { Mark(at: place($0), freshness: 1 - (trail.last!.t - $0.t) / span, joined: $0.joined) }
    }
}
