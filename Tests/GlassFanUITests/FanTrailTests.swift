import Foundation
import Testing
@testable import GlassFanUI
@testable import FanKit

@Suite("The trail behind the live dot")
struct FanTrailTests {
    /// Three curves, the processor's in charge, or whatever `change` makes of it.
    private func reading(at time: Double, _ temperature: Double = 70, _ rpm: Double = 2000,
                         _ change: (inout Snapshot) -> Void = { _ in }) -> Snapshot {
        var snapshot = DemoFixture.snapshot(curves: 3)
        snapshot.time = time
        snapshot.fans[0].drivingTemp = temperature
        snapshot.fans[0].actualRPM = rpm
        change(&snapshot)
        return snapshot
    }

    /// The first fan's trail after each of the readings.
    private func trails(_ readings: [Snapshot]) -> [[FanTrail.Point]] {
        var trails: [Int: [FanTrail.Point]] = [:], last: Snapshot?
        return readings.map {
            trails = FanTrail.extended(trails, from: last, to: $0)
            last = $0
            return trails[0] ?? []
        }
    }

    @Test("A fan at rest leaves none to speak of, however its sensor twitches", arguments: [0.4, 5])
    func rest(_ twitch: Double) {
        let trail = trails((0..<400).map { reading(at: Double($0), 70 + ($0.isMultiple(of: 2) ? twitch : 0)) }).last!
        #expect(trail.count <= 3)
        #expect(trail.last?.t == 399)
    }

    @Test("A climb is kept from its start for three minutes, and what is kept never moves")
    func climb() {
        let after = trails((0..<400).map { reading(at: Double($0), 40 + Double($0) / 10, Double($0) * 10) })
        for (before, now) in zip(after, after.dropFirst()) {
            let kept = before.dropLast().filter { point in now.contains { $0.t == point.t } }
            #expect(now.starts(with: kept))
        }
        let trail = after.last!
        #expect((20...60).contains(trail.count))
        #expect(trail.first!.t > 399 - FanTrail.span && trail.first!.t < 399 - FanTrail.span + 10)
        #expect(trail.dropFirst().allSatisfy { $0.joined })
        #expect(zip(trail, trail.dropFirst()).allSatisfy { $0.rpm < $1.rpm && $0.temperature < $1.temperature })
    }

    @Test("It breaks where nothing leads from one reading to the next, and goes on from the reading itself", arguments: [
        ("the Mac slept", 60.0, { _ in }),
        ("the clock was put back", -5, { _ in }),
        ("another curve took over", 1, { $0.fans[0].drivingCurve = 0 }),
        ("the curve was given another sensor", 1, { $0.config.fans[0].curves[1].sensorKeys.append("Tg05") }),
    ] as [(String, Double, @Sendable (inout Snapshot) -> Void)])
    func breaks(_ why: String, after pause: Double, _ change: @Sendable (inout Snapshot) -> Void) {
        let before = (0..<10).map { reading(at: 100 + Double($0), 70 + Double($0)) }
        let trail = trails(before + [reading(at: 109 + pause, 50, 1000, change)]).last!
        #expect(trail.last == FanTrail.Point(t: 109 + pause, temperature: 50, rpm: 1000, joined: false), "\(why)")
        #expect(trail.count > 2)
    }

    @Test("Another mode leaves no trail, nor do sensors that cannot be read, and none leads across it", arguments: [
        { $0.fans[0].mode = .fixed },
        { $0.fans[0].drivingTemp = nil },
    ] as [@Sendable (inout Snapshot) -> Void])
    func away(_ change: @Sendable (inout Snapshot) -> Void) {
        // The first curve in charge: it is the one a reading that names none is taken for.
        let first: (inout Snapshot) -> Void = { $0.fans[0].drivingCurve = 0 }
        let away = (10..<15).map { reading(at: Double($0)) { $0.fans[0].drivingCurve = nil; change(&$0) } }
        let after = trails((0..<10).map { reading(at: Double($0), 70, 2000, first) } + away + [reading(at: 15, 70, 2000, first)])
        #expect(after[14] == after[9])
        #expect(after[15].last?.joined == false)
    }

    @Test("A slow sampling interval is no break")
    func slowInterval() {
        let trail = trails([0, 10, 20].map { reading(at: $0, 60 + $0) { $0.config.pollInterval = 10 } }).last!
        #expect(trail.map(\.joined) == [false, true, true])
    }

    @Test("The page has a trail only while it ends at the reading on show")
    @MainActor func onShow() {
        let client = DaemonClient()
        client.apply(.snapshot(reading(at: 100)))
        client.apply(.snapshot(reading(at: 101)))
        #expect(client.trail(of: 0).count == 2)
        client.apply(.snapshot(reading(at: 102) { $0.fans[0].mode = .fixed }))
        #expect(client.trail(of: 0).isEmpty)
    }

    @Test("The demo's dot stands on its curve, at the end of a trail", arguments: [1, 3])
    @MainActor func demo(curves: Int) {
        let client = DaemonClient.demo(curves: curves)
        let fan = client.snapshot!.fans[0]
        #expect(client.config!.fans[0].curves[fan.drivingCurve!].curve.rpm(at: fan.drivingTemp!)!.rounded() == fan.actualRPM)
        #expect(client.trail(of: 0).count > 10)
    }
}
