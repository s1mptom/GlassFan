import AppKit
import SwiftUI

/// The fan's blades: seven broad ones of tinted glass, each lying over the edge of the next, as
/// one picture for `SpinningDisc` to turn. Sizes are shares of the dial's side.
///
/// Drawn in polar coordinates, where a swept blade is a straight band and its wake a running
/// average along the angle. The light in it is even all round, since it turns: the lamp's side
/// and the far side belong to `FanDial`, and stand still.
struct GlassBlades: Hashable, Sendable {
    enum Tint: Sendable {
        /// The app drives the fan, the system does, or the fan is in trouble.
        case own, system, alert
    }

    static let count = 7

    let pixels: Int
    let tint: Tint
    let dark: Bool
    /// How far towards full speed, 0 to 1. The wake grows with it, and a stopped fan has none.
    let level: Double
    /// Where the blades come out from under the middle, and their tips.
    let hub: Double, tip: Double
    /// How far a tip lags its root, in radians: counter-clockwise, against the spin.
    let sweep: Double

    /// Round a number, or small, with the number beside it.
    init(pixels: Int, tint: Tint, dark: Bool, level: Double, value: Bool) {
        self.pixels = pixels
        self.tint = tint
        self.dark = dark
        self.level = level
        hub = Self.hub(value: value)
        tip = Self.tip(value: value)
        sweep = value ? 0.6 : 0.75
    }

    static func hub(value: Bool) -> Double { value ? 0.3 : 0.115 }
    static func tip(value: Bool) -> Double { value ? 0.45 : 0.435 }

    /// The last ones drawn: a fan held at the edge of a speed step goes back and forth over it.
    private static let kept: NSCache<NSString, CGImage> = {
        let kept = NSCache<NSString, CGImage>()
        kept.totalCostLimit = 24 << 20
        return kept
    }()

    /// Milliseconds on a small dial, and a hundred of them on the speed ring at its largest: not
    /// for the main thread.
    func picture() -> CGImage? {
        let key = "\(self)" as NSString
        if let kept = Self.kept.object(forKey: key) { return kept }
        let drawn = draw()
        if let drawn { Self.kept.setObject(drawn, forKey: key, cost: pixels * pixels * 4) }
        return drawn
    }

