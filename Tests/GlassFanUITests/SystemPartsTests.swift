import AppKit
import Testing
@testable import GlassFanUI

/// The parts of the system that GlassFan uses without being offered them. Where one is gone the
/// app does without it, and the test is skipped: the log of a run says which macOS has what.
@Suite("The system's own parts")
@MainActor
struct SystemPartsTests {
    @Test("Black glass fills its view, bends along its outline and blurs as Frost says",
          .enabled { await LensGlassView.isAvailable })
    func lensGlass() throws {
        let backdrop = LensGlassView.backdrop(), rim = LensGlassView.rim()
        for content in [backdrop, rim] {
            let view = LensGlassView(content)
            view.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
            view.layoutSubtreeIfNeeded()
            #expect(content.frame == view.bounds)
            #expect(content.sublayers?.first?.frame == view.bounds)
        }
        let outline = try #require(backdrop.sublayers?.first)
        #expect(backdrop.value(forKeyPath: "filters.glassBackground.inputSourceSublayerName") as? String == outline.name)
        #expect(outline.value(forKey: "effect") != nil)
        #expect(rim.value(forKey: "effect") != nil)

        LensGlassView(backdrop).set(frost: 1)
        #expect(backdrop.value(forKeyPath: "filters.glassBackground.inputBlurRadius") as? Double == LensGlassView.blur(1))
    }

    /// It went round for ever once: told that the glow was off, it turned it on, and with no caret
    /// to light was told the same again.
    @Test("Lighting the caret of a text view that has none does nothing",
          .enabled(if: LitCaret.isAvailable))
    func litCaret() {
        let editor = NSTextView()
        var keeper = LitCaret(editor)
        #expect(keeper != nil)
        editor.setValue(false, forKey: "showIntelligenceMode")
        keeper = nil
        #expect(editor.value(forKey: "showIntelligenceMode") as? Bool == false)
    }
}
