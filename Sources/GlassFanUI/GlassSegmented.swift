import SwiftUI

/// Segmented control whose selection is a drop of glass you can pick up.
///
/// macOS 27 has one: a picker in the `.tabs` style, which is what this is there. On
/// macOS 26 nothing an app can use lifts that drop, so it is built here to the same
/// recipe - see `GlassLens.metal`: system glass for the platter, a Metal shader for the
/// drop. At rest the selection is a platter under its label. Press anywhere on the
/// control and it lifts into a lens larger than the track, which follows the pointer,
/// stretches with speed, and on release glides to the nearest segment and settles back.
///
/// Every segment keeps the same width whatever is selected, and the label weight
/// never changes with selection - both used to resize the control under the pointer.
struct GlassSegmented<Value: Hashable>: View {
    struct Item {
        let value: Value
        let title: String
    }

    let items: [Item]
    @Binding var selection: Value
    /// nil lets the segments size to their labels, as in the design.
    var segmentWidth: CGFloat? = 96
    var fontSize: CGFloat = 12.5
    /// Segments share the available width equally, so the control fills the row
    /// it sits in - the menu bar panel's mode switch spans the panel this way.
    var fills = false
    /// The system's picker sets its platter in evenly from its track only at the size that
    /// belongs to the place: large in a window, extra large in a toolbar.
    var systemSize: ControlSize = .large

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    /// Segment frames in the row's own space, measured by the labels themselves.
    @State private var frames: [Int: CGRect] = [:]

    /// The drop: its springs, and whether it is in play. An object rather than
    /// this view's state, so moving it re-draws the lens and not the control.
    @State private var lens = LensState()

    private let space = "GlassSegmented"

    /// Nil when none of the items is the selection, and then none is lit.
    private var selectedIndex: Int? { items.firstIndex { $0.value == selection } }
    private var measured: Bool { frames.count == items.count }

