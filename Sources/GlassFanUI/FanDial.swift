import SwiftUI
import AppKit
import FanKit

/// The fan gauge: an arc for how fast it is turning, glass blades that turn at a speed
/// proportional to the rpm, and a flat middle with the number on it.
struct FanDial: View {
    let rpm: Double
    let limits: FanLimits
    let controlled: Bool
    /// The fan is in trouble - running away on the emergency rule, or refusing the
    /// writes sent to it. Either way the gauge should not look like business as usual.
    var alert = false
    var size: CGFloat = 132
    var showsCaption = true
    /// At sidebar size the reading is already spelled out next to the dial, and a
    /// second copy inside it just crowds the blades.
    var showsValue = true
    /// For a fan held at a speed: that speed, for the number, and how far round the arc has got
    /// to it. The blades go on turning as the fan does.
    var setting: (rpm: Double, share: Double)?

    /// The disc runs at one of ten speeds rather than at a speed computed from the
    /// reading.
    ///
    /// Nothing here is a real rotation anyway - a fan at 2600 rpm turns 43 times a
    /// second and would strobe - so tracking the reading exactly buys no honesty,
    /// while a reading that wanders by twenty rpm would keep nudging the speed and
    /// the width of the air. Banding the range into steps means the disc holds one
    /// speed until the fan has actually moved up or down a notch.
    private static let speedSteps = 10
    private static let topSpinRate: Double = 300

    // A constant, not a var: a private var with a default value makes the
    // memberwise initializer private under Swift 6.2 (Xcode 26), which is what the
    // release builds use.
    private let visibility = WindowVisibility.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var discImage: CGImage?

    /// Share of the fan's top speed, not of the span above its minimum: measured from
    /// the minimum, an idling fan fills under one percent of the arc and the dial reads
    /// as broken.
    ///
    /// Computed from the rpm rounded to twenty. A real fan's reading wanders by a
    /// few rpm every second, and every wander re-launched the arc's spring; a
    /// spring most of a second long re-launched every second is an animation that
    /// never stops - and every frame of it is a display cycle for the window, in
    /// which AppKit lays out whatever is dirty. On the overview that is Swift
    /// Charts, which is not cheap to lay out, a hundred and twenty times a second,
    /// on account of a dial moving by one part in five thousand. With the window
    /// closed, too.
    private var fraction: Double {
        if let setting { return setting.share }
        guard rpm > 0, limits.maxRPM > 0 else { return 0 }
        let settled = (rpm / 50).rounded() * 50
        return min(max(settled / limits.maxRPM, 0), 1)
    }

    /// Which of the ten speeds this reading falls in. Zero only when the fan has
    /// actually stopped, which on Apple silicon it does.
    private var speedLevel: Int {
        guard rpm > 0, limits.maxRPM > 0 else { return 0 }
        let share = min(max(rpm / limits.maxRPM, 0), 1)
        return max(Int((share * Double(Self.speedSteps)).rounded(.up)), 1)
    }

    /// Degrees per second: a legible stand-in that still reads faster when the fan
    /// is faster.
    private var spinRate: Double {
        Double(speedLevel) / Double(Self.speedSteps) * Self.topSpinRate
    }

    /// How far towards full speed the blades are drawn: their wake grows with it.
    private var level: Double {
        Double(speedLevel) / Double(Self.speedSteps)
    }

    private var tint: GlassBlades.Tint { alert ? .alert : controlled ? .own : .system }

    /// A stopped fan steps back, and from half speed on the glass is all there.
    private var presence: Double { 0.76 + 0.24 * min(level * 2, 1) }

    /// The arc's width. On a small dial a little thicker, or next to the blades it is a hair.
    private var line: CGFloat { size * (showsValue ? 0.023 : 0.032) }

