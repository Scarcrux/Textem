import XCTest
@testable import scarcrux_textem

/// `--demo-capture` opens real conversations (which marks them read on the
/// phone), so a release build must ignore it.
final class DemoCaptureGateTests: XCTestCase {
    func testReleaseBuildIgnoresDemoCaptureFlag() {
        XCTAssertFalse(DemoMode.capturesAutomatically(arguments: ["Textem", "--demo-capture"], debugBuild: false))
    }

    func testDebugBuildHonorsDemoCaptureFlag() {
        XCTAssertTrue(DemoMode.capturesAutomatically(arguments: ["Textem", "--demo-capture"], debugBuild: true))
        XCTAssertFalse(DemoMode.capturesAutomatically(arguments: ["Textem", "--demo"], debugBuild: true))
    }
}
