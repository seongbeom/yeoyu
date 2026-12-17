import Foundation
import Telemetry

func logLine(_ message: String) {
  FileHandle.standardError.write(Data(("YEOYU · " + message + "\n").utf8))
}
func json<T: Encodable>(_ value: T) throws {
  let enc = JSONEncoder()
  enc.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
  print(String(decoding: try enc.encode(value), as: UTF8.self))
}
func identifier(_ text: String) throws -> UUID {
  guard let id = UUID(uuidString: text) else { throw Problem("올바른 UUID가 필요합니다.") }
  return id
}
struct Options {
  var agent: AgentTool?
  var autoBuilds = false
  var workerDefaults = false
  var guardShells = false
  var buildsOnly = false
  var origin: UUID?
  var build: BuildProfile?
  mutating func selectBuild() throws {
    guard commands.count == 1, let first = commands.first, let p = BuildProfile(first) else {
      throw Problem("지원하는 빌드 형식을 확인하세요. 예: yeoyu build -- swift build")
    }
    build = p
  }
  var maxCount = cores
  var priority = 0
  var minimumMiB: Int?
  var timeout = 120.0
  var owner = Identity(getppid())
  var id = UUID()
  var session: UUID?
  var notify = false
  var commands = [[String]]()
  init(_ args: [String], manual: Bool = false, split: Bool = true) throws {
    var rest = args[...]
    while let option = rest.popFirst() {
      if option == "--" {
        var command = [String]()
        for word in rest {
          if split && word == ":::" {
            commands.append(command)
            command = []
          } else {
            command.append(word)
          }
        }
        commands.append(command)
        break
      }
      if option == "--notify" {
        notify = true
        continue
      }
      guard let value = rest.popFirst() else { throw Problem("옵션 값이 필요합니다.") }
      switch option {
      case "--max":
        guard let v = Int(value), (1...1024).contains(v) else { throw Problem("--max 1…1024") }
        maxCount = v
      case "--memory-mib":
        guard let v = Int(value), (1...1_048_576).contains(v) else {
          throw Problem("--memory-mib 1…1048576")
        }
        minimumMiB = v
      case "--priority":
        guard let v = Int(value), (-2...2).contains(v) else { throw Problem("--priority -2…2") }
        priority = v
      case "--timeout":
        guard let v = Double(value), (0...3600).contains(v) else {
          throw Problem("--timeout 0…3600초")
        }
        timeout = v
      case "--pid" where manual:
        guard let pid = pid_t(value), pid > 1 else { throw Problem("PID 오류") }
        owner = Identity(pid)
      case "--id" where manual: id = try identifier(value)
      case "--session":
        let prefix = "orca_session_id:"
        guard value.hasPrefix(prefix) else { throw Problem("복사한 Orca 세션 ID가 필요합니다.") }
        session = try identifier(String(value.dropFirst(prefix.count)))
      default: throw Problem("지원하지 않는 옵션입니다. yeoyu help 참고")
      }
    }
    if notify && (session == nil || manual) { throw Problem("알림은 실행 래퍼에서 명시한 Orca 세션에만 가능합니다.") }
  }
  func lease(_ kind: Kind, count: Int, manual: Bool = false) -> Lease {
    let now = clock
    return Lease(
      id: manual ? id : UUID(), owner: manual ? owner : Identity(getpid()), kind: kind,
      limit: min(maxCount, count), priority: priority, queued: now, touched: now, session: session,
      workload: [.job, .io].contains(kind)
        ? commands.first?.first.flatMap { Workload(program: $0) } : nil,
      build: build, routed: autoBuilds ? 0 : nil, shellHost: guardShells ? true : nil,
      minimumMiB: minimumMiB, agent: agent)
  }
}

final class AlertCheck {
  var retryAfter = 0.0
}
struct Runner {
  let check = AlertCheck()
  let broker: Broker
  let kind: Kind
  let options: Options

