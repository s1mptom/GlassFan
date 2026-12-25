import AppKit
import Observation
import FanKit

/// Talks to fanctld over its unix socket and keeps the latest state for the UI.
///
/// Reconnects on its own: the daemon can be restarted, updated or stopped underneath
/// the app and the window simply goes quiet and comes back.
@MainActor
@Observable
final class DaemonClient {
    static let socketPath = ProcessInfo.processInfo.environment["GLASSFAN_SOCKET"]
        ?? "/var/run/glassfan.sock"

    /// The snapshot and the history it extends, as one value.
    ///
    /// They were two stored properties, and applying a reading wrote three
    /// times - the snapshot, then an append to the history, then the trim of
    /// its oldest sample - and every write was its own SwiftUI pass: the
    /// overview re-laid out its chart about 2.7 times per one-a-second
    /// reading, measured with `_printChanges`. One stored value, one write,
    /// one pass. The two names below are what everything else reads.
    private struct Feed {
        var snapshot: Snapshot?
        var history: [HistorySample] = []
        var trails: [Int: [FanTrail.Point]] = [:]
    }
    private var feed = Feed() { didSet { passOn() } }
    /// Built while nobody is looking, and handed over the moment somebody is.
    ///
    /// The screens are laid out again for every reading that reaches `feed`, and a
    /// window that is closed, behind another one or on another Space goes on doing it:
    /// measured at four points of a core for the overview, against one and a third for
    /// a screen that draws nothing live. Tearing the screen down instead was worse -
    /// it came back a piece at a time, in front of the user.
    private var held: Feed?
    /// The newest reading, whoever has seen it.
    private var latest: Feed { held ?? feed }

    /// Whether the full reading is worth publishing: the window can be seen, or the
    /// menu bar's panel is open on it.
    private var isWatched: Bool { WindowVisibility.shared.isVisible || panelIsOpen }

    /// Set by the menu bar's panel while it is on screen.
    var panelIsOpen = false {
        didSet { if panelIsOpen { publishHeld() } }
    }

    var snapshot: Snapshot? { feed.snapshot }
    var history: [HistorySample] { feed.history }

    /// Where the fan has been lately, up to where it is now. Nothing until the newest
    /// reading is on it: a fan just put on its curve is not where it left off.
    func trail(of fan: Int) -> [FanTrail.Point] {
        guard let trail = feed.trails[fan], trail.last?.t == feed.snapshot?.time else { return [] }
        return trail
    }

    /// What the menu bar's own label shows. It is on screen whatever the window is
    /// doing, so this is kept fresh even while the rest is held back - and it is a
    /// symbol and a number, not a screen.
    private(set) var headline = Headline()
    @ObservationIgnored private var headlineTime = 0.0

    struct Headline: Equatable {
        var hottest: Double?
        var hasFans = false
    }
    private(set) var isConnected = false { didSet { pages.allObjects.forEach { $0.isConnected = isConnected } } }
    /// Still connected, and the readings have stopped coming: the daemon's loop has stalled,
    /// and what is on screen is old. The pages are not told; the status in the toolbar is.
    private(set) var readingsStopped = false
    @ObservationIgnored private var lastReadingAt = 0.0
    /// When the daemon went quiet: contact lost, or the first attempt refused. Nil
    /// while connected. Tells a restart apart from a daemon that is not coming back.
    private(set) var quietSince: Date? { didSet { pages.allObjects.forEach { $0.quietSince = quietSince } } }

    /// Not private for the tests, which put a socket of their own here.
    @ObservationIgnored var fd: Int32 = -1
    private let historyLimit = 1800

