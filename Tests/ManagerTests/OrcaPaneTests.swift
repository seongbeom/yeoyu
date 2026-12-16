import XCTest

@testable import orm

final class OrcaPaneTests: XCTestCase {
  func testRefreshAndDisable() {
    var link = OrcaLink(enabled: true)
    XCTAssertTrue(link.shouldLookup(now: 0))
    let token = link.begin()
    XCTAssertFalse(link.shouldLookup(now: 100))
    link.receive(OrcaAdapter(), token: token, now: 100)
    XCTAssertFalse(link.shouldLookup(now: 189))
    XCTAssertTrue(link.shouldLookup(now: 190))
    let stale = link.begin()
    link = OrcaLink(enabled: false)
    link.receive(OrcaAdapter(), token: stale, now: 191)
    XCTAssertNil(link.catalog)
    XCTAssertFalse(link.shouldLookup(now: 999))
    link = OrcaLink(enabled: true)
    let current = link.begin()
    link.receive(OrcaAdapter(), token: stale, now: 192)
    XCTAssertEqual(link.pending, current)
    XCTAssertNil(link.catalog)
  }

  func testShareableInstructions() {
    let home = URL(fileURLWithPath: "/fixture/private")
    let plain = AgentInstructions.make(home: home)
    XCTAssertTrue(plain.contains("yeoyu run --"))
    XCTAssertFalse(plain.contains(binaryPath))
    let local = AgentInstructions.make(path: home.path + "/App's Folder/orm", home: home)
    XCTAssertFalse(local.contains(home.path))
    XCTAssertTrue(local.contains("\"$HOME\"/'App'\\''s Folder/orm'"))
    XCTAssertTrue(
      AgentInstructions.make(path: "/fixture/private2/app", home: home)
        .contains("'/fixture/private2/app'"))
  }
}
