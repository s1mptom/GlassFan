import Foundation
import Testing
@testable import GlassFanUI
@testable import FanKit

@Suite("The window's pages") @MainActor
struct PagesTests {
    private func reading(at time: Double, emergency: Double = 95) -> Snapshot {
        var snapshot = DemoFixture.snapshot()
        snapshot.time = time
        snapshot.config.emergencyTemp = emergency
        return snapshot
    }

    @Test("A page out of sight stands still, and catches up when it is turned to")
    func sleepsAndWakes() {
        let client = DaemonClient()
        client.apply(.snapshot(reading(at: 100)))
        let shown = client.follower(), hidden = client.follower()
        shown.isAwake = true
        client.apply(.snapshot(reading(at: 101)))
        #expect(shown.snapshot?.time == 101)
        #expect(hidden.snapshot?.time == 100)
        hidden.isAwake = true
        #expect(hidden.snapshot?.time == 101)
    }

    @Test("A hidden page takes a new config between readings, and old readings when stale")
    func hearsWhatMatters() {
        let client = DaemonClient()
        client.apply(.snapshot(reading(at: 100)))
        let shown = client.follower(), hidden = client.follower()
        shown.isAwake = true
        client.apply(.snapshot(reading(at: 101, emergency: 88)))
        #expect(hidden.config?.emergencyTemp == 88)
        client.apply(.snapshot(reading(at: 102, emergency: 88)))
        #expect(hidden.snapshot?.time == 101)
        client.apply(.snapshot(reading(at: 102 + DaemonClient.staleAfter, emergency: 88)))
        #expect(hidden.snapshot?.time == 102 + DaemonClient.staleAfter)
    }

    @Test("An edit reaches a hidden page before it is seen, not while it is being made")
    func editsAreShared() {
        let client = DaemonClient()
        client.apply(.snapshot(reading(at: 100)))
        let editing = client.follower(), other = client.follower()
        editing.isAwake = true
        editing.edit { $0.emergencyTemp = 90 }
        #expect(client.config?.emergencyTemp == 90 && editing.config?.emergencyTemp == 90)
        #expect(other.config?.emergencyTemp == 95)
        other.catchUpOnConfig()
        #expect(other.config?.emergencyTemp == 90)
        // Not awake yet, and already edited: the page shows its own edit at once.
        other.edit { $0.emergencyTemp = 91 }
        #expect(other.config?.emergencyTemp == 91 && editing.config?.emergencyTemp == 91)
    }

    @Test("The menu bar's number changes every three seconds at most, and only when it shows")
    func headlineIsCalm() {
        let client = DaemonClient()
        func hottest(_ value: Double, at time: Double) -> Double? {
            var snapshot = reading(at: time)
            snapshot.sensors = [SensorReading(key: "TCMz", value: value)]
            client.apply(.snapshot(snapshot))
            return client.headline.hottest
        }
        #expect(hottest(70.2, at: 100) == 70)
        #expect(hottest(75, at: 101) == 70)
        #expect(hottest(76.6, at: 103) == 77)
    }

