import SwiftUI
import AppKit
import FanKit

/// Ready-made glass: both dials under one name. Chosen by eye over light and
/// dark wallpapers, to be told apart at a glance. The main text reads over any of them;
/// coloured words and captions grow faint on Clear and Frosted over a white window.
enum GlassKind: CaseIterable {
    case clear, frosted, black, night, day

    var frost: Double {
        switch self {
        case .clear:   return 0.08
        case .frosted: return 0.9
        case .black:   return 0
        case .night:   return 0.34
        case .day:     return 0.6
        }
    }

    var tint: Double {
        switch self {
        case .clear:   return -0.65
        case .frosted: return -0.4
        case .black:   return -0.83
        case .night:   return -0.92
        case .day:     return 0.9
        }
    }

    var name: String {
        switch self {
        case .clear:   return L10n.t("Чистое", "Clear")
        case .frosted: return L10n.t("Матовое", "Frosted")
        case .black:   return L10n.t("Чёрное", "Black")
        case .night:   return L10n.t("Ночь", "Night")
        case .day:     return L10n.t("День", "Day")
        }
    }

    /// The kind the dials stand at, to the percent they show; none once one has been moved.
    static func inForce(frost: Double, tint: Double) -> GlassKind? {
        allCases.first { abs($0.frost - frost) < 0.005 && abs($0.tint - tint) < 0.005 }
    }
}

/// The look of the glass, as two dials: how much the surfaces frost over, and whether they
/// lean light or dark. Both are taste, and taste depends on the wallpaper behind the window,
/// so the ready-made kinds are only starting points for the dials.
enum GlassStyle {
    static let frostKey = "glassFrost"
    static let tintKey = "glassTint"

    /// Out of the box the glass follows the system's appearance: a Mac in Dark Mode gets
    /// night, one in Light Mode gets day. Only a default - the moment a dial is touched
    /// the stored value wins and the appearance no longer matters.
    static var defaultKind: GlassKind { defaultKind(dark: systemIsDark) }

    static func defaultKind(dark: Bool) -> GlassKind { dark ? .night : .day }

    private static var systemIsDark: Bool {
        NSApplication.shared.effectiveAppearance
            .bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
    }

    /// Where on the Tone dial the ink flips from white to dark. Set by eye on the
    /// real window rather than by the arithmetic in `apparentLightness`: that
    /// model assumes a dark material under the veil, and with the pane clear the
    /// desktop shows through and reads lighter than the model says.
    static let inkFlipTint = 0.4

    /// 0 leaves the window a clear pane; 1 frosts it right over.
    static let frostRange: ClosedRange<Double> = 0...1
    /// Negative darkens, positive lightens.
    static let tintRange: ClosedRange<Double> = -1...1

    /// Two veils, not one.
    ///
    /// A single veil had to carry both dials: its opacity was the frosting and its
    /// lightness was the tone. That couples them, and both symptoms were reported.
    /// At a Frost of zero there is no veil, so nothing for a tone to colour and the
    /// Tone dial does nothing whatever; and once Tone is off centre, moving Frost
    /// changes the lightness too, because it changes how much of a tinted veil is
    /// laid down. Measured over the old code, the whole Tone range at Frost 0.2
    /// moved the backing from 0.08 to 0.25, against 0.01 to 0.86 at Frost 1.
    ///
    /// Separated, each dial does exactly the one thing its label claims.

    /// The frosting: a veil the same lightness as the material beneath it, so
    /// laying more of it down hides more of the desktop without shifting the tone.
    /// Adaptive, because the material follows the appearance and a fixed dark veil
    /// would darken a light one.
    static func frostVeil(_ frost: Double) -> Color {
        materialMatch.opacity(frostOpacity(frost))
    }

    /// The tone: black or white over the top. It applies whatever the frosting is,
    /// which is the whole point of separating the two.
    static func toneVeil(_ tint: Double) -> Color {
        Color(white: toneIsWhite(tint) ? 1 : 0).opacity(toneOpacity(tint))
    }

    // The arithmetic behind the veils, kept as plain numbers so it can be tested
    // without resolving a Color. Resolving an adaptive colour reaches into AppKit,
    // and doing that from a test running off the main actor deadlocked the runner.

