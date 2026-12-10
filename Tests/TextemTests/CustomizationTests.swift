import AppKit
import AVFoundation
import UserNotifications
import WebKit
import XCTest
@testable import scarcrux_textem

// Settings added for 1.0b8: notification sound, Dock bounce, App Lock timeout,
// download location and opt-in code auto-copy.
@MainActor
final class CustomizationTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    // MARK: Notification sound

    func testSoundChoices() throws {
        XCTAssertNil(NotificationSoundChoice.sound(for: "none", available: ["Glass"]))
        XCTAssertEqual(NotificationSoundChoice.sound(for: "default", available: ["Glass"]), .default)
        XCTAssertEqual(NotificationSoundChoice.sound(for: "Glass", available: ["Glass"]),
                       UNNotificationSound(named: UNNotificationSoundName("Glass")))
        XCTAssertEqual(NotificationSoundChoice.sound(for: "Removed", available: ["Glass"]), .default,
                       "a sound missing on this Mac falls back to the default, not silence")
    }

    func testSystemSoundsListsSoundFilesOnly() throws {
        let dir = try temporaryDirectory()
        for name in ["Ping.aiff", "Glass.aiff", "notes.txt", ".DS_Store"] {
            FileManager.default.createFile(atPath: dir.appendingPathComponent(name).path, contents: Data())
        }
        XCTAssertEqual(NotificationSoundChoice.systemSounds(in: dir), ["Glass", "Ping"])
    }

    func testCustomSoundImportKeepsAPlayableCopyAndRejectsLongClips() throws {
        let directory = try temporaryDirectory()
        let sounds = directory.appendingPathComponent("Library/Sounds", isDirectory: true)
        func fixture(_ name: String, frames: AVAudioFrameCount) throws -> URL {
            let url = directory.appendingPathComponent(name)
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 8_000, channels: 1))
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
            buffer.frameLength = frames
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
            return url
        }
        let clip = try fixture("fixture.caf", frames: 2_000)
        let name = try NotificationSoundChoice.importSound(from: clip, into: sounds)
        try FileManager.default.removeItem(at: clip)
        let saved = try AVAudioFile(forReading: sounds.appendingPathComponent(name))
        XCTAssertEqual(saved.length, 2_000)
        XCTAssertEqual(NotificationSoundChoice.sound(for: name, available: [], customDirectory: sounds),
                       UNNotificationSound(named: UNNotificationSoundName(name)))
        let long = try fixture("long.caf", frames: 240_000)
        XCTAssertThrowsError(try NotificationSoundChoice.importSound(from: long, into: sounds))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: sounds.path), [name])
        XCTAssertEqual(NotificationSoundChoice.sound(for: "../fixture.caf", available: [], customDirectory: sounds), .default)
    }

    // MARK: Dock bounce

    func testDockBounceRequests() {
        XCTAssertNil(DockBounce.off.request(newMessages: 1, appActive: false, menuBarOnly: false))
        XCTAssertEqual(DockBounce.once.request(newMessages: 1, appActive: false, menuBarOnly: false), .informationalRequest)
        XCTAssertEqual(DockBounce.untilOpened.request(newMessages: 2, appActive: false, menuBarOnly: false), .criticalRequest)
        XCTAssertNil(DockBounce.untilOpened.request(newMessages: 0, appActive: false, menuBarOnly: false))
        XCTAssertNil(DockBounce.untilOpened.request(newMessages: 1, appActive: true, menuBarOnly: false))
        XCTAssertNil(DockBounce.untilOpened.request(newMessages: 1, appActive: false, menuBarOnly: true))
    }

    // MARK: App Lock timeout

    func testLockTimeoutDefaultsPersistsAndRejectsUnknownValues() {
        let suite = "textem-tests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(AppLock(defaults: defaults).awayMinutes, 5)
        let lock = AppLock(defaults: defaults)
        lock.awayMinutes = 15
        XCTAssertEqual(AppLock(defaults: defaults).awayMinutes, 15)
        defaults.set(7, forKey: "lockAwayMinutes")
        XCTAssertEqual(AppLock(defaults: defaults).awayMinutes, 5)
    }

    // MARK: Auto-copy

    private func scratchPasteboard() -> NSPasteboard {
        let board = NSPasteboard(name: NSPasteboard.Name("textem-test-\(UUID().uuidString)"))
        addTeardownBlock { board.releaseGlobally() }
        return board
    }

    func testAutoCopyIsOffByDefaultAndNeverWhileLocked() {
        let board = scratchPasteboard()
        let copier = CodeAutoCopy(pasteboard: board, lifetime: .seconds(60))
        XCTAssertFalse(copier.received("482913", enabled: false, locked: false))
        XCTAssertFalse(copier.received("482913", enabled: true, locked: true))
        XCTAssertNil(board.string(forType: .string))
    }

    func testAutoCopyCopiesConcealedAndClearsAfterLifetime() async throws {
        let board = scratchPasteboard()
        let copier = CodeAutoCopy(pasteboard: board, lifetime: .milliseconds(100))
        XCTAssertTrue(copier.received("482913", enabled: true, locked: false))
        XCTAssertEqual(board.string(forType: .string), "482913")
        XCTAssertTrue(board.types?.contains(CodeClipboard.concealed) == true)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(board.string(forType: .string), "the code must be cleared after its lifetime")
    }

    func testAutoCopyKeepsSomethingCopiedAfterIt() async throws {
        let board = scratchPasteboard()
        let copier = CodeAutoCopy(pasteboard: board, lifetime: .milliseconds(100))
        copier.received("482913", enabled: true, locked: false)
        board.clearContents()
        board.setString("my own text", forType: .string)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(board.string(forType: .string), "my own text")
    }

    // MARK: Downloads

    func testControllerHandlesWebKitContextMenuDownloads() {
        let controller = WebViewController(accountID: UUID(), dataStore: .nonPersistent())
        XCTAssertTrue(controller.responds(to: NSSelectorFromString("_webView:contextMenuDidCreateDownload:")))
    }

    func testDownloadNamesAreSafeAndNeverOverwrite() throws {
        XCTAssertEqual(DownloadLocation.sanitizedName("../../etc/passwd"), "-..-etc-passwd")
        XCTAssertEqual(DownloadLocation.sanitizedName(".hidden"), "hidden")
        XCTAssertEqual(DownloadLocation.sanitizedName("  "), "Download")
        let dir = try temporaryDirectory()
        XCTAssertEqual(DownloadLocation.uniqueDestination(for: "photo.jpg", in: dir).lastPathComponent, "photo.jpg")
        FileManager.default.createFile(atPath: dir.appendingPathComponent("photo.jpg").path, contents: Data())
        FileManager.default.createFile(atPath: dir.appendingPathComponent("photo 2.jpg").path, contents: Data())
        XCTAssertEqual(DownloadLocation.uniqueDestination(for: "photo.jpg", in: dir).lastPathComponent, "photo 3.jpg")
        let inProgress = dir.appendingPathComponent("photo 3.jpg")
        XCTAssertEqual(DownloadLocation.uniqueDestination(for: "photo.jpg", in: dir, reserved: [inProgress]).lastPathComponent,
                       "photo 4.jpg")
    }

    func testDownloadFolderChoice() throws {
        let dir = try temporaryDirectory()
        XCTAssertNil(DownloadLocation.folder(for: .ask, chosen: dir.path))
        XCTAssertEqual(DownloadLocation.folder(for: .folder, chosen: dir.path)?.standardizedFileURL.path,
                       dir.standardizedFileURL.path)
        XCTAssertEqual(DownloadLocation.folder(for: .folder, chosen: "/no/such/folder"), DownloadLocation.downloadsDirectory)
        XCTAssertEqual(DownloadLocation.folder(for: .downloads, chosen: dir.path), DownloadLocation.downloadsDirectory)
    }

    func testOnlyTheMessagesPageMayStartADownload() {
        let blob = URL(string: "blob:https://messages.google.com/1234")!
        let image = URL(string: "https://lh3.googleusercontent.com/photo")!
        XCTAssertTrue(DownloadController.allowsDownload(url: blob, sourceScheme: "https", sourceHost: "messages.google.com", locked: false))
        XCTAssertTrue(DownloadController.allowsDownload(url: image, sourceScheme: "https", sourceHost: "messages.google.com", locked: false))
        XCTAssertFalse(DownloadController.allowsDownload(url: blob, sourceScheme: "https", sourceHost: "messages.google.com", locked: true))
        XCTAssertFalse(DownloadController.allowsDownload(url: blob, sourceScheme: "https", sourceHost: "evil.example", locked: false))
        XCTAssertFalse(DownloadController.allowsDownload(url: URL(string: "https://evil.example/x.dmg")!,
                                                         sourceScheme: "https", sourceHost: "messages.google.com", locked: false))
        XCTAssertFalse(DownloadController.allowsDownload(url: URL(string: "file:///etc/passwd")!,
                                                         sourceScheme: "https", sourceHost: "messages.google.com", locked: false))
        XCTAssertTrue(DownloadController.responseIsDownload(canShowMIMEType: false, contentDisposition: nil))
        XCTAssertTrue(DownloadController.responseIsDownload(canShowMIMEType: true, contentDisposition: "attachment; filename=a.jpg"))
        XCTAssertFalse(DownloadController.responseIsDownload(canShowMIMEType: true, contentDisposition: "inline"))
    }

    // The real WebKit path: a page download (an <a download> of a blob, the
    // shape a "Download" button takes) under the messages.google.com origin,
    // decided by the same policy and saved by the controller. No window.
    private final class Navigator: NSObject, WKNavigationDelegate {
        var decisions: [Bool] = []
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            guard action.shouldPerformDownload, let url = action.request.url else { decisionHandler(.allow); return }
            let origin = action.sourceFrame.securityOrigin
            let allowed = DownloadController.allowsDownload(url: url, sourceScheme: origin.protocol,
                                                             sourceHost: origin.host, locked: false)
            decisions.append(allowed)
            decisionHandler(allowed ? .download : .cancel)
        }
        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            MainActor.assumeIsolated { DownloadController.shared.adopt(download) }
        }
    }

    func testPageDownloadIsSavedToTheChosenFolderAndQuarantined() async throws {
        let dir = try temporaryDirectory()
        let previous = (Preferences.downloadLocation, Preferences.downloadFolder)
        Preferences.downloadLocation = .folder
        Preferences.downloadFolder = dir.path
        defer { Preferences.downloadLocation = previous.0; Preferences.downloadFolder = previous.1 }

        let navigator = Navigator()
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: config)
        webView.navigationDelegate = navigator
        let html = """
        <html><body><script>
        function save() {
          var a = document.createElement('a');
          a.href = URL.createObjectURL(new Blob(['fixture-bytes'], {type: 'image/png'}));
          a.download = 'photo.png'; document.body.appendChild(a); a.click();
        }
        </script></body></html>
        """
        webView.loadHTMLString(html, baseURL: VMHarness.fixtureBaseURL)
        let saved = dir.appendingPathComponent("photo.png")
        var deadline = Date().addingTimeInterval(5)
        while webView.isLoading && Date() < deadline { try await Task.sleep(for: .milliseconds(50)) }
        _ = try await webView.evaluateJavaScript("save()")
        deadline = Date().addingTimeInterval(10)
        while (try? Data(contentsOf: saved)) != Data("fixture-bytes".utf8) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertEqual(navigator.decisions, [true], "the page's download must be decided as an allowed download")
        XCTAssertEqual(try? Data(contentsOf: saved), Data("fixture-bytes".utf8))
        // Quarantine is set on finish, right after the bytes land.
        deadline = Date().addingTimeInterval(3)
        var quarantine: [String: Any]?
        while quarantine == nil && Date() < deadline {
            quarantine = try? saved.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties
            if quarantine == nil { try await Task.sleep(for: .milliseconds(100)) }
        }
        XCTAssertEqual(quarantine?[kLSQuarantineAgentNameKey as String] as? String, "Textem")
    }

    #if DEBUG
    func testObservedGoogleHelperHandshake() async throws {
        guard let fixture = ProcessInfo.processInfo.environment["TEXTEM_OBSERVED_HELPER"] else {
            throw XCTSkip("Supply the private static helper fixture to run this check.")
        }
        let helper = try XCTUnwrap(URL(string: String(contentsOfFile: fixture, encoding: .utf8)))
        XCTAssertEqual(GoogleAttachmentDownloadGate.fingerprint(helper),
                       "89a5c36a90a7bad5a5ef3c24924efb72c1817056a22d8e07c975af2c8a24f3d9")
        let prefix = "data:text/html;charset=UTF-8;base64,"
        let data = try XCTUnwrap(Data(base64Encoded: String(helper.absoluteString.dropFirst(prefix.count))))
        let html = try XCTUnwrap(String(data: data, encoding: .utf8))
        let rotated = html
            .replacingOccurrences(of: #"id="nonce" value="[0-9.]+"#, with: #"id="nonce" value="1.2.3"#,
                                  options: .regularExpression)
            .replacingOccurrences(of: #"<script nonce="[A-Za-z0-9+/=_-]+"#, with: #"<script nonce="fixtureNonce"#,
                                  options: .regularExpression)
        func helperURL(_ document: String) throws -> URL {
            try XCTUnwrap(URL(string: prefix + Data(document.utf8).base64EncodedString()))
        }
        let rotatedURL = try helperURL(rotated)
        let tamperedURL = try helperURL(rotated.replacingOccurrences(of: "new MessageChannel", with: "new OtherChannel"))
        XCTAssertNotEqual(rotatedURL, helper)
        XCTAssertNotEqual(tamperedURL, rotatedURL)
        var gate = GoogleAttachmentDownloadGate()
        XCTAssertTrue(gate.allowHelper(rotatedURL, page: VMHarness.fixtureBaseURL,
                                       fromMainMessages: true, intoChild: true, locked: false))
        XCTAssertFalse(gate.allowHelper(tamperedURL, page: VMHarness.fixtureBaseURL,
                                        fromMainMessages: true, intoChild: true, locked: false))
        let controller = WebViewController(accountID: UUID(), dataStore: .nonPersistent(),
                                           initialURL: URL(string: "about:blank"))
        _ = controller.view
        let production = try XCTUnwrap(controller.harnessWebView)
        let cases = [
            ("stock", WKWebView(), "", nil as String?, "executed"),
            ("textem", production, "", nil, "executed"),
            ("stock-srcdoc", WKWebView(), "", rotated, "executed"),
            ("textem-srcdoc", production, "", rotated, "executed"),
            ("textem-mismatched-srcdoc", production, "", "", "no-handshake"),
            ("textem-csp", production, #"<meta http-equiv="Content-Security-Policy" content="frame-src 'none'">"#, nil, "frame-src")
        ]
        for (label, web, head, srcdoc, expected) in cases {
            web.loadHTMLString("<html><head>\(head)</head><body id=\"helper-probe-fixture\">Fixture</body></html>", baseURL: VMHarness.fixtureBaseURL)
            for _ in 0..<80 {
                if !web.isLoading,
                   (try? await web.evaluateJavaScript("document.body?.id")) as? String == "helper-probe-fixture" { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            _ = try await web.callAsyncJavaScript("""
                window.textemHelperProbeResult = 'no-handshake';
                addEventListener('securitypolicyviolation', event => {
                   window.textemHelperProbeResult = event.effectiveDirective;
                });
                const frame = document.createElement('iframe');
                frame.sandbox = 'allow-scripts allow-downloads';
                addEventListener('message', event => {
                   if (event.source !== frame.contentWindow || event.origin !== 'null' || event.ports.length !== 1) return;
                   window.textemHelperProbeResult = 'handshake';
                   const reply = new MessageChannel();
                   reply.port1.onmessage = e => {
                     window.textemHelperProbeResult = e.data?.result === 17 ? 'executed' : 'execution-error';
                   };
                   event.ports[0].postMessage({paramNames:[],code:'return 17;',values:[]},[reply.port2]);
                });
                frame.src = helper;
                if (srcdoc !== null) frame.srcdoc = srcdoc;
                document.body.appendChild(frame);
                """, arguments: ["helper": rotatedURL.absoluteString, "srcdoc": srcdoc.map { $0 as Any } ?? NSNull()], in: nil, contentWorld: .page)
            var outcome = ""
            for _ in 0..<30 {
                outcome = (try await web.evaluateJavaScript("window.textemHelperProbeResult")) as? String ?? "unavailable"
                if outcome == expected || outcome == "execution-error" { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            print("OBSERVED_HELPER \(label) \(outcome) fixture=\(web.url == VMHarness.fixtureBaseURL)")
            XCTAssertEqual(outcome, expected, label)
        }
    }
    func testMatchedHelperSavesAnOpaqueAttachmentThroughProductionDelegate() async throws {
        let folder = try temporaryDirectory()
        let previous = (Preferences.downloadLocation, Preferences.downloadFolder)
        Preferences.downloadLocation = .folder
        Preferences.downloadFolder = folder.path
        defer { Preferences.downloadLocation = previous.0; Preferences.downloadFolder = previous.1 }
        let contents = """
        <body><script>
        function save() {
            const link = document.createElement('a');
            link.href = URL.createObjectURL(new Blob(['fixture-attachment']));
            link.download = 'attachment.txt';
            document.body.appendChild(link);
            link.click();
        }
        addEventListener('message', event => { if (event.data === 'save-fixture') save(); });
        save();
        </script></body>
        """
        let helper = try XCTUnwrap(URL(string: "data:text/html;base64," + Data(contents.utf8).base64EncodedString()))
        let gate = GoogleAttachmentDownloadGate(helperFingerprint: GoogleAttachmentDownloadGate.fingerprint(helper))
        let controller = WebViewController(accountID: UUID(), dataStore: .nonPersistent(),
                                           initialURL: URL(string: "about:blank"), attachmentDownloadGate: gate)
        _ = controller.view
        let web = try XCTUnwrap(controller.harnessWebView)
        web.loadHTMLString("<html><body>Fixture</body></html>", baseURL: VMHarness.fixtureBaseURL)
        for _ in 0..<80 {
            if !web.isLoading, web.url?.host == "messages.google.com" { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        func armClick() async throws {
            _ = try await web.evaluateJavaScript(
                "window.webkit.messageHandlers.textemAttachmentClick.postMessage(null)",
                in: nil, in: .defaultClient
            )
        }
        try await armClick()
        _ = try await web.callAsyncJavaScript("""
            const frame = document.createElement('iframe');
            frame.sandbox = 'allow-scripts allow-downloads';
            frame.src = helper;
            document.body.appendChild(frame);
            """, arguments: ["helper": helper.absoluteString], in: nil, contentWorld: .page)
        let saved = folder.appendingPathComponent("attachment.txt")
        for _ in 0..<80 {
            if (try? Data(contentsOf: saved)) == Data("fixture-attachment".utf8) { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(try? Data(contentsOf: saved), Data("fixture-attachment".utf8))
        XCTAssertNotNil(try saved.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties)
        let saveAgain = "document.querySelector('iframe').contentWindow.postMessage('save-fixture', '*')"
        _ = try await web.evaluateJavaScript("""
            const untrusted = document.createElement('button');
            untrusted.title = 'Download file attachment';
            document.body.appendChild(untrusted);
            untrusted.click();
            """)
        _ = try await web.evaluateJavaScript(saveAgain)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).count, 1,
                       "A page-script click cannot authorize another save")

        try await armClick()
        _ = try await web.evaluateJavaScript(saveAgain)
        for _ in 0..<40 {
            if try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 2)
        for file in files {
            XCTAssertEqual(try Data(contentsOf: file), Data("fixture-attachment".utf8))
        }
    }
    #endif
}
