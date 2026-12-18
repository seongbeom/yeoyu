import Foundation

enum Kind: String, Codable, CaseIterable {
  case jest, playwright, batch, job, io, manual
  var initialMiB: Double {
    switch self {
    case .playwright: return 1250
    case .jest: return 680
    default: return 512
    }
  }
}
// Only fixed categories can enter the history. Never persist an executable
// path, arguments, working directory or user-supplied label.
enum Workload: String, Codable {
  case compiler, runtime, script, archive
  init?(program: String) {
    switch program.split(separator: "/").last {
    case "swift", "swiftc", "cargo", "make", "cmake", "xcodebuild", "go", "clang": self = .compiler
    case "node", "npm", "yarn", "pnpm", "bun", "java", "deno": self = .runtime
    case "python", "python3", "ruby", "perl": self = .script
    case "tar", "zip", "unzip", "gzip", "ditto": self = .archive
    default: return nil
    }
  }
}
struct Lease: Codable, Identifiable {
  var id: UUID = UUID()
  let owner: Identity
  var kind: Kind
  var limit: Int
  var priority: Int
  var queued: Double
  var touched: Double
  var session: UUID?
  var workload: Workload?
  var build: BuildProfile?
  var routed: Int?
  var controlled: Bool?
  var completedSuccessfully: Bool?
  var budgetRoot: Identity?
  var shellHost: Bool?
  var shellChecks: Int?
  var shellApprovals: [Double]?
  var shellTask: Bool?
  var label: String {
    if shellTask == true { return "AI 셸 작업" }
    if shellHost == true && agent == nil { return "연결한 도구" }
    return build?.label ?? agent?.title ?? (routed == nil ? kind.rawValue : "세션")
  }
  var historyKey: String {
    if shellTask == true { return "job.ai-shell" }
    if let build { return build.key }
    if routed != nil && agent == nil { return "job.session" }
    return kind.rawValue + ((agent?.rawValue ?? workload?.rawValue).map { "." + $0 } ?? "")
  }
  var canResize: Bool { [.jest, .playwright, .batch, .manual].contains(kind) }
  var minimumMiB: Int?
  var agent: AgentTool?
  var batchPeakSum: Double?
  var granted = 0
  var suggested: Int? = nil
  var started: Double?
  var children: [Identity] = []
  var descendants: [Identity] = []
  var peak = 0.0
  var charge = 0.0
  var reason = "배정 대기"
  var orphan = false
  var detached = false
  var title: String {
    label + " · " + (session.map { String($0.uuidString.prefix(8)) } ?? "PID \(owner.pid)")
  }
  func score(_ now: Double) -> Int { priority * 20 + Int(max(0, now - queued)) }
}
struct History: Codable {
  var peak: Double
  var seconds: Double
  var recentMiB: [Double]?
  var updated: Double?
}
struct Decision: Codable, Identifiable {
  var id = UUID()
  let timestamp: Double
  let detail: String
  let capacity: Int
  let reserved: Int
  let waiting: Int
  var heldSeconds: Int?
}
struct Scheduler: Codable {
  // Optional to read the original v1 ledger without resetting live leases.
  var pressureHistory: PressureHistory?
  var budgets: [SessionBudget]?
  var outlook: MemoryOutlook?
  var memoryRecovery: Int?
  var intervention: InterventionTotals?
  var shellStarted: Int?
  var shellDelayed: Int?
  var relief: ReliefStats?
  var holdReasons: [String: Int]?
  var guardResults: [String: GuardRecord]?
  var guardStarts: [Double]?
  var legacyClaudeStarts: [LegacyClaudeStart]?
  var legacyClaudeHolds: [LegacyClaudeHold]?
  var repeatedClaudeHolds: Int?
  // Subset of final Claude decisions, never additional jobs.
  var claudeRechecks: GuardRecord?
  var guardAllows: Int?
  var guardHolds: Int?
  var impact: WorkImpact?
  var decisions: [Decision]?
  var transitions: [Transition]?
  mutating func record(_ detail: String, heldSeconds: Int? = nil) {
    var entries = decisions ?? []
    entries.append(
      Decision(
        timestamp: Date().timeIntervalSince1970, detail: detail, capacity: capacity,
        reserved: reserved, waiting: waiting, heldSeconds: heldSeconds))
    decisions = Array(entries.suffix(48))
  }
  var enabled = true
  var samples = [Sample]()
  var jobs = [Lease]()
  var history = [String: History]()
  var warned = [UUID: Double]()
  var capacity = 1
  var streak = 0
  var critical = 0
  var calm = 0
  var reason = "첫 측정 중"
  var memoryBudget = 0.0
  var reserved: Int { guardSlots + jobs.reduce(0) { $0 + $1.granted } }
  var waiting: Int { jobs.filter { $0.started == nil }.count }
  var shellConnections: (sessions: Int, confirmed: Int) {
    let hosts = jobs.filter { $0.shellHost == true && !$0.orphan }
    return (hosts.count, hosts.filter { ($0.shellChecks ?? 0) > 0 }.count)
  }
  var latest: Sample { samples.last ?? Sample() }
  var diskLow: Bool { latest.disk >= 0 && latest.disk < 5 }
  var roots: [Identity: String] {
    var result = [Identity: String]()
    for j in jobs {
      for child in j.children { result[child] = j.title }
    }
    return result
  }

