import Foundation
import Telemetry
import XCTest

@testable import orm

final class SessionCareTests: XCTestCase {
  let root = Identity(41401, 1)
  let child = Identity(41402, 2)
  let viewer = Identity(41403, 3)

  func row(_ key: Identity, _ parent: Int32 = 1) -> TaskRow {
    TaskRow(key: key, parent: parent, name: "node", ns: 0, rss: 10, bytesRead: 0, bytesWritten: 0)
  }

  func orphan() -> WatchReport {
    let task = row(child)
    let load = LoadPoint(row: task, previous: Forest([task]), interval: 3, time: 0)
    let tree = AgentTree(
      id: root, name: "Example", members: [child], detached: [child], history: [load])
    return WatchReport(trees: [tree], processes: [child: load], ports: [child: []])
  }

  func testNeverSignalPIDReuseParentsNewcomersOrForeground() throws {
    let tree = AgentTree(id: root, name: "Example", members: [root, child])
    let plan = try XCTUnwrap(ExitPlan(tree))
    let rows = [row(root), row(child, root.pid)]
    let forest = Forest(rows + [row(viewer)])
    XCTAssertEqual(
      plan.order(in: forest, protecting: viewer, eligible: { _ in true }), [root, child])
    XCTAssertNil(plan.order(in: forest, protecting: viewer, eligible: { $0 != child }))
    XCTAssertNil(
      plan.order(
        in: Forest(rows + [row(viewer, child.pid)]), protecting: viewer, eligible: { _ in true }))
    XCTAssertNil(
      plan.order(
        in: Forest(rows + [row(Identity(41404, 8), root.pid), row(viewer)]), protecting: viewer,
        eligible: { _ in true }))
    XCTAssertNil(
      plan.order(
        in: Forest([row(root), row(Identity(child.pid, 9)), row(viewer)]), protecting: viewer,
        eligible: { _ in true }))
    XCTAssertNil(ExitPlan(tree, process: viewer))
    XCTAssertEqual(may_request_exit(getpid(), Identity(getpid()).stamp), 0)
    XCTAssertEqual(may_request_exit(1, 1), 0)
  }

  func testIdleCountdownResumeCancelPauseAndSingleReceipt() {
    var policy = IdleCleanup()
    var report = orphan()
    var now = 0.0
    func advance(_ ticks: Int, paused: Bool = false) -> [ExitPlan] {
      var result = [ExitPlan]()
      for _ in 0..<ticks {
        result += policy.step(report, now: now, paused: paused, eligible: { _ in true })
        now += 3
      }
      return result
    }
    XCTAssertTrue(advance(225).isEmpty)
    policy.arm(root)
    XCTAssertTrue(advance(201).isEmpty)
    XCTAssertEqual(policy.soonest, 60)
    report.ports[child] = [5173]
    XCTAssertTrue(advance(30).isEmpty)
    XCTAssertNil(policy.soonest)
    report.ports[child] = []
    XCTAssertTrue(advance(210).isEmpty)
    XCTAssertTrue(advance(1, paused: true).isEmpty)
    XCTAssertNil(policy.soonest)
    XCTAssertTrue(advance(215).isEmpty)
    now += 13
    XCTAssertTrue(advance(201).isEmpty)
    XCTAssertEqual(policy.soonest, 60)
    policy.cancel(root)
    XCTAssertTrue(advance(40).isEmpty)
    policy.arm(root)
    let plans = advance(400)
    XCTAssertEqual(plans.count, 1)
    XCTAssertEqual(plans.first?.targets, [child])
    XCTAssertTrue(policy.armed.isEmpty)
  }

  func testSharedDirectoryIsNeverTreatedAsOwnership() {
    var monitor = AgentWatch()
    var agent = row(root)
    agent.name = "claude"
    let report = monitor.sample(
      Forest([agent, row(child)]), previous: nil, now: 10, marked: [],
      rules: WatchRules(), resolve: { _ in "/same" }, ports: { _ in [] })
    XCTAssertEqual(report.possible["/same"], [child])
    XCTAssertEqual(report.trees.first?.members, [root])
    XCTAssertNil(report.processes[child])
  }

