import CryptoKit
import Foundation

// Host-side selection. Only the fixed event reaches the app. Never interpolate
// a tool argument into a shell command, process argument or file.
extension GuardSource {
  var userFile: String {
    switch self {
    case .claude: return ".claude/settings.json"
    case .codex: return ".codex/hooks.json"
    case .agy: return ".gemini/config/hooks.json"
    case .omp: return ".omp/agent/extensions/yeoyu-guard.ts"
    }
  }

  static let builds = [
    "swift build", "swift test", "cargo build", "cargo test", "cargo check",
    "npm test", "npm run build", "npm run test", "npm ci", "pnpm test", "pnpm build",
    "pnpm run build", "yarn build", "yarn test", "bun test", "go test", "go build",
    "xcodebuild", "docker build", "docker compose build", "pytest", "python -m pytest",
    "python3 -m pytest", "make", "cmake --build", "gradle build", "gradlew test",
    "npx vite build", "vite build", "mvn test", "mvn package", "npx jest", "npx playwright test",
    "npx vitest",
  ]
  // Keep the 2.18.1 spelling for byte-exact project hook removal.
  static func shellPattern(previous: Bool = false) -> String {
    let choices = builds.map { $0.replacingOccurrences(of: " ", with: "[[:blank:]]+") }
      .joined(separator: "|")
    let assign = #"([A-Za-z_][A-Za-z0-9_]*=[^[:space:];&|]*[[:blank:]]+)*"#
    let path = #"([^[:space:];&|]*/)?"#
    let end = #"([[:space:];&|]|$)"#
    if previous {
      return #"(^|[;&|])[[:blank:]]*"# + assign + path + "(" + choices + ")" + end
    }
    // The 2.18.2 selectors used this subset. Skip complete
    // quoted segments and escaped separators before testing a command start.
    let segment = ##"([^"'\\#;&|]|\\.|'[^']*'|"([^"\\]|\\.)*")"##
    let start = "^((" + segment + ")*[;&|])*[[:blank:]]*"
    let env = "(" + path + "env[[:blank:]]+" + assign + ")?"
    let project =
      #"(npm[[:blank:]]+--prefix|pnpm[[:blank:]]+(-C|--dir))[[:blank:]]+"#
      + #"[^[:space:];&|]+[[:blank:]]+(run[[:blank:]]+)?(build|test)"#
    return start + assign + env + path + "(" + choices + "|" + project + ")" + end
  }

  // One shell handler per event. Hosts that ignore per-handler "if" would
  // otherwise reserve a slot and immediately reject the very same tool call.
  // The host shell filters stdin locally. Only a fixed event reaches YEOYU.
  static func buildFilter(_ field: String, previous: Bool = false, versionTwo: Bool = false)
    -> String
  {
    let extract = "/usr/bin/plutil -extract " + field + " raw -o - - 2>/dev/null"
    if previous || versionTwo {
      return extract + " | LC_ALL=C /usr/bin/grep -Eq " + quote(shellPattern(previous: previous))
    }
    return extract + " | LC_ALL=C /usr/bin/awk " + quote(selectionProgram)
  }

