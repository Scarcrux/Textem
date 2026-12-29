import AppKit
import SwiftUI
import WebKit

final class MainWindowController: NSWindowController {
    private let appLock: AppLock
    private var interruptedReplyNotice: String?
    private let initialURL: URL?
    private let offlineLibrary: (UUID) -> OfflineLibraryModel
    private var displayedAccount: Account
    private let storeForAccount: (Account) -> WKWebsiteDataStore
    private(set) var offlineModel: OfflineLibraryModel?
    private(set) var webViewController: WebViewController
    private let usesAccountStore: Bool
    private let background = BackgroundAccountView()
    private var pages: [UUID: WebViewController] = [:]
    private var unread: [UUID: Int] = [:]

    // Persisted across account switches and applied to the active web VC.
    var onUnreadCountChanged: ((Int) -> Void)? {
        didSet {
            if OfflineMode.enabled { clearUnreadIndicators() }
            else if !unread.isEmpty { updateBadge() }
        }
    }

    init(account: Account? = nil, storeForAccount: @escaping (Account) -> WKWebsiteDataStore = { AccountStore.shared.dataStore(for: $0) },
         initialURL: URL? = nil, appLock: AppLock = .shared, offlineLibrary: @escaping (UUID) -> OfflineLibraryModel = { OfflineLibraryModel(accountID: $0) }) {
        usesAccountStore = account == nil
        let account = account ?? AccountStore.shared.active
        self.displayedAccount = account; self.storeForAccount = storeForAccount
        self.appLock = appLock
        self.initialURL = initialURL; self.offlineLibrary = offlineLibrary
        webViewController = WebViewController(
            accountID: account.id,
            dataStore: storeForAccount(account), initialURL: initialURL)

        let window = LockAwareWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "Textem"
        window.titlebarAppearsTransparent = false
        // Keep the window above Google Messages' responsive breakpoint so it
        // doesn't collapse from the two-column (list + thread) layout down to
        // a single column.
        window.minSize = NSSize(width: 920, height: 560)
        window.center()
        // Persist window position/size across launches.
        window.setFrameAutosaveName("TextemMainWindow")

        super.init(window: window)
        register(webViewController, id: account.id)
        syncAccounts()
        presentContent(for: account)
        NotificationCenter.default.addObserver(self, selector: #selector(modeChanged), name: OfflineMode.changed, object: nil)
    }

    private func register(_ page: WebViewController, id: UUID) {
        pages[id] = page
        page.onUnreadCountChanged = { [weak self] count in
            guard let self, !OfflineMode.enabled else { return }
            self.unread[id] = count
            self.updateBadge()
        }
    }

    func clearDockAttention() {
        for page in pages.values { page.clearDockAttention() }
    }

    private func updateBadge() {
        let count = unread.values.reduce(0, +)
        let tile = NSApp.dockTile
        let label = count > 0 ? String(count) : nil
        let changed = tile.badgeLabel != label
        tile.badgeLabel = label
        if changed {
            tile.display()
            NotificationDiagnostics.record("dock_badge_updated", values: [
                "total": count, "matched": tile.badgeLabel == label ? 1 : 0
            ])
        }
        onUnreadCountChanged?(count)
    }

    func markRead(_ accountID: UUID, _ conversationID: String) async -> Bool {
        guard !appLock.isLocked, !OfflineMode.enabled, let page = pages[accountID] else {
            NotificationDiagnostics.record("mark_read_account_unavailable")
            return false
        }
        return await page.markRead(conversationID)
    }

    struct UnreadSummary: Equatable {
        let count: Int
        /// Some account, or every one, could not be checked.
        let unchecked: Bool

        init(_ counts: [Int?]) {
            count = counts.compactMap { $0 }.reduce(0, +)
            unchecked = counts.isEmpty || counts.contains(nil)
        }
    }

    func unreadConversations() async -> UnreadSummary {
        var counts: [Int?] = []
        for page in Array(pages.values) { counts.append(await page.unreadConversationCount()) }
        return UnreadSummary(counts)
    }

    /// Every signed-in account, one at a time.
    func markAllRead() async -> Int {
        var total = 0
        for page in Array(pages.values) {
            guard !appLock.isLocked else { break }
            total += await page.markAllRead() ?? 0
        }
        return total
    }

    func discardPage(_ id: UUID) {
        guard let page = pages.removeValue(forKey: id) else { return }
        page.onUnreadCountChanged = nil
        if page.isViewLoaded { page.view.removeFromSuperview() }
        page.teardown()
        unread[id] = nil
        updateBadge()
    }

    func syncAccounts() {
        guard !OfflineMode.enabled else { return }
        if usesAccountStore, #available(macOS 14, *), !DemoMode.isEnabled {
            let others = AccountStore.shared.accounts.filter { $0.id != displayedAccount.id }
                .prefix(AccountStore.maximumAccounts - 1)
            let wanted = Set(others.map(\.id)).union([displayedAccount.id])
            for id in pages.keys.filter({ !wanted.contains($0) }) { discardPage(id) }
            for account in others where pages[account.id] == nil {
                register(WebViewController(accountID: account.id, dataStore: storeForAccount(account),
                                           initialURL: initialURL), id: account.id)
            }
        }
        let active = webViewController.view
        background.frame = active.bounds
        background.autoresizingMask = [.width, .height]
        active.addSubview(background, positioned: .below, relativeTo: nil)
        for page in pages.values where page !== webViewController {
            page.isBackgroundAccount = true
            page.view.alphaValue = 0
            page.view.frame = background.bounds
            page.view.autoresizingMask = [.width, .height]
            background.addSubview(page.view)
        }
    }