  func plan(_ count: Int, commands: [[String]]) throws -> [[String]] {
    if kind == .jest || kind == .playwright {
      guard commands.count <= 1 else { throw Problem("복수 명령은 batch를 사용하세요.") }
      let args = commands.first ?? []
      guard
        !args.contains(where: { a in
          let option = a.split(separator: "=").first.map(String.init) ?? ""
          return [
            "--workers", "--maxWorkers", "--max-workers", "--runInBand", "--run-in-band", "--debug",
            "--", "-i",
          ].contains(option) || a.hasPrefix("-w")
        })
      else { throw Problem("병렬도 충돌 옵션을 제거하세요.") }
      let exe = "./node_modules/.bin/" + kind.rawValue
      guard access(exe, X_OK) == 0 else { throw Problem("현재 프로젝트에 로컬 테스트 실행 파일이 없습니다.") }
      return [
        [exe] + (kind == .jest ? ["--maxWorkers=\(count)"] : ["test", "--workers=\(count)"]) + args
      ]
    }
    guard
      commands.allSatisfy({ !($0.first ?? "").isEmpty }) && !commands.isEmpty
        && (commands.count == 1 || kind == .batch)
    else { throw Problem("-- 뒤에 실행 파일과 인자를 분리해 주세요.") }
    return Array(commands.prefix(count))
  }

  func alert(_ id: UUID) throws {
    guard let session = options.session, clock >= check.retryAfter else { return }
    let current = try broker.turn()
    guard current.enabled, current.streak >= 2, clock - (current.warned[session] ?? -1000) >= 300
    else { return }
    check.retryAfter = clock + 60
    let catalog = OrcaAdapter(agents: (try? OrcaAdapter.readAgents()) ?? [])
    guard let cwd = ProjectMap(adapter: catalog).path(for: Identity(getpid())),
      catalog.confirmed(session, cwd: cwd)
    else {
      logLine("현재 워크트리의 단일 Orca 채팅을 확인할 수 없어 경고를 생략합니다.")
      return
    }
    var preview = false
    let state = try broker.turn { s, now in
      if s.enabled
        && s.jobs.contains(where: {
          $0.id == id && $0.session == session && $0.owner == Identity(getpid())
        })
      {
        preview = s.warn(session, now: now)
        if preview { s.record("확인된 채팅 경고 미리보기") }
      }
    }
    guard preview else { return }
    let text = "Mac 자원 압박이 지속됩니다. \(state.reason). 다음 배치의 병렬도를 줄이고 무거운 작업은 잠시 대기해 주세요."
    logLine("경고 미리보기 · \(session.uuidString.prefix(8)) · " + text)
  }

  func acquire(_ n: Int) throws -> Lease? {
    var j = try broker.request(options.lease(kind, count: n), origin: options.origin)
    var keep = false
    defer { if !keep { try? broker.release(j.id) } }
    var printed = ""
    while j.started == nil {
      if cancellation() != 0 { return nil }
      if clock - j.queued >= options.timeout { throw Problem("대기 시간 초과 · " + j.reason) }
      if printed != j.reason {
        printed = j.reason
        logLine(j.reason)
      }
      try? alert(j.id)
      usleep(1_000_000)
      j = try broker.renew(j.id)
    }
    keep = true
    logLine(j.label + " · " + j.reason)
    try? alert(j.id)
    return j
  }

  func spawn(_ args: [String]) throws -> Identity {
    var raw = args.map { strdup($0) } + [nil]
    defer { for argument in raw { free(argument) } }
    var pid: pid_t = 0
    guard spawn_job(&raw, &pid) == 0 else { throw Problem("실행 파일 또는 접근 권한을 확인하세요.") }
    return Identity(pid)
  }

