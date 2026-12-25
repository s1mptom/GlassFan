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
    /// The dot's glow, inside its layer so that it goes where the dot goes.
    private let glowLayer = CAGradientLayer()
    /// Its tail, inside it as well: a hundred points long, stretched to what the run asks for
    /// and turned the way the dot came from.
    private let tailLayer = CAGradientLayer()
    private static let tailLength: CGFloat = 100

    /// What is drawn, so that nothing is rasterised twice for the same reading.
    private var drawnReading: String?

    /// Where they were last asked to be, in SwiftUI's coordinates, so a resize can put
    /// them back without waiting for the next reading.
    private var dotAt: CGPoint = .zero
    private var labelAt: CGPoint = .zero
    /// The dot's glides, as far back as its tail reaches.
    private var glides: [Glide] = []
    /// The first placing arrives with the screen; gliding in from a corner is not a
    /// reading moving.
    private var placed = false

    private let diameter: CGFloat = 11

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
        dotLayer.bounds = CGRect(x: 0, y: 0, width: diameter, height: diameter)
        dotLayer.cornerRadius = diameter / 2
        glowLayer.type = .radial
        glowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        glowLayer.endPoint = CGPoint(x: 1, y: 1)
        glowLayer.locations = [0, 0.3, 0.6, 1]
        glowLayer.frame = dotLayer.bounds.insetBy(dx: -18, dy: -18)
        dotLayer.addSublayer(glowLayer)
        let length = Self.tailLength, middle = diameter / 2
        let taper = CGMutablePath()
        taper.move(to: .zero)
        taper.addQuadCurve(to: CGPoint(x: length, y: middle), control: CGPoint(x: length * 0.4, y: middle * 0.6))
        taper.addQuadCurve(to: CGPoint(x: 0, y: diameter), control: CGPoint(x: length * 0.4, y: middle * 1.4))
        let mask = CAShapeLayer()
        mask.path = taper
        tailLayer.mask = mask
        tailLayer.startPoint = CGPoint(x: 0, y: 0.5)
        tailLayer.endPoint = CGPoint(x: 1, y: 0.5)
        tailLayer.anchorPoint = CGPoint(x: 0, y: 0.5)
        tailLayer.bounds = CGRect(x: 0, y: 0, width: length, height: diameter)
        tailLayer.position = CGPoint(x: middle, y: middle)
        tailLayer.transform = Self.stretch(.zero)
        dotLayer.addSublayer(tailLayer)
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

    /// Both layers' pictures. Only the label's changes with the reading; the dot is the
    /// same disc for ever, and is a rounded rectangle rather than a picture.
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
            dotLayer.backgroundColor = heat.cgColor
            glowLayer.colors = [0.5, 0.25, 0.07, 0].map { heat.withAlphaComponent($0).cgColor }
            tailLayer.colors = [0.9, 0].map { heat.withAlphaComponent($0).cgColor }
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

    // MARK: Moving

    private func place(animated: Bool, duration: CFTimeInterval = 0.8) {
        guard bounds.height > 0 else { return }
        if let glide = move(dotLayer, to: flipped(dotAt), animated: animated, duration: duration) {
            glides.append(glide)
            while glides.count > 1, glides[1].start <= glide.start - Self.tailLag { glides.removeFirst() }
            drawTail(for: glide.duration + Self.tailLag)
        } else if !animated {
            glides = []
            tailLayer.removeAnimation(forKey: "tail")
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
        guard let now = glides.last else { return [] }
        return stride(from: 0, through: now.duration + tailLag, by: 1.0 / 30).map {
            let time = now.start + $0, dot = now.place(at: time), then = time - tailLag
            let end = (glides.last { $0.start <= then } ?? glides[0]).place(at: then)
            return CGVector(dx: end.x - dot.x, dy: end.y - dot.y)
        }
    }

    private static func stretch(_ way: CGVector) -> CATransform3D {
        // Never quite nothing: a layer flattened to that has no direction to turn from.
        CATransform3DScale(CATransform3DMakeRotation(atan2(way.dy, way.dx), 0, 0, 1),
                           max(hypot(way.dx, way.dy), 0.1) / tailLength, 1, 1)
    }

    private func drawTail(for duration: CFTimeInterval) {
        let ways = Self.tail(glides)
        // Under the dot all the way: nothing to see, and nothing for the window server to draw.
        guard ways.contains(where: { hypot($0.dx, $0.dy) > diameter / 2 }),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { tailLayer.removeAnimation(forKey: "tail"); return }
        let run = CAKeyframeAnimation(keyPath: "transform")
        run.values = ways.map { Self.stretch($0) }
        run.duration = duration
        tailLayer.add(run, forKey: "tail")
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