    /// How much of the frost veil is laid down. Never fully opaque: some of the
    /// desktop always shows, or it is not glass.
    static func frostOpacity(_ frost: Double) -> Double {
        // Light-handed: the frosting is the blur radius now, and this is only
        // the milkiness a frosted pane has on top of it.
        min(max(frost, 0), 1) * 0.55
    }

    static func toneOpacity(_ tint: Double) -> Double {
        abs(min(max(tint, -1), 1)) * toneAuthority
    }

    static func toneIsWhite(_ tint: Double) -> Bool {
        tint >= 0
    }

    /// How much of the window the tone veil may claim at the ends of its travel.
    /// High enough that the light end is genuinely light rather than the mid-grey
    /// no ink reads well on.
    static let toneAuthority = 0.85

    /// Apparent lightness of the material itself, and a veil matching it. The
    /// level is what makes the frost veil lightness-neutral, so it is not private:
    /// a test checks that the veil's colour really does sit at it. Not adaptive:
    /// the material is pinned dark (see `VisualEffectBackground`), so its match
    /// is one colour.
    static let materialLevel = 0.1
    private static let materialMatch = Color(nsColor: NSColor(hex: "#191c21"))

    /// The blur itself has a floor of opacity that no veil can get under - the
    /// system material is not clear glass, it is frosted glass. So the bottom
    /// quarter of the Frost dial fades the blur out altogether, and at zero the
    /// window is a clear pane with only the tone laid on it.
    static func blurPresence(_ frost: Double) -> Double {
        min(max(frost, 0) / 0.25, 1)
    }

    /// What the backing ends up looking like, 0 black to 1 white.
    ///
    /// Only the tone moves it: the frost veil matches the material, so it is
    /// lightness-neutral by construction and does not appear here at all. That is
    /// the property the two tests assert.
    static func apparentLightness(tint: Double) -> Double {
        let tint = min(max(tint, -1), 1)
        let alpha = abs(tint) * toneAuthority
        return (tint >= 0 ? 1 : 0) * alpha + materialLevel * (1 - alpha)
    }

    /// Whether the backing has been dialled light enough that white text would sink
    /// into it, in which case `Palette.ink` flips to dark. A function of the tone
    /// alone now, so the ink flips at the same place on the dial whatever the
    /// frosting - it used to depend on both and move about.
    static func isLight(tint: Double) -> Bool {
        tint >= inkFlipTint
    }
}

/// Behind-window blur with a radius, which is the one thing the public material
/// cannot do. For a system without the layers `LensGlassView` is made of.
///
/// `NSVisualEffectView` blurs at a fixed radius per material, so all the Frost
/// dial could do over it was lay down a veil - and "more frost" meant "more
/// opaque", which is opacity, not glass. The window server keeps a blur radius
/// per window and has for a decade (it is what iTerm's blur slider drives), but
/// it is not public API. It is looked up at runtime rather than linked, so a
/// system without it falls back to the material instead of failing to load,
/// and the dial still does something there.
enum WindowBlur {
    private typealias MainConnection = @convention(c) () -> Int32
    private typealias SetRadius = @convention(c) (Int32, Int32, Int32) -> Int32

    private static let functions: (connection: MainConnection, setRadius: SetRadius)? = {
        guard let process = dlopen(nil, RTLD_NOW),
              let connection = dlsym(process, "CGSMainConnectionID"),
              let setRadius = dlsym(process, "CGSSetWindowBackgroundBlurRadius")
        else { return nil }
        return (unsafeBitCast(connection, to: MainConnection.self),
                unsafeBitCast(setRadius, to: SetRadius.self))
    }()

    static var isAvailable: Bool { functions != nil }

    /// Frost 0 is a clear pane; Frost 1 is a heavy blur. Forty is about where
    /// the desktop stops being recognisable, which is as frosted as glass gets.
    static func radius(for frost: Double) -> Int {
        Int((min(max(frost, 0), 1) * 40).rounded())
    }

    /// The radius last handed to the window server, per window. Setting it is
    /// not free and not idempotent as far as the window is concerned: every call
    /// marked the window for redisplay, `updateNSView` runs on every SwiftUI
    /// update, and a redisplay is a SwiftUI update - so the app chased its own
    /// tail at the display's refresh rate, on every screen, with the window
    /// closed. Only a change goes through now.
    nonisolated(unsafe) private static var applied: [Int: Int] = [:]

