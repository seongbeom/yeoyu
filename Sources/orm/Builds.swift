import CryptoKit
import Foundation

// A small, explicit grammar. Never interpret shell strings or write paths,
// script names, arguments or environment values to the scheduler.
struct BuildProfile: Codable, Equatable {
  enum Tool: String, Codable, CaseIterable { case swift, cargo, npm, pnpm }
  enum Action: String, Codable { case build, test, check }
  let tool: Tool
  let action: Action
  let project: String?
  let parallel: Bool

  init?(_ command: [String], cwd: String = FileManager.default.currentDirectoryPath) {
    guard command.count >= 2,
      let name = command[0].split(separator: "/").last,
      let tool = Tool(rawValue: String(name))
    else { return nil }
    self.tool = tool
    let compiler = tool == .swift || tool == .cargo
    let index = !compiler && command[1] == "run" ? 2 : 1
    guard command.indices.contains(index), let action = Action(rawValue: command[index]),
      action != .check || tool == .cargo,
      compiler || index == 2 || action == .test || tool == .pnpm
    else { return nil }
    self.action = action
    // Explicit flags and unrecognized argument layouts always win.
    parallel = compiler && command.count == 2
    let root = ProjectMap().project(at: cwd) ?? cwd
    var info = stat()
    if stat(root, &info) == 0 {
      let bytes = Data(
        "yeoyu-v1/\(info.st_dev)/\(info.st_ino)/\(info.st_birthtimespec.tv_sec)".utf8)
      project = SHA256.hash(data: bytes).prefix(12).map { String(format: "%02x", $0) }.joined()
    } else {
      project = nil
    }
  }

  var key: String {
    "build.\(tool.rawValue).\(action.rawValue).\(parallel ? "worker" : "whole").\(project ?? "unknown")"
  }
  var lock: String? {
    project.map { (tool == .pnpm || tool == .npm ? "node" : tool.rawValue) + "." + $0 }
  }
  var label: String { tool.rawValue + " " + action.rawValue }
  func command(_ original: [String], slots: Int) -> [String] {
    parallel ? original + ["-j", String(slots)] : original
  }
}

// Only an opted-in child inherits this private directory. No shell startup
// files, PATH on disk, tool installations or project files are touched.
final class BuildScope {
  static let marker = "YEOYU_BUILD_SCOPE"
  let root: URL
  let tools: [BuildProfile.Tool]

  static var path: String {
    getenv("PATH").flatMap { String(validatingUTF8: $0) } ?? "/usr/bin:/bin"
  }
  static func available(in path: String) -> [BuildProfile.Tool] {
    let folders = path.split(separator: ":").filter { $0.first == "/" }
    return BuildProfile.Tool.allCases.filter { tool in
      folders.contains { folder in
        let file = String(folder) + "/" + tool.rawValue
        var st = stat()
        return stat(file, &st) == 0 && st.st_mode & S_IFMT == S_IFREG && access(file, X_OK) == 0
      }
    }
  }

