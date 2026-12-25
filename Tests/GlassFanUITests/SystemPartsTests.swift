import AppKit
import Testing
@testable import GlassFanUI

/// The parts of the system that GlassFan uses without being offered them. Where one is gone the
/// app does without it, and the test is skipped: the log of a run says which macOS has what.
@Suite("The system's own parts")
@MainActor
struct SystemPartsTests {
    @Test("The glass fills its view, bends along its outline and blurs as Frost says",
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

        LensGlassView(backdrop).set(["inputBlurRadius": LensGlassView.blur(1), "noSuchInput": 1])
        #expect(backdrop.value(forKeyPath: "filters.glassBackground.noSuchInput") == nil)
        #expect(backdrop.value(forKeyPath: "filters.glassBackground.inputBlurRadius") as? Double == LensGlassView.blur(1))
    }

    @Test("A card's glass keeps to the card's corners and lets every press through",
          .enabled { await LensGlassView.isAvailable })
    func cardGlass() {
        let backdrop = LensGlassView.backdrop(ofCard: true)
        let view = LensGlassView(backdrop, corner: Metrics.radius)
        view.frame = NSRect(x: 0, y: 0, width: 300, height: 200)
        view.layoutSubtreeIfNeeded()
        #expect(backdrop.sublayers?.first?.sublayers?.first?.cornerRadius == Metrics.radius)
        // Its own corner would cost the backdrop its blur.
        #expect(backdrop.cornerRadius == 0)
        #expect(view.hitTest(NSPoint(x: 150, y: 100)) == nil)
        // A low card bends less, or it would show the black past its far edge.
        #expect(backdrop.value(forKeyPath: "filters.glassBackground.inputInnerRefractionAmount") as? Double == -80)
        view.frame.size.height = 40
        view.layoutSubtreeIfNeeded()
        #expect(backdrop.value(forKeyPath: "filters.glassBackground.inputInnerRefractionAmount") as? Double == -40)
    }

    /// Over a white page. What the filter makes of a grey is fitted to pictures of the window; where
    /// it has no limits for light, they read as nil and count as none.
    @Test("White text stands out on the cards of dark glass", .enabled { await LensGlassView.isAvailable },
          arguments: GlassKind.allCases.filter { !GlassStyle.isLight(tint: $0.tint) })
    func cardsAreReadable(kind: GlassKind) throws {
        let backdrop = LensGlassView.backdrop(ofCard: true)
        LensGlassView(backdrop).set(LensBackdrop.card(light: false).inputs)
        let input = { (name: String) in backdrop.value(forKeyPath: "filters.glassBackground.inputFaceColorMatrix\(name)") as? Double }
        let white = try #require(input("White")), limit = max(input("MaxLuma") ?? 1, input("MaxLumaSDR") ?? 1)
        let frosted = 1 + (GlassStyle.materialLevel - 1) * GlassStyle.frostOpacity(kind.frost)
        let window = frosted * (1 - GlassStyle.toneOpacity(kind.tint))
        let glass = min(white * window * (1 - (1 - limit) * window), 1)
        let card = glass + (1 - glass) * 0.085
        #expect(1.05 / (pow((card + 0.055) / 1.055, 2.4) + 0.05) > 3.8)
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
