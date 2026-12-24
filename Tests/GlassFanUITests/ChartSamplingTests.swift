import Testing
import Foundation
import FanKit
@testable import GlassFanUI

/// The chart was reported as jumping every tick - the already-drawn part of
/// the line, and the scale after it. The thinning picked every Nth sample by
/// array index, and the array shifts by one each tick, so each tick drew a
/// different subset of the same history. These pin the property that fixes it:
/// a point, once drawn, stays where it is until it scrolls off.
@Suite("Chart sampling")
struct ChartSamplingTests {
    /// One reading a second with the kind of fast wobble the old thinning
    /// aliased against.
    private func history(through end: Int) -> [HistorySample] {
        (0...end).map { second in
            let t = Double(second)
            return HistorySample(t: t,
                                 temps: ["A": 70 + 3 * sin(t / 11), "B": 35 + sin(t / 7)],
                                 fanRPM: [2600 + 100 * sin(t / 9)])
        }
    }

    @Test("a point already drawn does not move on the next tick")
    func drawnPointsAreStable() {
        let before = ChartSampling.bucketed(history(through: 1000), window: 900, now: 1000, limit: 180)
        let after = ChartSampling.bucketed(history(through: 1001), window: 900, now: 1001, limit: 180)

        let earlier = Dictionary(uniqueKeysWithValues: before.map { ($0.t, $0) })
        // Everything but the newest bucket, which is still filling and may move.
        for sample in after.dropLast() {
            guard let previous = earlier[sample.t] else { continue }
            #expect(previous == sample, "bucket at \(sample.t) changed between ticks")
        }
        // And it is a real comparison, not a vacuous one.
        #expect(after.dropLast().filter { earlier[$0.t] != nil }.count > 100)
    }

    @Test("a partial bucket at the left edge is dropped rather than shown drifting")
    func leftEdgeBucketIsWhole() {
        let bucketed = ChartSampling.bucketed(history(through: 1000), window: 900, now: 1000, limit: 180)
        let bucket = 900.0 / 180
        #expect(bucketed.first!.t >= 1000 - 900)
        #expect(bucketed.first!.t.truncatingRemainder(dividingBy: bucket) == 0)
    }

    @Test("buckets are stamped from the key, ordered, never in the future")
    func bucketTimestamps() {
        let bucketed = ChartSampling.bucketed(history(through: 1000), window: 900, now: 1000, limit: 180)
        for (a, b) in zip(bucketed, bucketed.dropFirst()) {
            #expect(b.t > a.t)
        }
        #expect(bucketed.last!.t <= 1000)
        // A full window of complete buckets plus the live one.
        #expect(bucketed.count <= 181)
    }

    @Test("a bucket is the mean of its members")
    func bucketIsMean() {
        let flat = (0...9).map { HistorySample(t: Double($0), temps: ["A": Double($0)], fanRPM: [Double($0) * 10]) }
        let one = ChartSampling.bucketed(flat, window: 10, now: 10, limit: 1)
        #expect(one.count == 1)
        #expect(one[0].temps["A"] == 4.5)
        #expect(one[0].fanRPM == [45])
    }

    @Test("the scale snaps to whole steps and ignores tenth-of-a-degree drift")
    func domainIsSnapped() {
        let a = ChartSampling.domain(for: [40.1, 60.2])
        let b = ChartSampling.domain(for: [40.3, 60.4])
        #expect(a == b)
        #expect(a == 35...65)
        #expect(ChartSampling.domain(for: []) == nil)
    }

    @Test("a flat line still gets a range to sit in")
    func flatDomainHasHeight() {
        let d = ChartSampling.domain(for: [50, 50])!
        #expect(d.upperBound > d.lowerBound)
        #expect(d.contains(50))
    }
}

/// The CPU line drew a saw of seven to ten degrees while the cores it showed
/// moved by one: two cores share the display name "CPU core", the chart used the
/// name as the line's identity, and so it drew one line hopping between them.
@Suite("Chart series")
struct ChartSeriesTests {
    @Test("two sensors with the same name stay two lines")
    func sameNameTwoSeries() {
        let history = (0..<10).map {
            HistorySample(t: Double($0), temps: ["Tp0D": 72, "Tp0E": 58], fanRPM: [])
        }
        let points = ChartSampling.points(history, keys: ["Tp0D", "Tp0E"])
        let byLine = Dictionary(grouping: points, by: \.series)

        #expect(byLine.count == 2)
        // Each line is flat - no hopping between the two cores.
        #expect(Set(byLine["Tp0D"]!.map(\.value)) == [72])
        #expect(Set(byLine["Tp0E"]!.map(\.value)) == [58])
        // And every point is its own mark.
        #expect(Set(points.map(\.id)).count == points.count)
    }
}