  func wave(_ commands: [[String]], lease: Lease?) throws -> Int32 {
    var exitPeak = 0.0
    var batchPeakSum = 0.0
    var success = false
    defer {
      if let lease {
        try? broker.release(
          lease.id, exitPeak: exitPeak, batchPeakSum: batchPeakSum, success: success)
      }
    }
    let scope: BuildScope?
    do {
      scope = try options.autoBuilds ? BuildScope(broker: broker, id: lease?.id ?? options.id) : nil
    } catch {
      logLine(String(describing: error))
      return 75
    }
    defer { withExtendedLifetime(scope) {} }
    if let scope {
      let list = scope.tools.map(\.rawValue).joined(separator: ", ")
      logLine(list.isEmpty ? "빌드 도구 미감지 · 시작만 조절" : "세션 빌드 연결 준비 · " + list)
    }
    let nativeClaude = options.buildsOnly && options.agent == .claude && commands.first?.count == 1
    let admission = try lease.flatMap { item in
      try options.guardShells && !nativeClaude
        ? ShellAdmission(broker, host: item.id, buildsOnly: options.buildsOnly) : nil
    }
    defer { withExtendedLifetime(admission) {} }
    var running = [Identity]()
    var result: Int32 = 0
    for original in commands {
      var command = original
      // Some Claude shells bypass functions. Let Claude match the command
      // internally, and invoke a fixed, stdin-disconnected admission hook.
      if nativeClaude, let lease {
        let check = [
          binaryPath, "--state-dir", broker.directory.path, "_prebuild", lease.id.uuidString,
        ]
        .map(quote).joined(separator: " ")
        let data = try JSONSerialization.data(
          withJSONObject: protectionSettings(codex: false, waitCommand: check),
          options: [.sortedKeys, .withoutEscapingSlashes])
        command += ["--settings", String(decoding: data, as: UTF8.self)]
      }
      if cancellation() != 0 { break }
      do {
        let child: Identity
        func start() throws -> Identity {
          if let admission { return try admission.scoped { try spawn(command) } }
          return try spawn(command)
        }
        if let scope {
          child = try scope.withPath { try spawn(command) }
        } else if options.workerDefaults, let state = broker.readCurrent(),
          let workers = WorkerDefaults.count(state)
        {
          child = try WorkerDefaults.applying(workers) { try start() }
        } else {
          child = try start()
        }
        running.append(child)
        if let lease, child.stamp != 0 {
          try broker.turn { s, now in
            guard let i = s.jobs.firstIndex(where: { $0.id == lease.id }) else {
              throw Problem("예약 만료")
            }
            s.jobs[i].children.append(child)
            s.jobs[i].touched = now
          }
        }
      } catch {
        logLine(String(describing: error))
        result = 126
        break
      }
    }
    var beat = clock
    var recommendation = lease?.granted
    while !running.isEmpty {
      for child in running {
        var status: Int32 = 0
        // macOS wait4 reports bytes, even for children between periodic samples.
        var usage = rusage()
        let reaped = wait4(child.pid, &status, WNOHANG, &usage)
        if reaped > 0 {
          let measured = Double(usage.ru_maxrss) / bytesPerMiB
          exitPeak = max(exitPeak, measured)
          if kind == .batch { batchPeakSum += measured }
        }
        if reaped == 0 || (reaped < 0 && errno == EINTR) { continue }
        running.removeAll { $0 == child }
        let code = reaped < 0 ? 1 : status & 127 == 0 ? (status >> 8) & 255 : 128 + (status & 127)
        if result == 0 { result = code }
      }
      if running.isEmpty { break }
      if let lease, clock - beat >= 4 {
        do {
          let current = try broker.renew(lease.id)
          if current.canResize, let n = current.suggested, n != recommendation {
            logLine("실행 \(current.granted)개 유지 · 다음 배치 " + (n == 0 ? "대기 권장" : "\(n)개 권장"))
            recommendation = n
          }
          try? alert(lease.id)
        } catch {
          logLine("예약 갱신 실패 · 현재 실행 후 중지")
          result = 75
        }
        beat = clock
      }
      wait_for_exit(running.map(\.pid), Int32(running.count))
    }
    success = result == 0 && cancellation() == 0
    return cancellation() == 0 ? result : 128 + cancellation()
  }

  func execute() throws -> Int32 {
    if options.notify { logLine("--notify는 호환 옵션입니다. 미리보기만 표시하며 발송하지 않습니다.") }
    trap_cancel()
    var todo = options.commands
    let tests = kind == .jest || kind == .playwright
    if tests {
      if todo.isEmpty { todo = [[]] }
      guard todo.count == 1 || todo.allSatisfy({ !$0.isEmpty }) else {
        throw Problem("빈 테스트 묶음은 실행하지 않습니다.")
      }
      for args in todo { _ = try plan(1, commands: [args]) }
    } else {
      _ = try plan(1, commands: todo)
    }
    repeat {
      let n = kind == .batch ? todo.count : (tests || options.build?.parallel == true) ? cores : 1
      guard let lease = try acquire(n) else { return 128 + cancellation() }
      let commands: [[String]]
      do { commands = try plan(lease.granted, commands: tests ? [todo[0]] : todo) } catch {
        try? broker.release(lease.id)
        throw error
      }
      let scheduled: [[String]]
      if lease.controlled == true, let profile = options.build {
        scheduled = commands.map { profile.command($0, slots: lease.granted) }
      } else {
        scheduled = commands
      }
      let result = try wave(scheduled, lease: lease)
      if result != 0 || (kind != .batch && !tests) { return result }
      todo.removeFirst(commands.count)
    } while !todo.isEmpty
    return 0
  }
}
