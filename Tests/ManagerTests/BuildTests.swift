import XCTest

@testable import orm

final class BuildTests: XCTestCase {
  func testExplicitOptionsWin() throws {
    for cmd in [
      ["swift", "build", "-j", "4"], ["cargo", "test", "--", "-j"], ["npm", "run", "build"],
      ["pnpm", "test"],
    ] {
      let p = try XCTUnwrap(BuildProfile(cmd))
      XCTAssertFalse(p.parallel)
      XCTAssertEqual(p.command(cmd, slots: 2), cmd)
    }
    for cmd in [
      ["swift", "package"], ["cargo", "--version"], ["npm", "install"], ["pnpm", "run", "custom"],
      ["echo", "build"],
    ] {
      XCTAssertNil(BuildProfile(cmd))
    }
    for cmd in [["swift", "test"], ["cargo", "check"]] {
      XCTAssertEqual(BuildProfile(cmd)?.command(cmd, slots: 3), cmd + ["-j", "3"])
    }
  }

  func testScopedLockSkipsUnrelatedBuildAndPrediction() throws {
    func request(_ cmd: [String]) throws -> Lease {
      var options = try Options(["--"] + cmd, split: false)
      try options.selectBuild()
      return options.lease(.job, count: 1)
    }
    let first = try request(["swift", "build"])
    let second = try request(["swift", "test"])
    let third = try request(["cargo", "check"])
    let now = third.queued
    var state = Scheduler()
    state.capacity = 4
    state.memoryBudget = 8192
    state.jobs = [first]
    state.allocate(now: now)
    let plan = state.forecast(second, now: now)
    XCTAssertEqual(plan.wouldGrant, 0)
    XCTAssertTrue(plan.reason.contains("프로젝트"))
    state.jobs += [second, third]
    state.allocate(now: now + 1)
    XCTAssertEqual(state.jobs.map(\.granted), [1, 0, 1])
    state.finish(first.id, now: now + 2)
    state.allocate(now: now + 2)
    XCTAssertEqual(state.jobs.map(\.granted), [1, 1])
  }

  func testStartupSlotReleasedOnFirstRoutedBuild() throws {
    var options = try AgentTool.codex.options(executable: "codex", claudeHooks: false)
    options.autoBuilds = true
    let job = options.lease(.job, count: 1)
    var state = Scheduler()
    state.memoryBudget = 1024
    state.jobs = [job]
    state.allocate(now: job.queued)
    XCTAssertEqual(state.reserved, 1)
    state.noteBuild(from: job.id, now: job.queued + 0.1)
    state.noteBuild(from: job.id, now: job.queued + 0.2)
    XCTAssertEqual(state.reserved, 0)
    XCTAssertEqual(BuildDiagnostics(state).sessions.first?.requests, 2)
  }

  func testReviewNeverEchoesFreeText() {
    var state = Scheduler()
    state.reason = "SENSITIVE"
    state.record("SENSITIVE")
    state.capacity = 0
    XCTAssertFalse(state.reviewPrompt.contains("SENSITIVE"))
    XCTAssertTrue(state.explanation.contains("보류"))
    state.enabled = false
    XCTAssertTrue(state.explanation.contains("꺼져"))
  }
}
