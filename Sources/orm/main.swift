import Foundation
import Telemetry

let helpText = """
  YEOYU(여유) · 로컬 개발 자원 관리 · 기존 orm 명령과 호환
  yeoyu dashboard [--orca] | status | check | history | projects | sessions [--orca] | on | off
  yeoyu plan job|io|jest|playwright|batch [옵션] [-- 명령 인자…]  (실행 없이 예상 배정)
  yeoyu disk [--worktrees] [폴더]       (현재 폴더 또는 지정한 폴더의 익명 용량 요약)
  yeoyu instructions [--local]         (에이전트 지시문, --local은 앱 경로 포함)
  yeoyu report                         (식별자 없는 자원 요약)
  yeoyu agent codex|claude|agy|gemini|opencode|copilot|aider|cursor-agent [--auto-builds] [--claude-hooks]
  yeoyu guard -- 실행파일 [인자…]       (현재 명령의 하위 빌드 조절)
  yeoyu chain -- swift build ::: swift test (성공한 단계 다음에만 재배정)
  yeoyu build [옵션] -- swift build       (Swift·Cargo·npm·pnpm 빌드와 테스트)
  yeoyu plan build -- cargo test        (예약 없이 빌드 예상)
  yeoyu doctor [--probe] | explain                (세션 빌드 진단 · 로컬 요약)
  yeoyu agents                       (기본 경로의 CLI 설치 여부)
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
    print(AgentInstructions.make(path: args.isEmpty ? nil : binaryPath))
  case "report":
    guard args.isEmpty else { throw Problem(helpText) }
    try json(ResourceReport(broker.turn()))
  case "_build": return try BuildScope.route(args, broker: broker)
  case "doctor":
    guard args.isEmpty || args == ["--probe"] else { throw Problem(helpText) }
    if args.isEmpty {
      try json(BuildDiagnostics(try broker.turn(preview: true)))
    } else {
      try BuildScope.probe()
      try printObject(["pathProbe": true, "simulatedPlan": true])
    }
  case "explain": print(try broker.turn(preview: true).explanation)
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
