import AppKit

// Whether a new message bounces Textem's Dock icon while Textem is in the
// background. Off by default, which is the behaviour before this setting.
enum DockBounce: String, CaseIterable {
    case off
    case once
    case untilOpened

    var title: String {
        switch self {
        case .off: "Off"
        case .once: "Once"
        case .untilOpened: "Until I open Textem"
        }
    }

    /// The attention request for a new message, or nil when none is due: the
    /// setting is off, Textem is frontmost (macOS ignores the request then
    /// anyway), or there's no Dock icon to bounce.
    func request(newMessages: Int, appActive: Bool, menuBarOnly: Bool) -> NSApplication.RequestUserAttentionType? {
        guard newMessages > 0, !appActive, !menuBarOnly else { return nil }
        switch self {
        case .off: return nil
        case .once: return .informationalRequest
        case .untilOpened: return .criticalRequest
        }
    }
}
