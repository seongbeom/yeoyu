import Foundation
import Telemetry

// Only short-lived, CPU-heavy workers. Never the agent, IDE, launcher,
// a detached process, a listening server or the dashboard's own ancestors.
struct WorkerSelection {
  static let compilers: Set<String> = [
    "swift-frontend", "swiftc", "swift-driver", "swift-build", "swift-test", "clang", "clang++",
    "cc1", "rustc", "cargo", "go", "compile", "link", "xcodebuild", "xctest", "pytest", "jest",
    "vitest", "esbuild", "tsc", "webpack", "ninja", "cmake", "ctest", "make", "javac",
  ]
  // Priority changes are reversible. Do not expand the separate exit policy.
  static let builds = compilers.union([
    "clang-frontend", "swift-autolink-extract", "swift-package", "g++", "gcc", "cc1plus",
    "ld", "ld64", "ld.lld", "rustdoc", "clippy-driver", "zig", "kotlinc", "mypy", "ruff",
    "biome", "eslint", "rollup", "turbo", "pytest-3", "gradle", "dotnet-test",
  ])
  static let runtimes: Set<String> = [
    "node", "bun", "deno", "Python", "python", "python3", "ruby", "java",
  ]
  private(set) var eligible = Set<Identity>()
  private(set) var sessions = Set<Identity>()
  private(set) var accelerated = Set<Identity>()
  private var hot = Set<Identity>()
  private var quiet = [Identity: Int]()
  private var memory = [Identity: Double]()
  private var lastSample = -Double.infinity

