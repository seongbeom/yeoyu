import Foundation
import Telemetry

struct Association {
  var project = "프로젝트 미확인"
  var evidence = "미확인"
  var shortID: String?
  var detail: String { evidence + (shortID.map { " · " + $0 } ?? "") }
}

struct ProjectMap {
  var adapter: OrcaAdapter?
  init(adapter: OrcaAdapter? = nil) { self.adapter = adapter }

  func path(for key: Identity) -> String? {
    workingDirectory(for: key).flatMap(project(at:))
  }
  private func workingDirectory(for key: Identity) -> String? {
    var buffer = [CChar](repeating: 0, count: 4096)
    guard directory_for(key.pid, key.stamp, &buffer, buffer.count) != 0 else { return nil }
    return String(cString: buffer)
  }
  func project(at path: String) -> String? {
    guard path.hasPrefix("/") else { return nil }
    let known = adapter?.agents.compactMap(\.path).filter {
      path == $0 || path.hasPrefix($0 + "/")
    }.max { $0.count < $1.count }
    var candidate = URL(fileURLWithPath: path, isDirectory: true)
    let markers = [
      ".git", "Package.swift", "package.json", "Cargo.toml", "pyproject.toml",
      "go.mod", "Makefile", "pom.xml", "build.gradle",
    ]
    for _ in 0..<24 {
      let directory = candidate.path
      guard directory != "/", directory != Broker.home.path,
        directory != FileManager.default.homeDirectoryForCurrentUser.path
      else { break }
      if directory == known
        || markers.contains(where: {
          FileManager.default.fileExists(atPath: directory + "/" + $0)
        })
      {
        return directory
      }
      candidate.deleteLastPathComponent()
    }
    return known
  }
  static func label(_ path: String?) -> String {
    guard let path else { return "프로젝트 미확인" }
    let parts = path.split(separator: "/")
    guard let last = parts.last else { return "프로젝트 미확인" }
    return String(last.filter { !$0.isNewline && !$0.isWhitespace || $0 == " " }.prefix(120))
  }

  func annotate(_ groups: [Group], forest: Forest, state: Scheduler) -> [Group] {
    var paths = [Identity: String]()
    let roots = state.roots
    // Reuse marker lookups within this sample only. A project may move or
    // change type before the next refresh.
    var resolved = [String: String]()
    var checked = Set<String>()
    for g in groups where g.development || roots[g.id] != nil {
      guard let cwd = workingDirectory(for: g.id) else { continue }
      if checked.insert(cwd).inserted { resolved[cwd] = project(at: cwd) }
      paths[g.id] = resolved[cwd]
    }
    return groups.map { g in
      var next = g
      next.projectKey = paths[g.id]
      if let job = state.jobs.first(where: { $0.children.contains(g.id) }) {
        next.managed = state.enabled && !job.detached
        next.resizable = next.managed && job.canResize
        next.name = job.label
        next.projectKey = paths[g.id] ?? path(for: job.owner)
        next.link = Association(
          project: Self.label(next.projectKey), evidence: job.detached ? "관찰 중" : "예약 확인",
          shortID: String(job.id.uuidString.suffix(8)))
      } else if let adapter, let agent = forest.index[g.id.pid]?.label {
        next.link = adapter.match(
          g.id, provider: agent.lowercased(), cwd: paths[g.id], forest: forest, peers: paths)
      } else if g.development {
        next.link = Association(
          project: Self.label(next.projectKey),
          evidence: next.projectKey == nil ? "프로세스 트리" : "프로젝트 확인")
      }
      return next
    }
  }

  // Group by the full root in memory. Identically named folders and unknown
  // roots must remain separate. A project is never a session or an alert target.
  static func totals(_ groups: [Group]) -> [Group] {
    var projects = [String: Group]()
    var result = [Group]()
    for group in groups {
      guard let key = group.projectKey else {
        result.append(group)
        continue
      }
      var total = projects[key] ?? Group(id: group.id, name: "프로젝트", link: group.link)
      total.count += group.count
      total.rss += group.rss
      total.measuredMemory += group.displayMemory
      total.estimatedCount += group.estimatedCount
      if let cpu = group.cpu { total.cpu = (total.cpu ?? 0) + cpu }
      total.memberKeys += group.memberKeys
      total.managedCount += group.managed ? 1 : 0
      total.rootCount += 1
      total.link.shortID = nil
      total.link.evidence = "트리 \(total.rootCount)개 · 연결 \(total.managedCount)개"
      total.projectKey = key
      if group.id.pid < total.id.pid { total.id = group.id }
      projects[key] = total
    }
    return result + projects.values
  }
}

struct Branch {
  let key: Identity
  let name: String
  let depth: Int
  let memory: Double
}

extension Forest {
  func tree(_ group: Group) -> [Branch] {
    let members = Set(group.memberKeys)
    return members.compactMap { key -> ([pid_t], Branch)? in
      guard let item = index[key.pid], item.key == key else { return nil }
      let path = lineage(key).prefix(while: { members.contains($0) }).reversed().map(\.pid)
      return (
        path,
        Branch(
          key: key, name: item.safeName, depth: min(8, max(0, path.count - 1)),
          memory: item.footprint ?? item.rss)
      )
    }.sorted { $0.0.lexicographicallyPrecedes($1.0) }.map { $0.1 }
  }

  func lineage(_ key: Identity) -> [Identity] {
    guard var row = index[key.pid], row.key == key else { return [] }
    var result = [key]
    for _ in 0..<64 {
      guard let parent = index[row.parent], parent.key.stamp <= row.key.stamp,
        !result.contains(parent.key)
      else { break }
      result.append(parent.key)
      row = parent
    }
    return result
  }
}
