import AppKit
import SwiftUI
import FanKit

/// The item in the menu bar and the panel under it: the hottest sensor, nothing else, and
/// the rest a click away.
///
/// SwiftUI's `MenuBarExtra` gives the menu bar its label again at every update anywhere in
/// the app, changed or not, and macOS draws the item anew each time, five milliseconds of
/// it. Scrolling the sensors did that on every frame, and ran at 80 a second for it. This
/// one touches the menu bar when the number changes.
@MainActor
final class MenuBarItem: NSObject {
    static let shared = MenuBarItem()

    private var client: DaemonClient?
    private var installer: DaemonInstaller?
    private var item: NSStatusItem?
    private var panel: NSPanel?
    private var clicksElsewhere: Any?

    func install(client: DaemonClient, installer: DaemonInstaller) {
        guard item == nil else { return }
        self.client = client
        self.installer = installer
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.item = item
        if !systemOpensPanel(of: item) {
            item.button?.target = self
            item.button?.action = #selector(toggle)
            item.button?.sendAction(on: .leftMouseDown)
        }
        refresh()
        reopenForMeasurement()
    }

    /// Off `headline` rather than the whole reading: this is on screen whatever the window
    /// is doing, and the rest is held back while nobody is looking at it.
    private func refresh() {
        guard let client, let button = item?.button else { return }
        let (symbol, temperature, spoken) = withObservationTracking {
            Self.label(for: client)
        } onChange: {
            Task { @MainActor in MenuBarItem.shared.refresh() }
        }
        guard button.image == nil || (symbol, temperature) != shown else { return }
        shown = (symbol, temperature)
        button.image = Self.render(symbol: symbol, temperature: temperature)
        button.setAccessibilityLabel(spoken)
    }

    /// With the daemon silent a dash takes the number's place: the last one would stay for
    /// hours, whatever the Mac did, and without one the items beside this would move.
    static func label(for client: DaemonClient) -> (symbol: String, temperature: String?, spoken: String) {
        let temperature = client.headline.hottest.map(Format.temperature)
        guard client.isConnected, !client.readingsStopped else {
            return ("exclamationmark.triangle", temperature.map { _ in "—" },
                    L10n.t("GlassFan, нет связи", "GlassFan, offline"))
        }
        return (client.headline.hasFans ? "fan" : "thermometer.medium", temperature,
                temperature.map { "GlassFan, \($0)" } ?? "GlassFan")
    }

    private var shown: (String, String?) = ("", nil)

    /// The label drawn as a picture. The menu bar sets a title in its own font, digits
    /// proportional, and lays the items out by width - so a reading going from 70 to 71
    /// nudged every item after it. Drawn here, the digits are fixed-width and the number
    /// keeps the width of its widest likely value, so it changes in place. A template, so
    /// the menu bar colours it as it would its own text.
    private static func render(symbol: String, temperature: String?) -> NSImage {
        let content = HStack(spacing: 4) {
            ZStack {
                // The warning is a hair narrower than the fan whose place it takes.
                if symbol == "exclamationmark.triangle" { FanGlyph().hidden() }
                if symbol == "fan" { FanGlyph() } else { Image(systemName: symbol) }
            }
            if let temperature {
                ZStack(alignment: .trailing) {
                    Text("88°").hidden()
                    Text(temperature)
                }
            }
        }
        .font(.system(size: NSFont.menuBarFont(ofSize: 0).pointSize))
        .monospacedDigit()
        .foregroundStyle(.black)
        .padding(.vertical, 1)
        let renderer = ImageRenderer(content: content)
        renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
        let image = renderer.nsImage ?? NSImage()
        image.isTemplate = true
        return image
    }

    // MARK: The panel