  mutating func choose(
    _ forest: Forest, report: WatchReport, state: Scheduler, active: Set<Identity>,
    enabled: Bool, now: Double, mayLower: (Identity) -> Bool = { _ in true }
  ) -> Set<Identity> {
    guard enabled, state.enabled, !state.samples.isEmpty, (0..<10).contains(now - state.latest.time)
    else {
      self = WorkerSelection()
      return []
    }
    accelerated.removeAll()
    eligible.removeAll()
    sessions.removeAll()
    let fresh = state.latest.time != lastSample
    if state.latest.time - lastSample > 9 {
      hot.removeAll()
      memory.removeAll()
    }
    var currentMemory = [Identity: Double]()
    lastSample = state.latest.time
    let protected = Set(forest.lineage(Identity(getpid())))
    let siblings = Dictionary(grouping: forest.index.values, by: \.parent)
    var candidates = [(Identity, Double)]()
    var warm = Set<Identity>()
    var nextQuiet = [Identity: Int]()
    var keep = Set<Identity>()
    let pressured = state.streak >= 2 || state.critical >= 1 || state.memoryHold
    var exceeding = Set<Identity>()
    var pool = [(Identity, Double, Bool)]()
    var concurrent = [(root: Identity, worker: Identity, cpu: Double)]()
    for tree in report.trees where tree.live {
      guard let root = forest.index[tree.id.pid], root.key == tree.id, root.label != nil,
        root.name != "Orca"
      else { continue }
      let budget = state.budget(tree.id, now: now)
      let excess = budget?.exceeded == true
      for id in tree.members
      where id != tree.id && !protected.contains(id) && !tree.detached.contains(id) {
        guard let row = forest.index[id.pid], row.key == id, id.stamp != 0,
          let ports = report.ports[id], ports.isEmpty
        else { continue }
        // Go creates per-package binaries. Match the suffix only while
        // the verified direct parent is the go tool. Never retain its name.
        let goTest = row.name.hasSuffix(".test") && forest.index[row.parent]?.name == "go"
        let compiler = Self.builds.contains(row.name) || goTest
        // Generic interpreters may host the IDE or a language server. Only
        // consider leaf workers under an agent shell or a known build parent.
        let direct =
          row.parent == root.key.pid
          && [
            "claude", "codex", "agy", "gemini", "opencode", "omp", "aider", "amp", "goose",
            "copilot", "cursor-agent",
          ].contains(root.launchedAgent?.rawValue ?? root.name)
        if !compiler {
          guard Self.runtimes.contains(row.name) || row.versionedPython, siblings[id.pid] == nil,
            direct
              || forest.lineage(id).dropFirst().prefix(while: { $0 != tree.id }).contains(where: {
                guard let parent = forest.index[$0.pid] else { return false }
                if parent.shell || Self.compilers.contains(parent.name) { return true }
                // Node and Python pools often fork without an intervening shell.
                // Require a direct known CLI parent and no listening server.
                return parent.parent == root.key.pid && parent.name == row.name
                  && report.ports[parent.key]?.isEmpty == true
                  && (siblings[parent.key.pid]?.filter { $0.name == row.name }.count ?? 0) >= 2
                  && [
                    "claude", "codex", "agy", "gemini", "omp", "opencode", "aider",
                    "amp", "goose", "cursor-agent", "copilot",
                  ].contains(root.launchedAgent?.rawValue ?? root.name)
              })
          else { continue }
        }
        eligible.insert(id)
        sessions.insert(tree.id)
        // A new worker may finish before a second 3-second sample.
        let age = Date().timeIntervalSince1970 - Double(id.stamp) / 1e6
        let early = (1.25...7).contains(age) && Double(row.ns) / 1e9 >= 0.8 * age
        let cpu = report.processes[id]?.cpu ?? (early ? 80 : 0)
        let nowMiB = report.processes[id]?.memory ?? 0
        currentMemory[id] = nowMiB
        let growth = max(0, nowMiB - (memory[id] ?? nowMiB))
        let expanding =
          (state.memoryHold || state.latest.pressure >= 2) && nowMiB >= 128
          && (growth >= 48 || nowMiB >= 768)
        if excess && cpu >= 12 {
          exceeding.insert(id)
          warm.insert(id)
          candidates.append((id, cpu + 1000))
        }
        // Several medium workers can collectively starve foreground work.
        if cpu >= 20 { pool.append((id, cpu, compiler)) }
        // An expanding task can be limited by memory bandwidth, not CPU.
        // Require measured growth on the same live process and a fresh sample.
        let sudden = fresh && state.memoryHold && growth >= 128 && cpu >= 5
        if fresh && pressured && cpu >= 50 && state.latest.cpu >= 85 {
          concurrent.append((tree.id, id, cpu))
        }
        if sudden || cpu >= (expanding ? 12 : (compiler ? 32 : 65)) {
          if sudden && !hot.contains(id) { accelerated.insert(id) }
          warm.insert(id)
          if pressured && (sudden || early || hot.contains(id) || (compiler && state.critical >= 2))
          {
            candidates.append((id, cpu + (expanding ? min(growth, 300) : 0)))
          }
        }
        if active.contains(id) {
          let idle = sudden || cpu >= 12 ? 0 : (quiet[id] ?? 0) + (fresh ? 1 : 0)
          nextQuiet[id] = idle
          if idle < 2 { keep.insert(id) }
        }
      }
    }
    // When independent agents compete for a core under sustained system
    // pressure, one measured interval suffices. Never include an agent root.
    if Set(concurrent.map(\.root)).count >= 2 {
      let already = Set(candidates.map { $0.0 })
      for item in concurrent where !already.contains(item.worker) {
        warm.insert(item.worker)
        candidates.append((item.worker, item.cpu))
        accelerated.insert(item.worker)
      }
    }
    if pool.count >= 3 && pool.reduce(0, { $0 + $1.1 }) >= 100 {
      for (id, cpu, compiler) in pool where !warm.contains(id) {
        warm.insert(id)
        if pressured && hot.contains(id) && (compiler || cpu >= 25) {
          candidates.append((id, cpu))
        }
      }
    }
    if fresh {
      hot = warm
      memory = currentMemory
    }
    quiet = nextQuiet
    if state.calm >= 3 && fresh && !pressured,
      let release = keep.subtracting(exceeding).min(by: {
        (report.processes[$0]?.cpu ?? 0) < (report.processes[$1]?.cpu ?? 0)
      })
    {
      keep.remove(release)
    }
    for (key, _) in candidates.sorted(by: { $0.1 > $1.1 }) where keep.count < 8 {
      // Ineligible and cooling-down workers must not spend the eight
      // available places before other workers have had a chance.
      if active.contains(key) || mayLower(key) { keep.insert(key) }
    }
    return keep
  }
}

// Compact codes keep helper replies within an atomic pipe write. Only
// fixed categories and counts are retained in the dashboard ledger.
enum PriorityIssue: Int, Codable {
  case permission, readback, adjustment, rollback, helper, channel, portCheck
  var title: String {
    switch self {
    case .permission: return "권한 거부"
    case .readback: return "우선순위 확인 실패"
    case .adjustment: return "우선순위 변경 실패"
    case .rollback: return "우선순위 복원 실패"
    case .helper: return "보조 프로세스 실행 실패"
    case .channel: return "보조 프로세스 응답 실패"
    case .portCheck: return "수신 포트 확인 불가"
    }
  }
}

