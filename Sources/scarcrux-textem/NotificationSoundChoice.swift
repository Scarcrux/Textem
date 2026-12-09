import AppKit
import UserNotifications

// The sound Textem's message notifications play. "default" is the macOS alert
// sound (the previous fixed behaviour), "none" is silent, and anything else is
// the name of a sound in /System/Library/Sounds. The system still decides
// whether sound plays at all (Notifications settings, Focus), because the
// sound is attached to the notification rather than played by Textem.
enum NotificationSoundChoice {
    static let defaultName = "default"
    static let noneName = "none"
    static let systemDirectory = URL(fileURLWithPath: "/System/Library/Sounds", isDirectory: true)

    /// Sound names available on this Mac, sorted, without extensions.
    static func systemSounds(in directory: URL = systemDirectory) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files
            .filter { ["aiff", "aif", "caf", "wav"].contains(($0 as NSString).pathExtension.lowercased()) }
            .map { ($0 as NSString).deletingPathExtension }
            .sorted()
    }

    /// The notification sound for a stored choice. An unknown name (a sound
    /// removed in a later macOS) falls back to the default rather than silence.
    static func sound(for name: String, available: [String] = systemSounds()) -> UNNotificationSound? {
        switch name {
        case noneName: return nil
        case defaultName: return .default
        default:
            return available.contains(name) ? UNNotificationSound(named: UNNotificationSoundName(name)) : .default
        }
    }

    /// Plays a choice once, for the Settings preview.
    @MainActor static func preview(_ name: String) {
        switch name {
        case noneName: return
        case defaultName: NSSound.beep()
        default: NSSound(named: NSSound.Name(name))?.play()
        }
    }
}