    static func apply(radius: Int, to window: NSWindow) {
        guard let functions else { return }
        let radius = max(radius, 0)
        guard applied[window.windowNumber] != radius else { return }
        applied[window.windowNumber] = radius
        _ = functions.setRadius(functions.connection(), Int32(window.windowNumber), Int32(radius))
    }
}

/// Real behind-window blur, at the material's own fixed radius. The fallback
/// for a system whose window server will not take a radius from us. A SwiftUI Material only blurs content inside its own
/// window, so in a transparent window it is just a translucent fill and the desktop
/// behind stays sharp - which is exactly how the frosting went missing.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .underWindowBackground
    /// How much of the blur is there at all, 0 to 1. Below 1 the desktop shows
    /// through it unblurred; at 0 the pane is clear glass.
    var presence: Double = 1

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        // Pinned dark whatever the window's scheme. The scheme flips to light
        // partway up the Tone dial so the ink can go dark, and when the material
        // followed it the whole backing snapped from a dark blur to a light one
        // at that point - the jump to white that was reported. The blur is the
        // same dark glass at every setting now; only the veils over it change,
        // and they change continuously.
        view.appearance = NSAppearance(named: .darkAqua)
        view.alphaValue = presence
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.alphaValue = presence
    }
}

/// Window backing: glass that bends what is behind the window's edges and blurs it as the Frost
/// dial says, and over it the veils, whose density and lightness are the user's two dials.
struct GlassBackground: View {
    private var window: WindowState { .shared }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let lens = LensGlassView.isAvailable && !reduceTransparency
        ZStack {
            if lens {
                LensBackdrop.window(frost: window.frost)
            } else if !WindowBlur.isAvailable {
                // With a real radius on the window there is nothing for a material
                // to add but its own tint, so it is left out; the veils sit straight
                // on the blurred desktop.
                VisualEffectBackground(presence: GlassStyle.blurPresence(window.frost))
            }
            GlassVeils(frost: window.frost, tint: window.tint)
            if lens { LensRim() }
        }
        .ignoresSafeArea()
    }
}

/// The glass of macOS 27's widgets, for the whole window or for a card in it.
struct LensBackdrop: NSViewRepresentable {
    private let isCard: Bool
    let inputs: [String: Double]

    static func window(frost: Double) -> Self { Self(isCard: false, inputs: ["inputBlurRadius": LensGlassView.blur(frost)]) }

    /// Not blurred, for what comes through the window's glass is soft already. On dark glass it is
    /// lighter than the window, or its bends would drown in the tone, but only up to a limit: over
    /// a white page white text has to stand out on it. macOS 26 knows no such limit, and there it is
    /// no lighter.
    static func card(light: Bool) -> Self {
        let lit = !light && LensGlassView.limitsLight, limit = lit ? 0.2 : 1
        // Both limits: the second alone does nothing on a display that is showing HDR, as an XDR
        // one always is. A plain screenshot does not tell.
        return Self(isCard: true, inputs: ["inputBlurRadius": 0, "inputFaceColorMatrixWhite": lit ? 1.6 : 1,
                                           "inputFaceColorMatrixMaxLuma": limit, "inputFaceColorMatrixMaxLumaSDR": limit])
    }

    func makeNSView(context: Context) -> LensGlassView {
        LensGlassView(LensGlassView.backdrop(ofCard: isCard), corner: isCard ? Metrics.radius : nil)
    }

    func updateNSView(_ view: LensGlassView, context: Context) {
        CATransaction.begin()
        // The dial is followed at once; only a kind that was pressed fades.
        CATransaction.setDisableActions(context.transaction.animation == nil)
        view.set(inputs)
        CATransaction.commit()
    }
}

/// The light along the rim, which the veils would dim.
private struct LensRim: NSViewRepresentable {
    func makeNSView(context: Context) -> LensGlassView { LensGlassView(LensGlassView.rim()) }

    func updateNSView(_: LensGlassView, context: Context) {}
}

/// The system's glass put together from its own layers: what is behind the view, bent by the
/// same filter as in every `glassEffect`, blurred no more than it is told to, and light along the rim. None of
/// the classes is public, so all of them are looked up at runtime, and each value is only set
/// where there is a place for it. The numbers are measured on a widget, over black, over white
/// and over bands moved by three points at a time.
final class LensGlassView: NSView {
    private static let filterName = "glassBackground"
    private let content: CALayer
    private let corner: CGFloat?

