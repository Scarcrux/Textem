import XCTest
@testable import scarcrux_textem

final class WebNavigationPolicyTests: XCTestCase {
    func testAllowsGoogleTopLevelPagesOverHTTPS() {
        XCTAssertTrue(topLevelAllowed("https://messages.google.com/web/"))
        XCTAssertTrue(topLevelAllowed("https://accounts.google.com/signin"))
    }

    func testOnlyMessagesAndAccountsMayOwnTheWindow() {
        for host in ["google.com", "www.google.com", "sites.google.com", "docs.google.com",
                     "sub.accounts.google.com", "sub.messages.google.com", "messages.google.com:8443",
                     "user@accounts.google.com", "myaccount.google.com", "x.gds.google.com",
                     "gds.google.com.evil.example"] {
            XCTAssertFalse(topLevelAllowed("https://\(host)/"), host)
        }
        XCTAssertTrue(topLevelAllowed("https://gds.google.com/web/recoveryoptions"))
        XCTAssertTrue(topLevelAllowed("https://accounts.google.com:443/signin"))
        XCTAssertTrue(embeddedAllowed("https://www.google.com/recaptcha/"))
    }

    func testRefusedRedirectIsNamedForTheNotice() throws {
        func named(_ raw: String, frame: Bool = false, clicked: Bool = false) throws -> String? {
            WebNavigationPolicy.blockedPageHost(try XCTUnwrap(URL(string: raw)),
                                                isEmbeddedFrame: frame, userClicked: clicked)
        }
        XCTAssertEqual(try named("https://myaccount.google.com/security"), "myaccount.google.com")
        XCTAssertNil(try named("https://accounts.google.com/signin"))
        XCTAssertNil(try named("https://myaccount.google.com/", frame: true))
        XCTAssertNil(try named("https://myaccount.google.com/", clicked: true))
        XCTAssertNil(try named("mailto:someone@example.com"))
        // Sign-in passes through here and succeeds without it: no notice.
        XCTAssertNil(try named("https://accounts.youtube.com/accounts/SetSID"))
        XCTAssertFalse(WebNavigationPolicy.isAllowedTopLevelURL(
            try XCTUnwrap(URL(string: "https://accounts.youtube.com/accounts/SetSID"))))
        // Only that exact address is quiet.
        XCTAssertEqual(try named("https://www.youtube.com/"), "www.youtube.com")
        XCTAssertEqual(try named("https://accounts.youtube.com.example.com/"), "accounts.youtube.com.example.com")
    }

    func testResourceDomainsAreEmbeddedOnly() {
        XCTAssertTrue(embeddedAllowed("https://ssl.gstatic.com/example"))
        XCTAssertTrue(embeddedAllowed("https://lh3.googleusercontent.com/example"))
        XCTAssertFalse(topLevelAllowed("https://ssl.gstatic.com/example"))
        XCTAssertFalse(topLevelAllowed("https://lh3.googleusercontent.com/example"))
    }

    func testRejectsLookalikeDomains() {
        XCTAssertFalse(topLevelAllowed("https://evilgoogle.com/"))
        XCTAssertFalse(topLevelAllowed("https://google.com.example.org/"))
        XCTAssertFalse(embeddedAllowed("https://gstatic.com.example.org/"))
    }

    func testRejectsNonHTTPSAndExecutableSchemes() {
        XCTAssertFalse(topLevelAllowed("http://messages.google.com/web/"))
        XCTAssertFalse(topLevelAllowed("javascript:alert(1)"))
        XCTAssertFalse(topLevelAllowed("file:///tmp/example"))
    }

    func testAllowsOnlyEmptyAboutPage() {
        XCTAssertTrue(topLevelAllowed("about:blank"))
        XCTAssertFalse(topLevelAllowed("about:srcdoc"))
    }

