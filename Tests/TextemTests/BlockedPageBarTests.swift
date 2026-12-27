import AppKit
import XCTest
@testable import scarcrux_textem

@MainActor
final class BlockedPageBarTests: XCTestCase {
    /// The bar is a child of the page, so it must stay under the lock cover.
    func testBarStaysUnderTheLockCover() throws {
        let cover = NSViewController()
        cover.view = NSView()
        let messages = NSView()
        let controller = LockedContentController(cover: cover, keepingAlive: messages,
                                                 size: NSSize(width: 800, height: 600))
        let order = controller.view.subviews
        BlockedPageBar.show(try XCTUnwrap(URL(string: "https://example.com/")), host: "example.com", over: messages)
        XCTAssertEqual(controller.view.subviews, order, "the bar must not join the locked window's own views")
        let page = try XCTUnwrap(order.firstIndex(of: messages))
        XCTAssertLessThan(page, try XCTUnwrap(order.firstIndex(of: cover.view)))
        XCTAssertTrue(messages.subviews.contains { $0 is BlockedPageBar })
    }
}
