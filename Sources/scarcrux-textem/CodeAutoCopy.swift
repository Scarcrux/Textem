import AppKit

// Opt-in: copy a verification code as soon as it arrives, then clear it from
// the clipboard after `lifetime` if nothing else was copied meanwhile. Off by
// default because any app can read the clipboard; the clear and the
// concealed/transient markers (CodeClipboard) limit how long and where the
// code lingers. Never runs while Textem is locked, since that would hand out a
// code the lock is meant to protect.
@MainActor
final class CodeAutoCopy {
    static let shared = CodeAutoCopy()
    static let defaultLifetime: Duration = .seconds(60)

    private let pasteboard: NSPasteboard
    private let lifetime: Duration
    private var clearTask: Task<Void, Never>?

    init(pasteboard: NSPasteboard = .general, lifetime: Duration = CodeAutoCopy.defaultLifetime) {
        self.pasteboard = pasteboard
        self.lifetime = lifetime
    }

    /// Copies `code` if enabled and unlocked; returns whether it did.
    @discardableResult
    func received(_ code: String, enabled: Bool, locked: Bool) -> Bool {
        guard enabled, !locked else { return false }
        CodeClipboard.copy(code, to: pasteboard)
        let ours = pasteboard.changeCount
        clearTask?.cancel()
        clearTask = Task { [pasteboard, lifetime] in
            try? await Task.sleep(for: lifetime)
            guard !Task.isCancelled else { return }
            // Something else was copied since: it's the person's, keep it.
            if pasteboard.changeCount == ours { pasteboard.clearContents() }
        }
        return true
    }
}