    /// macOS 27 opens and closes the panel itself, as it does a menu, and lights the item
    /// while it is open. Before that both are the button's to do.
    private func systemOpensPanel(of item: NSStatusItem) -> Bool {
        #if compiler(>=6.4)
        if #available(macOS 27, *) {
            item.expandedInterfaceDelegate = self
            return true
        }
        #endif
        return false
    }

    @objc private func toggle() {
        guard panel == nil else { return hide() }
        show()
        // After the click, which ends by putting the highlight out.
        DispatchQueue.main.async { [weak self] in self?.item?.button?.highlight(self?.panel != nil) }
    }

    /// Puts the panel away, whoever opened it.
    func dismiss() {
        #if compiler(>=6.4)
        if #available(macOS 27, *), let session = item?.expandedInterfaceSession { return session.cancel() }
        #endif
        hide()
    }

    /// Made anew each time: a hidden one would go on drawing every reading.
    private func show() {
        guard panel == nil, let client, let installer else { return }
        // While this is open it is looking at the full reading, which is otherwise held
        // back whenever the window cannot be seen.
        client.panelIsOpen = true

        let panel = MenuPanel(contentRect: .zero, styleMask: [.nonactivatingPanel, .fullSizeContentView],
                              backing: .buffered, defer: true)
        panel.level = .popUpMenu
        panel.collectionBehavior = .canJoinAllApplications
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        self.panel = panel

        let host = NSHostingView(rootView: MenuBarPanel()
            .environment(client)
            .environment(installer)
            .fixedSize()
            // The daemon coming or going changes what is in it.
            .onGeometryChange(for: CGSize.self, of: \.size) { [weak self] in self?.place(size: $0) })
        let glass = NSGlassEffectView()
        glass.cornerRadius = MenuPanel.radius
        glass.contentView = host
        panel.contentView = glass
        place(size: host.fittingSize)
        panel.makeKeyAndOrderFront(nil)

        clicksElsewhere = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            self?.leave()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(leave),
                                               name: NSWindow.didResignKeyNotification, object: panel)
    }

    /// Attention went elsewhere. A click on the item itself is not that: it closes the
    /// panel on its own, and closed before it, the panel would open again.
    @objc private func leave() {
        guard item?.button?.window?.frame.contains(NSEvent.mouseLocation) != true else { return }
        dismiss()
    }

    /// Under the item, from its left edge, or as near to it as the screen allows.
    private func place(size: CGSize) {
        guard let panel, let anchor = item?.button?.window else { return }
        let right = (anchor.screen ?? NSScreen.main)?.visibleFrame.maxX ?? .infinity
        panel.setFrame(NSRect(x: min(anchor.frame.minX, right - size.width), y: anchor.frame.minY - 2 - size.height,
                              width: size.width, height: size.height), display: true)
    }

    private func hide(animated: Bool = false) {
        guard let panel else { return }
        self.panel = nil
        client?.panelIsOpen = false
        item?.button?.highlight(false)
        clicksElsewhere.map(NSEvent.removeMonitor)
        clicksElsewhere = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: panel)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.15 : 0
            panel.animator().alphaValue = 0
        } completionHandler: {
            MainActor.assumeIsolated { panel.orderOut(nil) }
        }
    }

    /// Measurement hook for the panel's "Open window": reopens a closed window after the
    /// test has moved focus to another app.
    private func reopenForMeasurement() {
        guard let delay = ProcessInfo.processInfo.environment["GLASSFAN_REOPEN_AFTER"].flatMap(Double.init) else { return }
        Task {
            try? await Task.sleep(for: .seconds(delay))
            Diagnostics.log("[reopen] before: " + MainWindowOpener.describe())
            MainWindowOpener.open()
            try? await Task.sleep(for: .seconds(1))
            Diagnostics.log("[reopen] after:  " + MainWindowOpener.describe())
        }
    }
}

#if compiler(>=6.4)
@available(macOS 27, *)
extension MenuBarItem: @MainActor NSStatusItemExpandedInterfaceDelegate {
    func statusItem(_ statusItem: NSStatusItem, didBegin expandedInterfaceSession: NSStatusItemExpandedInterfaceSession) {
        show()
    }

    func statusItemDidEndExpandedInterfaceSession(_ statusItem: NSStatusItem, animated: Bool) {
        hide(animated: animated)
    }
}
#endif

/// The dial in small, in the one ink the menu bar has: the light on each blade's leading edge,
/// the glass faint behind it, and the middle left empty. Swept as `GlassBlades` are, but six,
/// for seven run together at this size.
private struct FanGlyph: View {
    var body: some View {
        Canvas { context, size in
            context.translateBy(x: size.width / 2, y: size.height / 2)
            let pen = StrokeStyle(lineWidth: 1.5, lineCap: .round)
            for _ in 0..<6 {
                var glass = context
                glass.opacity = 0.07
                for step in 1...6 { glass.stroke(edge(Double(step) / 6), with: .foreground, style: pen) }
                context.stroke(edge(0), with: .foreground, style: pen)
                context.rotate(by: .degrees(60))
            }
        }
        // As wide as the system's own fan, so that the items beside it stay put.
        .frame(width: 17, height: 16)
    }

    /// The leading edge, or a line that far back across the blade.
    private func edge(_ back: Double) -> Path {
        Path { path in
            path.addLines(stride(from: 0.0, through: 1, by: 0.1).map { t in
                let r = 3.3 + 3.4 * t, angle = 0.2 - 0.95 * pow(t, 1.5) - back * (0.55 - 0.1 * t)
                return CGPoint(x: r * sin(angle), y: -r * cos(angle))
            })
        }
    }
}

/// Without a title bar a window will not take the keyboard unless it says it will.
private final class MenuPanel: NSPanel {
    static let radius: CGFloat = 16

    override var canBecomeKey: Bool { true }

    /// Escape.
    override func cancelOperation(_ sender: Any?) { MenuBarItem.shared.dismiss() }

    /// The shape its shadow is cast from: glass does not count, and the shadow of a square
    /// showed past the round corners. AppKit's own question, which SwiftUI's panel answers
    /// the same way; if it is ever not asked, the square is back and nothing else.
    @objc(_cornerMask) private func cornerMask() -> NSImage {
        let r = Self.radius
        let mask = NSImage(size: NSSize(width: 2 * r + 1, height: 2 * r + 1), flipped: false) {
            NSBezierPath(roundedRect: $0, xRadius: r, yRadius: r).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: r, left: r, bottom: r, right: r)
        mask.resizingMode = .stretch
        return mask
    }
}
