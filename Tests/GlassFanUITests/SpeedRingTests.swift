import Foundation
import Testing
@testable import GlassFanUI

@Suite struct SpeedRingTests {
    @Test func aPointOnTheRingAndItsShareAgree() {
        for share in [0, 0.1, 0.5, 0.9, 1] {
            #expect(abs(RingScale.share(at: RingScale.point(at: share, side: 290), side: 290) - share) < 1e-9)
        }
        // A standstill at the bottom left, the maximum at the bottom right, y down.
        let start = RingScale.point(at: 0, side: 290), end = RingScale.point(at: 1, side: 290)
        #expect(start.x < 145 && start.y > 145 && end.x > 145 && abs(end.y - start.y) < 1e-9)
    }

    @Test func theOpenQuarterGoesToTheNearerEnd() {
        #expect(RingGrip(pointer: 0, knob: RingScale.share(at: CGPoint(x: 140, y: 280), side: 290)).share == 0)
        #expect(RingGrip(pointer: 0, knob: RingScale.share(at: CGPoint(x: 150, y: 280), side: 290)).share == 1)
    }

    @Test func speedsAreFiftiesAndTheMaximum() {
        #expect(RingScale.nearest(to: 1990, max: 5348) == 2000)
        for top in [5348.0, 5712, 5776, 6000] {
            #expect(RingScale.nearest(to: top, max: top) == top)
            #expect(stride(from: 0, through: top, by: 7).allSatisfy { RingScale.nearest(to: $0, max: top) <= top })
        }
        #expect(RingScale.step(5300, up: true, max: 5348) == 5348)
        #expect(RingScale.step(5348, up: false, max: 5348) == 5300)
        // A linked fan's share of the other's speed is no multiple of fifty.
        #expect(RingScale.step(2017, up: true, max: 5348) == 2050)
        #expect(RingScale.step(2017, up: false, max: 5348) == 2000)
        #expect(RingScale.step(0, up: false, max: 5348) == 0)
    }

    @Test func draggingAcrossTheOpenQuarterDoesNotJump() {
        var grip = RingGrip(pointer: 0.8, knob: 0.8)
        // On past the maximum for two turns and more, as the pointer tells it: over and over the same angles.
        func at(_ way: Double) -> Double { way.remainder(dividingBy: RingScale.turn) }
        for way in stride(from: 0.8, through: 3.6, by: 0.05) { grip.follow(at(way)) }
        #expect(grip.share == 1)
        // And back: the knob comes along from the ring's end, with no turns to wind back first.
        for way in stride(from: 3.6, through: 2, by: -0.05) { grip.follow(at(way)) }
        #expect(abs(grip.share - (2 - RingScale.turn)) < 0.06)
    }

    @Test func theKnobKeepsItsPlaceInTheHand() {
        var grip = RingGrip(pointer: 0.52, knob: 0.5)
        #expect(grip.share == 0.5)
        grip.follow(0.62)
        #expect(abs(grip.share - 0.6) < 1e-9)
    }
}
