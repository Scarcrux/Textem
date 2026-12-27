import AppKit
import NativeAutoFillCore
import XCTest
@testable import scarcrux_textem

/// Owner decision, 2026-12-27: a code that arrives while Textem is locked is
/// still offered, as before. The lock keeps messages and codes out of the
/// window, previews and notifications; it does not stop AutoFill. Do not change
/// this without asking the owner.
///
/// Why these fail if a lock check is added (read from the code, not yet seen
/// red): the shared lock really is on here, so a guard in `observe(...)` returns
/// before the vault is written and the counts stay 0, and a guard at the inbox
/// update in `WebViewController` never calls `observeReceivedCode`.
@MainActor
final class LockedCodeOfferTests: XCTestCase {
    func testCodeArrivingWhileLockedIsStillOffered() async throws {
        let wasLocked = AppLock.shared.isLocked
        AppLock.shared.setLockedForTesting(true)
        defer { AppLock.shared.setLockedForTesting(wasLocked) }
        let now = Date()
        let vault = CodeVault(storage: NativeCodeVaultTests.Storage())
        try vault.enable()
        let publisher = NativeCodeVaultTests.Publisher()
        let model = NativeAutoFillCoordinator(vault: vault, publisher: publisher, available: true,
                                              clock: { now }, accountExists: { _ in true })
        let account = UUID()
        // A code with no site is offered in Textem's own list only.
        await model.observe(message: "Your verification code is 482913", accountID: account, conversation: "plain")
        XCTAssertEqual(try vault.eligible(now: now).count, 1)
        // A site-bound one is also published to AutoFill.
        await model.observe(message: "Your verification code is 004321.\n@example.com #004321",
                            accountID: account, conversation: "site")
        XCTAssertEqual(publisher.calls.last?.count, 1)
    }

    func testInboxUpdateStillHandsOverACodeWhileLocked() async throws {
        _ = NSApplication.shared
        let wasLocked = AppLock.shared.isLocked
        AppLock.shared.setLockedForTesting(true)
        defer { AppLock.shared.setLockedForTesting(wasLocked) }
        // Muted, so the update posts no system notification from the test.
        let wasMuted = Preferences.notificationsMuted
        Preferences.notificationsMuted = true
        defer { Preferences.notificationsMuted = wasMuted }
        let page = WebViewController(accountID: UUID(), dataStore: .nonPersistent(),
                                     initialURL: URL(string: "about:blank"))
        page.loadViewIfNeeded()
        let handedOver = expectation(description: "code handed over while locked")
        page.observeReceivedCode = { message, _, _ in
            if message.contains("482913") { handedOver.fulfill() }
        }
        func row(_ snippet: String) -> ConversationSnapshot {
            ConversationSnapshot(id: "c", sender: "Fixture", snippet: snippet, fingerprint: snippet, isUnread: true)
        }
        page.handleSnapshot(1, rows: [row("hello")], domRows: 1)
        page.handleSnapshot(1, rows: [row("Your verification code is 482913")], domRows: 1)
        await fulfillment(of: [handedOver], timeout: 5)
    }
}
