import Foundation
import QuartzCore
#if canImport(AppKit)
import AppKit
#endif

/// 把「滚动/缩放发生的每一次通知」合并成「每帧最多一次重绘」。
///
/// 背景：`PDFView` 的 `boundsDidChange` / `scaleChanged` 是随滚动像素连续发出的，
/// 一次惯性滚动能发出几百条。原先每条都直接 `reader.bumpDisplay()`，于是 SwiftUI
/// 整棵「观察 displayTick 的视图树」跟着重建几百次——笔迹层要把可见页的所有路径
/// 重新构一遍，几百 MB 扫描书翻页时会明显掉帧。
///
/// 这里只做一件事：同一个刷新周期内的多次请求压成一次，且保证最后一次一定会
/// 执行（否则滚动结束时画面会停在半路）。
public final class DisplayTickCoalescer {

    private let lock = NSLock()
    private var pending = false
    private var scheduled = false
    private var lastFire: CFTimeInterval = 0
    private let minInterval: CFTimeInterval
    private let fire: () -> Void

    /// - Parameter minInterval: 两次重绘的最小间隔，默认按屏幕刷新率算
    ///   （120Hz 屏就是 1/120 秒，60Hz 屏就是 1/60 秒）。
    public init(minInterval: CFTimeInterval? = nil, fire: @escaping () -> Void) {
        self.minInterval = minInterval ?? Self.screenInterval
        self.fire = fire
    }

    private static var screenInterval: CFTimeInterval {
        #if canImport(AppKit)
        let fps = Double(NSScreen.main?.maximumFramesPerSecond ?? 60)
        return 1.0 / max(fps, 60)
        #else
        return 1.0 / 60.0
        #endif
    }

    /// 请求一次重绘。高频调用是安全的：同一帧内只会真正执行一次。
    public func request() {
        lock.lock()
        pending = true
        let alreadyScheduled = scheduled
        if !alreadyScheduled { scheduled = true }
        let wait = max(0, minInterval - (CACurrentMediaTime() - lastFire))
        lock.unlock()

        guard !alreadyScheduled else { return }

        let deadline = DispatchTime.now() + wait
        DispatchQueue.main.asyncAfter(deadline: deadline) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let shouldFire = self.pending
            self.pending = false
            self.scheduled = false
            if shouldFire { self.lastFire = CACurrentMediaTime() }
            self.lock.unlock()
            if shouldFire { self.fire() }
        }
    }

    /// 立刻穿过节流执行一次（例如导航跳页后需要马上对齐覆盖层）。
    public func flush() {
        lock.lock()
        let shouldFire = pending
        pending = false
        scheduled = false
        if shouldFire { lastFire = CACurrentMediaTime() }
        lock.unlock()
        if shouldFire { fire() }
    }
}
