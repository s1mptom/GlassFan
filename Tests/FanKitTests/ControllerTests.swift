import Testing
@testable import FanKit

@Suite("Fan control decisions")
struct ControllerTests {
    /// A fan with a simple ramp: 1500 rpm at 40 C rising to 5000 rpm at 80 C.
    func makeSettings(mode: FanMode = .curve) -> FanSettings {
        FanSettings(
            id: 0,
            mode: mode,
            fixedRPM: 3000,
            sensorKeys: ["TCMz", "Ts0P"],
            curve: FanCurve(points: [
                CurvePoint(temperature: 40, rpm: 1500),
                CurvePoint(temperature: 80, rpm: 5000),
            ]),
            hysteresis: 2,
            smoothing: 0
        )
    }

    let limits = FanLimits(minRPM: 1499, maxRPM: 5348)

    @Test("auto mode releases the fan to the system")
    func autoMode() {
        var c = FanController(settings: makeSettings(mode: .auto), limits: limits)
        #expect(c.update(temperatures: ["TCMz": 90], emergencyTemp: 95) == nil)
    }

    @Test("fixed mode ignores temperature below the emergency threshold")
    func fixedMode() {
        var c = FanController(settings: makeSettings(mode: .fixed), limits: limits)
        #expect(c.update(temperatures: ["TCMz": 45], emergencyTemp: 95) == 3000)
        #expect(c.update(temperatures: ["TCMz": 75], emergencyTemp: 95) == 3000)
    }

    @Test("takes the hottest of its assigned sensors")
    func aggregatesByMax() {
        var c = FanController(settings: makeSettings(), limits: limits)
        // Ts0P is hotter, so it drives the curve: 60 C -> 3250 rpm.
        #expect(c.update(temperatures: ["TCMz": 45, "Ts0P": 60], emergencyTemp: 95) == 3250)
    }

    @Test("ignores sensors it was not assigned")
    func ignoresOtherSensors() {
        var c = FanController(settings: makeSettings(), limits: limits)
        #expect(c.update(temperatures: ["TCMz": 40, "TG0B": 99], emergencyTemp: 95) == 1500)
    }

    @Test("falls back to auto when no assigned sensor is readable")
    func noSensors() {
        var c = FanController(settings: makeSettings(), limits: limits)
        #expect(c.update(temperatures: ["TG0B": 70], emergencyTemp: 95) == nil)
    }

    /// The declared minimum is not a floor. Tested on the hardware: asked for
    /// targets under it the fan ran slow, asked for zero it stopped, and the
    /// SMC kept each target as written. Only the maximum is enforced.
    @Test("caps the result at the fan's maximum and lets it fall to zero")
    func clamps() {
        var s = makeSettings()
        s.curves[0].curve = FanCurve(points: [CurvePoint(temperature: 40, rpm: 100),
                                    CurvePoint(temperature: 80, rpm: 9000)])
        var c = FanController(settings: s, limits: limits)
        #expect(c.update(temperatures: ["TCMz": 20], emergencyTemp: 95) == 100)
        #expect(c.update(temperatures: ["TCMz": 99], emergencyTemp: 95) == 5348)
    }

    @Test("a curve point at zero stops the fan rather than idling it at the minimum")
    func restsAtZero() {
        var s = makeSettings()
        s.smoothing = 0
        s.curves[0].curve = FanCurve(points: [CurvePoint(temperature: 40, rpm: 0),
                                    CurvePoint(temperature: 60, rpm: 3000)])
        var c = FanController(settings: s, limits: limits)
        #expect(c.update(temperatures: ["TCMz": 30], emergencyTemp: 95) == 0)
        #expect(c.update(temperatures: ["TCMz": 50], emergencyTemp: 95) == 1500)
    }

    @Test("a fixed target below the declared minimum is passed through, not raised")
    func fixedBelowMinimum() {
        var s = makeSettings()
        s.mode = .fixed
        s.fixedRPM = 800
        var c = FanController(settings: s, limits: limits)
        #expect(c.update(temperatures: ["TCMz": 50], emergencyTemp: 95) == 800)
    }

