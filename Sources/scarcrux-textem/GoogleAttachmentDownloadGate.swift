import CryptoKit
import Foundation

/// One download per attachment click from the opaque Google Messages helper.
/// A changed helper fails closed until its new fingerprint is reviewed.
struct GoogleAttachmentDownloadGate {
    static let clickHandlerName = "textemAttachmentClick"
    private static let templateFingerprint = "7e55f27cd123f4de3b6529a77688901c973b0c0eb85c8817b2d0288dbc3f1cad"

    // WebKit selects srcdoc when both attributes are present. For the reviewed
    // helper only, select its byte-identical data URL so the native delegate
    // can authenticate the document. The frame and sandbox stay in place.
    static let selectVerifiedHelperSource = #"""
    (() => {
      if (location.origin !== 'https://messages.google.com' || !location.pathname.startsWith('/web/')) return;
      const prefix = 'data:text/html;charset=UTF-8;base64,';
      const selector = 'iframe[srcdoc][src^="' + prefix + '"]';
      const opaqueDownloadFrame = frame => frame.sandbox.contains('allow-scripts')
        && frame.sandbox.contains('allow-downloads') && !frame.sandbox.contains('allow-same-origin');

      async function verify(frame) {
        const src = frame.getAttribute('src');
        const html = frame.getAttribute('srcdoc');
        if (!src?.startsWith(prefix) || src.length > 8192 || !html || !opaqueDownloadFrame(frame)) return;
        try {
          const bytes = Uint8Array.from(atob(src.slice(prefix.length)), character => character.charCodeAt(0));
          if (new TextDecoder('utf-8', {fatal:true}).decode(bytes) !== html) return;
          const canonical = html.replace(
            /^(<!DOCTYPE html><body><input type="hidden" id="nonce" value=")[0-9.]{1,128}(" \/><script nonce=")[A-Za-z0-9+/=_-]{1,128}(">)/,
            '$1<N>$2<N>$3'
          );
          const hash = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(canonical));
          const fingerprint = Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, '0')).join('');
          if (fingerprint === '\#(templateFingerprint)' && frame.isConnected
              && frame.getAttribute('src') === src && frame.getAttribute('srcdoc') === html
              && opaqueDownloadFrame(frame)) {
            frame.removeAttribute('srcdoc');
          }
        } catch {}
      }

      function inspect(node) {
        if (node instanceof Element) {
          if (node.matches(selector)) verify(node);
          node.querySelectorAll(selector).forEach(verify);
        }
      }
      window.addEventListener('click', event => {
        if (!event.isTrusted) return;
        const isDownload = event.composedPath().some(node => node instanceof Element
          && ['aria-label', 'title', 'data-e2e-action'].some(key => /download/i.test(node.getAttribute(key) || '')));
        if (isDownload) window.webkit.messageHandlers.\#(clickHandlerName).postMessage(null);
      }, true);

      new MutationObserver(changes => {
        for (const change of changes) {
          if (change.type === 'attributes') {
            if (change.target.matches(selector)) verify(change.target);
          } else {
            change.addedNodes.forEach(inspect);
          }
        }
      }).observe(document, {subtree:true, childList:true, attributes:true, attributeFilter:['src','srcdoc','sandbox']});
      document.querySelectorAll(selector).forEach(verify);
    })();
    """#

    private let fixtureFingerprint: String?
    private var verifiedHelper: URL?
    private var authorization: (page: URL, expires: ContinuousClock.Instant)?

    init(helperFingerprint: String? = nil) {
        fixtureFingerprint = helperFingerprint
    }

    static func fingerprint(_ url: URL) -> String {
        fingerprint(Data(url.absoluteString.utf8))
    }

    private static func fingerprint(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    mutating func allowHelper(_ url: URL, page: URL?, fromMainMessages: Bool, intoChild: Bool,
                              locked: Bool) -> Bool {
        guard !locked, fromMainMessages, intoChild, let page, Self.isMessagesPage(page),
              matchesHelper(url) else { return false }
        verifiedHelper = url
        return true
    }

    mutating func armClick(page: URL?, locked: Bool, now: ContinuousClock.Instant = .now) {
        guard !locked, let page, Self.isMessagesPage(page) else { return }
        authorization = (page, now.advanced(by: .seconds(30)))
    }

    mutating func consumeBlob(_ url: URL, frame: URL?, page: URL?, fromOpaqueChild: Bool,
                               locked: Bool, now: ContinuousClock.Instant = .now) -> Bool {
        guard !locked, fromOpaqueChild, let page, Self.isMessagesPage(page),
              let authorization, authorization.page == page, now < authorization.expires,
              let frame, frame == verifiedHelper,
              url.absoluteString.hasPrefix("blob:null/"),
              UUID(uuidString: String(url.absoluteString.dropFirst("blob:null/".count))) != nil
        else { return false }
        self.authorization = nil
        return true
    }

    mutating func revokeClick() { authorization = nil }

    mutating func clear() {
        revokeClick()
        verifiedHelper = nil
    }

    private func matchesHelper(_ url: URL) -> Bool {
        let encoded = url.absoluteString
        guard url.scheme == "data", encoded.utf8.count <= 8_192 else { return false }
        if let fixtureFingerprint { return Self.fingerprint(url) == fixtureFingerprint }

        let prefix = "data:text/html;charset=UTF-8;base64,"
        guard encoded.hasPrefix(prefix),
              let data = Data(base64Encoded: String(encoded.dropFirst(prefix.count))),
              let html = String(data: data, encoding: .utf8),
              let messageNonce = html.range(
                of: #"^<!DOCTYPE html><body><input type="hidden" id="nonce" value="[0-9.]{1,128}" />"#,
                options: .regularExpression),
              let scriptNonce = html.range(
                of: #"^<script nonce="[A-Za-z0-9+/=_-]{1,128}">"#,
                options: .regularExpression, range: messageNonce.upperBound..<html.endIndex)
        else { return false }

        // Google generates both values for the live page. Every other byte
        // must match the reviewed template before WebKit can load the helper.
        let canonical = "<!DOCTYPE html><body><input type=\"hidden\" id=\"nonce\" value=\"<N>\" />"
            + "<script nonce=\"<N>\">" + html[scriptNonce.upperBound...]
        return Self.fingerprint(Data(canonical.utf8))
            == Self.templateFingerprint
    }

    private static func isMessagesPage(_ page: URL) -> Bool {
        WebNavigationPolicy.isAllowedBridgeOrigin(scheme: page.scheme ?? "", host: page.host ?? "")
            && page.pathComponents.dropFirst().first == "web"
    }
}