    static let isAvailable: Bool = {
        let types = (NSClassFromString("CAFilter") as? NSObject.Type)?
            .perform(NSSelectorFromString("filterTypes"))?.takeUnretainedValue() as? [String]
        return types?.contains(filterName) == true
            && ["CABackdropLayer", "CASDFLayer", "CASDFElementLayer"].allSatisfy { NSClassFromString($0) is CALayer.Type }
            && ["CASDFOutputEffect", "CASDFKeyFillHighlightEffect"].allSatisfy { NSClassFromString($0) is NSObject.Type }
            // Without these two the window would fill with the bare field of distances.
            && NSClassFromString("CASDFLayer")?.instancesRespond(to: NSSelectorFromString("setEffect:")) == true
            && (filter() as? NSObject)?.value(forKey: "inputSourceSublayerName") as? String == "outline"
    }()

    /// Without a corner of its own it takes the window's.
    init(_ content: CALayer, corner: CGFloat? = nil) {
        self.content = content
        self.corner = corner
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(content)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not in a nib") }

    /// A pane to look at. A press goes to what lies on it.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    static func backdrop(ofCard: Bool = false) -> CALayer {
        let backdrop = layer("CABackdropLayer"), outline = shape(lit: "CASDFOutputEffect", ["minimum": -10000.0, "maximum": 1.5])
        outline.name = "outline"
        backdrop.addSublayer(outline)
        set(["windowServerAware": true, "scale": 0.5], on: backdrop)
        // The cards have no blur to hide half the pixels under. And they all bend one picture of
        // what lies under the first of them, which halves their cost to the GPU: so nothing that
        // belongs to a card may be drawn beneath its glass.
        if ofCard { set(["scale": 1.0, "groupName": "cards"], on: backdrop) }
        backdrop.filters = [filter()]
        return backdrop
    }

    static func rim() -> CALayer {
        shape(lit: "CASDFKeyFillHighlightEffect", [
            "keyColor": NSColor.white.withAlphaComponent(0.22).cgColor, "fillColor": NSColor.white.withAlphaComponent(0.22).cgColor,
            // From above and from below, and a faint glow a few points in from either.
            "keyAngle": 0.0, "fillAngle": Double.pi, "keySpread": Double.pi / 2, "fillSpread": Double.pi / 2,
            "keyHeight": 1.0, "fillHeight": 1.0, "keyAmount": 0.22, "fillAmount": 0.22,
            "diffuseHeightScale": 8.0, "diffuseAmountScale": 0.15, "diffuseSpreadScale": 0.65, "curvature": 0.75
        ])
    }

    func set(_ inputs: [String: Double]) {
        for (key, value) in inputs where Self.filterInputs.contains(key) {
            content.setValue(value, forKeyPath: "filters.\(Self.filterName).\(key)")
        }
    }

