import XCTest

@testable import orm

final class WorkImpactTests: XCTestCase {
  func testTopWorkersAreIndependentOfToolAndIntegration() {
    let cpu = Group(id: Identity(11, 3), name: "swift", rss: 60, cpu: 142, development: true)
    let memory = Group(id: Identity(12, 3), name: "node", rss: 2048, cpu: 40, development: true)
    let outside = Group(id: Identity(13, 3), name: "other", rss: 3000, cpu: 230)
    let leaders = WorkLeaders(groups: [cpu, memory, outside])
    XCTAssertEqual(leaders.cpu?.id, cpu.id)
    XCTAssertEqual(leaders.memory?.id, memory.id)
    XCTAssertNil(WorkLeaders(groups: [outside]).cpu)
  }

  func testMeasuredChangeUsesThreeReadingsAndTimesOut() throws {
    let before = [3, 6, 9].map { Sample(time: Double($0), cpu: 90, spare: 3) }
    var change = try XCTUnwrap(WorkImpact(.waiting, samples: before, now: 9))
    let after = [12, 15, 18, 21, 24].map { Sample(time: Double($0), cpu: 45, spare: 4) }
    change.update(before + after.dropLast())
    XCTAssertNil(change.after)
    XCTAssertFalse(change.visible(at: 34))
    change.update(before + after)
    XCTAssertEqual(change.after?.cpu, 45)
    XCTAssertEqual(change.before.free, 3)
    XCTAssertEqual(change.after?.free, 4)
    XCTAssertFalse(change.visible(at: 610))
    XCTAssertNil(WorkImpact(.advice, samples: [before[0]], now: 3))
    XCTAssertNil(WorkImpact(.waiting, samples: before, now: 30))
    XCTAssertNil(WorkImpact.Reading(before + [Sample(time: 24, cpu: 5)]))
  }

  func testOnlyRealAllocationsProduceMeasurements() {
    var s = Scheduler()
    s.capacity = 1
    s.memoryBudget = 4096
    s.samples = [3, 6, 9].map { Sample(time: Double($0), cpu: 95) }
    let j = Lease(
      owner: Identity(12, 1), kind: .batch, limit: 4, priority: 0, queued: 9, touched: 9)
    XCTAssertEqual(s.forecast(j, now: 9).wouldGrant, 1)
    XCTAssertNil(s.impact)
    s.jobs = [j]
    s.allocate(now: 9)
    XCTAssertEqual(s.impact?.action, .parallel)
    XCTAssertEqual(s.jobs[0].granted, 1)
  }

  func testBusyToolRequiresLiveAgentTreeAndExcludesManagedChildren() {
    let app = TaskRow(key: Identity(1, 1), parent: 0, name: "Orca", ns: 0, rss: 18)
    let agent = TaskRow(key: Identity(2, 2), parent: 1, name: "codex", ns: 0, rss: 24)
    var node = TaskRow(key: Identity(3, 3), parent: 2, name: "node", ns: 0, rss: 45)
    let old = Forest([app, agent, node])
    func sample(_ roots: [Identity: String] = [:]) -> [BusyTool] {
      BusyTool.measure(
        Forest([app, agent, node]), previous: old, interval: 3, roots: roots,
        directory: { _ in "/sample" })
    }
    XCTAssertTrue(sample().isEmpty)
    node.ns = 2_700_000_000
    XCTAssertEqual(sample().first?.cpu, 90)
    XCTAssertTrue(sample([node.key: "owned"]).isEmpty)
    node.parent = 1
    XCTAssertTrue(sample().isEmpty)
    node.parent = 2
    node.key = Identity(3, 8)
    XCTAssertTrue(sample().isEmpty)
  }

  func testAmbiguousChatDirectoryAndBoundaries() {
    let a = AgentPlace(
      kind: "chat", agent: "codex", paneKey: "a", worktreeId: "local::/sample",
      orcaSessionId: UUID().uuidString, state: "working")
    let b = AgentPlace(
      kind: "chat", agent: "claude", paneKey: "b", worktreeId: "local::/sample",
      orcaSessionId: UUID().uuidString, state: "working")
    let load = [BusyTool(directory: "/sample/source", cpu: 100)]
    let terminal = AgentPlace(
      kind: "terminal", agent: "claude", paneKey: "t", worktreeId: "local::/sample",
      orcaSessionId: nil, state: "working")
    XCTAssertTrue(AutomaticAdvice.candidates([a, b], work: load).isEmpty)
    XCTAssertTrue(AutomaticAdvice.candidates([a, terminal], work: load).isEmpty)
    XCTAssertTrue(AutomaticAdvice.candidates([terminal], work: load).isEmpty)
    XCTAssertTrue(
      AutomaticAdvice.candidates([a], work: [BusyTool(directory: "/sample-other", cpu: 100)])
        .isEmpty)
    XCTAssertEqual(AutomaticAdvice.candidates([a], work: load).first?.id, a.uuid)
  }

  func testProjectRecipesOnlyUseFixedArguments() throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: parent) }
    let dir = parent.appendingPathComponent("app's $(touch unexpected)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    XCTAssertTrue(ProjectBuild.choices(at: dir).isEmpty)
    XCTAssertThrowsError(try ProjectBuild.swiftBuild.prepare(in: dir))
    for marker in Set(ProjectBuild.allCases.map(\.marker)) {
      try "secret-fixture".write(
        to: dir.appendingPathComponent(marker), atomically: true, encoding: .utf8)
    }
    XCTAssertEqual(ProjectBuild.choices(at: dir), ProjectBuild.allCases)
    for recipe in ProjectBuild.allCases {
      XCTAssertNotNil(BuildProfile(recipe.arguments, cwd: dir.path))
      let file = try recipe.prepare(in: dir, binary: "/bin/echo", temporary: parent)
      let process = Process()
      let pipe = Pipe()
      process.executableURL = file
      process.currentDirectoryURL = parent
      process.standardOutput = pipe
      try process.run()
      process.waitUntilExit()
      XCTAssertEqual(process.terminationStatus, 0)
      XCTAssertEqual(
        String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self),
        "build -- " + recipe.rawValue + "\n")
      XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }
    XCTAssertFalse(
      FileManager.default.fileExists(atPath: parent.appendingPathComponent("unexpected").path))
  }
}