    func switchTo(_ account: Account) {
        guard account.id != displayedAccount.id else { return }
        window?.makeFirstResponder(nil)
        background.removeFromSuperview()
        displayedAccount = account
        let new = pages[account.id] ?? WebViewController(
            accountID: account.id,
            dataStore: storeForAccount(account), initialURL: initialURL)
        if new.isViewLoaded {
            new.view.removeFromSuperview()
            new.view.alphaValue = 1
        }
        new.isBackgroundAccount = false
        webViewController = new
        register(new, id: account.id)
        if OfflineMode.enabled || DemoMode.isEnabled {
            for id in pages.keys.filter({ $0 != account.id }) { discardPage(id) }
        }
        presentContent(for: account)
        syncAccounts()
        if !appLock.isLocked { window?.title = OfflineMode.enabled ? "Textem — Offline Mode" : "Textem — \(account.name)" }
    }

    func refreshLockPresentation() {
        if appLock.isLocked {
            for page in pages.values {
                if let notice = page.prepareForAppLock() { interruptedReplyNotice = notice }
            }
            if let sheet = window?.attachedSheet { window?.endSheet(sheet) }
        }
        presentContent(for: displayedAccount)
        if !appLock.isLocked, let notice = interruptedReplyNotice {
            interruptedReplyNotice = nil
            NotificationManager.shared.notifyInfo(notice)
        }
    }

    private func presentContent(for account: Account) {
        for page in pages.values { page.monitorLockedHeartbeat(locked: appLock.isLocked) }
        let frameBeforeSwap = appLock.isEnabled ? window?.frame : nil
        defer {
            if let frameBeforeSwap, window?.frame != frameBeforeSwap {
                window?.setFrame(frameBeforeSwap, display: true)
            }
        }
        if appLock.isLocked {
            offlineModel = nil
            window?.title = "Textem — Locked"
            window?.makeFirstResponder(nil)
            let cover = NSHostingController(rootView: AppLockView(lock: appLock))
            // The cover fills the existing window instead of sizing it to its
            // intrinsic text width.
            cover.sizingOptions = []
            let size = window?.contentView?.bounds.size ?? NSSize(width: 1280, height: 820)
            if OfflineMode.enabled {
                // No live page to keep running in Offline Mode.
                cover.view.frame.size = size
                window?.contentViewController = cover
            } else {
                // Keep Google Messages running, hidden, so messages keep
                // arriving and redacted notifications still fire.
                window?.contentViewController = LockedContentController(
                    cover: cover, keepingAlive: webViewController.view, size: size)
            }
            return
        }
        (window?.contentViewController as? LockedContentController)?.releaseMessages()
        if OfflineMode.enabled {
            clearUnreadIndicators()
            let model = offlineLibrary(account.id)
            offlineModel = model
            window?.contentViewController = NSHostingController(rootView: OfflineLibraryView(model: model,
                goOnline: { OfflineMode.setEnabled(false) }))
            window?.title = "Textem — Offline Mode"
        } else {
            offlineModel = nil
            window?.contentViewController = webViewController
            window?.title = "Textem"
        }
    }
    private func clearUnreadIndicators() {
        NSApp.dockTile.badgeLabel = nil
        onUnreadCountChanged?(0)
    }
    @objc private func modeChanged() {
        let account = displayedAccount
        background.removeFromSuperview()
        for id in Array(pages.keys) { discardPage(id) }
        if OfflineMode.enabled { PhoneImageADBClient.shared.stop() }
        webViewController = WebViewController(accountID: account.id, dataStore: storeForAccount(account), initialURL: initialURL)
        register(webViewController, id: account.id)
        syncAccounts()
        presentContent(for: account)
    }
    func showOfflineLibrary(pictures: Bool = false) {
        offlineModel?.showPictures = pictures
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