    private func draw() -> CGImage? {
        guard pixels > 0 else { return nil }
        let n = pixels, pixel = 1 / Double(n), pitch = 2 * Double.pi / Double(Self.count)
        let outer = tip + 2 * pixel
        // One blade's share of the circle, unrolled: a row for each radius, a column for each angle.
        let rows = Int(outer / pixel * 1.5) + 2, columns = Int(tip * pitch / pixel * 1.5) + 2
        var sheet = [SIMD4<Double>](repeating: .zero, count: rows * columns)
        let colours = tint.colours(dark: dark)
        for row in 0..<rows {
            let r = outer * Double(row) / Double(rows - 1)
            var body = [SIMD4<Double>](), light = [Double]()
            // Glass bends at its rim: what shows there is what lies outside it.
            let under = max(hub - r, 0), seen = under > 0 ? min(hub + under * 0.5, tip * 0.93) : r
            for column in 0..<columns {
                let glass = glass(seen, pitch * Double(column) / Double(columns), colours, pitch, pixel)
                body.append(glass.body)
                light.append(glass.light)
            }
            if level > 0 { drag(&body, &light) }
            if under > 0 { frost(&body, &light, by: (0.004 + under * 0.35) / max(r, 0.01)) }
            for column in 0..<columns {
                // Fading, the light takes the colour of the glass.
                let l = min(light[column], 1)
                let glow = colours.edge + (colours.light - colours.edge) * smooth(0.45, 1, l)
                sheet[row * columns + column] = SIMD4(glow, 1) * l + body[column] * (1 - l)
            }
        }
        var bytes = [UInt8](repeating: 0, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                let dx = (Double(x) + 0.5) * pixel - 0.5, dy = (Double(y) + 0.5) * pixel - 0.5
                let r = (dx * dx + dy * dy).squareRoot()
                guard r < outer else { continue }
                var angle = atan2(dx, -dy).truncatingRemainder(dividingBy: pitch)
                if angle < 0 { angle += pitch }
                let down = r / outer * Double(rows - 1), along = angle / pitch * Double(columns)
                let row = min(Int(down), rows - 2), left = Int(along) % columns, right = (left + 1) % columns
                let v = down - Double(row), h = along - along.rounded(.down)
                let top = sheet[row * columns + left] * (1 - h) + sheet[row * columns + right] * h
                let bottom = sheet[(row + 1) * columns + left] * (1 - h) + sheet[(row + 1) * columns + right] * h
                let colour = top * (1 - v) + bottom * v
                for channel in 0..<4 {
                    bytes[(y * n + x) * 4 + channel] = UInt8(min(max(colour[channel], 0), 1) * 255 + 0.5)
                }
            }
        }
        return CGDataProvider(data: Data(bytes) as CFData).flatMap {
            CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    /// The blades at a radius and an angle: their premultiplied colour, and apart from it the
    /// light on their edges.
    private func glass(_ r: Double, _ angle: Double, _ colours: Colours, _ pitch: Double,
                       _ pixel: Double) -> (body: SIMD4<Double>, light: Double) {
        let t = min(max((r - hub) / (tip - hub), 0), 1), lead = -sweep * pow(t, 1.5)
        // Distances are taken across the swept blade, or its edges would thicken towards the tip.
        let slope = r * 1.5 * sweep * pow(t, 0.5) / (tip - hub), lean = 1 / (1 + slope * slope).squareRoot()
        let chord = pitch * (1.04 - 0.42 * t)
        var behind = (lead - angle).truncatingRemainder(dividingBy: pitch)
        if behind < 0 { behind += pitch }
        var body = SIMD4<Double>.zero, light = 0.0
        // The blade ahead lies under the leading edge of this one and shows through it.
        for back in [behind + pitch, behind] {
            let toLead = back * r * lean, toTrail = (chord - back) * r * lean, toTip = tip - r
            let inside = min(corner(toLead, toTip, 0.03), corner(toTrail, toTip, 0.015))
            let cover = smooth(-3, 3, inside / pixel)
            guard cover > 0 else { continue }
            // Clear in the belly, dense with colour where one looks along the glass: at its edges.
            let dense = min(exp(-toLead / 0.03) + exp(-toTrail / 0.018) * 0.55 + exp(-toTip / 0.014) * 0.45, 1)
            var paint = colours.belly + (colours.edge - colours.belly) * dense, alpha = 0.34 + 0.46 * dense
            // The next blade's edge throws a soft shade on this one.
            if back < pitch {
                let gap = (pitch - back) * r * lean
                let shade = exp(-gap / 0.007) * 0.45 + exp(-gap / 0.03) * (dark ? 0.4 : 0.26)
                paint += (colours.shade - paint) * shade
                alpha += (1 - alpha) * shade * 0.6
            }
            // Light runs along the rim: a hard line on the leading edge, a glow inside it, a thin
            // line all round, none of them thinner than the screen can turn without teeth.
            let hard = max(0.0075, 3.2 * pixel), fine = max(0.005, 3 * pixel)
            let line = exp(-pow((toLead - 2 * pixel) / hard, 2)) * 0.9 + exp(-toLead / 0.02) * 0.22
                + exp(-pow((inside - 3 * pixel) / fine, 2)) * 0.38
            let lit = min(line * (0.5 + 0.5 * min(level * 2, 1)), 1) * cover, a = alpha * cover
            body = SIMD4(paint * a, a) + body * (1 - a)
            light = lit + light * (1 - a) * (1 - lit)
        }
        return (body, light)
    }

    /// The wake, laid from ahead of a blade back over it, so that it trails the turn: the glass
    /// runs together, and the light of each edge draws a tail that fades. Four times round, to
    /// close the circle.
    private func drag(_ body: inout [SIMD4<Double>], _ light: inout [Double]) {
        let turn = Double(body.count)
        let run = exp(-1 / (turn * (0.03 + 0.24 * level))), fade = exp(-1 / (turn * (0.05 + 0.42 * pow(level, 0.6))))
        let rise = exp(-1 / (turn * 0.012 * level)), mix = 0.2 + 0.55 * level, glare = 0.15 + 0.75 * level
        var glass = SIMD4<Double>.zero, tail = 0.0, soft = 0.0
        for pass in 0..<4 {
            for column in body.indices.reversed() {
                glass = body[column] * (1 - run) + glass * run
                tail = max(light[column], tail * fade)
                soft = tail * (1 - rise) + soft * rise
                guard pass == 3 else { continue }
                body[column] = (body[column] * (1 - mix) + glass * mix) * (1 - (dark ? 0.4 : 0.15) * level)
                light[column] += (soft - light[column]) * glare
            }
        }
    }

    /// Smears a ring evenly both ways, by an angle: what is under frosted glass.
    private func frost(_ body: inout [SIMD4<Double>], _ light: inout [Double], by angle: Double) {
        let n = body.count, keep = exp(-2 * .pi / Double(Self.count) / Double(n) / angle)
        var glass = SIMD4<Double>.zero, glow = 0.0
        for way in [Array(0..<n), Array((0..<n).reversed())] {
            // Each way starts from the ring's mean, near what it would settle at.
            glass = body.reduce(.zero, +) / Double(n)
            glow = light.reduce(0, +) / Double(n)
            for _ in 0..<2 {
                for i in way {
                    glass = body[i] * (1 - keep) + glass * keep
                    glow = light[i] * (1 - keep) + glow * keep
                }
            }
            for i in way {
                glass = body[i] * (1 - keep) + glass * keep
                glow = light[i] * (1 - keep) + glow * keep
                body[i] = glass
                light[i] = glow
            }
        }
    }

    /// How deep inside a corner rounded by `radius`, from the distances to its two sides.
    private func corner(_ a: Double, _ b: Double, _ radius: Double) -> Double {
        a < radius && b < radius
            ? radius - ((radius - a) * (radius - a) + (radius - b) * (radius - b)).squareRoot() : min(a, b)
    }

    private func smooth(_ from: Double, _ to: Double, _ x: Double) -> Double {
        let t = min(max((x - from) / (to - from), 0), 1)
        return t * t * (3 - 2 * t)
    }
}

extension GlassBlades {
    /// What the glass is made of: its shade, the clear belly, the dense edge, and the light on it.
    struct Colours {
        let shade, belly, edge, light: SIMD3<Double>

