import SwiftUI
import Charts
import FanKit

struct OverviewView: View {
    @Environment(DaemonClient.self) private var client
    @State private var window: TimeWindow = .fifteen

    enum TimeWindow: Int, CaseIterable, Identifiable {
        case five = 300, fifteen = 900, thirty = 1800
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .five:    return L10n.t("5м", "5m")
            case .fifteen: return L10n.t("15м", "15m")
            case .thirty:  return L10n.t("30м", "30m")
            }
        }
    }

    /// As many as the palette has distinct, validated steps for. Past that a series
    /// would have to reuse a colour, and two lines the same colour is worse than a
    /// line not drawn - so the extras are left off and said out loud instead.
    private var chartableKeys: [String] {
        let keys = client.config?.trackedSensors ?? SensorCatalog.defaultTracked
        let available = Set((client.snapshot?.sensors ?? []).map(\.key))
        return keys.filter(available.contains)
    }

    private var trackedKeys: [String] {
        Array(ChartSlots.drawn(chartableKeys))
    }

    private var overflowCount: Int {
        max(chartableKeys.count - ChartSlots.limit, 0)
    }

    /// Three hundred was more marks than the plot has pixels to tell apart, and
    /// Swift Charts pays for every one of them: four series over three hundred
    /// samples is twelve hundred line marks rebuilt on every reading. At this
    /// width the curves are indistinguishable.
    private static let sampleLimit = 180

    private var samples: [HistorySample] {
        ChartSampling.bucketed(client.history,
                               window: Double(window.rawValue),
                               now: Date().timeIntervalSince1970,
                               limit: Self.sampleLimit)
    }

    var body: some View {
        if client.isConnected {
            content
        } else {
            DaemonMissingNotice()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var content: some View {
        let samples = self.samples
        return VStack(alignment: .leading, spacing: Metrics.gap) {
            if client.snapshot?.fans.isEmpty == false {
                dials(samples).riseIn(0.02)
            } else if client.snapshot != nil {
                // No fans to draw - a MacBook Air. Said once, quietly, instead of an
                // empty row where the dials would be.
                Text(L10n.t("Пассивное охлаждение — в этом Mac нет вентиляторов",
                            "Passive cooling - this Mac has no fans"))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink.opacity(0.5))
                    .riseIn(0.02)
            }
            statsRow.riseIn(0.10)
            chart(samples).riseIn(0.18)
        }
        .padding(.horizontal, Metrics.page)
        .padding(.top, Metrics.gap)
        .padding(.bottom, Metrics.page)
    }

    // MARK: Fans

    /// How long readings can stop before a line breaks.
    private var gap: TimeInterval {
        ChartSampling.breakGap(window: Double(window.rawValue), limit: Self.sampleLimit,
                               pollInterval: client.config?.pollInterval ?? 1)
    }

    private func dials(_ samples: [HistorySample]) -> some View {
        let fans = client.snapshot?.fans ?? []
        return HStack(spacing: Metrics.gap) {
            ForEach(fans) { fan in
                HStack(alignment: .center, spacing: Metrics.inset) {
                    FanDial(rpm: fan.actualRPM, limits: fan.limits, controlled: fan.forced,
                            alert: fan.alerting, size: 108)

                    VStack(alignment: .leading, spacing: 8) {
                        Text(L10n.t("Вентилятор \(fan.index + 1)", "Fan \(fan.index + 1)"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Palette.ink.opacity(0.92))
                            .fixedSize()

                        modeChip(fan).fixedSize()

                        Text(subtitle(for: fan))
                            .font(.system(size: 12))
                            .foregroundStyle(Palette.ink.opacity(0.6))
                            .lineLimit(3)
                    }
                    // The width goes to the words first, and a line too long even so
                    // wraps: held to one, it pushed the page out past the window. Three at
                    // most, or with four fans in a row the cards push the chart out.
                    .layoutPriority(1)

                    // How it has been turning over the chart's own stretch of time: the
                    // two are read together, a hump here under a hump there.
                    VStack(alignment: .trailing, spacing: 6) {
                        Text(L10n.t("до \(Format.rpm(fan.limits.maxRPM)) об/мин",
                                    "up to \(Format.rpm(fan.limits.maxRPM)) rpm"))
                            .font(.system(size: 11))
                            .monospacedDigit()
                            .foregroundStyle(Palette.ink.opacity(0.5))
                            .lineLimit(1)
                        FanSparkline(samples: samples, fan: fan.index, maxRPM: fan.limits.maxRPM, gap: gap,
                                     tint: fan.alerting ? Palette.critical
                                         : fan.forced ? Palette.calm : Palette.ink.opacity(0.45))
                    }
                    // Room for the maximum on one line, where there are only two to a row.
                    .frame(minWidth: fans.count > 2 ? nil : 90, maxWidth: .infinity, maxHeight: .infinity)
                }
                .fixedSize(horizontal: false, vertical: true)
                .card()
            }
        }
    }

    private func modeChip(_ fan: FanReading) -> some View {
        let alerting = fan.alerting
        let controlled = fan.forced
        let label: String = {
            if let failure = fan.failureCaption { return failure }
            if fan.emergency { return L10n.t("аварийный режим", "emergency") }
            switch fan.mode {
            case .auto:  return L10n.t("Система", "System")
            case .fixed: return L10n.t("Фиксировано", "Fixed")
            case .curve: return L10n.t("По кривой", "Curve")
            }
        }()

        // A refused write is the app failing at its one job, and an emergency is a Mac
        // too hot, so they get the alarm colour rather than the grey a fan on auto
        // gets. Taking control is neither, and stays grey.
        let accent: Color = alerting ? Palette.critical
                                     : controlled ? Palette.calm : Palette.ink.opacity(0.66)

        // The chip is the way into that fan's settings: one click lands on the
        // Fans screen with this fan already selected.
        return Button {
            WindowState.shared.fan = fan.index
            WindowState.shared.screen = .fans
        } label: {
          HStack(spacing: 7) {
            if alerting {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Palette.critical)
            } else if controlled && fan.mode == .curve {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Palette.calm)
            }
            Text(label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(
            Capsule().fill(alerting ? Palette.critical.opacity(0.14)
                           : controlled ? Palette.calm.opacity(0.16) : Palette.ink.opacity(0.07))
                .overlay(Capsule().strokeBorder(
                    alerting ? Palette.critical.opacity(0.35)
                    : controlled ? Palette.calm.opacity(0.32) : Palette.ink.opacity(0.14),
                    lineWidth: 0.5))
          )
          .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(L10n.t("Открыть настройки вентилятора", "Open this fan's settings"))
    }

    private func subtitle(for fan: FanReading) -> String {
        // The chip names the emergency itself, unless it has a failure to name.
        if fan.emergency, fan.failureCaption != nil { return L10n.t("аварийный режим", "emergency") }
        // Without this the fan reads "write refused" and "under control" at once.
        if let failure = fan.failureSubtitle { return failure }
        if let temp = fan.drivingTemp, fan.mode == .curve {
            return L10n.t("ведёт \(Format.temperature(temp))", "driven by \(Format.temperature(temp))")
        }
        return fan.mode == .auto ? L10n.t("автоматически", "automatic")
                                 : L10n.t("под управлением", "under control")
    }

    // MARK: Headline temperatures

    private var statsRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(headlineGroups.enumerated()), id: \.offset) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(Palette.ink.opacity(0.1))
                        .frame(width: 0.5, height: 32)
                        .padding(.horizontal, Metrics.inset)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.temperature(item.1))
                        .font(.system(size: 22, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(heatColor(item.1))
                    Text(item.0)
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.ink.opacity(0.6))
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // Its text starts where the other cards' does.
        .padding(.horizontal, Metrics.inset - Metrics.gap)
        .card(padding: Metrics.gap)
    }

    /// One walk over the readings, and each group speaks through its named parts:
    /// the hottest core, GPU cluster or drive, never a probe alias running warm.
    private var headlineGroups: [(String, Double)] {
        SensorCatalog.headlines(client.snapshot?.sensors ?? [],
                                groups: [.cpu, .gpu, .comfort, .storage, .battery])
            .map { ($0.0.shortTitle, $0.1) }
    }

    private var legendTrailing: String? {
        guard overflowCount > 0 else { return nil }
        return L10n.t("ещё \(overflowCount) не поместилось", "\(overflowCount) more won't fit")
    }

    /// Warm only where it means something; everything cool stays neutral so the hot
    /// number is the one that catches the eye.
    private func heatColor(_ temperature: Double) -> Color {
        Palette.warmth(temperature, cool: Palette.ink.opacity(0.92))
    }

    // MARK: Chart

    private func chart(_ samples: [HistorySample]) -> some View {
        let names = SensorCatalog.distinctNames(for: trackedKeys)
        let points = ChartSampling.points(samples, keys: trackedKeys, gap: gap)

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionCaption(text: L10n.t("Температуры, °C", "Temperatures, °C"))
                Spacer(minLength: 12)
                GlassSegmented(
                    items: TimeWindow.allCases.map { .init(value: $0, title: $0.title) },
                    selection: $window,
                    segmentWidth: nil,
                    fontSize: 12
                )
                .fixedSize()
            }
            if points.isEmpty {
                DataHint()
            } else {
                TimeChart(points: points, order: trackedKeys, labels: names, unit: "°C",
                          yDomain: ChartSampling.domain(for: points.map(\.value)), areaUnderFirst: true, gap: gap) {
                    String(format: "%.0f°", $0)
                }
                ChartLegend(names: names,
                            values: trackedKeys.map { client.reading(for: $0) },
                            trailing: legendTrailing) {
                    Format.temperature($0)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .card()
    }
}

struct DataHint: View {
    var body: some View {
        HStack {
            Spacer()
            VStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(L10n.t("Собираю данные…", "Collecting data…"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Palette.ink.opacity(0.45))
            }
            Spacer()
        }
        .frame(minHeight: 180)
    }
}

/// The daemon is the whole engine, so its absence gets a real explanation and a button
/// that installs it, not a spinner that spins forever.
struct DaemonMissingNotice: View {
    @Environment(DaemonInstaller.self) private var installer

    var body: some View {
        DaemonAbsenceReader { absence in
            DaemonAbsenceView(absence: absence) { installer.install() }
        }
    }
}

/// The window's stand-in for a screen while there is no daemon to fill it.
struct DaemonAbsenceView: View {
    let absence: DaemonAbsence
    let install: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: absence == .silent ? "exclamationmark.triangle" : "fan.badge.automatic")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(absence == .silent ? Palette.heat : Palette.ink.opacity(0.55))

            Text(absence.title)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Palette.ink)

            Text(absence.detail)
                .font(.system(size: 12))
                .foregroundStyle(Palette.ink.opacity(0.5))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 430)
                .fixedSize(horizontal: false, vertical: true)

            switch absence {
            case .working, .connecting:
                ProgressView().controlSize(.small)
                    .frame(height: 32)

            case .silent:
                button(L10n.t("Переустановить", "Reinstall"))

            case .failed(let message):
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.critical)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 430)
                button(L10n.t("Установить", "Install"))

            case .notInstalled:
                button(L10n.t("Установить", "Install"))
            }
        }
        .riseIn(0.05)
    }

    private func button(_ title: String) -> some View {
        Button(title, action: install)
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .frame(height: 32)
    }
}
