import NativeAutoFillCore
import XCTest
@testable import scarcrux_textem

/// Owner decision, 2026-12-27: a code that arrives while Textem is locked is
/// still offered to AutoFill, as before. The lock keeps messages and codes out
/// of the window, previews and notifications; it does not stop AutoFill. Do not
/// change this without asking the owner.
@MainActor
final class LockedCodeOfferTests: XCTestCase {
    func testCodeArrivingWhileLockedIsStillOffered() async throws {
        let wasLocked = AppLock.shared.isLocked
        AppLock.shared.setLockedForTesting(true)
        defer { AppLock.shared.setLockedForTesting(wasLocked) }
        let vault = CodeVault(storage: NativeCodeVaultTests.Storage())
        try vault.enable()
        let publisher = NativeCodeVaultTests.Publisher()
        let model = NativeAutoFillCoordinator(vault: vault, publisher: publisher, available: true,
                                              accountExists: { _ in true })
        await model.observe(message: "Your verification code is 482913", accountID: UUID(), conversation: "fixture")
        XCTAssertEqual(publisher.calls.last?.count, 1)
    }
}
