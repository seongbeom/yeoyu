import AppKit
import XCTest

@testable import orm

final class NavigationTests: XCTestCase {
  @MainActor
  func testSecondaryClickAndKeyboard() {
    XCTAssertTrue(AppController.wantsMenu(.rightMouseUp, flags: []))
    XCTAssertTrue(AppController.wantsMenu(.leftMouseUp, flags: .control))
    XCTAssertFalse(AppController.wantsMenu(.leftMouseUp, flags: []))
    XCTAssertFalse(AppController.wantsMenu(.keyDown, flags: []))
  }

  @MainActor
  func testStatusButtonReturnsToMainAndReusesClosedDashboard() throws {
    let app = NSApplication.shared
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let controller = AppController(Broker(directory: root), capture: nil, useOrca: false)
    controller.monitor.capture = true
    let window = NSWindow(
      contentRect: NSRect(x: 20, y: 20, width: 240, height: 120),
      styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    controller.window = window
    defer {
      window.close()
      controller.monitor.shutdown()
    }
    let button = NSButton()
    controller.bindStatusButton(button)
    XCTAssertTrue(button.target === controller)
    for page in [DashboardPage.agents, .analysis, .disk] {
      controller.monitor.page = page
      controller.monitor.showSettings(.alerts)
      XCTAssertEqual(controller.monitor.settings, .alerts)
      controller.monitor.guide = true
      window.close()
      XCTAssertFalse(window.isVisible)
      button.performClick(nil)
      XCTAssertTrue(controller.window === window)
      XCTAssertTrue(window.isVisible)
      XCTAssertFalse(controller.monitor.guide)
      XCTAssertNil(controller.monitor.settings)
      XCTAssertEqual(controller.monitor.page, .live)
    }
    controller.monitor.page = .analysis
    XCTAssertTrue(controller.applicationShouldHandleReopen(app, hasVisibleWindows: true))
    XCTAssertEqual(controller.monitor.page, .live)
  }
}