    var body: some View {
        #if compiler(>=6.4)
        if #available(macOS 27, *), Self.isSystems {
            systemTabs
        } else {
            ownTabs
        }
        #else
        ownTabs
        #endif
    }

    /// Whether this is the system's control. The style is the macOS 27 SDK's: built with
    /// Xcode 26, the app has its own drop on either system. GLASSFAN_OWN_DROP=1 shows the
    /// app's own on a Mac that has the system's.
    static var isSystems: Bool {
        #if compiler(>=6.4)
        if #available(macOS 27, *) {
            return ProcessInfo.processInfo.environment["GLASSFAN_OWN_DROP"] != "1"
        }
        #endif
        return false
    }

    #if compiler(>=6.4)
    @available(macOS 27, *)
    private var systemTabs: some View {
        Picker(selection: $selection) {
            ForEach(items.indices, id: \.self) { index in
                Text(items[index].title).tag(items[index].value)
            }
        } label: { EmptyView() }
        .labelsHidden()
        .pickerStyle(.tabs)
        .controlSize(systemSize)
        .buttonSizing(fills || segmentWidth != nil ? .flexible : .automatic)
        .frame(width: fills ? nil : segmentWidth.map { $0 * CGFloat(items.count) })
    }
    #endif

    private var ownTabs: some View {
        LensRefracted(lens: lens, band: band, layer: .labels(middles: middles)) {
            labels.padding(3)
        }
        .background {
            LensRefracted(lens: lens, band: band, layer: .ground) {
                AppleTrack(light: colorScheme == .light)
            }
        }
        .background(alignment: .topLeading) {
            LensBackground(lens: lens, band: band, resting: selectedIndex.flatMap { frames[$0] }, selectedIndex: selectedIndex)
        }
        .overlay(alignment: .topLeading) {
            LensOverlay(lens: lens, band: band, rowSize: rowSize)
        }
        .coordinateSpace(.named(space))
        .contentShape(Rectangle())
        .gesture(press)
        .accessibilityElement(children: .contain)
        // From the keyboard as a button is, and only then: plain focus would come with a click
        // too, and draw a ring round the tabs.
        .contentShape(.focusEffect, Capsule())
        .focusable(interactions: .activate)
        .onMoveCommand(perform: move)
    }

    // MARK: Parts

    private var labels: some View {
        HStack(spacing: 2) {
            ForEach(items.indices, id: \.self) { index in
                let item = items[index]
                let isSelected = index == selectedIndex

                Text(item.title)
                    .font(.system(size: fontSize, weight: .medium))
                    .foregroundStyle(isSelected ? Palette.ink : Palette.ink.opacity(0.55))
                    .frame(width: fills ? nil : segmentWidth)
                    .frame(maxWidth: fills ? .infinity : nil)
                    .padding(.horizontal, (segmentWidth == nil && !fills) ? 16 : 0)
                    .padding(.vertical, 6)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: {
                        frames[index] = $0
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { selection = item.value }
            }
        }
        // The glide belongs to the value, not to the click that happened to cause
        // it, so Command-1..4 and the menu bar's mode switch slide as well.
        .animation(.spring(response: 0.32, dampingFraction: 0.88), value: selection)
    }

    /// The labels' middles, which each grows about under the drop.
    private var middles: [CGPoint] {
        items.indices.compactMap { frames[$0].map { CGPoint(x: $0.midX, y: $0.midY) } }
    }

    /// The segments' vertical extent, which the lens and platter share.
    private var band: CGRect { frames[selectedIndex ?? 0] ?? .zero }

    private var rowSize: CGSize {
        CGSize(width: frames.values.map(\.maxX).max() ?? 0,
               height: frames.values.map(\.maxY).max() ?? 0)
    }

    // MARK: Interaction

    /// The arrow keys take the neighbour. With nothing selected they come in from the end.
    private func move(_ direction: MoveCommandDirection) {
        let next: Int
        switch direction {
        case .left: next = (selectedIndex ?? items.count) - 1
        case .right: next = (selectedIndex ?? -1) + 1
        default: return
        }
        if items.indices.contains(next) { selection = items[next].value }
    }

    /// A press lifts the drop. A click glides it to the clicked segment in one
    /// unbroken move; a drag has it follow the pointer. The choice is made when the
    /// drop arrives, and only then does it settle.
    ///
    /// Choosing waits for arrival because choosing is expensive - picking a screen
    /// builds it, and nothing moves while it builds. Chosen on release, mid-flight,
    /// that stalled the drop a tenth of a second short of its target.
    private var press: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
            .onChanged { value in
                guard measured else { return }
                let lens = self.lens
                if !lens.pressing {
                    lens.pressing = true
                    lens.dragging = false
                    lens.token += 1
                    lens.onArrival = nil
                    lens.onSettled = nil
                    let pressed = nearest(to: value.location.x)
                    // With nothing selected it lifts where it is pressed.
                    if !lens.engaged, let frame = frames[selectedIndex ?? pressed] {
                        lens.engage(at: frame)
                    }
                    lens.stretches = !reduceMotion
                    lens.lift.tune(response: reduceMotion ? 0.2 : 0.3, dampingFraction: reduceMotion ? 1 : 0.7)
                    lens.lift.target = 1
                    lens.target = pressed
                    glide(to: pressed)
                }

                // Not a drag until the pointer has really moved; until then the
                // glide the press started runs undisturbed.
                if !lens.dragging {
                    guard abs(value.translation.width) > 4 else { return }
                    lens.dragging = true
                    // Close behind the pointer, and stopping where it stops: an
                    // overshoot here reads as the drop sliding past the finger.
                    lens.x.tune(response: 0.2, dampingFraction: 0.9)
                    lens.width.tune(response: 0.2, dampingFraction: 0.9)
                }
                let x = track(value.location.x)
                lens.x.target = x
                lens.width.target = width(at: x)
            }
            .onEnded { value in
                let lens = self.lens
                lens.pressing = false
                guard measured else { return }
                if lens.dragging {
                    let target = nearest(to: value.location.x)
                    let frame = frames[target]!
                    lens.target = target
                    // Lands without a bounce: released past a segment's middle it
                    // has to travel back to it, and an overshoot on top of that
                    // looks like it missed twice.
                    lens.x.tune(response: 0.26, dampingFraction: 1)
                    lens.width.tune(response: 0.26, dampingFraction: 1)
                    lens.x.target = frame.midX
                    lens.width.target = frame.width
                }
                // A click's glide may still be under way; either way the drop
                // lands when it gets there.
                let token = lens.token
                let target = lens.target
                lens.onArrival = { land(on: target, token: token) }
                // Springs only step while the lens is drawn. Should it stop being
                // drawn - the panel it sits in closing - the choice still counts.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                    guard lens.token == token, let arrival = lens.onArrival else { return }
                    lens.onArrival = nil
                    arrival()
                }
            }
    }

    /// One continuous move to a clicked segment, easing out of where the drop is
    /// and easing into where it is going, a little longer for a longer way.
    private func glide(to index: Int) {
        let frame = frames[index]!
        let distance = abs(frame.midX - lens.x.value)
        let response = reduceMotion ? 0.2 : min(0.22 + distance / 2400, 0.34)
        lens.x.tune(response: response, dampingFraction: 1)
        lens.width.tune(response: response, dampingFraction: 1)
        lens.x.target = frame.midX
        lens.width.target = frame.width
    }

    /// Makes the choice, then lets the drop settle back into a platter.
    private func land(on index: Int, token: Int) {
        let lens = self.lens
        guard lens.token == token, !lens.pressing else { return }
        if items[index].value != selection {
            withoutImplicitAnimation { selection = items[index].value }
        }
        // Down fast and without a bounce: Apple's drop is back in its platter some
        // 60 ms after it is let go; ours took half a second, and read as sinking.
        lens.lift.tune(response: 0.12, dampingFraction: 1)
        lens.lift.target = 0
        lens.onSettled = {
            if lens.token == token, !lens.pressing { withoutImplicitAnimation { lens.engaged = false } }
        }
    }

    private var centres: [CGFloat] { (0..<items.count).compactMap { frames[$0]?.midX } }

    /// The pointer's x, held to the first and last segment with some give past them.
    private func track(_ x: CGFloat) -> CGFloat {
        guard let first = centres.first, let last = centres.last else { return x }
        if x < first { return first - min((first - x) * 0.2, 8) }
        if x > last { return last + min((x - last) * 0.2, 8) }
        return x
    }

    /// Lens width at `x`: between two segments of different widths, a blend of both.
    private func width(at x: CGFloat) -> CGFloat {
        let centres = self.centres
        guard centres.count > 1 else { return frames[0]?.width ?? 0 }
        let x = min(max(x, centres.first!), centres.last!)
        var lower = 0
        while lower < centres.count - 2 && x > centres[lower + 1] { lower += 1 }
        let span = centres[lower + 1] - centres[lower]
        let t = span > 0 ? (x - centres[lower]) / span : 0
        return frames[lower]!.width + (frames[lower + 1]!.width - frames[lower]!.width) * t
    }

    private func nearest(to x: CGFloat) -> Int {
        let centres = self.centres
        return centres.indices.min { abs(centres[$0] - x) < abs(centres[$1] - x) } ?? 0
    }
}

