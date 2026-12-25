import AppKit
import SwiftUI

/// The live reading's dot, the trail behind it and the label beside it, moved by Core
/// Animation.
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
    /// Where the fan has been, oldest first, in the same coordinates.
    var trail: [FanTrail.Mark]
    /// Dimmed while a point is being set, which is what matters then.
    var dimmed: Bool
    /// How long the glide takes, matching the animation it replaces.
    var duration: CFTimeInterval = 0.8

    func makeNSView(context: Context) -> LiveMarkerView { LiveMarkerView() }

    func updateNSView(_ view: LiveMarkerView, context: Context) {
        view.show(dot: dot, label: label, reading: reading, trail: trail, dimmed: dimmed, duration: duration)
    }
}

/// The view behind `LiveMarker`: a few layers and nothing else.
final class LiveMarkerView: NSView {
    private let dotLayer = CALayer()
    private let labelLayer = CALayer()
    /// The dot's glow, inside its layer so that it goes where the dot goes.
    private let glowLayer = CAGradientLayer()
    /// The trail so far, a picture: it fades and narrows along its way, which one shape
    /// cannot, and nothing on it moves. Drawn once a reading.
    private let trailLayer = CALayer()
    /// The line from there to the dot. Shapes, for its end glides with the dot.
    private let leadLayers = LiveMarkerView.strokes(freshness: 1).map { _ in CAShapeLayer() }

    /// What is drawn, so that nothing is rasterised twice for the same reading.
    private var drawnReading: String?

    /// Where they were last asked to be, in SwiftUI's coordinates, so a resize can put
    /// them back without waiting for the next reading.
    private var dotAt: CGPoint = .zero
    private var labelAt: CGPoint = .zero
    private var trail: [FanTrail.Mark] = []
    /// The trail in the picture, counted up the screen.
    private var drawnTrail: [FanTrail.Mark] = []
    private var heat = NSColor.orange
    /// The first placing arrives with the screen; gliding in from a corner is not a
    /// reading moving.
    private var placed = false

    private let diameter: CGFloat = 11

    init() {
        super.init(frame: .zero)
        let root = CALayer()
        root.addSublayer(trailLayer)
        leadLayers.forEach(root.addSublayer)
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
        for (layer, stroke) in zip(leadLayers, Self.strokes(freshness: 1)) {
            layer.lineWidth = stroke.width
        }
    }

    required init?(coder: NSCoder) { fatalError("LiveMarkerView is not made from a nib") }

