import XCTest
@testable import LumoraCore

/// 双路调度（HedgeRunner）与错误文案的回归测试。
///
/// 这里锁死一个真实事故：早期实现只在「主路超时」时启动备胎，
/// 于是主模型账号池返回 503（毫秒级失败）时，备胎还在睡 2 秒就被取消，
/// 整条问答直接不可用——尽管备用模型本身是好的。
final class HedgeRunnerTests: XCTestCase {

    // MARK: 关键回归：主路快速失败 → 备胎立刻接管

    func testBackupTakesOverWhenPrimaryFailsFast() async {
        var backupRan = false
        let winner = await HedgeRunner.run(attempts: [
            { _ in false },                                   // 主路毫秒级失败（503）
            { gate in
                backupRan = true
                return gate.tryClaim(1)                       // 备胎正常出字
            }
        ], hedgeDelay: .seconds(5))

        XCTAssertEqual(winner, 1, "主路失败必须交给备胎")
        XCTAssertTrue(backupRan, "备胎必须真的跑起来")
    }

    func testFastFailureDoesNotWaitForHedgeDelay() async {
        let started = Date()
        let winner = await HedgeRunner.run(attempts: [
            { _ in false },
            { gate in gate.tryClaim(1) }
        ], hedgeDelay: .seconds(5))
        let elapsed = Date().timeIntervalSince(started)

        XCTAssertEqual(winner, 1)
        XCTAssertLessThan(elapsed, 1.0,
                          "主路失败应当立刻换路，不能干等满 hedgeDelay（那正是之前的 bug）")
    }

    // MARK: 主路太慢 → 并行竞速，先出字者胜

    func testSlowPrimaryLosesRaceToBackup() async {
        let winner = await HedgeRunner.run(attempts: [
            { gate in
                try? await Task.sleep(for: .milliseconds(600))
                // 等它醒来时备胎早已抢占写权限，claim 会失败。
                return gate.tryClaim(0)
            },
            { gate in gate.tryClaim(1) }
        ], hedgeDelay: .milliseconds(80))

        XCTAssertEqual(winner, 1, "备胎先出字就该赢")
    }

    // MARK: 主路正常 → 不起备胎

    func testBackupIsNotStartedWhenPrimarySucceeds() async {
        let winner = await HedgeRunner.run(attempts: [
            { gate in gate.tryClaim(0) },
            { _ in
                XCTFail("主路成功后不该再启动备胎")
                return false
            }
        ], hedgeDelay: .milliseconds(120))

        XCTAssertEqual(winner, 0)
    }

    // MARK: 两路都失败

    func testReturnsNilWhenBothRoutesFail() async {
        let winner = await HedgeRunner.run(attempts: [
            { _ in false },
            { _ in false }
        ], hedgeDelay: .milliseconds(80))
        XCTAssertNil(winner, "两路都失败时要让调用方抛出真实错误")
    }

    // MARK: 只有一路

    func testSingleRouteSucceedsWithoutHedging() async {
        let ok = await HedgeRunner.run(attempts: [{ gate in gate.tryClaim(0) }])
        XCTAssertEqual(ok, 0)
    }

    func testSingleRouteFailureReturnsNil() async {
        let failed = await HedgeRunner.run(attempts: [{ _ in false }])
        XCTAssertNil(failed)
    }

    // MARK: 写权限仲裁

    func testOnlyWinnerMayWrite() {
        let gate = HedgeGate()
        XCTAssertTrue(gate.tryClaim(0))
        XCTAssertFalse(gate.tryClaim(1), "后到的一路必须被拦下")
        XCTAssertTrue(gate.tryClaim(0), "胜出者可以持续写")
    }

    // MARK: 信号

    func testSignalResumesWaiter() async {
        let signal = Signal()
        let waiter = Task { await signal.wait() }
        try? await Task.sleep(for: .milliseconds(30))
        signal.fire()
        _ = await waiter.value
        XCTAssertTrue(signal.isFired)
    }

    func testSignalIsIdempotent() async {
        let signal = Signal()
        signal.fire()
        signal.fire()          // 重复触发不应崩溃或死锁
        await signal.wait()    // 已触发时立刻返回
        XCTAssertTrue(signal.isFired)
    }

    // MARK: 错误文案

    func testFriendlyMessageExplainsProxyExhaustion() {
        let error = AIService.AIError.http(
            503,
            "{\"error\":{\"message\":\"All accounts are currently unavailable. Please try again later. (367599168)\",\"type\":\"proxy_unavailable\"}}")
        let text = AIService.friendlyMessage(for: error)
        XCTAssertTrue(text.contains("账号池"), "要解释清楚是上游账号池耗尽，而不是甩原始 JSON")
        XCTAssertTrue(text.contains("备用通道"))
        XCTAssertFalse(text.contains("proxy_unavailable"), "不要把机器码直接给用户看")
    }

    func testFriendlyMessageHandlesAuthAndRateLimit() {
        XCTAssertTrue(AIService.friendlyMessage(for: AIService.AIError.http(401, ""))
            .contains("API Key"))
        XCTAssertTrue(AIService.friendlyMessage(for: AIService.AIError.http(429, ""))
            .contains("限流"))
    }
}

/// 真实网络的冒烟测试：只在显式开启时跑，验证「主通道故障时仍能出字」。
final class LiveAISmokeTests: XCTestCase {

    func testLiveReplyProducesFirstTokenViaFailover() async throws {
        guard ProcessInfo.processInfo.environment["LUMORA_LIVE_AI"] == "1" else {
            throw XCTSkip("需要真实网络与额度，设置 LUMORA_LIVE_AI=1 才跑")
        }
        let stream = AIService.shared.streamReply(to: "用一个字回答：1+1 等于几？",
                                                  context: nil, ragSnippets: [])
        var got = ""
        let deadline = Date().addingTimeInterval(60)
        do {
            for try await delta in stream {
                got += delta
                if !got.isEmpty { break }          // 拿到首字就算链路通
                if Date() > deadline { break }
            }
        } catch {
            XCTFail("主通道故障时应自动切备用通道，不应抛错：\(error)")
        }
        XCTAssertFalse(got.isEmpty, "必须能在主通道 503 时由备用通道出字")
    }
}
