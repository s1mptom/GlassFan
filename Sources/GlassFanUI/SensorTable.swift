import AppKit
import FanKit
import SwiftUI

/// The sensor list: AppKit's table, whose rows draw themselves and are used again.
///
/// It was a lazy stack of SwiftUI rows, and building one cost 2.5 ms, a third of a frame,
/// spread over all of its parts. A hard flick through the full list brings in four and more
/// a frame, and on a busy Mac it ran at twenty to forty frames a second. The stack also
/// guessed at the height of what it had not built, and the scroller jumped about.
struct SensorTable: NSViewRepresentable {
    static let spacing: CGFloat = 14
    static let markerWidth: CGFloat = 14
    static let nameWidth: CGFloat = 250
    static let keyWidth: CGFloat = 56

    /// A sensor, or the caption over a group of them, which has no reading.
    struct Line: Equatable {
        /// The sensor's key.
        let id: String
        let name: String
        var essential = false
        var value: Double?
        var tracked = false
        /// Ticked *and* drawn. The two came apart the moment there were more ticks than
        /// the palette has colours, and a tick that changed nothing visible was the whole
        /// complaint: the chart quietly kept the first six and said so in the corner of a
        /// legend, three screens away from the box that had just been clicked.
        var charted = false
        /// No room for another line. Ticking is refused rather than accepted and ignored.
        var chartFull = false

        var canToggle: Bool { value != nil && (tracked || !chartFull) }
    }

    let lines: [Line]
    let toggle: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let table = HoverTable()
        table.addTableColumn(NSTableColumn())
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowHeight = SensorRowView.height
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.target = context.coordinator
        table.action = #selector(Coordinator.clicked)
        context.coordinator.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets.bottom = Metrics.gap
        NotificationCenter.default.addObserver(table, selector: #selector(HoverTable.findHovered),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.toggle = toggle
        context.coordinator.show(lines)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions(by: .zero)
    }

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        fileprivate weak var table: HoverTable?
        fileprivate var toggle: (String) -> Void = { _ in }
        private var lines: [Line] = []

        func show(_ new: [Line]) {
            guard let table, new != lines else { return }
            let old = lines.map(\.id), ids = new.map(\.id)
            lines = new
            if old != ids {
                let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
                guard !still, old.count == ids.count, Set(old) == Set(ids) else { return table.reloadData() }
                // The same rows in another order travel to their places.
                table.beginUpdates()
                for move in SensorTable.moves(from: old, to: ids) { table.moveRow(at: move.from, to: move.to) }
                table.endUpdates()
            }
            table.enumerateAvailableRowViews { _, row in
                (table.view(atColumn: 0, row: row, makeIfNecessary: false) as? SensorRowView)?.line = new[row]
            }
        }

        func numberOfRows(in tableView: NSTableView) -> Int { lines.count }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
            let id = NSUserInterfaceItemIdentifier("sensor")
            let view = tableView.makeView(withIdentifier: id, owner: nil) as? SensorRowView ?? SensorRowView()
            view.identifier = id
            view.line = lines[row]
            view.isHovered = table?.hovered == row
            view.toggle = { [weak self] in self?.toggle($0) }
            return view
        }

        // Only the keyboard chooses rows; what the pointer is on shows as it is.
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
            lines[row].value != nil && NSApp.currentEvent?.type == .keyDown
        }

        @objc func clicked() {
            guard let table, let event = NSApp.currentEvent, table.clickedRow >= 0,
                  let row = table.view(atColumn: 0, row: table.clickedRow, makeIfNecessary: false) as? SensorRowView,
                  row.markerZone.contains(row.convert(event.locationInWindow, from: nil))
            else { return }
            _ = row.accessibilityPerformPress()
        }
    }

    /// The single moves, one after another, that turn `old` into `new`.
    static func moves(from old: [String], to new: [String]) -> [(from: Int, to: Int)] {
        var now = old
        return new.indices.compactMap { to in
            guard now[to] != new[to], let from = now[to...].firstIndex(of: new[to]) else { return nil }
            now.insert(now.remove(at: from), at: to)
            return (from, to)
        }
    }
}

/// Knows which row the pointer is on, also when it is the rows that move.
private final class HoverTable: NSTableView {
    // With keyboard navigation on, Tab comes here, the arrows choose a row and Space presses
    // its marker. A click leaves the keyboard with the search field.
    override var acceptsFirstResponder: Bool { NSApp.isFullKeyboardAccessEnabled && NSApp.currentEvent?.type == .keyDown }

