import AppKit
import WebKit
import XCTest
@testable import scarcrux_textem

@MainActor
final class ConversationCodePromptTests: XCTestCase {
    func testPromptUsesCurrentConversationAndConservativeDetector() throws {
        let current = try XCTUnwrap(URL(string: "https://messages.google.com/web/conversations/A"))
        func payload(_ texts: [String], url: String? = nil) -> [String: Any] {
            ["url": url ?? current.absoluteString, "messages": texts.enumerated().map {
                ["index": $0.offset, "text": $0.element, "timeMS": 1_700_000_000_000] as [String: Any]
            }]
        }
        // A newer text without a code hides an older code.
        XCTAssertNil(ConversationCodePrompt(payload: payload([
            "Order 903628 shipped", "Your verification code is 4312",
        ]), currentURL: current))
        let candidate = ConversationCodePrompt(payload: payload([
            "Your verification code is 4312", "Your verification code is 3854",
        ]), currentURL: current)
        XCTAssertEqual(candidate?.code, "4312")
        XCTAssertEqual(candidate?.receivedAt, Date(timeIntervalSince1970: 1_700_000_000))
        XCTAssertTrue(candidate?.title(at: Date(timeIntervalSince1970: 1_700_000_120)).contains("unavailable") == false)
        XCTAssertNil(ConversationCodePrompt(payload: payload(["Your PIN is 4312"],
            url: "https://messages.google.com/web/conversations/B"), currentURL: current))
        XCTAssertNil(ConversationCodePrompt(payload: payload(["You: Your PIN is 4312"]), currentURL: current))
    }

    private final class Loaded: NSObject, WKNavigationDelegate {
        let signal: XCTestExpectation
        init(_ signal: XCTestExpectation) { self.signal = signal }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { signal.fulfill() }
    }