  func registration(binary: String) throws -> Data {
    if self == .omp {
      let path = String(decoding: try JSONEncoder().encode(binary), as: UTF8.self)
      let program = String(decoding: try JSONEncoder().encode(Self.selectionProgram), as: UTF8.self)
      return Data(
        """
        import { execFileSync } from 'node:child_process'
        export default function yeoyu(pi) {
          pi.on('tool_call', event => {
            const shell = event.toolName === 'bash'
            if (!shell && event.toolName !== 'task') return
            try {
              if (shell) {
                if (typeof event.input?.command !== 'string') return
                execFileSync('/usr/bin/awk', [\(program)], {
                  input: event.input.command, stdio: ['pipe','ignore','ignore'],
                  env: { LC_ALL:'C' }, timeout: 1000
                })
              }
              const reply = execFileSync(\(path), ['protect', shell ? 'omp-shell' : 'omp'], {
                stdio: ['ignore', 'pipe', 'ignore'], timeout: 3000, encoding: 'utf8'
              })
              if (reply) return JSON.parse(reply)
            } catch {}
          })
        }

        """.utf8)
    }
    let path = quote(binary)
    func handler(_ event: String, field: String? = nil) -> [String: Any] {
      var test = "[ -x " + path + " ]"
      if let field {
        // plutil and awk run inside the host's hook, without passing the
        // payload to YEOYU. A missing field or malformed event passes through.
        test += " && " + Self.buildFilter(field)
      }
      let command = "if " + test + "; then " + path + " protect " + event + " </dev/null; fi"
      return [
        "type": "command", "command": command, "timeout": event == "claude-single-build" ? 15 : 3,
      ]
    }
    let agent =
      self == .agy
      ? "^invoke_subagent$" : self == .codex ? "^(Agent|spawn_agent)$" : "^(Agent|Task)$"
    let shell = [
      self == .agy
        ? handler("agy-shell", field: "toolCall.args.CommandLine")
        : handler(
          self == .claude ? "claude-single-build" : rawValue + "-build", field: "tool_input.command"
        )
    ]
    let events: [[String: Any]] = [
      ["matcher": agent, "hooks": [handler(self == .agy ? "agy" : rawValue + "-agent")]],
      ["matcher": self == .agy ? "^run_command$" : "^Bash$", "hooks": shell],
    ]
    return try JSONSerialization.data(
      withJSONObject: events, options: [.sortedKeys, .withoutEscapingSlashes])
  }
}

// Locate only the direct members of an already validated JSON object. Inserting
// bytes instead of re-encoding settings preserves indentation, numbers and secrets.
private struct SettingsInsertion {
  let bytes: [UInt8]
  let invalid = Problem("표준 JSON 설정이 아니거나 키가 중복되어 원본을 유지했습니다.")

  func member(_ name: String, at start: Int) throws -> Int? {
    guard bytes.indices.contains(start), bytes[start] == 123 else { throw invalid }
    var depth = 0
    var i = start
    var result: Int?
    while i < bytes.count {
      let c = bytes[i]
      if c == 123 || c == 91 { depth += 1 }
      if c == 125 || c == 93 {
        depth -= 1
        if depth == 0 { return result }
      }
      if c == 34 {
        let begin = i
        i += 1
        while i < bytes.count && bytes[i] != 34 {
          i += bytes[i] == 92 ? 2 : 1
        }
        guard i < bytes.count else { throw invalid }
        let colon = skip(i + 1)
        if depth == 1, colon < bytes.count, bytes[colon] == 58,
          try JSONDecoder().decode(String.self, from: Data(bytes[begin...i])) == name
        {
          guard result == nil else { throw invalid }
          result = skip(colon + 1)
        }
      }
      i += 1
    }
    throw invalid
  }

  func skip(_ offset: Int) -> Int {
    var i = offset
    while i < bytes.count && [9, 10, 13, 32].contains(bytes[i]) { i += 1 }
    return i
  }

  // Split direct members of a validated JSON collection without re-encoding
  // unrelated values. Reject duplicate keys inside any rule we might remove.
  func parts(at start: Int) throws -> [Range<Int>] {
    var ranges = [Range<Int>]()
    var keys = [Set<String>]()
    var begin = start + 1
    var i = start
    while i < bytes.count {
      switch bytes[i] {
      case 123, 91: keys.append([])
      case 125, 93, 44:
        if keys.count == 1 {
          if skip(begin) < i { ranges.append(begin..<i) }
          if bytes[i] != 44 { return ranges }
          begin = i + 1
        }
        if bytes[i] != 44 { keys.removeLast() }
      case 34:
        let quote = i
        i += 1
        while i < bytes.count && bytes[i] != 34 {
          i += bytes[i] == 92 ? 2 : 1
        }
        guard i < bytes.count else { throw invalid }
        let next = skip(i + 1)
        if next < bytes.count && bytes[next] == 58 {
          let key = try JSONDecoder().decode(String.self, from: Data(bytes[quote...i]))
          guard keys[keys.count - 1].insert(key).inserted else { throw invalid }
        }
      default: break
      }
      i += 1
    }
    throw invalid
  }

