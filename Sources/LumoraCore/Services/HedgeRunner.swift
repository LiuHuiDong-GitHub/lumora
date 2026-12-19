import Foundation

/// 一路请求的「唤醒信号」：可以被主路失败立刻触发，也可以被超时触发。
public final class Signal: @unchecked Sendable {
    private let lock = NSLock()
    private var fired = false
    private var waiter: CheckedContinuation<Void, Never>?

    public func fire() {
        lock.lock()
        if fired { lock.unlock(); return }
        fired = true
        let pending = waiter
        waiter = nil
        lock.unlock()
        pending?.resume()
    }

    public var isFired: Bool {
        lock.lock(); defer { lock.unlock() }
        return fired
    }

    public func wait() async {
        await withCheckedContinuation { continuation in
            lock.lock()
            if fired {
                lock.unlock()
                continuation.resume()
                return
            }
            waiter = continuation
            lock.unlock()
        }
    }
}

/// 双路请求的调度器。
///
/// 触发备胎的条件有**两个**，先到先算：
/// 1. **主路失败**（例如网关 503 / 账号池耗尽，毫秒级返回）→ 立刻换备胎；
/// 2. **主路太慢**（`hedgeDelay` 内一个 token 都没吐出来）→ 并行拉起备胎竞速。
///
/// 只有「谁先产出第一个内容」的那一路能写 UI（由 `HedgeGate` 仲裁），
/// 另一路静默丢弃。
///
/// 特别注意：早期实现只在「超时」时启动备胎，于是主路**快速失败**时
/// 备胎还没睡醒就被取消 —— 主模型账号池一挂，整条问答就直接不可用了。
public enum HedgeRunner {

    /// 跑双路，返回胜出的路号；两路都没产出内容则返回 nil。
    /// - Parameter attempts: 每一路的具体执行，返回「是否产出了内容」。
    ///   闭包内部用同一个 `gate` 抢占写权限。
    public static func run(attempts: [(HedgeGate) async -> Bool],
                           hedgeDelay: Duration = .milliseconds(2000)) async -> Int? {
        guard !attempts.isEmpty else { return nil }
        let gate = HedgeGate()

        // 单路：没有竞速可言，直接跑。
        guard attempts.count > 1 else {
            return await attempts[0](gate) ? 0 : nil
        }

        let primaryFailed = Signal()

        // 备胎：等「主路失败」或「超时」，先到先启动。
        //
        // 这里刻意用**短步长轮询**而不是 TaskGroup + continuation：
        // continuation 是不可取消的，放进 TaskGroup 会让 group 作用域永远退不出来，
        // 结果就是主路慢慢赢了竞速、备胎压根没机会起跑。轮询每 20ms 读一次锁，
        // 开销可忽略，但保证随时能被取消、也绝不会卡住调用方。
        let backupTask = Task { () -> Int? in
            let step = Duration.milliseconds(20)
            var waited = Duration.zero
            while waited < hedgeDelay {
                if Task.isCancelled { return nil }
                if primaryFailed.isFired {
                    let ok = await attempts[1](gate)
                    return ok ? 1 : nil   // 主路失败 → 立刻接管
                }
                if gate.decided { return nil }                 // 主路已在出字 → 不必起备胎
                try? await Task.sleep(for: step)
                waited += step
            }
            if Task.isCancelled { return nil }
            // 超时触发：主路仍未出字，并行拉起来竞速（谁先出字谁赢）。
            if gate.decided { return nil }
            return await attempts[1](gate) ? 1 : nil
        }

        let primaryOK = await attempts[0](gate)
        if primaryOK {
            primaryFailed.fire()
            backupTask.cancel()
            return 0
        }

        // 主路失败：立刻唤醒备胎，不再干等满 hedgeDelay。
        primaryFailed.fire()
        let w = await backupTask.value
        if let winner = w { return winner }
        return nil
    }
}
