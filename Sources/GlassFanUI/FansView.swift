import SwiftUI
import FanKit

struct FansView: View {
    @Environment(DaemonClient.self) private var client
    @Environment(DaemonInstaller.self) private var installer
    private var window: WindowState { .shared }
    @State private var hoveredFan: Int?
    /// Per fan, which of its curves is being edited.
    @State private var editingCurve: [Int: Int] = [:]

    private var fans: [FanReading] { client.snapshot?.fans ?? [] }
    private var fan: FanReading? { fans.first { $0.index == window.fan } ?? fans.first }
    /// Empty on a Mac that reports no setpoints, and on a daemon too old to send them.
    private var zoneTargets: [SMCZoneTarget] {
        guard let snapshot = client.snapshot else { return [] }
        return snapshot.smcZoneTargets ?? []
    }

    var body: some View {
        if !client.isConnected {
            DaemonMissingNotice().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if client.snapshot == nil {
            DataHint()
        } else if fans.isEmpty {
            NoFansNotice().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HStack(alignment: .top, spacing: Metrics.gap) {
                sidebar.riseIn(0.02)
                if let fan { detail(fan).riseIn(0.10) }
            }
            .padding(.horizontal, Metrics.page)
            .padding(.top, Metrics.gap)
            .padding(.bottom, Metrics.page)
        }
    }

    // MARK: Fan picker

    /// Scrolls once it outgrows the window: three curve groups and, on an M3 Pro, the
    /// SMC's zone targets under them are taller than the window's height.
    private var sidebar: some View {
        ScrollView(.vertical, showsIndicators: false) { sidebarContent }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: Self.sidebarWidth)
    }

    private static let sidebarWidth: CGFloat = 240

    private var sidebarContent: some View {
        VStack(spacing: Metrics.gap) {
            ForEach(fans) { item in
                fanRow(item)
            }
            if let fan, fans.count > 1 || settings(for: fan).mode == .curve {
                everyFan(fan)
            }
            if let fan, settings(for: fan).mode == .curve {
                CurveGroups(curves: binding(for: fan).curves,
                            editing: editingBinding(for: fan),
                            driving: fan.drivingCurve,
                            drivingTemp: fan.drivingTemp,
                            maxRPM: fan.limits.maxRPM)
            }
            if !zoneTargets.isEmpty {
                smcTargetBox(zoneTargets)
            }
        }
        .frame(width: Self.sidebarWidth)
    }

