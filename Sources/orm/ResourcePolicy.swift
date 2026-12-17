import Foundation

// The host chooses the event. No parsing of tool input, command or environment.
// A live dashboard owns the lock and refreshes the ledger every three seconds.
enum GuardSource: String, CaseIterable {
  case codex, claude, agy, omp
  var title: String {
    switch self {
    case .codex: return "Codex"
    case .claude: return "Claude Code"
    case .agy: return "agy"
    case .omp: return "omp"
    }
  }
}

struct GuardRecord: Codable {
  var allows = 0
  var holds = 0
}

struct ResourcePolicy: Encodable {
  let mode: String
  let reason: String
  let retrySeconds: Int
  private var measured: String?
  private enum CodingKeys: String, CodingKey { case mode, reason, retrySeconds }

  var guidance: String {
    let context = measured.map { " (" + $0 + ")" } ?? ""
    return "YEOYU · " + reason + context
      + ". Keep running work. Continue reading or reviewing code. Retry after "
      + String(retrySeconds) + "s, one task at a time. Report skipped checks."
  }

  var holding: Bool { mode == "hold" }
  init(_ state: Scheduler?, now: Double, root: Identity? = nil) {
    guard var state, state.enabled, !state.samples.isEmpty, now >= state.latest.time,
      now - state.latest.time < 12
    else {
      mode = "off"
      reason = "실시간 보호 비활성"
      retrySeconds = 0
      return
    }
    state.expireGuards(now: now)
    let sample = state.latest
    var metrics = [String]()
    if sample.spare >= 0 { metrics.append(String(format: "%.1f GiB free", sample.spare)) }
    if sample.cpu >= 0 { metrics.append("CPU " + String(Int(sample.cpu)) + "%") }
    if state.diskLow && sample.disk >= 0 {
      metrics.append(String(format: "%.1f GiB disk free", sample.disk))
    }
    measured = metrics.isEmpty ? nil : metrics.joined(separator: ", ")
    if state.budget(root, now: now)?.exceeded == true {
      mode = "hold"
      reason = "백그라운드 세션 예산 초과"
      retrySeconds = 15
      return
    }
    let s = state.latest
    let low =
      s.spare >= 0
      && s.spare < min(2, Double(ProcessInfo.processInfo.physicalMemory) / bytesPerGiB * 0.08)
    let serial = state.calm < 3 || s.pressure > 1
    let slots = min(state.capacity - state.reserved, Int(state.remainingMiB / Scheduler.guardCost))
    let full = state.guardSlots > 0 && (slots <= 0 || serial)
    if state.memoryHold || (!full && state.remainingMiB < Scheduler.guardCost) {
      mode = "hold"
      reason = state.memoryHold ? state.holdReason : "남은 메모리 예산 부족"
      retrySeconds = 30
      return
    }
    if full || s.pressure >= 4 || state.streak >= 2 || state.capacity == 0 || state.diskLow || low
      || state.reserved >= state.capacity
      || state.jobs.contains(where: { $0.started == nil && state.budgetBlock($0, now: now) == nil })
    {
      mode = "hold"
      reason =
        full
        ? "다른 AI 작업 시작 중 · 다음 측정 대기"
        : state.diskLow
          ? "저장 공간 5 GiB 미만"
          : low
            ? "여유 메모리 부족"
            : s.pressure >= 4
              ? "메모리 위험" : state.streak >= 2 || state.capacity == 0 ? state.reason : "기존 작업 우선"
      retrySeconds = full ? 5 : 30
    } else {
      mode = serial || slots == 1 ? "serial" : "ready"
      reason = mode == "serial" ? "한 번에 하나씩" : "시작 가능"
      retrySeconds = 0
    }
  }

  static func current(_ broker: Broker, event: String? = nil, source: GuardSource? = nil) -> Self {
    guard let state = monitoredState(broker) else { return ResourcePolicy(nil, now: clock) }
    var policy = ResourcePolicy(state, now: clock)
    if policy.mode != "off", let event, ["agent", "build"].contains(event) {
      do {
        // Only a known supervised process can hand off its initial lease.
        // Resolve identities outside the ledger lock, never read command input.
        let lineage =
          state.budgets != nil || state.jobs.contains(where: { $0.shellHost == true })
          ? Forest().lineage(Identity(getppid())) : []
        try broker.turn { scheduler, now in
          let host = lineage.first { key in
            scheduler.jobs.contains { job in
              job.shellHost == true && !job.orphan && job.children.contains(key) && key.alive
            }
          }
          let root = lineage.first { scheduler.budget($0, now: now) != nil }
          policy = scheduler.admitGuard(event, now: now, source: source, host: host, root: root)
        }
      } catch { return ResourcePolicy(nil, now: clock) }
    }
    return policy
  }

