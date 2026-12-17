import Foundation
import Telemetry

let helpText = """
  YEOYU(여유) · 로컬 개발 자원 관리 · 기존 orm 명령과 호환
  yeoyu dashboard [--orca] | status | check | history | projects | sessions [--orca] | on | off
  yeoyu plan job|io|jest|playwright|batch [옵션] [-- 명령 인자…]  (실행 없이 예상 배정)
  yeoyu disk [--worktrees] [폴더]       (현재 폴더 또는 지정한 폴더의 익명 용량 요약)
  yeoyu connect relink <claude|codex|agy|omp> --confirm (이동한 앱에 다시 연결)
  yeoyu connect repair <claude|codex|agy|omp> --confirm (기존 검사 규칙 갱신)
  yeoyu connect status | connect enable|disable codex|claude|agy|omp --confirm (사용자 단위 훅)
  yeoyu instructions [--local]         (작업량 안내문, --local도 경로 미포함)
  yeoyu report                         (식별자 없는 자원 요약)
  yeoyu agent codex|claude|agy|gemini|opencode|copilot|aider|cursor-agent|goose|amp|omp|ollama [--workers] [--guard-shells|--guard-builds] [--claude-hooks]
  yeoyu supervise --builds-only -- 도구 [인자…] (지원하는 빌드·테스트만 대기)
  yeoyu supervise -- 도구 [인자…]       (새 Bash·Zsh 작업마다 자동 대기)
  yeoyu guard -- 실행파일 [인자…]       (현재 명령의 하위 빌드 조절)
  yeoyu chain -- swift build ::: swift test (성공한 단계 다음에만 재배정)
  yeoyu build [옵션] -- swift build       (Swift·Cargo·npm·pnpm 빌드와 테스트)
  yeoyu plan build -- cargo test        (예약 없이 빌드 예상)
  yeoyu doctor [--probe|--priority|--runtimes|--connections] | explain                (세션 빌드 진단 · 로컬 요약)
  yeoyu agents                       (기본 경로의 CLI 설치 여부)
  yeoyu effect                         (실행 중인 앱의 익명 조절 통계)
  yeoyu policy                         (실행 중인 앱의 자원 정책)
  yeoyu codex-shell-enable | codex-shell-disable | agy-shell-enable | agy-shell-disable
  yeoyu agent omp --protect-all (하위 작업 및 모든 셸 호출 사전 확인)
  yeoyu agy-protect-enable | agy-protect-disable | agent omp --protect
  yeoyu codex-protect-enable | codex-protect-disable   (하위 에이전트 보호)
  yeoyu claude-protect-enable | claude-protect-disable (Git 프로젝트, Claude Code /hooks에서 확인)
  yeoyu agent claude --plugin          (앱 내장 플러그인을 이번 세션에만 사용)
  yeoyu agent claude --protect         (이번 세션에서 하위 에이전트·빌드 보호)
  yeoyu claude-settings | codex-hooks | agy-hooks
  yeoyu agy-enable | agy-disable       (해당 프로젝트 Git 루트에서만)
  yeoyu codex-enable | codex-disable   (해당 프로젝트 Git 루트에서만)
  yeoyu run [job|io] [옵션] -- 명령 인자…   (시작만 조절)
  yeoyu run light -- 명령 인자…             (예약 없이 실행)
  yeoyu run jest|playwright [옵션] -- [인자…] [::: 다음 인자…]
  yeoyu batch [옵션] -- 명령 인자… ::: 명령 인자…
  yeoyu request --pid PID [--id UUID] [옵션]
  yeoyu renew UUID [--boundary] | release UUID
  옵션  --max N  --priority -2…2  --timeout 초  --session orca_session_id:UUID [--notify]
  --memory-mib N  자동 조절 중 작업 1개당 최소 예약량 (MiB, 실제 사용량 제한 아님)
  --session은 선택 연동입니다. --notify도 미리보기만 표시합니다.
  기본 대기 120초 · 갱신 주기 5초 권장 · 갱신 없이 18초 후 회수
  """
