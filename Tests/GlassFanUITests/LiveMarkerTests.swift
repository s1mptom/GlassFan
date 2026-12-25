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
        #expect(lengths(glide(0, 6), glide(6, 12, at: 1)).max()! < LiveMarkerView.atRest / 2)
    }

    @Test("On a long climb it goes from one reading to the next without a break")
    func climb() {
        let first = lengths(glide(-60, 0, at: -1), glide(0, 60)), second = lengths(glide(0, 60), glide(60, 120, at: 1))
        // The same instant, at the end of one reading and at the start of the next.
        #expect(abs(first[30] - second[0]) < 0.01)
        #expect(second[0] > LiveMarkerView.atRest / 2)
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

    @Test("The faster the dot goes the larger it is, and it is small again as soon as it stops")
    func swells() {
        let sizes = LiveMarkerView.speeds([glide(0, 300)]).map(LiveMarkerView.size)
        let largest = sizes.indices.max { sizes[$0] < sizes[$1] }!
        // Largest in the middle of the glide, where it is fastest: 0.4 s, or the twelfth step.
        #expect((12...14).contains(largest) && (15...16).contains(sizes[largest]))
        #expect(zip(sizes[...largest], sizes[1...largest]).allSatisfy { $0 <= $1 })
        #expect(zip(sizes[largest...], sizes[(largest + 1)...]).allSatisfy { $0 >= $1 })
        // 0.8 s of glide, and the tenth of a second the speed is taken over.
        #expect(sizes[0] == LiveMarkerView.atRest && sizes[28...].allSatisfy { abs($0 - LiveMarkerView.atRest) < 0.01 })
        #expect(sizes.count == LiveMarkerView.tail([glide(0, 300)]).count)
    }

    @Test("A reading that lands in mid-glide does not make the dot jump in size")
    func interrupted() {
        let leap = glide(0, 300), next = glide(leap.place(at: 0.4).x, 310, at: 0.4)
        let before = LiveMarkerView.speeds([leap])[12], after = LiveMarkerView.speeds([leap, next])[0]
        #expect(abs(LiveMarkerView.size(at: before) - LiveMarkerView.size(at: after)) < 0.1)
    }

    @Test("The dot is a bead of glass at rest too, and a nudge leaves it as it is")
    func bead() {
        let view = LiveMarkerView()
        view.frame = CGRect(x: 0, y: 0, width: 400, height: 300)
        view.layoutSubtreeIfNeeded()
        let glow = view.layer!.sublayers![0].sublayers![1], bead = view.layer!.sublayers![0].sublayers![2]
        func sizes(_ x: Double, dimmed: Bool = false) -> [CGFloat]? {
            view.show(dot: CGPoint(x: x, y: 100), label: .zero, reading: "", dimmed: dimmed, duration: 0.8)
            return (bead.animation(forKey: "transform.scale") as? CAKeyframeAnimation)?.values as? [CGFloat]
        }
        #expect(sizes(20) == nil && sizes(20.2) == nil)
        #expect(bead.contents != nil && bead.opacity == 1 && abs(bead.frame.width * 18 / 24 - LiveMarkerView.atRest) < 0.01)
        // The glow fades while a point is set, and a small move meanwhile does not cut that short.
        #expect(sizes(20.2, dimmed: true) == nil && sizes(20.4, dimmed: true) == nil)
        #expect(glow.animation(forKey: "fade") != nil)
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let leap = sizes(320)!
        #expect(leap.max()! * 18 > 15 && abs(leap.last! * 18 - LiveMarkerView.atRest) < 0.01)
        #expect(glow.animation(forKey: "transform.scale") != nil)
        // A move too short for a tail swells it a little all the same, and it goes back gradually.
        let short = sizes(324)!
        #expect(short.max()! * 18 > LiveMarkerView.atRest + 0.2 && abs(short.last! * 18 - LiveMarkerView.atRest) < 0.01)
    }

    @Test("The demo's dot stands on its curve", arguments: [1, 3])
    func demo(curves: Int) {
        let client = DaemonClient.demo(curves: curves)
        let fan = client.snapshot!.fans[0]
        #expect(client.config!.fans[0].curves[fan.drivingCurve!].curve.rpm(at: fan.drivingTemp!)!.rounded() == fan.actualRPM)
    }
}