  init(broker: Broker, id: UUID, lookup: String = BuildScope.path) throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("yeoyu-build-" + UUID().uuidString, isDirectory: true)
    guard !folder.path.contains(":"), mkdir(folder.path, 0o700) == 0 else {
      throw Problem("세션 전용 빌드 폴더 생성 실패")
    }
    root = folder
    tools = Self.available(in: lookup)
    do {
      for tool in tools {
        let url = folder.appendingPathComponent(tool.rawValue)
        let args = [
          binaryPath, "--state-dir", broker.directory.path, "_build", folder.path,
          id.uuidString, tool.rawValue,
        ]
        let script = "#!/bin/sh\nexec " + args.map(quote).joined(separator: " ") + " \"$@\"\n"
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o700)
        guard fd >= 0 else { throw Problem("세션 빌드 연결 실패") }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try handle.write(contentsOf: Data(script.utf8))
        try handle.close()
      }
    } catch {
      try? FileManager.default.removeItem(at: folder)
      throw error
    }
  }
  deinit { try? FileManager.default.removeItem(at: root) }

  // No real build or model for this probe. An isolated child must find the
  // private entry and pass through to a known fixture without reserving.
  static func probe() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(
      "yeoyu-test-" + UUID().uuidString)
    guard mkdir(dir.path, 0o700) == 0 else { throw Problem("검사 폴더 생성 실패") }
    defer { try? FileManager.default.removeItem(at: dir) }
    let stub = dir.appendingPathComponent("swift")
    try Data("#!/bin/sh\n[ \"$1\" = --version ] && [ -z \"$YEOYU_BUILD_SCOPE\" ]\n".utf8)
      .write(to: stub, options: .withoutOverwriting)
    guard chmod(stub.path, 0o700) == 0 else { throw Problem("모의 실행 파일 생성 실패") }
    let scope = try BuildScope(broker: Broker(directory: dir), id: UUID(), lookup: dir.path)
    defer { withExtendedLifetime(scope) {} }
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/bin/sh")
    process.arguments = [
      "-c", "[ \"$(command -v swift)\" = \"$YEOYU_BUILD_SCOPE/swift\" ] && swift --version",
    ]
    process.currentDirectoryURL = dir
    process.environment = [
      "HOME": dir.path, "PATH": scope.root.path + ":" + dir.path, marker: scope.root.path,
    ]
    process.standardInput = FileHandle.nullDevice
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw Problem("모의 경로 연결 실패") }
    var state = Scheduler()
    state.capacity = 2
    state.memoryBudget = 4096
    var opts = try Options(["--", "swift", "build"], split: false)
    opts.build = BuildProfile(opts.commands[0], cwd: dir.path)
    let request = opts.lease(.job, count: 2)
    guard request.build?.parallel == true,
      state.forecast(request, now: request.queued).wouldGrant == 2
    else {
      throw Problem("모의 배정 실패")
    }
  }

  func withPath<T>(_ body: () throws -> T) throws -> T {
    let old = Self.path
    guard getenv(Self.marker) == nil else { throw Problem("이미 세션 빌드 조절이 켜져 있습니다.") }
    defer {
      setenv("PATH", old, 1)
      unsetenv(Self.marker)
    }
    guard setenv(Self.marker, root.path, 1) == 0,
      setenv("PATH", root.path + ":" + old, 1) == 0
    else {
      throw Problem("세션 빌드 경로 설정 실패")
    }
    return try body()
  }

  // Strip only our own entry. Keep changes made by the agent (e.g. a node
  // version manager). A managed build must never reserve again in a child.
  static func leave(_ directory: String? = nil) throws {
    let dir = directory ?? getenv(marker).flatMap { String(validatingUTF8: $0) }
    guard let dir, dir.hasPrefix("/"), !dir.contains(":"),
      URL(fileURLWithPath: dir).lastPathComponent.hasPrefix("yeoyu-build-")
    else {
      if directory != nil { throw Problem("잘못된 세션 경로") }
      return
    }
    let clean = path.components(separatedBy: ":").filter {
      $0 != dir
        && (!$0.hasPrefix("/")
          || URL(fileURLWithPath: $0).resolvingSymlinksInPath().path
            != URL(fileURLWithPath: dir).resolvingSymlinksInPath().path)
    }.joined(separator: ":")
    guard !clean.isEmpty, setenv("PATH", clean, 1) == 0 else { throw Problem("원래 도구 경로 없음") }
    unsetenv(marker)
  }

  static func route(_ args: [String], broker: Broker) throws -> Int32 {
    guard args.count >= 3, let id = UUID(uuidString: args[1]),
      BuildProfile.Tool(rawValue: args[2]) != nil
    else { throw Problem("세션 인자 오류") }
    let command = Array(args.dropFirst(2))
    try leave(args[0])
    guard let profile = BuildProfile(command) else {
      var raw = command.map { strdup($0) } + [nil]
      let file = raw[0]!
      execvp(file, &raw)
      return errno == ENOENT ? 127 : 126
    }
    var opts = try Options(["--"] + command, split: false)
    opts.build = profile
    opts.origin = id
    return try Runner(broker: broker, kind: .job, options: opts).execute()
  }
}
