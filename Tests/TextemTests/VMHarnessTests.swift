import AppKit
import UserNotifications
import XCTest
@testable import scarcrux_textem

// The VM live-check harness is only trustworthy if (1) it is off unless asked
// for, and (2) each planted defect really reverts its fix, so a planted run
// must go red. These cover the plants that can be exercised in-process; the
// rest are exercised by the VM run itself.
@MainActor
final class VMHarnessTests: XCTestCase {
    override func tearDown() { VMHarness.testOverride = nil; super.tearDown() }

    private func plant(_ plant: HarnessPlant?) {
        var config = VMHarness.Configuration()
        config.enabled = true
        config.plant = plant
        VMHarness.testOverride = config
    }

    func testPreviewPlantExposesTheLivePage() {
        for defect in [HarnessPlant.exposeMessages, nil] {
            plant(defect)
            let cover = NSViewController()
            cover.view = NSView()
            let controller = LockedContentController(cover: cover, keepingAlive: NSView(),
                                                     size: NSSize(width: 800, height: 600))
            XCTAssertEqual(cover.view.isHidden, defect != nil)
            XCTAssertEqual(controller.messagesView.alphaValue, defect == nil ? 0 : 1)
        }
    }

    func testHarnessIsOffWithoutTheEnvironmentFlag() {
        let off = VMHarness.Configuration(environment: ["TEXTEM_PLANT": "keep-code-category"])
        XCTAssertFalse(off.enabled)
        VMHarness.testOverride = off
        XCTAssertFalse(HarnessPlant.keepCodeCategory.isPlanted, "A plant must do nothing unless the harness is on")
    }

    func testConfigurationReadsDirectoryFixtureAndPlant() {
        let config = VMHarness.Configuration(environment: [
            "TEXTEM_VM_HARNESS": "1", "TEXTEM_VM_HARNESS_DIR": "/tmp/h", "TEXTEM_VM_FIXTURE": "/tmp/f.html",
            "TEXTEM_PLANT": "shortcut-raises-window"])
        XCTAssertTrue(config.enabled)
        XCTAssertEqual(config.directory.path, "/tmp/h")
        XCTAssertEqual(config.fixture?.path, "/tmp/f.html")
        XCTAssertEqual(config.plant, .shortcutRaisesWindow)
    }

    func testKeepCodeCategoryPlantRestoresTheLockedCopyCodeLeak() {
        func redactedCategory() -> String {
            let content = UNMutableNotificationContent()
            content.categoryIdentifier = "textem.message.code"
            NotificationManager.redactForAppLock(content)
            return content.categoryIdentifier
        }
        plant(nil)
        XCTAssertEqual(redactedCategory(), "textem.message", "control: the fix narrows the category")
        plant(.keepCodeCategory)
        XCTAssertEqual(redactedCategory(), "textem.message.code", "plant: the leak must come back")
    }

    func testChordNotPersistedPlantDropsTheSave() throws {
        let suite = "textem-harness-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let chord = GlobalHotkey.Shortcut.showTextem
        plant(.chordNotPersisted)
        chord.saveCopyCode(in: defaults)
        XCTAssertNil(defaults.object(forKey: "globalCopyCodeShortcut"), "plant: the save must be dropped")
        plant(nil)
        chord.saveCopyCode(in: defaults)
        XCTAssertNotNil(defaults.object(forKey: "globalCopyCodeShortcut"), "control: the save happens")
    }

    func testStubAuthenticationAllowsThenDeniesOnce() {
        plant(nil)
        XCTAssertTrue(VMHarness.authenticate())
        VMHarness.denyNextUnlock = true
        XCTAssertFalse(VMHarness.authenticate())
        XCTAssertTrue(VMHarness.authenticate(), "deny applies to one request only")
    }

    // Red control for roadmap 32.4: with the open-while-locked plant, the
    // same click opens the thread while still locked and never asks to
    // unlock, so the clean test's expectation must not hold.
    func testOpenWhileLockedPlantOpensBeforeUnlock() async throws {
        let suite = "textem-vm-harness-tests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "requireAppUnlock")
        let lock = AppLock(defaults: defaults, authenticate: { _, _, _ in true })
        let account = UUID()
        plant(.openWhileLocked)
        let events = await AppLockTests.clickNotificationWhileLocked(lock: lock, account: account)
        XCTAssertEqual(events, ["open:\(account.uuidString):B:locked=true"])
        XCTAssertNotEqual(events, ["auth", "open:\(account.uuidString):B:locked=false"])
    }

    func testEveryPlantHasAUniqueName() {
        XCTAssertEqual(Set(HarnessPlant.allCases.map(\.rawValue)).count, HarnessPlant.allCases.count)
    }
}
