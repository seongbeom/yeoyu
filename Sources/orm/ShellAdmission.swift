import Foundation
import Telemetry

// A private startup file is inherited by the launched tool only. The shell
// runs its own command. Admission sees only its parent PID and a lease UUID.
final class ShellAdmission {
  private let directory: URL
  private let startup: [(String, String)]

  init(_ broker: Broker, host: UUID, buildsOnly: Bool = false) throws {
    let fm = FileManager.default
    // BASH_ENV is expanded by Bash, so its path must not contain shell syntax.
    let root = URL(fileURLWithPath: "/tmp/yeoyu-" + UUID().uuidString, isDirectory: true)
    guard mkdir(root.path, 0o700) == 0 else { throw Problem("임시 셸 설정을 만들 수 없습니다.") }
    let bash = root.appendingPathComponent("bash")
    let zsh = root.appendingPathComponent(".zshenv")
    let installBash = getenv("BASH_ENV") == nil
    let installZsh = getenv("ZDOTDIR") == nil
    var settings = [(String, String)]()
    var reset = ""
    if installBash {
      settings.append(("BASH_ENV", bash.path))
      reset += "unset BASH_ENV\n"
    }
    if installZsh {
      settings.append(("ZDOTDIR", root.path))
      reset += "unset ZDOTDIR\n"
    }
    let request = [binaryPath, "--state-dir", broker.directory.path, "_admit", host.uuidString]
      .map(quote).joined(separator: " ")
    let check = "/usr/bin/env -i PATH=/usr/bin:/bin \(request) </dev/null"
    func gate(_ variable: String) -> String {
      reset + (buildsOnly ? Self.selectiveCheck(check, variable: variable) : check + " || exit $?")
    }
    // No DEBUG trap, eval, history, stdin or argv forwarding.
    // Restore zsh's default startup location before loading the user's usual
    // .zshenv. Never replace an existing BASH_ENV or ZDOTDIR.
    let zshSource = """
      unset ZDOTDIR
      if [[ ! -o interactive && $+ZSH_EXECUTION_STRING = 1 ]]; then
        \(gate("ZSH_EXECUTION_STRING"))
      fi
      if [[ -n "$HOME" && -r "$HOME/.zshenv" ]]; then
        source "$HOME/.zshenv"
      fi
      """
    let bashSource = """
      case "$-" in
        *i*) ;;
        *c*) \(gate("BASH_EXECUTION_STRING")) ;;
      esac
      """
    do {
      if installBash { try Data(bashSource.utf8).write(to: bash, options: .withoutOverwriting) }
      if installZsh { try Data(zshSource.utf8).write(to: zsh, options: .withoutOverwriting) }
    } catch {
      try? fm.removeItem(at: root)
      throw Problem("임시 셸 설정 기록 실패")
    }
    directory = root
    startup = settings
    if !installBash { logLine("기존 BASH_ENV 유지 · Bash 자동 대기 제외") }
    if !installZsh { logLine("기존 ZDOTDIR 유지 · Zsh 자동 대기 제외") }
  }

  // Match fixed words in the source shell using its built-in case. No
  // subprocess sees the string, no arguments are re-evaluated and no user
  // executable or function is replaced. Match compound commands conservatively.
  static func selectiveCheck(_ check: String, variable: String) -> String {
    let families =
      [
        ("swift", ["build", "test"]), ("cargo", ["build", "test", "check", "bench", "clippy"]),
        ("go", ["build", "test"]),
        ("docker", ["build", "buildx build", "compose build", "compose up --build"]),
        ("cmake", ["--build"]),
        ("npm", ["test", "t", "run test", "run build", "run-script build", "run-script test"]),
        ("npx", ["jest", "vitest", "playwright", "tsc", "vite build"]),
        ("pnpm", ["exec vitest", "exec jest"]), ("vite", ["build"]),
        ("mvn", ["test", "package"]), ("gradle", ["build", "test"]),
        ("python", ["-m pytest"]), ("python3", ["-m pytest"]),
      ] + ["pnpm", "yarn", "bun"].map { ($0, ["test", "build", "run test", "run build"]) }
    let commands =
      families.flatMap { tool, verbs in verbs.map { tool + " " + $0 } }
      + ["xcodebuild", "pytest", "jest", "vitest", "playwright", "ninja", "make", "ctest", "tsc"]
    let exact = commands.map { word in
      #"*[[:space:]\;\&\|\(/\'\"]"\#(word)"[[:space:]\;\&\|\)\'\":]*"#
    }.joined(separator: "|")
    let projects =
      [
        #"*[[:space:]/]"gradlew assemble"*"#,
        #"*[[:space:]/]"gradlew build"*"#, #"*[[:space:]/]"gradlew test"*"#,
        #"*[[:space:]/]"gradlew :"*":assemble"*"#, #"*[[:space:]/]"gradlew :"*":test"*"#,
        #"*[[:space:]/]"docker compose up "*"--build"*"#,
      ]
      + ["pnpm --filter", "pnpm -C ", "pnpm --dir ", "npm --prefix ", "yarn workspace "].flatMap {
        prefix in
        ["build", "test"].map { verb in
          #"*[[:space:]/]"\#(prefix)"*" \#(verb)"[[:space:]\;\&\|:]*"#
        }
      }
    let patterns = ([exact] + projects).joined(separator: "|")
    let expression = "${\(variable)-}"
    return """
      case " \(expression) " in
        \(patterns))
          case "\(expression)" in
            *[\\;\\&\\|\\`\\$]*|*$'\\n'*) \(check) || exit $? ;;
            *\\ --help|*\\ --version|xcodebuild\\ -version|make\\ -n) ;;
            rg\\ *|grep\\ *|cat\\ *|git\\ status*|git\\ diff*|git\\ log*|git\\ show*) ;;
            *) \(check) || exit $? ;;
          esac ;;
      esac
      """
  }