    func testWebKitReaderIgnoresOutgoingHiddenAndWrongThread() throws {
        // This test once took 244 s on a slow VM. Each step is timed so a second
        // stall says where it happened.
        let start = Date()
        func step(_ name: String) {
            NSLog("STEP webkit-reader %@ at %.1f s", name, Date().timeIntervalSince(start))
        }
        step("creating web view")
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 550, height: 400))
        step("web view created")
        let loaded = expectation(description: "synthetic conversation loaded")
        let delegate = Loaded(loaded)
        web.navigationDelegate = delegate
        web.loadHTMLString("""
          <mws-conversation-list-item><a href="/web/conversations/A" aria-selected="true">Test</a></mws-conversation-list-item>
          <mws-message-wrapper is-outgoing="false"><time datetime="2023-11-14T22:13:20Z"></time><mws-text-message-part>Your PIN is 4312</mws-text-message-part></mws-message-wrapper>
          <mws-message-wrapper hidden><mws-text-message-part>PIN 8888</mws-text-message-part></mws-message-wrapper>
          """, baseURL: URL(string: "https://textem-fixture.invalid/web/conversations/A"))
        step("load requested")
        let outcome = XCTWaiter().wait(for: [loaded], timeout: 10)
        step("load wait over")
        // Without the page every later check fails too and hides the cause.
        guard outcome == .completed else {
            XCTFail("the synthetic page did not load (waiter result \(outcome.rawValue)); see the STEP lines")
            return
        }

        func read(_ script: String, expected: [String]) {
            let result = expectation(description: "read conversation")
            web.evaluateJavaScript(script) { value, error in
                XCTAssertNil(error)
                let entries = (value as? [String: Any])?["messages"] as? [[String: Any]]
                XCTAssertEqual(entries?.compactMap { $0["text"] as? String }, expected)
                if !expected.isEmpty {
                    XCTAssertEqual(entries?.first?["timeMS"] as? Double, 1_700_000_000_000)
                }
                result.fulfill()
            }
            wait(for: [result], timeout: 5)
            step("read done")
        }
        read(ConversationCodePrompt.readScript, expected: ["Your PIN is 4312"])
        let googleURL = try XCTUnwrap(URL(string: "https://messages.google.com/web/conversations/A"))
        let prompt = try XCTUnwrap(ConversationCodePrompt(payload: [
            "url": googleURL.absoluteString, "messages": [["index": 0, "text": "Your PIN is 4312"]],
        ], currentURL: googleURL))
        // Exercise the exact script against a non-network fixture.
        let reveal = try XCTUnwrap(prompt.revealScript).replacingOccurrences(of: "messages.google.com", with: "textem-fixture.invalid")
        let revealed = expectation(description: "reveal exact message")
        web.evaluateJavaScript(reveal) { value, error in
            XCTAssertNil(error)
            XCTAssertEqual(value as? Bool, true)
            revealed.fulfill()
        }
        wait(for: [revealed], timeout: 5)
        step("reveal done")
        let stale = expectation(description: "reject changed message at same position")
        web.evaluateJavaScript("document.querySelector('mws-text-message-part').textContent = 'PIN 4891'; " + reveal) { value, error in
            XCTAssertNil(error)
            XCTAssertEqual(value as? Bool, false)
            stale.fulfill()
        }
        wait(for: [stale], timeout: 5)
        read("document.querySelector('a').href = '/web/conversations/B'; " + ConversationCodePrompt.readScript, expected: [])
        _ = delegate
    }

    func testWebKitReaderDropsTheCodeAfterANewerMessageOrYourReply() throws {
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 550, height: 400))
        let loaded = expectation(description: "synthetic conversation loaded")
        let delegate = Loaded(loaded)
        web.navigationDelegate = delegate
        web.loadHTMLString("<body></body>",
                           baseURL: URL(string: "https://textem-fixture.invalid/web/conversations/A"))
        guard XCTWaiter().wait(for: [loaded], timeout: 10) == .completed else {
            XCTFail("the synthetic page did not load")
            return
        }

        func incoming(_ body: String) -> String {
            "<mws-message-wrapper is-outgoing='false'>\(body)</mws-message-wrapper>"
        }
        func text(_ value: String) -> String { "<mws-text-message-part>\(value)</mws-text-message-part>" }
        let image = "<mws-image-message-part><img alt='photo'></mws-image-message-part>"
        let code = incoming(text("Your PIN is 4312"))
        // Replies sent from this Mac and from the phone both arrive in the page
        // as outgoing messages, marked on the wrapper or on a child.
        let cases: [(name: String, html: String, expected: [String])] = [
            ("code is latest", code, ["Your PIN is 4312"]),
            ("newer incoming text", code + incoming(text("See you soon")), []),
            ("newer incoming attachment only", code + incoming(image), []),
            ("newer incoming code", code + incoming(text("Your PIN is 7788")), ["Your PIN is 7788"]),
            ("reply marked on the wrapper",
             code + "<mws-message-wrapper is-outgoing='true'>\(text("thanks"))</mws-message-wrapper>", []),
            ("reply marked on a child",
             code + "<mws-message-wrapper><div data-e2e-message-outgoing='true'>\(text("thanks"))</div></mws-message-wrapper>", []),
            ("attachment-only reply",
             code + "<mws-message-wrapper is-outgoing='true'>\(image)</mws-message-wrapper>", []),
            ("hidden outgoing wrapper",
             code + "<mws-message-wrapper is-outgoing='true' hidden>\(text("thanks"))</mws-message-wrapper>",
             ["Your PIN is 4312"]),
            ("reaction on the code",
             incoming(text("Your PIN is 4312") + "<mws-reaction>\u{1F44D}</mws-reaction>"), ["Your PIN is 4312"]),
            ("unsent draft", code + "<textarea>thanks</textarea>", ["Your PIN is 4312"]),
            ("new code after your reply",
             code + "<mws-message-wrapper is-outgoing='true'>\(text("thanks"))</mws-message-wrapper>"
                 + incoming(text("Your PIN is 7788")), ["Your PIN is 7788"]),
        ]
        let thread = "<mws-conversation-list-item><a href='/web/conversations/A' aria-selected='true'>Test</a></mws-conversation-list-item>"
        for item in cases {
            let markup = try XCTUnwrap(ReplyAutomation.jsonString(thread + item.html))
            let result = expectation(description: item.name)
            web.evaluateJavaScript("document.body.innerHTML = \(markup); \(ConversationCodePrompt.readScript)") { value, error in
                XCTAssertNil(error, item.name)
                let entries = (value as? [String: Any])?["messages"] as? [[String: Any]]
                XCTAssertEqual(entries?.compactMap { $0["text"] as? String }, item.expected, item.name)
                result.fulfill()
            }
            wait(for: [result], timeout: 5)
        }
        _ = delegate
    }

    func testGlobalShortcutCodeExpiresAtThreeMinutes() {
        let received = ContinuousClock.now
        let code = RecentVerificationCode(code: "4312", receivedAt: received)
        XCTAssertNil(code.freshValue(at: received.advanced(by: .seconds(-1))))
        XCTAssertEqual(code.freshValue(at: received.advanced(by: .seconds(179))), "4312")
        XCTAssertNil(code.freshValue(at: received.advanced(by: .seconds(180))))
    }

    func testPromptBackgroundStaysInsideBarDuringOversizedRedraw() throws {
        let bar = ConversationCodeBar(frame: NSRect(x: 0, y: 0, width: 160, height: 36))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 160, pixelsHigh: 120, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0
        ))
        let graphics = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = graphics
        let invalidated = NSRect(x: 0, y: 0, width: 160, height: 120)
        graphics.cgContext.clear(invalidated)

        bar.draw(invalidated)

        let paintedRows = (0..<120).filter { (bitmap.colorAt(x: 80, y: $0)?.alphaComponent ?? 0) > 0.9 }
        XCTAssertEqual(paintedRows.count, 36, "The invalidated conversation area must stay transparent")
    }

    func testRenderCopyPrompt() throws {
        guard let output = ProcessInfo.processInfo.environment["TEXTEM_CODE_PROMPT_SNAPSHOTS"] else {
            throw XCTSkip("Enable the prompt snapshot directory to render.")
        }
        _ = NSApplication.shared
        for (mode, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let bar = ConversationCodeBar(frame: NSRect(x: 0, y: 0, width: 920, height: 36))
            bar.update(title: "Verification code · 2 min. ago", reset: true)
            let window = NSWindow(contentRect: bar.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = bar
            bar.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            let bitmap = try XCTUnwrap(bar.bitmapImageRepForCachingDisplay(in: bar.bounds))
            bar.cacheDisplay(in: bar.bounds, to: bitmap)
            XCTAssertGreaterThan(bitmap.pixelsWide, 300)
            XCTAssertEqual(try XCTUnwrap(bitmap.colorAt(x: 2, y: 2)).alphaComponent, 1, accuracy: 0.01)
            let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            try data.write(to: URL(fileURLWithPath: output).appendingPathComponent("code-prompt-\(mode).png"))
            window.contentView = nil
        }
    }
}
