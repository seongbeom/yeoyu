import Foundation
import Telemetry

let bytesPerMiB = 1048576.0
let bytesPerGiB = bytesPerMiB * 1024
var clock: Double { ProcessInfo.processInfo.systemUptime }
var cores: Int { ProcessInfo.processInfo.activeProcessorCount }
func decimal(_ x: Double) -> String { String(format: "%.1f", x) }

struct Sample: Codable {
  var time: Double = 0
  var ticks: [UInt32] = []
  var cpu: Double = -1
  var pressure: Int = 1
  var spare: Double = 12
  var compressed: Double = 0
  var swap: Double = 0
  var delta: Double? = nil
  var disk: Double = 40
  var readTotal: Int64 = -1
  var writeTotal: Int64 = -1
  var read: Double? = nil
  var write: Double? = nil
  var heat: Int = 0
  var targetSlots: Int?
  var memoryName: String { [1: "정상", 2: "주의", 4: "위험"][pressure] ?? "미확인" }
  var thermalName: String { [0: "정상", 1: "따뜻함", 2: "높음", 3: "위험"][heat] ?? "미확인" }
  var io: Double { (read ?? 0) + (write ?? 0) }

  static func measure(after last: Sample?, now: Double) -> Sample {
    let raw = counters()
    var s = Sample(
      time: now, ticks: [raw.user, raw.sys, raw.nice, raw.idle],
      pressure: Int(raw.pressure), spare: Double(raw.spare) / bytesPerGiB,
      compressed: Double(raw.compressed) / bytesPerGiB,
      swap: Double(raw.swap) / bytesPerGiB, disk: Double(raw.freeDisk) / bytesPerGiB,
      readTotal: raw.readBytes,
      writeTotal: raw.writeBytes, heat: ProcessInfo.processInfo.thermalState.rawValue)
    guard let p = last, now > p.time, now - p.time < 30 else { return s }
    let dt = now - p.time
    if p.ticks.count == 4 && !p.ticks.allSatisfy({ $0 == 0 }) && !s.ticks.allSatisfy({ $0 == 0 }) {
      let diffs = zip(s.ticks, p.ticks).map { Double($0 &- $1) }
      let total = diffs.reduce(0, +)
      if total > 0 { s.cpu = 100 * (1 - diffs[3] / total) }
    }
    if s.swap >= 0 && p.swap >= 0 { s.delta = (s.swap - p.swap) * 1024 / dt }
    if raw.readBytes >= p.readTotal && p.readTotal >= 0 {
      s.read = Double(raw.readBytes - p.readTotal) / bytesPerMiB / dt
    }
    if raw.writeBytes >= p.writeTotal && p.writeTotal >= 0 {
      s.write = Double(raw.writeBytes - p.writeTotal) / bytesPerMiB / dt
    }
    return s
  }
}
struct Identity: Codable, Hashable {
  let pid: pid_t
  let stamp: UInt64
  init(_ pid: pid_t, _ stamp: UInt64? = nil) {
    self.pid = pid
    self.stamp = stamp ?? birth(pid)
  }
  var alive: Bool { stamp != 0 && stamp == birth(pid) }
}

struct TaskRow {
  var key: Identity
  var parent: pid_t
  var name: String
  var ns: UInt64
  var rss: Double
  var footprint: Double?
  var bytesRead: Int64 = -1
  var bytesWritten: Int64 = -1
  var launchedAgent: AgentTool?
  var versionedPython: Bool {
    name.hasPrefix("python3.") && name.count > 8
      && name.dropFirst(8).allSatisfy { $0.isASCII && $0.isNumber }
  }
  func cpu(since previous: Forest?, interval: Double) -> Double? {
    guard interval > 0, let old = previous?.index[key.pid], old.key == key,
      key.stamp != 0, ns >= old.ns
    else { return nil }
    return Double(ns - old.ns) / 1e7 / interval
  }
  var label: String? {
    if let launchedAgent { return launchedAgent.title }
    switch name {
    case "claude", "Claude": return "Claude"
    case "codex", "Codex": return "Codex"
    case "agy", "antigravity", "Antigravity": return "Antigravity"
    case "gemini": return "Gemini CLI"
    case "opencode": return "OpenCode"
    case "copilot": return "GitHub Copilot"
    case "cursor-agent": return "Cursor Agent"
    case "aider": return "Aider"
    case "goose": return "Goose"
    case "amp": return "Amp"
    case "omp": return "omp"
    case "ollama", "Ollama": return "Ollama"
    case "Orca": return "Orca"
    default: return nil
    }
  }
  var shell: Bool { ["bash", "zsh", "sh", "fish", "tcsh", "nu", "pwsh"].contains(name) }
  var tool: Bool {
    (!name.contains("/") && Workload(program: name) != nil)
      || ["deno", "gradle", "rustc", "uv", "pytest", "Xcode", "swift-frontend"].contains(name)
  }
  // Arbitrary process names never reach the UI.
  var safeName: String {
    if let launchedAgent { return launchedAgent.title }
    if shell || tool { return name }
    return label
      ?? ([
        "node", "swift", "swift-frontend", "python3", "java", "Xcode", "orm", "Google Chrome",
        "Docker", "Safari", "WindowServer",
      ].contains(name) ? name : "미확인")
  }
}