  mutating func observe(
    _ s: Sample, processors: Int,
    memoryGiB: Double = Double(ProcessInfo.processInfo.physicalMemory) / bytesPerGiB
  ) {
    let prior = capacity
    let oldStreak = streak
    if let p = samples.last, s.time - p.time > 30 {
      streak = 0
      critical = 0
      calm = 0
      samples = []
      capacity = 1
    }
    samples.append(s)
    if samples.count > 60 { samples.removeFirst() }
    impact?.update(samples)
    let recent = samples.suffix(4)
    let cpu = recent.map(\.cpu).filter { $0 >= 0 }
    let mean = cpu.reduce(0, +) / Double(max(1, cpu.count))
    let trend = recent.compactMap(\.delta).filter { $0 > 6 }.count >= 2
    let swapRisk = checkSwap(s, memoryGiB: memoryGiB)
    let severe =
      s.pressure >= 4 || s.heat >= 3 || (s.pressure >= 2 && trend) || (s.cpu > 97 && mean > 94)
    let low = s.spare >= 0 && s.spare < min(3, max(0.75, memoryGiB * 0.065))
    var causes = [String]()
    if low { causes.append("여유 메모리 부족") }
    if s.pressure >= 2 { causes.append("메모리 " + s.memoryName) }
    if s.heat >= 2 { causes.append("발열 " + s.thermalName) }
    if s.cpu > 89 { causes.append("CPU \(Int(s.cpu))%") }
    if trend || swapRisk { causes.append("스왑 급변") }
    if diskLow { causes.append("디스크 여유 5 GiB 미만") }
    if s.io > 450 { causes.append("디스크 I/O") }
    let headroom = min(4, max(1, memoryGiB * 0.05))
    // CPU spikes must not veto memory recovery indefinitely. Require current
    // headroom and three quiet samples in four, then gate CPU separately.
    let warningFloor = min(4, max(2, memoryGiB * 0.10))
    func quietMemory(_ sample: Sample) -> Bool {
      (1...2).contains(sample.pressure) && sample.spare >= warningFloor
        && (sample.delta ?? .infinity) < 3
    }
    let recoveringWarning =
      s.pressure == 2 && recent.count == 4 && recent.allSatisfy { $0.pressure == 2 }
      && quietMemory(s)
      && recent.filter(quietMemory).count >= 3 && !trend && !swapRisk
    let stableWarning =
      recoveringWarning && mean < 75 && (0..<86).contains(s.cpu)
      && s.heat < 2
    // Even the first request on a nearly exhausted Mac must wait.
    if low || swapRisk || s.pressure >= 4 || (trend && s.pressure >= 2) {
      memoryRecovery = 3
    } else if let remaining = memoryRecovery, remaining > 0, s.spare >= 0,
      s.cpu < 89, abs(s.delta ?? 0) < 16, s.pressure == 1 || recoveringWarning
    {
      memoryRecovery = remaining - 1
    }
    let high =
      low || swapRisk || severe || (s.pressure >= 2 && !stableWarning) || s.heat >= 2 || s.cpu > 89
      || (trend && (s.cpu > 75 || (s.spare >= 0 && s.spare < 3)))
    streak = high ? streak + 1 : 0
    pressureHistory?.overload.observe(streak >= 2, at: s.time)
    critical = severe ? critical + 1 : 0
    calm = high ? 0 : calm + 1
    // Subtract system headroom; count reservations even before CPU counters move.
    // Some current utilization can belong to already reserved workers.
    let hardware = max(1, s.pressure >= 2 ? processors / 4 : processors - 2)
    let idle = Int(Double(processors) * max(0, 0.86 - mean / 100))
    let target = stableWarning && mean >= 60 ? 1 : min(hardware, max(1, idle + reserved / 2))
    if samples.count == 1 {
      capacity = min(target, max(1, processors / 4))
    } else if streak >= 2 {
      capacity = critical >= 2 || capacity == 0 ? 0 : max(1, min(target, capacity / 2))
    } else if calm >= 3 {
      if target > capacity {
        capacity += 1
      } else if target < capacity {
        capacity = max(target, capacity - 1)
      }
    }
    samples[samples.count - 1].targetSlots = capacity
    let phase: String
    if capacity == 0 {
      phase = high ? "신규 배정 대기" : "안정 확인 \(calm)/3 · 신규 배정 대기"
    } else if streak >= 2 {
      phase = capacity < prior ? "빠른 감축" : "제한 배정"
    } else if high {
      phase = "추가 측정"
    } else if samples.count == 1 {
      phase = "초기 배정"
    } else if calm < 3 && capacity < target {
      phase = "안정 확인 \(calm)/3"
    } else if capacity > prior {
      phase = "단계적 회복"
    } else if capacity < prior {
      phase = "목표 조정"
    } else {
      phase = stableWarning ? "제한 배정" : "정상 배정"
    }
    reason = ([phase] + causes).joined(separator: " · ")
    if (samples.count > 1 && prior != capacity) || streak == 2 || critical == 2 {
      let event = Transition(sample: s, from: prior, state: self)
      transitions = Array(((transitions ?? []) + [event]).suffix(24))
    }
    if samples.count == 1 {
      record("첫 측정 · 목표 \(capacity)개 · 메모리 \(s.memoryName) · 열 \(s.thermalName)")
    } else if capacity != prior || streak == 2 || (streak == 0 && oldStreak >= 2) {
      let summary =
        capacity > prior
        ? "회복 관찰 · CPU \(Int(max(0,s.cpu)))% · 메모리 \(s.memoryName) · 열 \(s.thermalName)"
        : reason
      record("\(prior) → \(capacity)  " + summary)
    }
    memoryBudget = s.spare < 0 ? 1024 : max(512, (s.spare - headroom) * 1024)
    if s.pressure >= 2 { memoryBudget = min(memoryBudget, stableWarning ? 4096 : 2048) }
    if critical >= 2 || (memoryRecovery ?? 0) > 0 { memoryBudget = 0 }
    warned = warned.filter { s.time - $0.value < 300 }
  }

