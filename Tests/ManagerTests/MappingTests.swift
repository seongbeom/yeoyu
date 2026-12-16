import XCTest

@testable import orm

final class MappingTests: XCTestCase {
  let target = UUID()
  let path = "/Users/test/orca/workspaces/example/demo"
  let shell = Identity(100, 50), root = Identity(101, 60)
  func place(_ kind: String = "terminal", pane: String = "one") -> AgentPlace {
    AgentPlace(
      kind: kind, agent: "codex", paneKey: pane, worktreeId: "example::" + path,
      orcaSessionId: target.uuidString)
  }
  func tree(extra: Bool = false) -> Forest {
    var all = [
      TaskRow(key: shell, parent: 1, name: "zsh", ns: 1, rss: 1),
      TaskRow(key: root, parent: 100, name: "codex", ns: 1, rss: 1),
    ]
    if extra {
      all.append(TaskRow(key: Identity(102, 61), parent: 100, name: "codex", ns: 1, rss: 1))
    }
    return Forest(all)
  }
  func testExactPaneRequiresBirthAndUniqueChain() {
    let pane = TerminalBinding(root: shell, pane: "one", worktree: place().worktreeId)
    var catalog = OrcaAdapter(agents: [place()], terminals: [pane])
    func match(_ forest: Forest) -> String {
      catalog.match(root, provider: "codex", cwd: path, forest: forest, peers: [root: path])
        .evidence
    }
    XCTAssertEqual(match(tree()), "세션 확인")
    XCTAssertNotEqual(match(tree(extra: true)), "세션 확인")
    catalog.terminals = [
      TerminalBinding(root: Identity(100, 49), pane: "one", worktree: pane.worktree)
    ]
    XCTAssertNotEqual(match(tree()), "세션 확인")
    catalog.terminals = [pane]
    catalog.agents.append(place())
    XCTAssertNotEqual(match(tree()), "세션 확인")
  }
  func testDuplicateWorktreeAndAmbiguousChatNeverNotify() {
    var catalog = OrcaAdapter(agents: [place("chat")])
    XCTAssertFalse(catalog.confirmed(UUID(), cwd: path))
    XCTAssertFalse(catalog.confirmed(target, cwd: path + "-other"))
    XCTAssertTrue(catalog.confirmed(target, cwd: path))
    catalog.agents.append(place("chat", pane: "two"))
    XCTAssertFalse(catalog.confirmed(target, cwd: path))
    let association = catalog.match(
      root, provider: "codex", cwd: path, forest: tree(), peers: [root: path])
    XCTAssertNil(association.shortID)
    XCTAssertEqual(association.evidence, "세션 미확인")
    XCTAssertFalse(OrcaAdapter(agents: [place()]).confirmed(target, cwd: path))
  }
  func testEventRetentionAndRecovery() {
    var scheduler = Scheduler()
    for _ in 0..<55 { scheduler.record("배정") }
    for i in 1...8 {
      scheduler.observe(
        Sample(time: Double(i * 3), cpu: i < 3 ? 99 : 21, pressure: i < 3 ? 4 : 1), processors: 14)
    }
    let records = scheduler.decisions ?? []
    XCTAssertEqual(records.count, 48)
    XCTAssertTrue(records.contains { $0.detail.contains("대기") })
    XCTAssertTrue(records.contains { $0.detail.contains("회복") })
  }
}