    @Test("a curve whose numbers overflow asks for full speed, not for NaN")
    func overflowingCurve() {
        var s = makeSettings()
        s.curves[0].curve = FanCurve(points: [CurvePoint(temperature: -1e308, rpm: -1e308),
                                              CurvePoint(temperature: 1e308, rpm: 1e308)])
        var c = FanController(settings: s, limits: limits)
        #expect(c.update(temperatures: ["TCMz": 50], emergencyTemp: 95) == 5348)
    }

    @Test("emergency temperature overrides the curve with full speed")
    func emergency() {
        var c = FanController(settings: makeSettings(), limits: limits)
        #expect(c.update(temperatures: ["TCMz": 96], emergencyTemp: 95) == 5348)
    }

    /// A fan held at a fixed speed on a Mac with these sensors.
    private func held(at rpm: Double, watching keys: [String] = [], smoothing: Double = 0,
                      on sensors: [String] = ["TCMz", "TCMb", "Ts0P", "TCxx"]) -> FanController {
        var s = makeSettings(mode: .fixed)
        s.fixedRPM = rpm
        s.curves[0].sensorKeys = keys
        s.smoothing = smoothing
        return FanController(settings: s, limits: limits, sensors: sensors)
    }

    @Test("the emergency threshold holds a curve and a fixed speed alike, until it is five degrees cooler",
          arguments: [FanMode.curve, .fixed])
    func emergencyHolds(mode: FanMode) {
        var c = FanController(settings: makeSettings(mode: mode), limits: limits, sensors: ["TCMz", "Ts0P"])
        _ = c.update(temperatures: ["TCMz": 94.9, "Ts0P": 30], emergencyTemp: 95)
        #expect(!c.isEmergency)
        for temp in [95, 99, 94, 90.1] {
            #expect(c.update(temperatures: ["TCMz": temp, "Ts0P": 30], emergencyTemp: 95) == 5348)
            #expect(c.isEmergency)
        }
        // Another sensor above the band is still too hot, though it never reached the threshold.
        #expect(c.update(temperatures: ["TCMz": 70, "Ts0P": 92], emergencyTemp: 95) == 5348)
        let after = c.update(temperatures: ["TCMz": 90, "Ts0P": 30], emergencyTemp: 95)
        #expect(!c.isEmergency)
        if mode == .fixed { #expect(after == 3000) }
        // And it takes the threshold itself to start another.
        _ = c.update(temperatures: ["TCMz": 94, "Ts0P": 30], emergencyTemp: 95)
        #expect(!c.isEmergency)
    }

    @Test("a stopped fan with no sensors of its own goes by the CPU, and by nothing that merely looks like it")
    func emergencyWithoutSensors() {
        var c = held(at: 0)
        #expect(c.update(temperatures: ["TCMz": 80, "TCxx": 120, "Ts0P": 99], emergencyTemp: 95) == 0)
        #expect(c.update(temperatures: ["TCMz": 96, "TCxx": 120, "Ts0P": 30], emergencyTemp: 95) == 5348)
        #expect(c.isEmergency && c.lastDrivingTemp == 96)
        #expect(c.update(temperatures: ["TCMz": 90, "TCxx": 120, "Ts0P": 30], emergencyTemp: 95) == 0)

        // Sensors of another Mac are as good as none.
        var foreign = held(at: 0, watching: ["Tzzz"])
        #expect(foreign.update(temperatures: ["TCMz": 96], emergencyTemp: 95) == 5348)
        // Its own are what it goes by, where it has them.
        var own = held(at: 0, watching: ["Ts0P"])
        #expect(own.update(temperatures: ["TCMz": 96, "Ts0P": 30], emergencyTemp: 95) == 0)
    }

    /// Two of its cores were all that was watched, and the work may be on the others.
    private static let cores = ["Tp01", "Tp05", "Tp09", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0T", "Tp02", "Tp06", "Tp0A", "Tp0E"]
        .filter { SensorCatalog.info(for: $0).essential }

    @Test("without a sensor for the CPU's maximum a stopped fan goes by every core", .enabled(if: cores.count > 2))
    func emergencyOnAnyCore() {
        for hot in Self.cores {
            var c = held(at: 0, on: Self.cores)
            let temps = Dictionary(uniqueKeysWithValues: Self.cores.map { ($0, $0 == hot ? 110.0 : 60) })
            #expect(c.update(temperatures: temps, emergencyTemp: 95) == 5348, "\(hot)")
        }
    }

    @Test("a fixed speed goes by the sensors its curves have now, and a reset ends the emergency")
    func emergencyFollowsTheSettings() {
        var c = held(at: 0, watching: ["Ts0P"])
        c.settings.curves[0].sensorKeys = ["TCMz"]
        #expect(c.update(temperatures: ["TCMz": 96, "Ts0P": 30], emergencyTemp: 95) == 5348)
        c.reset()
        #expect(!c.isEmergency)
    }

    /// What the daemon counts on after a sleep, when it gives the whole of it as the interval.
    @Test("a night's sleep ends the way down from an emergency")
    func emergencySleptOff() {
        var c = held(at: 0, watching: ["TCMz"], smoothing: 0.9)
        #expect(c.update(temperatures: ["TCMz": 96], emergencyTemp: 95) == 5348)
        #expect(c.update(temperatures: ["TCMz": 30], emergencyTemp: 95, interval: 28_800) == 0)
    }

    @Test("a reading that is missing or impossible neither starts an emergency nor ends one",
          arguments: [FanMode.curve, .fixed])
    func emergencyWithoutReadings(mode: FanMode) {
        var c = FanController(settings: makeSettings(mode: mode), limits: limits, sensors: ["TCMz", "Ts0P"])
        for broken: [String: Double] in [[:], ["TCMz": 4000], ["TCMz": 0]] {
            _ = c.update(temperatures: broken, emergencyTemp: 95)
            #expect(!c.isEmergency)
        }
        _ = c.update(temperatures: ["TCMz": 96, "Ts0P": 30], emergencyTemp: 95)
        // The hot one gone quiet, with a cool one still talking, included.
        for broken: [String: Double] in [[:], ["TCMz": 0], ["Ts0P": 30]] {
            #expect(c.update(temperatures: broken, emergencyTemp: 95) == 5348)
            #expect(c.isEmergency)
        }
        _ = c.update(temperatures: ["TCMz": 60, "Ts0P": 30], emergencyTemp: 95)
        #expect(!c.isEmergency)
    }

    @Test("an emergency outlives a change of settings, but not the fan's return to the system")
    func emergencyAcrossModes() {
        var c = held(at: 0, watching: ["TCMz"])
        _ = c.update(temperatures: ["TCMz": 96], emergencyTemp: 95)
        c.settings.mode = .curve
        #expect(c.update(temperatures: ["TCMz": 92], emergencyTemp: 95) == 5348)
        c.settings.mode = .fixed
        c.settings.fixedRPM = 1000
        #expect(c.update(temperatures: ["TCMz": 92], emergencyTemp: 95) == 5348)
        #expect(c.isEmergency)
        c.settings.mode = .auto
        #expect(c.update(temperatures: ["TCMz": 96], emergencyTemp: 95) == nil)
        #expect(!c.isEmergency)
        c.settings.mode = .fixed
        #expect(c.update(temperatures: ["TCMz": 92], emergencyTemp: 95) == 1000)
    }

    @Test("a fixed speed is given at once, and only returned to gently from an emergency")
    func fixedAfterEmergency() {
        var c = held(at: 3000, smoothing: 0.9)
        #expect(c.update(temperatures: ["TCMz": 60], emergencyTemp: 95) == 3000)
        c.settings.fixedRPM = 0
        #expect(c.update(temperatures: ["TCMz": 60], emergencyTemp: 95) == 0)
        _ = c.update(temperatures: ["TCMz": 96], emergencyTemp: 95)
        let down = (0..<120).map { _ in c.update(temperatures: ["TCMz": 85], emergencyTemp: 95)! }
        #expect(down[0] > 5000 && down[0] < 5348)
        #expect(zip(down, down.dropFirst()).allSatisfy { $0 >= $1 })
        #expect(down.last == 0)
        // Set by hand on the way down, it is given at once again.
        _ = c.update(temperatures: ["TCMz": 96], emergencyTemp: 95)
        _ = c.update(temperatures: ["TCMz": 85], emergencyTemp: 95)
        c.settings.fixedRPM = 2000
        #expect(c.update(temperatures: ["TCMz": 85], emergencyTemp: 95) == 2000)
    }

    @Test("rises immediately but only falls once past the hysteresis band")
    func hysteresis() {
        var c = FanController(settings: makeSettings(), limits: limits)
        #expect(c.update(temperatures: ["TCMz": 60], emergencyTemp: 95) == 3250)
        // A rise always applies at once.
        #expect(c.update(temperatures: ["TCMz": 62], emergencyTemp: 95) == 3425)
        // A small drop inside the 2 C band keeps the previous target.
        #expect(c.update(temperatures: ["TCMz": 61], emergencyTemp: 95) == 3425)
        // A drop past the band applies.
        #expect(c.update(temperatures: ["TCMz": 59], emergencyTemp: 95) == 3162.5)
    }

    @Test("smoothing eases the target towards the demand")
    func smoothing() {
        var s = makeSettings()
        s.smoothing = 0.5
        s.hysteresis = 0
        var c = FanController(settings: s, limits: limits)
        #expect(c.update(temperatures: ["TCMz": 40], emergencyTemp: 95) == 1500)
        // Demand jumps to 5000; with 0.5 smoothing we move half way there.
        #expect(c.update(temperatures: ["TCMz": 80], emergencyTemp: 95) == 3250)
        #expect(c.update(temperatures: ["TCMz": 80], emergencyTemp: 95) == 4125)
    }

    @Test("a fan slows down three times as gently as it speeds up")
    func fallsSlowerThanItRises() {
        var s = makeSettings()
        s.smoothing = 0.512   // 0.8 cubed: a rise keeps 0.512 of the gap a tick, a fall 0.8
        s.hysteresis = 0
        var c = FanController(settings: s, limits: limits)
        _ = c.update(temperatures: ["TCMz": 80], emergencyTemp: 95)
        let falling = c.update(temperatures: ["TCMz": 40], emergencyTemp: 95)!
        #expect(abs(falling - (5000 - 3500 * 0.2)) < 0.001)
        let rising = c.update(temperatures: ["TCMz": 80], emergencyTemp: 95)!
        #expect(abs(rising - (falling + (5000 - falling) * 0.488)) < 0.001)
    }

    @Test("a stopped fan sits out a passing spike, and starts when the heat stays")
    func spikesDoNotStart() {
        var s = makeSettings()
        s.smoothing = 0.9
        s.curves[0].curve = FanCurve(points: [CurvePoint(temperature: 60, rpm: 0),
                                              CurvePoint(temperature: 85, rpm: 5000)])
        var c = FanController(settings: s, limits: limits)
        #expect(c.update(temperatures: ["TCMz": 50], emergencyTemp: 95) == 0)
        // Two seconds at 70 asks for 2000 rpm, and is gone again.
        #expect(c.update(temperatures: ["TCMz": 70], emergencyTemp: 95) == 0)
        #expect(c.update(temperatures: ["TCMz": 70], emergencyTemp: 95) == 0)
        for _ in 0..<5 { #expect(c.update(temperatures: ["TCMz": 50], emergencyTemp: 95) == 0) }
        // Heat that stays gets its fan, a demand under the fan's own floor included.
        for temp in [70.0, 61] {
            c.reset()
            _ = c.update(temperatures: ["TCMz": 50], emergencyTemp: 95)
            let speeds = (0..<30).map { _ in c.update(temperatures: ["TCMz": temp], emergencyTemp: 95)! }
            #expect(speeds.first == 0)
            #expect(speeds.last! > 0)
            #expect(speeds == speeds.sorted())   // once started, it does not stop and start
        }
    }

    @Test("one cool second does not stop a running fan, and heat on its way out does not start a stopped one")
    func coolReadings() {
        var s = makeSettings()
        s.smoothing = 0.9
        s.curves[0].curve = FanCurve(points: [CurvePoint(temperature: 60, rpm: 0),
                                              CurvePoint(temperature: 85, rpm: 5000)])
        var c = FanController(settings: s, limits: limits)
        func run(_ temp: Double, seconds: Int) -> [Double] {
            (0..<seconds).map { _ in c.update(temperatures: ["TCMz": temp], emergencyTemp: 95)! }
        }
        _ = run(50, seconds: 1)
        // Eight seconds at 68 are not enough to start it, and nothing after them is.
        #expect(run(68, seconds: 8).allSatisfy { $0 == 0 })
        #expect(run(50, seconds: 30).allSatisfy { $0 == 0 })
        // Nor does a burst that cools through every small demand on its way.
        #expect([75, 75, 75, 70, 66, 63, 61, 59, 57, 55].flatMap { run($0, seconds: 1) }
            .allSatisfy { $0 == 0 })
        // Nor one warm reading out of a slow series.
        #expect([75, 50].allSatisfy {
            c.update(temperatures: ["TCMz": $0], emergencyTemp: 95, interval: 10) == 0
        })
        // Heat that stays starts it, and a single reading under the curve's foot passes.
        #expect(run(68, seconds: 20).last! > 0)
        #expect((run(59.9, seconds: 1) + run(68, seconds: 10)).allSatisfy { $0 > 0 })
        // Cool for good: it rests, within a minute.
        #expect(run(50, seconds: 60).last == 0)
    }