  func testEpisodeSuppressionAndRecovery() {
    var episodes = AlertEpisodes()
    var report = orphan()
    report.trees[0].warning = "high"
    XCTAssertEqual(episodes.changes(report, growth: []).0, 1)
    report.trees[0].warning = "whole tree"
    XCTAssertEqual(episodes.changes(report, growth: []).0, 0)
    XCTAssertEqual(episodes.changes(report, growth: ["A", "B"]).1, 2)
    XCTAssertEqual(episodes.changes(report, growth: ["A", "B"]).1, 0)
    _ = episodes.changes(WatchReport(), growth: [])
    XCTAssertEqual(episodes.changes(report, growth: []).0, 1)
  }

  @MainActor func testSettingsPersistPauseAndNeverReuseArming() throws {
    let suite = UUID().uuidString
    let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let first = SessionCare(defaults)
    XCTAssertFalse(first.notifications)
    XCTAssertFalse(first.paused)
    first.setPaused(true)
    let second = SessionCare(defaults)
    XCTAssertTrue(second.paused)
    XCTAssertTrue(second.cleanup.armed.isEmpty)
    XCTAssertTrue(second.log.isEmpty)
  }

  @MainActor func testMultipleGrowthSelections() {
    let watch = GrowthWatch()
    watch.toggle("/one")
    watch.toggle("/two")
    XCTAssertTrue(watch.watches("/one") && watch.watches("/two"))
    watch.toggle("/one")
    XCTAssertFalse(watch.watches("/one"))
    watch.setAll(true)
    XCTAssertTrue(watch.watches("/unknown"))
    watch.setAll(false)
    XCTAssertFalse(watch.watches("/unknown"))
  }

  func testCacheUsesGitAndRevalidatesSelectionWithoutDeletingFiles() throws {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
      .resolvingSymlinksInPath()
    defer { try? fm.removeItem(at: base) }
    let cache = base.appendingPathComponent(".cache")
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    func git(_ args: [String]) throws {
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
      p.arguments = args
      p.environment = ["HOME": base.path, "GIT_CONFIG_NOSYSTEM": "1", "PATH": "/usr/bin:/bin"]
      p.currentDirectoryURL = base
      try p.run()
      p.waitUntilExit()
      XCTAssertEqual(p.terminationStatus, 0)
    }
    try git(["init", "-q"])
    try Data(".cache/\n".utf8).write(to: base.appendingPathComponent(".gitignore"))
    try Data([1]).write(to: cache.appendingPathComponent("test"))
    try fm.createSymbolicLink(
      at: base.appendingPathComponent(".pytest_cache"), withDestinationURL: cache)
    let initial = ProjectCleanup.candidates(base.path)
    XCTAssertEqual(initial.count, 1)
    let item = try XCTUnwrap(initial.first)
    var routed = [URL]()
    try ProjectCleanup.move(item) { routed.append($0) }
    XCTAssertEqual(routed.first?.path, cache.path)
    try git(["add", "-f", ".cache/test"])
    XCTAssertThrowsError(try ProjectCleanup.move(item) { _ in XCTFail() })
    try fm.moveItem(at: cache, to: base.appendingPathComponent("kept"))
    try fm.createDirectory(at: cache, withIntermediateDirectories: true)
    XCTAssertThrowsError(try ProjectCleanup.move(item) { _ in XCTFail() })
    let record = base.appendingPathComponent(".git/worktrees/gone")
    try fm.createDirectory(at: record, withIntermediateDirectories: true)
    try Data((base.path + "/absent/.git\n").utf8).write(to: record.appendingPathComponent("gitdir"))
    let later = Date(timeIntervalSinceNow: 91 * 86400)
    XCTAssertEqual(
      ProjectCleanup.candidates(base.path, now: later).filter { $0.kind == .stale }.count, 1)
    try Data().write(to: record.appendingPathComponent("locked"))
    XCTAssertFalse(ProjectCleanup.candidates(base.path, now: later).contains { $0.kind == .stale })
  }
}
