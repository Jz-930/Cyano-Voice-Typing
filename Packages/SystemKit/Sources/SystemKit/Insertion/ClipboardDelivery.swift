import AppKit
import ApplicationServices
import Foundation
import os

struct PasteFocus {
    let pid: pid_t
    let element: AXUIElement?
    let isSecure: Bool
}

/// AX 元素引用用于身份比较及系统查询；不持有输入框的正文。
struct PasteDestination: @unchecked Sendable {
    let pid: pid_t
    let element: AXUIElement?
    let keyCode: CGKeyCode

    func matches(_ focus: PasteFocus?) -> Bool {
        guard let focus, focus.pid == pid else { return false }
        guard let element else { return true }
        return focus.element.map { CFEqual(element, $0) } == true
    }
}

/// 同一剪贴板在进程内共用一份事务，跨送达实例沿用首份原板快照。
actor ClipboardDelivery {
    static let shared = ClipboardDelivery()

    struct Checks: Sendable {
        let focus: @Sendable () -> PasteFocus?
        let secureInput: @Sendable () -> Bool
        let targetIsActive: @Sendable () -> Bool
        let canPost: @Sendable () -> Bool
        let post: @Sendable (PasteDestination) -> Bool
        let cancelled: @Sendable () -> Bool
    }

    private struct Lease {
        let id: UUID
        let owner: UUID
        let snapshot: PasteboardSnapshot
        let change: Int
        let postingUntil: ContinuousClock.Instant?
        let timer: Task<Void, Never>
    }

    private static let protectedExternalTypes: Set<NSPasteboard.PasteboardType> = [
        PasteboardMarkers.transient,
        .init("org.nspasteboard.ConcealedType"),
    ]

    private var leases: [NSPasteboard.Name: Lease] = [:]

    func send(_ text: String, to name: NSPasteboard.Name, owner: UUID, bundleID: String?,
              options: TextInserter.Options, reason: TextInserter.FallbackReason, destination: PasteDestination?,
              checks: Checks) async -> TextInserter.Outcome {
        let board = NSPasteboard(name: name)
        // 前一次自动粘贴仍可能读取板。这里等待不会阻塞其他请求取消或归还。
        while let lease = leases[name], lease.change == board.changeCount,
              let deadline = lease.postingUntil, deadline > .now {
            do { try await ContinuousClock().sleep(until: deadline) }
            catch { return .blocked(reason: .cancelled) }
            guard !checks.cancelled() else { return .blocked(reason: .cancelled) }
        }
        guard !checks.cancelled(), !Task.isCancelled else { return .blocked(reason: .cancelled) }
        if checks.secureInput() { return .blocked(reason: .secureInput) }
        let expected = board.changeCount
        let snapshot: PasteboardSnapshot?
        if let lease = leases[name], lease.change == expected {
            snapshot = lease.snapshot
        } else {
            // 另一进程可能正在借板。只查看类型，避免触发它的延迟数据提供器。
            let items = board.pasteboardItems ?? []
            guard !items.contains(where: { !Self.protectedExternalTypes.isDisjoint(with: $0.types) }),
                  Self.protectedExternalTypes.isDisjoint(with: board.types ?? []),
                  board.changeCount == expected else { return .blocked(reason: .clipboardUnavailable) }
            snapshot = PasteboardSnapshot.captureAll(items)
        }
        guard let snapshot else { return .blocked(reason: .clipboardUnavailable) }
        let before = checks.focus()
        if before?.isSecure == true || checks.secureInput() { return .blocked(reason: .secureInput) }
        guard !checks.cancelled(), !Task.isCancelled else { return .blocked(reason: .cancelled) }
        var fallback = reason
        var posting = destination
        if let destination, !destination.matches(before) || !checks.targetIsActive() { posting = nil }
        if posting != nil && !checks.canPost() {
            posting = nil
            fallback = .eventPostingNotGranted
        }

        let change: Int
        switch PasteboardMarkers.writeText(text, to: board, sourceBundleID: bundleID, replacing: expected) {
        case let .written(value): change = value
        case let .failed(value):
            discardLease(for: name)
            snapshot.restore(to: board, ifChangeCount: value)
            return .blocked(reason: .clipboardUnavailable)
        case .changed: return .blocked(reason: .clipboardUnavailable)
        }
        discardLease(for: name)

        // 写板本身会跨进程。派发前重新检查当前目标和安全子角色。
        let current = checks.focus()
        if current?.isSecure == true || checks.secureInput() {
            snapshot.restore(to: board, ifChangeCount: change)
            return .blocked(reason: .secureInput)
        }
        if checks.cancelled() || Task.isCancelled {
            snapshot.restore(to: board, ifChangeCount: change)
            return .blocked(reason: .cancelled)
        }
        guard board.changeCount == change else { return .blocked(reason: .clipboardUnavailable) }

        var sent = false
        if let posting, posting.matches(current), checks.targetIsActive() {
            if !checks.canPost() {
                fallback = .eventPostingNotGranted
            } else if checks.secureInput() {
                snapshot.restore(to: board, ifChangeCount: change)
                return .blocked(reason: .secureInput)
            } else {
                guard board.changeCount == change else { return .blocked(reason: .clipboardUnavailable) }
                sent = checks.post(posting)
                if !sent { fallback = .eventCreationFailed }
            }
        } else if posting != nil {
            fallback = .targetChanged
        }
        if checks.secureInput() {
            snapshot.restore(to: board, ifChangeCount: change)
            return sent ? .inserted(method: .paste) : .blocked(reason: .secureInput)
        }
        let duration = sent ? options.restoreDelay : options.manualPasteDuration
        let deadline = ContinuousClock.now + min(max(duration, .zero), .seconds(30))
        let leaseID = UUID()
        let timer = Task { [weak self] in
            do { try await ContinuousClock().sleep(until: deadline) }
            catch { return }
            await self?.expire(name: name, id: leaseID)
        }
        leases[name] = Lease(id: leaseID, owner: owner, snapshot: snapshot, change: change,
                             postingUntil: sent ? deadline : nil, timer: timer)
        return sent ? .inserted(method: .paste) : .copiedToClipboard(reason: fallback)
    }

    func restore(_ name: NSPasteboard.Name, owner: UUID) {
        guard let lease = leases[name], lease.owner == owner else { return }
        discardLease(for: name)
        let board = NSPasteboard(name: name)
        if board.changeCount == lease.change, !lease.snapshot.restore(to: board, ifChangeCount: lease.change) {
            Log.insert.error("剪贴板恢复未完成")
        }
    }

    private func expire(name: NSPasteboard.Name, id: UUID) {
        guard let lease = leases[name], lease.id == id else { return }
        restore(name, owner: lease.owner)
    }

    private func discardLease(for name: NSPasteboard.Name) {
        leases.removeValue(forKey: name)?.timer.cancel()
    }
}
