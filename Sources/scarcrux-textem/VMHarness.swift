#if DEBUG
import AppKit
import SwiftUI
import WebKit

// DEBUG-only harness for running App Lock and Copy Code live checks inside a
// throwaway Tart VM, where there is no Google account, no Touch ID, and the
// macOS password sheet is secure input that scripts can't type into.
//
// Compiled out of release builds entirely (#if DEBUG), and inert unless the
// process was launched with TEXTEM_VM_HARNESS=1. It never loosens Textem's
// trust boundary: the fixture is loaded with messages.google.com as its base
// URL, so the same origin checks run, and nothing is fetched from the network.
//
// Environment (all read once at launch):
//   TEXTEM_VM_HARNESS=1          turn the harness on
//   TEXTEM_VM_HARNESS_DIR=<dir>  command channel (default /tmp/textem-vm-harness)
//   TEXTEM_VM_FIXTURE=<path>     fixture HTML that stands in for Messages for web
//   TEXTEM_PLANT=<name>          one planted defect (see Plant), for red controls
//
// Command channel: the in-guest driver writes one JSON object per file into
// <dir>/in/ (e.g. {"id":"1","op":"lock"}); the harness runs it and writes
// <dir>/out/<id>.json. Ops: lock, unlock, deny-next-unlock, state, js,
// reply, open-from-notification, copy-code, record-chord.
enum VMHarness {
    typealias Plant = HarnessPlant

    struct Configuration: Equatable {
        var enabled = false
        var directory = URL(fileURLWithPath: "/tmp/textem-vm-harness", isDirectory: true)
        var fixture: URL?
        var plant: Plant?

        /// An unknown plant name is a configuration error, not "no plant": a
        /// typo must not turn a red control into a silent green run.
        init() {}

        init(environment: [String: String]) {
            enabled = environment["TEXTEM_VM_HARNESS"] == "1"
            if let dir = environment["TEXTEM_VM_HARNESS_DIR"], !dir.isEmpty {
                directory = URL(fileURLWithPath: dir, isDirectory: true)
            }
            if let path = environment["TEXTEM_VM_FIXTURE"], !path.isEmpty {
                fixture = URL(fileURLWithPath: path)
            }
            if let name = environment["TEXTEM_PLANT"], !name.isEmpty {
                guard let known = Plant(rawValue: name) else {
                    fatalError("TEXTEM_PLANT=\(name) is not a known plant: \(Plant.allCases.map(\.rawValue))")
                }
                plant = known
            }
        }
    }

    private static let launchConfiguration = Configuration(environment: ProcessInfo.processInfo.environment)
    /// Tests set this to exercise plants without relaunching the process.
    nonisolated(unsafe) static var testOverride: Configuration?
    static var configuration: Configuration { testOverride ?? launchConfiguration }
    static var isEnabled: Bool { configuration.enabled }

    static func planted(_ plant: Plant) -> Bool {
        configuration.enabled && configuration.plant == plant
    }

    /// The page base URL the fixture is loaded under, so origin checks are the
    /// real ones.
    static let fixtureBaseURL = URL(string: "https://messages.google.com/web/conversations")!

    /// Fixture HTML, or nil when the harness is off or no fixture was given.
    static func fixtureHTML() -> String? {
        guard configuration.enabled, let url = configuration.fixture else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    // MARK: Stub authentication

    /// Unlock answers for the VM: allow by default; `deny-next-unlock` makes the
    /// next request fail once (to check the failure path).
    @MainActor static var denyNextUnlock = false

    @MainActor static func authenticate() -> Bool {
        if denyNextUnlock { denyNextUnlock = false; record("auth", ["result": "deny"]); return false }
        record("auth", ["result": "allow"])
        return true
    }

    // MARK: Command channel

    @MainActor private static var timer: Timer?
    @MainActor static weak var delegate: AppDelegate?

    @MainActor static func start(delegate: AppDelegate) {
        guard configuration.enabled else { return }
        self.delegate = delegate
        let fm = FileManager.default
        for sub in ["in", "out"] {
            try? fm.createDirectory(at: configuration.directory.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        record("started", ["plant": configuration.plant?.rawValue ?? "none"])
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { poll() }
        }
    }

    @MainActor private static func poll() {
        let inbox = configuration.directory.appendingPathComponent("in")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: inbox.path) else { return }
        for name in names.sorted() where name.hasSuffix(".json") {
            let url = inbox.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url),
                  let command = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = command["id"] as? String, let op = command["op"] as? String else {
                try? FileManager.default.removeItem(at: url)
                continue
            }
            try? FileManager.default.removeItem(at: url)
            run(op: op, id: id, command: command)
        }
    }