    @Test("smoothing counts seconds, not readings: the sampling interval does not change the pace")
    func smoothingFollowsTheClock() {
        var s = makeSettings()
        s.smoothing = 0.9
        for (from, to) in [(40.0, 80.0), (80, 40)] {
            let targets = [0.25, 1, 5].map { interval in
                var c = FanController(settings: s, limits: limits)
                _ = c.update(temperatures: ["TCMz": from], emergencyTemp: 95, interval: interval)
                return (0..<Int(10 / interval)).map { _ in
                    c.update(temperatures: ["TCMz": to], emergencyTemp: 95, interval: interval)!
                }.last!
            }
            #expect(targets.allSatisfy { abs($0 - targets[1]) < 0.001 })
        }
    }

    @Test("a profile scales the curve's speeds, stops at the maximum, and leaves a stop and the emergency alone")
    func profiles() {
        var s = makeSettings()
        s.curves[0].curve = FanCurve(points: [CurvePoint(temperature: 40, rpm: 0),
                                              CurvePoint(temperature: 80, rpm: 5000)])
        var c = FanController(settings: s, limits: limits)
        #expect(c.update(temperatures: ["TCMz": 60], emergencyTemp: 95, profile: .quiet) == 1750)
        #expect(c.update(temperatures: ["TCMz": 60], emergencyTemp: 95) == 2500)
        #expect(c.update(temperatures: ["TCMz": 80], emergencyTemp: 95, profile: .cold) == 5348)
        #expect(c.update(temperatures: ["TCMz": 30], emergencyTemp: 95, profile: .cold) == 0)
        #expect(c.update(temperatures: ["TCMz": 96], emergencyTemp: 95, profile: .quiet) == 5348)
    }