// MARK: - Lens

@Observable
final class LensState {
    /// From the press until the drop has settled. Only then is the lens drawn and
    /// its springs stepped; the rest of the time it does not exist.
    var engaged = false

    @ObservationIgnored var x = LensSpring()
    @ObservationIgnored var width = LensSpring()
    @ObservationIgnored var lift = LensSpring()
    @ObservationIgnored var stretch = LensSpring()
    @ObservationIgnored var stretches = true

    @ObservationIgnored var pressing = false
    @ObservationIgnored var dragging = false
    /// The segment the drop is headed for.
    @ObservationIgnored var target = 0
    /// Bumped by every press, so that a landing or settling left over from an
    /// earlier one leaves the current one alone.
    @ObservationIgnored var token = 0
    @ObservationIgnored var onArrival: (() -> Void)?
    @ObservationIgnored var onSettled: (() -> Void)?
    @ObservationIgnored private var clock = FrameClock()

    init() {
        stretch.tune(response: 0.26, dampingFraction: 0.5)
    }

    /// Lifts off from a platter sitting on `frame`.
    func engage(at frame: CGRect) {
        x.jump(to: frame.midX)
        width.jump(to: frame.width)
        lift.jump(to: 0)
        stretch.jump(to: 0)
        clock.reset()
        engaged = true
    }

    func geometry(at date: Date, band: CGRect) -> LensGeometry {
        advance(to: date.timeIntervalSinceReferenceDate)
        return LensGeometry(centreX: x.value, width: width.value, lift: max(lift.value, 0),
                            stretch: stretch.value, band: band)
    }

