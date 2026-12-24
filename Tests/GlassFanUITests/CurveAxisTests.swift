import Testing
import FanKit
@testable import GlassFanUI

@Suite("Curve axis and fan sparkline")
struct CurveAxisTests {
    @Test("every curve is on it whole, a palm rest's beside a processor's")
    func fits() {
        #expect(CurveAxis(showing: [32, 34, 37, 41, 60, 85, 31, 64]).range == 25...90)
        #expect(CurveAxis(showing: [32, 41]).range == 25...45)
    }

    @Test("everything shown has room beside it, and there is always a stretch to show",
          arguments: [[], [0], [40], [110], [0, 110], [180], [-20, 30]])
    func bounds(_ temperatures: [Double]) {
        let axis = CurveAxis(showing: temperatures)
        #expect(axis.range.upperBound - axis.range.lowerBound >= 20)
        #expect(axis.range.lowerBound >= 0 && axis.range.upperBound <= 110)
        #expect((2...9).contains(axis.ticks.count))
        #expect(axis.ticks.allSatisfy(axis.range.contains))
    }

    @Test("a speed line breaks where the Mac slept, and skips readings without the fan")
    func runs() {
        let samples = [0, 1, 2, 60, 61].map { HistorySample(t: $0, temps: [:], fanRPM: [$0 * 10]) }
            + [HistorySample(t: 62, temps: [:], fanRPM: [])]
        let runs = FanSparkline.runs(samples, fan: 0, gap: 5)
        #expect(runs.map { $0.map(\.t) } == [[0, 1, 2], [60, 61]])
        #expect(FanSparkline.runs(samples, fan: 1, gap: 5).isEmpty)
    }
}
