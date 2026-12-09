import AppKit
import AVFoundation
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
    static let customDirectory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Sounds", isDirectory: true)
    private static let customPrefix = "Textem-"
    @MainActor private static var player: NSSound?

    enum ImportError: LocalizedError {
        case invalidClip

        var errorDescription: String? {
            "Choose a readable mono or stereo audio clip shorter than 30 seconds."
        }
    }

    static func importSound(from source: URL, into directory: URL = customDirectory) throws -> String {
        guard let input = try? AVAudioFile(forReading: source) else { throw ImportError.invalidClip }
        let format = input.processingFormat
        guard (1...2).contains(format.channelCount), (8_000...192_000).contains(format.sampleRate),
              input.length > 0, Double(input.length) < 30 * format.sampleRate,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.length))
        else { throw ImportError.invalidClip }
        try input.read(into: buffer)
        guard buffer.frameLength > 0 else { throw ImportError.invalidClip }

        let filename = customPrefix + UUID().uuidString + ".caf"
        let destination = directory.appendingPathComponent(filename)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        do {
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: format.channelCount,
                AVLinearPCMBitDepthKey: 16,
                AVLinearPCMIsFloatKey: false,
            ]
            let output = try AVAudioFile(forWriting: destination, settings: settings,
                                         commonFormat: format.commonFormat, interleaved: format.isInterleaved)
            try output.write(from: buffer)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return filename
    }

    static func customFile(_ name: String, in directory: URL = customDirectory) -> URL? {
        guard name.hasPrefix(customPrefix), name.hasSuffix(".caf"),
              UUID(uuidString: String(name.dropFirst(customPrefix.count).dropLast(4))) != nil
        else { return nil }
        let url = directory.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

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
    static func sound(for name: String, available: [String] = systemSounds(),
                      customDirectory: URL = customDirectory) -> UNNotificationSound? {
        switch name {
        case noneName: return nil
        case defaultName: return .default
        default:
            return available.contains(name) || customFile(name, in: customDirectory) != nil
                ? UNNotificationSound(named: UNNotificationSoundName(name)) : .default
        }
    }

    /// Plays a choice once, for the Settings preview.
    @MainActor static func preview(_ name: String) {
        player?.stop()
        player = nil
        switch name {
        case noneName: return
        case defaultName: NSSound.beep()
        default:
            if let url = customFile(name) {
                player = NSSound(contentsOf: url, byReference: false)
            } else {
                player = NSSound(named: NSSound.Name(name))
            }
            player?.play()
        }
    }
}