    override func keyDown(with event: NSEvent) {
        guard event.charactersIgnoringModifiers == " " else { return super.keyDown(with: event) }
        guard selectedRow >= 0 else { return }
        _ = view(atColumn: 0, row: selectedRow, makeIfNecessary: true)?.accessibilityPerformPress()
    }

    override func resignFirstResponder() -> Bool {
        deselectAll(nil)
        return super.resignFirstResponder()
    }

    private(set) var hovered = -1

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard trackingAreas.isEmpty else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    override func mouseMoved(with event: NSEvent) { findHovered() }
    override func mouseEntered(with event: NSEvent) { findHovered() }
    override func mouseExited(with event: NSEvent) { hover(-1) }

    @objc func findHovered() {
        guard let window, window.isKeyWindow else { return hover(-1) }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        hover(visibleRect.contains(point) ? row(at: point) : -1)
    }

    private func hover(_ row: Int) {
        guard row != hovered else { return }
        let before = hovered
        hovered = row
        for (row, on) in [(before, false), (row, true)] where row >= 0 && row < numberOfRows {
            (view(atColumn: 0, row: row, makeIfNecessary: false) as? SensorRowView)?.isHovered = on
        }
    }
}

/// One line of the list, drawn in a single pass.
private final class SensorRowView: NSView, NSViewToolTipOwner {
    static let height: CGFloat = 32

    var toggle: (String) -> Void = { _ in }

    var line = SensorTable.Line(id: "", name: "") {
        didSet { if line != oldValue { needsDisplay = true } }
    }

