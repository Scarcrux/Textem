import XCTest
import WebKit
import UserNotifications
@testable import scarcrux_textem

@MainActor final class NotificationActionTests: XCTestCase {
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
}
