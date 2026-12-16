import XCTest

@testable import orm

final class AgentTests: XCTestCase {
  func workingFolder() throws -> URL {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    addTeardownBlock { try FileManager.default.removeItem(at: base) }
    return base
  }

  func testLaunchUsesLiteralPathsAndDeletesTemporaryScript() throws {
    let dir = try workingFolder()
    let project = dir.appendingPathComponent("test's $(touch unexpected) ; &")
    try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    let stub = project.appendingPathComponent("fake yeoyu")
    try "#!/bin/sh\npwd\nprintf '%s\\n' \"$@\"\n".write(to: stub, atomically: true, encoding: .utf8)
    XCTAssertEqual(chmod(stub.path, 0o700), 0)
    for tool in AgentTool.allCases {
      let executable = project.appendingPathComponent(tool.rawValue)
      try FileManager.default.createSymbolicLink(at: executable, withDestinationURL: stub)
      let launch = TerminalLaunch(
        project: project, tool: tool, executable: executable,
        claudeHooks: tool == .claude)
      let command = try launch.prepare(binary: stub.path, temporary: dir)
      var info = stat()
      XCTAssertEqual(lstat(command.path, &info), 0)
      XCTAssertEqual(info.st_mode & 0o777, 0o700)
      let process = Process()
      process.executableURL = command
      process.currentDirectoryURL = dir
      let output = Pipe()
      process.standardOutput = output
      try process.run()
      process.waitUntilExit()
      XCTAssertEqual(process.terminationStatus, 0)
      let lines = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        .split(separator: "\n").map(String.init)
      XCTAssertEqual(
        URL(fileURLWithPath: lines[0]).resolvingSymlinksInPath().path,
        project.resolvingSymlinksInPath().path)
      let expected =
        ["agent", tool.rawValue] + (tool == .claude ? ["--claude-hooks"] : [])
        + ["--executable", executable.path]
      XCTAssertEqual(Array(lines.dropFirst()), expected)
      XCTAssertFalse(FileManager.default.fileExists(atPath: command.path))
      XCTAssertFalse(
        FileManager.default.fileExists(atPath: dir.appendingPathComponent("unexpected").path))
    }
  }

  func testToolDiscoveryChecksExecutableWithoutRunningIt() throws {
    let dir = try workingFolder()
    let target = dir.appendingPathComponent("agy")
    try "#!/bin/sh\nexit 33\n".write(to: target, atomically: true, encoding: .utf8)
    XCTAssertNil(AgentTool.agy.find(in: [dir]))
    XCTAssertEqual(chmod(target.path, 0o700), 0)
    XCTAssertEqual(AgentTool.agy.find(in: [dir])?.path, target.path)
    XCTAssertFalse(AgentTool.codex.accepts(target))
    XCTAssertFalse(AgentTool.claude.accepts(dir))
    XCTAssertThrowsError(try AgentTool.agy.options(executable: target.path, claudeHooks: true))
    let standard = try AgentTool.claude.options(executable: "claude", claudeHooks: false)
    XCTAssertEqual(standard.commands, [["claude"]])
    let optIn = try AgentTool.claude.options(executable: "claude", claudeHooks: true)
    XCTAssertEqual(optIn.commands[0][1], "--settings")
    XCTAssertFalse(optIn.commands[0][2].contains("PreToolUse"))
    XCTAssertTrue(optIn.commands[0][2].contains("SessionStart"))
  }

  func testAgentStartupWaitsAndReturnsSlotWithoutEndingSession() throws {
    let options = try AgentTool.agy.options(executable: "/private/fixture/agy", claudeHooks: false)
    var state = Scheduler()
    state.capacity = 0
    state.memoryBudget = 2048
    let job = options.lease(.job, count: 1)
    let now = job.queued
    state.jobs = [job]
    state.allocate(now: now)
    XCTAssertEqual(state.waiting, 1)
    state.capacity = 1
    state.allocate(now: now + 1)
    state.jobs[0].peak = 432
    state.sweep(now: now + 10) { _ in true }
    XCTAssertEqual(state.reserved, 1)
    state.sweep(now: now + 11) { _ in true }
    XCTAssertEqual(state.reserved, 0)
    XCTAssertEqual(state.jobs[0].charge, 0)
    XCTAssertTrue(state.jobs[0].detached)
    XCTAssertEqual(state.history["job.agy"]?.recentMiB, [432])
    state.jobs.append(
      Lease(
        owner: Identity(123, 456), kind: .job, limit: 1,
        priority: 0, queued: now + 11, touched: now + 11))
    state.allocate(now: now + 11)
    XCTAssertEqual(state.jobs[1].granted, 1)
    state.finish(job.id, now: now + 12)
    XCTAssertEqual(state.history["job.agy"]?.recentMiB, [432])
    let encoded = String(decoding: try JSONEncoder().encode(state), as: UTF8.self)
    XCTAssertFalse(encoded.contains("fixture"))
    XCTAssertEqual(
      TaskRow(key: Identity(2, 10), parent: 1, name: "agy", ns: 1, rss: 0).label, "Antigravity")
  }

  func testHookProtectionAndProjectScopeForBothCLIs() throws {
    let root = try workingFolder()
    for tool in [AgentTool.agy, .codex] {
      XCTAssertThrowsError(try projectHooks(tool, enable: true, at: root))
    }
    try FileManager.default.createDirectory(
      at: root.appendingPathComponent(".git"), withIntermediateDirectories: false)
    for tool in [AgentTool.agy, .codex] {
      let directory = root.appendingPathComponent(try XCTUnwrap(tool.hookFolder))
      let file = directory.appendingPathComponent("hooks.json")
      _ = try projectHooks(tool, enable: true, at: root)
      let bytes = try Data(contentsOf: file)
      XCTAssertTrue(String(decoding: bytes, as: UTF8.self).contains("SessionStart"))
      XCTAssertThrowsError(try projectHooks(tool, enable: true, at: root))
      _ = try projectHooks(tool, enable: false, at: root)
      XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
      try Data("custom".utf8).write(to: file)
      XCTAssertThrowsError(try projectHooks(tool, enable: true, at: root))
      XCTAssertThrowsError(try projectHooks(tool, enable: false, at: root))
      XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "custom")
    }
  }
}
