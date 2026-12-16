import Foundation

// Foundation shortens /private/var to /var. Expand just the macOS system
// aliases so O_NOFOLLOW_ANY can still reject links inside the checkout.
func diskPath(_ path: String) -> String {
  path.hasPrefix("/var/") || path.hasPrefix("/tmp/") ? "/private" + path : path
}

struct DiskKey: Hashable {
  let device: dev_t
  let inode: ino_t
  init(_ s: stat) {
    device = s.st_dev
    inode = s.st_ino
  }
}

// Discover ordinary and linked worktrees without running Git, reading user
// config, starting a credential helper or requiring Command Line Tools.
struct DiskRoots {
  private(set) var folders = [DiskKey: String]()
  private(set) var skipped = 0
  private var registries = Set<String>()
  private static let blocked: Set<String> = {
    var paths: Set<String> = ["/", "/Users", "/Volumes", "/private/tmp"]
    for home in [Broker.home, FileManager.default.homeDirectoryForCurrentUser] {
      let path = diskPath(home.resolvingSymlinksInPath().path)
      paths.insert(path)
      for name in [
        "Documents", "Desktop", "Downloads", "Library", ".ssh", ".gnupg",
        ".codex", ".claude", ".config", "Pictures", "Music", "Movies",
      ] {
        paths.insert(path + "/" + name)
      }
    }
    return paths
  }()

  private func eligible(_ url: URL) -> DiskKey? {
    let path = diskPath(url.path)
    guard !Self.blocked.contains(path), !(url.deletingLastPathComponent().path == "/Users"),
      url.pathComponents.count >= 3,
      !path.hasPrefix("/System/"), !path.hasPrefix("/Applications/"),
      !path.hasPrefix("/Library/"), !path.hasPrefix("/usr/")
    else { return nil }
    var st = stat()
    var fs = statfs()
    guard lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFDIR, st.st_uid == getuid(),
      statfs(path, &fs) == 0, fs.f_flags & UInt32(MNT_LOCAL) != 0
    else { return nil }
    return DiskKey(st)
  }

  // Only the small .git and gitdir pointer records are read. Reject devices,
  // FIFOs and symlinks, including intermediate links in an untrusted checkout.
  private func pointer(_ url: URL, prefix: String = "") -> URL? {
    let fd = open(diskPath(url.path), O_RDONLY | O_NOFOLLOW_ANY | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { return nil }
    defer { close(fd) }
    var st = stat()
    guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_uid == getuid(),
      st.st_size > 0, st.st_size <= 4096
    else { return nil }
    var buffer = [UInt8](repeating: 0, count: Int(st.st_size))
    guard read(fd, &buffer, buffer.count) == buffer.count,
      let line = String(bytes: buffer, encoding: .utf8), line.hasPrefix(prefix)
    else { return nil }
    let path = String(line.dropFirst(prefix.count)).trimmingCharacters(in: .newlines)
    guard !path.isEmpty, !path.contains("\0"), !path.contains("\n") else { return nil }
    return URL(
      fileURLWithPath: path, isDirectory: false, relativeTo: url.deletingLastPathComponent()
    )
    .absoluteURL.standardizedFileURL
  }

  private func linkedRoot(_ record: URL) -> URL? {
    guard let marker = pointer(record.appendingPathComponent("gitdir")),
      marker.lastPathComponent == ".git",
      let back = pointer(marker, prefix: "gitdir: "), diskPath(back.path) == diskPath(record.path)
    else { return nil }
    return marker.deletingLastPathComponent()
  }

  private mutating func add(_ url: URL) {
    guard folders.count < 128, let key = eligible(url) else {
      skipped += 1
      return
    }
    folders[key] = url.path
  }

  mutating func discover(_ input: String, includePeers: Bool) {
    let start = URL(fileURLWithPath: input, isDirectory: true).resolvingSymlinksInPath()
    guard eligible(start) != nil else {
      skipped += 1
      return
    }
    guard includePeers else {
      add(start)
      return
    }
    var root = start
    var marker = root.appendingPathComponent(".git")
    var info = stat()
    while lstat(marker.path, &info) != 0 {
      root.deleteLastPathComponent()
      guard eligible(root) != nil else {
        add(start)
        return
      }
      marker = root.appendingPathComponent(".git")
    }
    add(root)

    var common = marker
    if info.st_mode & S_IFMT == S_IFREG {
      guard let record = pointer(marker, prefix: "gitdir: "),
        record.deletingLastPathComponent().lastPathComponent == "worktrees",
        let verified = linkedRoot(record), diskPath(verified.path) == diskPath(root.path)
      else {
        skipped += 1
        return
      }
      common = record.deletingLastPathComponent().deletingLastPathComponent()
      guard common.lastPathComponent == ".git" else {
        skipped += 1
        return
      }
    }
    guard registries.insert(common.path).inserted else { return }
    guard eligible(common) != nil else {
      skipped += 1
      return
    }
    if common.path != marker.path { add(common.deletingLastPathComponent()) }
    let registry = common.appendingPathComponent("worktrees")
    guard lstat(registry.path, &info) == 0 else {
      if errno != ENOENT { skipped += 1 }
      return
    }
    guard eligible(registry) != nil,
      let records = FileManager.default.enumerator(
        at: registry, includingPropertiesForKeys: [],
        options: [.skipsSubdirectoryDescendants])
    else {
      skipped += 1
      return
    }
    for case let record as URL in records {
      guard folders.count < 128 else {
        skipped += 1
        break
      }
      if let linked = linkedRoot(record) { add(linked) } else { skipped += 1 }
    }
  }
}