    /// Brings the springs up to `time`, once a frame - see `FrameClock`.
    private func advance(to time: TimeInterval) {
        guard let step = clock.advance(to: time) else { return }
        let dt = step.dt
        for _ in 0..<step.count {
            x.step(dt)
            width.step(dt)
            lift.step(dt)
            // Drawn out along the way it moves, in proportion to its speed.
            stretch.target = stretches ? min(abs(x.velocity) / 2600, 0.14) : 0
            stretch.step(dt)
        }

        // Handed to the next turn of the run loop: they change state, and this
        // runs while the lens's views are being drawn.
        // Arrived once over the middle half of the segment it is making for: the choice
        // is plain by then, and what is left of the glide - a tenth of a second or more
        // of a spring's approach - was being waited out before anything changed. The
        // drop finishes its glide and settles after the choice, not before it.
        if let arrival = onArrival, abs(x.value - x.target) <= max(width.target / 4, 1.5) {
            onArrival = nil
            DispatchQueue.main.async(execute: arrival)
        }
        if let settled = onSettled, lift.target == 0, lift.isResting(within: 0.004),
           stretch.isResting(within: 0.004) {
            onSettled = nil
            DispatchQueue.main.async(execute: settled)
        }
    }
}

/// One layer of the control, refracted where the lens is. A view of its own so that the
/// lens moving re-draws this and not what is inside it.
private struct LensRefracted<Content: View>: View {
    let lens: LensState
    let band: CGRect
    let layer: GlassDropRefraction.Layer
    @ViewBuilder let content: Content

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !lens.engaged)) { context in
            content.modifier(GlassDropRefraction(geometry: lens.engaged ? lens.geometry(at: context.date, band: band).drop : nil,
                                                 layer: layer))
        }
    }
}

/// Under the labels: the platter, and the drop's own glass. System glass laid over
/// the labels frosts them, where a lens has to show them sharp.
///
/// The platter sits under the selected label at rest. Once the drop is in play it
/// rides with the drop and fades as the drop lifts out of it, so the two are never
/// in different places.
private struct LensBackground: View {
    let lens: LensState
    let band: CGRect
    let resting: CGRect?
    let selectedIndex: Int?

    var body: some View {
        if lens.engaged {
            TimelineView(.animation) { context in
                let geometry = lens.geometry(at: context.date, band: band)
                // The platter fades as the drop lifts out of it: under Apple's lifted
                // drop there is only the ground and the rim.
                platter(geometry.base).opacity(1 - min(geometry.lift, 1))
            }
        } else if let resting {
            platter(resting)
                .animation(.spring(response: 0.32, dampingFraction: 0.88), value: selectedIndex)
        }
    }

    private func platter(_ rect: CGRect) -> some View {
        Color.clear
            .glassEffect(.regular, in: .capsule)
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
    }
}

private struct LensOverlay: View {
    let lens: LensState
    let band: CGRect
    let rowSize: CGSize

    var body: some View {
        if lens.engaged {
            TimelineView(.animation) { context in
                GlassDropLight(geometry: lens.geometry(at: context.date, band: band).drop, size: rowSize)
            }
        }
    }
}

/// Where the lens is and how far it has lifted, in the row's coordinates.
struct LensGeometry: Equatable {
    var centreX: CGFloat
    var width: CGFloat
    var lift: CGFloat
    var stretch: CGFloat
    /// How far past its platter Apple's drop stands when up, on every side: 4-5pt past
    /// the track above and below, 8-10pt past the platter at the ends.
    static let grow = CGSize(width: 9, height: 7.5)
    /// The segments' vertical extent: the platter's top and height.
    var band: CGRect

    /// Platter-sized, at the lens's position.
    var base: CGRect {
        CGRect(x: centreX - width / 2, y: band.minY, width: width, height: band.height)
    }

    /// The lens itself: grown past the track as it lifts, drawn out as it moves.
    var rect: CGRect {
        let grown = base.insetBy(dx: -Self.grow.width * lift, dy: -Self.grow.height * lift)
        let w = grown.width * (1 + stretch), h = grown.height * (1 - stretch * 0.5)
        return CGRect(x: grown.midX - w / 2, y: grown.midY - h / 2, width: w, height: h)
    }

    /// The lens as the shared glass draws it: a capsule.
    var drop: DropGeometry { .capsule(rect, lift: lift) }
}

// MARK: - Previews

