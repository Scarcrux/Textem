import AppKit
import UserNotifications

// Native notifications carry both account and conversation identity. Actions
// can therefore restore the exact originating context instead of operating on
// whichever account happens to be active later.
@MainActor
final class NotificationManager: NSObject {
    static let shared = NotificationManager()

    nonisolated private static let messageCategoryID = "textem.message"
    nonisolated private static let messageWithCodeCategoryID = "textem.message.code"
    nonisolated private static let codeCategoryID = "textem.code"
    nonisolated private static let redactedKey = "textemRedactedForAppLock"
    nonisolated private static let replyActionID = "textem.reply"
    nonisolated private static let readActionID = "textem.mark-read"
    nonisolated private static let muteActionID = "textem.mute-hour"
    var onMarkRead: ((UUID, String) async -> Bool)?
    nonisolated private static let copyCodeActionID = "textem.copy-code"
    // A code is offered for as long as AutoFill would offer it.
    static let codeLifetime: TimeInterval = 180
    nonisolated private static let accountKey = "accountID"
    nonisolated private static let conversationKey = "conversationID"

    private var onOpen: ((UUID?, String?) -> Void)?
    private var onUnlockRequired: (() async -> Bool)?
    private var onReply: ((String, UUID?, String?) -> Void)?
    // Codes live only in memory, keyed by notification, never in the
    // notification's stored userInfo; they stop copying when they expire.
    private var codes: [String: (code: String, expires: Date)] = [:]
    var clock: () -> Date = Date.init
    var pasteboard: NSPasteboard = .general
    // Injectable so tests can drive the notification-click path with their
    // own lock and without bringing the test runner to the front.
    var appLock: AppLock = .shared
    var activateApp: () -> Void = { NSApp.activate(ignoringOtherApps: true) }

    func configure(onOpen: @escaping (UUID?, String?) -> Void,
                   onReply: @escaping (String, UUID?, String?) -> Void,
                   onUnlockRequired: @escaping () async -> Bool = { false }) {
        setHandlers(onOpen: onOpen, onReply: onReply, onUnlockRequired: onUnlockRequired)
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        center.setNotificationCategories(Self.categories())
    }