    /// Optimistic overlay while an edit is in flight. The daemon stays the source of
    /// truth: as soon as it confirms (or if it changes the config from elsewhere) the
    /// overlay is dropped, so the UI can never drift away from what is actually running.
    var draftConfig: AppConfig? {
        didSet {
            guard draftConfig != oldValue else { return }
            source?.draftConfig = draftConfig
            // Only the page in sight: a dragged point is an edit per frame, and four pages
            // drawing each of them made it seventeen frames a second.
            for page in pages.allObjects where page.isAwake { page.draftConfig = draftConfig }
        }
    }
    /// The config last sent, awaiting confirmation.
    private var pendingConfig: AppConfig?
    private var pendingSince: Date?
    /// Whether it has changed since it was sent, and the wait until it may be sent again.
    @ObservationIgnored private var hasUnsent = false
    @ObservationIgnored private var pushing: Task<Void, Never>?

    var config: AppConfig? { draftConfig ?? snapshot?.config }

    // MARK: Pages

    /// For a page: the same daemon and the same edits, but a reading that can stand still.
    ///
    /// All the window's pages exist at once, and each is laid out for every reading it gets:
    /// with the three nobody sees following along, the app at rest took eight points of a
    /// core for its usual two to four.
    func follower() -> DaemonClient {
        let page = DaemonClient()
        page.feed = latest
        page.isConnected = isConnected
        page.quietSince = quietSince
        page.draftConfig = draftConfig
        page.source = self
        page.isAwake = false
        pages.add(page)
        return page
    }

    @ObservationIgnored private var source: DaemonClient?
    @ObservationIgnored private let pages = NSHashTable<DaemonClient>.weakObjects()
    /// Whether a page is given readings as they come. Waking, it takes the newest.
    @ObservationIgnored var isAwake = true {
        didSet { if isAwake, !oldValue { catchUp() } }
    }

    private func catchUp() {
        guard let source else { return }
        feed = source.feed
        draftConfig = source.draftConfig
    }

    /// Before the page is seen: readings can wait until it wakes, settings cannot.
    func catchUpOnConfig() {
        if let source, config != source.config { catchUp() }
    }

    /// How old a sleeping page's reading may get, so that what it shows at first is no surprise.
    static let staleAfter: TimeInterval = 30

    private func passOn() {
        let pages = pages.allObjects
        for page in pages where page.isAwake { page.feed = feed }
        // With none awake a page is just being turned, and with a button down something is
        // being dragged: no time to draw another. One a reading, for the same reason.
        guard draftConfig == nil, NSEvent.pressedMouseButtons == 0, pages.contains(where: \.isAwake) else { return }
        pages.first {
            !$0.isAwake && ($0.config != config
                || (feed.snapshot?.time ?? 0) - ($0.feed.snapshot?.time ?? 0) > Self.staleAfter)
        }?.catchUp()
    }

    /// A client holding the fixture instead of a socket, so previews and screenshots
    /// render the same state every time without a daemon running.
    static func demo(connected: Bool = true, alarming: Bool = false, fanless: Bool = false,
                     sleptAt: Int? = nil, curves: Int = 1) -> DaemonClient {
        let client = DaemonClient()
        guard connected else { return client }
        client.feed = demoFeed(DemoFixture.snapshot(alarming: alarming, fanless: fanless, curves: curves),
                               sleptAt: sleptAt)
        client.isConnected = true
        return client
    }

    private static func demoFeed(_ snapshot: Snapshot, sleptAt: Int? = nil) -> Feed {
        // The fixture is another Mac's sensor list, so the catalogue has to be told
        // about it just as a live snapshot would - otherwise a preview renders this
        // machine's layout over the fixture's keys.
        SensorCatalog.configure(snapshot.sensors, engines: snapshot.sensorEngines ?? [:])
        let history = DemoFixture.history(before: snapshot, sleptAt: sleptAt)
        return Feed(snapshot: snapshot, history: history, trails: DemoFixture.trails(history, to: snapshot))
    }

    private(set) var hasStarted = false