extension GlassSegmented {
    /// Holds the lens up at `x`, for previews: a canvas cannot press it.
    fileprivate init(items: [Item], selection: Binding<Value>, segmentWidth: CGFloat?, heldAt x: CGFloat, width: CGFloat) {
        self.items = items
        self._selection = selection
        self.segmentWidth = segmentWidth
        let lens = LensState()
        lens.x.jump(to: x)
        lens.width.jump(to: width)
        lens.lift.jump(to: 1)
        lens.engaged = true
        self._lens = State(initialValue: lens)
    }
}
#Preview("Segmented lens") {
    let items: [GlassSegmented<Int>.Item] = ["Обзор", "Вентиляторы", "Датчики", "Настройки"]
        .enumerated().map { .init(value: $0.offset, title: $0.element) }
    func rows(_ scheme: ColorScheme, ground: Color) -> some View {
        VStack(spacing: 22) {
            GlassSegmented(items: items, selection: .constant(1), segmentWidth: nil)
            GlassSegmented(items: items, selection: .constant(1), segmentWidth: nil, heldAt: 150, width: 128)
            GlassSegmented(items: items, selection: .constant(1), segmentWidth: nil, heldAt: 215, width: 120)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .background(ground)
        .environment(\.colorScheme, scheme)
    }
    return VStack(spacing: 0) {
        rows(.dark, ground: Color(red: 0.12, green: 0.14, blue: 0.19))
        rows(.light, ground: Color(red: 0.9, green: 0.92, blue: 0.96))
    }
    .frame(width: 520)
}


/// Activity Monitor's track, measured off the capture in each appearance and laid over
/// the window as white (dark) or black (light), so it sits on any window colour.
///
/// Dark: a capsule filled at 13% white, its top edge lit (37%, then 26%, 18%, falling to
/// the fill), a glow along the bottom up to 19% and the bottom edge at 39%, and round
/// its ends a dark hairline. Light: next to nothing - an outline of 4.5% black above and
/// 5% below, and inside a faint grey dip across the middle, 2.4% at most.
private struct AppleTrack: View {
    var light = false

    var body: some View {
        if light {
            let dip: [Double] = [255, 255, 255, 255, 255, 254, 254, 254, 253, 251, 251, 251, 250, 249, 249, 249,
                                 249, 248, 248, 248, 249, 249, 249, 250, 250, 251, 251, 251, 252, 252, 252, 252,
                                 253, 253, 253, 253, 253, 253, 253, 253, 253, 253, 253, 253, 253, 253, 253, 253,
                                 253, 253, 253, 254, 254, 254, 254, 254, 254, 254, 255, 255, 255, 255, 255, 255,
                                 255, 255, 255, 255, 255, 255, 255, 255]
            Capsule(style: .continuous)
                .fill(LinearGradient(stops: dip.enumerated().map { index, level in
                    Gradient.Stop(color: .black.opacity((255 - level) / 255),
                                  location: (Double(index) + 0.5) / Double(dip.count))
                }, startPoint: .top, endPoint: .bottom))
                .overlay(Capsule(style: .continuous).strokeBorder(
                    LinearGradient(colors: [.black.opacity(0.045), .black.opacity(0.05)], startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.5))
        } else {
            let levels: [Double] = [119, 94, 77, 74, 72, 70, 69, 68, 68, 67, 67, 66, 66, 66,
                                    65, 65, 65, 65, 65, 65, 65, 65, 66, 66, 66, 66, 66, 66, 66, 66, 66, 66,
                                    67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67, 67,
                                    68, 68, 68, 69, 69, 70, 70, 71, 72, 74, 76, 79, 96, 123]
            Capsule(style: .continuous)
                .fill(LinearGradient(stops: levels.enumerated().map { index, level in
                    Gradient.Stop(color: .white.opacity((level - 38) / (255 - 38)),
                                  location: (Double(index) + 0.5) / Double(levels.count))
                }, startPoint: .top, endPoint: .bottom))
                .overlay(
                    Capsule(style: .continuous).strokeBorder(LinearGradient(stops: [
                        .init(color: .clear, location: 0.06),
                        .init(color: .black.opacity(0.4), location: 0.3),
                        .init(color: .black.opacity(0.47), location: 0.5),
                        .init(color: .black.opacity(0.4), location: 0.7),
                        .init(color: .clear, location: 0.94),
                    ], startPoint: .top, endPoint: .bottom), lineWidth: 0.5)
                )
        }
    }
}
