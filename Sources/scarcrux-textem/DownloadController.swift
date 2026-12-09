import AppKit
import WebKit

// Saves files the Messages page downloads (a photo's Download button, an
// attachment). Before this, Textem had no download handling: a download link
// was treated as a navigation and blocked or handed to another app.
//
// Only the messages.google.com page may start a download, only while Textem is
// unlocked, and saved files are quarantined like a browser download so
// Gatekeeper checks anything executable before it opens.
@MainActor
final class DownloadController: NSObject, WKDownloadDelegate {
    static let shared = DownloadController()

    private var sources: [ObjectIdentifier: URL] = [:]
    private var destinations: [ObjectIdentifier: URL] = [:]

    /// Whether a navigation the page marked as a download may become one.
    static func allowsDownload(url: URL, sourceScheme: String?, sourceHost: String?, locked: Bool) -> Bool {
        guard !locked, let scheme = sourceScheme, let host = sourceHost,
              WebNavigationPolicy.isAllowedBridgeOrigin(scheme: scheme, host: host) else { return false }
        switch url.scheme?.lowercased() {
        case "blob", "data": return true
        case "https": return WebNavigationPolicy.isAllowedEmbeddedURL(url)
        default: return false
        }
    }

    /// A response WebKit can't display, or one the server marked as an
    /// attachment, is saved rather than shown.
    static func responseIsDownload(canShowMIMEType: Bool, contentDisposition: String?) -> Bool {
        if !canShowMIMEType { return true }
        return contentDisposition?.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("attachment") == true
    }

    func adopt(_ download: WKDownload) {
        download.delegate = self
        if let url = download.originalRequest?.url { sources[ObjectIdentifier(download)] = url }
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        guard !AppLock.shared.isLocked, !OfflineMode.enabled else { return nil }
        let location = Preferences.downloadLocation
        let destination: URL?
        if let folder = DownloadLocation.folder(for: location, chosen: Preferences.downloadFolder) {
            destination = DownloadLocation.uniqueDestination(for: suggestedFilename, in: folder,
                                                            reserved: Set(destinations.values))
        } else {
            destination = await ask(suggestedFilename, window: download.webView?.window)
        }
        guard !AppLock.shared.isLocked, !OfflineMode.enabled else { return nil }
        if let destination { destinations[ObjectIdentifier(download)] = destination }
        return destination
    }

    func downloadDidFinish(_ download: WKDownload) {
        let id = ObjectIdentifier(download)
        defer { sources[id] = nil; destinations[id] = nil }
        guard let file = destinations[id] else { return }
        Self.quarantine(file, source: sources[id])
        // Bounces the Dock's Downloads stack, as Safari's downloads do.
        DistributedNotificationCenter.default().post(
            name: Notification.Name("com.apple.DownloadFileFinished"), object: file.path)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let id = ObjectIdentifier(download)
        sources[id] = nil; destinations[id] = nil
        NSLog("[Textem] download failed: %@", error.localizedDescription)
    }

    private func ask(_ suggested: String, window: NSWindow?) async -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = DownloadLocation.sanitizedName(suggested)
        panel.directoryURL = DownloadLocation.downloadsDirectory
        let response: NSApplication.ModalResponse
        if let window {
            response = await panel.beginSheetModal(for: window)
        } else {
            response = panel.runModal()
        }
        return response == .OK ? panel.url : nil
    }

    static func quarantine(_ file: URL, source: URL?) {
        var properties: [String: Any] = [
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
            kLSQuarantineAgentNameKey as String: "Textem",
        ]
        // blob: and data: URLs say nothing useful and data: can be huge.
        if let source, source.scheme?.lowercased() == "https" {
            properties[kLSQuarantineDataURLKey as String] = source
        }
        var url = file
        var values = URLResourceValues()
        values.quarantineProperties = properties
        try? url.setResourceValues(values)
    }
}
