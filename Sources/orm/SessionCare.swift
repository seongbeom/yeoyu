import AppKit
import Telemetry
import UserNotifications

/// Keep notification payloads free of names, paths and process IDs. One
/// notification per sustained episode, coalesced across simultaneous trees.
struct AlertEpisodes {
  private var active = Set<Identity>()
  private var growing = Set<String>()
  mutating func changes(_ report: WatchReport, growth: Set<String>) -> (Int, Int) {
    let next = Set(report.trees.filter { $0.warning != nil }.map(\.id))
    let result = (next.subtracting(active).count, growth.subtracting(growing).count)
    active = next
    growing = growth
    return result
  }
}

@MainActor final class SessionCare: ObservableObject {
  @Published private(set) var cleanup = IdleCleanup()
  @Published private(set) var paused: Bool
  @Published private(set) var notifications: Bool
  @Published private(set) var log: [String]
  @Published private(set) var message = ""
  @Published private(set) var finished = [String]()
  private var previous = [Identity: String]()
  private var episodes = AlertEpisodes()
  private let defaults: UserDefaults
  private var permission = UUID()

  init(_ defaults: UserDefaults = .standard) {
    self.defaults = defaults
    paused = defaults.bool(forKey: "PauseOrphanCleanup")
    notifications = defaults.bool(forKey: "NotifyResourceEpisodes")
    log = defaults.stringArray(forKey: "SessionActionCounts") ?? []
  }

  func setPaused(_ value: Bool) {
    paused = value
    defaults.set(value, forKey: "PauseOrphanCleanup")
    cleanup.resetTimers()
  }

  func setNotifications(_ on: Bool) {
    permission = UUID()
    let token = permission
    if !on {
      notifications = false
      defaults.set(false, forKey: "NotifyResourceEpisodes")
      message = ""
      return
    }
    guard Bundle.main.bundleIdentifier == "local.yeoyu.monitor" else {
      message = "앱에서 알림을 켜세요."
      return
    }
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) {
      [weak self] allowed, _ in
      Task { @MainActor in
        guard let self, self.permission == token else { return }
        self.notifications = allowed
        self.defaults.set(allowed, forKey: "NotifyResourceEpisodes")
        self.message = allowed ? "새 주의가 발생할 때 한 번 알립니다." : "시스템 설정에서 YEOYU 알림 허용을 확인하세요."
      }
    }
  }

  func observe(
    _ report: WatchReport, forest: Forest, growth: Set<String>, now: Double, enabled: Bool
  ) {
    let delta = episodes.changes(report, growth: growth)
    if notifications, delta.0 + delta.1 > 0, Bundle.main.bundleIdentifier == "local.yeoyu.monitor" {
      let content = UNMutableNotificationContent()
      content.title = "YEOYU · 자원 사용량 주의"
      content.body = "기준 초과 \(delta.0)개 · 폴더 급증 \(delta.1)개. 에이전트 탭에서 확인하세요."
      UNUserNotificationCenter.current().add(
        UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
      ) { [weak self] error in
        if error != nil { Task { @MainActor in self?.message = "알림 전달 실패 · 시스템 설정을 확인하세요." } }
      }
    }
    let live = Dictionary(
      uniqueKeysWithValues: report.trees.compactMap { tree -> (Identity, String)? in
        guard tree.live, let project = tree.project else { return nil }
        return (tree.id, project)
      })
    for (id, project) in previous where live[id] == nil {
      if !finished.contains(project) { finished = Array(([project] + finished).prefix(8)) }
    }
    previous = live
    finished.removeAll { live.values.contains($0) }
    let plans = cleanup.step(report, now: now, paused: paused || !enabled) { id in
      guard let row = forest.index[id.pid], row.key == id, IdleCleanup.allowed(row.name) else {
        return false
      }
      return may_idle_exit(id.pid, id.stamp) != 0
    }
    for plan in plans { execute(plan, automatic: true) }
  }

  func cancel(_ id: Identity) { cleanup.cancel(id) }
  func cancelAll() { cleanup = IdleCleanup() }
  func arm(_ tree: AgentTree) {
    let alert = NSAlert()
    alert.messageText = "이 세션의 유휴 작업에 종료를 요청할까요?"
    alert.informativeText =
      "\(tree.name) · PID \(tree.id.pid)\n세션 종료 후 10분간 쉬는 하위 작업에 60초 예고 후 종료를 요청합니다. 저장하지 않은 작업이 유실될 수 있습니다. 터미널 전면 작업과 수신 포트가 있는 서버는 제외합니다. 이번 실행에만 적용합니다."
    alert.addButton(withTitle: "취소")
    alert.addButton(withTitle: "이 세션만 켜기")
    guard alert.runModal() == .alertSecondButtonReturn else { return }
    cleanup.arm(tree.id)
  }

  func confirm(_ tree: AgentTree, process: Identity? = nil) {
    guard let plan = ExitPlan(tree, process: process) else {
      message = "대상을 다시 확인하세요."
      return
    }
    let forest = Forest()
    let alert = NSAlert()
    alert.messageText = "\(tree.name) 작업 \(plan.targets.count)개에 종료를 요청할까요?"
    alert.informativeText = "저장하지 않은 작업이 유실될 수 있습니다. 대상이 바뀌거나 터미널 전면 작업이면 중단합니다. 강제 종료하지 않습니다."
    let names = plan.targets.map { key in
      "\(forest.index[key.pid]?.safeName ?? "확인 필요")    PID \(key.pid)"
    }
    let scroll = NSScrollView(
      frame: NSRect(x: 0, y: 0, width: 340, height: min(156, 28 + names.count * 17)))
    scroll.hasVerticalScroller = true
    let text = NSTextView(frame: scroll.bounds)
    text.isEditable = false
    text.string = names.joined(separator: "\n")
    text.sizeToFit()
    scroll.documentView = text
    alert.accessoryView = scroll
    alert.addButton(withTitle: "취소")
    alert.addButton(withTitle: "종료 요청")
    guard alert.runModal() == .alertSecondButtonReturn else { return }
    execute(plan, automatic: false)
  }

  private func execute(_ plan: ExitPlan, automatic: Bool) {
    let sent = plan.deliver(automatic: automatic)
    let source = automatic ? "유휴" : "직접"
    let result = "\(source) 종료 요청 \(sent)/\(plan.targets.count)개"
    message = sent == 0 ? "보호 대상이거나 목록이 변경되어 종료 요청을 건너뛰었습니다." : result + " · 종료 여부는 다음 측정에서 확인하세요."
    let entry = Date().formatted(date: .numeric, time: .standard) + " · " + result
    log = Array(([entry] + log).prefix(24))
    defaults.set(log, forKey: "SessionActionCounts")
  }
}