    /// Decoration: every click belongs to the plot underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        redraw()
        drawnTrail = []
        drawTrail()
    }

    override func layout() {
        super.layout()
        // The y flip needs the height, and the height is only known here.
        place(animated: false)
    }

    func show(dot: CGPoint, label: CGPoint, reading: String, trail: [FanTrail.Mark],
              dimmed: Bool, duration: CFTimeInterval) {
        dotAt = dot
        labelAt = label
        self.trail = trail
        if reading != drawnReading { drawnReading = reading; redraw() }
        let settled = placed
        place(animated: settled, duration: duration)
        placed = true
        for layer in [labelLayer, glowLayer, trailLayer] + leadLayers {
            set(opacity: dimmed ? 0.25 : 1, on: layer, animated: settled)
        }
    }

    // MARK: Drawing

    /// Both layers' pictures. Only the label's changes with the reading; the dot is the
    /// same disc for ever, and is a rounded rectangle rather than a picture.
    private func redraw() {
        let appearance = effectiveAppearance
        let scale = window?.backingScaleFactor ?? 2
        var ink = NSColor.white, surface = NSColor.black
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
            // One over another here, where the picture keeps the strongest: each adds what is missing.
            var under = 0.0
            for (layer, stroke) in zip(leadLayers, Self.strokes(freshness: 1)) {
                layer.strokeColor = heat.withAlphaComponent((stroke.alpha - under) / (1 - under)).cgColor
                under = stroke.alpha
            }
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

    /// What a stretch of trail is drawn with, by how long ago the fan was there: the wide
    /// and faint strokes under the bright one are its soft edge.
    private static func strokes(freshness: Double) -> [(width: CGFloat, alpha: Double)] {
        [(3.4, 0.22), (1.6, 0.55), (0, 0.95)].map { (1 + 3.5 * freshness + $0, $1 * pow(freshness, 1.5)) }
    }

    private func drawTrail() {
        let marks = trail.map { FanTrail.Mark(at: flipped($0.at), freshness: $0.freshness, joined: $0.joined) }
        guard marks != drawnTrail else { return }
        drawnTrail = marks
        let box = marks.reduce(CGRect.null) { $0.union(CGRect(origin: $1.at, size: .zero)) }.insetBy(dx: -6, dy: -6).integral
        withoutAnimation {
            trailLayer.contents = picture(of: marks, in: box, scale: window?.backingScaleFactor ?? 2)
            if !marks.isEmpty { trailLayer.frame = box }
        }
    }

    /// Drawn in greys and then coloured through them: the trail crosses itself, and greys
    /// can be told to keep the lighter, where strokes of a translucent colour would add up.
    private func picture(of marks: [FanTrail.Mark], in box: CGRect, scale: CGFloat) -> CGImage? {
        guard marks.contains(where: \.joined) else { return nil }
        func context(_ space: CGColorSpace, _ alpha: CGImageAlphaInfo) -> CGContext? {
            let context = CGContext(data: nil, width: Int(box.width * scale), height: Int(box.height * scale),
                                    bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: alpha.rawValue)
            context?.scaleBy(x: scale, y: scale)
            context?.translateBy(x: -box.minX, y: -box.minY)
            return context
        }
        guard let greys = context(CGColorSpaceCreateDeviceGray(), .none),
              let coloured = context(CGColorSpace(name: CGColorSpace.sRGB)!, .premultipliedLast) else { return nil }
        greys.setBlendMode(.lighten)
        greys.setLineCap(.round)
        var from = marks[0].at
        for (index, mark) in marks.enumerated().dropFirst() {
            guard mark.joined else { from = mark.at; continue }
            // Halfway to the next point rather than to this one, which rounds the corners.
            let next = index + 1 < marks.count && marks[index + 1].joined ? marks[index + 1].at : mark.at
            let to = CGPoint(x: (mark.at.x + next.x) / 2, y: (mark.at.y + next.y) / 2)
            for stroke in Self.strokes(freshness: mark.freshness) {
                greys.setLineWidth(stroke.width)
                greys.setStrokeColor(gray: stroke.alpha, alpha: 1)
                greys.move(to: from)
                greys.addQuadCurve(to: to, control: mark.at)
                greys.strokePath()
            }
            from = to
        }
        guard let mask = greys.makeImage() else { return nil }
        coloured.clip(to: box, mask: mask)
        coloured.setFillColor(heat.cgColor)
        coloured.fill(box)
        return coloured.makeImage()
    }

    // MARK: Moving

    private func place(animated: Bool, duration: CFTimeInterval = 0.8) {
        guard bounds.height > 0 else { return }
        move(dotLayer, to: flipped(dotAt), animated: animated, duration: duration)
        move(labelLayer, to: flipped(labelAt), animated: animated, duration: duration)
        drawTrail()
        lead(animated: animated, duration: duration)
    }

    /// The trail's own end follows the dot, on the dot's glide: a trail that reached the new
    /// reading at once would run ahead of it.
    private func lead(animated: Bool, duration: CFTimeInterval) {
        let line = CGMutablePath()
        // Where a trail begins there is no line yet, only the place the next one grows from.
        line.move(to: flipped(trail.last?.at ?? dotAt))
        line.addLine(to: flipped(dotAt))
        for layer in leadLayers {
            let from = layer.presentation()?.path ?? layer.path
            withoutAnimation { layer.path = line }
            glide(layer, "path", from: from, to: line, animated: animated && trail.last?.joined == true, duration: duration)
        }
    }

    /// SwiftUI counts down the screen and layers count up it.
    private func flipped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x, y: bounds.height - point.y)
    }

    private func move(_ layer: CALayer, to point: CGPoint, animated: Bool, duration: CFTimeInterval) {
        // From where it actually is, not from where the last one was aiming: a reading
        // that lands mid-glide carries on from here rather than jumping back.
        let from = layer.presentation()?.position ?? layer.position
        withoutAnimation { layer.position = point }
        glide(layer, "position", from: from, to: point, animated: animated, duration: duration)
    }

    private func glide<Value: Equatable>(_ layer: CALayer, _ key: String, from: Value?, to: Value,
                                         animated: Bool, duration: CFTimeInterval) {
        guard animated, let from, from != to else { layer.removeAnimation(forKey: "move"); return }
        let glide = CABasicAnimation(keyPath: key)
        glide.fromValue = from
        glide.toValue = to
        glide.duration = duration
        glide.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        layer.add(glide, forKey: "move")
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
