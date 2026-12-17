import Foundation
import Telemetry

struct Problem: Error, CustomStringConvertible {
  let description: String
  init(_ message: String) { description = message }
}

struct Ledger: Codable {
  var boot: String
  var state = Scheduler()
}

let bootID: String = {
  var b = [CChar](repeating: 0, count: 128)
  var size = b.count
  guard sysctlbyname("kern.bootsessionuuid", &b, &size, nil, 0) == 0 else { return "" }
  return String(cString: b)
}()

struct Broker {
  // Foundation can resolve the login home even in a private terminal HOME.
  // Use only a caller-owned absolute home, never read the environment wholesale.
  static let home: URL = {
    if let value = getenv("HOME"), let path = String(validatingUTF8: value), path.hasPrefix("/") {
      var info = stat()
      if stat(path, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFDIR {
        return URL(fileURLWithPath: path, isDirectory: true)
      }
    }
    return FileManager.default.homeDirectoryForCurrentUser
  }()
  static var defaultDirectory: URL {
    let support = home.appendingPathComponent("Library/Application Support", isDirectory: true)
    let current = support.appendingPathComponent("Yeoyu", isDirectory: true)
    let legacy = support.appendingPathComponent("OrcaResources", isDirectory: true)
    // Reuse the same lock and leases on upgrade, without copying user data.
    if !FileManager.default.fileExists(
      atPath: current.appendingPathComponent("ledger-v1.json").path),
      FileManager.default.fileExists(atPath: legacy.appendingPathComponent("ledger-v1.json").path)
    {
      return legacy
    }
    return current
  }
  var directory = Broker.defaultDirectory

  static let ledgerLimit = 8_388_608

  // Both snapshot readers and writers validate the opened object. Only a
  // missing file may initialize a new ledger. Never overwrite a failed read.
  func ledgerBytes() throws -> Data? {
    let fd = open(
      directory.appendingPathComponent("ledger-v1.json").path,
      O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    if fd < 0 && errno == ENOENT { return nil }
    let invalid = Problem("상태 파일의 형식, 소유자, 권한 또는 크기를 확인하세요.")
    guard fd >= 0 else { throw invalid }
    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    var st = stat()
    // An atomic replacement can unlink an already-open snapshot. Its inode
    // is still valid for reading. Reject objects with additional hard links.
    guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_uid == getuid(),
      st.st_nlink <= 1, st.st_mode & 0o022 == 0,
      st.st_size > 0, st.st_size < Self.ledgerLimit,
      let bytes = try handle.read(upToCount: Int(st.st_size) + 1),
      bytes.count == st.st_size
    else { throw invalid }
    return bytes
  }

  // One serialized local state machine. Any app/CLI process may serve the
  // next turn. A fixed inode protects read -> sample -> mutate -> rename.
  // Never hold the lock across process waits, network or agent notification.
  @discardableResult
  func turn(preview: Bool = false, _ body: (inout Scheduler, Double) throws -> Void = { _, _ in })
    throws -> Scheduler
  {
    let fm = FileManager.default
    try fm.createDirectory(
      at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Foundation applies directory attributes after creation. Concurrent
    // first clients must see 0700 from the initial mkdir, not a later chmod.
    guard mkdir(directory.path, 0o700) == 0 || errno == EEXIST else {
      throw Problem("상태 디렉터리를 만들 수 없습니다.")
    }
    var st = stat()
    guard lstat(directory.path, &st) == 0, st.st_uid == getuid(), (st.st_mode & S_IFMT) == S_IFDIR,
      st.st_mode & 0o077 == 0
    else {
      throw Problem("전용 상태 디렉터리 소유자와 권한(700)을 확인하세요.")
    }
    let fd = open(
      directory.appendingPathComponent("lock").path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC,
      0o600)
    guard fd >= 0 else { throw Problem("중재기 잠금을 열 수 없습니다.") }
    defer { close(fd) }
    guard fstat(fd, &st) == 0, st.st_mode & S_IFMT == S_IFREG, st.st_uid == getuid(),
      st.st_nlink == 1, st.st_mode & 0o022 == 0, flock(fd, LOCK_EX) == 0
    else { throw Problem("중재기 잠금 실패") }
    let file = directory.appendingPathComponent("ledger-v1.json")
    let old = try ledgerBytes()
    let now = clock
    var state = Scheduler()
    if let old {
      let saved = try JSONDecoder().decode(Ledger.self, from: old)
      if saved.boot == bootID && saved.state.latest.time <= now {
        state = saved.state
      } else {
        state.enabled = saved.state.enabled
        state.history = saved.state.history
        state.decisions = saved.state.decisions
        state.transitions = saved.state.transitions
      }
    }
    state.sweep(now: now, alive: { $0.alive })
    if state.samples.isEmpty || now - state.latest.time >= 2.8 {
      state.observe(.measure(after: state.samples.last, now: now), processors: cores)
      if state.samples.count > 12 { state.samples.removeFirst() }
      if !state.roots.isEmpty {
        let forest = Forest()
        let groups = forest.groups(roots: state.roots, all: false)
        for i in state.jobs.indices {
          let job = state.jobs[i]
          let matching = groups.filter { job.children.contains($0.id) }
          let current = matching.reduce(0.0) { $0 + $1.rss }
          state.jobs[i].peak = max(job.peak, current)
          if !job.detached { state.jobs[i].charge = max(job.charge, current) }
          // Retain observed descendants if a wrapper crashes.
          state.jobs[i].descendants = Array(matching.flatMap(\.memberKeys).prefix(512))
        }
      }
    }
    // A plan may sample and sweep its private snapshot, but never claim a
    // slot, advance recovery or write a decision in the live ledger.
    if preview { return state }
    let enabled = state.enabled
    let before = Set(state.jobs.filter { $0.started == nil }.map(\.id))
    try body(&state, now)
    state.allocate(now: now)
    if state.enabled != enabled { state.record(state.enabled ? "자동 조절 켬" : "자동 조절 끔") }
    for j in state.jobs where j.started == nil && !before.contains(j.id) {
      if state.enabled { state.mark(.waiting, now: now) }
      state.record(j.label + " 대기 · " + j.reason)
    }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    // Only trim optional prediction history. Never discard leases or policy.
    if state.history.count > 160 { state.trimPredictions(keeping: 128) }
    var updated = try encoder.encode(Ledger(boot: bootID, state: state))
    if updated.count >= Self.ledgerLimit * 3 / 4 {
      state.trimPredictions(keeping: 16)
      updated = try encoder.encode(Ledger(boot: bootID, state: state))
    }
    guard updated.count < Self.ledgerLimit else {
      throw Problem("상태 파일 크기 제한에 도달했습니다. 기존 파일을 유지합니다.")
    }
    if old != updated {
      try updated.write(to: file, options: .atomic)
      try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }
    return state
  }
  func request(_ job: Lease, origin: UUID? = nil) throws -> Lease {
    let s = try turn { s, _ in
      guard job.owner.alive else { throw Problem("소유 PID 미확인") }
      if let old = s.jobs.first(where: { $0.id == job.id }) {
        guard old.owner == job.owner && old.kind == job.kind else { throw Problem("예약 ID 충돌") }
        return
      }
      if let origin, job.build != nil { s.noteBuild(from: origin, now: clock) }
      // An explicit managed command inside a protected shell replaces
      // its reservation. Keeping both can deadlock a one-worker Mac.
      if s.jobs.contains(where: { $0.shellTask == true && $0.granted > 0 }) {
        let owners = Set(Forest().lineage(job.owner))
        for i in s.jobs.indices
        where s.jobs[i].shellTask == true && owners.contains(s.jobs[i].owner) {
          s.jobs[i].detached = true
          s.jobs[i].charge = 0
          s.jobs[i].granted = 0
          s.jobs[i].reason = "개별 작업으로 배정 전환"
        }
      }
      s.jobs.append(job)
    }
    guard let match = s.jobs.first(where: { $0.id == job.id }) else { throw Problem("예약 실패") }
    return match
  }
  func renew(_ id: UUID, child: Identity? = nil, boundary: Bool = false) throws -> Lease {
    let state = try turn { s, now in
      guard let i = s.jobs.firstIndex(where: { $0.id == id && !$0.orphan }) else {
        throw Problem("예약이 만료되었습니다.")
      }
      s.jobs[i].touched = now
      if let child { s.jobs[i].children = [child] }
      if boundary && s.jobs[i].kind == .manual && s.jobs[i].started != nil {
        var j = s.jobs[i]
        s.finish(id, now: now)
        j.queued = now
        j.started = nil
        j.charge = 0
        j.granted = 0
        s.jobs.append(j)
      }
    }
    guard let job = state.jobs.first(where: { $0.id == id }) else { throw Problem("갱신 실패") }
    return job
  }
  func release(_ id: UUID, exitPeak: Double = 0, batchPeakSum: Double = 0, success: Bool = false)
    throws
  {
    try turn { s, now in
      guard let i = s.jobs.firstIndex(where: { $0.id == id }) else { return }
      s.jobs[i].peak = max(s.jobs[i].peak, exitPeak)
      if s.jobs[i].build != nil { s.jobs[i].completedSuccessfully = success }
      if batchPeakSum > 0 { s.jobs[i].batchPeakSum = batchPeakSum }
      let job = s.jobs[i]
      if (job.children + job.descendants).contains(where: { $0.alive }) {
        s.jobs[i].orphan = true
        s.jobs[i].reason = "남은 자식 확인 중"
      } else {
        s.finish(id, now: now)
      }
    }
  }
}

extension Scheduler {
  mutating func trimPredictions(keeping limit: Int) {
    let builds = history.keys.filter { $0.hasPrefix("build.") }.sorted {
      let a = history[$0]?.updated ?? 0
      let b = history[$1]?.updated ?? 0
      return a == b ? $0 < $1 : a > b
    }
    for key in builds.dropFirst(limit) { history.removeValue(forKey: key) }
  }
}
