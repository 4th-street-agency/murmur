#if os(macOS)
import AppKit
import Testing

@testable import MarkdownKit

/// What a link actually looks like once a text view has drawn it.
///
/// Every test beside this one reads the text storage, and the storage is not what is on
/// screen: a text view paints `.link` ranges from its own `linkTextAttributes` on top of
/// it. A finished to-do came out with its link in bright blue while the storage said grey,
/// and no attribute test could see it. These count pixels instead.
@MainActor
@Suite struct LinkPaintingTests {
    private func drawn(_ text: String, prepared: Bool) -> (NSBitmapImageRep, NSTextView)? {
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: 90))
        view.isRichText = false
        view.textContainerInset = NSSize(width: 4, height: 4)
        view.textContainer?.lineFragmentPadding = 0
        view.appearance = NSAppearance(named: .aqua)
        if prepared { MarkdownStyler.takeOverLinkPainting(of: view) }
        view.string = text
        MarkdownStyler.apply(to: view.textStorage!, baseFont: .systemFont(ofSize: 14))
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: rep)
        return (rep, view)
    }

    /// How much of a stretch of text is painted in something clearly blue.
    ///
    /// Counted rather than sampled at a point, because a glyph is mostly the paper around
    /// it and antialiasing makes any single pixel a coin toss.
    private func bluePixels(over words: String, _ rep: NSBitmapImageRep, _ view: NSTextView) -> Int {
        let range = (view.string as NSString).range(of: words)
        let glyphs = view.layoutManager!.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var box = view.layoutManager!.boundingRect(forGlyphRange: glyphs, in: view.textContainer!)
        box.origin.x += view.textContainerOrigin.x
        box.origin.y += view.textContainerOrigin.y
        let scale = CGFloat(rep.pixelsWide) / view.bounds.width

        var blue = 0
        for x in stride(from: box.minX, to: box.maxX, by: 1 / scale) {
            for y in stride(from: box.minY, to: box.maxY, by: 1 / scale) {
                let pixel = rep.colorAt(x: Int(x * scale), y: Int(y * scale))
                guard let colour = pixel?.usingColorSpace(.deviceRGB) else { continue }
                if colour.blueComponent - colour.redComponent > 0.25 { blue += 1 }
            }
        }
        return blue
    }

    private let note = "- [ ] open https://live.example.com now\n- [x] read https://done.example.com now"

    @Test func aLiveLinkIsDrawnInLinkBlue() throws {
        let (rep, view) = try #require(drawn(note, prepared: true))
        #expect(bluePixels(over: "https://live.example.com", rep, view) > 50)
    }

    /// The defect this suite exists for. The storage says grey and struck through here,
    /// and before `takeOverLinkPainting` the view drew it blue regardless.
    @Test func aFinishedToDosLinkIsNotDrawnInLinkBlue() throws {
        let (rep, view) = try #require(drawn(note, prepared: true))
        #expect(bluePixels(over: "https://done.example.com", rep, view) == 0)
    }

    /// And the proof that the call is what does it: without it, the same note draws the
    /// finished line's link blue again.
    @Test func withoutTheCallTheViewPaintsOverTheFinishedLook() throws {
        let (rep, view) = try #require(drawn(note, prepared: false))
        #expect(bluePixels(over: "https://done.example.com", rep, view) > 50)
    }
}
#endif
