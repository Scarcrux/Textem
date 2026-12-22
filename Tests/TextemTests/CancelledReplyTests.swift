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
        manager.flushHeldReplies()
        XCTAssertEqual(sent, ["on my way"])
        XCTAssertTrue(manager.heldReplies.isEmpty)
        manager.flushHeldReplies()
        XCTAssertEqual(sent, ["on my way"], "a held reply is sent once")
    }
}
