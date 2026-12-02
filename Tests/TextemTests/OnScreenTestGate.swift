import XCTest

// Tests that put a real window on screen run only where they can't disturb
// anyone: the Tart VM sets TEXTEM_ALLOW_ONSCREEN_TESTS=1. On a person's Mac
// (including the pre-commit hook) they skip and say why.
//
// Trigger (owner, 2026-12-02): "textem steals focus instead of using the VM".
// ReplyAutomationWebKitTests orders a fixture window front for ~20 s per run
// so WebKit treats its native Send clicks as trusted, and that window appeared
// on the owner's desktop during focused runs and every commit hook.
enum OnScreenTestGate {
    static var allowed: Bool { ProcessInfo.processInfo.environment["TEXTEM_ALLOW_ONSCREEN_TESTS"] == "1" }

    static func require(_ what: String) throws {
        try XCTSkipUnless(allowed, "\(what) puts a window on screen; it runs only in the VM (TEXTEM_ALLOW_ONSCREEN_TESTS=1)")
    }
}
