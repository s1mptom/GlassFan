import SwiftUI
import FanKit

/// Which sensors the list shows.
enum SensorFilter: String, CaseIterable {
    /// The named parts - cores, GPU clusters, memory, heatsinks, drives, battery -
    /// plus anything the user charted. The rest are probes of those same parts,
    /// board diodes and virtual sensors: real, and noise to almost everyone.
    case essential
    case all
    case charted

    var title: String {
        switch self {
        case .essential: return L10n.t("Основные", "Essential")
        case .all:       return L10n.t("Все", "All")
        case .charted:   return L10n.t("На графике", "Charted")
        }
    }
}

/// The column the list is ordered by.
enum SensorSort: String, CaseIterable {
    case importance, key, temperature

    /// Hottest first is what anyone sorting by temperature is after; the others
    /// read top to bottom.
    var ascendingByDefault: Bool { self != .temperature }
}

struct SensorsView: View {
    @Environment(DaemonClient.self) private var client
    @Bindable private var window = WindowState.shared
    @State private var search = ""

    /// Temperature order, taken every few seconds rather than on every reading.
    ///
    /// Sorted live, the list reshuffled every second as two cores traded a tenth
    /// of a degree, and a row moved out from under the pointer on its way to it.
    /// Activity Monitor has the same problem with CPU and solves it the same way:
    /// the order holds still between refreshes.
    @State private var heatRank: [String: Int] = [:]

    /// Only sensors this Mac actually has: a charted key that does not exist here
    /// is not on the chart, and counting it made "charted" a lie.
    private var tracked: Set<String> {
        Set(client.config?.trackedSensors ?? [])
            .intersection((client.snapshot?.sensors ?? []).map(\.key))
    }

    private struct Listing {
        var groups: [(SensorGroup, [SensorReading])] = []
        var shown = 0
        /// Matches the search would find under "All" - offered when the current
        /// filter hides every one of them.
        var hiddenMatches = 0
    }

    /// Buckets, filters and orders the readings in a single pass.
    ///
    /// The order never depends on the readings themselves, except under the
    /// temperature column, and there only through `heatRank`.
    private var listing: Listing {
        let tracked = self.tracked
        var buckets: [SensorGroup: [(SensorInfo, SensorReading)]] = [:]
        var listing = Listing()
        for sensor in client.snapshot?.sensors ?? [] {
            let info = SensorCatalog.info(for: sensor.key)
            if !search.isEmpty,
               !info.name.localizedCaseInsensitiveContains(search),
               !sensor.key.localizedCaseInsensitiveContains(search) { continue }
            let included: Bool
            switch window.sensorFilter {
            case .essential: included = info.essential || tracked.contains(sensor.key)
            case .all:       included = true
            case .charted:   included = tracked.contains(sensor.key)
            }
            guard included else { listing.hiddenMatches += 1; continue }
            buckets[info.group, default: []].append((info, sensor))
            listing.shown += 1
        }

        let ascending = window.sensorsAscend
        let sort = window.sensorSort
        let rank = heatRank
        listing.groups = SensorGroup.allCases.compactMap { group in
            guard let rows = buckets[group], !rows.isEmpty else { return nil }
            let ordered = rows.sorted { a, b in
                switch sort {
                case .importance:
                    return ascending ? SensorCatalog.precedes(a.0, b.0) : SensorCatalog.precedes(b.0, a.0)
                case .key:
                    return ascending ? a.0.key < b.0.key : a.0.key > b.0.key
                case .temperature:
                    // Rank 0 is the hottest. New sensors, not yet ranked, go last
                    // in either direction, in their usual order.
                    let ra = rank[a.0.key] ?? .max, rb = rank[b.0.key] ?? .max
                    if ra != rb {
                        if ra == .max || rb == .max { return ra < rb }
                        return ascending ? ra > rb : ra < rb
                    }
                    return SensorCatalog.precedes(a.0, b.0)
                }
            }
            return (group, ordered.map(\.1))
        }
        return listing
    }

