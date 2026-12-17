import Foundation
import Telemetry

extension Identity {
  var listeners: [UInt16] {
    var ports = [UInt16](repeating: 0, count: 32)
    let count = listening_ports(pid, stamp, &ports, Int32(ports.count))
    return Set(ports.prefix(max(0, Int(count)))).sorted()
  }
}

struct LoadPoint {
  let time: Double
  var cpu: Double?
  var memory: Double
  var read: Double?
  var write: Double?

  init(row: TaskRow, previous: Forest?, interval: Double, time: Double) {
    self.time = time
    memory = row.footprint ?? row.rss
    guard interval > 0, interval < 30, let before = previous?.index[row.key.pid],
      before.key == row.key
    else { return }
    cpu = row.cpu(since: previous, interval: interval)
    func rate(_ current: Int64, _ old: Int64) -> Double? {
      guard old >= 0, current >= old else { return nil }
      return Double(current - old) / interval / bytesPerMiB
    }
    read = rate(row.bytesRead, before.bytesRead)
    write = rate(row.bytesWritten, before.bytesWritten)
  }

  init(_ members: [LoadPoint], time: Double) {
    self.time = time
    memory = members.reduce(0) { $0 + $1.memory }
    func sum(_ key: KeyPath<LoadPoint, Double?>) -> Double? {
      let values = members.compactMap { $0[keyPath: key] }
      return values.isEmpty ? nil : values.reduce(0, +)
    }
    cpu = sum(\.cpu)
    read = sum(\.read)
    write = sum(\.write)
  }
}

struct WatchLimits: Codable, Equatable {
  var cpu = max(100, cores * 35)
  var memory = max(1, Int(Double(ProcessInfo.processInfo.physicalMemory) / bytesPerGiB / 4))
  var write = 50
  var growth = 250
  var seconds = 10

  func breach(_ point: LoadPoint) -> String? {
    if let value = point.cpu, value >= Double(cpu) { return "CPU ≥ \(cpu)%" }
    if point.memory >= Double(memory) * 1024 { return "메모리 ≥ \(memory) GiB" }
    if let value = point.write, value >= Double(write) { return "쓰기 ≥ \(write) MiB/s" }
    return nil
  }
}

struct WatchRules: Codable, Equatable {
  var tree = WatchLimits()
  var process = WatchLimits(cpu: 150, memory: 2, write: 30)
}

struct AgentTree: Identifiable {
  let id: Identity
  let name: String
  var project: String?
  var members: [Identity] = []
  var detached = Set<Identity>()
  var history: [LoadPoint] = []
  var warning: String?
  var events = [String]()
  var live: Bool { members.contains(id) }
  var status: String { live ? (detached.isEmpty ? "실행 중" : "분리 \(detached.count)") : "종료 후 잔류" }
  var current: LoadPoint { history.last ?? LoadPoint([], time: 0) }
  var group: Group { Group(id: id, name: name, memberKeys: members) }
}

struct WatchReport {
  var trees: [AgentTree] = []
  var processes = [Identity: LoadPoint]()
  var ports = [Identity: [UInt16]]()
  // A shared working directory alone does not establish a family link.
  // Never attribute these processes to the tree or offer exit controls.
  var possible = [String: [Identity]]()
  var live: Int { trees.filter(\.live).count }
  var leftovers: Int { trees.count - live }
  var warnings: Int { trees.filter { $0.warning != nil }.count }
  var total: LoadPoint { LoadPoint(trees.map(\.current), time: 0) }
}

// Only an observed parent link can establish ownership. Preserve that link
// after reparenting. Never use a shared cwd, argv, environment or a bare PID.
struct AgentWatch {
  private var owners = [Identity: Identity]()
  private var last = [Identity: AgentTree]()
  private var episodes = [Identity: (String, Double)]()
  private var lastTime: Double?
  private var lastPorts = [Identity: [UInt16]]()
  private var portTime = -Double.infinity