struct PriorityReceipt: Codable {
  var active = Set<Identity>()
  var lowered = 0
  var restored = 0
  var ended = 0
  var skipped = 0
  var issues = [PriorityIssue]()
  var failed: Int { issues.count }
  mutating func classify(_ code: Int32, restoring: Bool) {
    switch code {
    case PRIORITY_SKIPPED, PRIORITY_LISTENER, ESRCH: skipped += 1
    case PRIORITY_PORTS_UNKNOWN: issues.append(.portCheck)
    case EACCES, EPERM: issues.append(.permission)
    default: issues.append(restoring ? .rollback : .adjustment)
    }
  }
}

// A single unprivileged child owns the temporary changes. EOF on crash,
// a broken channel or 15 seconds without renewal triggers rollback.
struct PriorityOwner {
  var held = Set<Identity>()
  mutating func apply(_ desired: Set<Identity>) -> PriorityReceipt {
    var receipt = PriorityReceipt()
    for id in held {
      let priority = task_priority(id.pid, id.stamp)
      if priority < 0 {
        if !id.alive {
          held.remove(id)
          receipt.ended += 1
        } else {
          receipt.issues.append(.readback)
        }
      } else if priority != 4 {
        // Another actor changed the policy. Never overwrite its choice.
        held.remove(id)
        receipt.skipped += 1
      } else if !desired.contains(id) {
        let result = change_priority(id.pid, id.stamp, 0)
        if result == 0, task_priority(id.pid, id.stamp) == 31 {
          held.remove(id)
          receipt.restored += 1
        } else if !id.alive {
          held.remove(id)
          receipt.ended += 1
        } else {
          receipt.classify(result, restoring: true)
        }
      }
    }
    for id in desired.subtracting(held) where held.count < 8 {
      let result = change_priority(id.pid, id.stamp, 1)
      guard result == 0 else {
        if !id.alive { receipt.skipped += 1 } else { receipt.classify(result, restoring: false) }
        continue
      }
      if task_priority(id.pid, id.stamp) == 4 {
        held.insert(id)
        receipt.lowered += 1
      } else {
        if !id.alive {
          receipt.skipped += 1
        } else {
          // Keep ownership on an inconclusive read. The next cycle or
          // disconnect rollback rechecks both birth and policy before writing.
          held.insert(id)
          receipt.issues.append(.readback)
        }
      }
    }
    receipt.active = Set(held.filter { task_priority($0.pid, $0.stamp) == 4 })
    return receipt
  }

  static func serve() {
    guard isatty(STDIN_FILENO) == 0 else { return }
    _ = fcntl(STDOUT_FILENO, F_SETNOSIGPIPE, 1)
    var owner = PriorityOwner()
    defer {
      for _ in 0..<3 where !owner.held.isEmpty {
        _ = owner.apply([])
        if !owner.held.isEmpty { usleep(30_000) }
      }
    }
    while let desired: Set<Identity> = exchangeRead(STDIN_FILENO, timeout: 15_000),
      desired.count <= 8
    {
      let result = owner.apply(desired)
      if !exchangeWrite(STDOUT_FILENO, result) || desired.isEmpty { return }
    }
  }
}

// Frames fit in one atomic pipe write. No agent input or configuration
// travels over this private pipe.
private func exchangeWrite<T: Encodable>(_ fd: Int32, _ value: T) -> Bool {
  guard let bytes = try? JSONEncoder().encode(value), bytes.count <= 512 else { return false }
  return bytes.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) == $0.count }
}
private func exchangeRead<T: Decodable>(_ fd: Int32, timeout: Int32) -> T? {
  var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
  let deadline = clock + Double(timeout) / 1000
  while true {
    let remaining = deadline - clock
    guard remaining > 0 else { return nil }
    let result = poll(&event, 1, Int32(ceil(remaining * 1000)))
    if result == 1 { break }
    guard result == -1 && errno == EINTR else { return nil }
  }
  var buffer = [UInt8](repeating: 0, count: 512)
  let count = read(fd, &buffer, buffer.count)
  guard count > 0 else { return nil }
  return try? JSONDecoder().decode(T.self, from: Data(buffer.prefix(count)))
}

final class PriorityChannel {
  private var child: Process?
  private var input: FileHandle?
  private var output: FileHandle?
  private let binary: String
  init(binary: String = binaryPath) { self.binary = binary }
  func close() {
    try? input?.close()
    try? output?.close()
    child = nil
    input = nil
    output = nil
  }
  deinit { close() }