    var body: some View {
        if !client.isConnected {
            DaemonMissingNotice().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let listing = self.listing
            VStack(spacing: Metrics.gap) {
                toolbar(listing).riseIn(0.02)
                VStack(spacing: 0) {
                    columnHeader
                    if listing.groups.isEmpty {
                        noMatches(listing)
                    } else {
                        sensorList(listing.groups)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous))
                .card(padding: 0)
                .riseIn(0.03)
            }
            .padding(.horizontal, Metrics.page)
            .padding(.top, Metrics.gap)
            .padding(.bottom, Metrics.page)
            .task(id: window.sensorSort) { await keepHeatRank() }
        }
    }

    /// Re-ranks by temperature while that column is the sort, every five seconds,
    /// with the rows gliding to their new places.
    private func keepHeatRank() async {
        guard window.sensorSort == .temperature else { return }
        // Straight away when the screen opens already sorted this way.
        if heatRank.isEmpty { heatRank = currentHeatRank() }
        while !Task.isCancelled {
            // Until the first readings arrive there is nothing to rank; look again
            // soon rather than in five seconds.
            try? await Task.sleep(for: .seconds(heatRank.isEmpty ? 0.5 : 5))
            guard !Task.isCancelled else { break }
            let rank = currentHeatRank()
            if rank != heatRank {
                withAnimation(heatRank.isEmpty ? nil : .smooth(duration: 0.45)) { heatRank = rank }
            }
        }
    }

