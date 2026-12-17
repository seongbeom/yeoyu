import XCTest

@testable import orm

final class ComparativeDetectionTests: XCTestCase {
  func testClaudeProjectHookPreservesLocalEditsAndSymlinks() throws {
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(
      at: root.appendingPathComponent(".git"), withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let folder = root.appendingPathComponent(".claude")
    let file = folder.appendingPathComponent("settings.local.json")
    func change(_ enable: Bool) throws {
      _ = try projectHooks(.claude, enable: enable, protection: true, at: root)
    }
    try fm.createSymbolicLink(at: folder, withDestinationURL: root)
    XCTAssertThrowsError(try change(true))
    try fm.removeItem(at: folder)
    try change(true)
    let original = try Data(contentsOf: file)
    XCTAssertTrue(
      String(decoding: original, as: UTF8.self).contains("protect claude-build </dev/null"))
    try change(false)
    let last = try JSONSerialization.data(
      withJSONObject: protectionSettings(codex: false, versionTwo: true),
      options: [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted])
    XCTAssertNotEqual(original, last)
    try last.write(to: file)
    try change(false)
    XCTAssertFalse(fm.fileExists(atPath: file.path))
    let prior = try JSONSerialization.data(
      withJSONObject: protectionSettings(codex: false, previousFilter: true),
      options: [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted])
    XCTAssertNotEqual(original, prior)
    try prior.write(to: file)
    try change(false)
    XCTAssertFalse(fm.fileExists(atPath: file.path))
    try change(true)
    try Data("{}".utf8).write(to: file)
    XCTAssertThrowsError(try change(true))
    XCTAssertThrowsError(try change(false))
    XCTAssertEqual(try Data(contentsOf: file), Data("{}".utf8))
  }

  // The same synthetic rows feed the independent Rust replay. TaskRow has
  // no argv field. Never consult live processes, directories, or ports.
  func testSharedDetectionFixtures() throws {
    let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("fixtures/detection.txt")
    var cases = [String: [TaskRow]]()
    for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
    where !line.hasPrefix("#") {
      let parts = line.split(separator: " ")
      XCTAssertEqual(parts.count, 6)
      let key = Identity(try XCTUnwrap(Int32(parts[1])), try XCTUnwrap(UInt64(parts[3])))
      cases[String(parts[0]), default: []].append(
        TaskRow(
          key: key, parent: try XCTUnwrap(Int32(parts[2])), name: String(parts[4]), ns: 0, rss: 1))
    }
    let expected = [
      "named": [10, 10], "extra": [2, 2], "negative": [0, 0], "wrapper": [0, 0],
      "tree": [1, 4], "nested": [2, 3], "reuse": [1, 1],
    ]
    XCTAssertEqual(cases.keys.sorted(), expected.keys.sorted())
    for name in cases.keys.sorted() {
      var watch = AgentWatch()
      let report = watch.sample(
        Forest(try XCTUnwrap(cases[name])), previous: nil, now: 1,
        marked: [], rules: WatchRules(), resolve: { _ in nil }, ports: { _ in [] })
      if name == "wrapper" {
        let tools: [AgentTool] = [.claude, .codex, .gemini, .amp, .aider]
        var rows = try XCTUnwrap(cases[name])
        var jobs = [Lease]()
        for i in tools.indices {
          let owner = Identity(Int32(900 + i), 3)
          rows[i].parent = owner.pid
          rows.append(TaskRow(key: owner, parent: 1, name: "orm", ns: 0, rss: 1))
          jobs.append(
            Lease(
              owner: owner, kind: .job, limit: 1, priority: 0, queued: 0, touched: 0,
              agent: tools[i], started: 1, children: [rows[i].key]))
        }
        var linked = Forest(rows)
        linked.recognizeWrappers(jobs)
        let verified = watch.sample(
          linked, previous: nil, now: 2, marked: [], rules: WatchRules(), resolve: { _ in nil },
          ports: { _ in [] })
        XCTAssertEqual(verified.live, 5)
        XCTAssertEqual(Set(verified.trees.map(\.name)), Set(tools.map(\.title)))
        print("YEOYU verified wrapper roots=\(verified.live)")
        rows[0].key = Identity(rows[0].key.pid, 11)
        rows[1].parent = 1
        rows[2].name = "python3.evil"
        rows[3 + tools.count].key = Identity(rows[3].parent, 4)
        jobs[4].orphan = true
        var stale = Forest(rows)
        stale.recognizeWrappers(jobs)
        XCTAssertTrue(stale.index.values.allSatisfy { $0.launchedAgent == nil })
      }
      let all = report.trees.flatMap(\.members)
      XCTAssertEqual(Set(all).count, all.count)
      XCTAssertEqual([report.live, all.count], expected[name], name)
      print("YEOYU replay \(name) roots=\(report.live) members=\(all.count)")
    }
  }
}
