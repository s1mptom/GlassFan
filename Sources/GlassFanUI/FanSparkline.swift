import SwiftUI
import FanKit

/// A fan's speed over a stretch of history, from a stop up to its maximum. No axis: how
/// steady it has been is read off the shape, and the number beside it says the rest.
struct FanSparkline: View {
    let samples: [HistorySample]
    let fan: Int
    let maxRPM: Double
    /// Readings further apart than this are not joined - the Mac was asleep.
    let gap: TimeInterval
    var tint: Color = Palette.calm

    var body: some View {
        Canvas { context, size in
            guard let from = samples.first?.t, let to = samples.last?.t, to > from else { return }
            for run in Self.runs(samples, fan: fan, gap: gap) {
                var line = Path()
                line.addLines(run.map { point in
                    CGPoint(x: (point.t - from) / (to - from) * size.width,
                            y: 1 + (size.height - 2) * (1 - min(point.rpm / max(maxRPM, 1), 1)))
                })
                var fill = line
                fill.addLine(to: CGPoint(x: line.currentPoint?.x ?? 0, y: size.height))
                fill.addLine(to: CGPoint(x: (run[0].t - from) / (to - from) * size.width, y: size.height))
                fill.closeSubpath()
                context.fill(fill, with: .linearGradient(
                    Gradient(colors: [tint.opacity(0.28), tint.opacity(0.03)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                context.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.5, lineJoin: .round))
            }
        }
        .accessibilityHidden(true)
    }

    static func runs(_ samples: [HistorySample], fan: Int, gap: TimeInterval) -> [[(t: Double, rpm: Double)]] {
        var runs: [[(t: Double, rpm: Double)]] = []
        for sample in samples where sample.fanRPM.indices.contains(fan) {
            if let last = runs.last?.last, sample.t - last.t <= gap {
                runs[runs.count - 1].append((sample.t, sample.fanRPM[fan]))
            } else {
                runs.append([(sample.t, sample.fanRPM[fan])])
            }
        }
        return runs
    }
}
