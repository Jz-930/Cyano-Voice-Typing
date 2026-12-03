import AppKit
import ApplicationServices
import Foundation
import os
@testable import SystemKit
import Testing

@Suite("多实例剪贴板与最终焦点")
struct ClipboardDeliveryTests {
    private func newBoard() -> NSPasteboard {
        let board = NSPasteboard(name: .init("com.cyano.voicetyping.delivery-tests.\(UUID())"))
        let item = NSPasteboardItem()
        item.setString("合成原板", forType: .string)
        item.setData(Data([2, 7, 1]), forType: .init("com.cyano.test-data"))
        board.writeObjects([item])
        return board
    }

    @Test(arguments: [false, true])
    func 两个实例分别以正序和逆序归还(firstFinishesFirst: Bool) async {
        let board = newBoard()
        defer { board.releaseGlobally() }
        let original = PasteboardSnapshot.capture(from: board)
        let first = TextInserter(options: .init(), pasteboardName: board.name, bundleID: "test", secureInput: { false })
        let second = TextInserter(options: .init(), pasteboardName: board.name, bundleID: "test", secureInput: { false })

        #expect(await first.insert("第一次", method: .clipboardOnly) == .copiedToClipboard(reason: .requested))
        #expect(await second.insert("第二次", method: .clipboardOnly) == .copiedToClipboard(reason: .requested))
        if firstFinishesFirst {
            await first.finish()
            #expect(board.string(forType: .string) == "第二次")
            await second.finish()
        } else {
            await second.finish()
            #expect(PasteboardSnapshot.capture(from: board) == original)
            await first.finish()
        }
        #expect(PasteboardSnapshot.capture(from: board) == original)
    }

    @Test func 两个实例同时请求后归还同一份原板() async {
        let board = newBoard()
        defer { board.releaseGlobally() }
        let original = PasteboardSnapshot.capture(from: board)
        let first = TextInserter(options: .init(), pasteboardName: board.name, bundleID: "first", secureInput: { false })
        let second = TextInserter(options: .init(), pasteboardName: board.name, bundleID: "second", secureInput: { false })
        async let a = first.insert("第一次", method: .clipboardOnly)
        async let b = second.insert("第二次", method: .clipboardOnly)
        let outcomes = await [a, b]
        #expect(outcomes == [.copiedToClipboard(reason: .requested), .copiedToClipboard(reason: .requested)])
        async let finishA: Void = first.finish()
        async let finishB: Void = second.finish()
        _ = await (finishA, finishB)
        #expect(PasteboardSnapshot.capture(from: board) == original)
    }

    @Test func 旧实例先结束时由新实例到期归还原板() async throws {
        let board = newBoard()
        defer { board.releaseGlobally() }
        let original = PasteboardSnapshot.capture(from: board)
        let first = TextInserter(options: .init(), pasteboardName: board.name, bundleID: "test", secureInput: { false })
        var options = TextInserter.Options()
        options.manualPasteDuration = .milliseconds(100)
        let second = TextInserter(options: options, pasteboardName: board.name, bundleID: "test", secureInput: { false })
        #expect(await first.insert("第一次", method: .clipboardOnly) == .copiedToClipboard(reason: .requested))
        #expect(await second.insert("第二次", method: .clipboardOnly) == .copiedToClipboard(reason: .requested))
        await first.finish()
        let deadline = ContinuousClock.now + .seconds(1)
        while board.string(forType: .string) != "合成原板", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(PasteboardSnapshot.capture(from: board) == original)
        let restoredChange = board.changeCount
        await second.finish()
        #expect(board.changeCount == restoredChange)
    }

    private final class PromisedPayload: NSObject, NSPasteboardItemDataProvider {
        let reads = OSAllocatedUnfairLock(initialState: 0)

