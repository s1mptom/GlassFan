import CoreGraphics
import Foundation
import QuartzCore
import Testing
@testable import GlassFanUI

/// The wake was once reported sitting on both sides of each blade: it may only trail.
@Suite("The fan's glass blades")
struct GlassBladesTests {
    /// How solid the picture is round a circle near the tips, one blade's share of it: clockwise,
    /// from the leading edge of one blade to the leading edge of the next.
    private func round(level: Double) throws -> [Double] {
        let blades = GlassBlades(pixels: 432, tint: .own, dark: true, level: level, value: true)
        let bytes = try #require(blades.picture()?.dataProvider?.data as Data?)
        let share = 0.85, r = (blades.hub + (blades.tip - blades.hub) * share) * 432
        let pitch = 2 * Double.pi / Double(GlassBlades.count), lead = -blades.sweep * pow(share, 1.5)
        return (0..<60).map { step in
            let angle = lead + pitch * (Double(step) + 0.5) / 60
            let x = Int(216 + r * sin(angle)), y = Int(216 - r * cos(angle))
            return Double(bytes[(y * 432 + x) * 4 + 3]) / 255
        }
    }

    @Test("A stopped fan has clear gaps ahead of its blades and no wake in them")
    func stopped() throws {
        let around = try round(level: 0)
        #expect(around[3..<14].allSatisfy { $0 < 0.05 })
        #expect(around[25...].allSatisfy { $0 > 0.3 })
    }

    @Test("The wake lies behind a blade, thins towards the next one, and grows with the speed")
    func wake() throws {
        let slow = try round(level: 0.2), fast = try round(level: 1)
        // The gap from right ahead of a blade to the trailing edge of the one before it.
        for around in [slow, fast] { #expect(around[4] < around[9] && around[9] < around[14]) }
        // Summed apart: Xcode 26 gives up on both in one expression.
        let slowGap: Double = slow[4..<14].reduce(0, +), fastGap: Double = fast[4..<14].reduce(0, +)
        #expect(fastGap > slowGap * 1.5)
    }

    /// The middle is frosted glass and lets the blades through, blurred; the speed is read off
    /// it, so round the number nothing may flicker by.
    @Test("Under the middle the blades show by its rim and run together towards the centre", arguments: [0.0, 1])
    func underTheMiddle(level: Double) throws {
        let blades = GlassBlades(pixels: 432, tint: .own, dark: true, level: level, value: true)
        let bytes = try #require(blades.picture()?.dataProvider?.data as Data?)
        func spread(at share: Double) -> Int {
            let r: Double = blades.hub * share * 432
            let ring: [Int] = (0..<360).map { step in
                let angle: Double = Double(step) * .pi / 180
                let x = Int(216 + r * sin(angle)), y = Int(216 - r * cos(angle))
                return Int(bytes[(y * 432 + x) * 4 + 1])
            }
            return ring.max()! - ring.min()!
        }
        #expect(spread(at: 0.95) > 12)
        #expect(spread(at: 0.4) <= 8)
    }

    @Test("A fan going back and forth over the edge of a speed step has its blades drawn once for each side")
    func kept() throws {
        let slow = GlassBlades(pixels: 64, tint: .own, dark: true, level: 0.3, value: false)
        let fast = GlassBlades(pixels: 64, tint: .own, dark: true, level: 0.4, value: false)
        let first = try #require(slow.picture())
        #expect(fast.picture() !== first)
        #expect(slow.picture() === first)
    }

    /// A continuous loop costs twice the power (see `stepped`). The first picture again at the
    /// end would hold the blades still for a step on every turn.
    @Test("a loop is drawn so many times a second, and joins its start without a pause")
    func steppedLoop() throws {
        let loop = CAKeyframeAnimation.stepped("opacity", seconds: 1.2, rate: 60) { $0 }
        let values = try #require(loop.values as? [Double])
        #expect(values.count == 72)
        #expect(values.first == 0)
        #expect(values.last == 71.0 / 72)
        #expect(loop.calculationMode == .discrete)
    }
}
