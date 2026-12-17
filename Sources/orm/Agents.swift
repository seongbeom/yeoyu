import AppKit

enum AgentTool: String, Codable, CaseIterable {
  case codex, claude, agy, gemini, opencode, copilot, aider
  case cursor = "cursor-agent"
  case goose, amp, omp, ollama
  var title: String {
    switch self {
    case .codex: return "Codex"
    case .claude: return "Claude Code"
    case .agy: return "Antigravity (agy)"
    case .gemini: return "Gemini CLI"
    case .opencode: return "OpenCode"
    case .copilot: return "GitHub Copilot"
    case .aider: return "Aider"
    case .goose: return "Goose"
    case .amp: return "Amp"
    case .omp: return "omp"
    case .ollama: return "Ollama"
    case .cursor: return "Cursor Agent"
    }
  }
  var projectHookFile: String { self == .claude ? "settings.local.json" : "hooks.json" }
  var hookFolder: String? {
    switch self {
    case .codex: return ".codex"
    case .agy: return ".agents"
    default: return nil
    }
  }

  // Finder doesn't inherit an interactive shell's search path. Never source a
  // startup file, probe a project bin or run a candidate just to discover it.
  static func directories(home: URL = Broker.home) -> [URL] {
    let local = [
      ".local/bin", ".asdf/shims", ".volta/bin", ".npm-global/bin",
      ".bun/bin", ".local/share/mise/shims", ".nvm/current/bin",
    ]
    return local.map { home.appendingPathComponent($0) }
      + ["/opt/homebrew/bin", "/usr/local/bin"].map { URL(fileURLWithPath: $0) }
  }
  func accepts(_ url: URL) -> Bool {
    var info = stat()
    return url.lastPathComponent == rawValue && stat(url.path, &info) == 0
      && info.st_mode & S_IFMT == S_IFREG && access(url.path, X_OK) == 0
  }
  func find(in directories: [URL] = Self.directories()) -> URL? {
    directories.lazy.map { $0.appendingPathComponent(self.rawValue) }.first(where: accepts)
  }

  func options(executable: String, claudeHooks: Bool, protection: Bool = false) throws -> Options {
    guard !claudeHooks || self == .claude else { throw Problem("세션 훅은 Claude Code에서만 사용할 수 있습니다.") }
    var args = ["--", executable]
    guard !protection || (self == .claude && !claudeHooks) else { throw Problem(helpText) }
    if claudeHooks || protection {
      let data = try JSONSerialization.data(
        withJSONObject: protection ? protectionSettings(codex: false) : settings(),
        options: [.sortedKeys, .withoutEscapingSlashes])
      args += ["--settings", String(decoding: data, as: UTF8.self)]
    }
    var options = try Options(args, split: false)
    options.agent = self
    return options
  }

  static func run(_ args: [String], broker: Broker) throws -> Int32 {
    guard let name = args.first, let tool = Self(rawValue: name) else { throw Problem(helpText) }
    var rest = Array(args.dropFirst())
    let defaults = rest.first == "--workers"
    if defaults { rest.removeFirst() }
    let selective = rest.first == "--guard-builds"
    let gate = selective || rest.first == "--guard-shells"
    if gate { rest.removeFirst() }
    let auto = rest.first == "--auto-builds"
    if auto { rest.removeFirst() }
    let full = rest.first == "--protect-all"
    guard !full || tool == .omp else { throw Problem(helpText) }
    let protection = full || rest.first == "--protect"
    if protection { rest.removeFirst() }
    let hooks = rest.first == "--claude-hooks"
    if hooks { rest.removeFirst() }
    let plugin = rest.first == "--plugin"
    if plugin {
      guard tool == .claude, !hooks, !protection else { throw Problem(helpText) }
      rest.removeFirst()
    }
    var executable = tool.rawValue
    if !rest.isEmpty {
      guard rest.count == 2, rest[0] == "--executable", rest[1].hasPrefix("/"),
        tool.accepts(URL(fileURLWithPath: rest[1]))
      else { throw Problem("선택한 CLI 실행 파일을 확인하세요.") }
      executable = rest[1]
    }
    let extensionFile = protection && tool == .omp ? try OmpProtection(includeShell: full) : nil
    defer { if let extensionFile { try? FileManager.default.removeItem(at: extensionFile.url) } }
    var options = try tool.options(
      executable: executable, claudeHooks: hooks, protection: protection && extensionFile == nil)
    if plugin {
      let folder = URL(fileURLWithPath: binaryPath).deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Resources/yeoyu-claude")
      guard
        [".claude-plugin/plugin.json", "hooks/hooks.json"].allSatisfy({
          FileManager.default.isReadableFile(atPath: folder.appendingPathComponent($0).path)
        })
      else { throw Problem("플러그인이 포함된 YEOYU 앱에서 실행하세요.") }
      options.commands[0] += ["--plugin-dir", folder.path]
    }
    if let extensionFile { options.commands[0] += ["--extension", extensionFile.url.path] }
    options.workerDefaults = defaults
    options.guardShells = gate
    options.buildsOnly = selective
    if auto { logLine("이전 옵션은 무시됩니다. 에이전트의 명령은 직접 실행됩니다.") }
    try BuildScope.leave()
    return try Runner(broker: broker, kind: .job, options: options).execute()
  }
}