  func removing(_ events: Data, agy: Bool) throws -> Data {
    let root = skip(0)
    guard let hooks = try member(agy ? "yeoyu" : "hooks", at: root),
      let array = try member("PreToolUse", at: hooks),
      bytes.indices.contains(array), bytes[array] == 91,
      let expected = try JSONSerialization.jsonObject(with: events) as? [[String: Any]]
    else { throw invalid }
    let entries = try parts(at: array)
    var missing = try expected.map {
      try JSONSerialization.data(withJSONObject: $0, options: .sortedKeys)
    }
    var retained = [Range<Int>]()
    for entry in entries {
      let value = try JSONSerialization.jsonObject(with: Data(bytes[entry]))
      let encoded = try JSONSerialization.data(withJSONObject: value, options: .sortedKeys)
      if let index = missing.firstIndex(of: encoded) {
        missing.remove(at: index)
      } else {
        retained.append(entry)
      }
    }
    guard missing.isEmpty else { throw invalid }
    var output = Data()
    func keep(_ ranges: [Range<Int>], in container: Range<Int>) {
      output.append(contentsOf: bytes[..<container.lowerBound])
      for (i, range) in ranges.enumerated() {
        if i > 0 { output.append(44) }
        output.append(contentsOf: bytes[range])
      }
      output.append(contentsOf: bytes[container.upperBound...])
    }
    if agy, retained.isEmpty, try parts(at: hooks).count == 1 {
      let fields = try parts(at: root)
      guard let first = fields.first, let last = fields.last else { throw invalid }
      keep(fields.filter { !$0.contains(hooks) }, in: first.lowerBound..<last.upperBound)
    } else {
      guard let first = entries.first, let last = entries.last else { throw invalid }
      keep(retained, in: first.lowerBound..<last.upperBound)
    }
    // An extra copy, a modified command or a second installation is ambiguous.
    let remainder = try JSONSerialization.jsonObject(with: output)
    let canonical = try JSONSerialization.data(
      withJSONObject: remainder, options: .withoutEscapingSlashes)
    for prefix in ["claude", "codex", "agy", "omp"] {
      guard canonical.range(of: Data(" protect \(prefix)".utf8)) == nil else { throw invalid }
    }
    return output
  }

  func insert(_ events: Data, agy: Bool) throws -> (Int, Data) {
    let root = skip(0)
    let key = agy ? "yeoyu" : "hooks"
    let list = String(decoding: events, as: UTF8.self)
    var target = root
    var addition: String
    if let hooks = try member(key, at: root) {
      guard !agy else { throw Problem("기존 yeoyu 설정을 유지했습니다.") }
      target = hooks
      if let array = try member("PreToolUse", at: hooks) {
        guard bytes.indices.contains(array), bytes[array] == 91 else { throw invalid }
        target = array
        addition = String(list.dropFirst().dropLast())
      } else {
        addition = "\"PreToolUse\":" + list
      }
    } else {
      addition = "\"" + key + "\":{\"PreToolUse\":" + list + "}"
    }
    guard bytes.indices.contains(skip(target + 1)) else { throw invalid }
    if ![125, 93].contains(bytes[skip(target + 1)]) { addition += "," }
    return (target + 1, Data(addition.utf8))
  }
}

struct UserGuard {
  let source: GuardSource
  var home = Broker.home
  // Persist the formula's stable opt link only if it currently points at
  // this exact executable. Never search PATH or substitute a different app.
  static func registrationPath(_ executable: String) -> String {
    let url = URL(fileURLWithPath: executable)
    let parts = url.pathComponents
    guard parts.count >= 8,
      parts.suffix(4).elementsEqual(["Yeoyu.app", "Contents", "MacOS", "orm"]),
      parts[parts.count - 6] == "yeoyu", parts[parts.count - 7] == "Cellar"
    else { return executable }
    let prefix = (0..<7).reduce(url) { path, _ in path.deletingLastPathComponent() }
    let alias = prefix.appendingPathComponent("opt/yeoyu/bin/yeoyu")
    guard alias.resolvingSymlinksInPath().path == executable,
      FileManager.default.isExecutableFile(atPath: alias.path)
    else { return executable }
    return alias.path
  }