    @Test("emergency bypasses smoothing entirely")
    func emergencyBypassesSmoothing() {
        var s = makeSettings()
        s.smoothing = 0.9
        var c = FanController(settings: s, limits: limits)
        _ = c.update(temperatures: ["TCMz": 40], emergencyTemp: 95)
        #expect(c.update(temperatures: ["TCMz": 97], emergencyTemp: 95) == 5348)
    }

    /// Palm rests on a gentle ramp, the CPU on a steep one.
    func twoCurves(hysteresis: Double = 0) -> FanSettings {
        FanSettings(id: 0, mode: .curve, fixedRPM: 3000, curves: [
            CurveRule(sensorKeys: ["Ts0P"], curve: FanCurve(points: [
                CurvePoint(temperature: 30, rpm: 0), CurvePoint(temperature: 40, rpm: 2000)])),
            CurveRule(sensorKeys: ["TCMz"], curve: FanCurve(points: [
                CurvePoint(temperature: 60, rpm: 2500), CurvePoint(temperature: 85, rpm: 5000)])),
        ], hysteresis: hysteresis, smoothing: 0)
    }

    @Test("the fan runs at the fastest of its curves, and says which")
    func fastestCurveWins() {
        var c = FanController(settings: twoCurves(), limits: limits)
        // Palm rest 33 -> 600 rpm; CPU 72 -> 3700 rpm.
        #expect(c.update(temperatures: ["Ts0P": 33, "TCMz": 72], emergencyTemp: 95) == 3700)
        #expect(c.lastDrivingCurve == 1)
        #expect(c.lastDrivingTemp == 72)
        // CPU idle: 45 is below its first point, so it asks 2500; the palm rests at 40 ask 2000.
        #expect(c.update(temperatures: ["Ts0P": 40, "TCMz": 45], emergencyTemp: 95) == 2500)
        #expect(c.lastDrivingCurve == 1)
    }