  static func monitoredState(_ broker: Broker) -> Scheduler? {
    let fd = open(
      broker.directory.appendingPathComponent("dashboard.lock").path,
      O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var st = stat()
    guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_mode & S_IFMT == S_IFREG,
      flock(fd, LOCK_EX | LOCK_NB) != 0, errno == EWOULDBLOCK,
      let state = broker.readCurrent()
    else { return nil }
    var snapshot = state
    snapshot.expireGuards(now: clock)
    return snapshot
  }

  var response: [String: Any]? {
    guard holding else { return nil }
    return [
      "hookSpecificOutput": [
        "hookEventName": "PreToolUse", "permissionDecision": "deny",
        "permissionDecisionReason": guidance,
      ]
    ]
  }
}

extension Broker {
  // Atomic ledger replacement gives readers a consistent snapshot. Don't use
  // turn(preview:) here: it would refresh a stale sample on a hung dashboard.
  func readCurrent(shellHost: UUID? = nil) -> Scheduler? {
    var dir = stat()
    guard lstat(directory.path, &dir) == 0, dir.st_mode & S_IFMT == S_IFDIR, dir.st_uid == getuid(),
      dir.st_mode & 0o077 == 0
    else { return nil }
    let fd = open(
      directory.appendingPathComponent("ledger-v1.json").path,
      O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var st = stat()
    guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_uid == getuid(),
      st.st_size < 8_388_608, let data = try? file.readToEnd(),
      let saved = try? JSONDecoder().decode(Ledger.self, from: data)
    else { return nil }
    // Some read-only shell sandboxes deny kern.bootsessionuuid. Only the
    // launching session's random lease can then identify this boot. The shell
    // must additionally check sample age and the live ancestor's PID and start time.
    if saved.boot != bootID {
      guard bootID.isEmpty, let shellHost,
        saved.state.jobs.contains(where: { $0.id == shellHost && $0.shellHost == true })
      else { return nil }
    }
    return saved.state
  }
}

func protectionSettings(
  codex: Bool, includeShell: Bool = false, legacy: Bool = false, plugin: Bool = false,
  waitCommand: String? = nil
) -> [String:
  Any]
{
  let executable = plugin ? "\"$CLAUDE_PLUGIN_ROOT\"/../../MacOS/orm" : quote(binaryPath)
  let command = executable + " protect " + (legacy ? "" : (codex ? "codex-" : "claude-"))
  func handler(_ event: String) -> [String: Any] {
    ["type": "command", "command": command + event + " </dev/null", "timeout": 3]
  }
  var hooks: [[String: Any]] = [
    ["matcher": codex ? "^(Agent|spawn_agent)$" : "^(Agent|Task)$", "hooks": [handler("agent")]]
  ]
  if codex && includeShell {
    hooks.append(["matcher": "^Bash$", "hooks": [handler("build")]])
  }
  if !codex {
    if waitCommand != nil { hooks = [] }
    let builds = [
      "swift build", "swift test", "cargo build", "cargo test", "npm test", "npm run build",
      "pnpm test", "pnpm build", "go test", "xcodebuild", "docker build", "pytest",
    ]
    hooks.append([
      "matcher": "^Bash$",
      "hooks": builds.map { build -> [String: Any] in
        var entry = handler("build")
        if let waitCommand {
          entry["command"] = waitCommand + " </dev/null"
          entry["timeout"] = 128
        }
        entry["if"] = "Bash(" + build + " *)"
        return entry
      },
    ])
  }
  return ["hooks": ["PreToolUse": hooks]]
}

func agyProtection(includeShell: Bool = false) -> [String: Any] {
  if includeShell {
    return [
      "yeoyu": [
        "PreToolUse": [
          [
            "matcher": "^invoke_subagent$",
            "hooks": [
              [
                "type": "command", "command": quote(binaryPath) + " protect agy </dev/null",
                "timeout": 3,
              ]
            ],
          ],
          [
            "matcher": "^run_command$",
            "hooks": [
              [
                "type": "command", "command": quote(binaryPath) + " protect agy-shell </dev/null",
                "timeout": 3,
              ]
            ],
          ],
        ]
      ]
    ]
  }
  return [
    "yeoyu": [
      "PreToolUse": [
        [
          "matcher": "^invoke_subagent$",
          "hooks": [
            [
              "type": "command", "command": quote(binaryPath) + " protect agy </dev/null",
              "timeout": 3,
            ]
          ],
        ]
      ]
    ]
  ]
}

// Loaded by omp only for the selected session. Destructure the event name
// only. No tool inputs or model text are sent to the fixed child command.
struct OmpProtection {
  let url: URL
  init(binary: String = binaryPath, includeShell: Bool = false) throws {
    url = FileManager.default.temporaryDirectory.appendingPathComponent(
      "yeoyu-" + UUID().uuidString + ".ts")
    let path = String(decoding: try JSONEncoder().encode(binary), as: UTF8.self)
    let script = """
      import { execFileSync } from 'node:child_process'
      export default function activate(pi) {
        pi.on('tool_call', ({toolName}) => {
          const shell = \(includeShell ? "true" : "false") && toolName === 'bash'
          if (!shell && toolName !== 'task') return
          try {
            const result = execFileSync(\(path), ['protect',shell ? 'omp-shell' : 'omp'], {
              stdio: ['ignore','pipe','ignore'], encoding:'utf8', timeout:3000
            })
            if (result) return JSON.parse(result)
          } catch {}
        })
      }
      """
    let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
    guard fd >= 0 else { throw Problem("omp 세션용 보호 파일을 만들지 못했습니다.") }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    do {
      try handle.write(contentsOf: Data(script.utf8))
      try handle.close()
    } catch {
      try? FileManager.default.removeItem(at: url)
      throw error
    }
  }
}

struct WorkerDefaults {
  static func count(_ state: Scheduler) -> Int? {
    guard state.enabled, !state.samples.isEmpty else { return nil }
    if state.streak > 0 || state.diskLow { return 1 }
    let peers = max(2, state.jobs.filter { $0.agent != nil || $0.shellHost == true }.count)
    return max(
      1, min(4, state.capacity - state.reserved + 1, Int(state.remainingMiB / 1024), cores / peers)
    )
  }