func main() throws -> Int32 {
  var args = Array(CommandLine.arguments.dropFirst())
  var broker = Broker()
  if args.first == "--state-dir" && args.count > 2 {
    broker.directory = URL(fileURLWithPath: args[1], isDirectory: true)
    args.removeFirst(2)
  }
  let action = args.isEmpty ? "dashboard" : args.removeFirst()
  switch action {
  case "dashboard":
    let capture =
      [
        "--capture", "--capture-analysis", "--capture-tools", "--capture-orca",
        "--capture-diagnostics", "--capture-disk",
      ].contains(
        args.first ?? "")
      ? args.dropFirst().first : nil
    guard args.isEmpty || args == ["--orca"] || (capture != nil && args.count == 2) else {
      throw Problem(helpText)
    }
    try launch(
      broker, capture: capture, useOrca: args == ["--orca"],
      analysis: args.first == "--capture-analysis", tools: args.first == "--capture-tools",
      orcaPane: args.first == "--capture-orca", diagnostics: args.first == "--capture-diagnostics",
      disk: args.first == "--capture-disk")
  case "disk":
    let peers = args.first == "--worktrees"
    if peers { args.removeFirst() }
    guard args.count <= 1, args.first?.hasPrefix("-") != true else { throw Problem(helpText) }
    let path = args.first ?? FileManager.default.currentDirectoryPath
    let report = DiskScanner().scan([path], includePeers: peers)
    guard !report.folders.isEmpty else { throw Problem("측정 가능한 로컬 폴더를 지정하세요.") }
    try json(report.summary)
  case "instructions":
    guard args.isEmpty || args == ["--local"] else { throw Problem(helpText) }
    print(AgentAdvice.reduce.message)
  case "_priority":
    guard args.isEmpty, same_parent_executable() != 0 else { return 64 }
    PriorityOwner.serve()
  case "connect":
    guard broker.directory == Broker.defaultDirectory else { throw Problem(helpText) }
    if args == ["status"] {
      try printObject(
        Dictionary(
          uniqueKeysWithValues: GuardSource.allCases.map {
            ($0.rawValue, UserGuard(source: $0).status())
          }))
    } else {
      guard args.count == 3, ["enable", "disable", "repair", "relink"].contains(args[0]),
        let source = GuardSource(rawValue: args[1]), args[2] == "--confirm"
      else { throw Problem("사용자 설정 변경은 명시적인 --confirm이 필요합니다.") }
      let item = UserGuard(source: source)
      try item.apply(
        enable: args[0] != "disable", repair: args[0] == "repair", relink: args[0] == "relink")
      print(item.status())
    }
  case "effect":
    guard args.isEmpty else { throw Problem(helpText) }
    let state = ResourcePolicy.monitoredState(broker)
    let policy = ResourcePolicy(state, now: clock)
    let stats = state?.relief
    let fresh = stats.map { (0..<12).contains(clock - $0.sample) } ?? false
    var report: [String: Any] = [
      "monitor": fresh, "policy": policy.mode, "guardAllows": state?.guardAllows ?? 0,
      "guardHolds": state?.guardHolds ?? 0,
      "repeatedClaudeHolds": state?.repeatedClaudeHolds ?? 0,
      "claudeRechecks": [
        "allows": state?.claudeRechecks?.allows ?? 0, "holds": state?.claudeRechecks?.holds ?? 0,
      ],
      "guardResults": try JSONSerialization.jsonObject(
        with: JSONEncoder().encode(state?.guardResults ?? [:])),
    ]
    if let state, fresh {
      report["interventions"] = try JSONSerialization.jsonObject(
        with: JSONEncoder().encode(state.intervention ?? InterventionTotals()))
      if let history = state.pressureHistory {
        report["episodes"] = [
          "swap": history.swap.count, "growing": history.growing.count,
          "overload": history.overload.count, "suspectedLeaks": history.leaks.count,
          "overBudget": state.budgets?.filter { $0.exceeded }.count ?? 0,
        ]
      }
      report["memory"] =
        [
          "agentMiB": Int(state.outlook?.agentsMiB ?? 0),
          "burstRisk": state.burstRisk, "growingTrees": state.outlook?.growing ?? 0,
          "growthMiBps": Int(state.outlook?.growthMiBps ?? 0),
          "reservedForGrowthMiB": Int(state.growthReserve),
          "preflightMiB": Int(state.guardMiB), "preflightSlots": state.guardSlots,
          "availableMiB": Int(state.remainingMiB), "holding": state.memoryHold,
        ] as [String: Any]
      let hosts = state.shellConnections
      let checks: [String: Int] = [
        "confirmed": hosts.confirmed,
        "sessions": hosts.sessions,
        "started": state.shellStarted ?? 0, "delayed": state.shellDelayed ?? 0,
        "waiting": state.jobs.filter { $0.shellTask == true && $0.started == nil }.count,
      ]
      report["shells"] = checks
    }
    if let stats, fresh {
      report["workers"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(stats))
    }
    try printObject(report)
  case "policy":
    guard args.isEmpty else { throw Problem(helpText) }
    try json(ResourcePolicy.current(broker))
  case "protect":
    guard args.count == 1,
      [
        "agent", "build", "agy", "omp", "agy-shell", "omp-shell", "codex-build", "codex-agent",
        "claude-build", "claude-single-build", "claude-agent",
      ].contains(args[0])
    else { return 0 }
    let policy = ResourcePolicy.current(
      broker, event: args[0].hasSuffix("build") || args[0].hasSuffix("-shell") ? "build" : "agent",
      source: GuardSource(rawValue: String(args[0].prefix { $0 != "-" })),
      cachedClaude: args[0] == "claude-build", waitForStart: args[0] == "claude-single-build")
    if let reply = policy.response {
      let reason = policy.guidance
      if args[0].hasPrefix("agy") {
        try printObject(["decision": "deny", "reason": reason])
      } else if args[0].hasPrefix("omp") {
        try printObject(["block": true, "reason": reason])
      } else {
        try printObject(reply)
      }
    }
  case "claude-plugin-hooks": try printObject(protectionSettings(codex: false, plugin: true))
  case "claude-protect-enable", "claude-protect-disable", "codex-shell-enable",
    "codex-shell-disable", "agy-shell-enable", "agy-shell-disable",
    "codex-protect-enable", "codex-protect-disable", "agy-protect-enable", "agy-protect-disable":
    guard args.isEmpty else { throw Problem(helpText) }
    print(
      try projectHooks(
        action.hasPrefix("agy") ? .agy : action.hasPrefix("claude") ? .claude : .codex,
        enable: action.hasSuffix("-enable"),
        protection: true, includeShell: action.contains("-shell-")))
  case "report":
    guard args.isEmpty else { throw Problem(helpText) }
    try json(ResourceReport(broker.turn()))
  case "_build": return try BuildScope.route(args, broker: broker)
  case "doctor":
    if args == ["--connections"] {
      var forest = Forest()
      forest.recognizeWrappers(broker.readCurrent()?.jobs ?? [])
      try json(ConnectionTarget.counts(ConnectionTarget.discover(forest)))
      return 0
    }
    if args == ["--runtimes"] {
      var forest = Forest()
      forest.recognizeWrappers(broker.readCurrent()?.jobs ?? [])
      let tools = forest.index.values.compactMap { $0.launchedAgent?.rawValue }
      try json(Dictionary(grouping: tools, by: { $0 }).mapValues { $0.count })
      return 0
    }
    if args == ["--priority"] {
      try LiveRelief.probe()
      return 0
    }
    guard args.isEmpty || args == ["--probe"] else { throw Problem(helpText) }
    if args.isEmpty {
      try json(BuildDiagnostics(try broker.turn(preview: true)))
    } else {
      try BuildScope.probe()
      try printObject(["pathProbe": true, "simulatedPlan": true])
    }
  case "explain": print(try broker.turn(preview: true).explanation)
  case "_prebuild":
    guard args.count == 1, let host = UUID(uuidString: args[0]) else { return 0 }
    if let status = try? ShellAdmission.wait(broker, host: host, preflight: true), status != 0 {
      try printObject([
        "hookSpecificOutput": [
          "hookEventName": "PreToolUse", "permissionDecision": "deny",
          "permissionDecisionReason": "YEOYU · 대기 종료. 여유가 생기면 다시 시도하세요.",
        ]
      ])
    }
  case "_admit":
    guard args.count == 1 else { return 64 }
    let host = try identifier(args[0])
    do {
      return try ShellAdmission.wait(broker, host: host)
    } catch {
      // A tool sandbox can deny access to the ledger. Never require the user
      // to relax it or make an unrelated shell command fail in that case.
      logLine("셸 배정기를 사용할 수 없어 이번 요청은 통과합니다.")
      return 0
    }
  case "supervise":
    let selective = args.first == "--builds-only"
    let command = Array(args.dropFirst(selective ? 1 : 0))
    guard command.first == "--", command.count > 1 else { throw Problem(helpText) }
    var options = try Options(command, split: false)
    options.buildsOnly = selective
    options.guardShells = true
    options.workerDefaults = true
    try BuildScope.leave()
    return try Runner(broker: broker, kind: .job, options: options).execute()
  case "guard":
    guard args.first == "--", args.count > 1 else { throw Problem(helpText) }
    var options = try Options(args, split: false)
    options.autoBuilds = true
    return try Runner(broker: broker, kind: .job, options: options).execute()
  case "chain":
    try BuildScope.leave()
    let opts = try Options(args)
    guard !opts.commands.isEmpty else { throw Problem(helpText) }
    let steps = try opts.commands.map { command -> Options in
      var step = opts
      step.commands = [command]
      try step.selectBuild()
      return step
    }
    for step in steps {
      let result = try Runner(broker: broker, kind: .job, options: step).execute()
      if result != 0 { return result }
    }
    return 0
  case "build":
    try BuildScope.leave()
    var options = try Options(args, split: false)
    try options.selectBuild()
    return try Runner(broker: broker, kind: .job, options: options).execute()
  case "plan":
    let build = args.first == "build"
    if build { args[0] = "job" }
    guard !args.isEmpty, let kind = Kind(rawValue: args.removeFirst()), kind != .manual else {
      throw Problem(helpText)
    }
    var opts = try Options(args, split: kind == .batch)
    if build { try opts.selectBuild() }
    guard opts.session == nil else { throw Problem("미리보기에는 세션을 지정할 수 없습니다.") }
    let count =
      opts.build?.parallel == true
      ? cores
      : kind == .job || kind == .io
        ? 1
        : kind == .batch && !opts.commands.isEmpty ? opts.commands.count : cores
    let snapshot = try broker.turn(preview: true)
    let request = opts.lease(kind, count: count)
    try json(snapshot.forecast(request, now: request.queued))
  case "status": try json(broker.turn())
  case "check":
    let s = try broker.turn()
    try printObject([
      "enabled": s.enabled, "capacity": s.capacity, "reserved": s.reserved, "waiting": s.waiting,
      "memoryMiB": Int(s.remainingMiB),
      "reason": s.reason,
    ])
  case "history": try json(broker.turn().decisions ?? [])
  case "sessions", "projects":
    let useOrca =
      action == "sessions"
      && (args == ["--orca"]
        || (args.isEmpty && broker.directory.lastPathComponent == "OrcaResources"))
    let catalog = useOrca ? OrcaAdapter.snapshot() : nil
    let forest = Forest()
    let state = try broker.turn()
    let report = ProjectMap(adapter: catalog).annotate(
      forest.groups(roots: state.roots), forest: forest, state: state)
    let trees = report.filter(\.development)
    let sessions = action == "projects" ? ProjectMap.totals(trees) : trees
    let rows: [[String: Any]] = sessions.map { g in
      [
        "agent": g.name, "pid": g.id.pid, "processes": g.count, "rssMiB": Int(g.rss),
        "mode": g.managed ? "자동 조절" : "관찰", "support": g.mode, "project": g.link.project,
        "roots": max(1, g.rootCount), "managedRoots": g.managed ? 1 : g.managedCount,
        "worktree": g.link.project, "evidence": g.link.evidence, "shortID": g.link.shortID ?? "",
      ]
    }
    if action == "projects" {
      try printObject(["projects": rows])
    } else {
      try printObject([
        "sessions": rows, "orcaPanes": catalog?.terminals.count ?? 0,
        "localAgents": catalog?.agents.count ?? 0,
      ])
    }
  case "on", "off":
    try broker.turn { s, _ in s.enabled = action == "on" }
    print(action == "on" ? "자동 조절 켬" : "자동 조절 끔")
  case "request":
    let opts = try Options(args, manual: true)
    try json(broker.request(opts.lease(.manual, count: cores, manual: true)))
  case "renew", "release":
    guard let first = args.first else { throw Problem("예약 UUID가 필요합니다.") }
    let id = try identifier(first)
    if action == "renew" {
      try json(broker.renew(id, boundary: args.dropFirst().first == "--boundary"))
    } else {
      try broker.release(id)
    }
  case "agents":
    try printObject(
      Dictionary(uniqueKeysWithValues: AgentTool.allCases.map { ($0.rawValue, $0.find() != nil) }))
  case "agent": return try AgentTool.run(args, broker: broker)
  case "claude-settings": try printObject(settings())
  case "codex-hooks": try printObject(settings(codex: true))
  case "agy-hooks": try printObject(agyHooks())
  case "codex-enable", "codex-disable", "agy-enable", "agy-disable":
    guard args.isEmpty else { throw Problem(helpText) }
    print(
      try projectHooks(action.hasPrefix("agy") ? .agy : .codex, enable: action.hasSuffix("-enable"))
    )
  case "hook": try? hook(args.first ?? "", broker: broker)
  case "run", "batch":
    try BuildScope.leave()
    if action == "run" && args.first == "light" && args.count > 2 && args[1] == "--" {
      var raw = args.dropFirst(2).map { strdup($0) } + [nil]
      let file = raw[0]!
      execvp(file, &raw)
      throw Problem("가벼운 작업 실행 실패")
    }
    if action == "run", args.first?.hasPrefix("--") == true { args.insert("job", at: 0) }
    guard action == "batch" || !args.isEmpty,
      let kind = Kind(rawValue: action == "batch" ? "batch" : args.removeFirst()), kind != .manual
    else { throw Problem(helpText) }
    return try Runner(
      broker: broker, kind: kind, options: Options(args, split: ![.job, .io].contains(kind))
    ).execute()
  case "--help", "help", "-h": print(helpText)
  default: throw Problem(helpText)
  }
  return 0
}

do { exit(try main()) } catch {
  logLine(String(describing: error))
  exit(75)
}