    static func categories() -> Set<UNNotificationCategory> {
        let read = UNNotificationAction(identifier: readActionID, title: "Mark as Read", options: [])
        let mute = UNNotificationAction(identifier: muteActionID, title: "Mute for 1 Hour", options: [])
        let reply = UNTextInputNotificationAction(
            identifier: Self.replyActionID,
            title: "Reply",
            options: [],
            textInputButtonTitle: "Send",
            textInputPlaceholder: "Reply…"
        )
        let copy = UNNotificationAction(identifier: Self.copyCodeActionID, title: "Copy Code", options: [])
        return [
            UNNotificationCategory(identifier: Self.messageCategoryID, actions: [reply, read, mute],
                                   intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Self.messageWithCodeCategoryID, actions: [copy, reply, read, mute],
                                   intentIdentifiers: [], options: []),
            UNNotificationCategory(identifier: Self.codeCategoryID, actions: [copy, mute],
                                   intentIdentifiers: [], options: []),
        ]
    }

    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound, .badge]
        ) { granted, error in
            Task { @MainActor in
                NotificationDiagnostics.record("authorization", values: [
                    "granted": granted ? 1 : 0, "error": (error as NSError?)?.code ?? 0
                ])
                self.logSettings()
            }
            if let error {
                NSLog("[Textem] notification authorization failed: %@", error.localizedDescription)
            } else if !granted {
                NSLog("[Textem] notification authorization was not granted")
            }
        }
    }

    private func logSettings() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let values = [
                "authorization": settings.authorizationStatus.rawValue,
                "alerts": settings.alertSetting.rawValue,
                "style": settings.alertStyle.rawValue,
                "sound": settings.soundSetting.rawValue,
                "notificationCenter": settings.notificationCenterSetting.rawValue
            ]
            Task { @MainActor in
                NotificationDiagnostics.record("settings", values: values)
            }
        }
    }

    // Uses the same add/completion path as real messages, independent of DOM
    // changes. No reply action, so a probe cannot send to a real conversation.
    func sendTestNotification() {
        logSettings()
        let content = UNMutableNotificationContent()
        content.title = "Textem notification test"
        content.body = "Textem can request notifications from macOS."
        content.sound = .default
        add(content, kind: "test")
    }

    // Developer diagnostic: open an existing notified thread for a metadata
    // shape check. This does not type, submit, or replay the failed reply.
    func inspectLatestNotifiedThread() {
        Task { @MainActor in
            let delivered = await UNUserNotificationCenter.current().deliveredNotifications()
            guard let notification = delivered
                .filter({ $0.request.content.categoryIdentifier == Self.messageCategoryID })
                .max(by: { $0.date < $1.date }) else {
                NotificationDiagnostics.record("reply_inspection_no_notification")
                return
            }
            let info = notification.request.content.userInfo
            guard let account = (info[Self.accountKey] as? String).flatMap(UUID.init(uuidString:)),
                  let conversation = info[Self.conversationKey] as? String else { return }
            NotificationDiagnostics.record("reply_inspection_open")
            onOpen?(account, conversation)
        }
    }

    func notifyInfo(_ body: String) {
        let content = UNMutableNotificationContent()
        content.title = "Textem"
        content.body = body
        add(content, kind: "info")
    }

    func notifyNewMessage(sender: String, snippet: String,
                          accountID: UUID, conversationID: String, code: String? = nil) {
        guard !ConversationMute.shared.contains(accountID, conversationID) else { return }
        let content = UNMutableNotificationContent()
        content.sound = NotificationSoundChoice.sound(for: Preferences.notificationSound)
        content.categoryIdentifier = code == nil ? Self.messageCategoryID : Self.messageWithCodeCategoryID
        content.threadIdentifier = "\(accountID.uuidString):\(conversationID)"
        content.userInfo = [
            Self.accountKey: accountID.uuidString,
            Self.conversationKey: conversationID,
        ]

        if Preferences.hideNotificationPreview {
            content.title = "Textem"
            content.body = code == nil ? "New message" : "Verification code received"
        } else {
            content.title = sender.isEmpty ? "New message" : sender
            content.body = snippet.isEmpty ? "New message" : snippet
        }
        add(content, kind: code == nil ? "message" : "message_code", code: code)
    }

    // For a code that arrived in a thread already shown as read (e.g. the open
    // conversation), which produces no new-message notification of its own.
    func notifyCode(_ code: String, sender: String, accountID: UUID, conversationID: String) {
        guard !ConversationMute.shared.contains(accountID, conversationID) else { return }
        let content = UNMutableNotificationContent()
        content.sound = NotificationSoundChoice.sound(for: Preferences.notificationSound)
        content.categoryIdentifier = Self.codeCategoryID
        content.threadIdentifier = "\(accountID.uuidString):\(conversationID)"
        content.userInfo = [Self.accountKey: accountID.uuidString, Self.conversationKey: conversationID]
        content.title = "Verification code"
        content.body = Preferences.hideNotificationPreview ? "Received in Textem"
            : (sender.isEmpty ? code : "\(code) from \(sender)")
        add(content, kind: "code", code: code)
    }

    /// Copy the code a notification carries, if it is still fresh.
    @discardableResult func copyCode(forNotification id: String) -> Bool {
        guard !AppLock.shared.isLocked else { return false }
        let now = clock()
        codes = codes.filter { $0.value.expires > now }
        guard let entry = codes[id] else { NSSound.beep(); return false }
        CodeClipboard.copy(entry.code, to: pasteboard)
        return true
    }

    func rememberCode(_ code: String, forNotification id: String) {
        let now = clock()
        codes = codes.filter { $0.value.expires > now }
        codes[id] = (code, now.addingTimeInterval(Self.codeLifetime))
    }

    func hideDeliveredForAppLock() {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()
        center.removeAllDeliveredNotifications()
    }

    /// The action handlers alone, without registering with the notification
    /// center (which needs a real app bundle).
    func setHandlers(onOpen: @escaping (UUID?, String?) -> Void,
                     onReply: @escaping (String, UUID?, String?) -> Void,
                     onUnlockRequired: @escaping () async -> Bool) {
        self.onOpen = onOpen
        self.onReply = onReply
        self.onUnlockRequired = onUnlockRequired
    }

    // The notification's Reply action and click. The VM harness calls these
    // directly, so it exercises the same unlock gate as a real notification.
    func performReply(_ text: String, accountID: UUID?, conversationID: String?) async {
        NotificationDiagnostics.record("reply_received")
        guard await unlockForNotificationAction() else {
            NotificationDiagnostics.record("reply_authorization_cancelled")
            // Keep the reply in memory and say so. The notice never carries
            // the text: it may post while Textem is locked.
            heldReplies.append((text, accountID, conversationID))
            postNotice("Reply not sent. Unlock Textem to send it.")
            return
        }
        // Held replies are older than this one: they go first, in the order
        // they were typed, and only if the user confirms them.
        await flushHeldReplies()
        onReply?(text, accountID, conversationID)
    }

    /// Replies whose unlock was cancelled, held in memory only.
    private(set) var heldReplies: [(text: String, accountID: UUID?, conversationID: String?)] = []
    var postNotice: (String) -> Void = { NotificationManager.shared.notifyInfo($0) }
    /// Asks the user whether to send replies held by a cancelled unlock. A
    /// held reply may be hours old, so it never goes out silently.
    var confirmHeldReplies: ([(text: String, accountID: UUID?, conversationID: String?)]) async -> Bool = {
        NotificationManager.askToSendHeldReplies(count: $0.count)
    }
    /// Offers replies held by a cancelled unlock once, after Textem unlocks:
    /// Send delivers them in their original order, Discard drops them.
    func flushHeldReplies() async {
        guard !appLock.isLocked, !heldReplies.isEmpty else { return }
        let held = heldReplies
        heldReplies = []
        guard await confirmHeldReplies(held) else {
            NotificationDiagnostics.record("held_replies_discarded")
            return
        }
        for reply in held { onReply?(reply.text, reply.accountID, reply.conversationID) }
    }

    private static func askToSendHeldReplies(count: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = count == 1 ? "Send the held reply?" : "Send \(count) held replies?"
        alert.informativeText = "Textem was locked when you replied from a notification, so the reply was not sent. It may be out of date now."
        alert.addButton(withTitle: "Send")
        alert.addButton(withTitle: "Discard")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func performOpen(accountID: UUID?, conversationID: String?) async {
        guard await unlockForNotificationAction() else { return }
        activateApp()
        onOpen?(accountID, conversationID)
    }

    private func unlockForNotificationAction() async -> Bool {
        if HarnessPlant.openWhileLocked.isPlanted { return true }
        return await appLock.authorizeAction {
            await onUnlockRequired?() == true
        }
    }

    // Apply at the final delivery boundary, including informational and code
    // notifications. Preserve identifiers so actions can revalidate on unlock.
    // The category is narrowed too: Copy Code only appears on notifications
    // that carry a code, so showing it on a locked banner would reveal that a
    // code arrived. Reply stays (any message could have one) and still asks
    // for unlock before sending.
    static func redactForAppLock(_ content: UNMutableNotificationContent) {
        content.title = "Textem"
        content.subtitle = ""
        content.body = "Unlock Textem to see details."
        content.attachments = []
        content.userInfo[Self.redactedKey] = true
        guard !HarnessPlant.keepCodeCategory.isPlanted else { return }
        switch content.categoryIdentifier {
        case messageCategoryID, messageWithCodeCategoryID: content.categoryIdentifier = messageCategoryID
        default: content.categoryIdentifier = ""
        }
    }

    private func add(_ content: UNMutableNotificationContent, kind: String, code: String? = nil) {
        let redacted = AppLock.shared.isLocked
        if redacted { Self.redactForAppLock(content) }
        let request = UNNotificationRequest(
            identifier: UUID().uuidString, content: content, trigger: nil)
        let requestID = request.identifier
        // A redacted banner offers no Copy Code, so don't keep its code.
        if let code, !redacted { rememberCode(code, forNotification: requestID) }
        NotificationDiagnostics.record("request_" + kind)
        #if DEBUG
        // Info bodies are Textem's own status text (no message content).
        VMHarness.record("notification", ["kind": kind, "category": content.categoryIdentifier,
                                          "redacted": redacted, "title": content.title,
                                          "body": kind == "info" ? content.body : ""])
        #endif
        UNUserNotificationCenter.current().add(request) { error in
            Task { @MainActor in
                if !redacted && AppLock.shared.isLocked {
                    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [requestID])
                }
                NotificationDiagnostics.record(
                    error == nil ? "accepted_" + kind : "rejected_" + kind,
                    values: ["error": (error as NSError?)?.code ?? 0])
                if kind == "test", error == nil {
                    try? await Task.sleep(for: .seconds(3))
                    let delivered = await UNUserNotificationCenter.current().deliveredNotifications()
                    NotificationDiagnostics.record("delivered_test", values: [
                        "found": delivered.contains { $0.request.identifier == requestID } ? 1 : 0
                    ])
                }
            }
            if let error {
                NSLog("[Textem] notification delivery failed: %@", error.localizedDescription)
            }
        }
    }

    private nonisolated static func route(
        from response: UNNotificationResponse
    ) -> (UUID?, String?) {
        let info = response.notification.request.content.userInfo
        let accountID = (info[accountKey] as? String).flatMap(UUID.init(uuidString:))
        let conversationID = info[conversationKey] as? String
        return (accountID, conversationID)
    }
}