    @MainActor private static func run(op: String, id: String, command: [String: Any]) {
        switch op {
        case "lock":
            AppLock.shared.lock()
            reply(id, ["ok": true])
        case "unlock":
            Task { @MainActor in reply(id, ["ok": await AppLock.shared.unlock()]) }
        case "deny-next-unlock":
            denyNextUnlock = true
            reply(id, ["ok": true])
        case "reply":
            // A notification Reply, through the real handler and unlock gate.
            guard let text = command["text"] as? String, let conversation = command["conversation"] as? String
            else { reply(id, ["ok": false, "error": "reply needs text and conversation"]); return }
            Task { @MainActor in
                await NotificationManager.shared.performReply(text, accountID: AccountStore.shared.active.id,
                                                              conversationID: conversation)
                reply(id, ["ok": true])
            }
        case "open-from-notification":
            // A notification click, through the real handler and unlock gate.
            guard let conversation = command["conversation"] as? String
            else { reply(id, ["ok": false, "error": "needs conversation"]); return }
            Task { @MainActor in
                await NotificationManager.shared.performOpen(accountID: AccountStore.shared.active.id,
                                                             conversationID: conversation)
                reply(id, ["ok": true])
            }
        case "record-chord":
            recordChord(id: id, command: command)
        case "fire-code-shortcut":
            reply(id, ["ok": delegate?.harnessFireCodeShortcut() ?? false])
        case "copy-code":
            // Press the in-conversation prompt's Copy Code button.
            reply(id, ["ok": delegate?.harnessPressCopyCode() ?? false])
        case "preview-window":
            // Capture only our own window. The SSH driver lacks Screen Recording
            // access and cannot distinguish the main window from auxiliary ones.
            guard configuration.fixture != nil, let window = delegate?.harnessMainWindow,
                  window.isVisible, window.windowNumber > 0,
                  let image = CGWindowListCreateImage(.null, .optionIncludingWindow,
                                                      CGWindowID(window.windowNumber), .boundsIgnoreFraming),
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
            else { reply(id, ["ok": false]); return }
            do {
                try png.write(to: configuration.directory.appendingPathComponent("window.png"), options: .atomic)
                reply(id, ["ok": true, "window": window.windowNumber])
            } catch {
                reply(id, ["ok": false])
            }
        case "state":
            reply(id, state())
        case "js":
            guard let source = command["source"] as? String,
                  let webView = delegate?.harnessWebView else { reply(id, ["ok": false, "error": "no web view"]); return }
            webView.evaluateJavaScript(source) { result, error in
                MainActor.assumeIsolated {
                    reply(id, ["ok": error == nil, "result": result.map { "\($0)" } ?? NSNull(),
                               "error": error.map { "\($0)" } ?? NSNull()])
                }
            }
        default:
            reply(id, ["ok": false, "error": "unknown op \(op)"])
        }
    }

    // MARK: Shortcut recording

    @MainActor private static var recorderWindow: NSWindow?

