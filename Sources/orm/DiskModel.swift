import Combine
import Foundation

struct DiskLink {
  let path: String
  let title: String
  let detail: String

  static func connections(groups: [Group], catalog: OrcaAdapter?) -> [Self] {
    let rows = groups.filter { $0.development && $0.projectKey != nil }
    var links = rows.compactMap { row -> Self? in
      guard let path = row.projectKey else { return nil }
      return Self(path: path, title: row.name, detail: row.link.detail)
    }
    // An observed process is not proof of ownership. Avoid listing a matched
    // pane twice and keep unresolved local chat associations separate.
    for agent in catalog?.agents ?? [] {
      guard let path = agent.path, agent.kind == "chat",
        !rows.contains(where: {
          $0.projectKey == path && agent.short != nil && $0.link.shortID == agent.short
        })
      else { continue }
      links.append(
        Self(
          path: path, title: "Orca · " + agent.agent,
          detail: "채팅 경로" + (agent.short.map { " · " + $0 } ?? "")))
    }
    return links.sorted { $0.title + $0.detail < $1.title + $1.detail }
  }

  static func grouped(_ links: [Self], folders: [DiskFolder]) -> [String: [Self]] {
    let roots = folders.map(\.path).sorted { $0.count > $1.count }
    var result = [String: [Self]]()
    for link in links {
      let path = diskPath(link.path)
      if let match = roots.first(where: {
        path == diskPath($0) || path.hasPrefix(diskPath($0) + "/")
      }) {
        result[match, default: []].append(link)
      }
    }
    return result
  }
}

@MainActor
final class DiskModel: ObservableObject {
  @Published private(set) var report = DiskReport()
  @Published private(set) var updated: Date?
  @Published private(set) var progress: String?
  @Published private(set) var previous = [DiskKey: DiskFolder]()
  @Published private(set) var selected: String?
  @Published var focus: String?
  @Published var message: String?
  private var work: Task<Void, Never>?
  private var generation = UUID()

  func scan(_ paths: [String], selection: String? = nil) {
    guard work == nil else { return }
    guard !paths.isEmpty else {
      message = "연결된 프로젝트를 찾지 못했습니다. 폴더를 선택해 주세요."
      return
    }
    message = nil
    progress = "워크트리 확인 중…"
    let token = UUID()
    generation = token
    work = Task.detached(priority: .utility) { [weak self] in
      let result = DiskScanner().scan(paths, cancelled: { Task.isCancelled }) { done, total in
        Task { @MainActor [weak self] in
          guard let self, self.generation == token, self.work != nil else { return }
          self.progress = "측정 중  \(done + 1) / \(total)"
        }
      }
      if Task.isCancelled { return }
      await self?.receive(result, token: token, selection: selection)
    }
  }

  private func receive(_ next: DiskReport, token: UUID, selection: String?) {
    guard generation == token else { return }
    work = nil
    progress = nil
    guard !next.folders.isEmpty else {
      message = "측정 가능한 폴더가 없습니다. 로컬 프로젝트 폴더와 읽기 권한을 확인하세요."
      return
    }
    let old = Dictionary(uniqueKeysWithValues: report.folders.map { ($0.key, $0) })
    // A new root can change which row owns nested files and hard links.
    previous =
      Set(old.keys) == Set(next.folders.map(\.key)) && next.skipped == 0 && report.skipped == 0
        && !next.folders.contains(where: \.partial) && !report.folders.contains(where: \.partial)
      ? old : [:]
    report = next
    selected = selection
    if !next.folders.contains(where: { $0.id == focus }) { focus = next.folders.first?.id }
    updated = Date()
  }

  func cancel() {
    generation = UUID()
    work?.cancel()
    work = nil
    progress = nil
  }

  func reset() {
    cancel()
    report = DiskReport()
    selected = nil
    previous = [:]
    focus = nil
    updated = nil
    message = nil
  }
}

extension DiskModel {
  // Static aliases only. The capture path never discovers local folders.
  static var exampleLinks: [DiskLink] {
    [
      .init(path: "/demo/studio", title: "Codex", detail: "프로젝트 확인"),
      .init(path: "/demo/studio", title: "Claude", detail: "프로젝트 확인"),
      .init(path: "/demo/api", title: "Antigravity", detail: "프로젝트 확인"),
      .init(path: "/demo/mobile", title: "Swift", detail: "예약 확인"),
    ]
  }

  func loadExample() {
    let samples: [(String, [DiskKind: Int64], Int64)] = [
      ("studio", [.build: 2140, .dependencies: 1260, .tests: 532, .other: 92], 284),
      ("feature-search", [.build: 1074, .cache: 408, .tests: 617, .other: 34], 0),
      ("api", [.dependencies: 892, .git: 116, .other: 24], -122),
      ("mobile", [.build: 645, .git: 120, .other: 63], 148),
      ("fix-toolbar", [.build: 341, .other: 40], 0),
    ]
    for (index, sample) in samples.enumerated() {
      var s = stat()
      s.st_ino = ino_t(index + 1)
      var row = DiskFolder(
        path: "/demo/" + sample.0, key: DiskKey(s),
        bytes: sample.1.mapValues { $0 * 1_048_576 })
      report.folders.append(row)
      let bucket: DiskKind = sample.2 < 0 ? .dependencies : .build
      row.bytes[bucket, default: 0] -= sample.2 * 1_048_576
      previous[row.key] = row
    }
    updated = Date()
  }
}
