import AppKit
import CoreGraphics
import Foundation
import os

/// 用只听不改的 `CGEventTap` 监听修饰键，驱动 `ModifierGestureRecognizer`。需要"输入监控"权限。
///
/// 监听跑在独立线程的 run loop 上（主线程忙时不影响按键送达），解码后的输入带时间戳送回主线程判定。
/// 这是最基础的可用实现。
// TODO(实现方): 健壮性——系统停用监听后的恢复已做最简处理（立即重新启用）；还要处理：睡眠唤醒后重建、
//   输入监控权限被撤销后的检测与提示、快速用户切换、长时间运行后监听静默失效的自检（例如定期 CGEvent.tapIsEnabled）。
@MainActor
final class ModifierEventTap {
    private var recognizer: ModifierGestureRecognizer
    private let handler: (HotkeyAction) -> Void
    private var worker: TapWorker?
    private var deadlineTimer: Timer?

    init(multiTap: MultiTapTrigger?, hold: HoldTrigger?, handler: @escaping (HotkeyAction) -> Void) {
        recognizer = ModifierGestureRecognizer(multiTap: multiTap, hold: hold)
        self.handler = handler
    }

    /// 创建监听。没有权限时 `CGEvent.tapCreate` 返回 nil，这里抛错。
    func start() throws(HotkeyError) {
        guard worker == nil else { return }
        worker = try TapWorker.make { [weak self] input, time in
            self?.feed(input, at: time)
        }
    }

    func stop() {
        worker?.stop()
        worker = nil
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        recognizer.reset().forEach(handler)
    }

    private func feed(_ input: ModifierGestureRecognizer.Input, at time: Double) {
        recognizer.handle(input, at: time).forEach(handler)
        scheduleDeadline()
    }

    private func scheduleDeadline() {
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        guard let deadline = recognizer.nextDeadline else { return }
        let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        deadlineTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.feed(.tick, at: ProcessInfo.processInfo.systemUptime) }
        }
    }

    isolated deinit { worker?.stop() }
}

/// 监听线程。`port` 和 `runLoop` 只在建立时写一次，之后只读。
private final class TapWorker: @unchecked Sendable {
    typealias Sink = @MainActor @Sendable (ModifierGestureRecognizer.Input, Double) -> Void
    private let sink: Sink
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)

    private init(sink: @escaping Sink) { self.sink = sink }

    static func make(sink: @escaping Sink) throws(HotkeyError) -> TapWorker {
        let worker = TapWorker(sink: sink)
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask), callback: tapCallback,
            userInfo: Unmanaged.passUnretained(worker).toOpaque()
        ) else { throw .inputMonitoringUnavailable }
        worker.port = port
        let thread = Thread { worker.run() }
        thread.name = "com.cyano.voicetyping.modifier-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        worker.ready.wait() // 只等线程把 run loop 建好，毫秒级。
        return worker
    }

    private func run() {
        guard let port else { ready.signal(); return }
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        runLoop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(runLoop, source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        ready.signal()
        withExtendedLifetime(self) { CFRunLoopRun() }
    }

    func stop() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let runLoop { CFRunLoopStop(runLoop) }
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        let input: ModifierGestureRecognizer.Input
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            Log.hotkey.notice("修饰键监听被系统停用，已重新启用（\(type.rawValue)）")
            input = .otherKey // 期间可能漏了事件，打断当前判定
        case .flagsChanged:
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            input = ModifierFlagsDecoder.decode(keyCode: code, flags: event.flags.rawValue)
        case .keyDown:
            input = .otherKey
        default:
            return
        }
        let time = ProcessInfo.processInfo.systemUptime
        let sink = sink
        DispatchQueue.main.async { MainActor.assumeIsolated { sink(input, time) } }
    }
}

private func tapCallback(proxy _: CGEventTapProxy, type: CGEventType, event: CGEvent,
                         userInfo: UnsafeMutableRawPointer?) -> Unmanaged<CGEvent>?
{
    if let userInfo {
        Unmanaged<TapWorker>.fromOpaque(userInfo).takeUnretainedValue().handle(type: type, event: event)
    }
    return Unmanaged.passUnretained(event)
}
