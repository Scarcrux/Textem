import XCTest
import WebKit
import UserNotifications
@testable import scarcrux_textem

@MainActor final class NotificationActionTests: XCTestCase {
    func testReadStopsOnlyTheMatchingDockAttention() {
        var pending = DockAttention()
        pending.track(11, conversations: ["a", "b"])
        pending.track(12, conversations: ["a"])
        XCTAssertEqual(pending.resolve(["other"]), [])
        XCTAssertEqual(pending.resolve(["a"]), [12])
        XCTAssertEqual(pending.resolve(["a"]), [])
        XCTAssertEqual(pending.resolve(["b"]), [11])
        pending.track(13, conversations: ["c"])
        XCTAssertEqual(pending.reset(), [13])
        XCTAssertEqual(pending.resolve(["c"]), [])
    }

    func testActionsAndMuteScope() throws {
        let categories = NotificationManager.categories()
        let message = try XCTUnwrap(categories.first { $0.identifier == "textem.message" })
        XCTAssertEqual(message.actions.map(\.title), ["Reply", "Mark as Read", "Mute for 1 Hour"])
        let suite = UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let mute = ConversationMute(defaults: defaults)
        let account = UUID()
        let now = Date()
        mute.mute(account, "A", now: now)
        XCTAssertTrue(mute.contains(account, "A", now: now))
        XCTAssertFalse(mute.contains(UUID(), "A", now: now))
        XCTAssertFalse(mute.contains(account, "B", now: now))
        XCTAssertFalse(mute.contains(account, "A", now: now.addingTimeInterval(3600)))
    }