    /// What applies to all the fans at once: the profile, and whether they share settings.
    private func everyFan(_ fan: FanReading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if settings(for: fan).mode == .curve, installer.status != .outdated {
                ProfilePicker()
                if let note = client.config?.profile.note {
                    Text(note)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.ink.opacity(0.5))
                }
            }
            if fans.count > 1 {
                HStack(spacing: 8) {
                    Text(L10n.t("Все вентиляторы вместе", "All fans together"))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.ink.opacity(0.85))
                    Spacer(minLength: 0)
                    Toggle(L10n.t("Все вентиляторы вместе", "All fans together"), isOn: Binding(
                        get: { window.fansLinked },
                        set: { on in
                            window.fansLinked = on
                            // Together from now on starts with the one being looked at.
                            if on { apply(settings(for: fan), to: fan) }
                        }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                }
                .help(L10n.t("Настройки этого вентилятора — и остальным, обороты в доле от максимума каждого",
                             "This fan's settings go to the others too, speeds in proportion to each one's maximum"))
            }
        }
        .card(padding: 14)
    }

    /// What the SMC's own control is aiming for, whether or not we are holding the
    /// fans somewhere else.
    ///
    /// Beside the fans rather than on one of them: a zone is an engine, not a fan.
    /// On the M3 Pro, loading each engine alone showed one zone following the CPU and
    /// the other the GPU; that the count matches the number of fans is a coincidence.
    private func smcTargetBox(_ targets: [SMCZoneTarget]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionCaption(text: L10n.t("Автоматика SMC", "SMC's own control"))
            ForEach(targets) { target in
                HStack(spacing: 6) {
                    Text(SensorCatalog.smcZoneName(target.zone))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.ink.opacity(0.55))
                    Spacer(minLength: 0)
                    Text(Format.temperature(target.target))
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(Palette.ink.opacity(0.8))
                }
            }
            Text(L10n.t("Температура, к которой ведёт штатное управление",
                        "What the automatic control steers towards"))
                .font(.system(size: 11))
                .foregroundStyle(Palette.ink.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
        .card(padding: 14)
    }

    private func fanRow(_ item: FanReading) -> some View {
        let isSelected = item.index == (fan?.index ?? -1)
        return Button { window.fan = item.index } label: {
            HStack(spacing: Metrics.gap) {
                FanDial(rpm: item.actualRPM, limits: item.limits, controlled: item.forced,
                        alert: item.alerting,
                        size: 52, showsCaption: false, showsValue: false)
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.t("Вентилятор \(item.index + 1)", "Fan \(item.index + 1)"))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.ink.opacity(0.6))
                    Text(Format.rpm(item.actualRPM))
                        .font(.system(size: 20, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(item.forced ? Palette.ink : Palette.ink.opacity(0.86))
                    Text(modeCaption(item))
                        .font(.system(size: 12))
                        .foregroundStyle(item.alerting ? Palette.critical
                                         : item.forced ? Palette.calm : Palette.ink.opacity(0.5))
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                    .fill(Palette.ink.opacity(isSelected ? 0.075
                                              : (hoveredFan == item.index ? 0.055 : 0.03)))
                    .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                        .strokeBorder(Palette.ink.opacity(isSelected ? 0.16
                                                          : (hoveredFan == item.index ? 0.12 : 0.07)),
                                      lineWidth: 0.5))
            )
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: fan?.index)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) {
                hoveredFan = inside ? item.index : (hoveredFan == item.index ? nil : hoveredFan)
            }
        }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func modeCaption(_ item: FanReading) -> String {
        if let failure = item.failureCaption { return failure }
        if item.emergency { return L10n.t("аварийный режим", "emergency") }
        switch item.mode {
        case .auto:  return L10n.t("система", "system")
        case .fixed: return L10n.t("фиксировано", "fixed")
        case .curve:
            if let driving = item.drivingCurve, settings(for: item).curves.count > 1 {
                return L10n.t("по кривой \(driving + 1)", "curve \(driving + 1)")
            }
            return L10n.t("по кривой", "curve")
        }
    }

    // MARK: Detail

    private func detail(_ fan: FanReading) -> some View {
        let settingsBinding = binding(for: fan)
        return VStack(alignment: .leading, spacing: Metrics.gap) {
            if installer.status == .outdated {
                // Said where it bites: this is the screen whose settings the old
                // daemon will not honour.
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(Palette.heat)
                    Text(L10n.t("Установлен старый демон — эти настройки применит только новый. Настройки → Обновить.",
                                "An older daemon is installed; only the new one honours these settings. Settings → Update."))
                        .font(.system(size: 11.5))
                        .foregroundStyle(Palette.ink.opacity(0.75))
                    Spacer()
                    Button(L10n.t("Обновить", "Update")) { installer.install() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Palette.heat.opacity(0.10)))
            }
            HStack(spacing: 14) {
                GlassSegmented(
                    items: [
                        .init(value: FanMode.auto, title: L10n.t("Авто", "Auto")),
                        .init(value: FanMode.fixed, title: L10n.t("Фиксировано", "Fixed")),
                        .init(value: FanMode.curve, title: L10n.t("По кривой", "Curve")),
                    ],
                    selection: settingsBinding.mode,
                    segmentWidth: 96,
                    fontSize: 12
                )
                Spacer()
                Text("0 – \(Format.rpm(fan.limits.maxRPM)) " + L10n.t("об/мин", "rpm")
                     + L10n.t(" · минимум SMC \(Format.rpm(fan.limits.minRPM))",
                              " · SMC minimum \(Format.rpm(fan.limits.minRPM))"))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink.opacity(0.6))
            }

            // One container whose size never depends on the mode, so switching modes
            // cannot resize the card and shove the control that was just clicked.
            ZStack {
                switch settingsBinding.wrappedValue.mode {
                case .auto:  autoPanel(fan)
                case .fixed: fixedPanel(fan, settingsBinding)
                case .curve: curvePanel(fan, settingsBinding)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The selector slides and the panel under it used to cut. A short
            // cross-fade ties the two halves of the same gesture together.
            .animation(.easeInOut(duration: 0.2), value: settingsBinding.wrappedValue.mode)

            // Nothing follows a curve in the other modes, so there is nothing to smooth.
            if settingsBinding.wrappedValue.mode == .curve {
                HStack(spacing: 32) {
                    HeldEdit(settingsBinding.hysteresis) { hysteresis in
                        LabelledSlider(
                            title: L10n.t("Гистерезис", "Hysteresis"),
                            valueText: String(format: "%.0f °C", hysteresis.wrappedValue),
                            value: hysteresis, range: 0...10, step: nil
                        )
                    }
                    HeldEdit(settingsBinding.smoothing) { smoothing in
                        LabelledSlider(
                            title: L10n.t("Сглаживание", "Smoothing"),
                            valueText: String(format: "%.0f %%", smoothing.wrappedValue * 100),
                            value: smoothing, range: 0...0.95, step: nil
                        )
                    }
                }
                .card()
            }
        }
    }

    /// Nothing to set here, so it shows what the system has been doing with the fan.
    private func autoPanel(_ fan: FanReading) -> some View {
        let window: TimeInterval = 1800
        let samples = ChartSampling.bucketed(client.history, window: window,
                                             now: Date().timeIntervalSince1970, limit: 240)
        return VStack(alignment: .leading, spacing: 4) {
            Text(L10n.t("Вентилятором управляет система", "The system is in charge of this fan"))
                .font(.system(size: 13))
                .foregroundStyle(Palette.ink.opacity(0.85))
            Text(L10n.t("Обороты за последние 30 минут", "Its speed over the last 30 minutes, rpm"))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Palette.ink.opacity(0.5))
            FanSparkline(samples: samples, fan: fan.index, maxRPM: fan.limits.maxRPM,
                         gap: ChartSampling.breakGap(window: window, limit: 240,
                                                     pollInterval: client.config?.pollInterval ?? 1),
                         tint: Palette.ink.opacity(0.5))
                .background {
                    // Stopped, half and full speed, to read the line against.
                    VStack(spacing: 0) {
                        speedLine(fan.limits.maxRPM)
                        Spacer(minLength: 0)
                        speedLine(fan.limits.maxRPM / 2)
                        Spacer(minLength: 0)
                        speedLine(0)
                    }
                }
                .padding(.top, 24)
        }
        .padding(Metrics.inset)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(panelBackground)
    }

    private func speedLine(_ rpm: Double) -> some View {
        Rectangle().fill(Palette.ink.opacity(0.08)).frame(height: 1)
            .overlay(alignment: .bottomLeading) {
                Text(Format.rpm(rpm))
                    .font(.system(size: 10))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink.opacity(0.4))
                    .fixedSize()
                    .padding(.bottom, 3)
            }
    }

    private func fixedPanel(_ fan: FanReading, _ settings: Binding<FanSettings>) -> some View {
        HeldEdit(settings.fixedRPM) { rpm in
            VStack(spacing: 22) {
                Spacer()
                Text(Format.rpm(rpm.wrappedValue))
                    .font(.system(size: 56, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                Text(L10n.t("об/мин", "rpm"))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink.opacity(0.4))
                    .offset(y: -18)
                // Rounded in the binding rather than declared as a step, which would
                // have the control draw a tick for every fifty rpm across the range.
                Slider(value: Binding(
                    get: { rpm.wrappedValue },
                    set: { rpm.wrappedValue = ($0 / 50).rounded() * 50 }
                ), in: 0...fan.limits.maxRPM)
                .tint(Palette.calm)
                .accessibilityLabel(L10n.t("Обороты", "Speed"))
                .accessibilityValue("\(Format.rpm(rpm.wrappedValue)) " + L10n.t("об/мин", "rpm"))
                .padding(.horizontal, 40)
                Spacer()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(panelBackground)
    }

    private func curvePanel(_ fan: FanReading, _ settings: Binding<FanSettings>) -> some View {
        let editing = editingBinding(for: fan)
        let current = settings.wrappedValue.curves[editing.wrappedValue]
        return Group {
            if current.curve.points.isEmpty {
                VStack(spacing: 14) {
                    Text(L10n.t("Кривая ещё не задана", "No curve yet"))
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink.opacity(0.55))
                    Button(L10n.t("Создать кривую", "Create a curve")) {
                        settings.wrappedValue.curves[editing.wrappedValue].curve = .starter(maxRPM: fan.limits.maxRPM)
                        client.commit()
                    }
                    .buttonStyle(.glassProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HeldEdit(settings.curves) { curves in
                    CurveEditor(
                        curves: curves,
                        editing: editing,
                        driving: fan.drivingCurve,
                        curveTemps: settings.wrappedValue.curves.map { rule in
                            rule.sensorKeys.compactMap { client.reading(for: $0) }.max()
                        },
                        limits: fan.limits,
                        currentTemp: fan.drivingTemp,
                        currentRPM: fan.actualRPM,
                        learnedFloor: fan.learnedFloor
                    )
                }
                .padding(16)
            }
        }
        .background(panelBackground)
    }

    /// Which of a fan's curves is being edited, kept per fan and within its curves.
    private func editingBinding(for fan: FanReading) -> Binding<Int> {
        Binding(
            get: { min(editingCurve[fan.index] ?? 0, settings(for: fan).curves.count - 1) },
            set: { editingCurve[fan.index] = $0 }
        )
    }

    private var panelBackground: some View {
        RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
            .fill(Palette.ink.opacity(0.045))
            .overlay(RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
                .strokeBorder(Palette.ink.opacity(0.09), lineWidth: 0.5))
    }

    // MARK: Config plumbing

    private func settings(for fan: FanReading) -> FanSettings {
        client.config?.fans.first { $0.id == fan.index }
            ?? FanSettings(id: fan.index, mode: .auto, fixedRPM: fan.limits.minRPM,
                           sensorKeys: [], curve: FanCurve(points: []),
                           hysteresis: 2, smoothing: FanSettings.defaultSmoothing)
    }

    private func binding(for fan: FanReading) -> Binding<FanSettings> {
        Binding(
            get: { settings(for: fan) },
            set: { apply($0, to: fan) }
        )
    }

    private func apply(_ settings: FanSettings, to fan: FanReading) {
        client.edit { config in
            config.set(settings)
            guard window.fansLinked else { return }
            for other in fans where other.index != fan.index {
                config.set(settings.adapted(to: other.index, from: fan.limits, to: other.limits))
            }
        }
    }
}

struct SensorPicker: View {
    @Environment(DaemonClient.self) private var client
    @Binding var selection: [String]
    @State private var search = ""
    private var filter: SensorFilter {
        get { WindowState.shared.sensorFilter }
        nonmutating set { WindowState.shared.sensorFilter = newValue }
    }

    /// One flat list, so a row can travel between sections with an animation.
    ///
    /// Chosen sensors live at the top, under their own caption, and a sensor
    /// moves there the moment it is ticked - up out of its group, not the list
    /// scrolling to it. Sections were separate `ForEach`es before, and SwiftUI
    /// cannot animate a row from one of those to another; it can only remove it
    /// here and insert it there. A single `ForEach` over rows with stable ids
    /// makes the move a move.
    private enum Row: Identifiable {
        case caption(String, String)
        case sensor(SensorReading)
        var id: String {
            switch self {
            case .caption(let id, _): return "caption:" + id
            case .sensor(let reading): return "sensor:" + reading.key
            }
        }
    }

    /// In the catalogue's fixed order, never by reading: a list that reshuffles as
    /// temperatures move is a list whose next row is not where the pointer is going.
    private var rows: [Row] {
        let chosen = Set(selection)
        var picked: [(SensorInfo, SensorReading)] = []
        var buckets: [SensorGroup: [(SensorInfo, SensorReading)]] = [:]
        for sensor in client.snapshot?.sensors ?? [] {
            let info = SensorCatalog.info(for: sensor.key)
            if !search.isEmpty,
               !info.name.localizedCaseInsensitiveContains(search),
               !sensor.key.localizedCaseInsensitiveContains(search) { continue }
            if chosen.contains(sensor.key) {
                picked.append((info, sensor))
            } else if filter == .all || info.essential || !search.isEmpty {
                // A search looks through everything: typing a key is asking for it.
                buckets[info.group, default: []].append((info, sensor))
            }
        }

        var rows: [Row] = []
        if !picked.isEmpty {
            rows.append(.caption("chosen", L10n.t("Выбрано", "Chosen")))
            rows += picked.sorted { SensorCatalog.precedes($0.0, $1.0) }.map { Row.sensor($0.1) }
        }
        for group in SensorGroup.allCases {
            guard let sensors = buckets[group], !sensors.isEmpty else { continue }
            rows.append(.caption(group.rawValue, group.title))
            rows += sensors.sorted { SensorCatalog.precedes($0.0, $1.0) }.map { Row.sensor($0.1) }
        }
        return rows
    }

    var body: some View {
        VStack(spacing: 0) {
            header

            Rectangle()
                .fill(Palette.ink.opacity(0.08))
                .frame(height: 0.5)

            let rows = self.rows
            if rows.isEmpty {
                empty
            } else {
                list(rows)
            }
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            GlassSearchField(
                placeholder: L10n.t("Поиск датчика", "Search sensors"),
                text: $search
            )

            HStack {
                GlassSegmented(
                    items: [.init(value: SensorFilter.essential, title: SensorFilter.essential.title),
                            .init(value: SensorFilter.all, title: SensorFilter.all.title)],
                    selection: Binding(get: { filter == .all ? .all : .essential },
                                       set: { filter = $0 }).animation(.smooth(duration: 0.3)),
                    segmentWidth: nil,
                    fontSize: 11
                )
                .fixedSize()
                Text(selection.isEmpty
                     ? L10n.t("ничего не выбрано", "none chosen")
                     : L10n.t("выбрано: \(selection.count)", "\(selection.count) chosen"))
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.ink.opacity(0.4))
                    .padding(.leading, 4)
                Spacer()
                if !selection.isEmpty {
                    Button(L10n.t("Снять все", "Clear all")) { selection.removeAll() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.calm)
                }
            }
        }
        .padding(12)
    }

    private var empty: some View {
        VStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .light))
                .foregroundStyle(Palette.ink.opacity(0.25))
            Text(L10n.t("Ничего не нашлось", "Nothing matches"))
                .font(.system(size: 12))
                .foregroundStyle(Palette.ink.opacity(0.4))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func list(_ rows: [Row]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                ForEach(rows) { item in
                    switch item {
                    case .caption(_, let title):
                        SectionCaption(text: title)
                            .padding(.leading, 8)
                            .padding(.top, 12)
                            .padding(.bottom, 4)
                    case .sensor(let sensor):
                        row(sensor)
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.bottom, 12)
            .animation(.spring(response: 0.38, dampingFraction: 0.86), value: selection)
        }
        .scrollContentBackground(.hidden)
    }

    /// The whole row is the hit target, not a checkbox the width of a pea.
    private func row(_ sensor: SensorReading) -> some View {
        let isOn = selection.contains(sensor.key)
        return Button {
            if isOn { selection.removeAll { $0 == sensor.key } }
            else { selection.append(sensor.key) }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(isOn ? Palette.calm : Palette.ink.opacity(0.22))
                    .frame(width: 14)

                Text(SensorCatalog.info(for: sensor.key).name)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink.opacity(isOn ? 0.95 : 0.78))
                    .lineLimit(1)

                Text(sensor.key)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink.opacity(0.4))

                Spacer(minLength: 8)

                Text(Format.temperatureFine(sensor.value))
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink.opacity(0.55))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isOn ? Palette.calm.opacity(0.10) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A Mac with no fan at all - every MacBook Air. "Collecting data" would spin
/// here for ever, waiting for a fan that is not coming.
struct NoFansNotice: View {
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "wind")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Palette.ink.opacity(0.3))
            Text(L10n.t("В этом Mac нет вентиляторов", "This Mac has no fans"))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Palette.ink.opacity(0.88))
            Text(L10n.t("Он охлаждается пассивно — управлять здесь нечем, но все датчики температуры на месте.",
                        "It is cooled passively, so there is nothing to control - but every temperature sensor is still here."))
                .font(.system(size: 12))
                .foregroundStyle(Palette.ink.opacity(0.45))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
                .fixedSize(horizontal: false, vertical: true)
        }
        .riseIn(0.05)
    }
}

