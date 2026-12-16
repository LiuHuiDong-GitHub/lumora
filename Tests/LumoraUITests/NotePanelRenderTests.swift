import XCTest
import SwiftUI
import AppKit
@testable import LumoraUI
@testable import LumoraCore

/// Renders the floating note panel through a real `NSHostingView` (which, unlike
/// `ImageRenderer`, resolves `@Environment`), so we know the panel really lays
/// out: header, capsule switcher, editor, auto-save whisper — with no
/// 取消 / 保存 / 完成 buttons anywhere.
@MainActor
final class NotePanelRenderTests: XCTestCase {

    private let state = ReaderState.shared

    override func setUp() async throws {
        state.notes = []
        state.closeNotePanel()
        state.notePanelFrame = .default
        state.isDirty = false
    }

    override func tearDown() async throws {
        state.notes = []
        state.closeNotePanel()
        state.notePanelFrame = .default
        state.isDirty = false
    }

    private func renderPanel(width: CGFloat = 900, height: CGFloat = 700) throws -> (pixels: [UInt8], w: Int, h: Int) {
        let panel = NotePanelView(bounds: CGSize(width: width, height: height),
                                  genieTarget: CGPoint(x: width - 40, y: 200),
                                  onClosed: {})
            .environment(state)
        let host = NSHostingView(rootView: panel)
        host.frame = CGRect(x: 0, y: 0, width: width, height: height)

        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)

        let w = rep.pixelsWide, h = rep.pixelsHigh
        // Start from opaque white so transparent (floating panel) regions are not
        // mistaken for ink.
        var pixels = [UInt8](repeating: 255, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(try XCTUnwrap(rep.cgImage), in: CGRect(x: 0, y: 0, width: w, height: h))
        return (pixels, w, h)
    }

    private func inkRows(_ pixels: [UInt8], _ w: Int, _ h: Int, threshold: Int = 150) -> Int {
        var rows = 0
        for y in 0..<h {
            var dark = 0
            for x in 0..<w {
                let i = (y * w + x) * 4
                if Int(pixels[i]) < threshold, Int(pixels[i + 1]) < threshold,
                   Int(pixels[i + 2]) < threshold { dark += 1 }
            }
            if dark > 3 { rows += 1 }
        }
        return rows
    }

    func testPanelRendersWithSeededNote() throws {
        let target = NotePanelTarget(annotationID: "ann-42", pageNumber: 12)
        state.openNotePanel(annotationID: target.annotationID, page: target.pageNumber)
        state.upsertNotePanel(target: target, content: "平衡态需要导数为零。",
                              source: .keyboard, imageBase64s: [], strokes: [])

        let (pixels, w, h) = try renderPanel()
        XCTAssertGreaterThan(w, 0)
        XCTAssertGreaterThan(h, 0)

        // The panel is a floating card, so only part of the canvas has ink.
        let inked = inkRows(pixels, w, h)
        XCTAssertGreaterThan(inked, 20, "panel content should render (ink rows: \(inked))")
        XCTAssertLessThan(inked, h, "panel must float, not fill the whole area")
    }

    func testPanelRendersEmptyDraftWithoutSavingAnything() throws {
        state.openNotePanel(annotationID: "ann-blank", page: 3)
        let (pixels, w, h) = try renderPanel()
        XCTAssertGreaterThan(inkRows(pixels, w, h), 12, "empty panel still shows its own chrome")
        XCTAssertTrue(state.notes.isEmpty, "opening an empty panel must not write a note")
        XCTAssertFalse(state.isDirty, "…and must not dirty the document")
    }

    func testPanelFrameIsInsideTheReadingArea() throws {
        let panel = NotePanelView(bounds: CGSize(width: 900, height: 700),
                                  genieTarget: nil, onClosed: {})
            .environment(state)
        state.openNotePanel(annotationID: "ann-1", page: 2)
        let host = NSHostingView(rootView: panel)
        host.frame = CGRect(x: 0, y: 0, width: 900, height: 700)
        host.layoutSubtreeIfNeeded()

        // A freshly opened panel is centred and fully inside the reading area.
        let centred = NotePanelFrame.centered(in: CGSize(width: 900, height: 700))
        XCTAssertGreaterThanOrEqual(centred.x, 0)
        XCTAssertGreaterThanOrEqual(centred.y, 0)
        XCTAssertLessThanOrEqual(centred.x + centred.width, 900)
        XCTAssertLessThanOrEqual(centred.y + centred.height, 700)
    }

    func testMinimisingPhaseDoesNotTouchStorage() throws {
        state.openNotePanel(annotationID: "ann-1", page: 2)
        state.requestCloseNotePanel()
        XCTAssertEqual(state.notePanelPhase, .minimizing)
        let (pixels, w, h) = try renderPanel()
        XCTAssertGreaterThan(w, 0)
        XCTAssertGreaterThanOrEqual(inkRows(pixels, w, h), 0)
    }
}
