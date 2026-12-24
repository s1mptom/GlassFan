import SwiftUI
import Charts
import FanKit

struct SeriesPoint: Identifiable {
    let date: Date
    let value: Double
    let series: String
    /// Which unbroken run of readings this point belongs to. A new one starts
    /// wherever the readings stopped - the Mac slept, the daemon was restarted -
    /// so the line breaks there instead of drawing a straight edge across time
    /// nobody measured.
    var segment: Int = 0

    /// What Swift Charts joins with a line: one series, one unbroken run.
    var line: String { "\(series)#\(segment)" }

    /// Derived, not a fresh `UUID` per point.
    ///
    /// The overview rebuilds up to three hundred samples across four series on
    /// every update, and minting twelve hundred UUIDs a second is both the
    /// allocation and the reason Swift Charts could never match a point to the
    /// one it drew a moment ago: with new identities every time, nothing is the
    /// same mark moved, everything is a mark destroyed and another created.
    var id: String { "\(series)@\(date.timeIntervalSince1970)" }
}

/// A line chart over time with a crosshair readout.
///
/// One measure per chart on purpose: temperatures and rpm never share a y-axis - they
/// get their own chart. The line traces itself in on appear, which is the only motion
/// here; live updates just move the data.
struct TimeChart: View {
    let points: [SeriesPoint]
    /// The series identities, in colour order.
    let order: [String]
    /// What each series in `order` is called on screen.
    var labels: [String]? = nil
    let unit: String
    /// Explicit y range; without one, the data's own with a little air.
    var yDomain: ClosedRange<Double>?
    /// Fills under the first series, to give the chart some weight without adding ink
    /// to every line.
    var areaUnderFirst: Bool = false
    /// Readings further apart than this are not joined - the Mac was asleep - and the
    /// readout has nothing to say in between.
    var gap: TimeInterval = .infinity
    var valueFormat: (Double) -> String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var traced: CGFloat = Runtime.isPreview ? 1 : 0

    private var firstSeries: String? { order.first }

    /// Always an explicit range: the area under the first line has to stand on the
    /// plot's floor, and only a range given here says where that is.
    private var effectiveDomain: ClosedRange<Double> {
        if let yDomain { return yDomain }
        let values = points.map(\.value)
        guard let low = values.min(), let high = values.max() else { return 0...1 }
        let padding = max((high - low) * 0.12, 1)
        return (low - padding)...(high + padding)
    }

    private var span: ClosedRange<Date>? {
        let dates = points.lazy.map(\.date)
        guard let first = dates.min(), let last = dates.max(), last > first else { return nil }
        return first...last
    }

    /// The newest time a tick may still be labelled at. A tick closer than this to
    /// the right edge has no room for its label: the chart cut it to "1…", or,
    /// unclipped, sliced it through at the plot's edge.
    private var lastLabelledDate: Date? {
        span.map { $0.upperBound.addingTimeInterval(-$0.upperBound.timeIntervalSince($0.lowerBound) * 0.035) }
    }

