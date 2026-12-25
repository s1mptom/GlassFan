import AppKit
import Testing
@testable import GlassFanUI
@testable import FanKit

@Suite("The live dot and its tail")
@MainActor struct LiveMarkerTests {
    private typealias Glide = LiveMarkerView.Glide

    private func glide(_ from: Double, _ to: Double, at start: Double = 0) -> Glide {
        Glide(from: CGPoint(x: from, y: 0), to: CGPoint(x: to, y: 0), start: start, duration: 0.8)
    }

    private func lengths(_ glides: Glide...) -> [Double] {
        LiveMarkerView.tail(glides).map { hypot($0.dx, $0.dy) }
    }

    @Test("A leap draws it long, and it is gone half a second after the dot has stopped")
    func leap() {
        let leap = glide(0, 300), tail = lengths(leap)
        #expect(tail.first == 0 && tail.last! < 1)
        #expect((150...250).contains(tail.max()!))
        // It lies behind: the dot goes right, so it points left.
        #expect(LiveMarkerView.tail([leap]).allSatisfy { $0.dx <= 0 })
    }

    @Test("A crawl of half a degree a reading keeps it under the dot")
    func crawl() {
        #expect(lengths(glide(0, 6), glide(6, 12, at: 1)).max()! < 5.5)
    }

    @Test("On a long climb it goes from one reading to the next without a break")
    func climb() {
        let first = lengths(glide(-60, 0, at: -1), glide(0, 60)), second = lengths(glide(0, 60), glide(60, 120, at: 1))
        // The same instant, at the end of one reading and at the start of the next.
        #expect(abs(first[30] - second[0]) < 0.01)
        #expect(second[0] > 5.5)
    }

    @Test("Readings that come faster than it fades do not cut it short")
    func hurried() {
        // A leap, and then five readings a second that barely differ from it.
        var glides = [glide(0, 300)]
        for reading in 1...4 {
            let start = Double(reading) / 5, before = LiveMarkerView.tail(glides)
            glides.append(glide(glides.last!.place(at: start).x, 300 + Double(reading), at: start))
            // The same instant again: a fifth of a second is six of its steps.
            #expect(abs(LiveMarkerView.tail(glides)[0].dx - before[6].dx) < 0.01, "reading \(reading)")
        }
    }

    @Test("Its label stays in the plot, off the dot, and does not hop by the right edge")
    func label() {
        let plot = CGRect(x: 0, y: 0, width: 600, height: 360)
        for y in stride(from: 0.0, through: 360, by: 5) {
            var last: CGPoint?
            for x in stride(from: 0.0, through: 600, by: 5) {
                let at = CurveEditor.label(by: CGPoint(x: x, y: y), in: plot)
                let pill = CGRect(x: at.x - 43, y: at.y - 11, width: 86, height: 22)
                #expect(plot.contains(pill) && !pill.contains(CGPoint(x: x, y: y)), "\(x), \(y)")
                if let last { #expect(abs(at.y - last.y) <= 5) }
                last = at
            }
        }
    }

    @Test("Told the same place again it neither sets off anew nor loses its tail")
    func again() {
        let view = LiveMarkerView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        func show(_ x: Double) { view.show(dot: CGPoint(x: x, y: 100), label: .zero, reading: "", dimmed: false, duration: 0.8) }
        func tail() -> CAAnimation? { view.layer!.sublayers![0].sublayers![0].animation(forKey: "transform") }
        view.layoutSubtreeIfNeeded()
        show(20)
        #expect(tail() == nil)
        show(300)
        let run = tail()
        #expect((run == nil) == NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        show(300)
        #expect(tail() === run)
    }

    @Test("Its pictures are drawn once, not with every reading nor every visit to the curve")
    func pictures() {
        func pictures(_ view: LiveMarkerView) -> [CGImage] {
            view.layer!.sublayers![0].sublayers!.compactMap(\.contents).map { $0 as! CGImage }
        }
        let view = LiveMarkerView(), another = LiveMarkerView()
        view.show(dot: .zero, label: .zero, reading: "60° · 1000", dimmed: false, duration: 0.8)
        let first = pictures(view)
        view.show(dot: CGPoint(x: 300, y: 100), label: .zero, reading: "80° · 4000", dimmed: false, duration: 0.8)
        another.show(dot: .zero, label: .zero, reading: "60° · 1000", dimmed: false, duration: 0.8)
        #expect(first.count == 2)
        #expect(zip(first, pictures(view)).allSatisfy { $0 === $1 } && zip(first, pictures(another)).allSatisfy { $0 === $1 })
    }

    @Test("The bead stays large on a leap straight back, though the tail folds under it")
    func back() {
        let there = glide(0, 200), back = glide(200, 0, at: 1)
        let run = LiveMarkerView.run([there, back]), tail = lengths(there, back)
        #expect(run.count == tail.count)
        #expect(tail[1...15].min()! < 30 && run[1...15].min()! > 30)
        // On a leap one way it is the tail's own length.
        #expect(zip(LiveMarkerView.run([there]), lengths(there)).allSatisfy { abs($0 - $1) < 0.01 })
    }

    @Test("The dot is a bead of glass at rest too, and only a leap makes it larger")
    func bead() {
        let view = LiveMarkerView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        view.layoutSubtreeIfNeeded()
        let glow = view.layer!.sublayers![0].sublayers![1], bead = view.layer!.sublayers![0].sublayers![2]
        func sizes(_ x: Double, dimmed: Bool = false) -> [Double]? {
            view.show(dot: CGPoint(x: x, y: 100), label: .zero, reading: "", dimmed: dimmed, duration: 0.8)
            return (bead.animation(forKey: "transform.scale") as? CAKeyframeAnimation)?.values as? [Double]
        }
        #expect(sizes(20) == nil && sizes(24) == nil)
        #expect(bead.contents != nil && bead.opacity == 1 && abs(bead.frame.width * 18 / 24 - 12) < 0.01)
        // The glow fades while a point is set, and a small move meanwhile does not cut that short.
        #expect(sizes(24, dimmed: true) == nil && sizes(26, dimmed: true) == nil)
        #expect(glow.animation(forKey: "fade") != nil)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let leap = sizes(320)!
        #expect(abs(leap.max()! - 1) < 0.01 && abs(leap.last! - LiveMarkerView.atRest) < 0.01)
        #expect(glow.animation(forKey: "transform.scale") != nil)
    }

    @Test("The demo's dot stands on its curve", arguments: [1, 3])
    func demo(curves: Int) {
        let client = DaemonClient.demo(curves: curves)
        let fan = client.snapshot!.fans[0]
        #expect(client.config!.fans[0].curves[fan.drivingCurve!].curve.rpm(at: fan.drivingTemp!)!.rounded() == fan.actualRPM)
    }
}
