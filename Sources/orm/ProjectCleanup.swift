import SwiftUI

/// Only explicitly selected, reversible moves. No git clean, unbounded
/// worktree prune, checkout removal, shell execution or recursive deletion.
struct CleanupCandidate: Identifiable, Equatable {
  enum Kind { case cache, stale }
  let project: URL
  let url: URL
  let kind: Kind
  let key: DiskKey
  let changed: Int
  var id: String { url.path }
  var label: String {
    (kind == .cache ? "캐시 · " : "남은 Git 등록 정보 · ") + url.lastPathComponent
  }
}

enum ProjectCleanup {
  private static let caches = [".cache", ".pytest_cache", ".parcel-cache", ".turbo"]
  private static func directory(_ url: URL) -> stat? {
    let fd = open(diskPath(url.path), O_RDONLY | O_NOFOLLOW_ANY | O_DIRECTORY | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var st = stat()
    guard fstat(fd, &st) == 0, st.st_uid == getuid() else { return nil }
    return st
  }

  static func candidates(_ path: String, now: Date = Date()) -> [CleanupCandidate] {
    let project = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    var roots = DiskRoots()
    roots.discover(project.path, includePeers: false)
    guard let base = directory(project), roots.folders[DiskKey(base)] != nil else { return [] }
    let dotGit = project.appendingPathComponent(".git")
    if directory(dotGit) == nil {
      guard let target = roots.pointer(dotGit, prefix: "gitdir: "),
        target.deletingLastPathComponent().lastPathComponent == "worktrees",
        let marker = roots.pointer(target.appendingPathComponent("gitdir")),
        diskPath(marker.path) == diskPath(dotGit.path)
      else { return [] }
    }
    var found = [CleanupCandidate]()
    for name in caches {
      let url = project.appendingPathComponent(name)
      guard let st = directory(url), st.st_dev == base.st_dev else { continue }
      found.append(
        CleanupCandidate(
          project: project, url: url, kind: .cache,
          key: DiskKey(st), changed: st.st_ctimespec.tv_sec))
    }
    let registry = dotGit.appendingPathComponent("worktrees")
    guard directory(registry) != nil,
      let records = FileManager.default.enumerator(
        at: registry, includingPropertiesForKeys: [],
        options: [.skipsSubdirectoryDescendants])
    else { return found }
    for case let record as URL in records.prefix(128) {
      let file = record.appendingPathComponent("gitdir")
      var info = stat()
      guard let st = directory(record), st.st_dev == base.st_dev,
        lstat(record.appendingPathComponent("locked").path, &info) != 0, errno == ENOENT,
        let pointer = roots.pointer(file), pointer.lastPathComponent == ".git",
        lstat(file.path, &info) == 0,
        now.timeIntervalSince1970 - Double(max(info.st_mtimespec.tv_sec, st.st_mtimespec.tv_sec))
          >= 90 * 86400,
        // Restrict to a missing local sibling with a present parent.
        let parent = directory(pointer.deletingLastPathComponent().deletingLastPathComponent()),
        parent.st_dev == base.st_dev, !pointer.path.hasPrefix("/Volumes/"),
        lstat(diskPath(pointer.deletingLastPathComponent().path), &info) != 0, errno == ENOENT
      else { continue }
      found.append(
        CleanupCandidate(
          project: project, url: record, kind: .stale,
          key: DiskKey(st), changed: st.st_ctimespec.tv_sec))
    }
    return found
  }

  // No output is retained. Require both an ignored directory and no matching
  // tracked or non-ignored files in the index and work tree.
  static func cacheIsIgnored(_ item: CleanupCandidate) -> Bool {
    guard item.kind == .cache, caches.contains(item.url.lastPathComponent),
      item.project.appendingPathComponent(item.url.lastPathComponent).path == item.url.path
    else { return false }
    func check(_ args: [String]) -> Bool {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
      process.currentDirectoryURL = item.project
      process.arguments =
        ["--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.hooksPath=/dev/null"]
        + args
      process.environment = [
        "PATH": "/usr/bin:/bin", "HOME": "/var/empty", "GIT_CONFIG_NOSYSTEM": "1",
        "GIT_TERMINAL_PROMPT": "0", "GIT_ALLOW_PROTOCOL": "", "GIT_NO_LAZY_FETCH": "1",
      ]
      process.standardInput = FileHandle.nullDevice
      process.standardError = FileHandle.nullDevice
      let pipe = Pipe()
      process.standardOutput = pipe
      do { try process.run() } catch { return false }
      let empty = pipe.fileHandleForReading.readData(ofLength: 1).isEmpty
      pipe.fileHandleForReading.closeFile()
      process.waitUntilExit()
      return empty && process.terminationStatus == 0
    }
    let path = item.url.lastPathComponent + "/"
    return check(["check-ignore", "-q", "--", path])
      && check(["ls-files", "--cached", "--others", "--exclude-standard", "--", path])
  }

  static func move(_ item: CleanupCandidate, trash: (URL) throws -> Void) throws {
    guard candidates(item.project.path).contains(item),
      item.kind == .stale || cacheIsIgnored(item),
      candidates(item.project.path).contains(item)
    else { throw Problem("경로가 바뀌었거나 Git에서 무시한 전용 캐시임을 확인하지 못했습니다.") }
    try trash(item.url)
  }
}

struct CleanupProject: Identifiable { let id: String }
struct CleanupSheet: View {
  let project: CleanupProject
  @Environment(\.dismiss) var dismiss
  @State private var items = [CleanupCandidate]()
  @State private var selected = Set<String>()
  @State private var working = false
  @State private var confirm = false
  @State private var status = ""

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("프로젝트 정리").font(.title2.bold())
      Text(project.id).font(.callout).textSelection(.enabled)
      Text("선택한 항목만 휴지통으로 옮깁니다. Git이 무시하는 캐시와 작업 폴더가 없는 90일 이상 된 등록 정보만 처리합니다. 실행 중인 도구를 먼저 확인하세요.")
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          ForEach(items) { item in
            HStack {
              Toggle(
                item.label,
                isOn: Binding(
                  get: { selected.contains(item.id) },
                  set: { on in
                    if on { selected.insert(item.id) } else { selected.remove(item.id) }
                  })
              ).help(item.id)
              Spacer()
              Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            }
          }
        }
      }.frame(height: 170)
      if items.isEmpty && status.isEmpty { Text("정리 후보가 없습니다.") }
      if !status.isEmpty { Text(status).font(.callout) }
      HStack {
        if working { ProgressView().controlSize(.small) }
        Spacer()
        Button("닫기") { dismiss() }.keyboardShortcut(.cancelAction)
        Button("선택한 \(selected.count)개 검토…") { confirm = true }.disabled(selected.isEmpty)
      }
    }.padding(24).frame(width: 540).disabled(working).interactiveDismissDisabled(working)
      .task { items = await Task.detached { ProjectCleanup.candidates(project.id) }.value }
      .alert("선택한 항목을 휴지통으로 옮길까요?", isPresented: $confirm) {
        Button("취소", role: .cancel) {}
        Button("휴지통으로 이동", role: .destructive) { moveSelected() }
      } message: {
        Text(
          items.filter { selected.contains($0.id) }.map(\.id).joined(separator: "\n")
            + "\n보관할 파일이 없는지 확인하세요. 휴지통을 비우기 전에는 Finder에서 복구할 수 있습니다.")
      }
  }
  private func moveSelected() {
    let candidates = items.filter { selected.contains($0.id) }
    working = true
    Task {
      let moved = await Task.detached {
        var count = 0
        for item in candidates {
          do {
            try ProjectCleanup.move(item) { url in
              try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            }
            count += 1
          } catch { continue }
        }
        return count
      }.value
      status = "휴지통 이동 \(moved)개 · 안전 확인 실패 또는 권한 부족 \(candidates.count - moved)개"
      items = ProjectCleanup.candidates(project.id)
      selected.removeAll()
      working = false
    }
  }
}
