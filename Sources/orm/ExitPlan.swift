import Foundation
import Telemetry

/// A selection is a snapshot of identities. A changed tree requires fresh consent.
struct ExitPlan {
  let root: Identity
  let title: String
  let targets: [Identity]
  let live: Bool
  let single: Bool

  init?(_ tree: AgentTree, process: Identity? = nil) {
    guard tree.id.pid > 1, !tree.members.isEmpty, tree.members.count <= 512,
      process.map(tree.members.contains) ?? true
    else { return nil }
    root = tree.id
    title = tree.name
    live = tree.live
    single = process != nil
    targets = process.map { [$0] } ?? tree.members
  }

  func order(in forest: Forest, protecting: Identity, eligible: (Identity) -> Bool) -> [Identity]? {
    let protected = Set(forest.lineage(protecting)).union([protecting])
    let selection = Set(targets)
    guard selection.count == targets.count,
      live == (forest.index[root.pid]?.key == root),
      targets.allSatisfy({ id in
        id.pid > 1 && id.stamp > 0 && !protected.contains(id)
          && forest.index[id.pid]?.key == id && eligible(id)
      })
    else { return nil }
    if !single {
      // Never expand the approved list to include a newcomer. Also refuse
      // a missed descendant, even if its name matches a supported tool.
      for row in forest.index.values where !selection.contains(row.key) {
        if let parent = forest.index[row.parent], selection.contains(parent.key),
          row.key.stamp >= parent.key.stamp
        {
          return nil
        }
      }
    }
    // Close the spawning parent first, then its previously confirmed members.
    return targets.sorted { forest.lineage($0).count < forest.lineage($1).count }
  }

  func deliver(automatic: Bool) -> Int {
    let forest = Forest()
    guard
      let ids = order(
        in: forest, protecting: Identity(getpid()),
        eligible: {
          may_request_exit($0.pid, $0.stamp) != 0
        })
    else { return 0 }
    var sent = 0
    for id in ids {
      if automatic {
        guard let row = forest.index[id.pid], IdleCleanup.allowed(row.name),
          may_idle_exit(id.pid, id.stamp) != 0
        else { break }
      }
      guard request_exit(id.pid, id.stamp) != 0 else { break }
      sent += 1
    }
    return sent
  }
}

struct IdleCleanup {
  static let idleTime: Double = 600
  static let grace: Double = 60
  static func allowed(_ name: String) -> Bool {
    WorkerSelection.compilers.contains(name) || WorkerSelection.runtimes.contains(name)
  }
  private struct Idle {
    let members: Set<Identity>
    let since: Double
    var last: Double
  }
  private var idle = [Identity: Idle]()
  private(set) var armed = Set<Identity>()
  private(set) var countdown = [Identity: Int]()
  var soonest: Int? { countdown.values.min() }
  mutating func arm(_ root: Identity) { armed.insert(root) }
  mutating func cancel(_ root: Identity) {
    armed.remove(root)
    idle.removeValue(forKey: root)
    countdown.removeValue(forKey: root)
  }
  mutating func resetTimers() {
    idle.removeAll()
    countdown.removeAll()
  }

  mutating func step(
    _ report: WatchReport, now: Double, paused: Bool,
    eligible: (Identity) -> Bool
  ) -> [ExitPlan] {
    armed.formIntersection(report.trees.map(\.id))
    idle = idle.filter { armed.contains($0.key) }
    countdown = [:]
    if paused {
      resetTimers()
      return []
    }
    var requests = [ExitPlan]()
    for tree in report.trees where armed.contains(tree.id) {
      let id = tree.id
      let members = Set(tree.members)
      guard !tree.live, !members.isEmpty, members.isSubset(of: tree.detached),
        members.allSatisfy({ key in
          guard let load = report.processes[key], let cpu = load.cpu, cpu < 1,
            let write = load.write, write == 0, let read = load.read, read == 0,
            report.ports[key]?.isEmpty == true
          else { return false }
          return eligible(key)
        })
      else {
        idle[id] = nil
        continue
      }
      guard var episode = idle[id], episode.members == members, (0...8).contains(now - episode.last)
      else {
        idle[id] = Idle(members: members, since: now, last: now)
        continue
      }
      episode.last = now
      idle[id] = episode
      let seconds = now - episode.since
      if seconds >= Self.idleTime + Self.grace, let plan = ExitPlan(tree) {
        requests.append(plan)
        cancel(id)
      } else if seconds >= Self.idleTime {
        countdown[id] = Int(ceil(Self.idleTime + Self.grace - seconds))
      }
    }
    return requests
  }
}
