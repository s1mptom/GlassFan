import Foundation
import FanKit

/// Thinning the history for the chart, done so that a point already drawn can
/// never move.
///
/// The old thinning kept every Nth sample counted from the start of the array.
/// Every tick appends one reading and lets one fall off the left edge, so the
/// array shifts by one and "every fifth" lands on a different set of timestamps
/// than it did a second ago. The whole curve breathed - through the fast
/// wobble in the data - and because its extremes moved with it, so did the
/// scale. That is the jumping that was reported: not the new point, the old
/// ones.
///
/// Samples are grouped into buckets keyed by absolute time instead. A bucket
/// that is complete has the same members whenever it is looked at, so its mean
/// is a fixed point until it scrolls off the left. Only the newest bucket is
/// still filling, and that one is allowed to move: it is the live end.
enum ChartSampling {

    /// One mean sample per bucket of `window / limit` seconds, oldest first.
    ///
    /// Up to `limit + 1` of them: a full window of complete buckets, plus the
    /// live one that has just begun on top when `now` sits on a boundary.
    ///
    /// Only whole buckets inside the window are kept. The bucket the left edge
    /// cuts through is dropped rather than shown: its mean would drift as its
    /// members leave, which is exactly the motion this exists to remove.
    static func bucketed(_ samples: [HistorySample],
                         window: TimeInterval,
                         now: TimeInterval,
                         limit: Int) -> [HistorySample] {
        guard limit > 0, window > 0 else { return [] }
        let bucket = window / Double(limit)
        let firstKey = Int(((now - window) / bucket).rounded(.up))

        struct Sum {
            var count = 0
            var temps: [String: Double] = [:]
            var rpm: [Double] = []
        }
        var sums: [Int: Sum] = [:]

        for sample in samples {
            let key = Int((sample.t / bucket).rounded(.down))
            guard key >= firstKey else { continue }
            var sum = sums[key] ?? Sum()
            sum.count += 1
            for (sensor, value) in sample.temps {
                sum.temps[sensor, default: 0] += value
            }
            if sum.rpm.isEmpty {
                sum.rpm = sample.fanRPM
            } else {
                for index in 0..<min(sum.rpm.count, sample.fanRPM.count) {
                    sum.rpm[index] += sample.fanRPM[index]
                }
            }
            sums[key] = sum
        }

        return sums.keys.sorted().map { key in
            let sum = sums[key]!
            let n = Double(sum.count)
            // Stamped at the bucket's start, which depends on the key alone and
            // not on which readings happened to fall in it.
            return HistorySample(
                t: Double(key) * bucket,
                temps: sum.temps.mapValues { $0 / n },
                fanRPM: sum.rpm.map { $0 / n })
        }
    }

    /// One point per sensor per sample, each line identified by the sensor's key.
    ///
    /// The line used to be identified by the sensor's display name. Several
    /// cores share the name "CPU core", so two of them charted together became
    /// one series, and Swift Charts drew a single line hopping between the two
    /// on every sample: a saw of seven to ten degrees that was really the gap
    /// between two cores, each of them steady.
    static func points(_ samples: [HistorySample], keys: [String],
                       gap: TimeInterval = .infinity) -> [SeriesPoint] {
        // Per sensor, not per sample: a sensor charted only from some point on has
        // a hole of its own even where the others are continuous.
        var lastTime: [String: Double] = [:]
        var segment: [String: Int] = [:]
        return samples.sorted { $0.t < $1.t }.flatMap { sample -> [SeriesPoint] in
            let date = Date(timeIntervalSince1970: sample.t)
            return keys.compactMap { key -> SeriesPoint? in
                guard let value = sample.temps[key] else { return nil }
                if let previous = lastTime[key], sample.t - previous > gap {
                    segment[key, default: 0] += 1
                }
                lastTime[key] = sample.t
                return SeriesPoint(date: date, value: value, series: key, segment: segment[key] ?? 0)
            }
        }
    }

    /// How long readings can stop before the line breaks: three buckets or three
    /// polls, whichever is longer, so a slow poll interval on a short window does
    /// not break the line at every other bucket.
    static func breakGap(window: TimeInterval, limit: Int, pollInterval: TimeInterval) -> TimeInterval {
        max(window / Double(max(limit, 1)), pollInterval) * 3
    }

    /// The reading nearest to a moment, or `nil` if the readings had stopped there.
    ///
    /// Half the gap, because joined readings are at most a gap apart: anywhere on a
    /// line one of them is that near, and across a break none is.
    static func nearest(_ points: [SeriesPoint], to date: Date, gap: TimeInterval) -> SeriesPoint? {
        func distance(_ point: SeriesPoint) -> TimeInterval { abs(point.date.timeIntervalSince(date)) }
        return points.min { distance($0) < distance($1) }.flatMap { distance($0) <= gap / 2 ? $0 : nil }
    }