struct Group: Identifiable {
  var id: Identity
  var name: String
  var count = 0
  var rss = 0.0
  var measuredMemory = 0.0
  var estimatedCount = 0
  var displayMemory: Double { measuredMemory > 0 ? measuredMemory : rss }
  var cpu: Double?
  var memberKeys = [Identity]()
  var link = Association()
  var managed = false
  var resizable = false
  var development = false
  var projectKey: String?
  var rootCount = 0
  var managedCount = 0
  var deprioritized = 0
  var candidateCount = 0
  var mode: String {
    if deprioritized > 0 { return "우선순위 ↓ \(deprioritized)" }
    if !managed && candidateCount > 0 { return "조절 후보 \(candidateCount)" }
    if rootCount > 0 && managedCount > 0 { return "연결 \(managedCount)" }
    return managed ? (resizable ? "다음 배정" : "시작 조절") : "관찰만"
  }
}

// Only an explicitly supplied full session UUID permits joining distinct
// roots. Shared directories or a common IDE parent do not establish identity.
func mergeSessions(_ groups: [Group], jobs: [Lease]) -> [Group] {
  var map = [Identity: UUID]()
  for job in jobs {
    if let session = job.session {
      for child in job.children { map[child] = session }
    }
  }
  var combined = [UUID: Group]()
  var result = [Group]()
  for g in groups {
    guard let session = map[g.id] else {
      result.append(g)
      continue
    }
    if var entry = combined[session] {
      if g.id.pid < entry.id.pid { entry.id = g.id }
      entry.rss += g.rss
      entry.measuredMemory += g.displayMemory
      entry.estimatedCount += g.estimatedCount
      if let cpu = g.cpu { entry.cpu = (entry.cpu ?? 0) + cpu }
      entry.count += g.count
      entry.memberKeys += g.memberKeys
      combined[session] = entry
    } else {
      var first = g
      first.name = "세션 " + String(session.uuidString.prefix(8))
      combined[session] = first
    }
  }
  return result + combined.values
}

struct Forest {
  var index: [pid_t: TaskRow]
  init(_ items: [TaskRow]? = nil, detailed: Bool = false) {
    if let items {
      index = Dictionary(uniqueKeysWithValues: items.map { ($0.key.pid, $0) })
      return
    }
    var buffer = [Row](repeating: Row(), count: 8192)
    let count = rows(&buffer, 8192, detailed ? 1 : 0)
    index = [:]
    for var r in buffer.prefix(Int(count)) {
      let name = withUnsafeBytes(of: &r.name) {
        String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self)
      }
      index[r.pid] = TaskRow(
        key: Identity(r.pid, r.birth), parent: r.parent, name: name, ns: r.ns,
        rss: Double(r.rss) / bytesPerMiB,
        footprint: r.footprint > 0 ? Double(r.footprint) / bytesPerMiB : nil,
        bytesRead: r.readBytes, bytesWritten: r.writeBytes)
    }
  }
  // Only join explicit launcher leases. A process name, working directory or
  // port alone cannot distinguish a CLI from an ordinary development server.
  mutating func recognizeWrappers(_ jobs: [Lease]) {
    for job in jobs where job.kind == .job && job.started != nil && !job.orphan {
      guard let tool = job.agent, job.children.count == 1, let child = job.children.first,
        job.owner.stamp > 0, child.stamp >= job.owner.stamp,
        let owner = index[job.owner.pid], owner.key == job.owner,
        ["orm", "yeoyu"].contains(owner.name),
        let row = index[child.pid], row.key == child, row.parent == owner.key.pid,
        ["node", "python", "python3", "Python"].contains(row.name) || row.versionedPython
      else { continue }
      // Some JS launchers delegate to a native CLI. Keep a single root.
      if index.values.contains(where: {
        $0.parent == child.pid && $0.key.stamp >= child.stamp && $0.name == tool.rawValue
      }) {
        continue
      }
      index[child.pid]?.launchedAgent = tool
    }
  }
  // Assign a PID exactly once, to its nearest explicit root. A reused parent
  // that started after this child cannot be its ancestor.
  func groups(
    roots: [Identity: String], previous: Forest? = nil, interval: Double = 0, all: Bool = true
  ) -> [Group] {
    var groups = [Identity: Group]()
    for item in index.values {
      var node = item
      var matched: TaskRow?
      var candidate: TaskRow?
      var tool: TaskRow?
      var shell: TaskRow?
      for _ in 0..<64 {
        if roots[node.key] != nil {
          matched = node
          break
        }
        if candidate == nil && node.label != nil && !(node.name == "Orca" && shell != nil) {
          candidate = node
        }
        if node.shell && shell == nil { shell = node }
        if node.tool && shell == nil { tool = node }
        guard let parent = index[node.parent], parent.key.stamp <= node.key.stamp,
          parent.key != node.key
        else { break }
        node = parent
      }
      if !all && matched == nil { continue }
      let root = matched ?? candidate ?? tool ?? shell ?? item
      var g = groups[root.key] ?? Group(id: root.key, name: roots[root.key] ?? root.safeName)
      g.development = matched != nil || candidate != nil || tool != nil || shell != nil
      g.count += 1
      g.rss += item.rss
      g.measuredMemory += item.footprint ?? item.rss
      if item.footprint == nil { g.estimatedCount += 1 }
      g.memberKeys.append(item.key)
      if let cpu = item.cpu(since: previous, interval: interval) {
        g.cpu = (g.cpu ?? 0) + cpu
      }
      groups[root.key] = g
    }
    return Array(groups.values)
  }
}
