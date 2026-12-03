import AppKit
import ApplicationServices
import AVFoundation
import CoreGraphics
import Foundation
import IOKit.hid
import os

/// 本应用用到的三项系统权限。
public enum PermissionKind: String, CaseIterable, Sendable {
    /// 麦克风：录音。
    case microphone
    /// 辅助功能：模拟 ⌘V、用辅助功能接口写入文字。
    case accessibility
    /// 输入监控：单按修饰键作快捷键时监听键盘。
    case inputMonitoring

    public var displayName: String {
        switch self {
        case .microphone: "麦克风"
        case .accessibility: "辅助功能"
        case .inputMonitoring: "输入监控"
        }
    }

    /// "系统设置 → 隐私与安全性"里对应的页面。
    public var settingsURL: URL {
        let anchor = switch self {
        case .microphone: "Privacy_Microphone"
        case .accessibility: "Privacy_Accessibility"
        case .inputMonitoring: "Privacy_ListenEvent"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!
    }
}

public enum PermissionStatus: String, Sendable {
    case granted
    case denied
    /// 还没问过用户（只有麦克风和输入监控能区分出这一态）。
    case notDetermined
}

/// 一次权限快照。
public struct PermissionSnapshot: Equatable, Sendable {
    public var microphone: PermissionStatus
    public var accessibility: PermissionStatus
    public var inputMonitoring: PermissionStatus

    public init(microphone: PermissionStatus, accessibility: PermissionStatus, inputMonitoring: PermissionStatus) {
        self.microphone = microphone
        self.accessibility = accessibility
        self.inputMonitoring = inputMonitoring
    }

    public subscript(kind: PermissionKind) -> PermissionStatus {
        switch kind {
        case .microphone: microphone
        case .accessibility: accessibility
        case .inputMonitoring: inputMonitoring
        }
    }
}

/// 权限的检测、申请与跳转。检测调用都很轻，可在主线程调用。
// TODO(实现方): 开发期权限是否随重新构建失效需实测（已用固定开发证书签名，理论上不会）；
//   未询问过的"输入监控"在本机 27.2 上 IOHIDCheckAccess 报的是 denied 而不是 unknown，引导文案要按此处理；
//   x-apple.systempreferences 跳转地址在 macOS 26/27 上能否直达对应页面需实测。
public enum Permissions {
    public static func status(of kind: PermissionKind) -> PermissionStatus {
        switch kind {
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: .granted
            case .notDetermined: .notDetermined
            default: .denied
            }
        case .accessibility:
            AXIsProcessTrusted() ? .granted : .denied
        case .inputMonitoring:
            switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
            case kIOHIDAccessTypeGranted: .granted
            case kIOHIDAccessTypeUnknown: .notDetermined
            default: .denied
            }
        }
    }

    public static func snapshot() -> PermissionSnapshot {
        PermissionSnapshot(microphone: status(of: .microphone),
                           accessibility: status(of: .accessibility),
                           inputMonitoring: status(of: .inputMonitoring))
    }

    /// 申请权限。
    /// - 麦克风：弹系统对话框，返回用户的选择。
    /// - 辅助功能、输入监控：系统只会弹一次引导框，之后要用户自己去系统设置勾选；
    ///   这里在已被拒绝时直接打开对应设置页。返回申请后的即时状态（多半仍未授权，要靠 `PermissionMonitor` 等变化）。
    @MainActor
    public static func request(_ kind: PermissionKind) async -> PermissionStatus {
        Log.permission.notice("申请权限：\(kind.rawValue, privacy: .public)")
        switch kind {
        case .microphone:
            switch status(of: .microphone) {
            case .notDetermined:
                let ok = await AVCaptureDevice.requestAccess(for: .audio)
                return ok ? .granted : .denied
            case .denied:
                openSettings(for: kind)
                return .denied
            case .granted:
                return .granted
            }
        case .accessibility:
            if AXIsProcessTrusted() { return .granted }
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            return AXIsProcessTrustedWithOptions(options) ? .granted : .denied
        case .inputMonitoring:
            if status(of: .inputMonitoring) == .granted { return .granted }
            if status(of: .inputMonitoring) == .denied { openSettings(for: kind) }
            return IOHIDRequestAccess(kIOHIDRequestTypeListenEvent) ? .granted : status(of: .inputMonitoring)
        }
    }

    @MainActor
    public static func openSettings(for kind: PermissionKind) {
        NSWorkspace.shared.open(kind.settingsURL)
    }
}

/// 监视权限变化。辅助功能没有可靠的系统通知，按固定间隔轮询（每次调用只是读一个状态，开销可以忽略）。
@MainActor
public final class PermissionMonitor {
    public private(set) var snapshot: PermissionSnapshot
    public var onChange: ((PermissionSnapshot) -> Void)?
    private var timer: Timer?
    private var observer: NSObjectProtocol?

    public init() { snapshot = Permissions.snapshot() }

    public func start(interval: TimeInterval = 1.5) {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        // 辅助功能列表变化时系统会发这个分布式通知，收到后立即刷新，减少等待。
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            // 通知到达时 TCC 可能还没写完，稍等再读。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    public func stop() {
        timer?.invalidate()
        timer = nil
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
    }

    public func refresh() {
        let now = Permissions.snapshot()
        guard now != snapshot else { return }
        Log.permission.notice("权限变化：麦克风=\(now.microphone.rawValue, privacy: .public) 辅助功能=\(now.accessibility.rawValue, privacy: .public) 输入监控=\(now.inputMonitoring.rawValue, privacy: .public)")
        snapshot = now
        onChange?(now)
    }
}