    /// The configs that `edits` has the client send, over a socket of the test's own.
    private func configsSent(by edits: (DaemonClient) -> Void) async throws -> [AppConfig] {
        var ends: [Int32] = [0, 0]
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0)
        defer { ends.forEach { close($0) } }
        let client = DaemonClient()
        client.apply(.snapshot(reading(at: 100)))
        client.fd = ends[0]
        edits(client)
        try await Task.sleep(for: .milliseconds(400))
        var bytes = [UInt8](repeating: 0, count: 1 << 20)
        let count = recv(ends[1], &bytes, bytes.count, MSG_DONTWAIT)
        var buffer = NDJSONDecoderBuffer()
        return try buffer.append(Data(bytes.prefix(max(count, 0))), as: ClientCommand.self).compactMap {
            if case .setConfig(let config) = $0 { config } else { nil }
        }
    }

    @Test("A drag's worth of edits goes to the daemon as a few, the last one included")
    func pushesAreSpaced() async throws {
        let sent = try await configsSent { client in
            for step in 1...50 { client.edit { $0.emergencyTemp = 60 + Double(step) / 2 } }
        }
        #expect(sent.map(\.emergencyTemp) == [60.5, 85])
    }

    @Test("A setting changed and changed back is sent both times, past a reading that came between")
    func changedBack() async throws {
        let sent = try await configsSent { client in
            client.edit { $0.emergencyTemp = 70 }
            client.edit { $0.emergencyTemp = 95 }
            client.apply(.snapshot(reading(at: 101)))
            #expect(client.config?.emergencyTemp == 95)
        }
        #expect(sent.map(\.emergencyTemp) == [70, 95])
    }

    @Test("Released fans stay released through an edit made before the next reading")
    func releaseHolds() async throws {
        let sent = try await configsSent { client in
            client.releaseAll()
            #expect(client.config?.fans.map(\.mode) == [.auto, .auto])
            client.edit { $0.emergencyTemp = 90 }
        }
        #expect(sent.last?.emergencyTemp == 90)
        #expect(sent.last?.fans.map(\.mode) == [.auto, .auto])
    }

    @Test("Readings that stop coming are noticed, by the daemon's own interval, and so is the next one")
    func readingsStop() {
        let client = DaemonClient.demo()
        client.apply(.snapshot(reading(at: 100)))
        let now = ProcessInfo.processInfo.systemUptime
        client.checkReadings(at: now + 9)
        #expect(!client.readingsStopped)
        client.checkReadings(at: now + 11)
        #expect(client.readingsStopped)
        var slow = reading(at: 101)
        slow.config.pollInterval = 10
        client.apply(.snapshot(slow))
        #expect(!client.readingsStopped)
        client.checkReadings(at: now + 60)
        #expect(!client.readingsStopped)
    }

    @Test("The menu bar has a dash for the last number once contact is lost")
    func menuBarIsNotStale() {
        let live = DaemonClient.demo(), lost = DaemonClient()
        #expect(MenuBarItem.label(for: lost).temperature == nil)
        for client in [live, lost] { client.apply(.snapshot(reading(at: 100))) }
        #expect(MenuBarItem.label(for: live) == ("fan", "79°", "GlassFan, 79°"))
        let label = MenuBarItem.label(for: lost)
        #expect(label.symbol == "exclamationmark.triangle" && label.temperature == "—")
        live.checkReadings(at: ProcessInfo.processInfo.systemUptime + 11)
        #expect(MenuBarItem.label(for: live) == label)
    }

    @Test("The panel's mode is the one the fans on show share, and none when they differ")
    func panelMode() {
        let fans = (0..<2).map {
            FanReading(index: $0, actualRPM: 0, targetRPM: 0,
                       limits: FanLimits(minRPM: 1350, maxRPM: 5349),
                       mode: .auto, forced: false, drivingTemp: nil, emergency: false)
        }
        var config = AppConfig.default(fanCount: 2)
        #expect(MenuBarPanel.modes(of: fans, in: config) == [.auto])
        config.fans[1].mode = .curve
        #expect(MenuBarPanel.modes(of: fans, in: config) == [.auto, .curve])
        // Settings of a fan that is not there do not count.
        #expect(MenuBarPanel.modes(of: [fans[0]], in: config) == [.auto])
        config.fans[0].mode = .curve
        #expect(MenuBarPanel.modes(of: fans, in: config) == [.curve])
    }

    @Test("The window's settings reach the defaults once, when they have rested")
    func savesAtRest() throws {
        let name = "glassfan.tests.window"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.removePersistentDomain(forName: name)
        let state = WindowState(defaults: defaults)
        #expect(state.screen == .overview && state.frost == GlassStyle.defaultKind.frost)
        state.screen = .sensors
        state.frost = 0.25
        #expect(defaults.object(forKey: GlassStyle.frostKey) == nil)
        state.save()
        let next = WindowState(defaults: defaults)
        #expect(next.screen == .sensors && next.frost == 0.25)
        #expect(next.fan == 0 && next.sensorFilter == .essential && next.sensorsAscend)
        next.fan = 1
        next.sensorFilter = .charted
        next.sensorsAscend = false
        next.save()
        let third = WindowState(defaults: defaults)
        #expect(third.fan == 1 && third.sensorFilter == .charted && !third.sensorsAscend)
        // The dials are saved together: the one left alone would follow the Mac's appearance.
        #expect(defaults.double(forKey: GlassStyle.tintKey) == state.tint)
        // Older versions saved only the one that was moved, and the other's default was this.
        defaults.removeObject(forKey: GlassStyle.frostKey)
        defaults.set(-0.3, forKey: GlassStyle.tintKey)
        let old = WindowState(defaults: defaults)
        #expect(old.frost == 0.5 && old.tint == -0.3)
    }
}
