import XCTest

@testable import orm

final class StandaloneTests: XCTestCase {
  func testFirstMeasurementDoesNotClaimRecovery() {
    var s = Scheduler()
    s.observe(Sample(time: 1, cpu: -1), processors: 16, memoryGiB: 32)
    XCTAssertTrue(s.decisions?.last?.detail.contains("첫 측정") == true)
    XCTAssertFalse(s.decisions?.last?.detail.contains("회복") == true)
  }

  func testSmallAndLargeMacRecovery() {
    for (cores, ram) in [(4, 8.0), (10, 24.0), (24, 96.0)] {
      var scheduler = Scheduler()
      func tick(_ pressure: Int, spare: Double) {
        scheduler.observe(
          Sample(
            time: scheduler.latest.time + 3, cpu: 15, pressure: pressure,
            spare: spare, delta: 0), processors: cores, memoryGiB: ram)
      }
      for _ in 0..<30 { tick(1, spare: ram / 2) }
      let peak = scheduler.capacity
      XCTAssertLessThanOrEqual(peak, cores - 2)
      XCTAssertGreaterThanOrEqual(peak, 2)
      XCTAssertEqual(scheduler.memoryBudget, (ram / 2 - min(4, max(1, ram * 0.05))) * 1024)
      tick(4, spare: 0.2)
      XCTAssertEqual(scheduler.capacity, peak)
      tick(4, spare: 0.2)
      XCTAssertEqual(scheduler.capacity, 0)
      XCTAssertEqual(scheduler.memoryBudget, 0)
      for expected in [0, 0, 1, 2] {
        tick(1, spare: ram / 2)
        XCTAssertEqual(scheduler.capacity, expected)
      }
    }
  }

  func testIsolatedPredictionsAndArgumentPrivacy() throws {
    var scheduler = Scheduler()
    scheduler.memoryBudget = 2048
    let command = try Options(
      ["--", "/tmp/private/swift", "literal-password", ":::"], split: false)
    let first = command.lease(.job, count: 1)
    XCTAssertEqual(first.historyKey, "job.compiler")
    XCTAssertEqual(command.commands.count, 1)
    XCTAssertFalse(first.canResize)
    scheduler.jobs = [first]
    scheduler.allocate(now: first.queued)
    scheduler.jobs[0].peak = 4000
    scheduler.finish(first.id, now: first.queued + 10)
    XCTAssertGreaterThan(scheduler.unit(.job, key: first.historyKey), scheduler.unit(.job))
    let unknown = try Options(["--", "private-name"]).lease(.job, count: 1)
    XCTAssertEqual(unknown.historyKey, "job")
    scheduler.jobs = [unknown]
    scheduler.allocate(now: unknown.queued)
    XCTAssertEqual(scheduler.reserved, 1)
    let encoded = String(decoding: try JSONEncoder().encode(scheduler), as: UTF8.self)
    XCTAssertFalse(encoded.contains("private"))
    XCTAssertFalse(encoded.contains("password"))
    XCTAssertTrue(command.lease(.batch, count: 3).canResize)
  }

  func testOrdinaryTerminalTreeAndProjectTotals() {
    let forest = Forest([
      TaskRow(key: Identity(10, 10), parent: 1, name: "zsh", ns: 1, rss: 1),
      TaskRow(key: Identity(11, 11), parent: 10, name: "node", ns: 2, rss: 3),
      TaskRow(key: Identity(12, 12), parent: 11, name: "unknown-title", ns: 3, rss: 2),
      TaskRow(key: Identity(13, 13), parent: 10, name: "python3", ns: 4, rss: 4),
    ])
    var groups = forest.groups(roots: [:]).sorted { $0.id.pid < $1.id.pid }
    XCTAssertEqual(groups.map(\.name), ["zsh", "node", "python3"])
    XCTAssertEqual(forest.tree(groups[1]).map(\.depth), [0, 1])
    XCTAssertEqual(forest.tree(groups[1]).last?.name, "미확인")
    XCTAssertTrue(groups.allSatisfy { $0.development && $0.mode == "관찰만" })
    groups[0].projectKey = "/one/source"
    groups[1].projectKey = "/one/source"
    groups[2].projectKey = "/two/source"
    groups[1].managed = true
    let totals = ProjectMap.totals(groups)
    XCTAssertEqual(totals.count, 2)
    XCTAssertEqual(totals.first { $0.projectKey == "/one/source" }?.managedCount, 1)
    XCTAssertEqual(totals.reduce(0) { $0 + $1.count }, 4)
    XCTAssertEqual(totals.reduce(0) { $0 + $1.rss }, 10)
  }

  func testProjectDetectionOutsideGit() throws {
    let base = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
      .appendingPathComponent(".integration/" + UUID().uuidString)
    try FileManager.default.createDirectory(
      at: base.appendingPathComponent("src"), withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: base) }
    try Data().write(to: base.appendingPathComponent("pyproject.toml"))
    XCTAssertEqual(ProjectMap().project(at: base.path + "/src"), base.path)
    XCTAssertEqual(ProjectMap.label(base.path), base.lastPathComponent)
    XCTAssertNil(ProjectMap().project(at: "/"))
  }
}
