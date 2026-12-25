import SwiftUI
import AppKit
import FanKit

extension NSColor {
    convenience init(hex: String) {
        var value: UInt64 = 0
        Scanner(string: hex.replacingOccurrences(of: "#", with: "")).scanHexInt64(&value)
        self.init(srgbRed: CGFloat((value >> 16) & 0xff) / 255,
                  green: CGFloat((value >> 8) & 0xff) / 255,
                  blue: CGFloat(value & 0xff) / 255,
                  alpha: 1)
    }
}

extension Color {
    /// Resolves per appearance, so a palette step chosen for the dark surface is
    /// actually used in dark mode rather than a washed-out flip of the light one.
    static func adaptive(light: String, dark: String) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(hex: dark) : NSColor(hex: light)
        })
    }
}

/// Chart colors. Fixed order, never cycled, validated for colour-vision deficiency
/// and contrast against both surfaces before use.
/// The one grid every screen is laid out on.
///
/// The screens had grown their own margins - 28 here, 30 there, 16 to 22 at the
/// top - and it showed as a window that never quite lined up with itself.
enum Metrics {
    /// From the window's edges to the content; the left edge lines up with the
    /// first traffic light.
    static let page: CGFloat = 20
    /// Between blocks, and between the toolbar row and the first block.
    static let gap: CGFloat = 12
    /// Inside a card.
    static let inset: CGFloat = 16
    /// A card's corners.
    static let radius: CGFloat = 14
}

extension View {
    /// A block of the page: content inset on a faint, rimmed surface.
    func card(padding: CGFloat = Metrics.inset) -> some View {
        self
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(CardGround())
    }
}

/// What a card stands on: glass that bends the window's backing at its edges, and on it a sheet
/// lit from the top left, as the system's is.
struct CardGround: View {
    /// How much there is of the sheet. The glass under it is never half there, or what it bends
    /// would show twice.
    var strength = 1.0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.radius, style: .continuous)
        let light = scheme == .light
        shape
            .fill(LinearGradient(colors: [.white.opacity(light ? 0.42 : 0.085), .white.opacity(light ? 0.16 : 0.03)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(shape.strokeBorder(
                LinearGradient(stops: [
                    .init(color: .white.opacity(light ? 0.95 : 0.34), location: 0),
                    .init(color: .white.opacity(light ? 0.4 : 0.12), location: 0.22),
                    .init(color: .white.opacity(light ? 0.25 : 0.06), location: 0.7),
                    .init(color: .white.opacity(light ? 0.7 : 0.2), location: 1),
                ], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 0.75))
            // White on a light window has no edge of its own.
            .overlay(shape.strokeBorder(Color.black.opacity(light ? 0.1 : 0), lineWidth: 0.5))
            .opacity(strength)
            .background {
                // Solid backing has nothing to bend.
                if LensGlassView.isAvailable, !reduceTransparency { LensBackdrop.card(light: light) }
            }
    }
}

enum Palette {
    static let series: [Color] = [
        .adaptive(light: "#2a78d6", dark: "#3987e5"), // blue
        .adaptive(light: "#eb6834", dark: "#d95926"), // orange
        .adaptive(light: "#1baf7a", dark: "#199e70"), // aqua
        .adaptive(light: "#eda100", dark: "#c98500"), // yellow
        .adaptive(light: "#e87ba4", dark: "#d55181"), // magenta
        .adaptive(light: "#008300", dark: "#008300"), // green
    ]

    /// Slot for a series by its position. Past the palette it folds into grey rather
    /// than inventing a hue.
    static func color(_ index: Int) -> Color {
        index < series.count ? series[index] : .secondary
    }

    static let critical = Color.adaptive(light: "#e34948", dark: "#e66767")
    static let calm = Color.adaptive(light: "#2a78d6", dark: "#3987e5")
    /// The same for words: at 11 points the line's blue sinks into dark glass over a white window.
    static let calmInk = Color.adaptive(light: "#2a78d6", dark: "#7db4ff")

    /// Warm accent for a single hot number. Deliberately NOT a chart series colour:
    /// it is lighter than the validated steps and would collide with the aqua series
    /// for red-blind viewers if it ever carried identity.
    static let heat = Color.adaptive(light: "#e0662f", dark: "#ff8a5c")

    /// Where a temperature turns warm, and where critical.
    static let warmFrom = 70.0, criticalFrom = 85.0

    /// One scale wherever a temperature is coloured: the same reading was red in the
    /// window and orange in the menu bar's panel.
    static func warmth(_ temperature: Double, cool: Color) -> Color {
        temperature < warmFrom ? cool : temperature < criticalFrom ? heat : critical
    }

    /// Every mark the interface lays on the glass - text, hairlines, the translucent
    /// fills behind chips and rows - is this one colour at some opacity.
    ///
    /// It follows the appearance rather than being white, because the Tone dial can
    /// lighten the window backing until white text on it is unreadable. Driving the
    /// scheme from the backing (see `GlassStyle.isLight`) flips the ink instead, so the
    /// whole range of the dial stays legible rather than only the dark half of it.
    static let ink = Color.adaptive(light: "#10141a", dark: "#ffffff")

    /// Text that stands back: captions, units, footnotes, axis labels. As faint as it can be
    /// and still be read over any wallpaper; the eleven shades it replaces went down to
    /// a quarter of the ink. On a light ground the same share reads fainter, so it takes more.
    static let quiet = Color(nsColor: quietInk)
    static let quietInk = NSColor(name: nil) {
        $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.56) : NSColor(hex: "#10141a").withAlphaComponent(0.68)
    }

    /// The opposite of `ink`, for the few places that need to read as a hole punched
    /// through the interface rather than a mark laid on it - the hollow centre of a
    /// curve handle, for one.
    static let surface = Color.adaptive(light: "#f4f7fb", dark: "#0a0f1a")
}

extension View {
    /// A glass surface without the card padding, for tiles and chips.
    func glassSurface(cornerRadius: CGFloat, padding: CGFloat = 0) -> some View {
        modifier(GlassCard(cornerRadius: cornerRadius, padding: padding))
    }
}

/// Cards stay as clear as glass gets. Frost and tone belong to the window backing
/// alone: dimming the cards as well only made the readable part of the interface
/// murky without making the window any more see-through.
struct GlassCard: ViewModifier {
    let cornerRadius: CGFloat
    let padding: CGFloat

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .glassEffect(.regular, in: .rect(cornerRadius: cornerRadius))
    }
}