    var body: some View {
        ZStack {
            track
            arc
            blades
            middle
            if showsValue { readout }
        }
        .frame(width: size, height: size)
        // An arc, turning blades and a number say nothing to VoiceOver on their own,
        // so the dial speaks as one control instead of as its parts.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(alert
                            ? L10n.t("Вентилятор, нужно внимание", "Fan, needs attention")
                            : controlled
                              ? L10n.t("Вентилятор под управлением", "Fan under control")
                              : L10n.t("Вентилятор", "Fan"))
        .accessibilityValue(L10n.t("\(Format.rpm(rpm)) оборотов в минуту",
                                   "\(Format.rpm(rpm)) rpm"))
    }

    private var track: some View {
        Circle()
            // Under the arc, which keeps its whole width inside the dial.
            .inset(by: line / 2)
            .trim(from: 0, to: 0.75)
            .stroke(Palette.ink.opacity(0.09),
                    style: StrokeStyle(lineWidth: line, lineCap: .round))
            .rotationEffect(.degrees(135))
    }

    /// The speed arc, drawn and animated by Core Animation.
    ///
    /// It was a SwiftUI shape with `.animation(.smooth)` on its trim. That kept
    /// the shape in an animation that never quite settled, and a shape in
    /// flight is re-rasterised by CoreGraphics on every frame - a gradient
    /// stroke, twice, at the display's refresh rate. Measured with the disc
    /// paused and the chart off: 15.9% of a core with those modifiers, 2.0%
    /// without. A `strokeEnd` on a shape layer animates on the render server
    /// and costs the process nothing after the write.
    private var arc: some View {
        ArcLayer(size: size, line: line, fraction: fraction, eases: setting == nil, colors: arcColors,
                 glow: showsValue ? glow : nil, glowColors: glowColors)
            .frame(width: size, height: size)
    }

    /// How strongly the arc shines, 0 to 1. A fan left to the system is nobody's doing, and
    /// barely does; a stopped one does not. On a light window a colour laid on thick is
    /// a stain, not a light.
    private var glow: Double {
        guard fraction > 0 else { return 0 }
        let strength = alert || controlled ? (scheme == .dark ? 1 : 0.7) : 0.4
        return (0.35 + 0.65 * fraction) * strength
    }

    /// The arc's own colours, but white where the arc is grey: a grey glow on a light window
    /// is a smudge.
    private var glowColors: [CGColor] {
        alert || controlled ? arcColors : [.white, .white]
    }

    /// Resolved against the dial's own scheme. A layer takes plain colours, and asked for
    /// one with no scheme given, an adaptive colour answers for the system's appearance:
    /// on a light window over dark macOS the arc came out white on white.
    private var arcColors: [CGColor] {
        let colors = alert ? [Palette.critical, Palette.critical]
            : controlled ? [Palette.calm, Palette.series[2]]
            : [Palette.ink.opacity(0.42), Palette.ink.opacity(0.42)]
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        return colors.map { $0.resolve(in: environment).cgColor }
    }

    /// The blades at this speed step, at twice the screen's own pixels: a picture turned at the
    /// screen's own has teeth. Rounded up, or a window being resized would have the speed ring's
    /// drawn afresh for every point.
    private var picture: GlassBlades {
        let pixels = size * displayScale * 2
        return GlassBlades(pixels: Int((pixels / 64).rounded(.up)) * 64, tint: tint,
                           dark: scheme == .dark, level: level, value: showsValue)
    }

    /// The turning disc: a picture, turned by the render server.
    ///
    /// The blades used to turn in SwiftUI, a `TimelineView` re-evaluating the
    /// dial sixty times a second. The dial itself was cheap; the problem was
    /// what every one of those frames did to the rest of the window. Any
    /// animation in a SwiftUI window makes `NSHostingView.layout()` walk the
    /// whole tree and recompute its preferences on each frame, and on the
    /// overview that tree contains a chart of seven hundred marks. Bisected
    /// with the window closed: two dials, 19% of a core; no dials, 5.6%.
    ///
    /// So the disc is drawn to a bitmap once per speed step - ten of them
    /// across the range - and an animation on the layer turns it. That
    /// runs on the render server, on the GPU, and the process does nothing per
    /// frame at all. A change of speed reads the angle back from the
    /// presentation layer and restarts from there, so nothing jumps.
    private var disc: some View {
        SpinningDisc(image: discImage, size: size, degreesPerSecond: spinRate,
                     paused: spinRate == 0 || !visibility.isVisible || reduceMotion)
            .frame(width: size, height: size)
            .task(id: picture) {
                let picture = picture
                let drawn = await Task.detached(priority: .userInitiated) { picture.picture() }.value
                // Two speeds in a row are drawn side by side, and the first may come in last.
                if !Task.isCancelled { discImage = drawn }
            }
    }

    /// The blades in the dish they lie in, and the lamp at the top left, which stands still as they
    /// turn. They are painted fully lit and what is far from the lamp is shaded, so that the
    /// glass near it keeps its colour instead of going milky under a white veil.
    private var blades: some View {
        let dark = scheme == .dark, tip = size * GlassBlades.tip(value: showsValue)
        let band = tip - size * GlassBlades.hub(value: showsValue)
        let depth = tint.depth(dark: dark), gloss = tint.gloss(dark: dark)
        let far = dark ? 0.5 : 0.3, near = dark ? 0.26 : 0.14
        return ZStack {
            Circle().fill(dark ? .black.opacity(0.34) : .white.opacity(0.4))
                .frame(width: tip * 2 + size * 0.012, height: tip * 2 + size * 0.012)
            Group {
                disc
                ZStack {
                    Circle().fill(AngularGradient(stops: [
                        .init(color: depth.opacity(far), location: 0),
                        .init(color: depth.opacity(near), location: 0.2),
                        .init(color: depth.opacity(0), location: 0.42),
                        .init(color: depth.opacity(0), location: 0.58),
                        .init(color: depth.opacity(near), location: 0.8),
                        .init(color: depth.opacity(far), location: 1),
                    ], center: .center, angle: .degrees(45)))
                    // Broad and soft: a fine line of gloss reads as a scratch.
                    Circle()
                        .stroke(AngularGradient(stops: [
                            .init(color: gloss.opacity(0), location: 0.49),
                            .init(color: gloss.opacity(dark ? 0.24 : 0.5), location: 0.625),
                            .init(color: gloss.opacity(0), location: 0.76),
                        ], center: .center), lineWidth: band * 0.3)
                        .padding(band * 0.22)
                        .blur(radius: band * 0.11)
                }
                .frame(width: tip * 2, height: tip * 2)
                .mask(Circle())
                // One picture: the blades turn under it, and left as it is it would be blurred
                // afresh on every frame of that.
                .drawingGroup()
            }
            .opacity(presence)
        }
    }

    /// A flat pane of frosted glass, whether there is a number on it or not. The blades going by
    /// under it are in their own picture, blurred already.
    private var middle: some View {
        let dark = scheme == .dark, side = size * 2 * GlassBlades.hub(value: showsValue)
        return Circle().fill(tint.middle(dark: dark, value: showsValue).opacity(0.55))
            .overlay(Circle().strokeBorder(
                LinearGradient(colors: [.white.opacity(dark ? 0.42 : 1), .white.opacity(dark ? 0.12 : 0.5)],
                               startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: max(size * 0.006, 0.6)))
            .frame(width: side, height: side)
    }

    private var readout: some View {
        VStack(spacing: 0) {
            Text(Format.rpm(setting?.rpm ?? rpm))
                // Four digits, and air between them and the rim of the middle.
                .font(.system(size: size * 0.196, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(Palette.ink)
                // Digits roll to the new value rather than being swapped out
                // from under the eye.
                // Deliberately not `.contentTransition(.numericText)`.
                // Rolling the digits looks lovely and, measured against
                // the same build without it, cost about fifteen points of
                // a core: it morphs glyphs at this size twice a second,
                // once per dial. A fan utility that warms the machine to
                // animate its own readout has argued itself out of a job.
            if showsCaption {
                Text(L10n.t("об/мин", "rpm"))
                    // A caption at any size of the dial.
                    .font(.system(size: min(max(10, size * 0.074), 15)))
                    // Lighter than the card, the middle takes more ink for a caption.
                    .foregroundStyle(Palette.ink.opacity(0.7))
                    .offset(y: size * -0.02)
            }
        }
    }
}

/// A bitmap on a layer, turned by Core Animation at a rate in degrees per
/// second. Speed changes are continuous: the current angle is read from the
/// presentation layer and the new animation starts there.
///
/// Layer-hosting, not layer-backed: the view supplies its own `CALayer` before
/// `wantsLayer` is set, so AppKit neither manages the layer's display nor
/// wraps writes to it in implicit animations. The first version was
/// layer-backed and rewrote `frame`, `position` and `contents` on every
/// SwiftUI update; AppKit answered each write with an `NSAnimationContext`
/// group and a redisplay, and with the window shown the two dials alone cost
/// 26% of a core. Now nothing here is written unless it changed, and every
/// write happens with implicit actions off.
private struct SpinningDisc: NSViewRepresentable {
    let image: CGImage?
    let size: CGFloat
    let degreesPerSecond: Double
    let paused: Bool

    final class Coordinator {
        /// The layer that turns. A sublayer, not the view's own: AppKit re-sets
        /// the geometry of a view's root layer on every layout pass and assumes
        /// its anchor point is the corner, so an anchor moved to the centre for
        /// the rotation put the centre of the disc at the corner of the view -
        /// the disc sat half a dial down and to the left of its gauge. A sublayer
        /// is ours alone.
        let disc = CALayer()
        var image: CGImage?
        var rate: Double = 0
        var size: CGFloat = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        let root = CALayer()
        view.layer = root
        view.wantsLayer = true
        let disc = context.coordinator.disc
        disc.contentsGravity = .resizeAspect
        disc.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
        disc.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        root.addSublayer(disc)
        apply(to: disc, context.coordinator)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        apply(to: context.coordinator.disc, context.coordinator)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }

    private func apply(to layer: CALayer, _ state: Coordinator) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if state.size != size {
            state.size = size
            layer.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            layer.position = CGPoint(x: size / 2, y: size / 2)
        }
        if state.image !== image {
            state.image = image
            layer.contents = image
        }

        let wanted = paused ? 0 : max(degreesPerSecond, 0)
        guard wanted != state.rate else { return }
        state.rate = wanted

        let current = (layer.presentation() ?? layer)
            .value(forKeyPath: "transform.rotation.z") as? Double ?? 0
        layer.removeAnimation(forKey: "spin")
        layer.setValue(current, forKeyPath: "transform.rotation.z")
        guard wanted > 0 else { return }

        // Clockwise on screen: the layer's z axis points out of it, and AppKit's
        // coordinate space is not flipped, so a positive rotation is
        // counter-clockwise - hence the sign.
        layer.add(CAKeyframeAnimation.stepped("transform.rotation.z", seconds: 360 / wanted, rate: 60) {
            current - 2 * Double.pi * $0
        }, forKey: "spin")
    }
}

extension CAKeyframeAnimation {
    /// An endless loop drawn `rate` times a second and no oftener; `value` is asked for the share
    /// of the loop gone by.
    ///
    /// Left continuous, an animation is drawn at the display's full 120 Hz, and macOS takes no
    /// notice of `preferredFrameRateRange`. Every one of those frames has the window server lay
    /// the glass out again: with the blades and the status dot in steps the overview takes
    /// 0.22 W of the GPU instead of 0.42, and 30% of a core in the window server instead of 45.
    static func stepped(_ keyPath: String, seconds: Double, rate: Double,
                        value: (Double) -> Double) -> CAKeyframeAnimation {
        let steps = max(Int((seconds * rate).rounded()), 1)
        let loop = CAKeyframeAnimation(keyPath: keyPath)
        loop.values = (0..<steps).map { value(Double($0) / Double(steps)) }
        loop.calculationMode = .discrete
        loop.duration = seconds
        loop.repeatCount = .infinity
        return loop
    }
}

/// Three quarters of a circle, from bottom-left round to bottom-right, filled
/// to `fraction` of its length. A gradient layer masked by a shape layer, so the
/// stroke can carry two colours; the mask's `strokeEnd` is what moves, with
/// Core Animation's implicit animation doing the easing off-process.
///
/// The glow is two more layers, moved in the same transaction: a halo that follows the arc
/// and a pool of light on the card behind the whole dial.
private struct ArcLayer: NSViewRepresentable {
    let size: CGFloat
    let line: CGFloat
    let fraction: Double
    /// Not under a hand, which it would trail behind.
    let eases: Bool
    let colors: [CGColor]
    /// How strongly it shines, 0 to 1; `nil` for a dial too small to have a glow at all.
    let glow: Double?
    let glowColors: [CGColor]

    final class Coordinator {
        let gradient = CAGradientLayer()
        let mask = CAShapeLayer()
        let halo = CAGradientLayer()
        let haloMask = CAShapeLayer()
        let light = CAGradientLayer()
        var fraction: Double = -1
        var glow: Double = -1
        var colors: [CGColor] = []
        var glowColors: [CGColor] = []
        var size: CGFloat = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: NSRect(x: 0, y: 0, width: size, height: size))
        let state = context.coordinator
        let root = CALayer()
        if glow != nil {
            state.light.type = .radial
            state.light.startPoint = CGPoint(x: 0.5, y: 0.5)
            state.light.endPoint = CGPoint(x: 1, y: 1)
            // Falls off as light does, and has no edge to see.
            state.light.locations = [0, 0.25, 0.5, 0.75, 1]
            state.halo.mask = state.haloMask
            // The blades turn over it, and every frame of that would blur it afresh.
            state.halo.shouldRasterize = true
            state.halo.rasterizationScale = NSScreen.main?.backingScaleFactor ?? 2
            root.addSublayer(state.light)
            root.addSublayer(state.halo)
        }
        state.gradient.startPoint = CGPoint(x: 0, y: 0)
        state.gradient.endPoint = CGPoint(x: 1, y: 1)
        state.gradient.mask = state.mask
        root.addSublayer(state.gradient)
        for shape in [state.mask, state.haloMask] {
            shape.fillColor = nil
            shape.strokeColor = NSColor.black.cgColor
            shape.lineCap = .round
            shape.strokeStart = 0
        }
        view.layer = root
        view.wantsLayer = true
        apply(state)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { apply(context.coordinator) }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }

    private func apply(_ state: Coordinator) {
        if state.size != size {
            state.size = size
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let bounds = CGRect(x: 0, y: 0, width: size, height: size)
            state.gradient.frame = bounds
            state.mask.frame = bounds
            state.mask.lineWidth = line
            // The layer is not flipped: y is up and angles run counter-clockwise
            // from the x axis. The gauge sweeps from bottom-left (225 degrees)
            // over the top to bottom-right (-45 degrees), which on screen is
            // clockwise - decreasing angle, hence `clockwise: true`.
            let inset = line / 2
            let path = CGMutablePath()
            path.addArc(center: CGPoint(x: size / 2, y: size / 2), radius: size / 2 - inset,
                        startAngle: .pi * 1.25, endAngle: -.pi * 0.25, clockwise: true)
            state.mask.path = path
            layOutGlow(state, path)
            CATransaction.commit()
        }
        if state.colors != colors || state.glowColors != glowColors {
            state.colors = colors
            state.glowColors = glowColors
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.4)
            state.gradient.colors = colors
            state.halo.colors = glowColors
            state.light.colors = [1, 0.56, 0.25, 0.06, 0].map { glowColors[0].copy(alpha: $0)! }
            CATransaction.commit()
        }
        let glow = self.glow ?? 0
        if state.fraction != fraction || state.glow != glow {
            state.fraction = fraction
            state.glow = glow
            CATransaction.begin()
            CATransaction.setDisableActions(!eases)
            CATransaction.setAnimationDuration(0.5)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
            state.mask.strokeEnd = fraction
            state.haloMask.strokeEnd = fraction
            state.haloMask.shadowOpacity = Float(glow)
            state.light.opacity = Float(0.5 * glow)
            CATransaction.commit()
        }
    }

    /// The halo is the arc's gradient seen through the blurred shadow of a wider arc. Only
    /// through the shadow: the arc that casts it stands far off to the left.
    private func layOutGlow(_ state: Coordinator, _ path: CGPath) {
        let reach = size * 0.25, aside = size * 3
        state.halo.frame = CGRect(x: -reach, y: -reach, width: size + 2 * reach, height: size + 2 * reach)
        // The gradient still runs from corner to corner of the arc.
        let from = reach / (size + 2 * reach)
        state.halo.startPoint = CGPoint(x: from, y: from)
        state.halo.endPoint = CGPoint(x: 1 - from, y: 1 - from)
        state.haloMask.frame = CGRect(x: reach - aside, y: reach, width: size, height: size)
        state.haloMask.path = path
        state.haloMask.lineWidth = size * 0.05
        state.haloMask.shadowRadius = size * 0.06
        state.haloMask.shadowOffset = CGSize(width: aside, height: 0)
        state.light.frame = CGRect(x: 0, y: 0, width: size, height: size).insetBy(dx: size * -0.45, dy: size * -0.45)
    }
}