    @Test("a curve with nothing to read sits out")
    func unreadableCurveSitsOut() {
        var c = FanController(settings: twoCurves(), limits: limits)
        #expect(c.update(temperatures: ["Ts0P": 35], emergencyTemp: 95) == 1000)
        #expect(c.lastDrivingCurve == 0)
    }

    @Test("each curve holds its own temperature against hysteresis")
    func hysteresisPerCurve() {
        let flat = FanCurve(points: [CurvePoint(temperature: 40, rpm: 1000), CurvePoint(temperature: 80, rpm: 5000)])
        let settings = FanSettings(id: 0, mode: .curve, fixedRPM: 0, curves: [
            CurveRule(sensorKeys: ["a"], curve: flat), CurveRule(sensorKeys: ["b"], curve: flat),
        ], hysteresis: 2, smoothing: 0)
        var c = FanController(settings: settings, limits: limits)
        #expect(c.update(temperatures: ["a": 60, "b": 50], emergencyTemp: 95) == 3000)
        // a falls well past its band (-> 40, 1000 rpm); b slips within its own and is held at 50 (2000 rpm).
        #expect(c.update(temperatures: ["a": 40, "b": 49], emergencyTemp: 95) == 2000)
        #expect(c.lastDrivingCurve == 1)
    }

