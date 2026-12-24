import SwiftUI
import ServiceManagement
import FanKit

struct SettingsView: View {
    @Environment(DaemonClient.self) private var client
    @Environment(DaemonInstaller.self) private var installer
    @Bindable private var window = WindowState.shared
    @AppStorage(DockPresence.key) private var hidesFromDock = false
    /// The system's to know, not ours to store: it can be switched off in System Settings.
    @State private var loginStatus = LaunchAtLogin.status
    @State private var loginError: String?

    private func configBinding() -> Binding<AppConfig>? {
        guard let current = client.draftConfig ?? client.snapshot?.config else { return nil }
        return Binding(
            get: { client.draftConfig ?? current },
            set: { client.draftConfig = $0; client.commit() }
        )
    }

    /// Four cards two by two, each row as tall as its fuller card. Should they ever outgrow
    /// the window - a long message from the installer, a smaller window - they scroll.
    var body: some View {
        ScrollView {
            VStack(spacing: Metrics.gap) {
                row {
                    Group {
                        if let config = configBinding() {
                            // Nobody to take an edit: it would be shown, and lost.
                            safety(config).disabled(!client.isConnected)
                        } else {
                            daemonMissing
                        }
                    }
                    .settingsCard().riseIn(0.02)
                    glass.settingsCard().riseIn(0.08)
                }
                row {
                    daemon.settingsCard().riseIn(0.14)
                    app.settingsCard().riseIn(0.20)
                }
            }
            .padding(.horizontal, Metrics.page)
            .padding(.top, Metrics.gap)
            .padding(.bottom, Metrics.page)
        }
        .scrollContentBackground(.hidden)
        .scrollBounceBehavior(.basedOnSize)
    }

    /// Two cards side by side, as tall as each other.
    private func row(@ViewBuilder _ cards: () -> some View) -> some View {
        HStack(alignment: .top, spacing: Metrics.gap) { cards() }
            .fixedSize(horizontal: false, vertical: true)
    }