/// After a sleep the line drew a straight edge across the time nothing was
/// measured. It breaks there now.
@Suite("Chart breaks")
struct ChartBreakTests {
    @Test("readings that stop and resume make two runs of one sensor")
    func sleepBreaksTheLine() {
        let before = (0..<5).map { HistorySample(t: Double($0), temps: ["A": 60], fanRPM: []) }
        let after = (0..<5).map { HistorySample(t: 600 + Double($0), temps: ["A": 50], fanRPM: []) }
        let points = ChartSampling.points(before + after, keys: ["A"], gap: 15)
        #expect(Set(points.map(\.segment)) == [0, 1])
        #expect(Set(points.map(\.series)) == ["A"])
        #expect(points.filter { $0.segment == 0 }.allSatisfy { $0.value == 60 })
    }

    @Test("steady readings stay one run")
    func noBreak() {
        let samples = (0..<100).map { HistorySample(t: Double($0), temps: ["A": 60, "B": 40], fanRPM: []) }
        let points = ChartSampling.points(samples, keys: ["A", "B"], gap: 15)
        #expect(Set(points.map(\.segment)) == [0])
    }

    @Test("the break gap follows a slow poll, not just the bucket")
    func gapFollowsPoll() {
        #expect(ChartSampling.breakGap(window: 300, limit: 180, pollInterval: 1) == 5)
        #expect(ChartSampling.breakGap(window: 300, limit: 180, pollInterval: 5) == 15)
    }

    @Test("the readout has nothing to say where the readings had stopped")
    func nothingIsNearInABreak() {
        let points = [0.0, 5, 10, 190, 195].map {
            SeriesPoint(date: Date(timeIntervalSince1970: $0), value: $0, series: "A")
        }
        func value(at t: Double) -> Double? {
            ChartSampling.nearest(points, to: Date(timeIntervalSince1970: t), gap: 15)?.value
        }
        #expect(value(at: 6) == 5)
        #expect(value(at: 17) == 10)
        #expect(value(at: 18) == nil)
        #expect(value(at: 100) == nil)
        #expect(value(at: 183) == 190)
        // A line whose readings come a whole gap apart is unbroken, and has a readout
        // all along it.
        #expect(ChartSampling.nearest([points[0]], to: Date(timeIntervalSince1970: 7.5), gap: 15) != nil)
    }

    @Test("the crosshair's dot stands on the line the chart draws, and nowhere else")
    func heightOfTheDrawnLine() throws {
        func line(_ points: [(Double, Double)], segment: Int = 0) -> [SeriesPoint] {
            points.map { SeriesPoint(date: Date(timeIntervalSince1970: $0.0), value: $0.1, series: "A", segment: segment) }
        }
        let drawn = line([(0, 10), (0.5, 40), (2, 45), (2.3, 90), (4, 30), (5.5, 32), (6, 80), (7, 20)])
        func height(_ t: Double, _ points: [SeriesPoint]) -> Double? {
            ChartSampling.height(of: points, at: Date(timeIntervalSince1970: t))
        }
        // Measured off the pixels of a Swift Charts `.monotone` line through these points.
        for (t, value) in [(0.2025, 26.65), (0.4525, 39.31), (1.6025, 43.22), (2.1025, 57.52),
                           (3.2025, 57.23), (4.5025, 30.24), (5.7525, 56.52), (6.4525, 64.34)] {
            #expect(abs(try #require(height(t, drawn)) - value) < 0.1)
        }
        #expect(height(0, drawn) == 10 && height(7, drawn) == 20)
        #expect(height(-1, drawn) == nil && height(8, drawn) == nil)

        // Across a nap there is no line, and each side bends as though the other were not there.
        let broken = drawn + line([(200, 50), (201, 60)], segment: 1)
        #expect(height(100, broken) == nil)
        #expect(height(6.4525, broken) == height(6.4525, drawn))
        #expect(abs(try #require(height(200.5, broken)) - 55) < 1e-6)
    }
}

