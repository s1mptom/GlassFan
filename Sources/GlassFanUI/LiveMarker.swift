import AppKit
import SwiftUI

/// The live reading's dot, the tail it leaves on the run and the label beside it, moved by
/// Core Animation.
///
/// They were two SwiftUI views with `.animation(.easeInOut(duration: 0.8))` keyed on the
/// reading - and a reading arrives every second, so an animation was in flight four
/// fifths of the time. Every frame of an in-flight SwiftUI animation lays the whole
/// window out again, at the display's rate: on a busy Mac, which is when the readings
/// move most, that measured eleven points of a core and three quarters of everything
/// this screen cost. Here the layers are told where to go once a second and the render
/// server moves them, so between readings the app does nothing at all.
struct LiveMarker: NSViewRepresentable {
    /// The dot's centre, in the editor's coordinates - y down, as SwiftUI has it.
    var dot: CGPoint
    /// The label's centre, in the same coordinates.
    var label: CGPoint
    var reading: String
    /// Dimmed while a point is being set, which is what matters then.
    var dimmed: Bool
    /// How long the glide takes, matching the animation it replaces.
    var duration: CFTimeInterval = 0.8

    func makeNSView(context: Context) -> LiveMarkerView { LiveMarkerView() }

    func updateNSView(_ view: LiveMarkerView, context: Context) {
        view.show(dot: dot, label: label, reading: reading, dimmed: dimmed, duration: duration)
    }
}

/// The view behind `LiveMarker`: a few layers and nothing else.
final class LiveMarkerView: NSView {
    private let dotLayer = CALayer()
    private let labelLayer = CALayer()
    /// The dot's parts, inside its layer so that they go where the dot goes, from the bottom
    /// up. The tail is a picture, stretched to what the run asks for and turned the way the dot
    /// came from; the bead of orange glass is the dot itself, and the faster it goes the larger
    /// it is, its glow with it.
    private let tailLayer = CALayer()
    private let glowLayer = CAGradientLayer()
    private let beadLayer = CALayer()
    private static let tailSize = CGSize(width: 200, height: 70)
    /// The bead's picture, 18 points across in air enough for its rim.
    private static let beadSize = CGSize(width: 24, height: 24)
    /// The dot in points, still and at full tilt.
    static let atRest: CGFloat = 10, atSpeed: CGFloat = 16

    /// What is drawn, so that nothing is rasterised twice for the same reading.
    private var drawnReading: String?
    /// The dot's pictures, once for each colour: every visit to the curve makes a new view, and
    /// drawing them there would hold up the drop on its way across the picker.
    private static var pictures: [NSColor: (tail: CGImage?, bead: CGImage?)] = [:]

    /// Where they were last asked to be, in SwiftUI's coordinates, so a resize can put
    /// them back without waiting for the next reading.
    private var dotAt: CGPoint = .zero
    private var labelAt: CGPoint = .zero
    /// The dot's glides, as far back as its tail reaches.
    private var glides: [Glide] = []
    /// The first placing arrives with the screen; gliding in from a corner is not a
    /// reading moving.
    private var placed = false

    init() {
        super.init(frame: .zero)
        let root = CALayer()
        root.addSublayer(dotLayer)
        root.addSublayer(labelLayer)
        // Layer-hosting, and the layer is set before `wantsLayer`. The other way round
        // makes the view layer-*backed*, and AppKit then wraps every write to these
        // layers in an implicit animation of its own.
        layer = root
        wantsLayer = true
        dotLayer.bounds = CGRect(x: 0, y: 0, width: Self.atRest, height: Self.atRest)
        glowLayer.type = .radial
        glowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        glowLayer.endPoint = CGPoint(x: 1, y: 1)
        glowLayer.locations = [0, 0.3, 0.6, 1]
        glowLayer.frame = dotLayer.bounds.insetBy(dx: -15, dy: -15)
        tailLayer.anchorPoint = CGPoint(x: 0, y: 0.5)
        tailLayer.bounds.size = Self.tailSize
        tailLayer.transform = Self.stretch(.zero)
        beadLayer.bounds.size = Self.beadSize
        beadLayer.transform = CATransform3DMakeScale(Self.atRest / 18, Self.atRest / 18, 1)
        // It is shown at half its pixels or less.
        beadLayer.minificationFilter = .trilinear
        for layer in [tailLayer, beadLayer] { layer.position = CGPoint(x: Self.atRest / 2, y: Self.atRest / 2) }
        [tailLayer, glowLayer, beadLayer].forEach(dotLayer.addSublayer)
    }

    required init?(coder: NSCoder) { fatalError("LiveMarkerView is not made from a nib") }

