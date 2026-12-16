import AppKit

// The cooldown survives relaunch. No session identifiers or message content
// leave memory. Use wall clock for persistence and uptime for sample freshness.
struct AutomaticAdvice {
  static let setting = "adviseWorkingChats"
  static let cooldown = "lastAdviceAttempt"
  var enabled = false
  var checking = false
  var handled = false
  var lastAttempt: Double = 0
  var nextLookup: Double = 0

  mutating func shouldLookup(_ s: Scheduler, now: Double, wall: Double) -> Bool {
    guard enabled, s.enabled, !checking, !s.samples.isEmpty, (0..<10).contains(now - s.latest.time)
    else { return false }
    if s.calm >= 3 { handled = false }
    // Give local reservations two extra samples to relieve ordinary pressure.
    let threshold = s.waiting > 0 && s.critical < 2 ? 4 : 2
    return !handled && s.streak >= threshold && now >= nextLookup && wall - lastAttempt >= 600
  }

  static func candidates(_ places: [AgentPlace], work: [BusyTool]) -> [ChatTarget] {
    let grouped = Dictionary(grouping: places, by: \.uuid)
    let working = places.filter { $0.kind == "chat" && $0.state == "working" }
    var scores = [UUID: Double]()
    var targets = [UUID: ChatTarget]()
    for item in work {
      let matches = working.filter { place in
        guard let path = place.path, path != "/" else { return false }
        return item.directory == path || item.directory.hasPrefix(path + "/")
      }
      guard matches.count == 1, let place = matches.first, grouped[place.uuid]?.count == 1,
        let target = ChatTarget(place)
      else { continue }
      scores[target.id, default: 0] += item.cpu
      targets[target.id] = target
    }
    let ordered = targets.values.sorted {
      let a = scores[$0.id] ?? 0
      let b = scores[$1.id] ?? 0
      return a == b ? $0.id.uuidString < $1.id.uuidString : a > b
    }
    return Array(ordered.prefix(3))
  }
}

// Scoped to the live sample. Never send process metadata with the request.
// Reject a busy terminal merely sharing a directory with an Orca chat.
struct BusyTool {
  let directory: String
  let cpu: Double
  static func measure(
    _ forest: Forest, previous: Forest?, interval: Double, roots: [Identity: String],
    directory: (Identity) -> String? = { ProjectMap().workingDirectory(for: $0) }
  ) -> [Self] {
    guard interval > 0, interval < 10 else { return [] }
    return forest.index.values.compactMap { row in
      guard row.tool, let cpu = row.cpu(since: previous, interval: interval),
        cpu >= 50 || (cpu >= 20 && (row.footprint ?? row.rss) >= 1024)
      else { return nil }
      let chain = forest.lineage(row.key)
      guard !chain.contains(where: { roots[$0] != nil }),
        chain.contains(where: { forest.index[$0.pid]?.name == "Orca" }),
        chain.contains(where: {
          let label = forest.index[$0.pid]?.label
          return label != nil && label != "Orca"
        }),
        let path = directory(row.key)
      else { return nil }
      return BusyTool(directory: path, cpu: cpu)
    }
  }
}

struct AdviceService {
  var running: () -> Bool = {
    NSWorkspace.shared.runningApplications.contains {
      $0.executableURL?.lastPathComponent == "Orca"
    }
  }
  var read: () throws -> [AgentPlace] = OrcaAdapter.readAgents
  var deliver: ([String]) -> Bool = OrcaAdapter.deliver
}

extension Monitor {
  func restoreAutomatic() {
    guard !capture, broker.directory == Broker.defaultDirectory,
      Bundle.main.bundleIdentifier == "local.yeoyu.monitor"
    else { return }
    guidance.automatic.enabled = UserDefaults.standard.bool(forKey: AutomaticAdvice.setting)
    guidance.automatic.lastAttempt = UserDefaults.standard.double(forKey: AutomaticAdvice.cooldown)
  }

  func toggleAutomatic() {
    guard !capture else { return }
    if guidance.automatic.enabled {
      setAutomatic(false)
      return
    }
    guard scheduler.enabled else { return }
    let alert = NSAlert()
    alert.messageText = "작업 중인 Orca 채팅에 자동으로 안내할까요?"
    alert.informativeText = """
      부하가 지속되면 사용량이 큰 개발 도구와 같은 작업 폴더에서 실행 중인 로컬 채팅 최대 3곳에 새 빌드와 테스트 보류를 요청합니다. 5분 안에 안정되면 여전히 작업 중인 같은 채팅에만 재개를 요청합니다.

      모든 프로젝트와 앞으로 열 채팅에 적용됩니다. 채팅의 작업이 부하의 원인인지는 알 수 없습니다. 모델 호출과 비용이 발생할 수 있습니다. 명령과 답변은 읽지 않습니다.

      한 번 안내하면 최소 10분간 새 안내를 쉬고, 앱을 다시 열어도 설정을 유지합니다. 메뉴에서 언제든지 끌 수 있습니다. 기존 개별 예약은 해제됩니다.
      """
    alert.addButton(withTitle: "자동 안내 켜기")
    alert.addButton(withTitle: "취소")
    NSApp.activate(ignoringOtherApps: true)
    if alert.runModal() == .alertFirstButtonReturn && scheduler.enabled { setAutomatic(true) }
  }

  func setAutomatic(_ enabled: Bool) {
    guard !capture else { return }
    guidance.stop()
    guidance.automatic.enabled = enabled
    guidance.status = enabled ? "부하가 높을 때만 관련 작업 폴더를 확인합니다." : ""
    if broker.directory == Broker.defaultDirectory
      && Bundle.main.bundleIdentifier == "local.yeoyu.monitor"
    {
      UserDefaults.standard.set(enabled, forKey: AutomaticAdvice.setting)
    }
  }

  func findWorkingChats(_ s: Scheduler, now: Double) {
    guard guidance.automatic.shouldLookup(s, now: now, wall: Date().timeIntervalSince1970) else {
      return
    }
    let activity = busyTools
    guard !activity.isEmpty else {
      guidance.status = "최근 확인 · 부하가 큰 연동 작업 없음"
      return
    }
    let revision = guidance.revision
    guidance.automatic.nextLookup = now + 45
    guard adviceService.running() else {
      guidance.status = "Orca 실행 대기 중"
      return
    }
    guidance.automatic.checking = true
    let service = adviceService
    DispatchQueue.global(qos: .utility).async {
      let matches = (try? service.read()).map { AutomaticAdvice.candidates($0, work: activity) }
      DispatchQueue.main.async { [weak self] in
        guard let self, self.guidance.revision == revision else { return }
        self.guidance.automatic.checking = false
        guard let matches else {
          self.guidance.status = "Orca 연결을 확인할 수 없습니다."
          return
        }
        guard !matches.isEmpty else {
          self.guidance.status = "최근 확인 · 대상이 명확한 채팅 없음"
          return
        }
        let state = self.scheduler
        let stamp = Date().timeIntervalSince1970
        guard self.guidance.automatic.enabled, state.enabled, state.streak >= 2,
          (0..<10).contains(clock - state.latest.time), clock - now < 30
        else { return }
        self.guidance.automatic.handled = true
        self.guidance.automatic.lastAttempt = stamp
        if self.broker.directory == Broker.defaultDirectory {
          UserDefaults.standard.set(stamp, forKey: AutomaticAdvice.cooldown)
        }
        for target in matches {
          self.guidance.cycles[target.id] = GuidanceCycle(target: target, armed: clock)
        }
        self.assess(state, now: clock)
      }
    }
  }
}
