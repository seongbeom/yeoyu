import SwiftUI
import XCTest

@testable import orm

final class DisplayTests: XCTestCase {
  @MainActor
  func testLanguageFollowsMacUntilExplicitOverride() throws {
    let suite = UUID().uuidString
    let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
    defer { preferences.removePersistentDomain(forName: suite) }
    XCTAssertEqual(InterfaceLanguage.resolve(["fr-FR", "ko-KR"]), .ko)
    XCTAssertEqual(InterfaceLanguage.resolve(["zh_Hans_CN"]), .zh)
    XCTAssertEqual(InterfaceLanguage.resolve(["fr"]), .en)
    let m = Monitor(Broker(), useOrca: false)
    m.loadLanguage(preferences, preferred: ["ja-JP"])
    XCTAssertEqual(m.tr("설정"), "設定")
    var changed = false
    m.languageChanged = { changed = true }
    m.selectLanguage(.zh, defaults: preferences)
    XCTAssertTrue(changed)
    let restarted = Monitor(Broker(), useOrca: false)
    restarted.loadLanguage(preferences, preferred: ["en-US"])
    XCTAssertEqual(restarted.tr("설정"), "设置")
    restarted.selectLanguage(.system, defaults: preferences)
    m.loadLanguage(preferences, preferred: ["en-GB"])
    XCTAssertEqual(m.tr("설정"), "Settings")
    XCTAssertEqual(m.tr("custom label"), "custom label")
    for language in [InterfaceLanguage.en, .zh, .ja] {
      for tab in SettingsPage.allCases {
        XCTAssertNotEqual(language.text(tab.rawValue), tab.rawValue)
      }
      for (key, _) in InterfaceLanguage.catalog {
        XCTAssertFalse(language.text(key).isEmpty)
      }
    }
  }

  func testGuardFlowShowsOnlyRecordedDecisionsAndPreservesUnattributedTotals() {
    var state = Scheduler()
    XCTAssertTrue(GuardFlow(state).rows.isEmpty)
    state.guardResults = ["codex": GuardRecord(allows: 4, holds: 2), "omp": GuardRecord()]
    XCTAssertEqual(GuardFlow(state).rows.map(\.id), ["codex"])
    state.guardAllows = 7
    state.guardHolds = 2
    let flow = GuardFlow(state)
    XCTAssertEqual(flow.rows.map(\.count), [6, 3])
    XCTAssertEqual(flow.total.allows, 7)
    XCTAssertEqual(flow.total.holds, 2)
    XCTAssertEqual(state.waiting, 0)
  }

  func testRetriesAndRepeatedResponsesNeverInflateTotals() {
    var state = Scheduler()
    state.guardResults = ["claude": GuardRecord(allows: 4, holds: 1)]
    state.claudeRechecks = GuardRecord(allows: 3, holds: 1)
    state.repeatedClaudeHolds = 31
    let flow = GuardFlow(state)
    XCTAssertEqual(flow.rechecks.allows, 3)
    XCTAssertEqual(flow.repeats, 31)
    XCTAssertEqual(flow.total.allows, 4)
    XCTAssertEqual(flow.total.holds, 1)
  }

  func testColumnOrderingKeepsMissingDataLastAndSortsAcrossModes() {
    var order = TableOrder(field: ProcessField.memory)
    let first = Group(id: Identity(1, 1), name: "tool 2", count: 1, rss: 200, cpu: 5, managed: true)
    let second = Group(id: Identity(2, 1), name: "tool 10", count: 3, rss: 300, cpu: 1)
    let missing = Group(id: Identity(3, 1), name: "tool 20", count: 3, rss: 100)
    func ids() -> [Int32] { [missing, first, second].sorted(by: order.precedes).map { $0.id.pid } }
    XCTAssertEqual(ids(), [2, 1, 3])
    order.select(.cpu)
    XCTAssertEqual(ids(), [1, 2, 3])
    order.select(.cpu)
    XCTAssertEqual(ids(), [2, 1, 3])
    order.select(.count)
    XCTAssertEqual(ids(), [2, 3, 1])
    order.select(.name, text: true)
    XCTAssertEqual(ids(), [1, 2, 3])
  }