enum Format {
    static func temperature(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f°", value)
    }

    static func temperatureFine(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f °C", locale: .current, value)
    }

    /// Zero is a real reading on Apple Silicon - the fans stop completely when cool -
    /// so it is shown as zero, and only a missing value becomes a dash.
    static func rpm(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.0f", value)
    }
}

extension FanReading {
    /// What to call a fan the daemon could not hold. `nil` when it is holding it.
    ///
    /// Two different failures, and the difference matters to whoever is reading:
    /// a refused write is something to fix (install the helper, run it as root),
    /// while a discarded one is the system having taken the fans back and nothing
    /// the user did wrong.
    var failureCaption: String? {
        // Asked for and not there yet, which is neither of the two failures.
        if acquiring == true { return L10n.t("берём управление", "taking control") }
        switch writeFailure ?? (writeError != nil ? .refused : nil) {
        case .refused: return L10n.t("запись отклонена", "write refused")
        case .ignored: return L10n.t("система забрала", "system took over")
        case nil:      return nil
        }
    }

    /// Worth colouring red: the fan is in trouble or not doing what it was told.
    /// A stored-away expression rather than three copies inline, which also keeps
    /// the type-checker from timing out inside a SwiftUI body.
    var alerting: Bool { emergency || (acquiring != true && failureCaption != nil) }

    /// The longer form, for the line under the fan.
    var failureSubtitle: String? {
        if acquiring == true {
            return L10n.t("система отдаёт вентилятор, это несколько секунд",
                          "the system is handing the fan over, a few seconds")
        }
        switch writeFailure ?? (writeError != nil ? .refused : nil) {
        case .refused: return L10n.t("настройка не применилась", "the setting did not take")
        case .ignored: return L10n.t("система вернула вентилятор себе", "the system took the fan back")
        case nil:      return nil
        }
    }
}