  func unit(_ kind: Kind, key: String? = nil) -> Double {
    let observations = history[key ?? kind.rawValue]
    let window = (observations?.recentMiB ?? []).sorted()
    // A few very short commands should not erase a recurring large peak.
    let upper = window.count >= 3 ? window[Int(ceil(Double(window.count) * 0.8)) - 1] : 0
    let predicted = max(upper, observations?.peak ?? kind.initialMiB)
    return min(8192, max(kind.initialMiB * 0.6, predicted * 1.15))
  }
  func cost(of job: Lease) -> Double {
    max(Double(job.minimumMiB ?? 0), unit(job.kind, key: job.historyKey))
  }

  func queue(now: Double) -> [Int] {
    func rank(_ j: Lease) -> Int {
      let seconds = history[j.historyKey]?.seconds ?? 30
      return j.score(now) + (budget(j.budgetRoot, now: now)?.tier.priority ?? 0) * 20
        + (seconds < 10 ? 4 : 0)
    }
    return jobs.indices.filter { jobs[$0].started == nil }.sorted {
      let a = jobs[$0]
      let b = jobs[$1]
      if rank(a) != rank(b) { return rank(a) > rank(b) }
      if a.queued != b.queued { return a.queued < b.queued }
      return $0 < $1
    }
  }
  mutating func allocate(now: Double) {
    expireGuards(now: now)
    let order = queue(now: now)
    var available = capacity - reserved
    var memory = unreservedMiB
    var contenders = order.count
    for (position, i) in order.enumerated() {
      let j = jobs[i]
      if enabled, let reason = budgetBlock(j, now: now) {
        jobs[i].reason = reason
        contenders -= 1
        continue
      }
      if enabled && memoryHold {
        jobs[i].reason = holdReason
        continue
      }
      if enabled && j.shellTask == true && (streak >= 2 || critical > 0) {
        jobs[i].reason = reason
        continue
      }
      if enabled && j.shellTask == true {
        // Stagger bursts until the first shell has had a sample, or
        // returned its lease. A tiny command releases on shell exit.
        let running = jobs.filter { $0.shellTask == true && $0.granted > 0 }
        let gib = Int(ProcessInfo.processInfo.physicalMemory / (1 << 30))
        let limit = max(1, min(4, cores / 3, gib / 6))
        if running.count >= limit || running.contains(where: { ($0.started ?? 0) > latest.time }) {
          jobs[i].reason = "다른 셸 작업의 첫 측정 또는 완료 대기"
          continue
        }
      }
      if enabled, let lock = j.build?.lock,
        jobs.contains(where: { $0.started != nil && $0.build?.lock == lock })
      {
        jobs[i].reason = "같은 프로젝트의 빌드 반환 대기"
        contenders -= 1
        continue
      }
      let limitBuild = enabled && diskLow && j.build != nil
      if limitBuild
        && jobs.contains(where: { $0.started != nil && $0.build != nil && !$0.detached })
      {
        jobs[i].reason = "디스크 여유 5 GiB 미만 · 다른 빌드 반환 대기"
        contenders -= 1
        continue
      }
      let age = now - j.queued
      let cost = self.cost(of: j)
      let diskBusy = j.kind == .io && (latest.io > 300 || diskLow)
      var n = min(j.limit, max(1, available / max(1, contenders)), available, Int(memory / cost))
      // Aged large jobs can make one-worker progress on an otherwise
      // empty machine. Never bypass a sustained critical condition.
      if n <= 0 && available > 0 && reserved == 0 && age >= 30 && capacity > 0
        && growthReserve == 0 && j.minimumMiB == nil && streak == 0 && latest.pressure <= 1
      {
        n = 1
      }
      if !enabled {
        n = 1
      } else if diskBusy && age < 20 {
        jobs[i].reason = "디스크 여유 확인 중"
        continue
      }
      if n <= 0 {
        if capacity == 0 {
          jobs[i].reason = reason
        } else if available <= 0 {
          jobs[i].reason = "배정 \(reserved)/\(capacity) · 반환 대기"
        } else {
          jobs[i].reason = "메모리 부족 · 필요 \(Int(ceil(cost))) / 남음 \(Int(max(0, memory))) MiB"
        }
        // An explicit floor above the entire budget cannot be met by
        // releasing other leases. Keep lower-cost work moving in that case.
        if age >= 20 && cost <= memoryBudget && available > 0 {
          for later in order.dropFirst(position + 1) {
            jobs[later].reason = "장기 대기 작업 우선 · 메모리 반환 대기"
          }
          break
        }
        continue
      }
      if diskBusy || limitBuild { n = 1 }
      if j.build != nil { jobs[i].controlled = enabled }
      if enabled && n < j.limit && (j.build?.parallel == true || (j.canResize && j.kind != .manual))
      {
        mark(.parallel, now: now)
      }
      if enabled {
        var totals = intervention ?? InterventionTotals()
        totals.account(job: j, admitted: n, age: age)
        intervention = totals
      }
      jobs[i].granted = n
      jobs[i].charge = cost * Double(n)
      if enabled && j.shellTask == true {
        shellStarted = (shellStarted ?? 0) + 1
        if age >= 0.15 { shellDelayed = (shellDelayed ?? 0) + 1 }
        jobs[i].children = [j.owner]
      }
      jobs[i].started = now
      jobs[i].reason = enabled ? "\(n)개 배정 · 예상 \(Int(ceil(cost))) MiB/개" : "조절 끔 · 1개로 통과"
      if limitBuild { jobs[i].reason = "디스크 여유 5 GiB 미만 · 빌드 1개 배정" }
      let held = enabled && age >= 1 ? Int(age) : nil
      let delay = held.map { "\($0)초 대기 후 " } ?? ""
      record("\(j.label) \(delay)\(n)개 시작 · " + (enabled ? reason : "자동 조절 꺼짐"), heldSeconds: held)
      available -= n
      memory -= jobs[i].charge
      contenders -= 1
    }
    // Advisory only. Never return a running worker's reservation early.
    let competing = max(1, jobs.filter { !$0.detached }.count)
    for i in jobs.indices {
      let j = jobs[i]
      let share = capacity == 0 ? 0 : max(1, capacity / competing)
      let room = min(
        share, j.limit, available + j.granted,
        Int((memory + j.charge) / cost(of: j)))
      jobs[i].suggested = j.started == nil || j.detached ? nil : (enabled ? max(0, room) : 1)
    }
  }