  func testUpdateRequiresUninterruptedIdleTime() {
    var window = InstallWindow()
    XCTAssertFalse(window.ready(jobs: 1, interacting: false, now: 0))
    XCTAssertFalse(window.ready(jobs: 0, interacting: false, now: 5))
    XCTAssertFalse(window.ready(jobs: 0, interacting: true, now: 17))
    XCTAssertFalse(window.ready(jobs: 0, interacting: false, now: 20))
    XCTAssertFalse(window.ready(jobs: 1, interacting: false, now: 29))
    XCTAssertFalse(window.ready(jobs: 0, interacting: false, now: 31))
    XCTAssertTrue(window.ready(jobs: 0, interacting: false, now: 41))
  }

  func testPhysicalFootprintFallbackDoesNotChangeSchedulerRSS() throws {
    let shell = TaskRow(
      key: Identity(21, 1), parent: 1, name: "zsh", ns: 0, rss: 500, footprint: 120)
    let child = TaskRow(key: Identity(22, 2), parent: 21, name: "worker", ns: 0, rss: 45)
    let forest = Forest([shell, child])
    let group = try XCTUnwrap(forest.groups(roots: [:]).first)
    XCTAssertEqual(group.rss, 545)
    XCTAssertEqual(group.displayMemory, 165)
    XCTAssertEqual(group.estimatedCount, 1)
    XCTAssertEqual(forest.tree(group).map(\.memory).reduce(0, +), group.displayMemory)
  }

  func testControlStatusDistinguishesJobsFromSlots() {
    var s = Scheduler()
    s.samples = [Sample()]
    s.capacity = 0
    s.calm = 2
    s.jobs = [
      Lease(
        owner: Identity(1, 1), kind: .batch, limit: 4, priority: 0,
        queued: 0, touched: 0, granted: 4, started: 1)
    ]
    XCTAssertEqual(ControlStatus(state: s).active, 1)
    XCTAssertEqual(s.reserved, 4)
    XCTAssertTrue(ControlStatus(state: s).detail.contains("2/3"))
    s.capacity = 2
    XCTAssertTrue(ControlStatus(state: s).phase.contains("줄이는"))
    s.jobs[0].detached = true
    XCTAssertEqual(ControlStatus(state: s).active, 0)
    s.enabled = false
    XCTAssertTrue(ControlStatus(state: s).phase.contains("꺼짐"))
  }

  func testJobCountsAreIndependentOfSetupAndShowTheActualDecision() {
    XCTAssertEqual(GuardRecord().workSummary, "확인한 작업 0건")
    XCTAssertEqual(GuardRecord(allows: 0, holds: 2).workSummary, "실행 허용 0건 · 보류 2건")
    XCTAssertEqual(GuardRecord(allows: 3, holds: 0).workSummary, "실행 허용 3건 · 보류 0건")
  }

  func testCoverageSeparatesHistoricalHooksFromLiveShellResponses() {
    var s = Scheduler()
    func status() -> ControlStatus { ControlStatus(state: s) }
    XCTAssertEqual(status().coverage, "자동 대기 세션 0개 · 확인한 작업 0건")
    s.guardHolds = 2
    s.jobs = [
      Lease(
        owner: Identity(1, 1), kind: .job, limit: 1, priority: 0, queued: 1, touched: 1,
        shellHost: true)
    ]
    XCTAssertEqual(status().coverage, "자동 대기 확인 0/1세션 · 실행 허용 0회 · 보류 2회")
    s.jobs[0].shellChecks = 3
    XCTAssertEqual(s.shellConnections.confirmed, 1)
    s.jobs[0].orphan = true
    XCTAssertEqual(status().coverage, "자동 대기 세션 0개 · 실행 허용 0회 · 보류 2회")
    s.enabled = false
    XCTAssertTrue(status().coverage.contains("꺼짐"))
  }

