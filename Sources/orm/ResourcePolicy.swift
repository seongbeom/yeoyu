import Foundation
import Telemetry

// Compatibility only for a client already running when its user hook was
// replaced. Legacy shells have no tool-use ID on stdin. Bound the approximation
// to the same host PID + birth time, one short burst and the original slot.
struct LegacyClaudeStart: Codable {
  let host: Identity
  let time: Double
  let requested: Double
  var remaining: Int

  static func caller() -> (Identity, Double)? {
    let receipt = Broker.home.appendingPathComponent(".claude/.yeoyu-claude-v1.json")
    var st = stat()
    guard lstat(receipt.path, &st) == 0, st.st_uid == getuid(),
      st.st_mode & S_IFMT == S_IFREG
    else { return nil }
    var started: UInt64 = 0
    let key = Identity(hook_host(&started))
    let repaired =
      UInt64(max(0, st.st_mtimespec.tv_sec)) * 1_000_000
      + UInt64(st.st_mtimespec.tv_nsec / 1000)
    guard key.pid > 1, key.stamp > 0, started > 0, key.stamp < repaired else { return nil }
    return (key, Double(started) / 1_000_000)
  }
}

// This affects counting only. Never reuse a denial to decide if work can start.
struct LegacyClaudeHold: Codable {
  let host: Identity
  let time: Double
  let requested: Double
  let reason: String
  var remaining: Int
}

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
  private var transient = false
  private var measured: String?
  private enum CodingKeys: String, CodingKey { case mode, reason, retrySeconds }

  // Keep only one coarse category per final response, never the tool input.
  static func category(_ reason: String) -> String {
    if reason.contains("시작 예약") || reason.contains("다른 AI 작업") { return "reservation" }
    if reason.contains("스왑") { return "swap" }
    if reason.contains("디스크") || reason.contains("저장 공간") { return "disk" }
    if reason.contains("메모리") { return "memory" }
    if reason.contains("CPU") { return "cpu" }
    if reason.contains("예산") { return "budget" }
    return "other"
  }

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
    let blocked: String?
    if state.memoryHold {
      blocked = state.holdReason
      transient =
        (state.memoryRecovery ?? 0) > 0 && s.pressure <= 2
        && !state.burstRisk && state.pressureHistory?.swapActive != true
        && s.spare >= 4 && !state.diskLow
    } else if state.diskLow {
      blocked = "저장 공간 5 GiB 미만"
    } else if low {
      blocked = "여유 메모리 부족"
    } else if state.streak >= 2 || state.capacity == 0 {
      blocked = state.reason
    } else if state.reserved - state.guardSlots >= state.capacity
      || state.jobs.contains(where: { $0.started == nil && state.budgetBlock($0, now: now) == nil })
    {
      blocked = "기존 작업 우선"
    } else if !full && state.remainingMiB < Scheduler.guardCost {
      blocked = "남은 메모리 예산 부족"
    } else {
      blocked = nil
    }
    if let blocked {
      mode = "hold"
      reason = blocked
      retrySeconds = 30
    } else if full {
      mode = "hold"
      transient = true
      reason = "방금 허용한 작업의 시작 예약 · 최대 4초"
      retrySeconds = 5
    } else {
      mode = serial || slots == 1 ? "serial" : "ready"
      reason = mode == "serial" ? "한 번에 하나씩" : "시작 가능"
      retrySeconds = 0
    }
  }

  static func current(
    _ broker: Broker, event: String? = nil, source: GuardSource? = nil, cachedClaude: Bool = false,
    waitForStart: Bool = false
  ) -> Self {
    guard let state = monitoredState(broker) else { return ResourcePolicy(nil, now: clock) }
    var policy = ResourcePolicy(state, now: clock)
    if policy.mode != "off", let event, ["agent", "build"].contains(event) {
      do {
        // Only a known supervised process can hand off its initial lease.
        // Resolve identities outside the ledger lock, never read command input.
        let lineage =
          state.budgets != nil || state.jobs.contains(where: { $0.shellHost == true })
          ? Forest().lineage(Identity(getppid())) : []
        let legacy =
          cachedClaude && source == .claude && event == "build" ? LegacyClaudeStart.caller() : nil
        var waited = false
        let deadline = clock + 10
        while true {
          var retry = false
          try broker.turn { scheduler, now in
            let host = lineage.first { key in
              scheduler.jobs.contains { job in
                job.shellHost == true && !job.orphan && job.children.contains(key) && key.alive
              }
            }
            let root = lineage.first { scheduler.budget($0, now: now) != nil }
            var candidate = scheduler
            policy = candidate.admitGuard(
              event, now: now, source: source, host: host, root: root, legacy: legacy?.0,
              requested: legacy?.1)
            // Commit exactly one decision, even if several hosts race for the same slot.
            retry = waitForStart && policy.transient && now < deadline
            if !retry {
              if waited && source == .claude && policy.mode != "off" {
                var count = candidate.claudeRechecks ?? GuardRecord()
                if policy.holding { count.holds += 1 } else { count.allows += 1 }
                candidate.claudeRechecks = count
              }
              scheduler = candidate
            }
          }
          if !retry { break }
          waited = true
          // Never keep the ledger locked during a wait or launch any command here.
          Thread.sleep(forTimeInterval: min(0.5, max(0, deadline - clock)))
          guard let fresh = monitoredState(broker), fresh.enabled else {
            return ResourcePolicy(nil, now: clock)
          }
          if clock - fresh.latest.time >= 12 { return policy }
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
    guard let data = try? ledgerBytes(),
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
  waitCommand: String? = nil, previousClaude: Bool = false, previousFilter: Bool = false,
  versionTwo: Bool = false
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
    if !previousClaude {
      let check = waitCommand ?? (command + "build")
      let filtered =
        "if "
        + GuardSource.buildFilter(
          "tool_input.command", previous: previousFilter, versionTwo: versionTwo)
        + "; then " + check + " </dev/null; fi"
      hooks.append([
        "matcher": "^Bash$",
        "hooks": [
          ["type": "command", "command": filtered, "timeout": waitCommand == nil ? 3 : 128]
        ],
      ])
      return ["hooks": ["PreToolUse": hooks]]
    }
    // Only for byte-for-byte removal of a previous project installation.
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
    legacyClaudeHolds =
      enabled
      ? legacyClaudeHolds?.filter {
        valid($0.time) && $0.remaining > 0
      } : nil
    let starts = guardStarts ?? []
    legacyClaudeStarts = legacyClaudeStarts?.filter {
      $0.remaining > 0 && starts.contains($0.time)
    }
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
    root: Identity? = nil, legacy: Identity? = nil, requested: Double? = nil
  )
    -> ResourcePolicy
  {
    expireGuards(now: now)
    let caller = source == .claude && event == "build" ? legacy : nil
    if let caller,
      let i = legacyClaudeStarts?.firstIndex(where: {
        // Use shell creation time. CLI startup and ledger locking can take longer
        // than the burst, particularly while the Mac is busy.
        $0.host == caller && abs($0.requested - (requested ?? now)) < 0.4
      }),
      let start = legacyClaudeStarts?[i].time, let slot = guardStarts?.firstIndex(of: start)
    {
      // Recheck pressure without charging this host for its own start twice.
      var snapshot = self
      snapshot.guardStarts?.remove(at: slot)
      let reply = ResourcePolicy(snapshot, now: now, root: root ?? host)
      if !reply.holding {
        legacyClaudeStarts?[i].remaining -= 1
        return reply
      }
    }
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
    if let caller, policy.holding {
      let started = requested ?? now
      if let index = legacyClaudeHolds?.firstIndex(where: {
        $0.host == caller && $0.reason == policy.reason && abs(started - $0.requested) < 0.4
      }) {
        legacyClaudeHolds?[index].remaining -= 1
        repeatedClaudeHolds = (repeatedClaudeHolds ?? 0) + 1
        return policy
      }
      let hold = LegacyClaudeHold(
        host: caller, time: now, requested: started,
        reason: policy.reason, remaining: 31)
      legacyClaudeHolds = Array((legacyClaudeHolds ?? []).suffix(63)) + [hold]
    }
    if let source {
      var results = guardResults ?? [:]
      var record = results[source.rawValue] ?? GuardRecord()
      if policy.holding {
        record.holds += 1
        if holdReasons == nil { holdReasons = [:] }
        holdReasons?[ResourcePolicy.category(policy.reason), default: 0] += 1
      } else {
        record.allows += 1
      }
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
      if let caller {
        legacyClaudeStarts =
          (legacyClaudeStarts ?? []) + [
            LegacyClaudeStart(host: caller, time: now, requested: requested ?? now, remaining: 31)
          ]
      }
      if event == "build", let index {
        jobs[index].shellApprovals = (jobs[index].shellApprovals ?? []) + [now]
      }
      record("사전 보호 · " + label + " 통과")
    }
    return policy
  }
}