    func testBridgeIsRestrictedToMessagesOrigin() {
        XCTAssertTrue(WebNavigationPolicy.isAllowedBridgeOrigin(
            scheme: "https", host: "messages.google.com"))
        XCTAssertFalse(WebNavigationPolicy.isAllowedBridgeOrigin(
            scheme: "https", host: "accounts.google.com"))
        XCTAssertFalse(WebNavigationPolicy.isAllowedBridgeOrigin(
            scheme: "http", host: "messages.google.com"))
    }

    func testAttachmentHelperAuthorizesOnlyOneOpaqueBlobOnTheSameTrustedPage() throws {
        let page = try XCTUnwrap(URL(string: "https://messages.google.com/web/conversations/test"))
        let otherPage = try XCTUnwrap(URL(string: "https://messages.google.com/web/conversations/other"))
        let helper = try XCTUnwrap(URL(string: "data:text/html,fixture"))
        let blob = try XCTUnwrap(URL(string: "blob:null/11111111-2222-3333-4444-555555555555"))
        let unrelatedFrame = try XCTUnwrap(URL(string: "about:blank"))
        let now = ContinuousClock.now
        var gate = GoogleAttachmentDownloadGate(helperFingerprint: GoogleAttachmentDownloadGate.fingerprint(helper))
        XCTAssertFalse(gate.allowHelper(helper, page: page, fromMainMessages: false, intoChild: true, locked: false))
        XCTAssertFalse(gate.allowHelper(helper, page: page, fromMainMessages: true, intoChild: false, locked: false))
        XCTAssertFalse(gate.allowHelper(helper, page: page, fromMainMessages: true, intoChild: true, locked: true))
        XCTAssertFalse(gate.allowHelper(URL(string: "data:text/html,changed")!, page: page, fromMainMessages: true, intoChild: true, locked: false))
        XCTAssertTrue(gate.allowHelper(helper, page: page, fromMainMessages: true, intoChild: true, locked: false))
        XCTAssertFalse(gate.consumeBlob(blob, frame: helper, page: page, fromOpaqueChild: true, locked: false, now: now))
        gate.armClick(page: page, locked: false, now: now)
        XCTAssertFalse(gate.consumeBlob(blob, frame: unrelatedFrame, page: page, fromOpaqueChild: true, locked: false, now: now))
        XCTAssertFalse(gate.consumeBlob(blob, frame: helper, page: otherPage, fromOpaqueChild: true, locked: false, now: now))
        XCTAssertFalse(gate.consumeBlob(blob, frame: helper, page: page, fromOpaqueChild: false, locked: false, now: now))
        XCTAssertFalse(gate.consumeBlob(blob, frame: helper, page: page, fromOpaqueChild: true, locked: true, now: now))
        XCTAssertTrue(gate.consumeBlob(blob, frame: helper, page: page, fromOpaqueChild: true, locked: false, now: now))
        XCTAssertFalse(gate.consumeBlob(blob, frame: helper, page: page, fromOpaqueChild: true, locked: false, now: now))
        gate.armClick(page: page, locked: false, now: now)
        XCTAssertTrue(gate.consumeBlob(blob, frame: helper, page: page, fromOpaqueChild: true, locked: false, now: now))
        gate.armClick(page: page, locked: false, now: now)
        XCTAssertFalse(gate.consumeBlob(blob, frame: helper, page: page, fromOpaqueChild: true, locked: false, now: now.advanced(by: .seconds(31))))
        gate.clear()
        gate.armClick(page: page, locked: false, now: now)
        XCTAssertFalse(gate.consumeBlob(blob, frame: helper, page: page, fromOpaqueChild: true, locked: false, now: now))
    }

    private func topLevelAllowed(_ raw: String) -> Bool {
        guard let url = URL(string: raw) else { return false }
        return WebNavigationPolicy.isAllowedTopLevelURL(url)
    }

    private func embeddedAllowed(_ raw: String) -> Bool {
        guard let url = URL(string: raw) else { return false }
        return WebNavigationPolicy.isAllowedEmbeddedURL(url)
    }
}
