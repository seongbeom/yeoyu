import XCTest

@testable import orm

final class WatchTests: XCTestCase {
  func row(_ pid: Int32, _ parent: Int32, _ name: String, _ time: UInt64 = 1) -> TaskRow {
    TaskRow(
      key: Identity(pid, time), parent: parent, name: name, ns: 0, rss: 100, bytesRead: 0,
      bytesWritten: 0)
  }

  func testDetachedTreeRetainsOnlyKnownOwnersAndAvoidsPIDReuse() throws {
    let agent = row(101, 1, "codex")
    var child = row(102, 101, "node", 2)
    let other = row(103, 101, "claude", 3)
    let first = Forest([agent, child, other])
    var watch = AgentWatch()
    func sample(_ forest: Forest, _ time: Double) -> WatchReport {
      watch.sample(
        forest, previous: first, now: time, marked: [], rules: WatchRules(),
        resolve: { _ in "/shared" }, ports: { _ in [] })
    }
    let initial = sample(first, 0)
    XCTAssertEqual(initial.live, 2)
    XCTAssertEqual(initial.total.memory, 300)
    child.parent = 1
    child.ns = 3_000_000_000
    child.bytesWritten = 6 * 1_048_576
    let detached = try XCTUnwrap(sample(Forest([agent, child]), 3).trees.first)
    XCTAssertEqual(detached.detached, [child.key])
    XCTAssertEqual(detached.current.cpu, 100)
    XCTAssertEqual(detached.current.write, 2)
    let orphan = sample(Forest([child, row(104, 102, "node", 4), row(101, 1, "codex", 5)]), 6)
    XCTAssertEqual(orphan.leftovers, 1)
    XCTAssertEqual(orphan.trees.first(where: { !$0.live })?.members.count, 2)
    XCTAssertFalse(sample(Forest([row(102, 1, "node", 6)]), 9).trees.contains { !$0.live })
  }

  func testMarkAndContinuousAlertSuppression() throws {
    let root = row(100, 1, "private-name")
    var child = row(101, 100, "swift")
    var watch = AgentWatch()
    var rules = WatchRules()
    rules.tree.memory = 1
    rules.process.memory = 1
    func sample(_ t: Double, marked: Bool = true) -> WatchReport {
      watch.sample(
        Forest([root, child]), previous: nil, now: t, marked: marked ? [root.key] : [],
        rules: rules, resolve: { _ in nil }, ports: { _ in [] })
    }
    child.rss = 1400
    XCTAssertEqual(sample(0).warnings, 0)
    XCTAssertEqual(sample(5).warnings, 0)
    XCTAssertEqual(sample(10).warnings, 1)
    let tree = try XCTUnwrap(sample(15).trees.first)
    XCTAssertEqual(tree.events.count, 1)
    XCTAssertTrue(tree.warning?.hasPrefix("트리") == true)
    XCTAssertEqual(tree.name, "직접 지정")
    XCTAssertEqual(sample(30).warnings, 0)
    XCTAssertTrue(sample(32, marked: false).trees.isEmpty)
  }

  func testListenerOnlyWhileListeningAndIdentityMatches() throws {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    XCTAssertGreaterThanOrEqual(fd, 0)
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var size = socklen_t(address.sin_len)
    try withUnsafeMutablePointer(to: &address) { ptr in
      try ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { raw in
        guard Darwin.bind(fd, raw, size) == 0, getsockname(fd, raw, &size) == 0 else {
          throw Problem("bind")
        }
      }
    }
    let key = Identity(getpid())
    let port = UInt16(bigEndian: address.sin_port)
    XCTAssertFalse(key.listeners.contains(port))
    XCTAssertEqual(listen(fd, 1), 0)
    XCTAssertTrue(key.listeners.contains(port))
    XCTAssertTrue(Identity(key.pid, key.stamp + 1).listeners.isEmpty)
  }

  func testPolicyStaleOffPressureAndRecovery() throws {
    var state = Scheduler()
    func tick(_ t: Double, _ pressure: Int) -> ResourcePolicy {
      state.observe(Sample(time: t, cpu: 20, pressure: pressure, spare: 8), processors: 8)
      return ResourcePolicy(state, now: t)
    }
    XCTAssertNil(tick(1, 1).response)
    XCTAssertNotNil(tick(4, 4).response)
    XCTAssertEqual(WorkerDefaults.count(state), 1)
    XCTAssertTrue(tick(7, 4).holding)
    XCTAssertTrue(tick(10, 1).holding)
    XCTAssertTrue(tick(13, 1).holding)
    XCTAssertNil(tick(16, 1).response)
    XCTAssertNotNil(tick(19, 4).response)
    XCTAssertNil(ResourcePolicy(state, now: 35).response)
    state.enabled = false
    XCTAssertNil(ResourcePolicy(state, now: 19).response)
    XCTAssertNil(WorkerDefaults.count(state))
  }

  func testGuardRequiresRunningDashboardAndNeverEditsForeignHooks() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let broker = Broker(directory: dir)
    try broker.turn { s, _ in s.samples[s.samples.count - 1].pressure = 4 }
    XCTAssertEqual(ResourcePolicy.current(broker).mode, "off")
    let fd = open(dir.appendingPathComponent("dashboard.lock").path, O_CREAT | O_RDWR, 0o600)
    defer { close(fd) }
    XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
    XCTAssertTrue(ResourcePolicy.current(broker, event: "agent").holding)
    XCTAssertEqual(broker.readCurrent()?.guardHolds, 1)
    try FileManager.default.createDirectory(
      at: dir.appendingPathComponent(".git"), withIntermediateDirectories: false)
    for tool in [AgentTool.codex, .agy] {
      _ = try projectHooks(tool, enable: true, protection: true, at: dir)
      let file = dir.appendingPathComponent(tool.hookFolder! + "/hooks.json")
      let text = try String(contentsOf: file, encoding: .utf8)
      XCTAssertTrue(text.contains("</dev/null"))
      XCTAssertTrue(text.contains("PreToolUse"))
      XCTAssertFalse(text.contains("Bash"))
      XCTAssertThrowsError(try projectHooks(tool, enable: false, at: dir))
      _ = try projectHooks(tool, enable: false, protection: true, at: dir)
    }
    let old = dir.appendingPathComponent(".codex/hooks.json")
    try JSONSerialization.data(
      withJSONObject: protectionSettings(codex: true, includeShell: true, legacy: true),
      options: [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted]
    ).write(to: old)
    XCTAssertThrowsError(try projectHooks(.codex, enable: false, protection: true, at: dir))
    _ = try projectHooks(.codex, enable: false, protection: true, includeShell: true, at: dir)
    XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    let config = try AgentTool.claude.options(
      executable: "claude", claudeHooks: false, protection: true
    ).commands[0][2]
    XCTAssertEqual(config.components(separatedBy: "protect claude-build").count, 2)
    XCTAssertTrue(config.contains("protect claude-build </dev/null"))
    XCTAssertTrue(config.contains("plutil -extract tool_input.command"))
  }

  func testGrowthUsesMatchingCompleteSamples() {
    let folder = DiskFolder(path: "/fixture", key: DiskKey(stat()), bytes: [.build: 2048])
    var next = folder
    next.bytes[.build] = 2048 + 1_048_576
    let first = GrowthPoint(folder, prior: nil, time: 10)
    XCTAssertEqual(GrowthPoint(next, prior: first, time: 40).rate, 2)
    next.partial = true
    XCTAssertNil(GrowthPoint(next, prior: first, time: 40).rate)
  }
}