    private func currentHeatRank() -> [String: Int] {
        let ranked = (client.snapshot?.sensors ?? []).sorted { $0.value > $1.value }
        return Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($1.key, $0) })
    }

    private func noMatches(_ listing: Listing) -> some View {
        let chartedEmpty = window.sensorFilter == .charted && search.isEmpty
        return VStack(spacing: 8) {
            Image(systemName: chartedEmpty ? "chart.line.uptrend.xyaxis" : "magnifyingglass")
                .font(.system(size: 24, weight: .light))
                .foregroundStyle(Palette.ink.opacity(0.25))
            Text(chartedEmpty
                 ? L10n.t("На графике пока ничего нет", "Nothing is on the chart yet")
                 : L10n.t("Ничего не нашлось", "Nothing matches"))
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink.opacity(0.6))
            if chartedEmpty {
                Text(L10n.t("Отметьте датчик значком графика слева от названия.",
                            "Mark a sensor with the chart icon to the left of its name."))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink.opacity(0.45))
            } else if listing.hiddenMatches > 0 {
                // The search found something, just not under this filter: say so,
                // instead of "nothing" for a sensor that is one click away.
                Button(L10n.t("Показать среди всех: \(listing.hiddenMatches)",
                              "Show \(listing.hiddenMatches) among all sensors")) {
                    window.sensorFilter = .all
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .padding(.top, 4)
            } else {
                Text(L10n.t("Попробуйте другое название или ключ датчика.",
                            "Try another name, or the sensor key."))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink.opacity(0.45))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .riseIn(0.05)
    }

    private func sensorList(_ groups: [(SensorGroup, [SensorReading])]) -> some View {
        let tracked = self.tracked
        // The chart draws the first of the tracked keys it has colours for, so which
        // ones those are is a property of the list's order, not of the set.
        let charted = Set(ChartSlots.drawn((client.config?.trackedSensors ?? []).filter(tracked.contains)))
        let full = tracked.count >= ChartSlots.limit
        let lines = groups.flatMap { group, sensors in
            [SensorTable.Line(id: "caption \(group)", name: group.title)] + sensors.map { sensor in
                let info = SensorCatalog.info(for: sensor.key)
                return SensorTable.Line(id: sensor.key, name: info.name, essential: info.essential, value: sensor.value,
                                        tracked: tracked.contains(sensor.key), charted: charted.contains(sensor.key),
                                        chartFull: full)
            }
        }
        return SensorTable(lines: lines, toggle: toggleTracking)
    }

    private func toggleTracking(_ key: String) {
        guard var config = client.draftConfig ?? client.snapshot?.config else { return }
        // Checked in the model, not only on the marker: a tick accepted and then not drawn
        // is the bug being fixed.
        guard let updated = ChartSlots.toggling(key, in: config.trackedSensors, present: tracked) else { return }
        config.trackedSensors = updated
        client.draftConfig = config
        client.commit()
    }

    private func toolbar(_ listing: Listing) -> some View {
        let total = client.snapshot?.sensors.count ?? 0
        return HStack(spacing: Metrics.gap) {
            GlassSearchField(
                placeholder: L10n.t("Поиск по \(total) датчикам", "Search \(total) sensors"),
                text: $search
            )

            GlassSegmented(
                items: SensorFilter.allCases.map { .init(value: $0, title: $0.title) },
                selection: $window.sensorFilter,
                segmentWidth: nil,
                fontSize: 12
            )
            .fixedSize()

            Text(L10n.t("\(listing.shown) из \(total)", "\(listing.shown) of \(total)"))
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(Palette.ink.opacity(0.5))
                .contentTransition(.identity)
                .frame(minWidth: 64, alignment: .trailing)
        }
    }

    /// Column titles that sort the list, lined up over the row's own columns.
    /// Clicking the sorted column again reverses it, as in Finder and Activity Monitor.
    private var columnHeader: some View {
        HStack(spacing: SensorTable.spacing) {
            Color.clear.frame(width: SensorTable.markerWidth, height: 1)
            header(L10n.t("Датчик", "Sensor"), sort: .importance)
                .frame(width: SensorTable.nameWidth, alignment: .leading)
            header(L10n.t("Ключ", "Key"), sort: .key)
                .frame(width: SensorTable.keyWidth, alignment: .leading)
            Spacer(minLength: 0)
            header(L10n.t("Температура", "Temperature"), sort: .temperature)
        }
        .padding(.horizontal, Metrics.inset)
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Palette.ink.opacity(0.08)).frame(height: 0.5)
        }
    }

    private func arrow(visible: Bool) -> some View {
        Image(systemName: "chevron.down")
            .font(.system(size: 8, weight: .bold))
            .rotationEffect(.degrees(window.sensorsAscend ? 180 : 0))
            .opacity(visible ? 1 : 0)
    }

    private func header(_ title: String, sort column: SensorSort) -> some View {
        let active = window.sensorSort == column
        return Button {
            withAnimation(.smooth(duration: 0.35)) {
                if active {
                    window.sensorsAscend.toggle()
                } else {
                    // Ranked in the same transaction, so the rows travel straight
                    // to their temperature order instead of via the old one.
                    if column == .temperature { heatRank = currentHeatRank() }
                    window.sensorSort = column
                    window.sensorsAscend = column.ascendingByDefault
                }
            }
        } label: {
            // The arrow sits on the inner side of the title, so a right-aligned
            // title still ends exactly over the numbers beneath it.
            HStack(spacing: 4) {
                if column == .temperature { arrow(visible: active) }
                Text(title.uppercased())
                    .font(.system(size: 11, weight: .medium))
                    .tracking(0.6)
                if column != .temperature { arrow(visible: active) }
            }
            .foregroundStyle(Palette.ink.opacity(active ? 0.75 : 0.45))
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isHeader, .isSelected] : .isHeader)
        .accessibilityHint(L10n.t("Сортировать по этой колонке", "Sort by this column"))
    }
}

extension ChartSlots {
    /// The list after ticking or unticking `key`, with the room counted among the ticked
    /// sensors this Mac has: another Mac's keys filled the chart with lines nobody could
    /// see or remove. They stay in the list all the same - a sensor may miss one reading
    /// and be back at the next.
    static func toggling(_ key: String, in tracked: [String], present: Set<String>) -> [String]? {
        if tracked.contains(key) { return toggling(key, in: tracked) }
        return toggling(key, in: tracked.filter(present.contains)) == nil ? nil : tracked + [key]
    }
}
