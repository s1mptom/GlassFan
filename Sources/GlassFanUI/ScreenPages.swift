import SwiftUI

/// The four pages, each a SwiftUI tree of its own, apart from the window's.
///
/// They were a `switch` in the window's own tree. Turning a page built it from nothing, a
/// tenth of a second of the main thread, and had SwiftUI go over the toolbar as well: the
/// tabs were laid out afresh and slid back to their places. Now all four are built once and
/// turning one is hiding a view and showing another, and the toolbar never hears of it.
struct ScreenPages: NSViewRepresentable {
    @Environment(DaemonClient.self) private var client
    @Environment(DaemonInstaller.self) private var installer

    func makeNSView(context: Context) -> PageStack { PageStack(client: client, installer: installer) }

    func updateNSView(_ stack: PageStack, context: Context) { stack.show(WindowState.shared.screen) }

    /// As large as it is offered. Left to work that out, SwiftUI measures the stack, all four
    /// pages of it, whenever anything in one of them moves.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: PageStack, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }
}

private struct ScreenPage: View {
    let screen: Screen

    var body: some View {
        Group {
            switch screen {
            case .overview: OverviewView()
            case .fans:     FansView()
            case .sensors:  SensorsView()
            case .settings: SettingsView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

final class PageStack: NSView {
    private let client: DaemonClient
    private let installer: DaemonInstaller
    private var pages: [Screen: (view: NSView, client: DaemonClient)] = [:]
    private var shown: Screen?
    private var waking: Task<Void, Never>?
    private var preparing: Task<Void, Never>?

    init(client: DaemonClient, installer: DaemonInstaller) {
        self.client = client
        self.installer = installer
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("not in a nib") }

    func show(_ screen: Screen) {
        guard screen != shown else { return }
        let page = page(for: screen)
        page.client.catchUpOnConfig()
        page.view.isHidden = false
        waking?.cancel()
        if let shown, let last = pages[shown] {
            last.view.isHidden = true
            last.client.isAwake = false
            // The page catches up with the readings once the tabs' drop has landed, which
            // takes it a third of a second: drawing one is four frames' work.
            waking = Task {
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { page.client.isAwake = true }
            }
        } else {
            page.client.isAwake = true
        }
        shown = screen
    }

    private func page(for screen: Screen) -> (view: NSView, client: DaemonClient) {
        if let page = pages[screen] { return page }
        let follower = client.follower()
        let view = NSHostingView(rootView: ScreenPage(screen: screen).environment(follower).environment(installer))
        // The window decides the size, and the stack already lies below the toolbar.
        view.sizingOptions = []
        view.safeAreaRegions = []
        view.frame = bounds
        addSubview(view)
        pages[screen] = (view, follower)
        return (view, follower)
    }

    /// Builds the other pages while nothing is going on, so that none is built under a drop.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil, preparing == nil, !Runtime.isPreview else { return }
        preparing = Task { [weak self] in
            for screen in Screen.allCases {
                repeat { try? await Task.sleep(for: .milliseconds(300)) } while NSEvent.pressedMouseButtons != 0
                guard let self else { return }
                guard pages[screen] == nil else { continue }
                let view = page(for: screen).view
                view.layoutSubtreeIfNeeded()
                view.isHidden = true
            }
        }
    }

    /// The hidden pages take the window's new size when it has one, not on the way there.
    override func layout() {
        super.layout()
        for (screen, page) in pages where screen == shown || !inLiveResize { page.view.frame = bounds }
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        needsLayout = true
    }
}