/// The chart's five minutes were counted from wherever the data began, so every minute
/// the whole grid jumped a minute forward while the line slid left.
@Suite("Chart grid")
struct ChartGridTests {
    private func times(_ length: Double, endingAt end: Double) -> [Double]? {
        ChartSampling.gridTimes(in: Date(timeIntervalSince1970: end - length)...Date(timeIntervalSince1970: end))
            .map { $0.map(\.timeIntervalSince1970) }
    }

    @Test("a grid line stays with its time as the window slides", arguments: [300.0, 900, 1800])
    func gridTravelsWithTheData(window: Double) throws {
        for end in stride(from: 100_000.0, to: 100_600, by: 5) {
            let before = try #require(times(window, endingAt: end))
            let after = try #require(times(window, endingAt: end + 5))
            // The step may only lose a line off the left and gain one on the right.
            #expect(before.filter { $0 >= end + 5 - window } == after.filter { $0 <= end })
            #expect((3...7).contains(after.count))
        }
    }

    @Test("a short history still has a time to its name", arguments: Array(stride(from: 120.0, through: 900, by: 15)))
    func shortHistoriesAreLabelled(length: Double) throws {
        for end in stride(from: 100_000.0, to: 100_300, by: 5) {
            // The chart leaves the last sliver without labels: there is no room there.
            #expect(try #require(times(length, endingAt: end)).contains { $0 <= end - length * 0.035 })
        }
    }

    @Test("under two minutes the axis is left to itself")
    func tooShortForWholeMinutes() {
        #expect(times(90, endingAt: 100_000) == nil)
    }
}

/// Ticking a sensor puts it on the chart, or says why it cannot. What it must never do
/// again is accept the tick and change nothing: the chart drew the first six of the
/// ticked keys and the seventh was announced as a number in the corner of a legend,
/// which read as a checkbox that did not work.
@Suite("Chart slots")
struct ChartSlotsTests {
    private var full: [String] { (0..<ChartSlots.limit).map { "T00\($0)" } }

    @Test("a sensor is added while there is room")
    func addsWhileThereIsRoom() {
        let one = ChartSlots.toggling("TCMz", in: [])
        #expect(one == ["TCMz"])
        let two = ChartSlots.toggling("Tg05", in: ["TCMz"])
        #expect(two == ["TCMz", "Tg05"])
        // The newcomer goes last, so nothing already drawn moves colour.
        #expect(two?.last == "Tg05")
    }

    @Test("a full chart refuses another, rather than taking it and not drawing it")
    func refusesWhenFull() {
        #expect(full.count == ChartSlots.limit)
        #expect(ChartSlots.toggling("TCMz", in: full) == nil)
    }

    @Test("removing always works, full or not")
    func removesWhenFull() {
        let without = ChartSlots.toggling(full[2], in: full)
        #expect(without?.count == ChartSlots.limit - 1)
        #expect(without?.contains(full[2]) == false)
        // And having made room, the next one is taken.
        #expect(ChartSlots.toggling("TCMz", in: without ?? [])?.count == ChartSlots.limit)
    }

    @Test("what is drawn is what the palette has colours for, in order")
    func drawnIsBoundedByThePalette() {
        let over = full + ["TaLW", "TaRW"]
        #expect(ChartSlots.drawn(over).count == ChartSlots.limit)
        #expect(Array(ChartSlots.drawn(over)) == full)
        // A key ticked when the chart was full waits rather than pushing one off.
        #expect(!ChartSlots.drawn(over).contains("TaLW"))
        #expect(ChartSlots.limit == Palette.series.count)
    }

    @Test("a list already over the limit is left alone, not trimmed behind the user")
    func existingOverflowSurvives() {
        // Configs written before the limit existed hold more than fits. They keep every
        // key: silently dropping choices somebody made is worse than not drawing them,
        // and the list marks which are waiting so they can be removed deliberately.
        let over = full + ["TaLW"]
        #expect(ChartSlots.toggling("TaRW", in: over) == nil)
        #expect(ChartSlots.toggling("TaLW", in: over)?.count == ChartSlots.limit)
    }
}
