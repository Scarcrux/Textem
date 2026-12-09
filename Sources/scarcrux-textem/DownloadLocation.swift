import Foundation

// Where files saved from Google Messages (photos, attachments) go.
enum DownloadLocation: String, CaseIterable {
    case downloads
    case ask
    case folder

    var title: String {
        switch self {
        case .downloads: "Downloads"
        case .ask: "Ask each time"
        case .folder: "Other folder"
        }
    }

    static var downloadsDirectory: URL {
        FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
    }

    /// The folder to save into without asking, or nil when the person is
    /// asked. A chosen folder that no longer exists falls back to Downloads
    /// rather than failing the download.
    static func folder(for location: DownloadLocation, chosen: String?,
                       fileManager: FileManager = .default) -> URL? {
        switch location {
        case .ask: return nil
        case .downloads: return downloadsDirectory
        case .folder:
            var isDirectory: ObjCBool = false
            if let chosen, fileManager.fileExists(atPath: chosen, isDirectory: &isDirectory), isDirectory.boolValue {
                return URL(fileURLWithPath: chosen, isDirectory: true)
            }
            return downloadsDirectory
        }
    }

    /// A safe file name from a page-suggested one: no path components, no
    /// leading dots (hidden files), never empty.
    static func sanitizedName(_ suggested: String) -> String {
        var name = suggested
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        return name.isEmpty ? "Download" : name
    }

    /// `folder/name`, or `name 2.ext`, `name 3.ext`... when taken, so a save
    /// never overwrites an existing file.
    static func uniqueDestination(for suggested: String, in folder: URL,
                                  reserved: Set<URL> = [],
                                  fileManager: FileManager = .default) -> URL {
        let name = sanitizedName(suggested)
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var n = 2
        while reserved.contains(candidate) || fileManager.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)")
            n += 1
        }
        return candidate
    }
}