  func testLiveStatusShowsQueueReasonAlongsidePriorityAndMemoryRecovery() {
    var s = Scheduler()
    s.samples = [Sample(time: 0, cpu: 20, pressure: 1, spare: 8)]
    s.capacity = 1
    s.memoryBudget = 4096
    s.guardStarts = [1]
    XCTAssertTrue(ControlStatus(state: s).phase.contains("예약"))
    s.jobs = [
      Lease(owner: Identity(1, 1), kind: .job, limit: 1, priority: 0, queued: 1, touched: 1)
    ]
    s.allocate(now: 2)
    let relief = ReliefStats(active: 1)
    func status() -> ControlStatus { ControlStatus(state: s, relief: relief) }
    XCTAssertTrue(status().phase.contains("우선순위 낮춤"))
    XCTAssertTrue(status().detail.contains("시작 예약"))
    s.memoryRecovery = 2
    XCTAssertTrue(status().phase.contains("1/3"))
    XCTAssertTrue(status().detail.contains("대기 1건"))
    XCTAssertTrue(status().detail.contains("우선순위 낮춤 1개"))
    s.jobs = []
    s.samples = [Sample(pressure: 4)]
    XCTAssertTrue(status().phase.contains("위험"))
    XCTAssertTrue(status().detail.contains("현재 대기 없음"))
  }

  func testAgentListMatchesNestedProcessesAndCanSortByControlMode() {
    let first = Identity(101, 1)
    let second = Identity(102, 2)
    let child = Identity(103, 3)
    let report = WatchReport(
      trees: [
        AgentTree(id: first, name: "Tool", project: "/example/client", members: [first, child]),
        AgentTree(id: second, name: "Tool", project: "/example/server", members: [second]),
      ], ports: [child: [5173]])
    var order = TableOrder(field: WatchField.mode)
    func ids(_ query: String) -> [Identity] {
      report.matching(
        query: query, scope: 0, order: order,
        modes: [first: "A", second: "B"]
      ).map(\.id)
    }
    XCTAssertEqual(ids(""), [second, first])
    order.select(.mode, text: true)
    XCTAssertEqual(ids(""), [first, second])
    XCTAssertEqual(ids("  Server "), [second])
    XCTAssertEqual(ids("103"), [first])
    XCTAssertEqual(ids("5173"), [first])
    XCTAssertTrue(ids("unknown").isEmpty)
  }

  func testConnectionReviewOnlyNamesAffectedTools() {
    var review = ConnectionReview(statuses: [.claude: "installed", .agy: "off"])
    XCTAssertTrue(review.pending.isEmpty)
    XCTAssertTrue(review.heading.contains("최신"))
    review.statuses[.codex] = "outdated"
    XCTAssertEqual(review.pending, [.codex])
    XCTAssertTrue(review.title.contains("Codex"))
    XCTAssertFalse(review.title.contains("Claude"))
    review.statuses[.claude] = "moved"
    XCTAssertEqual(review.updates, [.codex])
    review.statuses[.agy] = "outdated"
    XCTAssertEqual(review.updates, [.codex, .agy])
    XCTAssertTrue(review.detail.contains("다시 연결"))
    XCTAssertTrue(review.confirmation(.claude).contains("10초"))
    XCTAssertFalse(review.confirmation(.codex).contains("10초"))
    review.statuses[.claude] = "changed"
    XCTAssertTrue(review.detail.contains("그대로"))
  }

  @MainActor
  func testDirectConnectionOpensReviewOnlyAndWaitsForOtherSheets() {
    let monitor = Monitor(Broker(), useOrca: false)
    monitor.scheduler.enabled = false
    monitor.showConnections()
    XCTAssertTrue(monitor.connections)
    XCTAssertFalse(monitor.scheduler.enabled)
    monitor.connections = false
    monitor.showSettings(.tools)
    monitor.showConnections()
    XCTAssertNil(monitor.settings)
    XCTAssertFalse(monitor.connections)
    monitor.afterSettings?()
    XCTAssertTrue(monitor.connections)
    monitor.connections = false
    monitor.guide = true
    monitor.showConnections()
    XCTAssertFalse(monitor.guide)
    XCTAssertTrue(monitor.connectAfterGuide)
    XCTAssertFalse(monitor.connections)
    XCTAssertFalse(monitor.scheduler.enabled)
  }