extension NotificationManager: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        // A pre-lock request can be in flight while delivered previews are removed.
        let isRedacted = notification.request.content.userInfo[Self.redactedKey] as? Bool == true
        return await MainActor.run {
            NotificationDiagnostics.record("foreground_presentation")
            return AppLock.shared.isLocked && !isRedacted ? [] : [.banner, .sound]
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let (accountID, conversationID) = Self.route(from: response)
        let action = response.actionIdentifier
        if action == Self.readActionID || action == Self.muteActionID {
            let deliveredAt = response.notification.date
            completionHandler()
            Task { @MainActor in
                let event = action == Self.readActionID ? "mark_read" : "mute"
                NotificationDiagnostics.record(event + "_received")
                guard let accountID, let conversationID, !conversationID.isEmpty,
                      await self.unlockForNotificationAction(),
                      AccountStore.shared.accounts.contains(where: { $0.id == accountID }) else {
                    NotificationDiagnostics.record(event + "_authorization_or_route_failed")
                    return
                }
                if action == Self.muteActionID {
                    ConversationMute.shared.mute(accountID, conversationID)
                } else if await self.onMarkRead?(accountID, conversationID) != true {
                    self.notifyInfo("Couldn’t confirm Mark as Read. Open the conversation in Textem to check.")
                    return
                }
                let thread = "\(accountID.uuidString):\(conversationID)"
                let notifications = UNUserNotificationCenter.current()
                let delivered = await notifications.deliveredNotifications()
                notifications.removeDeliveredNotifications(withIdentifiers: delivered.compactMap {
                    $0.date <= deliveredAt && $0.request.content.threadIdentifier == thread ? $0.request.identifier : nil
                })
            }
            return
        }
        if response.actionIdentifier == Self.copyCodeActionID {
            let id = response.notification.request.identifier
            completionHandler()
            Task { @MainActor in
                guard await self.unlockForNotificationAction() else { return }
                self.copyCode(forNotification: id)
            }
            return
        }
        if response.actionIdentifier == Self.replyActionID,
           let textResponse = response as? UNTextInputNotificationResponse {
            let text = textResponse.userText
            completionHandler()
            Task { @MainActor in await self.performReply(text, accountID: accountID, conversationID: conversationID) }
            return
        }

        completionHandler()
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        Task { @MainActor in await self.performOpen(accountID: accountID, conversationID: conversationID) }
    }
}