        init(_ shade: String, _ belly: String, _ edge: String, _ light: String) {
            func channels(_ hex: String) -> SIMD3<Double> {
                let c = NSColor(hex: hex)
                return SIMD3(c.redComponent, c.greenComponent, c.blueComponent)
            }
            self.shade = channels(shade)
            self.belly = channels(belly)
            self.edge = channels(edge)
            self.light = channels(light)
        }
    }
}

extension GlassBlades.Tint {
    func colours(dark: Bool) -> GlassBlades.Colours {
        switch (self, dark) {
        case (.own, true): .init("#050e24", "#2a68c0", "#5a9cec", "#e2f1ff")
        case (.own, false): .init("#2a62b0", "#8fc4ff", "#3d86e0", "#ffffff")
        case (.system, true): .init("#0b0e15", "#6a7484", "#a4aec0", "#f4f7fb")
        case (.system, false): .init("#5c667a", "#c3cbd8", "#7f8a9d", "#ffffff")
        case (.alert, true): .init("#24060a", "#bd343c", "#f7736d", "#ffe9e4")
        case (.alert, false): .init("#a82a30", "#ff8e8a", "#de3c3f", "#ffffff")
        }
    }

    /// The lamp as the glass gives it back: plain white over the dark gaps is a grey film.
    func gloss(dark: Bool) -> Color {
        let c = colours(dark: dark)
        return dark ? Color(c.edge * 0.6 + c.light * 0.4) : .white
    }

    /// What the far side sinks into: the glass's own depth, as plain black turns its lit edges grey.
    func depth(dark: Bool) -> Color {
        let c = colours(dark: dark)
        return Color(dark ? c.shade * 0.75 + c.belly * 0.25 : c.shade)
    }

    /// The flat middle: the card's own tone with some of the blades' in it. More on a small dial,
    /// where a pale dot would look like an eye.
    func middle(dark: Bool, value: Bool) -> Color {
        let plain = dark ? SIMD3(0.10, 0.115, 0.15) : SIMD3(0.97, 0.98, 1), share = value ? dark ? 0.18 : 0.1 : dark ? 0.24 : 0.45
        return Color(plain * (1 - share) + colours(dark: dark).belly * share)
    }
}

private extension Color {
    init(_ c: SIMD3<Double>) { self.init(.sRGB, red: c.x, green: c.y, blue: c.z) }
}