  mutating func sample(
    _ forest: Forest, previous: Forest?, now: Double, marked: Set<Identity>,
    rules: WatchRules, resolve: (Identity) -> String? = { ProjectMap().path(for: $0) },
    ports: (Identity) -> [UInt16] = { $0.listeners }
  ) -> WatchReport {
    let interval = now - (lastTime ?? now)
    if interval > 8 { episodes.removeAll() }
    lastTime = now
    var next = [Identity: AgentTree]()
    var mapping = [Identity: Identity]()
    var report = WatchReport()
    var breaches = [Identity: (String, Double)]()
    let refreshPorts = now - portTime >= 5
    if refreshPorts { portTime = now }
    var portBudget = 512
    let roots = Set(
      forest.index.values.compactMap { row -> Identity? in
        guard row.key.stamp > 0, row.key.pid > 1 else { return nil }
        return marked.contains(row.key) || (row.label != nil && row.name != "Orca") ? row.key : nil
      })
    guard !roots.isEmpty || !owners.isEmpty else { return report }
    for row in forest.index.values where row.key.stamp > 0 {
      let lineage = forest.lineage(row.key)
      let direct = lineage.first { roots.contains($0) }
      guard let root = direct ?? lineage.compactMap({ owners[$0] }).first else { continue }
      if !roots.contains(root), forest.index[root.pid]?.key == root { continue }
      guard
        let name = roots.contains(root)
          ? forest.index[root.pid]?.label ?? "직접 지정" : last[root]?.name
      else { continue }
      if next[root] == nil {
        var tree = last[root] ?? AgentTree(id: root, name: name)
        tree.members = []
        tree.detached = []
        if roots.contains(root) { tree.project = resolve(root) ?? tree.project }
        next[root] = tree
      }
      mapping[row.key] = root
      next[root]?.members.append(row.key)
      if direct == nil { next[root]?.detached.insert(row.key) }
      report.processes[row.key] = LoadPoint(
        row: row, previous: previous, interval: interval, time: now)
      if !refreshPorts, let cached = lastPorts[row.key] {
        report.ports[row.key] = cached
      } else if portBudget > 0 {
        report.ports[row.key] = ports(row.key)
        portBudget -= 1
      }
    }
    func sustained(_ key: Identity, _ reason: String?, _ seconds: Int) -> String? {
      guard let reason else { return nil }
      let since = episodes[key]?.0 == reason ? episodes[key]!.1 : now
      breaches[key] = (reason, since)
      return now - since >= Double(seconds) ? reason : nil
    }
    for (root, var tree) in next {
      tree.members.sort { $0.pid < $1.pid }
      let point = LoadPoint(tree.members.compactMap { report.processes[$0] }, time: now)
      tree.history = Array(tree.history.filter { now - $0.time < 900 }.suffix(319)) + [point]
      var warning: String?
      if let reason = sustained(root, rules.tree.breach(point), rules.tree.seconds) {
        warning = "트리 · " + reason
      }
      // Distinct episode keys for root-process and whole-tree thresholds.
      for key in tree.members {
        let metric = report.processes[key]!
        let processKey = key == root ? Identity(-key.pid, key.stamp) : key
        if let reason = sustained(processKey, rules.process.breach(metric), rules.process.seconds),
          warning == nil
        {
          warning = "PID \(key.pid) · " + reason
        }
      }
      if let warning, tree.warning != warning {
        tree.events = Array(
          (tree.events + [Date().formatted(date: .omitted, time: .standard) + "  " + warning])
            .suffix(12))
      }
      tree.warning = warning
      next[root] = tree
    }
    last = next
    episodes = breaches
    owners = mapping
    lastPorts = report.ports
    report.trees = Array(next.values)
    let projects = Set(report.trees.compactMap(\.project))
    if !projects.isEmpty {
      let standalone = forest.index.values.lazy.filter {
        $0.parent == 1 && $0.key.stamp > 0 && mapping[$0.key] == nil
          && (WorkerSelection.compilers.contains($0.name)
            || WorkerSelection.runtimes.contains($0.name))
      }
      for row in standalone.prefix(64) {
        if let project = resolve(row.key), projects.contains(project) {
          report.possible[project, default: []].append(row.key)
        }
      }
    }
    return report
  }
}
