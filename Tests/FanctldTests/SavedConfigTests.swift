import Foundation
import Testing
import FanKit
@testable import fanctld

/// What the daemon makes of a config file that does not fit. Serialised, because the
/// path of the file is the daemon's own and there is one of it.
@Suite("The daemon's saved config", .serialized)
final class SavedConfigTests {
    private let path = NSTemporaryDirectory() + "gf-config-\(UUID().uuidString.prefix(8)).json"
    private let previous = Daemon.configPath

    init() { Daemon.configPath = path }

    deinit {
        Daemon.configPath = previous
        try? FileManager.default.removeItem(atPath: path)
        try? FileManager.default.removeItem(atPath: path + ".unreadable")
    }

    @Test("a config that cannot be read is kept beside the one that will replace it")
    func keepsUnreadable() throws {
        let saved = Data(#"{"fans": [{"id": 0, "mode": "curve""#.utf8)
        try saved.write(to: URL(fileURLWithPath: path))

        #expect(Daemon.loadConfig(fanCount: 2) == .default(fanCount: 2))
        #expect(FileManager.default.contents(atPath: path + ".unreadable") == saved)
    }

    @Test("a fan that did not answer at this start does not cost it its settings")
    func keepsMissingFan() throws {
        var config = AppConfig.default(fanCount: 2)
        config.fans[1].fixedRPM = 3210
        try JSONEncoder().encode(config).write(to: URL(fileURLWithPath: path))

        #expect(Daemon.loadConfig(fanCount: 1) == config)
        #expect(Daemon.loadConfig(fanCount: 0) == config)
    }
}
