import WebKit
import XCTest
@testable import scarcrux_textem

// The VM harness's fixture page (Experiments/VMChecks/fixture.html) is only a
// valid stand-in if Textem's real bridge reads it the way it reads Google
// Messages: rows with stable IDs, unread markers, and a change when a message
// arrives. Loaded with the messages.google.com base URL, as the harness does.
@MainActor
final class VMFixtureTests: XCTestCase {
    private final class Collector: NSObject, WKScriptMessageHandler {
        var snapshots: [[String: Any]] = []
        var codeContexts: [[String: Any]] = []
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            if body["type"] as? String == "snapshot" { snapshots.append(body) }
            if body["type"] as? String == "codeContext" { codeContexts.append(body) }
        }
    }

    private func fixtureHTML() throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Experiments/VMChecks/fixture.html")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func waitUntil(_ timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(for: .milliseconds(50)) }
    }

    func testBridgeReadsFixtureRowsAndSeesAnIncomingMessage() async throws {
        let collector = Collector()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.userContentController.add(collector, name: WebBridge.handlerName)
        config.userContentController.addUserScript(WKUserScript(
            source: WebBridge.userScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1000, height: 700), configuration: config)
        webView.loadHTMLString(try fixtureHTML(), baseURL: VMHarness.fixtureBaseURL)

        await waitUntil { !collector.snapshots.isEmpty }
        let first = try XCTUnwrap(collector.snapshots.last)
        let rows = try XCTUnwrap(first["rows"] as? [[String: Any]])
        XCTAssertEqual(rows.compactMap { $0["id"] as? String }.sorted(), ["A", "B"], "rows need route-derived IDs")
        XCTAssertEqual(first["count"] as? Int, 0)

        _ = try await webView.evaluateJavaScript("fixture.receive('B', 'Bank Alerts', 'Your code is 482913')")
        await waitUntil { (collector.snapshots.last?["count"] as? Int) == 1 }
        let after = try XCTUnwrap(collector.snapshots.last)
        XCTAssertEqual(after["count"] as? Int, 1, "the received message must mark its row unread")
        let bank = try XCTUnwrap((after["rows"] as? [[String: Any]])?.first { $0["id"] as? String == "B" })
        XCTAssertEqual(bank["snippet"] as? String, "Your code is 482913")
        XCTAssertEqual(bank["sender"] as? String, "Bank Alerts")

        // Opening a thread exposes its messages to the code-prompt reader...
        _ = try await webView.evaluateJavaScript("fixture.open('B')")
        let direct = try await webView.evaluateJavaScript(ConversationCodePrompt.readScript)
        let read = try XCTUnwrap((direct as? [String: Any])?["messages"] as? [[String: Any]])
        XCTAssertTrue(read.contains { ($0["text"] as? String)?.contains("482913") == true }, "direct reader: \(read)")

        // ...and the bridge itself must push it: the in-conversation Copy Code
        // prompt is shown only from this 'codeContext' message. Regression: from
        // f26b7a6 (1.0b4) the reader was added to the wrong script, so the
        // bridge's call threw a ReferenceError and never pushed a context.
        await waitUntil { (collector.codeContexts.last?["messages"] as? [Any])?.isEmpty == false }
        let pushed = try XCTUnwrap(collector.codeContexts.last?["messages"] as? [[String: Any]],
                                   "the bridge never pushed a code context (\(collector.codeContexts.count) pushes)")
        XCTAssertTrue(pushed.contains { ($0["text"] as? String)?.contains("482913") == true }, "pushed: \(pushed)")
    }
}
