import AppKit
import CoreGraphics
import Foundation
import os

/// 用只听不改的 `CGEventTap` 监听修饰键，驱动 `ModifierGestureRecognizer`。需要"输入监控"权限。
///
/// 监听跑在独立线程的 run loop 上（主线程忙时不影响按键送达），解码后的输入带时间戳送回主线程判定。
@MainActor
final class ModifierEventTap {
    private var recognizer: ModifierGestureRecognizer
    private let handler: (HotkeyAction) -> Void
    private let monitoringChanged: (Bool) -> Void
    private var worker: TapWorker?
    private var generation = 0
    private var deadlineTimer: Timer?
    private var watchdog: Timer?
    private var observers: [NSObjectProtocol] = []
    private var sleeping = false
    private var sessionActive = true

    var isActive: Bool { worker != nil }

    init(multiTap: MultiTapTrigger?, hold: HoldTrigger?,
         monitoringChanged: @escaping (Bool) -> Void, handler: @escaping (HotkeyAction) -> Void) {
        recognizer = ModifierGestureRecognizer(multiTap: multiTap, hold: hold)
        self.handler = handler
        self.monitoringChanged = monitoringChanged
    }

    /// 即使初次因权限不足未能建立监听，也可启动自检，在获得权限后重建。
    func start() throws(HotkeyError) {
        guard worker == nil else { return }
        guard CGPreflightListenEventAccess() else { throw .inputMonitoringUnavailable }
        generation &+= 1
        let current = generation
        worker = try TapWorker.make { [weak self] event, time in
            guard let self, self.generation == current else { return }
            switch event {
            case .disabled: self.check(rebuild: true)
            case let .input(input): self.feed(input, at: time)
            }
        }
    }

    func watch() {
        guard watchdog == nil else { return }
        observe(NSWorkspace.willSleepNotification) { $0.sleeping = true }
        observe(NSWorkspace.didWakeNotification) { $0.sleeping = false }
        observe(NSWorkspace.sessionDidResignActiveNotification) { $0.sessionActive = false }
        observe(NSWorkspace.sessionDidBecomeActiveNotification) { $0.sessionActive = true }
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        watchdog = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func stop() {
        stopWatching()
        clearWorker()
    }

    private func observe(_ name: Notification.Name, update: @escaping @MainActor @Sendable (ModifierEventTap) -> Void) {
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                update(self)
                self.check(rebuild: true)
            }
        })
    }

    private func stopWatching() {
        watchdog?.invalidate()
        watchdog = nil
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers.removeAll()
    }

    private func check(rebuild: Bool = false) {
        let wasActive = isActive
        let canListen = !sleeping && sessionActive && CGPreflightListenEventAccess()
        if rebuild || !canListen || worker?.isEnabled == false { clearWorker() }
        if canListen && worker == nil { try? start() }
        if TextInserter.isSecureInputActive() { resetGesture() }
        if wasActive != isActive { monitoringChanged(isActive) }
    }

    private func clearWorker() {
        generation &+= 1
        worker?.stop()
        worker = nil
        resetGesture()
    }

    private func resetGesture() {
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        recognizer.reset().forEach(handler)
    }

    private func feed(_ input: ModifierGestureRecognizer.Input, at time: Double) {
        guard !TextInserter.isSecureInputActive() else {
            resetGesture()
            return
        }
        recognizer.handle(input, at: time).forEach(handler)
        scheduleDeadline()
    }

    private func scheduleDeadline() {
        deadlineTimer?.invalidate()
        deadlineTimer = nil
        guard let deadline = recognizer.nextDeadline else { return }
        let delay = max(0, deadline - ProcessInfo.processInfo.systemUptime)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.feed(.tick, at: ProcessInfo.processInfo.systemUptime) }
        }
        deadlineTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    isolated deinit {
        stopWatching()
        deadlineTimer?.invalidate()
        worker?.stop()
    }
}

/// 监听线程。端口在线程启动前设置，此后保持同一个引用。
private final class TapWorker: @unchecked Sendable {
    enum Event: Sendable {
        case input(ModifierGestureRecognizer.Input)
        case disabled
    }
    typealias Sink = @MainActor @Sendable (Event, Double) -> Void
    private let sink: Sink
    private var port: CFMachPort?

    var isEnabled: Bool {
        guard let port else { return false }
        return CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port)
    }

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
        return worker
    }

    private func run() {
        guard let port, CFMachPortIsValid(port),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return }
        let runLoop = CFRunLoopGetCurrent()
        CFRunLoopAddSource(runLoop, source, .commonModes)
        // 端口失效会移除其 run loop 源并唤醒线程。
        withExtendedLifetime(self) { CFRunLoopRun() }
    }

    func stop() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) {
        let eventForRecognizer: Event
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            Log.hotkey.notice("修饰键监听被系统停用（\(type.rawValue)）")
            eventForRecognizer = .disabled
        case .flagsChanged:
            let code = UInt16(truncatingIfNeeded: event.getIntegerValueField(.keyboardEventKeycode))
            eventForRecognizer = .input(ModifierFlagsDecoder.decode(keyCode: code, flags: event.flags.rawValue))
        case .keyDown:
            eventForRecognizer = .input(.otherKey)
        default:
            return
        }
        let time = ProcessInfo.processInfo.systemUptime
        let sink = sink
        DispatchQueue.main.async { MainActor.assumeIsolated { sink(eventForRecognizer, time) } }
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