    var body: some View {
        let domain = effectiveDomain
        return Chart {
            if areaUnderFirst, let firstSeries {
                ForEach(points.filter { $0.series == firstSeries }) { point in
                    AreaMark(
                        x: .value(L10n.t("Время", "Time"), point.date),
                        // Left to itself an area reaches down to zero, far below the
                        // plot, and tinted the time labels on its way.
                        yStart: .value(unit, domain.lowerBound),
                        yEnd: .value(unit, point.value),
                        series: .value("Line", point.line)
                    )
                    // Fading to nothing over the full height left a wash dense enough
                    // to sit on top of the cooler series; most of the fall happens
                    // in the first two thirds.
                    .foregroundStyle(
                        LinearGradient(
                            stops: [
                                .init(color: Palette.color(0).opacity(0.22), location: 0),
                                .init(color: Palette.color(0).opacity(0.05), location: 0.64),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .top, endPoint: .bottom)
                    )
                }
            }

            ForEach(points) { point in
                LineMark(
                    x: .value(L10n.t("Время", "Time"), point.date),
                    y: .value(unit, point.value),
                    series: .value("Line", point.line)
                )
                // Colour by sensor, lines by run: a sensor's runs share its colour.
                .foregroundStyle(by: .value(L10n.t("Датчик", "Sensor"), point.series))
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                .interpolationMethod(.monotone)
            }
        }
        // Never animate a data change. With stable point identities Swift Charts
        // interpolates every mark from where it was to where it is now, on its
        // own display link, and a live chart whose window slides a step on every
        // reading is therefore never not animating: a frame of layout for seven
        // hundred marks, sixty to a hundred and twenty times a second, with the
        // window closed too. The data is history; it does not need to glide.
        .transaction { $0.animation = nil }
        // Domain given, not inferred: otherwise colours go to series in the order
        // they first turn up in the data, which is not the order of the legend.
        .chartForegroundStyleScale(domain: order, range: order.indices.map { Palette.color($0) })
        .chartYScale(domain: domain)
        .chartLegend(.hidden)
        .chartYAxis {
            AxisMarks(position: .leading) { value in
                AxisGridLine().foregroundStyle(Palette.ink.opacity(0.06))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(valueFormat(number))
                            .font(.system(size: 11))
                            .foregroundStyle(Palette.quiet)
                    }
                }
            }
        }
        .chartXAxis {
            let limit = lastLabelledDate
            if let times = span.flatMap(ChartSampling.gridTimes) {
                AxisMarks(values: times) { timeMark($0, limit: limit) }
            } else {
                AxisMarks(values: .automatic(desiredCount: 5)) { timeMark($0, limit: limit) }
            }
        }
        // Room inside the mask for the top value label: when the scale's top lands
        // on a tick, half of that label stands above the chart's frame, and the
        // mask below cut it through.
        .padding(.top, 8)
        // Only while the line is drawing itself in. Left in place afterwards this
        // is a full-size mask over the whole plot - an offscreen pass the chart
        // pays for on every redraw, for a wipe that finished seconds ago.
        // No GeometryReader here. A reader inside a chart's mask reports a size,
        // the chart lays out again, the reader reports again - a layout loop that
        // never touches a `body`, so it is invisible to SwiftUI's own change
        // tracing, runs at the display's refresh rate, and carries on with the
        // window closed. It was most of what the overview cost. A scale needs no
        // measurement.
        .mask(alignment: .leading) {
            Rectangle().scaleEffect(x: max(traced, 0.001), y: 1, anchor: .leading)
        }
        .compositingGroup()
        .onAppear {
            guard !Runtime.isPreview else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 1.5).delay(0.15)) { traced = 1 }
        }
        .chartOverlay { proxy in
            ChartCrosshair(proxy: proxy, points: points, order: order, labels: labels,
                           gap: gap, valueFormat: valueFormat)
        }
    }

    @AxisMarkBuilder
    private func timeMark(_ value: AxisValue, limit: Date?) -> some AxisMark {
        AxisGridLine().foregroundStyle(Palette.ink.opacity(0.05))
        AxisValueLabel {
            if let date = value.as(Date.self), limit.map({ date <= $0 }) ?? true {
                Text(date, format: .dateTime.hour().minute())
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.quiet)
            }
        }
    }
}

/// The line under the pointer and the readout beside it.
///
/// A view of its own, laid over the chart, because the pointer moves many times a
/// second: as the chart's own state, every move built its nine hundred marks again,
/// two frames' work to shift one dashed line.
private struct ChartCrosshair: View {
    let proxy: ChartProxy
    let points: [SeriesPoint]
    let order: [String]
    let labels: [String]?
    let gap: TimeInterval
    let valueFormat: (Double) -> String

    @State private var hoverDate: Date?
    /// Which side of the plot the readout sits on. It moves out of the pointer's
    /// way: as the pointer nears it, it crosses to the other side.
    @State private var readoutOnLeft = false