    /// How high the drawn line stands at a moment, or `nil` where none is drawn: before its
    /// first reading, past its last, or where the readings had stopped.
    ///
    /// The chart's `.monotone` lines are Steffen's cubics (the same as d3's `curveMonotoneX`;
    /// checked against its pixels, and they agree). Straight between two readings, a dot
    /// would stand beside a bend.
    static func height(of line: [SeriesPoint], at date: Date) -> Double? {
        func apart(_ a: SeriesPoint, _ b: SeriesPoint) -> Double { b.date.timeIntervalSince(a.date) }
        func rise(_ a: SeriesPoint, _ b: SeriesPoint) -> Double { (b.value - a.value) / apart(a, b) }
        func slope(at b: SeriesPoint, from a: SeriesPoint, to c: SeriesPoint) -> Double {
            let before = rise(a, b), after = rise(b, c)
            guard before * after > 0 else { return 0 }
            let mean = (before * apart(b, c) + after * apart(a, b)) / apart(a, c)
            return copysign(min(2 * abs(before), 2 * abs(after), abs(mean)), before)
        }

        // The plot's edges come back from the chart a hair off the readings that set them.
        guard let next = line.firstIndex(where: { $0.date.timeIntervalSince(date) > -0.001 }) else { return nil }
        let b = line[next]
        if b.date.timeIntervalSince(date) < 0.001 { return b.value }
        guard next > 0, line[next - 1].segment == b.segment else { return nil }
        let a = line[next - 1], straight = rise(a, b)
        let first = next > 1 && line[next - 2].segment == a.segment ? slope(at: a, from: line[next - 2], to: b) : nil
        let last = next + 1 < line.count && line[next + 1].segment == b.segment
            ? slope(at: b, from: a, to: line[next + 1]) : nil
        // An end of the line has a neighbour on one side only, and bends to meet it.
        let leaving = first ?? (3 * straight - (last ?? straight)) / 2
        let arriving = last ?? (3 * straight - (first ?? straight)) / 2

        let t = date.timeIntervalSince(a.date) / apart(a, b), u = 1 - t
        return a.value * u * u * (1 + 2 * t) + b.value * t * t * (1 + 2 * u)
            + apart(a, b) * t * u * (leaving * u - arriving * t)
    }

    /// The times the chart's grid stands on: whole fives of minutes, or whole minutes
    /// while there are ten of them or fewer.
    ///
    /// Left to itself the axis counts its five minutes from wherever the data begins,
    /// so 19:49, 19:54, 19:59 became 19:50, 19:55, 20:00 a minute later: the grid
    /// jumped instead of travelling with the line. `nil` under two minutes, which hold
    /// too few whole ones to go by.
    static func gridTimes(in span: ClosedRange<Date>) -> [Date]? {
        let start = span.lowerBound.timeIntervalSince1970, end = span.upperBound.timeIntervalSince1970
        guard end - start >= 120 else { return nil }
        let step: TimeInterval = end - start > 600 ? 300 : 60
        return stride(from: (start / step).rounded(.up) * step, through: end, by: step)
            .map(Date.init(timeIntervalSince1970:))
    }

    /// A range that holds the data with a little air, snapped outward to whole
    /// `step`s so that a reading drifting by a tenth of a degree does not redraw
    /// the axis. Never anchored at zero: room temperature is not a meaningful
    /// floor for a temperature chart.
    static func domain(for values: [Double], step: Double = 5) -> ClosedRange<Double>? {
        guard step > 0, let low = values.min(), let high = values.max() else { return nil }
        let lower = ((low - 1) / step).rounded(.down) * step
        let upper = ((high + 1) / step).rounded(.up) * step
        return lower...max(upper, lower + step)
    }
}

/// How many sensors the chart can draw, and what ticking one more does.
///
/// The limit is the palette's, not an arbitrary number: past it a series would have to
/// reuse a colour, and two lines the same colour is worse than a line not drawn. What
/// was worse still is what used to happen - the tick was accepted, the key appended,
/// and the chart went on drawing the first six. The box changed, nothing else did, and
/// the only hint was a count in the corner of the legend.
enum ChartSlots {
    static var limit: Int { Palette.series.count }

    /// The list after ticking or unticking `key`, or `nil` if there is no room.
    ///
    /// Removing always works. Adding is refused rather than accepted and ignored, so
    /// that the interface can say no where the pointer already is instead of saying
    /// nothing anywhere near it.
    static func toggling(_ key: String, in tracked: [String]) -> [String]? {
        if let index = tracked.firstIndex(of: key) {
            var updated = tracked
            updated.remove(at: index)
            return updated
        }
        guard tracked.count < limit else { return nil }
        return tracked + [key]
    }

    /// The list after ticking or unticking `key`, with the room counted among the ticked
    /// sensors this Mac has: another Mac's keys filled the chart with lines nobody could
    /// see or remove. They stay in the list all the same - a sensor may miss one reading
    /// and be back at the next.
    static func toggling(_ key: String, in tracked: [String], present: Set<String>) -> [String]? {
        if tracked.contains(key) { return toggling(key, in: tracked) }
        return toggling(key, in: tracked.filter(present.contains)) == nil ? nil : tracked + [key]
    }

    /// The ones actually drawn, of those ticked. Order decides: the chart takes the
    /// first it has colours for, so a key ticked when the chart was full waits its turn
    /// rather than pushing an older line off.
    static func drawn(_ tracked: [String]) -> ArraySlice<String> {
        tracked.prefix(limit)
    }
}