  var binary = UserGuard.registrationPath(binaryPath)
  private var name: String { (source.userFile as NSString).lastPathComponent }
  private var receipt: String { ".yeoyu-" + source.rawValue + "-v1.json" }
  private let conflict = Problem("설정이 변경되었거나 안전하게 열 수 없습니다. 원본을 유지했습니다.")
  private static let ruleVersion = 3
  private struct Receipt: Codable {
    let version: Int?
    let before: String?
    let after: String
    let offset: Int
    let count: Int
    let executable: String
  }
  private func digest(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }

  private func directory(create: Bool) throws -> Int32? {
    var fd = open(home.path, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
    guard fd >= 0 else { throw conflict }
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_uid == getuid() else {
      close(fd)
      throw conflict
    }
    for part in source.userFile.split(separator: "/").dropLast().map(String.init) {
      if create && mkdirat(fd, part, 0o700) != 0 && errno != EEXIST {
        close(fd)
        throw conflict
      }
      let next = openat(fd, part, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
      let missing = next < 0 && errno == ENOENT
      close(fd)
      if missing && !create { return nil }
      guard next >= 0 else { throw conflict }
      guard fstat(next, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o022 == 0
      else {
        close(next)
        throw conflict
      }
      fd = next
    }
    return fd
  }

  private func read(_ dir: Int32, _ file: String) throws -> Data? {
    let fd = openat(dir, file, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
    if fd < 0 && errno == ENOENT { return nil }
    guard fd >= 0 else { throw conflict }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var info = stat()
    guard fstat(fd, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG,
      info.st_nlink == 1, info.st_mode & 0o022 == 0, info.st_size <= 1_048_576,
      let data = try handle.read(upToCount: Int(info.st_size) + 1), data.count == info.st_size
    else { throw conflict }
    return data
  }

  // Stage next to the destination and verify the displaced object before
  // discarding it. Never follow links, overwrite concurrent edits or save a
  // second persistent copy of the user's configuration.
  private func replace(_ dir: Int32, _ file: String, old: Data?, new: Data?) throws {
    let tmp = ".yeoyu-" + UUID().uuidString
    if let new {
      let fd = openat(dir, tmp, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
      guard fd >= 0 else { throw conflict }
      let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      do {
        var info = stat()
        if old != nil {
          guard fstatat(dir, file, &info, AT_SYMLINK_NOFOLLOW) == 0, info.st_mode & 0o200 != 0,
            fchmod(fd, info.st_mode & 0o666) == 0
          else { throw conflict }
        }
        try handle.write(contentsOf: new)
        try handle.synchronize()
        try handle.close()
        guard renameatx_np(dir, tmp, dir, file, UInt32(old == nil ? RENAME_EXCL : RENAME_SWAP)) == 0
        else { throw conflict }
      } catch {
        unlinkat(dir, tmp, 0)
        throw error
      }
    } else if renameatx_np(dir, file, dir, tmp, UInt32(RENAME_EXCL)) != 0 {
      throw conflict
    }
    if let old {
      guard (try? read(dir, tmp)) == old else {
        _ = renameatx_np(dir, tmp, dir, file, UInt32(new == nil ? RENAME_EXCL : RENAME_SWAP))
        throw conflict
      }
      unlinkat(dir, tmp, 0)
    }
  }

  private func needsRepair(_ bytes: Data, _ meta: Receipt) -> Bool {
    guard source == .claude, meta.offset >= 0, meta.offset <= bytes.count,
      meta.count > 0, meta.count <= bytes.count - meta.offset
    else { return false }
    let fragment = bytes[meta.offset..<(meta.offset + meta.count)]
    let marker = Data(" protect claude-build </dev/null".utf8)
    guard let first = fragment.range(of: marker) else { return false }
    return fragment[first.upperBound...].range(of: marker) != nil
  }

  // Only current JSON registrations at this exact executable can be
  // reconstructed. Legacy, moved and executable extension files stay strict.
  private func removingCurrentRules(_ current: Data, _ meta: Receipt) throws -> Data {
    guard source != .omp, meta.version == Self.ruleVersion,
      meta.executable == digest(Data(binary.utf8)),
      (try? JSONSerialization.jsonObject(with: current)) is [String: Any]
    else { throw conflict }
    return try SettingsInsertion(bytes: Array(current)).removing(
      source.registration(binary: binary), agy: source == .agy)
  }

  func status() -> String {
    do {
      guard let dir = try directory(create: false) else { return "off" }
      defer { close(dir) }
      guard let data = try read(dir, receipt) else { return "off" }
      let meta = try JSONDecoder().decode(Receipt.self, from: data)
      guard let current = try read(dir, name) else { return "changed" }
      if digest(current) != meta.after {
        _ = try removingCurrentRules(current, meta)
        return "installed"
      }
      guard meta.executable == digest(Data(binary.utf8)) else { return "moved" }
      if needsRepair(current, meta) { return "repair" }
      return (meta.version ?? 1) < Self.ruleVersion ? "outdated" : "installed"
    } catch { return "changed" }
  }

  func apply(enable: Bool, repair: Bool = false, relink: Bool = false) throws {
    guard !relink || (enable && !repair) else { throw conflict }
    let updating = repair || relink
    // A mistyped temporary HOME must not fall back to the login account.
    if let requested = getenv("HOME"), home == Broker.home {
      guard let raw = String(validatingUTF8: requested), raw.hasPrefix("/"),
        URL(fileURLWithPath: raw, isDirectory: true).standardizedFileURL.path
          == home.standardizedFileURL.path
      else { throw conflict }
    }
    guard let dir = try directory(create: enable) else { throw conflict }
    defer { close(dir) }
    guard flock(dir, LOCK_EX | LOCK_NB) == 0 else { throw conflict }
    let current = try read(dir, name)
    var restored = current
    let stamp = try read(dir, receipt)
    if repair && !enable { throw conflict }
    if !enable || updating {
      guard let old = current, let stamp else { throw conflict }
      let meta = try JSONDecoder().decode(Receipt.self, from: stamp)
      if !enable && digest(old) != meta.after {
        let cleaned = try removingCurrentRules(old, meta)
        try replace(dir, name, old: old, new: cleaned)
        try replace(dir, receipt, old: stamp, new: nil)
        return
      }
      guard digest(old) == meta.after, meta.offset >= 0, meta.offset <= old.count,
        meta.count > 0, meta.count <= old.count - meta.offset
      else { throw conflict }
      var original = old
      original.removeSubrange(meta.offset..<(meta.offset + meta.count))
      guard meta.before == nil ? original.isEmpty : digest(original) == meta.before else {
        throw conflict
      }
      if !updating {
        try replace(dir, name, old: old, new: meta.before == nil ? nil : original)
        try replace(dir, receipt, old: stamp, new: nil)
        return
      }
      let moved = meta.executable != digest(Data(binary.utf8))
      guard moved == relink, (meta.version ?? 1) <= Self.ruleVersion,
        relink || needsRepair(old, meta) || (meta.version ?? 1) < Self.ruleVersion
      else {
        throw conflict
      }
      restored = meta.before == nil ? nil : original
    }
    let old = restored
    guard updating || stamp == nil, binary.hasPrefix("/"),
      !binary.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { throw conflict }
    let events = try source.registration(binary: binary)
    var bytes = old ?? Data()
    let offset: Int
    let insertion: Data
    if source == .omp {
      guard old == nil else { throw conflict }
      (offset, insertion) = (0, events)
    } else {
      if old == nil { bytes = Data("{}".utf8) }
      guard (try? JSONSerialization.jsonObject(with: bytes)) is [String: Any],
        bytes.range(of: Data(" protect ".utf8)) == nil
      else { throw conflict }
      (offset, insertion) = try SettingsInsertion(bytes: Array(bytes)).insert(
        events, agy: source == .agy)
    }
    bytes.insert(contentsOf: insertion, at: offset)
    guard bytes.count <= 1_048_576,
      source == .omp || (try? JSONSerialization.jsonObject(with: bytes)) is [String: Any]
    else { throw conflict }
    let meta = Receipt(
      version: Self.ruleVersion,
      before: old.map(digest), after: digest(bytes), offset: old == nil ? 0 : offset,
      count: old == nil ? bytes.count : insertion.count, executable: digest(Data(binary.utf8)))
    let encoded = try JSONEncoder().encode(meta)
    try replace(dir, receipt, old: stamp, new: encoded)
    do { try replace(dir, name, old: current, new: bytes) } catch {
      try? replace(dir, receipt, old: encoded, new: stamp)
      throw error
    }
  }
}