// The interaction stays in a real TTY. No AppleScript, injected keystrokes,
// saved shell profile, command input or transcript is needed.
struct TerminalLaunch {
  let project: URL
  let tool: AgentTool
  let executable: URL
  let claudeHooks: Bool
  var protection = false
  var workerDefaults = false
  var guardShells = false
  var buildsOnly = false
  var ompAll = false
  var claudePlugin = false

  func prepare(binary: String = binaryPath, temporary: URL = FileManager.default.temporaryDirectory)
    throws -> URL
  {
    guard !claudePlugin || (tool == .claude && !claudeHooks && !protection),
      tool.accepts(executable), !claudeHooks || tool == .claude,
      (try? project.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    else { throw Problem("프로젝트 폴더와 CLI를 다시 선택하세요.") }
    var arguments = [binary, "agent", tool.rawValue]
    if workerDefaults { arguments.append("--workers") }
    if guardShells { arguments.append(buildsOnly ? "--guard-builds" : "--guard-shells") }
    if protection { arguments.append(ompAll ? "--protect-all" : "--protect") }
    if claudeHooks { arguments.append("--claude-hooks") }
    if claudePlugin { arguments.append("--plugin") }
    arguments += ["--executable", executable.path]
    return try TerminalScript.prepare(project: project, arguments: arguments, temporary: temporary)
  }
  @MainActor func openTerminal(completion: @escaping (String?) -> Void) throws {
    TerminalScript.open(try prepare(), completion: completion)
  }
}

enum TerminalScript {
  static func prepare(project: URL, arguments: [String], temporary: URL) throws -> URL {
    let url = temporary.appendingPathComponent("YEOYU-" + UUID().uuidString + ".command")
    // Only fixed argument shapes. Shell punctuation in all paths is literal.
    let source = """
      #!/bin/sh
      set -e
      /bin/rm \(quote(url.path))
      cd \(quote(project.path))
      exec \(arguments.map(quote).joined(separator: " "))
      """
    let fd = Darwin.open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o700)
    guard fd >= 0 else { throw Problem("임시 실행 파일을 만들 수 없습니다.") }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    do {
      try handle.write(contentsOf: Data((source + "\n").utf8))
      try handle.close()
    } catch {
      try? FileManager.default.removeItem(at: url)
      throw Problem("임시 실행 파일 기록 실패")
    }
    return url
  }

  @MainActor static func open(_ file: URL, completion: @escaping (String?) -> Void) {
    let terminal = URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")
    DispatchQueue.main.asyncAfter(deadline: .now() + 60) {
      try? FileManager.default.removeItem(at: file)
    }
    let config = NSWorkspace.OpenConfiguration()
    config.addsToRecentItems = false
    NSWorkspace.shared.open([file], withApplicationAt: terminal, configuration: config) {
      _, error in
      DispatchQueue.main.async {
        if error != nil { try? FileManager.default.removeItem(at: file) }
        completion(error == nil ? nil : "Terminal을 열 수 없습니다. 터미널 탭의 직접 실행 방법을 확인하세요.")
      }
    }
  }
}
