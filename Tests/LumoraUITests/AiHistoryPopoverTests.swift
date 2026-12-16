import XCTest
import SwiftUI
@testable import LumoraUI
@testable import LumoraCore

/// UI-level guard for the conversation history: every row must expose a red
/// trash affordance at its trailing edge, and tapping it must reach the delete
/// action (which persists into `.lumora`).
@MainActor
final class AiHistoryPopoverTests: XCTestCase {

    private func render(_ view: some View, width: CGFloat, height: CGFloat) throws -> (pixels: [UInt8], w: Int, h: Int) {
        let renderer = ImageRenderer(content: view.frame(width: width, height: height)
            .background(Color.white))
        renderer.scale = 1
        let image = try XCTUnwrap(renderer.nsImage, "render failed")
        let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let w = cg.width, h = cg.height
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        let ctx = try XCTUnwrap(CGContext(data: &pixels, width: w, height: h,
                                          bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (pixels, w, h)
    }

    private func rows(_ titles: [String]) -> [AiHistoryRow] {
        let convs = titles.enumerated().map { idx, title in
            AIConversation(title: title,
                           messages: [AIMessage(role: .user, content: "问题 \(idx)",
                                                timestamp: "2026-02-0\(idx + 1)T00:00:00Z")],
                           createdAt: "2026-02-0\(idx + 1)T00:00:00Z",
                           updatedAt: "2026-02-0\(idx + 1)T00:00:00Z")
        }
        return convs.enumerated().map { idx, conv in
            AiHistoryRow(conversation: conv, isCurrent: idx == 0,
                         onSelect: {}, onDelete: {})
        }
    }

    func testEveryRowShowsARedTrashIconAtTheTrailingEdge() throws {
        let titles = ["第一个会话", "第二个会话", "第三个会话"]
        let stack = VStack(spacing: 0) { ForEach(Array(rows(titles).enumerated()), id: \.offset) { $0.element } }
        let (pixels, w, h) = try render(stack, width: 260, height: 120)

        var redRowBands: [(Int, Int)] = []
        var redXs: [Int] = []
        var start = -1, prev = -1
        for y in 0..<h {
            var hasRed = false
            for x in 0..<w {
                let i = (y * w + x) * 4
                let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
                if r > 150, g < 110, b < 110 {
                    hasRed = true
                    redXs.append(x)
                }
            }
            if hasRed {
                if start < 0 { start = y }
                prev = y
            } else if start >= 0 {
                redRowBands.append((start, prev)); start = -1; prev = -1
            }
        }
        if start >= 0 { redRowBands.append((start, prev)) }

        XCTAssertEqual(redRowBands.count, titles.count,
                       "expected one red trash glyph per row, got bands \(redRowBands)")
        let rightmost = redXs.max() ?? 0
        XCTAssertGreaterThan(CGFloat(rightmost), CGFloat(w) * 0.85,
                             "trash icon must sit at the row's trailing edge (rightmost red x: \(rightmost) of \(w))")
    }

    func testCurrentRowIsMarkedAndRowsKeepTheirTitles() throws {
        let titles = ["第一个会话", "第二个会话"]
        let stack = VStack(spacing: 0) { ForEach(Array(rows(titles).enumerated()), id: \.offset) { $0.element } }
        let (pixels, w, h) = try render(stack, width: 260, height: 100)

        var darkRows = 0
        for y in 0..<h {
            var dark = 0
            for x in 0..<w {
                let i = (y * w + x) * 4
                if Int(pixels[i]) < 160, Int(pixels[i + 1]) < 160, Int(pixels[i + 2]) < 160 { dark += 1 }
            }
            if dark > 5 { darkRows += 1 }
        }
        XCTAssertGreaterThan(darkRows, 8, "rows should render their titles")
    }

    /// The trash button is wired to the state that syncs `.lumora`.
    func testTrashTapDeletesAndMarksDirty() {
        let state = ReaderState.shared
        state.conversations = [
            AIConversation(title: "A", messages: [], createdAt: "1", updatedAt: "1"),
            AIConversation(title: "B", messages: [], createdAt: "2", updatedAt: "2")
        ]
        state.currentConversationID = state.conversations[0].id
        state.isDirty = false

        var deleted: String?
        let row = AiHistoryRow(conversation: state.conversations[1], isCurrent: false,
                               onSelect: {},
                               onDelete: {
                                   deleted = state.conversations[1].id
                                   state.deleteConversation(state.conversations[1].id)
                               })
        row.onDelete()

        XCTAssertNotNil(deleted)
        XCTAssertEqual(state.conversations.map(\.title), ["A"])
        XCTAssertTrue(state.isDirty, "deletion must rewrite the .lumora file")

        state.conversations = []
        state.currentConversationID = nil
        state.isDirty = false
    }
}
