import Foundation

// The web view carries a signed-in Google session and has no address bar, so
// navigation is an explicit trust boundary. A suffix such as "google.com" is
// not sufficient: attacker-controlled names like "notgoogle.com" also match.
enum WebNavigationPolicy {
    private static let embeddedDomains = [
        "google.com",
        "gstatic.com",
        "googleusercontent.com",
    ]

    static func isAllowedTopLevelURL(_ url: URL) -> Bool {
        if isEmptyAboutPage(url) { return true }
        // Only Messages and its account sign-in flow can own a window.
        // Embedded resources have a separate policy below.
        guard isHTTPS(url), url.user == nil, url.password == nil,
              url.port == nil || url.port == 443, let host = url.host?.lowercased() else { return false }
        // gds.google.com is a step of Google's own account sign-in.
        return host == "messages.google.com" || host == "accounts.google.com" || host == "gds.google.com"
    }

    /// Refused like any other address, but not worth a notice: Google's sign-in
    /// passes through it to sign in to YouTube, and succeeds without it.
    private static let quietlyRefusedHost = "accounts.youtube.com"

    /// The host to name when a window's page is refused, or nil when no notice
    /// is due: allowed pages, frames, link clicks (those open the browser) and
    /// the quietly refused sign-in step.
    static func blockedPageHost(_ url: URL, isEmbeddedFrame: Bool, userClicked: Bool) -> String? {
        guard !isEmbeddedFrame, !userClicked, isHTTPS(url), !isAllowedTopLevelURL(url) else { return nil }
        let host = url.host?.lowercased()
        return host == quietlyRefusedHost ? nil : host
    }

    static func isAllowedEmbeddedURL(_ url: URL) -> Bool {
        if isEmptyAboutPage(url) { return true }
        guard isHTTPS(url), let host = url.host?.lowercased() else { return false }
        return embeddedDomains.contains { Self.host(host, isWithin: $0) }
    }

    static func isAllowedBridgeOrigin(scheme: String, host: String) -> Bool {
        scheme.lowercased() == "https" && host.lowercased() == "messages.google.com"
    }

    private static func isHTTPS(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "https"
    }

    private static func isEmptyAboutPage(_ url: URL) -> Bool {
        url.scheme == "about" && url.absoluteString == "about:blank"
    }

    private static func host(_ host: String, isWithin domain: String) -> Bool {
        host == domain || host.hasSuffix(".\(domain)")
    }
}