    /// A widget has the first point of it. The dial starts out slowly, for a few points more are
    /// enough to lose the bends. It ends where the desktop can no longer be made out: a wider blur
    /// would only cost more.
    static func blur(_ frost: Double) -> Double { 1 + 20 * pow(min(max(frost, 0), 1), 2) }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fit(content, corner: corner ?? windowCorner)
        if corner != nil { set(Self.bend(of: bounds.size)) }
        CATransaction.commit()
    }

    /// A card's, deeper than the window's. The rim shows what lies nearly the whole amount away,
    /// and past the far edge of a low card there is nothing but black.
    static func bend(of card: CGSize) -> [String: Double] {
        let amount = min(80, min(card.width, card.height))
        return ["inputInnerRefractionAmount": -amount, "inputInnerRefractionHeight": amount / 3]
    }

    private func fit(_ layer: CALayer, corner: CGFloat) {
        layer.frame = bounds
        // Not the backdrop's own: cut by that, it would hardly blur at all.
        if layer.filters == nil { layer.cornerRadius = corner }
        layer.sublayers?.forEach { fit($0, corner: corner) }
    }

    /// The bend follows the outline, and so has to know the window's corners.
    private var windowCorner: CGFloat {
        guard let window, !window.styleMask.contains(.fullScreen) else { return 0 }
        let frame = window.contentView?.superview, key = "_cornerRadius"
        return frame?.responds(to: NSSelectorFromString(key)) == true ? frame?.value(forKey: key) as? CGFloat ?? 16 : 16
    }

    private static func layer(_ name: String) -> CALayer { (NSClassFromString(name) as? CALayer.Type ?? CALayer.self).init() }

    /// The window's outline as a field of distances, which one effect or another makes into light.
    private static func shape(lit name: String, _ values: [String: Any]) -> CALayer {
        let whole = layer("CASDFLayer"), element = layer("CASDFElementLayer")
        if let effect = (NSClassFromString(name) as? NSObject.Type)?.init() {
            set(values, on: effect)
            set(["effect": effect], on: whole)
        }
        element.cornerCurve = .continuous
        whole.addSublayer(element)
        return whole
    }

    private static func bareFilter() -> NSObject? {
        (NSClassFromString("CAFilter") as? NSObject.Type)?
            .perform(NSSelectorFromString("filterWithType:"), with: filterName)?.takeUnretainedValue() as? NSObject
    }

    /// The values this system's filter has a place for.
    private static let filterInputs =
        Set(bareFilter()?.perform(NSSelectorFromString("inputKeys"))?.takeUnretainedValue() as? [String] ?? [])

    static var limitsLight: Bool {
        filterInputs.isSuperset(of: ["inputFaceColorMatrixMaxLuma", "inputFaceColorMatrixMaxLumaSDR"])
    }

    private static func filter() -> Any {
        guard let made = bareFilter() else { return NSNull() }
        made.setValue(filterName, forKey: "name")
        let values: [String: Any] = [
            "inputSourceSublayerName": "outline",
            "inputInnerRefractionAmount": -60.0, "inputInnerRefractionHeight": 20.0,
            "inputRefractionDistance0": -1.0, "inputRefractionDistance1": 0.0, "inputRefractionOpacity": 0.0,
            "inputBlurRadius": blur(0),
            "inputBlurOpacity0": 1.0, "inputBlurOpacity1": 1.0, "inputBlurOpacity2": 1.0, "inputBlurOpacity3": 1.0,
            "inputFaceOpacity": 1.0, "inputFaceColorMatrixWhite": 1.0, "inputFaceColorMatrixBlack": 0.0,
            "inputFaceColorMatrixSaturation": 1.25, "inputFaceColorMatrixMaxLuma": 1.0, "inputFaceColorMatrixMaxLumaSDR": 1.0,
            "inputBleedOpacity": 0.0, "inputShadowOpacity": 0.0, "inputRingShadowOpacity": 0.0,
            "inputKeyFillHighlightAmount": 0.0, "inputBlurFillDarkenOpacity": 0.0
        ]
        for (key, value) in values where filterInputs.contains(key) { made.setValue(value, forKey: key) }
        return made
    }

    private static func set(_ values: [String: Any], on object: NSObject) {
        for (key, value) in values where object.responds(to: NSSelectorFromString("set" + key.prefix(1).uppercased() + key.dropFirst() + ":")) {
            object.setValue(value, forKey: key)
        }
    }
}

/// The two veils, over the window's blurred desktop or over a sample's painted one.
struct GlassVeils: View {
    let frost: Double
    let tint: Double
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            // With Reduce Transparency on it is the ink's opposite, solid, whatever the Frost
            // dial says. The tone still goes over it.
            Rectangle().fill(reduceTransparency ? Palette.surface : GlassStyle.frostVeil(frost))
            Rectangle().fill(GlassStyle.toneVeil(tint))
        }
    }
}

/// Whether anyone can see the window. Read by the things that animate on a
/// clock, so a window that is behind another one, on another Space, or
/// minimised stops asking for sixty frames a second of a glass window nobody
/// is looking at. Closing the window releases it, so that case needs nothing.
@MainActor
@Observable
final class WindowVisibility {
    static let shared = WindowVisibility()
    private(set) var isVisible = true
    /// Called when the window comes back, so whatever was held while nobody was
    /// looking can be handed over at once rather than at the next reading.
    @ObservationIgnored var onBecameVisible: (() -> Void)?

