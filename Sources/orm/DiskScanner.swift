import Foundation

enum DiskKind: String, CaseIterable {
  case build, dependencies, cache, tests, git, other

  static func classify(_ directory: String) -> Self {
    switch directory {
    case ".build", "build", "dist", "target", ".next", "DerivedData", "out": return .build
    case "node_modules", ".venv", "venv", "vendor", "Pods", "Carthage": return .dependencies
    case ".cache", ".gradle", ".turbo", "__pycache__", ".pytest_cache", ".parcel-cache":
      return .cache
    case ".integration", "coverage", "test-results", "playwright-report": return .tests
    case ".git": return .git
    default: return .other
    }
  }
}

struct DiskFolder: Identifiable {
  var id: String { path }
  let path: String
  let key: DiskKey
  var bytes = [DiskKind: Int64]()
  var partial = false
  var total: Int64 { bytes.values.reduce(0, +) }
  func change(from prior: DiskFolder?) -> Int64? {
    guard let prior, prior.key == key, !prior.partial, !partial else { return nil }
    return total - prior.total
  }
}

struct DiskReport {
  var folders = [DiskFolder]()
  var skipped = 0
  var total: Int64 { folders.reduce(0) { $0 + $1.total } }

  // Deliberately no paths, filenames, session identifiers or project names.
  struct Summary: Encodable {
    struct Row: Encodable {
      let allocatedBytes: Int64
      let categories: [String: Int64]
      let partial: Bool
    }
    let allocatedBytes: Int64
    let skipped: Int
    let folders: [Row]
  }
  var summary: Summary {
    Summary(
      allocatedBytes: total, skipped: skipped,
      folders: folders.map { item in
        .init(
          allocatedBytes: item.total,
          categories: Dictionary(
            uniqueKeysWithValues: item.bytes.map { ($0.key.rawValue, $0.value) }),
          partial: item.partial)
      })
  }
}

struct DiskScanner {
  var limit = 2_000_000

  func scan(
    _ paths: [String], includePeers: Bool = true, cancelled: () -> Bool = { false },
    progress: (Int, Int) -> Void = { _, _ in }
  ) -> DiskReport {
    var roots = DiskRoots()
    let unique = Set(paths).sorted()
    for path in unique.prefix(128) {
      if cancelled() { return DiskReport() }
      roots.discover(path, includePeers: includePeers)
    }
    var report = DiskReport(skipped: roots.skipped + max(0, unique.count - 128))
    var walk = Walk(remaining: limit, roots: Set(roots.folders.keys))
    // Stable order for hard links spanning multiple worktrees.
    for (key, path) in roots.folders.sorted(by: { $0.value < $1.value }) {
      if cancelled() { return DiskReport() }
      progress(report.folders.count, roots.folders.count)
      var folder = DiskFolder(path: path, key: key)
      let fd = open(diskPath(path), O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
      walk.visit(fd, expected: key, folder: &folder, cancelled: cancelled)
      report.folders.append(folder)
    }
    report.folders.sort { $0.total == $1.total ? $0.path < $1.path : $0.total > $1.total }
    return report
  }

  private struct Walk {
    var remaining: Int
    let roots: Set<DiskKey>
    var links = Set<DiskKey>()

    // Descriptor-relative traversal keeps a replaced directory or a symlink
    // from redirecting the walk. Do not open regular project files.
    mutating func visit(
      _ fd: Int32, expected: DiskKey, depth: Int = 0, kind: DiskKind = .other,
      folder: inout DiskFolder, cancelled: () -> Bool
    ) {
      var current = stat()
      guard fd >= 0, depth <= 96, fstat(fd, &current) == 0, DiskKey(current) == expected,
        let stream = fdopendir(fd)
      else {
        if fd >= 0 { close(fd) }
        folder.partial = true
        return
      }
      defer { closedir(stream) }
      while true {
        errno = 0
        guard let entry = readdir(stream) else {
          if errno != 0 { folder.partial = true }
          return
        }
        let name = withUnsafePointer(to: &entry.pointee.d_name) {
          $0.withMemoryRebound(to: CChar.self, capacity: Int(entry.pointee.d_namlen) + 1) {
            String(cString: $0)
          }
        }
        if name == "." || name == ".." { continue }
        guard remaining > 0, !cancelled() else {
          folder.partial = true
          return
        }
        remaining -= 1
        var st = stat()
        guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_dev == folder.key.device
        else {
          folder.partial = true
          continue
        }
        let key = DiskKey(st)
        switch st.st_mode & S_IFMT {
        case S_IFDIR:
          if roots.contains(key) { continue }
          let sub = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
          visit(
            sub, expected: key, depth: depth + 1,
            kind: kind == .other ? DiskKind.classify(name) : kind,
            folder: &folder, cancelled: cancelled)
        case S_IFREG:
          if st.st_nlink > 1 && !links.insert(key).inserted { continue }
          folder.bytes[kind, default: 0] += st.st_blocks * 512
        default: continue
        }
      }
    }
  }
}