    var isHovered = false {
        didSet {
            guard isHovered != oldValue else { return }
            needsDisplay = true
            // Only the row under the pointer has the ground: one for each was a layer more
            // to draw for every row scrolled past.
            if isHovered, ground == nil, line.value != nil {
                let view = HoverGround(frame: bounds.insetBy(dx: Metrics.inset - 8, dy: 0))
                view.autoresizingMask = .width
                view.alphaValue = 0
                addSubview(view)
                ground = view
            }
            NSAnimationContext.runAnimationGroup {
                $0.duration = 0.12
                ground?.animator().alphaValue = isHovered ? 1 : 0
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, !self.isHovered else { return }
                    self.ground?.removeFromSuperview()
                    self.ground = nil
                }
            }
        }
    }

    private var ground: HoverGround?

    private let marker = NSRect(x: Metrics.inset, y: 9, width: SensorTable.markerWidth, height: 14)
    /// The marker and the space round it, for the pointer.
    var markerZone: NSRect { marker.insetBy(dx: -8, dy: -8) }

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: Self.height))
        addToolTip(marker, owner: self, userData: nil)
        addToolTip(nameFrame, owner: self, userData: nil)
    }

    required init?(coder: NSCoder) { fatalError("not in a nib") }

    private var nameFrame: NSRect {
        NSRect(x: Metrics.inset + SensorTable.markerWidth + SensorTable.spacing, y: 0, width: SensorTable.nameWidth, height: Self.height)
    }

    // MARK: Drawing

    // Kept: made afresh for every stroke, the colours were half of the drawing.
    private static let ink = NSColor(Palette.ink), calm = NSColor(Palette.calm),
                       heat = NSColor(Palette.heat), critical = NSColor(Palette.critical)
    private static let digits = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)
    private static let keyFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular)

    private static func symbol(_ name: String, _ colour: Color) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .medium).applying(.init(paletteColors: [NSColor(colour)])))
    }
    private static let charted = symbol("chart.line.uptrend.xyaxis", Palette.calm)
    private static let waiting = symbol("clock", Palette.heat.opacity(0.8))
    // Untracked sensors keep their marker nearly invisible until the pointer is on the row,
    // so a list of 228 of them is not 228 dots.
    private static let off = symbol("circle.dotted", Palette.ink.opacity(0.22))
    private static let offered = symbol("circle.dotted", Palette.ink.opacity(0.5))
    private static let refused = symbol("circle.dotted", Palette.ink.opacity(0.25))

    private var symbol: NSImage? {
        line.charted ? Self.charted : line.tracked ? Self.waiting
            : !isHovered ? Self.off : line.canToggle ? Self.offered : Self.refused
    }

    override func draw(_ dirtyRect: NSRect) {
        // Settled for the appearance once a row; the shades of it are arithmetic then.
        let base = Self.ink.usingColorSpace(.sRGB) ?? Self.ink
        func ink(_ opacity: Double) -> NSColor { base.withAlphaComponent(opacity) }
        guard let value = line.value else {
            return write(line.name.uppercased(), .systemFont(ofSize: 11, weight: .medium), ink(0.5),
                         in: NSRect(x: Metrics.inset, y: 14, width: bounds.width - 2 * Metrics.inset, height: 14), tracking: 0.7)
        }
        if let symbol {
            symbol.draw(in: NSRect(x: marker.midX - symbol.size.width / 2, y: marker.midY - symbol.size.height / 2,
                                   width: symbol.size.width, height: symbol.size.height),
                        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        // Probes and diodes a step quieter than the parts they belong to, so under "All"
        // the named rows still read first.
        let name = nameFrame
        write(line.name, .systemFont(ofSize: 13), ink(line.tracked ? 0.9 : line.essential ? 0.78 : 0.55),
              in: NSRect(x: name.minX, y: 8, width: name.width, height: 16))
        let key = NSRect(x: name.maxX + SensorTable.spacing, y: 8.5, width: SensorTable.keyWidth, height: 15)
        write(line.id, Self.keyFont, ink(0.4), in: key)
        let reading = NSRect(x: bounds.width - Metrics.inset - 66, y: 8, width: 66, height: 16)
        write(Format.temperatureFine(value), Self.digits, ink(line.tracked ? 1 : 0.78), in: reading, .right)

        let bar = NSRect(x: key.maxX + SensorTable.spacing, y: 14.5,
                         width: reading.minX - key.maxX - 2 * SensorTable.spacing, height: 3)
        ink(0.08).setFill()
        NSBezierPath(roundedRect: bar, xRadius: 1.5, yRadius: 1.5).fill()
        let colour: NSColor = switch value {
        case ..<Palette.warmFrom: line.tracked ? Self.calm : ink(0.35)
        case ..<Palette.criticalFrom: Self.heat
        default: Self.critical
        }
        colour.setFill()
        var full = bar
        full.size.width *= min(max((value - 20) / 80, 0.004), 1)
        NSBezierPath(roundedRect: full, xRadius: min(1.5, full.width / 2), yRadius: 1.5).fill()

        ink(0.06).setFill()
        NSRect(x: Metrics.inset, y: bounds.height - 0.5, width: bounds.width - 2 * Metrics.inset, height: 0.5).fill(using: .sourceOver)
    }

    private func write(_ text: String, _ font: NSFont, _ colour: NSColor, in frame: NSRect,
                       _ alignment: NSTextAlignment = .left, tracking: CGFloat = 0) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingMiddle
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: colour, .paragraphStyle: style]
        // Nought is not "as the font has it" but no kerning at all.
        if tracking != 0 { attributes[.kern] = tracking }
        (text as NSString).draw(with: frame, options: .usesLineFragmentOrigin, attributes: attributes)
    }

    // MARK: Told in words

    /// What the marker means, said where the hand already is.
    private var markerHelp: String {
        if line.charted { return L10n.t("На графике. Нажмите, чтобы убрать",
                                        "On the chart. Click to remove") }
        if line.tracked { return L10n.t("В очереди: на графике нет места. Уберите другой датчик",
                                        "Waiting: the chart is full. Remove another sensor") }
        if line.chartFull { return L10n.t("На графике нет места — там уже \(ChartSlots.limit) датчиков. Уберите лишний",
                                          "The chart is full — \(ChartSlots.limit) sensors already. Remove one first") }
        return L10n.t("Показывать на графике", "Show on the chart")
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        line.value == nil ? "" : point.x < nameFrame.minX ? markerHelp : line.name
    }

    // One sentence per row rather than five unlabelled fragments, and the marker's press.
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { line.value == nil ? .staticText : .button }
    override func accessibilityLabel() -> String? {
        line.value.map { "\(line.name), " + Format.temperatureFine($0) } ?? line.name
    }
    override func accessibilityValue() -> Any? {
        line.value == nil ? line.name
            : line.charted ? L10n.t("на графике", "on the chart")
            : line.tracked ? L10n.t("в очереди", "waiting")
            : L10n.t("выключено", "off")
    }
    override func accessibilityHelp() -> String? { line.value == nil ? nil : markerHelp }
    override func isAccessibilityEnabled() -> Bool { line.value == nil || line.canToggle }
    override func accessibilityPerformPress() -> Bool {
        guard line.canToggle else { return false }
        toggle(line.id)
        return true
    }
}

/// What lies under the row the pointer is on.
private final class HoverGround: NSView {
    override func draw(_ dirtyRect: NSRect) {
        NSColor(Palette.ink.opacity(0.045)).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8).fill()
    }
}