    /// Once: the window asks each time it is opened, and a second connection would hand
    /// over every reading twice.
    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        if DemoFixture.isEnabled {
            let curves = Int(ProcessInfo.processInfo.environment["GLASSFAN_DEMO_CURVES"] ?? "") ?? 1
            feed = Self.demoFeed(DemoFixture.snapshot(curves: curves))
            isConnected = true
            return
        }
        WindowVisibility.shared.onBecameVisible = { [weak self] in self?.publishHeld() }
        connect()
        Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.checkReadings()
                if !self.isConnected { self.connect() }
            }
        }
    }

    /// By uptime, which stands still while the Mac sleeps, as the daemon does.
    func checkReadings(at uptime: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        let patience = max(10, (latest.snapshot?.config.pollInterval ?? 1) * 10)
        if isConnected, !readingsStopped, uptime - lastReadingAt > patience { readingsStopped = true }
    }

    private func noteReading() {
        lastReadingAt = ProcessInfo.processInfo.systemUptime
        if readingsStopped { readingsStopped = false }
    }

    private func connect() {
        let socketFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard socketFD >= 0 else { return }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(Self.socketPath.utf8)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: pathBytes) }

        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let result = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(socketFD, $0, size) }
        }
        guard result == 0 else {
            close(socketFD)
            if quietSince == nil { quietSince = Date() }
            return
        }

        var on: Int32 = 1
        setsockopt(socketFD, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))

        fd = socketFD
        isConnected = true
        noteReading()
        quietSince = nil
        send(.hello)

        let thread = Thread { [weak self] in self?.readLoop(socketFD) }
        thread.name = "glassfan.reader"
        thread.start()
    }

    private nonisolated func readLoop(_ socketFD: Int32) {
        var buffer = NDJSONDecoderBuffer()
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let n = recv(socketFD, &chunk, chunk.count, 0)
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                break
            }
            guard let messages = try? buffer.append(Data(chunk.prefix(n)), as: DaemonMessage.self)
            else { continue }
            for message in messages {
                Task { @MainActor [weak self] in self?.apply(message) }
            }
        }
        close(socketFD)
        Task { @MainActor [weak self] in self?.handleDisconnect() }
    }

    private func handleDisconnect() {
        isConnected = false
        fd = -1
        quietSince = Date()
        reconnectSoon()
    }

    /// Looks again every half second for a while after contact is lost.
    ///
    /// A lost connection is nearly always the daemon restarting - an update, a
    /// reinstall - and the new one is listening within a second or two. The
    /// three-second timer left the window without data for up to three seconds
    /// more than that.
    private func reconnectSoon() {
        Task { @MainActor [weak self] in
            for _ in 0..<12 {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !self.isConnected else { return }
                self.connect()
            }
        }
    }

    func apply(_ message: DaemonMessage) {
        switch message {
        case .history(let samples):
            feed.history = samples

        case .snapshot(let snapshot):
            noteReading()
            // The names of parts no table covers are read off the key layout, and
            // the app may well be looking at a Mac it has no table for. Ignored when
            // the list has not changed, so this costs nothing per reading.
            SensorCatalog.configure(snapshot.sensors, engines: snapshot.sensorEngines ?? [:])
            let tracked = Set(snapshot.config.trackedSensors)
                .union(snapshot.config.fans.flatMap(\.allSensorKeys))
            var temps: [String: Double] = [:]
            for sensor in snapshot.sensors where tracked.contains(sensor.key) {
                temps[sensor.key] = sensor.value
            }
            // Built off to the side and written once: see `Feed`.
            var history = latest.history
            history.append(HistorySample(t: snapshot.time, temps: temps,
                                         fanRPM: snapshot.fans.map(\.actualRPM)))
            if history.count > historyLimit {
                history.removeFirst(history.count - historyLimit)
            }
            let fresh = Feed(snapshot: snapshot, history: history,
                             trails: FanTrail.extended(latest.trails, from: latest.snapshot, to: snapshot))
            if isWatched {
                feed = fresh
                held = nil
            } else {
                held = fresh
            }
            // The hottest sensor changes every second, and a changed label costs more than all
            // the rest of a reading: the menu bar draws it again for every one of its copies.
            if headline.hottest == nil || snapshot.time - headlineTime >= 3 {
                headlineTime = snapshot.time
                let next = Headline(hottest: snapshot.sensors.map(\.value).max()?.rounded(),
                                    hasFans: !snapshot.fans.isEmpty)
                if next != headline { headline = next }
            }
            reconcileConfig(with: snapshot.config)

        case .failure:
            break
        }
    }

    func send(_ command: ClientCommand) {
        guard fd >= 0, let data = try? NDJSONEncoder.encode(command) else { return }
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let sent = Darwin.send(fd, raw.baseAddress!.advanced(by: offset), raw.count - offset, 0)
                if sent <= 0 { break }
                offset += sent
            }
        }
    }

    /// Reconciles the optimistic overlay against what the daemon reports.
    private func reconcileConfig(with daemonConfig: AppConfig) {
        guard let pending = pendingConfig else {
            // Nothing in flight: the daemon's copy is the truth.
            draftConfig = nil
            return
        }
        // With an edit still to be sent, a match is a reading from before the last one went: the
        // setting was changed and changed back, and the way back has yet to go out.
        if daemonConfig == pending, !hasUnsent {
            pendingConfig = nil
            pendingSince = nil
            draftConfig = nil
            return
        }
        // A change we never made, or a commit that went missing - either way the
        // daemon wins rather than the UI showing a state nothing is in.
        if let since = pendingSince, Date().timeIntervalSince(since) > 3 {
            pendingConfig = nil
            pendingSince = nil
            draftConfig = nil
        }
    }

    /// Changes the config from what it is now, an edit still in flight included, and
    /// sends it.
    func edit(_ change: (inout AppConfig) -> Void) {
        if let source {
            isAwake = true
            return source.edit(change)
        }
        guard var config else { return }
        change(&config)
        draftConfig = config
        commit()
    }

    /// Pushes the edited config to the daemon, at once or, in the middle of a drag, with the
    /// next push: the daemon writes a file for each, and a drag is an edit per frame.
    func commit() {
        if let source {
            isAwake = true
            return source.commit()
        }
        guard let config = draftConfig else { return }
        pendingConfig = config
        pendingSince = Date()
        hasUnsent = true
        if pushing == nil { push() }
    }

    private func push() {
        pushing = nil
        guard hasUnsent, let pendingConfig else { return }
        hasUnsent = false
        send(.setConfig(pendingConfig))
        pushing = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            self?.push()
        }
    }

    /// Tells the daemon the user has quit, and waits for it to land.
    ///
    /// Blocking, briefly, because the process is about to go: `send` hands the bytes
    /// to the kernel, but an app that terminates in the same breath can have the
    /// socket torn down with the write still in flight, and then the fans stay pinned
    /// after a goodbye that looked like it was sent. A tenth of a second is not felt
    /// at quit and is far longer than a unix socket needs.
    func sayGoodbye() {
        guard fd >= 0 else { return }
        push()
        send(.goodbye)
        Thread.sleep(forTimeInterval: 0.1)
    }

    /// The modes are changed here too. The daemon answers with its next reading, up to ten
    /// seconds away, and an edit made before that would have sent the old modes back.
    func releaseAll() {
        if let source { return source.releaseAll() }
        send(.releaseAll)
        edit { for index in $0.fans.indices { $0.fans[index].mode = .auto } }
    }

    /// Hands over the reading taken while nobody was looking. Called the moment the
    /// window comes back or the panel opens, so what is shown is never a second old
    /// for longer than it takes to draw.
    func publishHeld() {
        guard let held else { return }
        feed = held
        self.held = nil
    }

    // MARK: Convenience for views

    func reading(for key: String) -> Double? {
        snapshot?.sensors.first { $0.key == key }?.value
    }
}