  deinit { try? FileManager.default.removeItem(at: directory) }

  func scoped<T>(_ body: () throws -> T) throws -> T {
    var installed = [String]()
    defer { for name in installed { unsetenv(name) } }
    for (name, value) in startup {
      guard getenv(name) == nil, setenv(name, value, 0) == 0 else { throw Problem("셸 연결 실패") }
      installed.append(name)
    }
    return try body()
  }

  static func wait(_ broker: Broker, host: UUID, preflight: Bool = false) throws -> Int32 {
    let owner = Identity(preflight ? getpid() : getppid())
    let forest = Forest()
    guard owner.alive, let row = forest.index[owner.pid], row.key == owner,
      preflight || ["bash", "zsh"].contains(row.name)
    else { return 0 }
    let lineage = Set(forest.lineage(owner))
    let id = UUID()
    trap_cancel()
    let state: Scheduler
    do {
      // Without a boot identifier, a write could reset other sessions.
      guard !bootID.isEmpty else { throw Problem("부팅 상태 확인 불가") }
      state = try broker.turn { s, now in
        s.requestShell(host: host, owner: owner, lineage: lineage, id: id, now: now)
      }
    } catch {
      if preflight { throw error }
      // A read-only tool may see its host lease but cannot lock the ledger.
      // Never request extra permissions or try to write through another path.
      return try waitForHeadroom(
        broker, host: host, owner: owner, lineage: lineage, id: id, failure: error)
    }

    guard var job = state.jobs.first(where: { $0.id == id }) else { return 0 }
    var admitted = false
    defer { if !admitted { try? broker.release(id) } }
    var announced = false
    while job.started == nil {
      guard owner.alive, preflight || getppid() == owner.pid, cancellation() == 0 else {
        return 130
      }
      guard clock - job.queued < 120 else {
        logLine("셸 대기 120초 초과 · 실행하지 않음 · 다시 시도하세요")
        return 75
      }
      if !announced && clock - job.queued > 1 {
        logLine("새 셸 작업 대기 · " + job.reason)
        announced = true
      }
      usleep(200_000)
      job = try broker.renew(id)
    }
    if announced { logLine("셸 작업 시작") }
    if preflight {
      // The hook exits before the real command starts. Bridge that gap with
      // a short reservation, transferable if the shell also runs its gate.
      try broker.turn { state, now in
        state.jobs.removeAll { $0.id == id }
        guard state.enabled, let i = state.jobs.firstIndex(where: { $0.id == host && !$0.orphan })
        else { return }
        state.guardStarts = (state.guardStarts ?? []) + [now]
        state.jobs[i].shellApprovals = (state.jobs[i].shellApprovals ?? []) + [now]
      }
    }
    admitted = true
    return 0
  }

  private static func waitForHeadroom(
    _ broker: Broker, host: UUID, owner: Identity,
    lineage: Set<Identity>, id: UUID, failure: Error
  ) throws -> Int32 {
    let start = clock
    var announced = false
    while owner.alive && getppid() == owner.pid && cancellation() == 0 {
      let now = clock
      guard now - start < 120 else {
        logLine("셸 대기 120초 초과 · 실행하지 않음 · 다시 시도하세요")
        return 75
      }
      guard let snapshot = broker.readCurrent(shellHost: host),
        let wait = snapshot.shellPressure(
          host: host, owner: owner, lineage: lineage, id: id, now: now)
      else { throw failure }
      if !wait {
        if announced { logLine("읽기 전용 셸 · 대기 해제") }
        return 0
      }
      if !announced {
        logLine("읽기 전용 셸 · 자원 회복 대기")
        announced = true
      }
      usleep(250_000)
    }
    return 130
  }
}

extension Scheduler {
  // Evaluate the same queue and memory estimate on a disposable copy. A
  // read-only check is not a grant and never increments intervention counts.
  func shellPressure(host: UUID, owner: Identity, lineage: Set<Identity>, id: UUID, now: Double)
    -> Bool?
  {
    guard !samples.isEmpty, (0..<12).contains(now - latest.time) else { return nil }
    if !enabled { return false }
    var copy = self
    copy.requestShell(host: host, owner: owner, lineage: lineage, id: id, now: now)
    guard copy.jobs.last?.id == id else { return nil }
    copy.allocate(now: now)
    return copy.jobs.last?.started == nil
  }

  mutating func requestShell(
    host: UUID, owner: Identity, lineage: Set<Identity>, id: UUID, now: Double
  ) {
    guard enabled,
      let i = jobs.firstIndex(where: {
        $0.id == host && $0.shellHost == true && !$0.orphan
          && lineage.contains($0.owner) && $0.owner.alive
      }),
      !jobs.contains(where: { $0.shellTask == true && lineage.contains($0.owner) })
    else { return }
    handOffShell(at: i, now: now)
    jobs[i].shellChecks = (jobs[i].shellChecks ?? 0) + 1
    if !jobs[i].detached {
      jobs[i].detached = true
      jobs[i].granted = 0
      jobs[i].charge = 0
      jobs[i].reason = "시작 예약 반환 · 셸마다 배정"
    }
    let job = Lease(
      id: id, owner: owner, kind: .job, limit: 1, priority: 0,
      queued: now, touched: now, budgetRoot: jobs[i].children.first(where: lineage.contains),
      shellTask: true, minimumMiB: 768)
    jobs.append(job)
  }
}