    /// Settings' Change Shortcut sheet, driven like a person would: the real
    /// CodeShortcutPicker with the same save path Settings uses, a key-down for
    /// the chord, then Return for its default Save button. The events go
    /// through the app's event queue, so the picker's own key monitor and its
    /// capture rules decide what's recorded.
    @MainActor private static func recordChord(id: String, command: [String: Any]) {
        guard let keyCode = command["keyCode"] as? Int, let characters = command["characters"] as? String,
              let names = command["modifiers"] as? [String] else {
            reply(id, ["ok": false, "error": "record-chord needs keyCode, characters and modifiers"]); return
        }
        let known: [String: NSEvent.ModifierFlags] = [
            "command": .command, "control": .control, "option": .option, "shift": .shift]
        let flags = names.reduce(into: NSEvent.ModifierFlags()) { $0.formUnion(known[$1] ?? []) }
        var saved: GlobalHotkey.Shortcut?
        let picker = CodeShortcutPicker { candidate in
            guard delegate?.changeGlobalCodeShortcut(to: candidate) == true else { return false }
            saved = candidate
            return true
        }
        let window = NSWindow(contentViewController: NSHostingController(rootView: picker))
        window.title = "Change Shortcut (harness)"
        recorderWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        Task { @MainActor in
            // Let onAppear install the key monitor and the window probe.
            try? await Task.sleep(nanoseconds: 700_000_000)
            let wasKey = window.isKeyWindow
            postKey(keyCode: UInt16(keyCode), characters: characters, flags: flags, to: window)
            try? await Task.sleep(nanoseconds: 400_000_000)
            postKey(keyCode: 36, characters: "\r", flags: [], to: window)   // Return: Save
            try? await Task.sleep(nanoseconds: 700_000_000)
            window.close()
            recorderWindow = nil
            record("chord-recorded", ["saved": saved?.label ?? "none"])
            reply(id, ["ok": saved != nil, "saved": saved?.label ?? NSNull(), "recorderWasKey": wasKey])
        }
    }

    @MainActor private static func postKey(keyCode: UInt16, characters: String,
                                           flags: NSEvent.ModifierFlags, to window: NSWindow) {
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters,
            isARepeat: false, keyCode: keyCode) else { return }
        NSApp.postEvent(event, atStart: false)
    }

    @MainActor static func state() -> [String: Any] {
        let window = delegate?.harnessMainWindow
        return [
            "ok": true,
            "locked": AppLock.shared.isLocked,
            "lockEnabled": AppLock.shared.isEnabled,
            "appActive": NSApp.isActive,
            "mainWindowKey": window?.isKeyWindow ?? false,
            "mainWindowVisible": window?.isVisible ?? false,
            "mainWindowTitle": window?.title ?? "",
            "content": window?.contentViewController.map { String(describing: type(of: $0)) } ?? "",
            "frontmostApp": NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "",
            "pasteboard": NSPasteboard.general.string(forType: .string) ?? "",
            "savedShortcut": GlobalHotkey.Shortcut.savedCopyCode().label,
            "registeredShortcut": delegate?.harnessRegisteredCodeShortcut ?? "",
        ]
    }

    @MainActor private static func reply(_ id: String, _ body: [String: Any]) {
        write(body, to: configuration.directory.appendingPathComponent("out/\(id).json"))
    }

    /// Append-only event log for things the driver can't ask about afterwards
    /// (auth answers, notifications requested, conversations opened).
    @MainActor static func record(_ event: String, _ values: [String: Any] = [:]) {
        guard configuration.enabled else { return }
        var line = values
        line["event"] = event
        line["at"] = ISO8601DateFormatter().string(from: Date())
        guard let data = try? JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        let url = configuration.directory.appendingPathComponent("events.jsonl")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile(); handle.write(Data((text + "\n").utf8)); try? handle.close()
        } else {
            try? Data((text + "\n").utf8).write(to: url)
        }
    }

    private static func write(_ body: [String: Any], to url: URL) {
        guard let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys]) else { return }
        // Write then rename so the driver never reads a half-written reply.
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).tmp")
        try? data.write(to: temp)
        _ = try? FileManager.default.replaceItemAt(url, withItemAt: temp)
        if !FileManager.default.fileExists(atPath: url.path) { try? FileManager.default.moveItem(at: temp, to: url) }
    }
}
#endif
