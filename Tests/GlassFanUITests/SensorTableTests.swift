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

    @Test("another Mac's sensors take no room on the chart, and stay in the list")
    func absentSensors() throws {
        let ticked = ["TCMz", "NOPE", "Tg05", "Th02", "NOP2", "Ts0P"]
        let present: Set = ["TCMz", "Tg05", "Th02", "Ts0P", "Tp02", "Tp06", "Tp0E"]
        let five = try #require(ChartSlots.toggling("Tp02", in: ticked, present: present))
        #expect(five == ticked + ["Tp02"])
        let six = try #require(ChartSlots.toggling("Tp06", in: five, present: present))
        #expect(ChartSlots.toggling("Tp0E", in: six, present: present) == nil)
        #expect(ChartSlots.toggling("TCMz", in: six, present: present) == Array(six.dropFirst()))
    }

    @Test("a temperature is warm from 70 degrees and critical from 85")
    func warmth() {
        #expect([69.9, 70, 84.9, 85, 97].map { Palette.warmth($0, cool: Palette.calm) }
            == [Palette.calm, Palette.heat, Palette.heat, Palette.critical, Palette.critical])
    }
}
