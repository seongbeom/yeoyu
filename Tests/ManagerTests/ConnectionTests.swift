import XCTest

@testable import orm

final class ConnectionTests: XCTestCase {
  func row(_ pid: Int32, _ parent: Int32, _ name: String, _ memory: Double = 150, _ cpu: UInt64 = 0)
    -> TaskRow
  {
    TaskRow(key: Identity(pid, UInt64(pid)), parent: parent, name: name, ns: cpu, rss: memory)
  }
  func testOneSessionLauncherRequiresSameProjectAndLeavesNoHook() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let project = root.appendingPathComponent("workspace")
    try fm.createDirectory(
      at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    for tool in [AgentTool.claude, .agy, .codex] {
      let binary = root.appendingPathComponent(tool.rawValue)
      try fm.createSymbolicLink(
        at: binary, withDestinationURL: URL(fileURLWithPath: "/usr/bin/true"))
      let item = try XCTUnwrap(ConnectionTarget(tool, project: project.path))
      XCTAssertThrowsError(try item.session(executable: nil, workers: true))
      let launch = try item.session(executable: binary, workers: true)
      let script = try launch.prepare(binary: "/usr/bin/true", temporary: root)
      let source = try String(contentsOf: script, encoding: .utf8)
      XCTAssertTrue(source.contains("--guard-shells"))
      XCTAssertTrue(source.contains("--workers"))
      XCTAssertFalse(source.contains("--protect"))
      XCTAssertFalse(fm.fileExists(atPath: item.file.path))
    }
    let target = try XCTUnwrap(ConnectionTarget(.claude, project: project.path))
    try fm.moveItem(at: project, to: root.appendingPathComponent("moved"))
    try fm.createDirectory(
      at: project.appendingPathComponent(".git"), withIntermediateDirectories: true)
    XCTAssertThrowsError(
      try target.session(executable: root.appendingPathComponent("claude"), workers: false))
  }

  func testScopedReviewAndRemoval() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(
      at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let forest = Forest([
      row(87100, 1, "claude"), row(87101, 1, "claude"), row(87102, 1, "codex"),
      row(87103, 1, "agy"), row(87104, 1, "python3"), row(87105, 1, "Claude"),
    ])
    func scan() -> [ConnectionTarget] {
      ConnectionTarget.discover(forest, resolve: { _ in root.path })
    }
    let targets = scan()
    XCTAssertEqual(targets.count, 3)
    XCTAssertTrue(targets.allSatisfy { !$0.existing && !fm.fileExists(atPath: $0.file.path) })
    for target in targets {
      _ = try target.apply(enable: true)
      XCTAssertThrowsError(try target.apply(enable: true))
      let bytes = try Data(contentsOf: target.file)
      let contents = String(decoding: bytes, as: UTF8.self)
      XCTAssertTrue(contents.contains(" </dev/null"))
      XCTAssertTrue(contents.contains(target.tool == .agy ? "run_command" : "Bash"))
    }
    let ready = scan()
    XCTAssertTrue(ready.allSatisfy(\.existing))
    let summary = try JSONEncoder().encode(ConnectionTarget.counts(ready))
    XCTAssertFalse(String(decoding: summary, as: UTF8.self).contains(root.lastPathComponent))
    for target in ready { _ = try target.apply(enable: false) }
    XCTAssertEqual(scan(), targets)
    let first = try XCTUnwrap(targets.first)
    try Data("{}".utf8).write(to: first.file)
    XCTAssertThrowsError(try first.apply(enable: true))
    XCTAssertThrowsError(try scan()[0].apply(enable: false))
    XCTAssertEqual(try Data(contentsOf: first.file), Data("{}".utf8))
    let other = root.appendingPathComponent(".codex")
    try fm.removeItem(at: other)
    try fm.createSymbolicLink(at: other, withDestinationURL: root)
    XCTAssertFalse(scan().contains(where: { $0.tool == .codex }))
  }

  func testCompetingAgentsAndMemorySurge() {
    func run(competing: Bool, pressure: Bool, growth: Double = 0, enabled: Bool = true) -> Set<
      Int32
    > {
      var tracker = AgentWatch()
      var selector = WorkerSelection()
      var state = Scheduler()
      var before: Forest?
      if pressure { state.streak = 2 }
      if growth > 0 && pressure { state.memoryRecovery = 2 }
      var selected = Set<Identity>()
      for step in 0...1 {
        let now = Double(step * 3)
        let cpu = UInt64(step) * 1_650_000_000
        let f = Forest([
          row(87201, 1, "claude"), row(87202, 87201, "node", 150, cpu),
          row(87203, 1, "codex"), row(87204, competing ? 87203 : 87201, "rustc", 150, cpu),
          row(87205, 87203, "node", 200 + growth * Double(step), UInt64(step) * 180_000_000),
          row(87206, 87203, "node", 200 + growth * Double(step), cpu),
          row(87207, 1, "rustc", 200, cpu),
        ])
        let report = tracker.sample(
          f, previous: before, now: now, marked: [], rules: WatchRules(),
          resolve: { _ in nil }, ports: { $0.pid == 87206 ? [3000] : [] })
        state.samples = [Sample(time: now, cpu: 91, pressure: pressure ? 2 : 1)]
        selected = selector.choose(
          f, report: report, state: state, active: [], enabled: enabled, now: now)
        before = f
      }
      XCTAssertEqual(selected, selector.accelerated)
      return Set(selected.map(\.pid))
    }
    XCTAssertEqual(run(competing: true, pressure: true), [87202, 87204])
    XCTAssertEqual(run(competing: false, pressure: true), [])
    XCTAssertEqual(run(competing: true, pressure: false), [])
    XCTAssertEqual(run(competing: false, pressure: true, growth: 144), [87205])
    XCTAssertEqual(run(competing: false, pressure: true, growth: 90), [])
    XCTAssertEqual(run(competing: true, pressure: true, growth: 144, enabled: false), [])
  }

  func testStaleIdentitySkippedBeforeChangingPriority() {
    var owner = PriorityOwner()
    let stale = Identity(getpid(), 1)
    let result = owner.apply([stale])
    XCTAssertTrue(result.active.isEmpty)
    XCTAssertEqual(result.skipped, 1)
    XCTAssertEqual(result.failed, 0)
  }
}
