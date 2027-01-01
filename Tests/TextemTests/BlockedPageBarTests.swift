import AppKit
import XCTest
@testable import scarcrux_textem

@MainActor
final class BlockedPageBarTests: XCTestCase {
    /// The main window's page runs under its title bar; the bar must not.
    func testBarStaysBelowTheWindowButtons() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let page = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        window.contentView = page
        BlockedPageBar.show(try XCTUnwrap(URL(string: "https://example.com/")), host: "example.com", over: page)
        page.layoutSubtreeIfNeeded()
        let bar = try XCTUnwrap(page.subviews.first { $0 is BlockedPageBar })
        XCTAssertGreaterThan(bar.frame.height, 0)
        XCTAssertLessThan(window.contentLayoutRect.maxY, page.bounds.maxY, "the window must have a title bar to avoid")
        XCTAssertLessThanOrEqual(bar.frame.maxY, window.contentLayoutRect.maxY)
    }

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
