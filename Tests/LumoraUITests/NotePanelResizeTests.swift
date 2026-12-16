import XCTest
import SwiftUI
import AppKit
@testable import LumoraUI
@testable import LumoraCore

/// 四个角都能拉伸笔记面板：用真实 NSWindow + NSEvent 拖拽每个角，断言尺寸真的变了。
@MainActor
final class NotePanelResizeTests: XCTestCase {

    /// Holds the panel frame so the test can read it after synthetic drags.
    final class FrameBox: ObservableObject {
        @Published var frame = NotePanelFrame(x: 150, y: 120, width: 420, height: 320)
    }

    /// Mimics the real panel: the content is *not* hit-testable in the gutters, so
    /// the drag surface behind it receives the events.
    private struct TestPanel: View {
        @ObservedObject var box: FrameBox
        let bounds: CGSize
        var body: some View {
            // 与真实面板一致：先把交互挂在“面板本身”的尺寸上，再整体定位。
            Color.orange.opacity(0.25)
                .allowsHitTesting(false)
                .frame(width: box.frame.width, height: box.frame.height)
                .notePanelInteraction(frame: $box.frame, bounds: bounds, onCommit: { _ in })
                .position(x: box.frame.rect.midX, y: box.frame.rect.midY)
        }
    }

    private let bounds = CGSize(width: 900, height: 700)
    private var window: NSWindow!
    private var host: NSHostingView<TestPanel>!

    override func setUp() async throws {
        let box = FrameBox()
        host = NSHostingView(rootView: TestPanel(box: box, bounds: bounds))
        host.frame = CGRect(origin: .zero, size: bounds)
        window = NSWindow(contentRect: host.frame, styleMask: [.borderless],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        pump()
    }

    override func tearDown() async throws {
        window.orderOut(nil)
        window = nil
        host = nil
    }

    private func pump(_ seconds: Double = 0.05) {
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func mount(_ box: FrameBox) {
        host.rootView = TestPanel(box: box, bounds: bounds)
        pump(0.08)
    }

    /// NSEvent locations are window coordinates with a bottom-left origin.
    private func drag(fromView point: CGPoint, by delta: CGSize) {
        func windowPoint(_ p: CGPoint) -> CGPoint {
            CGPoint(x: p.x, y: bounds.height - p.y)
        }
        func post(_ type: NSEvent.EventType, _ p: CGPoint) {
            guard let e = NSEvent.mouseEvent(
                with: type, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 1) else { return }
            window.sendEvent(e)
            pump(0.02)
        }
        post(.leftMouseDown, windowPoint(point))
        for step in 1...5 {
            let t = CGFloat(step) / 5
            post(.leftMouseDragged,
                 windowPoint(CGPoint(x: point.x + delta.width * t, y: point.y + delta.height * t)))
        }
        post(.leftMouseUp, windowPoint(CGPoint(x: point.x + delta.width, y: point.y + delta.height)))
        pump()
    }

    func testEveryCornerResizes() {
        // 面板 frame: x 150..570, y 120..440。向外拖任意一个角都会让它变大，
        // 对角保持不动：左上(右/底边不动)、右上(左/底)、左下(右/顶)、右下(左/顶)。
        let cases: [(String, CGPoint, CGSize, Bool, Bool, Bool, Bool)] = [
            // name, 抓取点, 拖动向量, 左边缘动?, 顶边动?
            ("左上", CGPoint(x: 153, y: 123), CGSize(width: -60, height: -40), true, true, true, true),
            ("右上", CGPoint(x: 567, y: 123), CGSize(width: 60, height: -40), false, true, true, false),
            ("左下", CGPoint(x: 153, y: 437), CGSize(width: -60, height: 40), true, false, false, true),
            ("右下", CGPoint(x: 567, y: 437), CGSize(width: 60, height: 40), false, false, false, false)
        ]
        for (name, point, delta, movesLeft, movesTop, _, _) in cases {
            let box = FrameBox()
            mount(box)
            let before = box.frame
            drag(fromView: point, by: delta)
            let after = box.frame

            XCTAssertGreaterThan(after.width, before.width + 8,
                                 "\(name)角横向拉伸失效（\(before.width) → \(after.width)）")
            XCTAssertGreaterThan(after.height, before.height + 8,
                                 "\(name)角纵向拉伸失效（\(before.height) → \(after.height)）")

            if movesLeft {
                XCTAssertEqual(after.x + after.width, before.x + before.width, accuracy: 8,
                               "\(name)角：右边缘应保持不动")
            } else {
                XCTAssertEqual(after.x, before.x, accuracy: 8, "\(name)角：左边缘应保持不动")
            }
            if movesTop {
                XCTAssertEqual(after.y + after.height, before.y + before.height, accuracy: 8,
                               "\(name)角：底边应保持不动")
            } else {
                XCTAssertEqual(after.y, before.y, accuracy: 8, "\(name)角：顶边应保持不动")
            }
        }
    }

    func testDraggingTheBodyStillMovesThePanel() {
        let box = FrameBox()
        mount(box)
        let before = box.frame
        drag(fromView: CGPoint(x: 360, y: 300), by: CGSize(width: 40, height: 30))
        let after = box.frame

        XCTAssertEqual(after.width, before.width, accuracy: 1, "拖拽不应改变尺寸")
        XCTAssertEqual(after.height, before.height, accuracy: 1, "拖拽不应改变尺寸")
        XCTAssertNotEqual(after.x, before.x, "拖拽应移动面板")
    }
}
