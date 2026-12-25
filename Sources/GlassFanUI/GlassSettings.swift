import SwiftUI
import FanKit

/// The glass card of the settings: ready-made kinds, and the two dials behind them.
///
/// A view of its own, so a dial under the finger evaluates this card and not the page's
/// system switches with it.
struct GlassSettings: View {
    @Bindable private var window = WindowState.shared
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var inForce: GlassKind? { .inForce(frost: window.frost, tint: window.tint, lens: window.lens) }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            SectionCaption(text: L10n.t("Стекло", "Glass"))
            HStack(spacing: 10) {
                ForEach(GlassKind.allCases, id: \.self) { GlassSwatch(kind: $0, isInForce: $0 == inForce) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(L10n.t("Готовые виды стекла", "Ready-made glass"))
            dials
        }
    }

    @ViewBuilder private var dials: some View {
        // The reset rides over the caption's row rather than in it, so its coming and
        // going moves nothing.
        SectionCaption(text: L10n.t("Точная настройка", "Fine-tuning"))
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .trailing) {
                // Only offered once the dials are off all of them: a reset that is always
                // there invites a press that does nothing.
                if inForce == nil {
                    Button(L10n.t("Сбросить", "Reset")) { GlassStyle.defaultKind.putInForce() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Palette.calmInk)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: inForce)
        LabelledSlider(
            title: L10n.t("Матовость", "Frost"),
            valueText: "\(Int(window.frost * 100)) %",
            value: $window.frost, range: GlassStyle.frostRange, step: nil
        )
        LabelledSlider(
            title: L10n.t("Тон", "Tone"),
            valueText: window.tint == 0 ? L10n.t("ровно", "neutral") : String(format: "%+.0f %%", window.tint * 100)
                .replacingOccurrences(of: "-", with: "\u{2212}"),
            value: $window.tint, range: GlassStyle.tintRange, step: nil,
            footnote: footnote,
            neutral: 0
        )
    }

    private var footnote: String {
        reduceTransparency
            ? L10n.t("В macOS включено «Понизить прозрачность»: окно сплошное, матовость не видна.",
                     "Reduce transparency is on in macOS: the window is solid, and frost does not show.")
            : L10n.t("Регулирует подложку окна. Карточки всегда прозрачные.",
                     "Adjusts the window backing. The cards stay clear.")
    }
}

private extension GlassKind {
    @MainActor func putInForce() {
        withAnimation(.easeOut(duration: 0.25)) {
            WindowState.shared.frost = frost
            WindowState.shared.tint = tint
            WindowState.shared.lens = lens
        }
    }
}

/// One kind of glass, to be pressed.
private struct GlassSwatch: View {
    let kind: GlassKind
    let isInForce: Bool
    @State private var hovered = false

    var body: some View {
        Button { kind.putInForce() } label: {
            VStack(spacing: 6) {
                GlassSample(kind: kind).overlay { rim }
                Text(kind.name)
                    .font(.system(size: 12, weight: isInForce ? .semibold : .regular))
                    .foregroundStyle(isInForce || hovered ? Palette.ink.opacity(0.88) : Palette.quiet)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(.focusEffect, RoundedRectangle(cornerRadius: GlassSample.radius, style: .continuous))
        .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovered = inside } }
        .accessibilityAddTraits(isInForce ? .isSelected : [])
    }

    private var rim: some View {
        RoundedRectangle(cornerRadius: GlassSample.radius, style: .continuous)
            .strokeBorder(isInForce ? Palette.calm : Palette.ink.opacity(hovered ? 0.45 : 0.18),
                          lineWidth: isInForce ? 2 : 1)
    }
}

/// What the window would look like: a painted wallpaper under this glass. Nothing here
/// goes by the dials, so it is drawn once however long one is dragged.
private struct GlassSample: View {
    let kind: GlassKind
    static let radius: CGFloat = 10

    var body: some View {
        ZStack {
            Canvas { context, size in
                context.addFilter(.blur(radius: kind.lens ? 1 : kind.frost * 10))
                // Past the edges, or the blur would draw in the emptiness beyond them.
                let sky = CGRect(origin: .zero, size: size).insetBy(dx: -30, dy: -30)
                context.fill(Path(sky), with: .linearGradient(
                    Gradient(colors: [Color(red: 0.2, green: 0.75, blue: 1), Color(red: 0.4, green: 0.4, blue: 1),
                                      Color(red: 0.95, green: 0.4, blue: 0.95), Color(red: 1, green: 0.5, blue: 0.5)]),
                    startPoint: .zero, endPoint: CGPoint(x: size.width, y: size.height)))
                context.fill(Path(ellipseIn: CGRect(x: size.width - 34, y: 7, width: 16, height: 16)), with: .color(.white))
                context.fill(Path(ellipseIn: CGRect(x: -20, y: 29, width: size.width * 0.8, height: 60)),
                             with: .color(Color(red: 0.2, green: 0.2, blue: 0.75)))
            }
            GlassVeils(frost: kind.frost, tint: kind.tint)
            Text("Aa")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .accessibilityHidden(true)
        }
        .environment(\.colorScheme, GlassStyle.isLight(tint: kind.tint) ? .light : .dark)
        .frame(height: 44)
        .clipShape(.rect(cornerRadius: Self.radius, style: .continuous))
    }
}
