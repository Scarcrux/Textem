import AppKit
import XCTest
@testable import scarcrux_textem

// The Dock menu offers quick controls; muting works from it and its checkmark
// follows the saved preference.
@MainActor
final class DockMenuTests: XCTestCase {
    func testDockMenuOffersMuteAndReflectsPreference() throws {
        _ = NSApplication.shared
        let saved = Preferences.notificationsMuted
        defer { Preferences.notificationsMuted = saved }
        let delegate = AppDelegate()
        Preferences.notificationsMuted = false
        var menu = try XCTUnwrap(delegate.applicationDockMenu(NSApp))
        let mute = try XCTUnwrap(menu.items.first { $0.title == "Mute Notifications" })
        XCTAssertEqual(mute.state, .off)
        if let action = mute.action { NSApp.sendAction(action, to: mute.target, from: mute) }
        XCTAssertTrue(Preferences.notificationsMuted)
        menu = try XCTUnwrap(delegate.applicationDockMenu(NSApp))
        XCTAssertEqual(menu.items.first { $0.title == "Mute Notifications" }?.state, .on)
        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains("Copy Latest Code") && titles.contains("Settings…"))
        XCTAssertTrue(titles.contains("Mark All as Read…"))
    }
}
