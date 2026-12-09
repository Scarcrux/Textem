import AppKit
import OSLog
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
    // Record the handoff without logging URLs, filenames, or folder paths.
    static let log = Logger(subsystem: "com.scarcrux.textem", category: "downloads")

    private struct PendingFile {
        let destination: URL
        let stagingDirectory: URL

        var stagedFile: URL { stagingDirectory.appendingPathComponent("download") }
    }

    private var sources: [ObjectIdentifier: URL] = [:]
    private var pendingFiles: [ObjectIdentifier: PendingFile] = [:]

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
        Self.log.notice("WebKit created a download")
        download.delegate = self
        if let url = download.originalRequest?.url { sources[ObjectIdentifier(download)] = url }
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String) async -> URL? {
        guard !AppLock.shared.isLocked, !OfflineMode.enabled else {
            Self.log.notice("Destination skipped because Textem is locked or offline")
            return nil
        }
        let location = Preferences.downloadLocation
        let destination: URL?
        if let folder = DownloadLocation.folder(for: location, chosen: Preferences.downloadFolder) {
            destination = DownloadLocation.uniqueDestination(for: suggestedFilename, in: folder,
                                                            reserved: Set(pendingFiles.values.map(\.destination)))
        } else {
            destination = await ask(suggestedFilename, window: download.webView?.window)
        }
        guard !AppLock.shared.isLocked, !OfflineMode.enabled else {
            Self.log.notice("Destination revoked because Textem is locked or offline")
            return nil
        }
        Self.log.notice("Destination requested mode=\(location.rawValue, privacy: .public) assigned=\(destination != nil, privacy: .public)")
        guard let destination else { return nil }
        // WebKit can stall without a terminal callback when given a path in
        // Desktop. Let it write to an app-created temporary directory and have
        // Textem perform the final move with the app's folder access.
        let stagingDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("Textem-download-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
        } catch {
            Self.log.error("Could not create download staging directory")
            return nil
        }
        let pending = PendingFile(destination: destination, stagingDirectory: stagingDirectory)
        pendingFiles[ObjectIdentifier(download)] = pending
        return pending.stagedFile
    }

    func downloadDidFinish(_ download: WKDownload) {
        let id = ObjectIdentifier(download)
        defer { cleanUp(id) }
        guard let pending = pendingFiles[id] else {
            Self.log.error("WebKit finished without a recorded destination")
            return
        }
        Self.log.notice("WebKit finished; staged file exists=\(FileManager.default.fileExists(atPath: pending.stagedFile.path), privacy: .public)")
        Self.quarantine(pending.stagedFile, source: sources[id])
        do {
            // moveItem refuses an existing destination, including a file
            // created by another app after Textem chose the download name.
            try FileManager.default.moveItem(at: pending.stagedFile, to: pending.destination)
        } catch {
            Self.log.error("Final download move failed code=\((error as NSError).code, privacy: .public)")
            return
        }
        Self.log.notice("Download saved")
        // Bounces the Dock's Downloads stack, as Safari's downloads do.
        DistributedNotificationCenter.default().post(
            name: Notification.Name("com.apple.DownloadFileFinished"), object: pending.destination.path)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        let id = ObjectIdentifier(download)
        cleanUp(id)
        let error = error as NSError
        let domain = [NSCocoaErrorDomain, NSURLErrorDomain, NSPOSIXErrorDomain, WKError.errorDomain]
            .contains(error.domain) ? error.domain : "other"
        Self.log.error("WebKit download failed domain=\(domain, privacy: .public) code=\(error.code, privacy: .public)")
    }

    private func cleanUp(_ id: ObjectIdentifier) {
        sources[id] = nil
        if let pending = pendingFiles.removeValue(forKey: id) {
            try? FileManager.default.removeItem(at: pending.stagingDirectory)
        }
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