    /// Decoration: every click belongs to the plot underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
    }

    override func layout() {
        super.layout()
        // The y flip needs the height, and the height is only known here.
        place(animated: false)
    }

    func show(dot: CGPoint, label: CGPoint, reading: String, dimmed: Bool, duration: CFTimeInterval) {
        dotAt = dot
        labelAt = label
        if reading != drawnReading { drawnReading = reading; redraw() }
        let settled = placed
        place(animated: settled, duration: duration)
        placed = true
        for layer in [labelLayer, glowLayer, tailLayer] {
            set(opacity: dimmed ? 0.25 : 1, on: layer, animated: settled)
        }
    }

    // MARK: Drawing

    /// The label's picture, which changes with the reading, and the dot's, which change only
    /// with its colour.
    private func redraw() {
        let appearance = effectiveAppearance
        let scale = window?.backingScaleFactor ?? 2
        var heat = NSColor.orange, ink = NSColor.white, surface = NSColor.black
        appearance.performAsCurrentDrawingAppearance {
            // Settled here: left adaptive, it is asked again outside, and a light window on a
            // dark Mac got the dark one's orange with its next reading.
            heat = NSColor(Palette.heat).usingColorSpace(.sRGB) ?? heat
            ink = NSColor(Palette.ink)
            surface = NSColor(Palette.surface)
        }
        withoutAnimation {
            let dark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let pictures = Self.pictures[heat] ?? (Self.tailPicture(heat, dark: dark), Self.beadPicture(heat, dark: dark))
            Self.pictures[heat] = pictures
            glowLayer.colors = [0.5, 0.25, 0.07, 0].map { heat.withAlphaComponent($0).cgColor }
            tailLayer.contents = pictures.tail
            beadLayer.contents = pictures.bead
            if let reading = drawnReading,
               let (image, size) = pill(reading, ink: ink, surface: surface,
                                        appearance: appearance, scale: scale) {
                labelLayer.contents = image
                labelLayer.contentsScale = scale
                labelLayer.bounds = CGRect(origin: .zero, size: size)
            }
        }
    }

    /// The reading on its capsule, drawn once per reading: an 11pt line with monospaced
    /// digits, nine points of air either side and four above and below, on the same
    /// translucent capsule the rest of the interface uses for a small label.
    private func pill(_ reading: String, ink: NSColor, surface: NSColor,
                      appearance: NSAppearance, scale: CGFloat) -> (CGImage, CGSize)? {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        let text = NSAttributedString(string: reading, attributes: [.font: font, .foregroundColor: ink])
        let textSize = text.size()
        let size = CGSize(width: ceil(textSize.width) + 18, height: ceil(textSize.height) + 8)
        guard let context = CGContext(data: nil,
                                      width: Int(size.width * scale), height: Int(size.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                          | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.scaleBy(x: scale, y: scale)
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        appearance.performAsCurrentDrawingAppearance {
            let capsule = NSBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 0.25, dy: 0.25),
                                       xRadius: size.height / 2, yRadius: size.height / 2)
            surface.withAlphaComponent(0.82).setFill()
            capsule.fill()
            ink.withAlphaComponent(0.12).setStroke()
            capsule.lineWidth = 0.5
            capsule.stroke()
            text.draw(at: CGPoint(x: 9, y: (size.height - textSize.height) / 2))
        }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().map { ($0, size) }
    }

    /// Colour and coverage at each place, `x` from the left edge and `y` up from the middle.
    private static func picture(_ size: CGSize, scale: Int, _ colour: (Double, Double) -> (rgb: SIMD3<Double>, alpha: Double)) -> CGImage? {
        let width = Int(size.width) * scale, height = Int(size.height) * scale
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for row in 0..<height {
            for column in 0..<width {
                let (rgb, alpha) = colour((Double(column) + 0.5) / Double(scale), (Double(height) / 2 - Double(row) - 0.5) / Double(scale))
                let at = (row * width + column) * 4, premultiplied = (rgb * alpha * 255).clamped(lowerBound: .zero, upperBound: .init(repeating: alpha * 255))
                for channel in 0..<3 { pixels[at + channel] = UInt8(premultiplied[channel]) }
                pixels[at + 3] = UInt8(alpha * 255)
            }
        }
        return CGDataProvider(data: Data(pixels) as CFData).flatMap {
            CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                    provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    private static func channels(_ colour: NSColor) -> SIMD3<Double> {
        SIMD3(colour.redComponent, colour.greenComponent, colour.blueComponent)
    }

    private static func smoothstep(_ from: Double, _ to: Double, _ x: Double) -> Double {
        let t = min(max((x - from) / (to - from), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// Light rather than a shape: a hot heart that thins, in a haze that spreads and reddens
    /// as it gets older, and no edge anywhere.
    private static func tailPicture(_ heat: NSColor, dark: Bool) -> CGImage? {
        let warm = channels(heat), hot = warm + (SIMD3(1, 1, 1) - warm) * (dark ? 0.65 : 0.25)
        let old = warm + (SIMD3(0.95, 0.3, 0.55) - warm) * (dark ? 0.8 : 0.4)
        // All blur: at twice or three times the pixels it looks the same and takes ten times as long.
        return picture(tailSize, scale: 1) { x, y in
            let age = x / tailSize.width, left = 1 - age, end = smoothstep(0, 0.25, left)
            let heart = exp(-pow(y / (3.4 * pow(left, 0.6) + 0.4), 2)) * pow(left, 1.7) * end
            let haze = exp(-pow(y / (6 + 10 * sin(.pi * pow(age, 0.55))), 2)) * pow(left, 1.2) * end * 0.42 * min(age * 10, 1)
            let glow = warm + (old - warm) * min(age * 1.1 + min(abs(y) / 13, 1) * 0.25, 1)
            return (glow + (hot - glow) * heart * left * 0.9, 1 - (1 - heart * 0.95) * (1 - haze))
        }
    }

    /// A bead of orange glass, satin rather than polished, lit from the top left as the cards are:
    /// thinner towards its edge, deeper where the light goes in, a little brighter on the far side
    /// where it gathers, a breath of the lamp on it, a soft light rim and a dark line round it.
    private static func beadPicture(_ heat: NSColor, dark: Bool) -> CGImage? {
        let warm = channels(heat), white = SIMD3<Double>(1, 1, 1), deep = warm * SIMD3(0.94, 0.8, 0.72), radius = 9.0
        return picture(beadSize, scale: 3) { x, y in
            let x = x - beadSize.width / 2, out = hypot(x, y), depth = radius - out
            let lit = (0.87 * y - 0.5 * x) / max(out, 0.01)
            func rim(_ depth: Double) -> Double {
                exp(-pow((depth - 0.7) / 0.75, 2)) * (0.07 + 0.42 * pow(max(lit, 0), 1.5) + 0.17 * pow(max(-lit, 0), 2))
            }
            func spot(_ atX: Double, _ atY: Double, _ width: Double, _ height: Double) -> Double {
                exp(-pow((x - atX) / width, 2) - pow((y - atY) / height, 2))
            }
            let inside = smoothstep(-0.4, 0.4, depth)
            var rgb = SIMD3<Double>.zero, alpha = 0.0
            func lay(_ colour: SIMD3<Double>, _ cover: Double) {
                let total = cover + alpha * (1 - cover)
                if total > 0 { rgb = (colour * cover + rgb * alpha * (1 - cover)) / total }
                alpha = total
            }
            lay(.zero, exp(-pow((depth + 0.45) / 0.5, 2)) * (dark ? 0.4 : 0.08))
            lay(white, inside * (dark ? 0.08 : 0.25))
            lay(warm + (deep - warm) * smoothstep(-2, 6, y), inside * (0.6 + 0.4 * smoothstep(9, 6.8, out)))
            lay(warm + (white - warm) * 0.55, inside * 0.34 * spot(1.6, -3.2, 5, 3.8))
            lay(white, inside * 0.28 * spot(-2.2, 3.4, 3.6, 3))
            let light = SIMD3(rim(depth + 0.15), rim(depth), rim(depth - 0.15)) * inside, most = light.max()
            if most > 0 { lay(light / most, most) }
            return (rgb, alpha)
        }
    }

    // MARK: Moving

    private func place(animated: Bool, duration: CFTimeInterval = 0.8) {
        guard bounds.height > 0 else { return }
        if let glide = move(dotLayer, to: flipped(dotAt), animated: animated, duration: duration) {
            glides.append(glide)
            while glides.count > 1, glides[1].start <= glide.start - Self.tailLag { glides.removeFirst() }
            drawTail(for: glide.duration + Self.tailLag)
        } else if !animated {
            glides = []
            stopTail()
        }
        move(labelLayer, to: flipped(labelAt), animated: animated, duration: duration)
    }

    /// SwiftUI counts down the screen and layers count up it.
    private func flipped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: bounds.height - point.y)
    }

    /// The glide it set off on, if it did.
    @discardableResult
    private func move(_ layer: CALayer, to point: CGPoint, animated: Bool, duration: CFTimeInterval) -> Glide? {
        // Told the same place again, as every redraw of the page does, it is on its way there.
        if animated, layer.position == point { return nil }
        // From where it actually is, not from where the last one was aiming: a reading
        // that lands mid-glide carries on from here rather than jumping back.
        let from = layer.presentation()?.position ?? layer.position
        withoutAnimation { layer.position = point }
        guard animated else { layer.removeAnimation(forKey: "move"); return nil }
        let glide = CABasicAnimation(keyPath: "position")
        glide.fromValue = from
        glide.toValue = point
        glide.duration = duration
        glide.timingFunction = Glide.timing
        layer.add(glide, forKey: "move")
        return Glide(from: from, to: point, start: CACurrentMediaTime(), duration: duration)
    }

    /// One run of the dot.
    struct Glide {
        var from: CGPoint, to: CGPoint
        var start: CFTimeInterval, duration: CFTimeInterval

        /// Eased in and out by 3t² - 2t³, which is this curve exactly.
        static let timing = CAMediaTimingFunction(controlPoints: 1 / 3, 0, 2 / 3, 1)

        func place(at time: CFTimeInterval) -> CGPoint {
            let t = min(max((time - start) / duration, 0), 1), way = t * t * (3 - 2 * t)
            return CGPoint(x: from.x + (to.x - from.x) * way, y: from.y + (to.y - from.y) * way)
        }
    }

    /// The tail ends where the dot was this long ago. So a leap draws it long, a crawl keeps it
    /// under the dot, and it is gone this long after the dot has stopped.
    static let tailLag: CFTimeInterval = 0.5

    /// The way from the dot to its tail's end, every thirtieth of a second from the start of
    /// the last of its glides until they meet.
    static func tail(_ glides: [Glide]) -> [CGVector] {
        let places = places(glides)
        return zip(places, places.dropFirst(lagSteps)).map { CGVector(dx: $0.x - $1.x, dy: $0.y - $1.y) }
    }

    /// How fast the dot goes at the same moments, in points a second. Over the last tenth of a
    /// second, so that a reading that lands in mid-glide does not make it jump.
    static func speeds(_ glides: [Glide]) -> [CGFloat] {
        let places = places(glides)
        let steps = zip(places, places.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        return places.indices.dropFirst(lagSteps).map { steps[$0 - 3..<$0].reduce(0, +) * 10 }
    }

    /// The dot across, in points. An ordinary reading moves it at 15 to 70 points a second and
    /// must show, a leap goes at 500 and must not blow it up.
    static func size(at speed: CGFloat) -> CGFloat {
        atRest + (atSpeed - atRest) * (1 - exp(-speed / 120))
    }

    private static let lagSteps = Int((tailLag * 30).rounded())

    /// Where the dot is every thirtieth of a second, from a tail's time before its last glide
    /// until that glide's tail is gone.
    private static func places(_ glides: [Glide]) -> [CGPoint] {
        guard let now = glides.last else { return [] }
        return (-lagSteps...Int((now.duration * 30).rounded()) + lagSteps).map {
            let time = now.start + Double($0) / 30
            return (glides.last { $0.start <= time } ?? glides[0]).place(at: time)
        }
    }

    /// A short tail is a thin one too, or a nudge would puff.
    private static func stretch(_ way: CGVector) -> CATransform3D {
        let length = hypot(way.dx, way.dy)
        // Never quite nothing: a layer flattened to that has no direction to turn from. And
        // longer than the way, for the end of the picture is too faint to see.
        return CATransform3DScale(CATransform3DMakeRotation(atan2(way.dy, way.dx), 0, 0, 1),
                                  max(length * 1.2, 0.1) / tailSize.width, 0.35 + 0.65 * min(length / 70, 1), 1)
    }

    private func drawTail(for duration: CFTimeInterval) {
        let ways = Self.tail(glides), sizes = Self.speeds(glides).map(Self.size)
        // The tail under the dot all the way and the dot as at rest: nothing to see, and nothing
        // for the window server to draw.
        guard ways.contains(where: { hypot($0.dx, $0.dy) > Self.atRest / 2 }) || sizes.contains(where: { $0 > Self.atRest + 0.2 }),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { stopTail(); return }
        func run(_ layer: CALayer, _ key: String, _ values: [Any]) {
            let run = CAKeyframeAnimation(keyPath: key)
            run.values = values
            run.duration = duration
            layer.add(run, forKey: key)
        }
        run(tailLayer, "transform", ways.map { Self.stretch($0) })
        run(beadLayer, "transform.scale", sizes.map { $0 / 18 })
        run(glowLayer, "transform.scale", sizes.map { $0 / Self.atRest })
    }

    private func stopTail() {
        // By name: the glow may be in the middle of fading.
        tailLayer.removeAnimation(forKey: "transform")
        [glowLayer, beadLayer].forEach { $0.removeAnimation(forKey: "transform.scale") }
    }

    private func set(opacity: Float, on layer: CALayer, animated: Bool) {
        guard layer.opacity != opacity else { return }
        guard animated else { withoutAnimation { layer.opacity = opacity }; return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
        fade.toValue = opacity
        fade.duration = 0.15
        fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
        withoutAnimation { layer.opacity = opacity }
        layer.add(fade, forKey: "fade")
    }

    private func withoutAnimation(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