  mutating func finish(_ id: UUID, now: Double) {
    guard let i = jobs.firstIndex(where: { $0.id == id }) else { return }
    let job = jobs.remove(at: i)
    let measuredPeak = job.peak > 0 ? " · 최고 RSS \(decimal(job.peak)) MiB" : ""
    record(
      "\(job.label) "
        + (job.detached
          ? "관찰 종료" : job.started == nil ? "대기 종료" : "\(job.granted)개 반환" + measuredPeak)
    )
    learn(job, now: now)
  }
  private mutating func learn(_ job: Lease, now: Double) {
    // A failed tool lookup or early exit is not a sample of the build.
    if job.build != nil && (job.completedSuccessfully != true || job.controlled != true) { return }
    guard let start = job.started, job.peak > 0, job.granted > 0 else { return }
    let old = history[job.historyKey]
    // The sum of individual maxima is useful for per-worker prediction,
    // but must not be shown as simultaneous measured RSS.
    let measured = max(job.peak, job.batchPeakSum ?? 0) / Double(job.granted)
    let estimate = (old?.peak ?? job.kind.initialMiB) * 0.6 + measured * 0.4
    history[job.historyKey] = History(
      peak: estimate, seconds: (old?.seconds ?? (now - start)) * 0.6 + (now - start) * 0.4,
      recentMiB: Array(((old?.recentMiB ?? []) + [measured]).suffix(8)),
      updated: Date().timeIntervalSince1970)
    if job.build != nil {
      let recent = history.keys.filter { $0.hasPrefix("build.") }
      if recent.count > 128,
        let oldest = recent.min(by: { (history[$0]?.updated ?? 0) < (history[$1]?.updated ?? 0) })
      {
        history.removeValue(forKey: oldest)
      }
    }
  }

