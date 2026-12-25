import SwiftUI

/// What the window goes by: the screen on show, the two glass dials, and what was chosen on
/// the pages.
///
/// Not `@AppStorage`. SwiftUI answers a write to the defaults by going over every view that
/// keeps anything there, and with four pages built that took the tabs' drop three frames out
/// of its landing, and gave a dial under the finger 25 frames a second. So the values live
/// here and are saved once they have rested.
@MainActor
@Observable
final class WindowState {
    static let shared = WindowState()

    /// Remembered between launches, so the app reopens where it was left.
    var screen: Screen { didSet { keep(screen.rawValue, Screen.storageKey) } }
    var frost: Double { didSet { keepGlass() } }
    var tint: Double { didSet { keepGlass() } }
    /// Under the veils lies the system's glass, and not the window's blur.
    var lens: Bool { didSet { keep(lens, GlassStyle.lensKey) } }
    /// Which fan the Fans screen shows: the overview points it at one before turning to it.
    var fan: Int { didSet { keep(fan, "fans.selected") } }
    /// One set of settings for every fan, each at its own maximum.
    var fansLinked: Bool { didSet { keep(fansLinked, "fans.linked") } }
    /// Shared by the Sensors screen and the sensor picker, so "All" means all in both.
    var sensorFilter: SensorFilter { didSet { keep(sensorFilter.rawValue, "sensors.filter") } }
    var sensorSort: SensorSort { didSet { keep(sensorSort.rawValue, "sensors.sort") } }
    var sensorsAscend: Bool { didSet { keep(sensorsAscend, "sensors.ascending") } }

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var unsaved: [String: Any] = [:]
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        screen = defaults.string(forKey: Screen.storageKey).flatMap(Screen.init) ?? .overview
        let number = { (key: String, fallback: Double) in
            defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key)
        }
        let glass = GlassStyle.defaultKind
        // One dial saved alone is an older version's: the other stood at that version's default.
        let old = (defaults.object(forKey: GlassStyle.frostKey) == nil) != (defaults.object(forKey: GlassStyle.tintKey) == nil)
        frost = number(GlassStyle.frostKey, old ? 0.5 : glass.frost)
        tint = number(GlassStyle.tintKey, old ? (glass == .night ? -0.5 : 0.5) : glass.tint)
        lens = defaults.bool(forKey: GlassStyle.lensKey)
        fan = defaults.integer(forKey: "fans.selected")
        fansLinked = defaults.bool(forKey: "fans.linked")
        sensorFilter = defaults.string(forKey: "sensors.filter").flatMap(SensorFilter.init) ?? .essential
        sensorSort = defaults.string(forKey: "sensors.sort").flatMap(SensorSort.init) ?? .importance
        sensorsAscend = defaults.object(forKey: "sensors.ascending") == nil || defaults.bool(forKey: "sensors.ascending")
    }

    /// Both dials whichever moved: the one left alone must not follow the next default.
    private func keepGlass() {
        keep(frost, GlassStyle.frostKey)
        keep(tint, GlassStyle.tintKey)
    }

    private func keep(_ value: Any, _ key: String) {
        unsaved[key] = value
        saving?.cancel()
        saving = Task {
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { save() }
        }
    }

    func save() {
        for (key, value) in unsaved { defaults.set(value, forKey: key) }
        unsaved = [:]
    }
}
