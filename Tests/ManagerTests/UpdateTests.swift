import XCTest

@testable import orm

final class UpdateTests: XCTestCase {
  func testStableVersionOrderingAndUntrustedInput() throws {
    let data = Data(#"{"version":"2.10.0","notes":["Changes"],"url":"file:///tmp/fake"}"#.utf8)
    let notice = try ReleaseNotice.parse(data)
    XCTAssertEqual(try notice.compare(to: "2.9.99"), .orderedDescending)
    XCTAssertEqual(try notice.compare(to: "2.10.0"), .orderedSame)
    XCTAssertEqual(try notice.compare(to: "3.0.0"), .orderedAscending)
    XCTAssertEqual(
      ReleaseLookup.installation.absoluteString, "https://github.com/seongbeom/yeoyu#readme")
    XCTAssertEqual(ReleaseLookup.endpoint.scheme, "https")
    for invalid in ["", "1", "2.3", "v2.1.0", "2..0", "2.3.-1", "02.3.1", "2.3.1-beta", "3.2.0.0"] {
      XCTAssertThrowsError(try ReleaseNotice.components(invalid))
    }
    for value in ["", "line\nline", String(repeating: "a", count: 200)] {
      let data = try JSONSerialization.data(withJSONObject: ["version": "2.0.0", "notes": [value]])
      XCTAssertThrowsError(try ReleaseNotice.parse(data))
    }
    XCTAssertThrowsError(try ReleaseNotice.parse(data + Data(repeating: 32, count: 4096)))
  }

  func testUpdateBannerSeparatesDiscoveryFromInstallation() {
    let waiting = UpdateSignal.ready("2.19.0", paused: false)
    XCTAssertTrue(waiting.detail(jobs: 2).contains("2건"))
    XCTAssertTrue(waiting.detail(jobs: 0).contains("10초"))
    XCTAssertTrue(UpdateSignal.ready("2.19.0", paused: true).detail(jobs: 0).contains("종료"))
    XCTAssertFalse(UpdateSignal.available("2.19.0").detail(jobs: 0).contains("10초"))
  }

  func testChecksOnlyAfterOptInAndAtMostOnceADay() throws {
    let name = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let schedule = UpdateSchedule(defaults: defaults)
    let t = Date()
    XCTAssertFalse(schedule.takeDueCheck(at: t))
    schedule.enabled = true
    XCTAssertTrue(schedule.takeDueCheck(at: t))
    XCTAssertFalse(UpdateSchedule(defaults: defaults).takeDueCheck(at: t.addingTimeInterval(86399)))
    XCTAssertTrue(schedule.takeDueCheck(at: t.addingTimeInterval(86400)))
    schedule.enabled = false
    XCTAssertFalse(schedule.takeDueCheck(at: t.addingTimeInterval(172800)))
  }

  func testPublishedFeedMatchesApp() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().deletingLastPathComponent()
    let info = try Data(contentsOf: root.appendingPathComponent("Info.plist"))
    let dict = try PropertyListSerialization.propertyList(from: info, format: nil) as? [String: Any]
    let data = try Data(contentsOf: root.appendingPathComponent("docs/update.json"))
    XCTAssertEqual(
      try ReleaseNotice.parse(data).version, dict?["CFBundleShortVersionString"] as? String)
  }
}