    private func safety(_ config: Binding<AppConfig>) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionCaption(text: L10n.t("Безопасность", "Safety"))
            HeldEdit(config.emergencyTemp) { threshold in
                LabelledSlider(
                    title: L10n.t("Аварийный порог", "Emergency threshold"),
                    valueText: String(format: "%.0f °C", threshold.wrappedValue),
                    value: threshold,
                    range: AppConfig.emergencyRange,
                    step: 1,
                    footnote: L10n.t("Выше этой температуры кривая игнорируется и вентиляторы уходят на максимум.",
                                     "Above this the curve is abandoned and the fans go to full speed."),
                    tint: Palette.heat
                )
            }
            HeldEdit(config.pollInterval) { interval in
                LabelledSlider(
                    title: L10n.t("Интервал опроса", "Sampling interval"),
                    valueText: String(format: L10n.t("%.2f с", "%.2f s"), locale: .current, interval.wrappedValue),
                    value: interval,
                    range: AppConfig.pollRange,
                    step: 0.25
                )
            }
        }
    }

    private var daemonMissing: some View {
        let isInstalled = installer.status == .installed || installer.status == .outdated
        return VStack(alignment: .leading, spacing: 12) {
            SectionCaption(text: L10n.t("Безопасность", "Safety"))
            Text(isInstalled ? L10n.t("Настройки появятся, когда демон ответит.",
                                      "These appear once the daemon answers.")
                             : L10n.t("Настройки появятся, когда демон будет установлен.",
                                      "These appear once the daemon is installed."))
                .font(.system(size: 12))
                .foregroundStyle(Palette.ink.opacity(0.5))
        }
    }

    private var isDefaultGlass: Bool {
        abs(window.frost - GlassStyle.defaultFrost) < 0.001 && abs(window.tint - GlassStyle.defaultTint) < 0.001
    }

    private var glass: some View {
        VStack(alignment: .leading, spacing: 18) {
            // The reset rides over the caption's row rather than in it, so its taller
            // type does not push this card's content below the one beside it.
            SectionCaption(text: L10n.t("Стекло", "Glass"))
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .trailing) {
                    // Only offered once the dials have actually been moved: a reset that
                    // is always there invites a press that does nothing.
                    if !isDefaultGlass {
                        Button(L10n.t("Сбросить", "Reset")) {
                            withAnimation(.easeOut(duration: 0.25)) {
                                window.frost = GlassStyle.defaultFrost
                                window.tint = GlassStyle.defaultTint
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.calm)
                        .transition(.opacity)
                    }
                }
                .animation(.easeOut(duration: 0.2), value: isDefaultGlass)
            LabelledSlider(
                title: L10n.t("Матовость", "Frost"),
                valueText: "\(Int(window.frost * 100)) %",
                value: $window.frost, range: GlassStyle.frostRange, step: nil
            )
            LabelledSlider(
                title: L10n.t("Тон", "Tone"),
                valueText: window.tint == 0 ? L10n.t("ровно", "neutral") : String(format: "%+.0f %%", window.tint * 100)
                    .replacingOccurrences(of: "-", with: "\u{2212}"),
                value: $window.tint, range: GlassStyle.tintRange, step: nil,
                footnote: L10n.t("Регулирует подложку окна. Карточки всегда прозрачные.",
                                 "Adjusts the window backing. The cards stay clear.")
            )
        }
    }

    private var app: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionCaption(text: L10n.t("Приложение", "The app"))
            SettingsToggle(
                title: L10n.t("Открывать при входе в систему", "Open at login"),
                note: L10n.t("Только значок в строке меню, без окна.", "Just the menu bar item, with no window."),
                isOn: Binding(get: { loginStatus == .enabled || loginStatus == .requiresApproval }, set: setLogin))
            if loginStatus == .requiresApproval {
                HStack(spacing: 10) {
                    Text(L10n.t("macOS ждёт разрешения в объектах входа.", "macOS is waiting for approval in Login Items."))
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.heat)
                    Button(L10n.t("Открыть", "Open")) { SMAppService.openSystemSettingsLoginItems() }
                        .buttonStyle(.glass)
                        .controlSize(.small)
                }
            }
            if let loginError {
                Text(loginError).font(.system(size: 12)).foregroundStyle(Palette.critical)
                    .fixedSize(horizontal: false, vertical: true)
            }
            SettingsToggle(
                title: L10n.t("Убирать из Дока, когда окно закрыто", "Hide from the Dock while the window is closed"),
                note: L10n.t("GlassFan остаётся в строке меню.", "GlassFan stays in the menu bar."),
                isOn: $hidesFromDock)
                .onChange(of: hidesFromDock) { DockPresence.settingChanged() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = LaunchAtLogin.status
        }
    }

    private func setLogin(_ on: Bool) {
        do {
            try LaunchAtLogin.set(on)
            loginError = nil
        } catch {
            loginError = error.localizedDescription
        }
        loginStatus = LaunchAtLogin.status
    }

    private var daemon: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionCaption(text: L10n.t("Управление вентиляторами", "Fan control"))
            switch installer.status {
            case .installed:
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color(red: 0.20, green: 0.79, blue: 0.54))
                    Text(L10n.t("Установлено · запускается вместе с системой",
                                "Installed · starts with the system"))
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink.opacity(0.88))
                }
                HStack(spacing: 10) {
                    Button(L10n.t("Переустановить", "Reinstall")) { installer.install() }
                        .buttonStyle(.glass)
                    Button(L10n.t("Удалить", "Remove")) { installer.uninstall() }
                        .buttonStyle(.glass)
                }
            case .outdated:
                HStack(spacing: 10) {
                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                        .foregroundStyle(Palette.heat)
                    Text(L10n.t("Установлен старый демон · в приложении новее",
                                "An older daemon is installed · this app carries a newer one"))
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.ink.opacity(0.88))
                }
                Text(L10n.t("Логика управления живёт в демоне, так что без обновления новые возможности не действуют.",
                            "The control logic lives in the daemon, so until it is updated the new behaviour does not apply."))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
                Button(L10n.t("Обновить", "Update")) { installer.install() }
                    .buttonStyle(.glassProminent)
            case .working(let job):
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(DaemonAbsence.working(job).title)
                        .font(.system(size: 12)).foregroundStyle(Palette.ink.opacity(0.6))
                }
            case .failed(let message):
                Text(message).font(.system(size: 12)).foregroundStyle(Palette.critical)
                Button(L10n.t("Повторить", "Try again")) { installer.retry() }
                    .buttonStyle(.glassProminent)
            case .notInstalled:
                Text(L10n.t("Не установлено. Без этого приложение не видит ни датчиков, ни вентиляторов.",
                            "Not installed. Without it the app can see neither sensors nor fans."))
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
                Button(L10n.t("Установить", "Install")) { installer.install() }
                    .buttonStyle(.glassProminent)
            }
            if client.isConnected, client.snapshot?.fans.isEmpty == false { release }
            Spacer(minLength: 0)
            if client.isConnected, let snapshot = client.snapshot {
                HStack(spacing: 16) {
                    Text(L10n.t("Демон \(snapshot.daemonVersion)", "Daemon \(snapshot.daemonVersion)"))
                    Text(L10n.t("Датчиков: \(snapshot.sensors.count)", "Sensors: \(snapshot.sensors.count)"))
                    Text(L10n.t("Вентиляторов: \(snapshot.fans.count)", "Fans: \(snapshot.fans.count)"))
                }
                .font(.system(size: 12))
                .monospacedDigit()
                .foregroundStyle(Palette.ink.opacity(0.5))
            }
        }
    }

    private var release: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                client.releaseAll()
            } label: {
                Label(L10n.t("Отпустить все вентиляторы", "Release all fans"),
                      systemImage: "arrow.uturn.backward")
            }
            .buttonStyle(.glass)
            .foregroundStyle(Palette.critical)
            Text(L10n.t("Если что-то не так: все вентиляторы в авто, управление\u{00A0}— системе.",
                        "If something looks wrong: every fan back on auto, the system in charge."))
                .font(.system(size: 12))
                .foregroundStyle(Palette.ink.opacity(0.5))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A switch with what it does under it.
private struct SettingsToggle: View {
    let title: String
    let note: String
    @Binding var isOn: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 13))
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(Palette.ink.opacity(0.55))
            }
            Spacer(minLength: 0)
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

private extension View {
    /// A settings section: content from the top-left, as tall as its row.
    func settingsCard() -> some View {
        self.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .card()
    }
}
