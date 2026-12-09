#if DEBUG
import WebKit
import XCTest
@testable import scarcrux_textem

@MainActor
final class DownloadPageTraceTests: XCTestCase {
    func testDetachedDownloadLinkReportsOnlyFlags() async throws {
        let web = WKWebView()
        web.loadHTMLString("<html><body>Fixture</body></html>",
                           baseURL: URL(string: "https://messages.google.com/web/fixture"))
        for _ in 0..<60 {
            if !web.isLoading, web.url?.host == "messages.google.com" { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(web.url?.host, "messages.google.com")
        try await web.evaluateJavaScript("""
            window.events = [];
            window.webkit = {messageHandlers:{textem:{postMessage: event => window.events.push(event)}}};
            """)
        try await web.evaluateJavaScript(DownloadPageTrace.script)
        let result = try await web.evaluateJavaScript("""
            (() => {
              const link = document.createElement('a');
              link.download = 'fixture-private-name.png';
              link.href = 'blob:https://fixture.invalid/private-url';
              link.click();
              return JSON.stringify(window.events);
            })()
            """)
        let events = try XCTUnwrap(result as? String)
        XCTAssertTrue(events.contains("anchor-click"))
        XCTAssertTrue(events.contains("\"download\":true"))
        XCTAssertTrue(events.contains("\"blob\":true"))
        XCTAssertFalse(events.contains("fixture-private-name"))
        XCTAssertFalse(events.contains("private-url"))
    }
}
#endif