  func apply(_ desired: Set<Identity>) -> PriorityReceipt {
    if child == nil && desired.isEmpty { return PriorityReceipt() }
    let starting = child == nil
    if starting {
      let worker = Process()
      let requests = Pipe()
      let replies = Pipe()
      worker.executableURL = URL(fileURLWithPath: binary)
      worker.arguments = ["_priority"]
      worker.environment = [:]
      worker.standardInput = requests
      worker.standardOutput = replies
      worker.standardError = FileHandle.nullDevice
      input = requests.fileHandleForWriting
      output = replies.fileHandleForReading
      _ = fcntl(requests.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
      do {
        try worker.run()
        child = worker
      } catch {
        close()
        return PriorityReceipt(issues: [.helper])
      }
    }
    guard let input, let output, exchangeWrite(input.fileDescriptor, desired),
      let response: PriorityReceipt = exchangeRead(
        output.fileDescriptor, timeout: starting ? 2000 : 1000)
    else {
      close()
      return PriorityReceipt(issues: [.channel])
    }
    if desired.isEmpty { close() }
    return response
  }
}

struct ReliefStats: Codable {
  var eligibleWorkers: Int?
  var eligibleSessions: Int?
  var enabled = true
  var agents = 0
  var linkedRuntimes: Int?
  var active = 0
  var lowered = 0
  var restored = 0
  var ended = 0
  var skipped: Int?
  var accelerated: Int?
  var retryingWorkers: Int?
  var failureCounts: [String: Int]?
  var lastCause: String?
  var lastFailure: String?
  var failures = 0
  mutating func accountIssues(_ update: PriorityReceipt) {
    for issue in update.issues {
      failures += 1
      lastFailure = issue.title
      if failureCounts == nil { failureCounts = [:] }
      failureCounts?[issue.title, default: 0] += 1
    }
  }
  var seconds = 0.0
  var sample = 0.0
  var summary: String {
    if !enabled { return "실행 중인 작업의 우선순위 조절 꺼짐" }
    if active > 0 { return "AI 작업 \(active)개 우선순위 낮춤 · 실행 유지" }
    if lowered == 0 {
      return failures > 0 ? lastFailure ?? "우선순위 조절 실패" : "AI 작업 \(agents)개 관찰 · 우선순위 조절 대상 없음"
    }
    return "우선순위 낮춤 \(lowered)회 · 복원 \(restored)회 · 작업 종료 \(ended)건"
  }
}

// Failed starts never delay a restoration. Birth time is part of the key,
// so a different process reusing the same PID gets an independent attempt.
// This transient state lives only in the dashboard process.
struct PriorityRetry {
  private struct Delay {
    let until: Double
    let seconds: Double
  }
  private var blocked = [Identity: Delay]()
  mutating func prune(_ forest: Forest) {
    blocked = blocked.filter { forest.index[$0.key.pid]?.key == $0.key }
  }
  func permits(_ id: Identity, now: Double) -> Bool {
    guard let retry = blocked[id] else { return true }
    return now >= retry.until
  }
  mutating func record(
    requested: Set<Identity>, previous: Set<Identity>, receipt: PriorityReceipt, now: Double
  ) {
    // A broken helper is a channel failure, not a rejection by those PIDs.
    guard !receipt.issues.contains(.helper), !receipt.issues.contains(.channel) else { return }
    for id in receipt.active { blocked.removeValue(forKey: id) }
    for id in requested.subtracting(previous).subtracting(receipt.active) {
      let delay = min(300, (blocked[id]?.seconds ?? 15) * 2)
      blocked[id] = Delay(until: now + delay, seconds: delay)
    }
  }
  func waiting(now: Double) -> Int { blocked.values.filter { now < $0.until }.count }
}

final class LiveRelief {
  static let preference = "observeRunningWorkersOnly"
  private var retry = PriorityRetry()
  private var selection = WorkerSelection()
  var candidates: Set<Identity> { selection.eligible }
  private let channel = PriorityChannel()
  private(set) var active = Set<Identity>()
  private(set) var stats = ReliefStats()
  func stop() {
    _ = channel.apply([])
    active = []
  }
  // The broker may have sampled the Mac *after* the process snapshot.
  // Use decision time to validate both independently, including lock contention.
  func step(
    _ forest: Forest, report: WatchReport, state: Scheduler, enabled: Bool, measuredAt: Double,
    now: Double = clock
  )
    -> ReliefStats
  {
    retry.prune(forest)
    let desired = selection.choose(
      forest, report: report, state: state, active: active,
      enabled: enabled && (0..<10).contains(now - measuredAt), now: now
    ) { id in
      retry.permits(id, now: now) && task_priority(id.pid, id.stamp) == 31
    }
    let update = channel.apply(desired)
    retry.record(requested: desired, previous: active, receipt: update, now: now)
    stats.retryingWorkers = retry.waiting(now: now)
    stats.enabled = enabled && state.enabled
    stats.agents = report.live
    stats.linkedRuntimes = forest.index.values.filter { $0.launchedAgent != nil }.count
    stats.eligibleWorkers = selection.eligible.count
    stats.eligibleSessions = selection.sessions.count
    stats.seconds +=
      Double(active.intersection(update.active).count) * min(8, max(0, now - stats.sample))
    stats.sample = now
    stats.active = update.active.count
    if update.lowered > 0 {
      stats.lastCause =
        state.memoryHold
        ? state.holdReason
        : state.streak >= 2 || state.critical > 0 ? state.reason : "백그라운드 세션 예산 초과"
    }
    stats.lowered += update.lowered
    stats.restored += update.restored
    stats.ended += update.ended
    stats.skipped = (stats.skipped ?? 0) + update.skipped
    stats.accelerated =
      (stats.accelerated ?? 0)
      + update.active.subtracting(active).intersection(selection.accelerated).count
    stats.accountIssues(update)
    active = update.active
    return stats
  }
}

extension LiveRelief {
  // This diagnostic can affect only its own disposable sleeper. A real
  // background transition, normal rollback and abrupt pipe closure are all
  // checked via proc_pidinfo, independently of the helper's receipts.
  static func probe() throws {
    let sleeper = Process()
    sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
    sleeper.arguments = ["2"]
    sleeper.standardInput = FileHandle.nullDevice
    try sleeper.run()
    defer { sleeper.waitUntilExit() }
    let key = Identity(sleeper.processIdentifier)
    let channel = PriorityChannel()
    func current() -> Int32 { task_priority(key.pid, key.stamp) }
    let start = current()
    guard start == 31 else { throw Problem("기본 우선순위에서만 진단할 수 있습니다.") }
    let stale = Identity(key.pid, key.stamp + 1)
    guard channel.apply([stale]).active.isEmpty, current() == start else {
      throw Problem("프로세스 식별 검사 실패")
    }
    let receipt = channel.apply([key])
    let low = current()
    guard receipt.active.contains(key), low == 4 else { throw Problem("우선순위를 낮추지 못했습니다.") }
    guard channel.apply([]).restored == 1, current() == start else { throw Problem("우선순위 복원 실패") }
    guard channel.apply([key]).lowered == 1, current() == low else { throw Problem("재연결 실패") }
    channel.close()
    for _ in 0..<50 where current() == 4 { usleep(10_000) }
    guard current() == start else { throw Problem("앱 연결 종료 후 복원 실패") }
    // Only the load samples and the tree shape are simulated. The worker
    // identity, policy change, readback and rollback are real.
    let root = TaskRow(key: Identity(900001, 1), parent: 1, name: "codex", ns: 0, rss: 0)
    var agent = AgentWatch()
    var state = Scheduler()
    let controller = LiveRelief()
    defer { controller.stop() }
    var previous: Forest?
    func sample(_ tick: Int, calm: Int = 0) -> ReliefStats {
      let now = Double(tick * 3)
      let row = TaskRow(
        key: key, parent: root.key.pid, name: "swift-frontend",
        ns: UInt64(tick) * 2_500_000_000, rss: 12)
      let forest = Forest([root, row])
      let observed = agent.sample(
        forest, previous: previous, now: now, marked: [],
        rules: WatchRules(), resolve: { _ in nil })
      previous = forest
      state.samples = [Sample(time: now, cpu: calm == 0 ? 95 : 25)]
      state.streak = calm == 0 ? 2 : 0
      state.calm = calm
      return controller.step(
        forest, report: observed, state: state, enabled: true, measuredAt: now, now: now)
    }
    guard sample(0).active == 0, sample(1).active == 0, sample(2).active == 1,
      current() == low, sample(3, calm: 1).active == 1, sample(4, calm: 2).active == 1,
      sample(5, calm: 3).restored == 1, current() == start
    else { throw Problem("자동 조절 또는 단계적 복원 실패") }
    try printObject([
      "simulatedPressureCycle": true,
      "normal": start, "background": low, "restored": current(), "disconnectRestored": true,
      "staleSkipped": true,
    ])
  }
}
