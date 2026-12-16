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
    return !handled && s.streak >= 2 && now >= nextLookup && wall - lastAttempt >= 600
  }

  static func candidates(_ places: [AgentPlace]) -> [ChatTarget] {
    let grouped = Dictionary(grouping: places, by: \.uuid)
    let eligible = places.compactMap { p -> ChatTarget? in
      guard p.state == "working", grouped[p.uuid]?.count == 1 else { return nil }
      return ChatTarget(p)
    }.sorted { $0.id.uuidString < $1.id.uuidString }
    return Array(eligible.prefix(3))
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
      이 Mac의 부하가 두 번 연속 높으면 현재 작업 중인 로컬 채팅 최대 3곳에 새 빌드와 테스트 보류를 요청합니다. 5분 안에 안정되면 여전히 작업 중인 같은 채팅에만 재개를 요청합니다.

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
    guidance.status = enabled ? "부하가 높아지면 작업 중인 채팅을 찾습니다." : ""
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
    let revision = guidance.revision
    guidance.automatic.nextLookup = now + 45
    guard adviceService.running() else {
      guidance.status = "Orca 실행 대기 중"
      return
    }
    guidance.automatic.checking = true
    let service = adviceService
    DispatchQueue.global(qos: .utility).async {
      let matches = (try? service.read()).map(AutomaticAdvice.candidates)
      DispatchQueue.main.async { [weak self] in
        guard let self, self.guidance.revision == revision else { return }
        self.guidance.automatic.checking = false
        guard let matches else {
          self.guidance.status = "Orca 연결을 확인할 수 없습니다."
          return
        }
        guard !matches.isEmpty else {
          self.guidance.status = "최근 확인 · 작업 중인 로컬 채팅 없음"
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