    func testOnlyTargetConversationIsMarkedRead() async throws {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let web = WKWebView(frame: .zero, configuration: configuration)
        web.loadHTMLString("""
        <body>
        <mws-conversation-list-item data-e2e-is-unread="true">
          <a href="/web/conversations/A">First</a>
          <button onclick="this.parentElement.setAttribute('data-e2e-is-unread','false')">Mark as read</button>
        </mws-conversation-list-item>
        <mws-conversation-list-item data-e2e-is-unread="true">
          <a href="/web/conversations/B">Second</a>
          <button aria-haspopup="menu" onclick="this.setAttribute('aria-expanded','true');this.setAttribute('aria-controls','menu')">More options</button>
        </mws-conversation-list-item>
        <div role="menu" id="menu"><button role="menuitem" onclick="document.querySelectorAll('mws-conversation-list-item')[1].setAttribute('data-e2e-is-unread','false')">Mark as read</button></div>
        <mws-conversation-list-item data-e2e-is-unread="true">
          <a href="/web/conversations/C">Third</a>
        </mws-conversation-list-item>
        </body>
        """, baseURL: URL(string: "https://messages.google.com/web/conversations"))
        for _ in 0..<100 {
            if !web.isLoading, web.url != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        func mark(_ id: String) async throws -> Bool {
            try await web.callAsyncJavaScript(MarkRead.script, arguments: ["conversationID": id],
                                              in: nil, contentWorld: .defaultClient) as? Bool == true
        }
        for (id, reason) in [("missing", "row_missing"), ("C", "trigger_missing")] {
            let result = try await web.callAsyncJavaScript(MarkRead.script, arguments: ["conversationID": id],
                                                           in: nil, contentWorld: .defaultClient)
            XCTAssertEqual(result as? String, reason)
        }
        let missing = try await mark("missing")
        XCTAssertFalse(missing)
        let marked = try await mark("B")
        XCTAssertTrue(marked)
        let first = try await web.evaluateJavaScript("document.querySelector('mws-conversation-list-item').getAttribute('data-e2e-is-unread')")
        XCTAssertEqual(first as? String, "true")
        let direct = try await mark("A")
        XCTAssertTrue(direct)
    }

    func testBackgroundReadRestoresPreviousThreadAndProtectsDrafts() async throws {
        let web = WKWebView()
        web.loadHTMLString("""
        <body><textarea>draft</textarea>
        <mws-conversation-list-item data-e2e-is-unread="false">
          <a href="/web/conversations/A">First</a>
        </mws-conversation-list-item>
        <mws-conversation-list-item data-e2e-is-unread="true">
          <a href="/web/conversations/B">Second</a>
        </mws-conversation-list-item>
        <script>
        function updateView() {
          for (const a of document.links) a.setAttribute('aria-selected', String(a.href === location.href));
        }
        window.addEventListener('popstate', updateView);
        document.addEventListener('click', event => {
          event.preventDefault();
          history.pushState({}, '', event.target.href);
          updateView();
          event.target.parentElement.setAttribute('data-e2e-is-unread','false');
        });
        </script></body>
        """, baseURL: URL(string: "https://messages.google.com/web/conversations/A"))
        for _ in 0..<100 {
            if !web.isLoading, web.url != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        func run() async throws -> Bool {
            try await web.callAsyncJavaScript(MarkRead.script,
                arguments: ["conversationID": "B", "backgroundRead": true],
                in: nil, contentWorld: .defaultClient) as? Bool == true
        }
        let blocked = try await run()
        XCTAssertFalse(blocked)
        _ = try await web.evaluateJavaScript("document.querySelector('textarea').value = ''")
        _ = try await web.callAsyncJavaScript("window.__textemStopMarkRead = true", arguments: [:],
                                              in: nil, contentWorld: .defaultClient)
        let interrupted = try await run()
        XCTAssertFalse(interrupted)
        _ = try await web.callAsyncJavaScript("window.__textemStopMarkRead = false", arguments: [:],
                                              in: nil, contentWorld: .defaultClient)
        let before = try await web.evaluateJavaScript("document.querySelectorAll('mws-conversation-list-item')[1].getAttribute('data-e2e-is-unread')")
        XCTAssertEqual(before as? String, "true")
        let marked = try await run()
        XCTAssertTrue(marked)
        let state = try await web.evaluateJavaScript("Array.from(document.querySelectorAll('mws-conversation-list-item'), r => r.getAttribute('data-e2e-is-unread'))")
        XCTAssertEqual(state as? [String], ["false", "false"])
        XCTAssertEqual(web.url?.path, "/web/conversations/A")

        _ = try await web.evaluateJavaScript("""
        history.pushState({}, '', '/web/conversations');
        document.querySelectorAll('mws-conversation-list-item')[1].setAttribute('data-e2e-is-unread','true');
        """)
        let fromInbox = try await run()
        XCTAssertTrue(fromInbox)
        let selected = try await web.evaluateJavaScript("document.querySelectorAll('a[aria-selected=true]').length")
        XCTAssertEqual(selected as? Int, 0)
        XCTAssertEqual(web.url?.path, "/web/conversations")
    }

    func testUncheckedPagesAreNotReportedAsNothingUnread() {
        typealias Summary = MainWindowController.UnreadSummary
        XCTAssertTrue(Summary([]).unchecked)
        XCTAssertTrue(Summary([nil]).unchecked)
        XCTAssertTrue(Summary([0, nil]).unchecked)
        XCTAssertFalse(Summary([0, 0]).unchecked)
        XCTAssertEqual(Summary([2, nil, 1]).count, 3)
    }

    func testMarkAllStopsWhenTypingStartsMidRun() async throws {
        let web = WKWebView()
        web.loadHTMLString("""
        <body><textarea></textarea>
        <mws-conversation-list-item data-e2e-is-unread="false"><a href="/web/conversations/A">A</a></mws-conversation-list-item>
        <mws-conversation-list-item data-e2e-is-unread="true"><a href="/web/conversations/B">B</a></mws-conversation-list-item>
        <mws-conversation-list-item data-e2e-is-unread="true"><a href="/web/conversations/C">C</a></mws-conversation-list-item>
        <script>
        document.addEventListener('click', event => {
          event.preventDefault();
          history.pushState({}, '', event.target.href);
          event.target.parentElement.setAttribute('data-e2e-is-unread','false');
          document.querySelector('textarea').value = 'typing';
        });
        </script></body>
        """, baseURL: URL(string: "https://messages.google.com/web/conversations/A"))
        for _ in 0..<100 {
            if !web.isLoading, web.url != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        func run(_ script: String) async throws -> Any? {
            try await web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient)
        }
        let marked = try await run(MarkRead.allScript) as? Int
        XCTAssertEqual(marked, 1)
        let remaining = try await run(MarkRead.countScript) as? Int
        XCTAssertEqual(remaining, 1)
        XCTAssertEqual(web.url?.path, "/web/conversations/B")
    }

    func testMarkAllReadsEveryUnreadThreadAndReturns() async throws {
        let web = WKWebView()
        web.loadHTMLString("""
        <body><textarea>draft</textarea>
        <mws-conversation-list-item data-e2e-is-unread="false"><a href="/web/conversations/A">A</a></mws-conversation-list-item>
        <mws-conversation-list-item data-e2e-is-unread="true"><a href="/web/conversations/B">B</a></mws-conversation-list-item>
        <mws-conversation-list-item data-e2e-is-unread="true"><a href="/web/conversations/C">C</a></mws-conversation-list-item>
        <script>
        document.addEventListener('click', event => {
          event.preventDefault();
          history.pushState({}, '', event.target.href);
          event.target.parentElement.setAttribute('data-e2e-is-unread','false');
        });
        </script></body>
        """, baseURL: URL(string: "https://messages.google.com/web/conversations/A"))
        for _ in 0..<100 {
            if !web.isLoading, web.url != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        func run(_ script: String) async throws -> Any? {
            try await web.callAsyncJavaScript(script, arguments: [:], in: nil, contentWorld: .defaultClient)
        }
        let unread = try await run(MarkRead.countScript) as? Int
        XCTAssertEqual(unread, 2)
        let refused = try await run(MarkRead.allScript) as? String
        XCTAssertEqual(refused, "draft_or_dialog")
        _ = try await web.evaluateJavaScript("document.querySelector('textarea').value = ''")
        let marked = try await run(MarkRead.allScript) as? Int
        XCTAssertEqual(marked, 2)
        let remaining = try await run(MarkRead.countScript) as? Int
        XCTAssertEqual(remaining, 0)
        XCTAssertEqual(web.url?.path, "/web/conversations/A")
    }
}