  @MainActor
  func testVisualFixtures() throws {
    guard let folder = ProcessInfo.processInfo.environment["YEOYU_TEST_SCREENSHOTS"] else {
      throw XCTSkip("Use YEOYU_TEST_SCREENSHOTS to render isolated fixtures.")
    }
    let _ = NSApplication.shared
    let m = Monitor(Broker(), useOrca: false)
    m.capture = true
    let sampler = (0..<55).map { i -> Sample in
      let f = Double(i)
      let pressure = i == 31 || i == 32 ? 4 : i > 46 || i > 25 && i < 36 ? 2 : 1
      let spare = 5.2 + 0.9 * sin(f / 3) + 0.6 * cos(f / 5) - (pressure == 4 ? 2.1 : 0)
      return Sample(
        time: f * 3, cpu: 67 - 17 * sin(f / 3) + 6 * cos(f), pressure: pressure,
        spare: spare, compressed: 2.7, swap: 1.9, delta: max(0, 8 * sin(f / 4)),
        disk: 87.1, read: abs(92 * sin(f / 5)), write: abs(18 * cos(f / 2)))
    }
    for sample in sampler { m.scheduler.observe(sample, processors: 12) }
    m.trend = m.scheduler.samples
    let point = clock - 16
    let prior = [6.0, 3.0, 0.0].map { Sample(time: point - $0, cpu: 91, spare: 2.6) }
    let later = [9.0, 12.0, 15.0].map { Sample(time: point + $0, cpu: 52, spare: 4.1) }
    m.scheduler.impact = WorkImpact(.parallel, samples: prior, now: point)
    m.scheduler.impact?.update(later)
    m.scheduler.capacity = 3
    m.scheduler.jobs = [
      Lease(
        owner: Identity(0, 0), kind: .batch, limit: 4, priority: 0,
        queued: clock - 7, touched: clock, granted: 2, started: clock - 7, reason: "2개 실행 중"),
      Lease(
        owner: Identity(0, 0), kind: .job, limit: 1, priority: 0,
        queued: clock - 4, touched: clock, granted: 1, started: clock - 4, reason: "1개 실행 중"),
      Lease(
        owner: Identity(0, 0), kind: .io, limit: 1, priority: 0,
        queued: clock - 3, touched: clock, reason: "진행 중인 작업이 끝나면 다음 요청을 검토합니다."),
    ]
    let projects = [
      "orbit-ios", "storefront", "orders-api", "release-tools", "search-index", "docs-site",
      "browser-tests", "tools",
    ]
    for (i, name) in ["Swift", "Codex", "Claude", "Xcode", "node", "Antigravity", "Safari", "zsh"]
      .enumerated()
    {
      m.groups.append(
        Group(
          id: Identity(pid_t(i), 1), name: name, count: 10 - i,
          rss: 3718 / (Double(i) + 1), cpu: [147, 23, 78, 128, 5, 11, 36, 0][i],
          link: Association(project: projects[i], evidence: "프로젝트 확인"), managed: i == 0 || i == 4,
          development: true))
    }
    func render<V: View>(_ view: V, size: NSSize, name: String, dark: Bool) throws {
      let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered,
        defer: false)
      window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      window.contentView = host
      host.layoutSubtreeIfNeeded()
      // Let SwiftUI finish laying out the tables and button labels offscreen.
      RunLoop.main.run(until: Date().addingTimeInterval(0.15))
      host.layoutSubtreeIfNeeded()
      let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: rep)
      let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
      try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
    m.scheduler.intervention = InterventionTotals(
      delayed: 3, waitSeconds: 18, reduced: 2, requested: 8, granted: 4)
    m.scheduler.outlook = MemoryOutlook(
      total: 4400,
      previous: MemoryOutlook(
        total: 4100, previous: nil, now: m.scheduler.latest.time - 3, growing: 0),
      now: m.scheduler.latest.time, growing: 1)
    m.scheduler.memoryBudget = 4096
    m.scheduler.jobs[0].charge = 1100
    m.reliefStats = ReliefStats(
      eligibleWorkers: 3, eligibleSessions: 2, agents: 5, active: 2, lowered: 4, restored: 1,
      ended: 1, seconds: 78)
    m.page = .report
    for h in 0..<17 {
      let first = Calendar.current.startOfDay(for: m.updated)
      let hour = Int(first.timeIntervalSince1970) + 3600 * h
      m.daily.hours[hour] = [
        "reason_memory": h % 5, "live": 60, "protected": 60, "native": 1, "waitMs": h * 125,
        "reduced": h % 2,
        "claude_allows": h, "codex_holds": h % 5, "lowered": h,
        "restored": h / 2, "ended": h - h / 2, "pairs": 1, "cpuBefore": 767, "cpuAfter": 685,
        "freeBefore": 471, "freeAfter": 552, "cpu_over_90": h % 3,
      ]
    }
    try render(Dashboard(m: m), size: NSSize(width: 980, height: 690), name: "daily", dark: false)
    m.page = .analysis
    try render(
      Dashboard(m: m), size: NSSize(width: 1120, height: 812), name: "planning", dark: false)
    m.page = .disk
    m.storage.loadExample()
    try render(
      Dashboard(m: m), size: NSSize(width: 1120, height: 812), name: "storage", dark: false)
    m.page = .live
    for dark in [false, true] {
      let suffix = dark ? "-dark" : ""
      try render(
        MenuSummary(m: m), size: NSSize(width: 360, height: 232), name: "menu" + suffix, dark: dark)
      try render(
        Dashboard(m: m), size: NSSize(width: dark ? 980 : 1120, height: dark ? 690 : 812),
        name: "processes" + suffix, dark: dark)
    }
    var tracker = AgentWatch()
    let base = clock
    for i in 0..<60 {
      let phase = Double(i) / 7
      let tools = ["codex", "claude", "agy", "omp", "ollama", "gemini"]
      var items = [TaskRow]()
      for (n, name) in tools.enumerated() {
        let pid = Int32(3210 + n * 10)
        let parent = TaskRow(
          key: Identity(pid, 1), parent: 1, name: name, ns: UInt64(i) * 120_000_000, rss: 348)
        if n != 3 || i < 39 { items.append(parent) }
        let work = (sin(phase + Double(n)) + 1.4) * 3800 / Double(n + 1)
        let cpu =
          UInt64(i) * UInt64(12_300_000_000 / (n + 1))
          + UInt64((sin(phase) + 1) * 2e10 / Double(n + 1))
        items.append(
          TaskRow(
            key: Identity(pid + 1, 2), parent: n == 3 && i >= 39 ? 1 : pid,
            name: ["swift-frontend", "vitest", "pytest", "node", "ollama", "vite"][n], ns: cpu,
            rss: work,
            bytesRead: Int64(i) * 931200,
            bytesWritten: Int64(i) * 4_370_000 / Int64(n + 1)))
        if n == 0 {
          items.append(
            TaskRow(key: Identity(pid + 2, 3), parent: pid, name: "node", ns: 0, rss: 118))
        }
      }
      let forest = Forest(items)
      var rules = WatchRules()
      rules.tree.cpu = 350
      rules.tree.memory = 12
      rules.process.memory = 10
      m.watch = tracker.sample(
        forest, previous: m.forest, now: base + Double(i - 59) * 3, marked: [], rules: rules,
        resolve: { "/example/" + projects[Int(($0.pid - 3210) / 10)] },
        ports: { $0.pid == 3212 ? [5173] : [] })
      m.forest = forest
    }
    m.scheduler.samples[m.scheduler.samples.count - 1].time = clock
    m.rules.tree.cpu = 350
    m.rules.tree.memory = 12
    m.scheduler.guardHolds = 2
    m.scheduler.record("사전 보호 · Codex · 셸 작업 보류 · 여유 메모리 부족")
    try render(
      ConnectionPane(m: m), size: NSSize(width: 630, height: 590), name: "user-guard", dark: false)
    m.scheduler.guardResults = ["claude": GuardRecord(allows: 3, holds: 1)]
    try render(
      UserGuardPane(m: m, refresh: 0, previewInstalled: [.codex, .agy, .claude])
        .padding(24).frame(width: 630).background(Color(nsColor: .windowBackgroundColor)),
      size: NSSize(width: 630, height: 540), name: "guard-status", dark: false)
    let review = ConnectionReview(statuses: [
      .codex: "outdated", .claude: "installed", .agy: "outdated", .omp: "off",
    ])
    m.connectionReview = review
    try render(
      ConnectionBanner(m: m).background(Color(nsColor: .windowBackgroundColor)),
      size: NSSize(width: 900, height: 80), name: "connection-banner",
      dark: true)
    try render(
      UserGuardPane(m: m, refresh: 0, previewReview: review)
        .padding(24).frame(width: 630).background(Color(nsColor: .windowBackgroundColor)),
      size: NSSize(width: 630, height: 540), name: "connection-review", dark: false)
    m.connectionReview = ConnectionReview()
    try render(
      CodexApprovalGuide().background(Color(nsColor: .windowBackgroundColor)),
      size: NSSize(width: 390, height: 470), name: "codex-approval", dark: false)
    m.scheduler.guardAllows = 13
    m.scheduler.guardResults = [
      "claude": GuardRecord(allows: 6, holds: 1), "codex": GuardRecord(allows: 4, holds: 1),
      "agy": GuardRecord(allows: 3, holds: 0),
    ]
    m.scheduler.shellStarted = 9
    m.scheduler.shellDelayed = 3
    m.scheduler.outlook = MemoryOutlook(
      total: m.watch.total.memory,
      previous: MemoryOutlook(
        total: m.watch.total.memory - 180, previous: nil, now: clock - 3, growing: 1),
      now: clock, growing: 2)
    for pid in [Int32(3210), 3220] {
      m.scheduler.jobs.append(
        Lease(
          owner: Identity(pid, 1), kind: .job, limit: 1, priority: 0, queued: clock,
          touched: clock, shellHost: true, shellChecks: 3, started: clock, detached: true))
    }
    m.candidates = [Identity(3211, 2), Identity(3221, 2), Identity(3231, 2)]
    m.reliefStats = ReliefStats(
      eligibleWorkers: 3, eligibleSessions: 3, agents: m.watch.live, active: 2, lowered: 4,
      restored: 1, ended: 1, lastCause: "CPU 91% · 메모리 주의", seconds: 78)
    m.lowered = [Identity(3211, 2), Identity(3221, 2)]
    for language in [InterfaceLanguage.en, .ja, .zh] {
      m.languageChoice = language
      m.settingsPage = .protection
      try render(
        SettingsPanel(m: m, selection: m.selection, care: m.care, growth: m.growth),
        size: NSSize(width: 600, height: 554), name: "settings-" + language.rawValue, dark: false)
      try render(
        Dashboard(m: m), size: NSSize(width: 980, height: 690),
        name: "overview-" + language.rawValue, dark: false)
    }
    m.languageChoice = .system
    for (n, page) in SettingsPage.allCases.enumerated() {
      m.settingsPage = page
      try render(
        SettingsPanel(m: m, selection: m.selection, care: m.care, growth: m.growth),
        size: NSSize(width: 600, height: 554), name: "settings-" + String(n), dark: n == 2)
    }
    for dark in [false, true] {
      try render(
        Dashboard(m: m), size: NSSize(width: dark ? 980 : 1120, height: dark ? 690 : 812),
        name: dark ? "overview-dark" : "overview", dark: dark)
    }
    m.updateSignal = .available("2.19.0")
    try render(
      Dashboard(m: m), size: NSSize(width: 1120, height: 812), name: "update-available", dark: false
    )
    m.updateSignal = .ready("2.19.0", paused: false)
    try render(
      Dashboard(m: m), size: NSSize(width: 980, height: 690), name: "update-ready", dark: true)
    m.updateSignal = nil
    m.page = .agents
    try render(Dashboard(m: m), size: NSSize(width: 1120, height: 812), name: "agents", dark: false)
    try render(
      Dashboard(m: m), size: NSSize(width: 980, height: 690), name: "agents-dark", dark: true)
  }
}
