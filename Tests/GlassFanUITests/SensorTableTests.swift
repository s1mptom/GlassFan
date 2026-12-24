import Testing
@testable import GlassFanUI

@Suite("Sensor table") @MainActor
struct SensorTableTests {
    @Test("the moves of a new order, made one after another, lead to it")
    func moves() {
        let old = (0..<40).map { "s\($0)" }
        for new in [old, old.reversed(), old.sorted(), Array(old[7...] + old[..<7])] {
            var rows = old
            let moves = SensorTable.moves(from: old, to: new)
            for move in moves { rows.insert(rows.remove(at: move.from), at: move.to) }
            #expect(rows == new)
        }
        #expect(SensorTable.moves(from: old, to: old).isEmpty)
    }

    @Test("a mark can be taken off a full chart, not added, and a caption has none")
    func marks() {
        #expect(SensorTable.Line(id: "a", name: "A", value: 40).canToggle)
        #expect(!SensorTable.Line(id: "a", name: "A", value: 40, chartFull: true).canToggle)
        #expect(SensorTable.Line(id: "a", name: "A", value: 40, tracked: true, chartFull: true).canToggle)
        #expect(!SensorTable.Line(id: "a", name: "A").canToggle)
    }
}
