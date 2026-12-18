import XCTest
@testable import LumoraUI

/// 滚动重绘节流的行为契约：高频请求压成每帧一次，但最后一次绝不丢。
@MainActor
final class DisplayTickCoalescerTests: XCTestCase {

    func testBurstCollapsesIntoSingleTickPerFrame() {
        var fires = 0
        let coalescer = DisplayTickCoalescer(minInterval: 0.016) { fires += 1 }

        // 一次惯性滚动大约就是这种密度：几百条 bounds 变化挨在一起。
        for _ in 0..<500 { coalescer.request() }

        let done = expectation(description: "等待节流窗口")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { done.fulfill() }
        wait(for: [done], timeout: 3)

        XCTAssertGreaterThan(fires, 0, "至少应该重绘一次")
        XCTAssertLessThan(fires, 40,
                          "500 次请求应被压到每帧一次，实际 \(fires) 次")
    }

    func testLastRequestIsNeverDropped() {
        var fires = 0
        let coalescer = DisplayTickCoalescer(minInterval: 0.016) { fires += 1 }

        coalescer.request()          // 滚动开始
        coalescer.request()          // 同一帧内的后续通知

        let done = expectation(description: "滚动停下后仍要对齐一次")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { done.fulfill() }
        wait(for: [done], timeout: 3)

        XCTAssertEqual(fires, 1, "同一帧内的多次请求只该执行一次，实际 \(fires)")
    }

    func testIdleRequestsEachFireOnce() {
        var fires = 0
        let coalescer = DisplayTickCoalescer(minInterval: 0) { fires += 1 }

        for _ in 0..<5 {
            coalescer.request()
            let spin = expectation(description: "间隔")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { spin.fulfill() }
            wait(for: [spin], timeout: 2)
        }
        XCTAssertEqual(fires, 5, "分散在不同帧的请求应各自执行")
    }

    func testFlushRunsImmediately() {
        var fires = 0
        let coalescer = DisplayTickCoalescer(minInterval: 1.0) { fires += 1 }

        coalescer.request()          // 被 1 秒窗口卡住
        XCTAssertEqual(fires, 0, "窗口期内不该立刻执行")
        coalescer.flush()            // 导航跳页后需要马上对齐
        XCTAssertEqual(fires, 1, "flush 应立刻执行一次")
    }
}
