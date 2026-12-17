import Combine
import Foundation

struct GrowthPoint: Identifiable {
  let folder: DiskFolder
  let time: Double
  let rate: Double?
  var id: String { folder.path }
  var name: String { URL(fileURLWithPath: id).lastPathComponent }
  init(_ folder: DiskFolder, prior: GrowthPoint?, time: Double) {
    self.folder = folder
    self.time = time
    if let prior, time > prior.time, let delta = folder.change(from: prior.folder) {
      rate = Double(delta) / bytesPerMiB * 60 / (time - prior.time)
    } else {
      rate = nil
    }
  }
}

// Keep project names and paths in memory. Rotate the first project so a large
// checkout cannot consume every scan's shared time and file budget.
@MainActor final class GrowthWatch: ObservableObject {
  @Published private(set) var selected = Set<String>()
  @Published private(set) var all = false
  @Published private(set) var points = [String: [GrowthPoint]]()
  @Published private(set) var busy = false
  private var task: Task<Void, Never>?
  private var next = 0.0
  private var token = UUID()
  private var cursor = 0

  func watches(_ project: String) -> Bool { all || selected.contains(project) }
  func setAll(_ value: Bool) {
    all = value
    if !all { points = points.filter { selected.contains($0.key) } }
    reset()
  }
  func toggle(_ project: String) {
    if selected.contains(project) {
      selected.remove(project)
      points.removeValue(forKey: project)
    } else {
      selected.insert(project)
    }
    reset()
  }
  private func reset() {
    task?.cancel()
    token = UUID()
    busy = false
    next = 0
  }
  func hotProjects(threshold: Int) -> Set<String> {
    Set(
      points.compactMap { path, measured in
        measured.contains { clock - $0.time < 150 && ($0.rate ?? 0) >= Double(threshold) }
          ? path : nil
      })
  }

  func update(_ trees: [AgentTree]) {
    guard all || !selected.isEmpty || !points.isEmpty else { return }
    let active = Set(trees.compactMap(\.project))
    selected.formIntersection(active)
    if !Set(points.keys).isSubset(of: active) { points = points.filter { active.contains($0.key) } }
    let projects = (all ? active : selected).sorted()
    guard !projects.isEmpty, !busy, clock >= next else { return }
    cursor %= projects.count
    let order = Array(projects[cursor...]) + Array(projects[..<cursor])
    busy = true
    let generation = token
    task = Task.detached(priority: .background) { [weak self] in
      let names = [
        "node_modules", ".build", ".venv", "target", ".next", "dist", ".cache", "build", "coverage",
        ".turbo", ".pytest_cache", ".parcel-cache",
      ]
      let start = clock
      var results = [String: [DiskFolder]]()
      for project in order.prefix(24) {
        guard !Task.isCancelled, clock - start < 12 else { break }
        var check = DiskRoots()
        check.discover(project, includePeers: false)
        guard !check.folders.isEmpty else {
          results[project] = []
          continue
        }
        let paths = names.map { project + "/" + $0 }.filter { item in
          var st = stat()
          return lstat(diskPath(item), &st) == 0 && st.st_mode & S_IFMT == S_IFDIR
            && diskPath(URL(fileURLWithPath: item).resolvingSymlinksInPath().path) == diskPath(item)
        }
        let limit = max(30_000, 200_000 / order.count)
        results[project] =
          DiskScanner(limit: limit).scan(
            paths, includePeers: false, cancelled: { Task.isCancelled || clock - start > 12 }
          ).folders
      }
      if !Task.isCancelled { await self?.receive(results, generation) }
    }
  }

  private func receive(_ results: [String: [DiskFolder]], _ generation: UUID) {
    guard generation == token else { return }
    let now = clock
    for (project, folders) in results where watches(project) {
      let old = points[project] ?? []
      points[project] = folders.map { folder in
        GrowthPoint(folder, prior: old.first(where: { $0.id == folder.path }), time: now)
      }
    }
    cursor += max(1, results.count)
    next = now + 60
    busy = false
  }
}
