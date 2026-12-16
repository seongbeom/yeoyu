import Foundation
import Telemetry

struct AgentPlace: Decodable {
  let kind: String
  let agent: String
  let paneKey: String
  let worktreeId: String
  let orcaSessionId: String?
  var state: String? = nil
  var path: String? {
    guard let split = worktreeId.range(of: "::/") else { return nil }
    return String(worktreeId[worktreeId.index(before: split.upperBound)...])
  }
  var uuid: UUID? { orcaSessionId.flatMap(UUID.init(uuidString:)) }
  var short: String? {
    guard let value = orcaSessionId, value.count >= 8,
      value.allSatisfy({ $0.isLetter || $0.isNumber || "-_:".contains($0) })
    else { return nil }
    return String(value.suffix(8))
  }
}

struct TerminalBinding {
  let root: Identity
  let pane: String
  let worktree: String
}
struct OrcaAdapter {
  var agents = [AgentPlace]()
  var terminals = [TerminalBinding]()
  var sampled = 0.0
  var observed: Set<Identity>?
  static let executable = "/Applications/Orca.app/Contents/Resources/bin/orca"

  // Raw CLI stdout is connected directly to a streaming field allowlist,
  // never a file, Swift buffer, log or the broker. No agent read/show calls.
  static func metadata(_ args: [String], _ filter: String) throws -> Data {
    guard access(executable, X_OK) == 0, access("/usr/bin/jq", X_OK) == 0 else {
      throw Problem("Orca 미연결")
    }
    let task = Process()
    let redactor = Process()
    let pipe = Pipe()
    let output = Pipe()
    task.executableURL = URL(fileURLWithPath: executable)
    task.arguments = args + ["--environment", "local", "--json"]
    task.standardOutput = pipe
    redactor.executableURL = URL(fileURLWithPath: "/usr/bin/jq")
    redactor.arguments = ["--stream", "-nc", filter]
    redactor.standardInput = pipe
    redactor.standardOutput = output
    for process in [task, redactor] { process.standardError = FileHandle.nullDevice }
    task.standardInput = FileHandle.nullDevice
    try redactor.run()
    do { try task.run() } catch {
      pipe.fileHandleForWriting.closeFile()
      throw error
    }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    redactor.waitUntilExit()
    task.waitUntilExit()
    guard task.terminationStatus == 0 && redactor.terminationStatus == 0 else {
      throw Problem("Orca 미연결")
    }
    return data
  }
  static func readAgents() throws -> [AgentPlace] {
    let bytes = try metadata(
      ["agent", "list"],
      #"""
      reduce inputs as $e ({}; ($e[0]) as $k |
      if ($e|length)==2 and $k==["result","truncated"] then .cut=$e[1]
      elif ($e|length)==2 and ($k|length)==4 and $k[:2]==["result","agents"]
      and (["hostId","kind","state","agent","worktreeId","paneKey","orcaSessionId"]|index($k[3]))!=null
      then .rows[$k[2]|tostring][$k[3]]=$e[1] else . end)
      | if .cut==false then [.rows[]? | select(.hostId=="local" and .worktreeId and .paneKey and .agent and .kind)] else [] end
      """#)
    return try JSONDecoder().decode([AgentPlace].self, from: bytes)
  }
  static func readTerminals(_ before: Forest) throws -> [TerminalBinding] {
    struct Pane: Decodable {
      let pid: pid_t
      let paneKey: String
      let worktreeId: String
    }
    let bytes = try metadata(
      ["diagnostics", "memory"],
      #"""
      reduce inputs as $e ({}; ($e[0]) as $k |
      if ($e|length)==2 and $k[:2]==["result","worktrees"] then
        if $k[3]=="worktreeId" then .[$k[2]|tostring].id=$e[1]
        elif $k[3]=="sessions" and ($k[5]=="paneKey" or $k[5]=="pid") then
         .[$k[2]|tostring].panes[$k[4]|tostring][$k[5]]=$e[1]
        else . end else . end)
      | [.[] as $w | $w.panes[]? | select(.paneKey and .pid and $w.id) | {pid,paneKey,worktreeId:$w.id}]
      """#)
    let after = Forest()
    return try JSONDecoder().decode([Pane].self, from: bytes).compactMap { p in
      // The login PID may belong to root. Require one unchanged
      // user-owned shell directly under it on both sides of the sweep.
      let children = before.index.values.filter { $0.parent == p.pid }
      guard let key = before.index[p.pid]?.key ?? (children.count == 1 ? children.first?.key : nil),
        let live = after.index[key.pid], live.key == key,
        key.pid == p.pid || live.parent == p.pid
      else { return nil }
      return TerminalBinding(root: key, pane: p.paneKey, worktree: p.worktreeId)
    }
  }
  static func snapshot() -> OrcaAdapter {
    let before = Forest()
    guard before.index.values.contains(where: { $0.name == "Orca" }),
      let places = try? readAgents(), !places.isEmpty
    else { return OrcaAdapter() }
    let terminals = (try? readTerminals(before)) ?? []
    let observed = Set(before.index.values.filter { $0.label != nil && $0.key.alive }.map(\.key))
    return OrcaAdapter(agents: places, terminals: terminals, sampled: clock, observed: observed)
  }

  func match(
    _ key: Identity, provider: String, cwd: String?, forest: Forest, peers: [Identity: String]
  ) -> Association {
    if let observed, !observed.contains(key) {
      return Association(project: ProjectMap.label(cwd), evidence: "세션 미확인")
    }
    let chain = forest.lineage(key)
    let bindings = terminals.filter { chain.contains($0.root) }
    if bindings.count == 1, let t = bindings.first {
      let candidates = agents.filter {
        $0.kind == "terminal" && $0.paneKey == t.pane && $0.worktreeId == t.worktree
          && $0.agent == provider
      }
      let roots = forest.index.values.filter {
        $0.label?.lowercased() == provider && forest.lineage($0.key).contains(t.root)
      }
      if candidates.count == 1, let a = candidates.first, let path = a.path, roots.count == 1,
        roots.first?.key == key,
        terminals.filter({ $0.pane == t.pane }).count == 1
      {
        if let cwd, cwd != path {
          return Association(project: ProjectMap.label(cwd), evidence: "경로 불일치")
        }
        return Association(
          project: ProjectMap.label(path), evidence: a.short == nil ? "터미널 확인" : "세션 확인",
          shortID: a.short
        )
      }
    }
    guard let cwd else { return Association() }
    let candidates = agents.filter { $0.agent == provider && $0.path == cwd }
    let siblings = peers.filter {
      $0.value == cwd && forest.index[$0.key.pid]?.label?.lowercased() == provider
    }
    let unambiguous = candidates.count == 1 && siblings.count == 1 && bindings.isEmpty
    return Association(
      project: ProjectMap.label(cwd), evidence: unambiguous ? "세션 추정" : "세션 미확인",
      shortID: unambiguous ? candidates.first?.short : nil)
  }

  // Never promote an inference into an alert destination. A user-supplied
  // ID must identify one local chat in the worktree of this invocation.
  func confirmed(_ target: UUID, cwd: String) -> Bool {
    let found = agents.filter { $0.uuid == target }
    guard found.count == 1, let a = found.first, a.kind == "chat", a.path == cwd else {
      return false
    }
    return agents.filter { $0.kind == "chat" && $0.path == cwd && $0.agent == a.agent }.count == 1
  }

}