  // Scoped to the launcher's single spawn. Leave user defaults intact.
  static func applying<T>(_ workers: Int, _ body: () throws -> T) rethrows -> T {
    var added = [String]()
    defer { for key in added { unsetenv(key) } }
    for key in [
      "CARGO_BUILD_JOBS", "CMAKE_BUILD_PARALLEL_LEVEL", "CTEST_PARALLEL_LEVEL", "GOMAXPROCS",
      "RAYON_NUM_THREADS", "OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS", "MKL_NUM_THREADS",
    ] {
      if getenv(key) == nil && setenv(key, String(workers), 0) == 0 { added.append(key) }
    }
    if !added.isEmpty { logLine("이번 세션의 빌드 병렬도 기본값 · 최대 \(workers)개 · 기존 설정 우선") }
    return try body()
  }
}

// Serialize the check and the start decision across hosts. Before the next
// system sample has caught up, avoid giving every caller the same free slot.
// No claims about completion or actual work after the host receives a reply.
extension Scheduler {
  // Reserve through the first system sampling interval, even when a CLI
  // request arrives between the preflight answer and the actual launch.
  static let guardCost = 768.0
  var guardSlots: Int { enabled ? guardStarts?.count ?? 0 : 0 }
  var guardMiB: Double { Double(guardSlots) * Self.guardCost }

  mutating func expireGuards(now: Double) {
    let valid: (Double) -> Bool = { (0..<4).contains(now - $0) }
    guardStarts = enabled ? guardStarts?.filter(valid) : nil
    for i in jobs.indices where jobs[i].shellApprovals != nil {
      jobs[i].shellApprovals = enabled ? jobs[i].shellApprovals?.filter(valid) : nil
    }
  }

  mutating func handOffShell(at i: Int, now: Double) {
    expireGuards(now: now)
    guard jobs[i].shellHost == true, !jobs[i].orphan,
      let stamp = jobs[i].shellApprovals?.first,
      let slot = guardStarts?.firstIndex(of: stamp)
    else { return }
    jobs[i].shellApprovals?.removeFirst()
    guardStarts?.remove(at: slot)
  }

  mutating func admitGuard(
    _ event: String, now: Double, source: GuardSource? = nil, host: Identity? = nil,
    root: Identity? = nil
  )
    -> ResourcePolicy
  {
    expireGuards(now: now)
    let index = host.flatMap { key in
      jobs.firstIndex { $0.shellHost == true && !$0.orphan && $0.children.contains(key) }
    }
    if enabled, let index, !jobs[index].detached {
      jobs[index].detached = true
      jobs[index].charge = 0
      jobs[index].granted = 0
      jobs[index].reason = "시작 예약 반환 · 사전 보호 확인"
    }
    let policy = ResourcePolicy(self, now: now, root: root ?? host)
    guard policy.mode != "off" else { return policy }
    if let source {
      var results = guardResults ?? [:]
      var record = results[source.rawValue] ?? GuardRecord()
      if policy.holding { record.holds += 1 } else { record.allows += 1 }
      results[source.rawValue] = record
      guardResults = results
    }
    let label = (source.map { $0.title + " · " } ?? "") + (event == "agent" ? "하위 에이전트" : "셸 작업")
    if policy.holding {
      guardHolds = (guardHolds ?? 0) + 1
      mark(.preflight, now: now)
      record("사전 보호 · " + label + " 보류 · " + policy.reason)
    } else {
      guardAllows = (guardAllows ?? 0) + 1
      guardStarts = (guardStarts ?? []) + [now]
      if event == "build", let index {
        jobs[index].shellApprovals = (jobs[index].shellApprovals ?? []) + [now]
      }
      record("사전 보호 · " + label + " 통과")
    }
    return policy
  }
}