    var body: some View {
        // This covers the whole chart, axis labels included, not just the plot -
        // so the pointer's x has to be taken relative to the plot frame, or the
        // crosshair lands a label's width to the right of the pointer. (It did.)
        GeometryReader { geometry in
            Rectangle()
                .fill(.clear)
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let location):
                        guard let plotFrame = proxy.plotFrame else { return }
                        let plot = geometry[plotFrame]
                        // Over the axis labels it stops at the plot's edge.
                        let x = min(max(location.x - plot.minX, 0), plot.width)
                        hoverDate = proxy.value(atX: x, as: Date.self)
                        // Hysteresis: cross to the left once the pointer is
                        // well into the right third, and back once it is well
                        // into the left third. A single threshold would have
                        // the readout flapping whenever the pointer sat on it.
                        let share = x / max(plot.width, 1)
                        if share > 0.64 { readoutOnLeft = true }
                        else if share < 0.36 { readoutOnLeft = false }
                    case .ended:
                        hoverDate = nil
                    }
                }
            // Under a resting pointer the line goes with the data, out past the left
            // edge in the end, where there is no plot to draw it on.
            if let hoverDate, let plotFrame = proxy.plotFrame,
               let x = proxy.position(forX: hoverDate), x > -1 {
                let plot = geometry[plotFrame]
                Path { path in
                    path.move(to: CGPoint(x: plot.minX + x, y: plot.minY))
                    path.addLine(to: CGPoint(x: plot.minX + x, y: plot.maxY))
                }
                .stroke(Palette.ink.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                .allowsHitTesting(false)
                ForEach(order.indices, id: \.self) { index in
                    if let value = ChartSampling.height(of: line(order[index]), at: hoverDate),
                       let y = proxy.position(forY: value) {
                        CrosshairDot(color: Palette.color(index))
                            .position(x: plot.minX + x, y: plot.minY + y)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: readoutOnLeft ? .topLeading : .topTrailing) {
            if let hoverDate, let readout = readout(at: hoverDate) {
                ChartTooltip(date: hoverDate, entries: readout, format: valueFormat)
                    .padding(6)
                    // Clear of the y-axis labels when it is on the left.
                    .padding(.leading, readoutOnLeft ? 38 : 0)
                    .animation(.easeOut(duration: 0.16), value: readoutOnLeft)
                    // The readout sits above the layer that tracks the pointer.
                    // If it took the pointer, moving onto it ended the hover,
                    // which removed it, which put the pointer back on the chart,
                    // which brought it back - a flicker for as long as the
                    // cursor sat where the readout wanted to be.
                    .allowsHitTesting(false)
            }
        }
    }

    private func line(_ series: String) -> [SeriesPoint] { points.filter { $0.series == series } }

    private func readout(at date: Date) -> [(String, Color, Double)]? {
        var result: [(String, Color, Double)] = []
        for (index, series) in order.enumerated() {
            guard let nearest = ChartSampling.nearest(line(series), to: date, gap: gap)
            else { continue }
            let label = labels.flatMap { $0.indices.contains(index) ? $0[index] : nil } ?? series
            result.append((label, Palette.color(index), nearest.value))
        }
        return result.isEmpty ? nil : result
    }
}

/// Where the crosshair crosses a line, in the line's colour.
private struct CrosshairDot: View {
    let color: Color

    var body: some View {
        Circle()
            .fill(color)
            .overlay(Circle().strokeBorder(.white, lineWidth: 1.5))
            .frame(width: 8, height: 8)
            .shadow(color: color, radius: 5)
    }
}

struct ChartTooltip: View {
    let date: Date
    let entries: [(String, Color, Double)]
    let format: (Double) -> String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(date, format: .dateTime.hour().minute().second())
                .font(.system(size: 11))
                .foregroundStyle(Palette.quiet)
            ForEach(entries.indices, id: \.self) { index in
                let entry = entries[index]
                HStack(spacing: 7) {
                    Capsule().fill(entry.1).frame(width: 12, height: 2.5)
                    Text(entry.0).font(.system(size: 11)).foregroundStyle(Palette.ink.opacity(0.85))
                    Spacer(minLength: 10)
                    Text(format(entry.2))
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink)
                }
            }
        }
        .padding(11)
        .glassSurface(cornerRadius: 12)
        .frame(maxWidth: 250)
    }
}

/// Identity is never colour alone: every series also gets a name and its current value.
struct ChartLegend: View {
    let names: [String]
    let values: [Double?]
    var trailing: String?
    let format: (Double?) -> String

    var body: some View {
        HStack(spacing: 20) {
            ForEach(names.indices, id: \.self) { index in
                HStack(spacing: 7) {
                    Capsule()
                        .fill(Palette.color(index))
                        .frame(width: 13, height: 2.5)
                    Text(names[index])
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.ink.opacity(0.72))
                    Text(format(values.indices.contains(index) ? values[index] : nil))
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(Palette.quiet)
                }
            }
            Spacer(minLength: 8)
            if let trailing {
                Text(trailing)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.quiet)
            }
        }
    }
}
