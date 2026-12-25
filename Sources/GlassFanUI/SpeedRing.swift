import SwiftUI
import FanKit

/// The speed a fan is held at, set on a ring: three quarters of a circle from a standstill at
/// the bottom left to the fan's maximum at the bottom right, filled as far as it is set.
struct SpeedRing: View {
    @Binding var rpm: Double
    let limits: FanLimits
    /// What the fan does now. The blades turn by it; the arc and the number are the setting.
    let actualRPM: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var grip: RingGrip?
    /// What the blades go on turning by while the knob is held. They are a picture drawn anew as
    /// the fan speeds up, and that took a frame or two out of the drag.
    @State private var bladesRPM: Double?

    /// Under the hand the knob is where the hand is, between two speeds as well.
    private var share: Double {
        grip?.share ?? min(max(rpm / max(limits.maxRPM, 1), 0), 1)
    }

    private var glide: Animation? { reduceMotion ? nil : .snappy(duration: 0.28) }

    var body: some View {
        GeometryReader { space in
            // In tens: the blades are drawn anew for every size.
            let side = min(290, (min(space.size.width, space.size.height) * 0.056).rounded(.down) * 10)
            VStack(spacing: 6) {
                ring(side)
                Text(L10n.t("сейчас \(Format.rpm(actualRPM)) об/мин", "now \(Format.rpm(actualRPM)) rpm"))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(Palette.quiet)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func ring(_ side: CGFloat) -> some View {
        let knob = RingScale.point(at: share, side: side)
        // The ring alone, a little wider than it is drawn: not the middle, not the corners.
        let band = Circle().inset(by: side / 2 - RingScale.radius(side))
            .trim(from: 0, to: 0.75).rotation(.degrees(135))
            .stroke(style: StrokeStyle(lineWidth: 36, lineCap: .round))
        return RingFace(share: share, rpm: rpm, bladesRPM: bladesRPM ?? actualRPM, limits: limits,
                        side: side, held: grip != nil)
            .contentShape(band)
            .gesture(drag(side))
            // By the click that fronts the window too, as the system's slider is.
            .allowsWindowActivationEvents(true)
            .contentShape(.focusEffect, Circle().size(width: RingKnob.size, height: RingKnob.size)
                .offset(x: knob.x - RingKnob.size / 2, y: knob.y - RingKnob.size / 2))
            // From the keyboard as a slider is, and only then.
            .focusable(interactions: .activate)
            .onKeyPress(keys: [.leftArrow, .downArrow, .rightArrow, .upArrow, .home, .end],
                        phases: [.down, .repeat], action: take)
            .accessibilityRepresentation { spoken }
            // A window closed under the hand never sends the gesture its end.
            .onDisappear { grip = nil; bladesRPM = nil }
    }

    private func take(_ press: KeyPress) -> KeyPress.Result {
        switch press.key {
        case .home: set(0)
        case .end: set(limits.maxRPM)
        case .rightArrow, .upArrow: set(RingScale.step(rpm, up: true, max: limits.maxRPM))
        default: set(RingScale.step(rpm, up: false, max: limits.maxRPM))
        }
        return .handled
    }

    /// A slider to VoiceOver. By hundreds: left to itself the system's goes a tenth of the range
    /// at a time, and given a step it stops short of the maximum.
    private var spoken: some View {
        Slider(value: Binding(get: { rpm }, set: { set(RingScale.nearest(to: $0, max: limits.maxRPM)) }),
               in: 0...limits.maxRPM) { Text(L10n.t("Обороты", "Speed")) }
            .accessibilityValue("\(Format.rpm(rpm)) " + L10n.t("об/мин", "rpm"))
            .accessibilityAdjustableAction { direction in
                set(RingScale.step(rpm, by: 100, up: direction == .increment, max: limits.maxRPM))
            }
    }

    private func set(_ speed: Double) {
        withAnimation(glide) { rpm = speed }
    }

    private func drag(_ side: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                let pointer = RingScale.share(at: value.location, side: side)
                if grip == nil {
                    // Taken by the knob it stays under the hand as it was; anywhere else on the
                    // ring it comes to the hand.
                    let knob = RingScale.point(at: share, side: side)
                    let onKnob = hypot(value.location.x - knob.x, value.location.y - knob.y) <= RingKnob.size / 2 + 3
                    let taken = RingGrip(pointer: pointer, knob: onKnob ? share : pointer)
                    withAnimation(glide) { grip = taken }
                    bladesRPM = actualRPM
                    if onKnob { return }
                } else {
                    grip?.follow(pointer)
                }
                rpm = RingScale.nearest(to: share * limits.maxRPM, max: limits.maxRPM)
            }
            // The knob goes the last few points to the speed that was set.
            .onEnded { _ in
                withAnimation(glide) { grip = nil }
                bladesRPM = nil
            }
    }
}

/// The dial and the knob on its arc. One number moves both, so on the way to a speed the knob
/// and the end of the arc under it cannot part.
private struct RingFace: View, Animatable {
    var share: Double
    let rpm: Double
    let bladesRPM: Double
    let limits: FanLimits
    let side: CGFloat
    let held: Bool

    nonisolated var animatableData: Double {
        get { share }
        set { share = newValue }
    }

    var body: some View {
        let knob = RingScale.point(at: share, side: side)
        FanDial(rpm: bladesRPM, limits: limits, controlled: true, size: side, setting: (rpm, share))
            // Or the number would fade from one speed to the next.
            .transaction { $0.animation = nil }
            // Its layers are AppKit's views, and would take the press.
            .allowsHitTesting(false)
            .overlay {
                end("0", at: 0)
                end(Format.rpm(limits.maxRPM), at: 1)
            }
            .overlay { RingKnob(held: held).position(knob) }
    }

    private func end(_ text: String, at share: Double) -> some View {
        let end = RingScale.point(at: share, side: side)
        return Text(text)
            .font(.system(size: 11))
            .monospacedDigit()
            .foregroundStyle(Palette.quiet)
            .position(x: end.x, y: end.y + 28)
    }
}

/// White at rest and clear glass, a little larger, in the hand, as the system slider's is.
private struct RingKnob: View {
    static let size: CGFloat = 24
    let held: Bool

    var body: some View {
        Circle()
            .fill(.white.opacity(held ? 0 : 1))
            .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
            .frame(width: Self.size, height: Self.size)
            .glassEffect(held ? .clear : .identity, in: .circle)
            .scaleEffect(held ? 1.3 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: held)
    }
}

/// Where on the ring a speed is, in shares of its sweep: 0 at the bottom left, clockwise over
/// the top, 1 at the bottom right.
enum RingScale {
    /// The whole circle, the open quarter with it.
    static let turn = 4.0 / 3

    /// The middle of the stroke `FanDial` draws.
    static func radius(_ side: CGFloat) -> CGFloat { side / 2 * (1 - 0.023) }

    static func point(at share: Double, side: CGFloat) -> CGPoint {
        let fromTop = (share - 0.5) * 1.5 * .pi
        return CGPoint(x: side / 2 + radius(side) * sin(fromTop), y: side / 2 - radius(side) * cos(fromTop))
    }

    /// In the open quarter this is below 0 on the half next to the start and above 1 on the other.
    static func share(at point: CGPoint, side: CGFloat) -> Double {
        0.5 + atan2(point.x - side / 2, side / 2 - point.y) / (1.5 * .pi)
    }

    /// In fifties, and the maximum itself, which need not be one of them.
    static func nearest(to rpm: Double, max: Double) -> Double {
        let step = (rpm / 50).rounded() * 50
        return max - rpm < abs(step - rpm) ? max : min(step, max)
    }

    /// The next multiple of `size` up or down, or the end of the ring.
    static func step(_ rpm: Double, by size: Double = 50, up: Bool, max: Double) -> Double {
        up ? min((rpm / size).rounded(.down) * size + size, max)
           : Swift.max((rpm / size).rounded(.up) * size - size, 0)
    }
}

/// A hold on the knob. The pointer's way round is added up from move to move rather than read off
/// where it is: across the open quarter the maximum and a standstill are neighbours, and the knob
/// went from one to the other.
struct RingGrip {
    private var way: Double
    private var pointer: Double

    var share: Double { min(max(way, 0), 1) }

    init(pointer: Double, knob: Double) {
        way = knob
        self.pointer = pointer
    }

    mutating func follow(_ next: Double) {
        way += (next - pointer).remainder(dividingBy: RingScale.turn)
        pointer = next
        // Full turns past an end are forgotten, or they would have to be wound back.
        if way > 1 + RingScale.turn { way -= RingScale.turn }
        if way < -RingScale.turn { way += RingScale.turn }
    }
}