        func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
            reads.withLock { $0 += 1 }
            item.setString("外部合成内容", forType: type)
        }
    }

    @Test(arguments: ["org.nspasteboard.TransientType", "org.nspasteboard.ConcealedType"], [false, true])
    func 外部临时或隐匿标记只查类型不读取也不覆盖(marker: String, staleLocalLease: Bool) async {
        let board = newBoard()
        defer { board.releaseGlobally() }
        let inserter = TextInserter(options: .init(), pasteboardName: board.name, bundleID: "test", secureInput: { false })
        if staleLocalLease {
            #expect(await inserter.insert("此前的本地临时板", method: .clipboardOnly) == .copiedToClipboard(reason: .requested))
        }

        let provider = PromisedPayload()
        let external = NSPasteboardItem()
        #expect(external.setDataProvider(provider, forTypes: [.string]))
        // 外部板的标记也可能在正文以外的第二个条目。
        let taggedItem = NSPasteboardItem()
        let markerType = NSPasteboard.PasteboardType(marker)
        #expect(taggedItem.setData(Data(), forType: markerType))
        board.clearContents()
        #expect(board.writeObjects([external, taggedItem]))
        let externalChange = board.changeCount

        #expect(await inserter.insert("后续临时送达", method: .clipboardOnly) == .blocked(reason: .clipboardUnavailable))
        await inserter.finish()
        #expect(board.changeCount == externalChange)
        #expect(board.pasteboardItems?.last?.types.contains(markerType) == true)
        #expect(provider.reads.withLock { $0 } == 0)
    }

    enum FinalFocus: CaseIterable, Sendable {
        case unchanged
        case anotherElement
        case anotherPID
        case secureElement
        case secureSession
    }

    @Test(arguments: FinalFocus.allCases)
    func 写板完成后复核目标和安全输入(final: FinalFocus) async {
        let board = newBoard()
        let original = PasteboardSnapshot.capture(from: board)
        let boardName = board.name
        let originalChange = board.changeCount
        let owner = UUID()
        let originalPID: pid_t = 1001
        let first = PasteDestination(pid: originalPID, element: AXUIElementCreateApplication(originalPID), keyCode: 0)
        let second = PasteDestination(pid: originalPID, element: AXUIElementCreateApplication(1002), keyCode: 0)
        let posts = OSAllocatedUnfairLock(initialState: 0)
        let checks = ClipboardDelivery.Checks(focus: {
            let didWrite = NSPasteboard(name: boardName).changeCount != originalChange
            if didWrite {
                switch final {
                case .anotherElement: return PasteFocus(pid: originalPID, element: second.element, isSecure: false)
                case .anotherPID: return PasteFocus(pid: 1002, element: first.element, isSecure: false)
                case .secureElement: return PasteFocus(pid: originalPID, element: second.element, isSecure: true)
                case .secureSession, .unchanged: break
                }
            }
            return PasteFocus(pid: originalPID, element: first.element, isSecure: false)
        }, secureInput: {
            final == .secureSession && NSPasteboard(name: boardName).changeCount != originalChange
        }, targetIsActive: { true }, canPost: { true }, post: { _ in
            posts.withLock { $0 += 1 }
            return true
        }, cancelled: { false })

        let result = await ClipboardDelivery.shared.send("测试送达", to: boardName, owner: owner,
                                                        bundleID: "test", options: .init(),
                                                        reason: .targetChanged, destination: first, checks: checks)
        switch final {
        case .unchanged:
            #expect(result == .inserted(method: .paste))
            #expect(posts.withLock { $0 } == 1)
        case .anotherElement, .anotherPID:
            #expect(result == .copiedToClipboard(reason: .targetChanged))
            #expect(posts.withLock { $0 } == 0)
        case .secureElement, .secureSession:
            #expect(result == .blocked(reason: .secureInput))
            #expect(posts.withLock { $0 } == 0)
            #expect(PasteboardSnapshot.capture(from: board) == original)
        }

        await ClipboardDelivery.shared.restore(boardName, owner: owner)
        #expect(PasteboardSnapshot.capture(from: board) == original)
        board.releaseGlobally()
    }
}
