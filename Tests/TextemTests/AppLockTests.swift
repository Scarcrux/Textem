import AppKit
import LocalAuthentication
import SwiftUI
import UserNotifications
import WebKit
import XCTest
@testable import scarcrux_textem

@MainActor
final class AppLockTests: XCTestCase {
    private func isolatedDefaults() throws -> (UserDefaults, String) {
        let suite = "textem-app-lock-tests-" + UUID().uuidString
        return (try XCTUnwrap(UserDefaults(suiteName: suite)), suite)
    }

    /// Turns App Lock off with "Lock immediately when I switch away" on. The
    /// macOS prompt takes focus from Textem while it is up.
    private func turnOffBehindThePrompt(
        approved: Bool, returns: Bool, _ check: (AppLock) -> Void
    ) async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        var turningOff = false
        var current: AppLock?
        let lock = AppLock(defaults: defaults, authenticate: { _, _, _ in
            guard turningOff else { return true }
            current?.setAway(true)
            if returns {
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(100))
                    current?.setAway(false)
                }
            }
            return approved
        })
        current = lock
        lock.lockOnFocusLoss = true
        let unlocked = await lock.unlock()
        XCTAssertTrue(unlocked)
        turningOff = true
        await lock.setEnabled(false)
        check(lock)
    }

    func testTurningAppLockOffSurvivesItsOwnPrompt() async throws {
        try await turnOffBehindThePrompt(approved: true, returns: true) { lock in
            XCTAssertFalse(lock.isEnabled)
            XCTAssertFalse(lock.isLocked)
        }
    }

    func testCancellingThePromptAndComingBackDoesNotLock() async throws {
        try await turnOffBehindThePrompt(approved: false, returns: true) { lock in
            XCTAssertTrue(lock.isEnabled)
            XCTAssertFalse(lock.isLocked)
        }
    }

    func testLeavingDuringAnUnapprovedPromptStillLocks() async throws {
        try await turnOffBehindThePrompt(approved: false, returns: false) { lock in
            XCTAssertTrue(lock.isEnabled)
            XCTAssertTrue(lock.isLocked)
        }
    }

    func testOptInIsAuthenticatedAndRelaunchStartsLocked() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let denied = AppLock(defaults: defaults, authenticate: { _, _, _ in false })
        XCTAssertFalse(denied.isLocked)
        await denied.setEnabled(true)
        XCTAssertFalse(denied.isEnabled)
        let lock = AppLock(defaults: defaults, authenticate: { _, _, _ in true })
        await lock.setEnabled(true)
        XCTAssertTrue(lock.isEnabled)
        let relaunched = AppLock(defaults: defaults, authenticate: { _, _, _ in false })
        XCTAssertTrue(relaunched.isLocked)
        await relaunched.setEnabled(false)
        let unlocked = await relaunched.unlock()
        XCTAssertFalse(unlocked)
        XCTAssertTrue(relaunched.isLocked)
        XCTAssertTrue(relaunched.isEnabled)
    }

    func testShortcutAuthorizationLeavesTheWindowLocked() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        for allowed in [true, false] {
            let lock = AppLock(defaults: defaults, authenticate: { _, _, _ in allowed })
            lock.onLockChanged = { XCTFail("The shortcut must never uncover the window") }
            let result = await lock.authorizeCodeCopy()
            XCTAssertEqual(result, allowed)
            XCTAssertTrue(lock.isLocked)
        }
    }

    func testSleepInvalidatesAnUnlockAlreadyInFlight() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        let started = expectation(description: "authentication started")
        var answer: CheckedContinuation<Bool, Never>?
        let lock = AppLock(defaults: defaults, authenticate: { _, _, _ in
            await withCheckedContinuation { continuation in
                answer = continuation
                started.fulfill()
            }
        })
        let attempt = Task { await lock.unlock() }
        await fulfillment(of: [started], timeout: 2)
        lock.lock()
        answer?.resume(returning: true)
        let unlocked = await attempt.value
        XCTAssertFalse(unlocked)
        XCTAssertTrue(lock.isLocked)
    }

    func testDisablingAppLockRequiresAuthenticationAndSurvivesRelaunch() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        var allowsAuthentication = true
        let lock = AppLock(defaults: defaults, authenticate: { _, _, _ in allowsAuthentication })
        let unlocked = await lock.unlock()
        XCTAssertTrue(unlocked)

        allowsAuthentication = false
        await lock.setEnabled(false)
        XCTAssertTrue(lock.isEnabled, "A denied request must leave App Lock enabled")
        lock.lock()
        XCTAssertTrue(lock.isLocked, "A session lock must still apply after denial")

        let relaunched = AppLock(defaults: defaults, authenticate: { _, _, _ in true })
        XCTAssertTrue(relaunched.isLocked, "A denied request must leave the preference enabled on disk")
        let unlockedAfterRelaunch = await relaunched.unlock()
        XCTAssertTrue(unlockedAfterRelaunch)
        await relaunched.setEnabled(false)
        XCTAssertFalse(relaunched.isEnabled)
        relaunched.lock()
        XCTAssertFalse(relaunched.isLocked)

        let disabledRelaunch = AppLock(defaults: defaults)
        XCTAssertFalse(disabledRelaunch.isEnabled)
        XCTAssertFalse(disabledRelaunch.isLocked)
    }

    func testAwayTimerLocksOnlyWhenEnabled() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let lock = AppLock(defaults: defaults, awayDelay: .milliseconds(30), authenticate: { _, _, _ in true })
        await lock.setEnabled(true)
        lock.setAway(true)
        XCTAssertFalse(lock.isLocked)
        let locked = expectation(description: "away timer locked")
        lock.onLockChanged = { locked.fulfill() }
        lock.lockWhenAway = true
        await fulfillment(of: [locked], timeout: 2)
        XCTAssertTrue(lock.isLocked)
    }

    func testImmediateAwayLockIsOptInAndPersists() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let lock = AppLock(defaults: defaults, authenticate: { _, _, _ in true })
        await lock.setEnabled(true)
        lock.setAway(true)
        XCTAssertFalse(lock.isLocked)
        lock.setAway(false)
        lock.lockOnFocusLoss = true

        let relaunched = AppLock(defaults: defaults, authenticate: { _, _, _ in true })
        XCTAssertTrue(relaunched.lockOnFocusLoss)
        let unlocked = await relaunched.unlock()
        XCTAssertTrue(unlocked)
        relaunched.setAway(true)
        XCTAssertTrue(relaunched.isLocked)
        relaunched.setAway(false)
        XCTAssertTrue(relaunched.isLocked, "Focus returning must not unlock Textem")
    }

    func testFocusPromptsOnceAndRemainsLockedAfterCancellation() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        var attempts = 0
        var dialogTakesFocus: (() -> Void)?
        let lock = AppLock(defaults: defaults, touchIDStatus: { .available }, authenticate: { _, _, _ in
            attempts += 1
            dialogTakesFocus?()
            return attempts == 2
        })
        lock.setAway(true)
        await lock.promptToUnlockOnFocus()
        XCTAssertEqual(attempts, 0)
        lock.setAway(false)
        dialogTakesFocus = {
            lock.setAway(true)
            lock.setAway(false)
        }
        await lock.promptToUnlockOnFocus()
        dialogTakesFocus = nil
        await lock.promptToUnlockOnFocus()
        XCTAssertEqual(attempts, 1)
        XCTAssertTrue(lock.isLocked)

        lock.setAway(true)
        lock.setAway(false)
        await lock.promptToUnlockOnFocus()
        XCTAssertEqual(attempts, 2)
        XCTAssertFalse(lock.isLocked)
    }

    func testFailedAutomaticTouchIDLeavesPasswordAsAnExplicitChoice() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        var policies: [LAPolicy] = []
        let lock = AppLock(defaults: defaults, touchIDStatus: { .available }, authenticate: { _, policy, _ in
            policies.append(policy)
            return policy == .deviceOwnerAuthentication
        })
        await lock.promptToUnlockOnFocus()
        XCTAssertTrue(lock.isLocked)
        XCTAssertEqual(policies, [.deviceOwnerAuthenticationWithBiometrics])
        let didUnlock = await lock.unlock()
        XCTAssertTrue(didUnlock)
        XCTAssertFalse(lock.isLocked)
        XCTAssertEqual(policies, [.deviceOwnerAuthenticationWithBiometrics, .deviceOwnerAuthentication])
    }

    func testFocusDoesNotPromptWhenTouchIDIsUnavailable() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        let lock = AppLock(defaults: defaults, touchIDStatus: { .unavailable }, authenticate: { _, _, _ in
            XCTFail("Focus should not prompt for a password")
            return false
        })
        await lock.promptToUnlockOnFocus()
        XCTAssertTrue(lock.isLocked)
    }

    func testFocusReportsTouchIDLockoutWithoutPrompting() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        let lock = AppLock(defaults: defaults, touchIDStatus: { .lockedOut }, authenticate: { _, _, _ in
            XCTFail("Touch ID lockout should leave password entry to the user")
            return false
        })
        await lock.promptToUnlockOnFocus()
        XCTAssertTrue(lock.touchIDLockedOut)
        XCTAssertTrue(lock.isLocked)
    }

    func testNotificationActionRequiresAnActualUnlock() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        let lock = AppLock(defaults: defaults, authenticate: { _, _, _ in true })
        let declined = await lock.authorizeAction { false }
        XCTAssertFalse(declined)
        let fakeSuccess = await lock.authorizeAction { true }
        XCTAssertFalse(fakeSuccess)
        let unlocked = await lock.authorizeAction { await lock.unlock() }
        XCTAssertTrue(unlocked)
    }

    /// Clicks a notification for conversation "B" of `account` while `lock`
    /// is engaged, through the real NotificationManager path, and returns
    /// what happened in order: "auth" when unlock was asked for, then
    /// "open:<account>:<conversation>:locked=<bool>" if the thread opened.
    static func clickNotificationWhileLocked(lock: AppLock, account: UUID,
                                             allowUnlock: Bool = true) async -> [String] {
        let manager = NotificationManager()
        manager.appLock = lock
        manager.activateApp = {}   // never bring the test runner forward
        var events: [String] = []
        manager.setHandlers(
            onOpen: { accountID, conversationID in
                events.append("open:\(accountID?.uuidString ?? "nil"):\(conversationID ?? "nil"):locked=\(lock.isLocked)")
            },
            onReply: { _, _, _ in },
            onUnlockRequired: {
                events.append("auth")
                return allowUnlock ? await lock.unlock() : false
            })
        await manager.performOpen(accountID: account, conversationID: "B")
        return events
    }

    // Roadmap 32.4: a notification clicked while Textem is locked asks for
    // unlock FIRST, then opens the thread the notification came from.
    func testNotificationClickWhileLockedOpensOriginalThreadOnlyAfterUnlock() async throws {
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        let account = UUID()

        let declined = AppLock(defaults: defaults, authenticate: { _, _, _ in true })
        XCTAssertTrue(declined.isLocked)
        let declinedEvents = await Self.clickNotificationWhileLocked(lock: declined, account: account, allowUnlock: false)
        XCTAssertEqual(declinedEvents, ["auth"], "a declined unlock must not open anything")
        XCTAssertTrue(declined.isLocked)

        let lock = AppLock(defaults: defaults, authenticate: { _, _, _ in true })
        XCTAssertTrue(lock.isLocked)
        let events = await Self.clickNotificationWhileLocked(lock: lock, account: account)
        XCTAssertEqual(events, ["auth", "open:\(account.uuidString):B:locked=false"])
    }

    func testLockDistinguishesAnUnsentReplyFromAnUnconfirmedSend() {
        XCTAssertNil(WebViewController.interruptedReplyNotice(active: false, dispatched: true, queued: false))
        XCTAssertEqual(WebViewController.interruptedReplyNotice(active: true, dispatched: false, queued: false),
                       "Textem locked before sending your reply.")
        XCTAssertEqual(WebViewController.interruptedReplyNotice(active: true, dispatched: true, queued: true),
                       "Reply status unknown. Check the conversation before resending. Other queued replies were not sent.")
    }

    func testLockedTextemNotifiesEvenWhenFrontmost() {
        XCTAssertFalse(WebViewController.shouldNotify(appActive: true, locked: false, muted: false))
        XCTAssertTrue(WebViewController.shouldNotify(appActive: true, locked: true, muted: false))
        XCTAssertTrue(WebViewController.shouldNotify(appActive: false, locked: false, muted: false))
        XCTAssertFalse(WebViewController.shouldNotify(appActive: false, locked: true, muted: true))
    }

    func testLockedNotificationRemovesPreviewAndCodeSignal() {
        func redacted(_ category: String) -> UNMutableNotificationContent {
            let content = UNMutableNotificationContent()
            content.title = "Example sender"
            content.subtitle = "Example thread"
            content.body = "Example code 123456"
            content.categoryIdentifier = category
            NotificationManager.redactForAppLock(content)
            return content
        }
        let message = redacted("textem.message")
        XCTAssertEqual(message.title, "Textem")
        XCTAssertEqual(message.subtitle, "")
        XCTAssertEqual(message.body, "Unlock Textem to see details.")
        // Reply survives (it asks for unlock before sending)...
        XCTAssertEqual(message.categoryIdentifier, "textem.message")
        // ...but a message with a code must look exactly like any other message,
        // and a code-only notification loses its Copy Code action entirely.
        XCTAssertEqual(redacted("textem.message.code").categoryIdentifier, "textem.message")
        XCTAssertEqual(redacted("textem.code").categoryIdentifier, "")
        XCTAssertEqual(redacted("textem.message.code").body, message.body)
    }

    // Regression (owner test 2026-11-24): a text sent while locked was first
    // seen one second after unlocking, because the page had been taken out of
    // the window and WebKit suspended it. The page must stay in the window,
    // rendering (transparent) under an opaque cover, from a cold locked launch onward.
    func testLockedWindowKeepsMessagesRunningHiddenUnderOpaqueCover() async throws {
        _ = NSApplication.shared
        let (defaults, suite) = try isolatedDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        let lock = AppLock(defaults: defaults, touchIDStatus: { .lockedOut }, authenticate: { _, _, _ in true })
        let controller = MainWindowController(account: Account(name: "Example", storeIdentifier: nil),
            storeForAccount: { _ in WKWebsiteDataStore.nonPersistent() }, initialURL: URL(string: "about:blank"),
            appLock: lock)
        let window = try XCTUnwrap(controller.window)
        defer { window.orderOut(nil); controller.webViewController.teardown() }
        lock.onLockChanged = { [weak controller] in controller?.refreshLockPresentation() }
        let messages = controller.webViewController.view
        XCTAssertTrue(messages.window === window, "Cold locked launch must keep Messages running in the window")
        XCTAssertFalse(messages.isHiddenOrHasHiddenAncestor, "A hidden page stops rendering (probe: 0 animation frames)")
        XCTAssertEqual(messages.alphaValue, 0)
        XCTAssertTrue(window.contentViewController is LockedContentController)
        let unlocked = await lock.unlock()
        XCTAssertTrue(unlocked)
        XCTAssertTrue(window.contentViewController === controller.webViewController)
        XCTAssertEqual(messages.alphaValue, 1)
        let unlockedSize = window.frame.size
        lock.lockOnFocusLoss = true
        lock.setAway(true)
        XCTAssertEqual(window.frame.size, unlockedSize)
        XCTAssertTrue(messages.window === window, "Locking must not take Messages out of the window")
        XCTAssertFalse(messages.isHiddenOrHasHiddenAncestor)
        XCTAssertEqual(messages.alphaValue, 0)
        XCTAssertEqual(window.title, "Textem — Locked")
        lock.setAway(false)
        await lock.promptToUnlockOnFocus()
        XCTAssertTrue(lock.touchIDLockedOut)
        let locked = try XCTUnwrap(window.contentViewController as? LockedContentController)
        let cover = try XCTUnwrap(locked.coverController as? NSHostingController<AppLockView>)
        XCTAssertTrue(cover.view.superview?.subviews.last === cover.view, "The cover must be on top")
        let container = try XCTUnwrap(locked.view as? CoverOnlyView)
        let centre = NSPoint(x: container.bounds.midX, y: container.bounds.midY)
        if let hit = container.hitTest(centre) { XCTAssertTrue(hit.isDescendant(of: cover.view), "Clicks must reach only the cover") }
        XCTAssertEqual((container.accessibilityChildren() as? [NSView])?.count, 1)
        XCTAssertFalse(window.makeFirstResponder(controller.webViewController.view), "Keyboard focus must not reach the locked page")
        XCTAssertTrue((container.accessibilityChildren() as? [NSView])?.first === cover.view)
        if let destination = ProcessInfo.processInfo.environment["TEXTEM_APP_LOCK_SNAPSHOTS"] {
            let folder = URL(fileURLWithPath: destination)
            for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                window.appearance = NSAppearance(named: appearance)
                cover.view.layoutSubtreeIfNeeded()
                window.displayIfNeeded()
                let bitmap = try XCTUnwrap(cover.view.bitmapImageRepForCachingDisplay(in: cover.view.bounds))
                cover.view.cacheDisplay(in: cover.view.bounds, to: bitmap)
                XCTAssertGreaterThan(bitmap.pixelsWide, 300)
                let corner = try XCTUnwrap(bitmap.colorAt(x: 4, y: 4)?.usingColorSpace(.deviceRGB))
                XCTAssertEqual(corner.alphaComponent, 1, accuracy: 0.01)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: folder.appendingPathComponent("app-lock-\(mode).png"))
            }
        }
    }
}
