import AppKit
import CoreGraphics
import Foundation
import os

/// 用只听不改的 `CGEventTap` 监听单按修饰键。需要"输入监控"权限。
///
/// - 监听跑在独立线程的 run loop 上，主线程忙时不影响按键送达；识别结果回到主线程报告。
/// - 系统因超时或用户输入停用监听时立即重新启用；睡眠唤醒后整个重建。
@MainActor
final class SoloModifierTap {
    private let key: SoloModifierKey
    private let handler: @MainActor @Sendable (HotkeyEvent) -> Void
    private var worker: TapWorker?
    private var wakeObserver: NSObjectProtocol?

    init(key: SoloModifierKey, handler: @escaping @MainActor @Sendable (HotkeyEvent) -> Void) {
        self.key = key
        self.handler = handler
    }

    /// 创建监听。没有权限时 `CGEvent.tapCreate` 返回 nil，这里抛错。
    func start() throws(HotkeyError) {
        guard worker == nil else { return }
        worker = try TapWorker.make(key: key, handler: handler)
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildAfterWake() }
        }
    }

    func stop() {
        worker?.stop()
        worker = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
    }

    private func rebuildAfterWake() {
        guard let old = worker else { return }
        old.stop()
        worker = try? TapWorker.make(key: key, handler: handler)
        Log.hotkey.notice("睡眠唤醒后重建按键监听：\(self.worker == nil ? "失败" : "成功", privacy: .public)")
    }

    isolated deinit { stop() }
}

/// 监听线程上的状态。只在监听线程上读写 `detector` 与 `port`，所以标为 unchecked Sendable。
private final class TapWorker: @unchecked Sendable {
    private var detector: SoloModifierDetector
    private let handler: @MainActor @Sendable (HotkeyEvent) -> Void
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)

    private init(key: SoloModifierKey, handler: @escaping @MainActor @Sendable (HotkeyEvent) -> Void) {
        detector = SoloModifierDetector(key: key)
        self.handler = handler
    }

    static func make(key: SoloModifierKey, handler: @escaping @MainActor @Sendable (HotkeyEvent) -> Void) throws(HotkeyError) -> TapWorker {
        let worker = TapWorker(key: key, handler: handler)
        let mask = (1 << CGEventType.flagsChanged.rawValue) | (1 << CGEventType.keyDown.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
            eventsOfInterest: CGEventMask(mask), callback: tapCallback,
            userInfo: Unmanaged.passUnretained(worker).toOpaque()
        ) else { throw .inputMonitoringUnavailable }
        worker.port = port
        let thread = Thread { worker.run() }
        thread.name = "com.cyano.voicetyping.hotkey-tap"
        thread.qualityOfService = .userInteractive
        thread.start()
        worker.ready.wait() // 只等线程把 run loop 建好，毫秒级。
        return worker
    }

    private func run() {
        guard let port else { ready.signal(); return }
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        let loop = CFRunLoopGetCurrent()
        runLoop = loop
        CFRunLoopAddSource(loop, source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        ready.signal()
        // 保持 worker 存活直到 run loop 停止。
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
        let emitted: HotkeyEvent?
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            Log.hotkey.notice("按键监听被系统停用，已重新启用（\(type.rawValue)）")
            emitted = detector.reset()
        case .flagsChanged:
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            emitted = detector.handle(.flagsChanged(keyCode: code, flags: event.flags.rawValue))
        case .keyDown:
            let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
            emitted = detector.handle(.keyDown(keyCode: code))
        default:
            emitted = nil
        }
        if let emitted {
            let handler = handler
            DispatchQueue.main.async { MainActor.assumeIsolated { handler(emitted) } }
        }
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
