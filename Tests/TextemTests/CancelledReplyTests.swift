import XCTest
@testable import scarcrux_textem

/// A reply typed in a notification must survive a cancelled App Lock unlock:
/// the README promises Textem tells you if it can't send.
@MainActor
final class CancelledReplyTests: XCTestCase {
    func testCancelledUnlockHoldsReplyAndNotifiesThenSendsAfterUnlock() async throws {
        let suite = "CancelledReplyTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        let lock = AppLock(defaults: defaults, authenticate: { _, _, _ in true })
        let manager = NotificationManager()
        manager.appLock = lock
        manager.activateApp = {}
        var sent: [String] = []
        var notices: [String] = []
        manager.postNotice = { notices.append($0) }
        manager.confirmHeldReplies = { _ in true }
        manager.setHandlers(
            onOpen: { _, _ in },
            onReply: { text, _, _ in sent.append(text) },
            onUnlockRequired: { false })
        let account = UUID()

        await manager.performReply("on my way", accountID: account, conversationID: "B")
        XCTAssertEqual(sent, [], "nothing is sent while locked")
        XCTAssertEqual(notices.count, 1, "the user is told the reply was not sent")
        XCTAssertFalse(notices.joined().contains("on my way"), "a locked notice must not carry the text")
        XCTAssertEqual(manager.heldReplies.map(\.text), ["on my way"])

        _ = await lock.unlock()
        await manager.flushHeldReplies()
        XCTAssertEqual(sent, ["on my way"])
        XCTAssertTrue(manager.heldReplies.isEmpty)
        await manager.flushHeldReplies()
        XCTAssertEqual(sent, ["on my way"], "a held reply is sent once")
    }
}

/// Review QLB-3: held replies go out before a newer reply, in their original
/// order, and never without an explicit confirmation.
@MainActor
final class HeldReplyOrderTests: XCTestCase {
    private func makeManager(unlock: @escaping () -> Bool,
                             confirm: @escaping (Int) -> Bool,
                             sent: @escaping (String) -> Void) throws -> (NotificationManager, AppLock, String) {
        let suite = "HeldReplyOrderTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.set(true, forKey: "requireAppUnlock")
        let lock = AppLock(defaults: defaults, authenticate: { _, _, _ in true })
        let manager = NotificationManager()
        manager.appLock = lock
        manager.activateApp = {}
        manager.postNotice = { _ in }
        manager.confirmHeldReplies = { confirm($0.count) }
        manager.setHandlers(onOpen: { _, _ in }, onReply: { text, _, _ in sent(text) },
                            onUnlockRequired: { unlock() })
        return (manager, lock, suite)
    }

    func testHeldRepliesSendBeforeNewReplyInOriginalOrder() async throws {
        var sent: [String] = []
        let (manager, lock, suite) = try makeManager(unlock: { false }, confirm: { _ in true },
                                                  sent: { sent.append($0) })
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        await manager.performReply("first", accountID: nil, conversationID: "B")
        await manager.performReply("second", accountID: nil, conversationID: "B")
        // Unlocked in the app (held replies wait for the next send or unlock).
        _ = await lock.unlock()
        await manager.performReply("third", accountID: nil, conversationID: "B")
        XCTAssertEqual(sent, ["first", "second", "third"])
    }

    func testUnlockDoesNotSendHeldRepliesWithoutConfirmation() async throws {
        var sent: [String] = []
        var asked: [Int] = []
        let (manager, lock, suite) = try makeManager(unlock: { false },
                                                     confirm: { asked.append($0); return false },
                                                     sent: { sent.append($0) })
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        await manager.performReply("stale", accountID: nil, conversationID: "B")
        _ = await lock.unlock()
        await manager.flushHeldReplies()
        XCTAssertEqual(asked, [1], "the user is asked before a held reply goes out")
        XCTAssertEqual(sent, [], "a declined held reply is not sent")
        XCTAssertTrue(manager.heldReplies.isEmpty, "a declined held reply is discarded")
    }
}
