import SwiftUI
import FanKit

/// A value readout that cannot change width as the number changes, so dragging a
/// slider never shifts the row around it.
struct FixedReadout: View {
    let text: String
    var width: CGFloat = 64
    var color: Color = Palette.ink

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(color)
            .frame(width: width, alignment: .trailing)
    }
}

/// Label, fixed-width value, slider - the three-part row used all over Settings.
struct LabelledSlider: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double?
    var footnote: String?
    var tint: Color = Palette.calm

    /// Snaps to `step` without handing it to the control, which would make it draw
    /// a tick for every stop.
    private var stepped: Binding<Double> {
        guard let step, step > 0 else { return $value }
        return Binding(
            get: { value },
            set: { value = (($0 - range.lowerBound) / step).rounded() * step + range.lowerBound }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.ink.opacity(0.85))
                Spacer(minLength: 12)
                FixedReadout(text: valueText, color: Palette.ink.opacity(0.9))
            }
            Slider(value: stepped, in: range)
                .tint(tint)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
            if let footnote {
                Text(footnote)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.ink.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Keeps a setting to what it is dragged with, and hands it on when the hand pauses or
/// lets go.
///
/// A setting handed on is a page laid out again, and the system's switches, tabs and
/// sliders on it are slow to measure: a dragged curve point had forty frames a second.
struct HeldEdit<Value, Content: View>: View {
    @Binding var value: Value
    @ViewBuilder let content: (Binding<Value>) -> Content
    @State private var held: Value?
    @State private var resting: Task<Void, Never>?

    init(_ value: Binding<Value>, @ViewBuilder content: @escaping (Binding<Value>) -> Content) {
        _value = value
        self.content = content
    }

    var body: some View {
        content(Binding(get: { held ?? value }, set: { new in
            held = new
            resting?.cancel()
            resting = Task {
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                value = new
                held = nil
            }
        }))
    }
}

/// Uppercase section caption used instead of boxed cards.
struct SectionCaption: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .medium))
            .tracking(0.7)
            .foregroundStyle(Palette.ink.opacity(0.5))
    }
}

enum Runtime {
    /// A preview canvas snapshots an early frame, so anything that animates itself in
    /// would be photographed mid-fade - or, with a delay on it, not yet started at all.
    /// Entrance animations skip straight to their end there.
    static let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
    /// Prints, for each view that opts in, what made SwiftUI re-evaluate it.
    /// Diagnostic only: run with GLASSFAN_TRACE=1 and count lines per second.
    static let traces = ProcessInfo.processInfo.environment["GLASSFAN_TRACE"] == "1"
}

/// Content that fades and lifts into place, staggered by `delay`.
struct RiseIn: ViewModifier {
    let delay: Double
    @State private var shown = Runtime.isPreview

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .onAppear {
                guard !Runtime.isPreview else { return }
                // Brisk on purpose. This runs again every time a screen is
                // switched to, and a 0.7s spring delayed behind its neighbours
                // took most of a second to settle - charming once, tiresome by
                // the fourth tab press.
                withAnimation(.spring(response: 0.42, dampingFraction: 0.88).delay(delay)) {
                    shown = true
                }
            }
    }
}

extension View {
    func riseIn(_ delay: Double = 0) -> some View { modifier(RiseIn(delay: delay)) }
}

/// Wraps chips onto as many rows as they need. None is wider than a row: a long name
/// gives way inside its chip.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: nil))
            if x + size.width > maxWidth, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? x, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// A sensor chip: name plus its current reading.
struct SensorChip: View {
    let name: String
    let value: Double?
    var highlighted: Bool = false
    /// Given, the chip carries a cross that removes it - so taking a sensor off
    /// the curve is one click here rather than a trip through the picker.
    var onRemove: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 6) {
            Text(name)
                .font(.system(size: 11))
                .foregroundStyle(highlighted ? Palette.heat : Palette.ink.opacity(0.78))
                .lineLimit(1)
                // In the middle: cut at the end, every core lost its number.
                .truncationMode(.middle)
                .help(name)
            Text(Format.temperature(value))
                .font(.system(size: 11))
                .monospacedDigit()
                .foregroundStyle(Palette.ink.opacity(0.5))
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Palette.ink.opacity(0.45))
                        .frame(width: 14, height: 14)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .padding(.leading, -2)
                .padding(.trailing, -4)
                .help(L10n.t("Убрать с кривой", "Remove from the curve"))
                .accessibilityLabel(L10n.t("Убрать \(name) с кривой", "Remove \(name) from the curve"))
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule()
                .fill(highlighted ? Palette.heat.opacity(0.14) : Palette.ink.opacity(0.06))
                .overlay(Capsule().strokeBorder(
                    highlighted ? Palette.heat.opacity(0.3) : Palette.ink.opacity(0.12), lineWidth: 0.5))
        )
    }
}

/// The one search field in the app. Both the sensor list and the curve-sensor picker
/// use it, so the two never drift into looking like different products.
struct GlassSearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Palette.ink.opacity(0.42))

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))

            // Clearing a long query by holding backspace is a chore; the affordance
            // only appears once there is something to clear.
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(Palette.ink.opacity(0.35))
                }
                .buttonStyle(.plain)
                .help(L10n.t("Очистить", "Clear"))
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: text.isEmpty)
        .padding(.horizontal, 13)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Palette.ink.opacity(0.06))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Palette.ink.opacity(0.11), lineWidth: 0.5))
        )
    }
}

/// A checkbox in the app's own ink. The system one draws a blue platform square that
/// sits on the glass like a sticker.
struct GlassCheckboxStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 7) {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(configuration.isOn ? Palette.calm : Palette.ink.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .strokeBorder(configuration.isOn ? .clear : Palette.ink.opacity(0.18),
                                          lineWidth: 0.5)
                    )
                    .overlay {
                        if configuration.isOn {
                            // White on the blue fill in either scheme, so this one is
                            // deliberately not ink.
                            Image(systemName: "checkmark")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 14, height: 14)

                configuration.label
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

extension ToggleStyle where Self == GlassCheckboxStyle {
    static var glassCheckbox: GlassCheckboxStyle { GlassCheckboxStyle() }
}
