import Foundation

/// The stretch of temperatures the curve editor shows: every curve of the fan, whole, and
/// where their sensors stand.
///
/// It was 30-100 degrees whatever the curves, which wasted half the plot. Fitted to the
/// edited curve alone it was worse: a palm rest's curve ends where a processor's begins, so
/// the other one lay flat along the bottom or was gone, and choosing it swapped them over.
struct CurveAxis: Equatable {
    let range: ClosedRange<Double>

    /// What a dragged point settles on. Half a degree is a lot to a palm rest.
    static let snap = 0.5

    /// Round numbers to label.
    var ticks: [Double] {
        let span = range.upperBound - range.lowerBound
        let step: Double = span <= 30 ? 5 : span <= 80 ? 10 : 20
        return Array(stride(from: (range.lowerBound / step).rounded(.up) * step, through: range.upperBound, by: step))
    }

    /// The temperatures given, with room at both ends to drag a point into, at least twenty
    /// degrees wide and ending on fives.
    init(showing temperatures: [Double]) {
        let shown = temperatures.map { min(max($0, 0), 110) }
        guard var low = shown.min(), var high = shown.max() else {
            range = 30...100
            return
        }
        low = ((low - 4) / 5).rounded(.down) * 5
        high = ((high + 4) / 5).rounded(.up) * 5
        while high - low < 20 { low -= 5; if high - low < 20 { high += 5 } }
        high = min(max(high, 20), 110)
        range = max(min(low, high - 20), 0)...high
    }
}