  mutating func noteBuild(from id: UUID, now: Double) {
    guard let index = jobs.firstIndex(where: { $0.id == id && $0.routed != nil }),
      let count = jobs[index].routed
    else { return }
    let agent = jobs[index]
    jobs[index].routed = count + 1
    // An early build may otherwise wait for the very startup slot it owns.
    if !agent.detached {
      learn(agent, now: now)
      jobs[index].detached = true
      jobs[index].charge = 0
      jobs[index].granted = 0
      jobs[index].reason = "빌드 요청 확인 · 시작 예약 반환"
    }
  }

  mutating func sweep(now: Double, alive: (Identity) -> Bool) {
    expireGuards(now: now)
    for j in jobs {
      guard let i = jobs.firstIndex(where: { $0.id == j.id }) else { continue }
      // A gated shell owns its lease. Its lifetime, including exec(),
      // replaces wrapper heartbeats. Never retain a dead shell by PID alone.
      if j.shellTask == true && !alive(j.owner) {
        finish(j.id, now: now)
        continue
      }
      let expired = j.shellTask != true && now - j.touched > 18
      if j.orphan || expired || !alive(j.owner) {
        if (j.children + j.descendants).contains(where: alive) {
          if !j.children.contains(where: alive) { jobs[i].children = j.descendants.filter(alive) }
          jobs[i].orphan = true
          jobs[i].reason = "부모 종료 · 자식 실행 중"
        } else {
          finish(j.id, now: now)
          continue
        }
      }
      // A long-lived server still appears in measured system load.
      // Interactive agents reserve only their startup window. Keeping a
      // slot for the whole chat would starve nested builds on small Macs.
      if j.build == nil, !j.detached, let start = j.started,
        now - start >= (j.agent == nil && j.routed == nil && j.shellHost != true ? 900 : 10),
        [Kind.io, .job].contains(j.kind)
      {
        if j.agent != nil || j.routed != nil { learn(j, now: now) }
        jobs[i].detached = true
        jobs[i].granted = 0
        jobs[i].charge = 0
        jobs[i].reason =
          j.agent == nil && j.routed == nil ? "상시 실행 · 실측에만 반영" : "시작 예약 반환 · 세션 관찰 중"
        if j.agent != nil || j.routed != nil { record(j.label + " 시작 예약 반환 · 세션 관찰 중") }
      }
    }
  }
  mutating func warn(_ target: UUID, now: Double) -> Bool {
    guard streak >= 2, jobs.contains(where: { $0.session == target && !$0.orphan }),
      now - (warned[target] ?? -1000) >= 300
    else { return false }
    warned[target] = now
    return true
  }
}