    fileprivate func track(_ window: NSWindow) {
        // A window closed and opened again is a new one to SwiftUI, and its first
        // notification is the one that never comes: it is already on screen by the time
        // anyone is watching it.
        let visible = window.occlusionState.contains(.visible)
        let returned = visible && !isVisible
        isVisible = visible
        if returned { onBecameVisible?() }
        NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window, queue: .main
        ) { [weak self, weak window] _ in
            guard let window else { return }
            MainActor.assumeIsolated {
                let visible = window.occlusionState.contains(.visible)
                guard let self, visible != self.isVisible else { return }
                self.isVisible = visible
                if visible { self.onBecameVisible?() }
            }
        }
    }
}

/// Whether GlassFan keeps its Dock icon while its window is closed. It runs either
/// way - it lives in the menu bar - and with the window closed some would rather it
/// lived only there. The window coming back brings the icon with it.
@MainActor
enum DockPresence {
    static let key = "dock.hideWhileClosed"

    static var hidesWhileClosed: Bool { UserDefaults.standard.bool(forKey: key) }

    /// Before the window shows: an app without a Dock icon cannot bring a window front.
    static func windowOpening() {
        if NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
    }

    static func windowClosed() {
        if hidesWhileClosed { NSApp.setActivationPolicy(.accessory) }
    }

    /// The setting changed with the window closed, or open: open, the icon stays; the
    /// choice takes effect at the next close.
    static func settingChanged() {
        guard hidesWhileClosed == false else { return }
        windowOpening()
    }
}

enum Diagnostics {
    /// Straight to stderr: a redirected GUI process buffers stdout, and a diagnostic
    /// that only appears at exit is no diagnostic at all.
    static func log(_ message: String) {
        FileHandle.standardError.write(Data((message + "\n").utf8))
    }
}

/// Makes the host window itself transparent, and strips the opaque fill AppKit puts
/// behind a split view, so what is behind the window shows through.
///
/// Reports what it actually managed to change, because "the window looks opaque" and
/// "the code that makes it transparent never ran" are indistinguishable from outside.
struct WindowConfigurator: NSViewRepresentable {
    /// The Frost dial, as a radius for the window server, where there is no `LensGlassView`.
    var blurRadius: Int = 0

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        guard !Runtime.isPreview else { return view }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            guard let window = view.window else {
                Diagnostics.log("[window] no host window found")
                return
            }
            window.isOpaque = false
            window.backgroundColor = .clear
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            Self.centerOnce(window)
            WindowBlur.apply(radius: blurRadius, to: window)
            WindowVisibility.shared.track(window)
            DockPresence.windowOpening()
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification,
                                                   object: window, queue: .main) { _ in
                MainActor.assumeIsolated { DockPresence.windowClosed() }
            }

            let cleared = Self.clearOpaqueBackings(in: window.contentView)
            Diagnostics.log("[window] isOpaque=\(window.isOpaque) "
                + "background=\(window.backgroundColor.alphaComponent) "
                + "clearedBackings=\(cleared) "
                + "blur=\(LensGlassView.isAvailable ? "glass" : WindowBlur.isAvailable ? "radius \(blurRadius)" : "material fallback")")
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        guard !Runtime.isPreview, let window = view.window else { return }
        WindowBlur.apply(radius: blurRadius, to: window)
    }

    private nonisolated(unsafe) static var hasCentred = false

    private static func centerOnce(_ window: NSWindow) {
        guard !hasCentred else { return }
        hasCentred = true
        window.center()
    }

    /// AppKit fills the split view with an opaque colour that sits above anything
    /// SwiftUI puts behind it. That fill has to go, or the frosting is covered from
    /// above.
    ///
    /// Deliberately NOT touching NSVisualEffectViews here: SwiftUI builds its own for
    /// the sidebar material and for every glass surface, and forcing those to
    /// behind-window blending punches the window through to the desktop and the whole
    /// interface disappears. That was tried; it did exactly that.
    @discardableResult
    private static func clearOpaqueBackings(in view: NSView?) -> Int {
        guard let view else { return 0 }
        var cleared = 0
        if let split = view as? NSSplitView {
            split.wantsLayer = true
            split.layer?.backgroundColor = NSColor.clear.cgColor
            cleared += 1
        }
        for subview in view.subviews {
            cleared += clearOpaqueBackings(in: subview)
        }
        return cleared
    }
}