    @Test("any sensor in any group past the emergency point sends the fan to full")
    func emergencyFromAnyGroup() {
        var c = FanController(settings: twoCurves(), limits: limits)
        #expect(c.update(temperatures: ["Ts0P": 97, "TCMz": 50], emergencyTemp: 95) == limits.maxRPM)
        #expect(c.isEmergency)
        #expect(c.lastDrivingCurve == 0)
    }

    @Test("removing a curve does not leave its hold on the curve that moves into its place")
    func holdsFollowTheirGroups() {
        let flat = FanCurve(points: [CurvePoint(temperature: 40, rpm: 1000), CurvePoint(temperature: 80, rpm: 5000)])
        var c = FanController(settings: FanSettings(id: 0, mode: .curve, fixedRPM: 0, curves: [
            CurveRule(sensorKeys: ["a"], curve: flat), CurveRule(sensorKeys: ["b"], curve: flat),
        ], hysteresis: 20, smoothing: 0), limits: limits)
        _ = c.update(temperatures: ["a": 65, "b": 50], emergencyTemp: 95)
        c.settings.curves.remove(at: 0)
        // b alone at 49: its own reading. With a's 65 held over, inside the 20-degree
        // band, it would have asked for 3500.
        #expect(c.update(temperatures: ["a": 65, "b": 49], emergencyTemp: 95) == 1900)
    }

    /// Seen on an M1 Max: palm rests at 29 against a curve that stops below 32, and
    /// one fan still turning at its floor. Smoothing had eased the target to about
    /// 1e-23 rpm and no further - and any target above zero runs the fan.
    @Test("with smoothing, a curve that says stop does stop the fan, and soon")
    func smoothedStop() {
        let settings = FanSettings(id: 0, mode: .curve, fixedRPM: 0, curves: [
            CurveRule(sensorKeys: ["Ts0P"], curve: FanCurve(points: [
                CurvePoint(temperature: 32, rpm: 0), CurvePoint(temperature: 36, rpm: 5348)])),
        ], hysteresis: 2, smoothing: 0.3)
        var c = FanController(settings: settings, limits: limits)
        _ = c.update(temperatures: ["Ts0P": 34], emergencyTemp: 95)
        var targets: [Double] = []
        for _ in 0..<5 { targets.append(c.update(temperatures: ["Ts0P": 29], emergencyTemp: 95) ?? -1) }
        #expect(targets.last == 0)
        #expect(targets.contains(0))
    }

    @Test("with smoothing, a speed is reached exactly rather than approached for ever")
    func smoothedArrives() {
        var s = makeSettings()
        s.smoothing = 0.3
        var c = FanController(settings: s, limits: limits)
        _ = c.update(temperatures: ["TCMz": 80], emergencyTemp: 95)
        var last = 0.0
        for _ in 0..<40 { last = c.update(temperatures: ["TCMz": 60], emergencyTemp: 95) ?? -1 }
        #expect(last == 3250)
    }
}
