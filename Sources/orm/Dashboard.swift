import AppKit
import SwiftUI

private let ink = Color(nsColor: .labelColor)
private let muted = Color(nsColor: .secondaryLabelColor)
private let accent = Color(nsColor: .systemBlue)
private let mist = Color(nsColor: .windowBackgroundColor)
private let surface = Color(nsColor: .textBackgroundColor)

enum DashboardPage { case live, agents, analysis, disk }

final class Monitor: ObservableObject {
  @Published var scheduler = Scheduler()
  @Published var trend = [Sample]()
  @Published var groups = [Group]()
  @Published var page = DashboardPage.live
  @MainActor let storage = DiskModel()
  @Published var focusedAgent: Identity?
  @Published var preferences = SessionPreferences(
    projects: (UserDefaults.standard.dictionary(forKey: SessionPreferences.key) as? [String: String]
      ?? [:])
      .compactMapValues(SessionTier.init(rawValue:)))
  @Published var watch = WatchReport()
  @Published var marked = Set<Identity>()
  @Published var rules: WatchRules =
    UserDefaults.standard.data(forKey: "WatchRules").flatMap {
      try? JSONDecoder().decode(WatchRules.self, from: $0)
    } ?? WatchRules()
  {
    didSet {
      if !capture {
        UserDefaults.standard.set(try? JSONEncoder().encode(rules), forKey: "WatchRules")
      }
    }
  }
  @MainActor let growth = GrowthWatch()
  @MainActor let care = SessionCare()
  private var watcher = AgentWatch()
  private let relief = LiveRelief()
  @Published var reliefStats = ReliefStats()
  @Published var candidates = Set<Identity>()
  var lowered = Set<Identity>()
  @Published var reliefEnabled = !UserDefaults.standard.bool(forKey: LiveRelief.preference)
  func shutdown() {
    queue.sync { relief.stop() }
  }
  @Published var connections = false
  @Published var guide = false
  @Published var settings: SettingsPage?
  var afterSettings: (() -> Void)?
  @Published var updateSignal: UpdateSignal?
  @Published var installUpdates = false
  @Published var notifyUpdates = false
  var checkVersion: (() -> Void)?
  var toggleInstaller: (() -> Void)?
  var toggleNotifier: (() -> Void)?
  @Published var settingsPage = SettingsPage.protection
  func showConnections() {
    guard !capture else { return }
    if settings != nil {
      afterSettings = { [weak self] in self?.connections = true }
      settings = nil
    } else if guide {
      connectAfterGuide = true
      guide = false
    } else {
      connections = true
    }
  }
  var connectAfterGuide = false
  func showSettings(_ section: SettingsPage = .protection) {
    settingsPage = section
    guide = false
    settings = section
  }
  func setPriority(_ enabled: Bool) {
    guard !capture else { return }
    reliefEnabled = enabled
    UserDefaults.standard.set(!enabled, forKey: LiveRelief.preference)
    refresh()
  }
  @Published var adviceImpact: WorkImpact?
  @Published var priorityImpact: WorkImpact?
  @Published var guidance = Guidance()
  var adviceService = AdviceService()
  var busyTools = [BusyTool]()
  var openAdvice = false
  let selection = LaunchSelection()
  var cpuByProcess = [Identity: Double]()
  @Published var failure: String?
  var lastVisibleUpdate = Date.distantPast
  @Published var updated = Date()
  var previous: Forest?
  var lastTime: Double = 0
  var broker: Broker
  let queue = DispatchQueue(label: "local.resources.measure", qos: .utility)
  var openQuickMenu: ((NSView) -> Void)?
  var onUpdate: ((Scheduler) -> Void)?
  @Published var forest = Forest([])
  @Published private(set) var orca: OrcaLink
  var capture = false
  init(_ broker: Broker, useOrca: Bool) {
    self.broker = broker
    self.orca = OrcaLink(enabled: useOrca)
  }
  func setOrca(_ enabled: Bool) {
    if !enabled && !guidance.automatic.enabled {
      guidance.stop()
      guidance.status = ""
    }
    orca = OrcaLink(enabled: enabled)
    groups = []
    refresh()
  }
  func lookupOrca() {
    guard orca.enabled, orca.pending == nil, !capture else { return }
    let token = orca.begin()
    DispatchQueue.global(qos: .utility).async { [weak self] in
      let result = OrcaAdapter.snapshot()
      DispatchQueue.main.async { [weak self] in
        guard let self, self.orca.pending == token else { return }
        self.orca.receive(result, token: token, now: clock)
        self.refresh()
      }
    }
  }
  func refresh(enabled: Bool? = nil, visible: Bool = true) {
    if visible && orca.shouldLookup(now: clock) { lookupOrca() }
    let revision = orca.revision
    let automatic = guidance.automatic.enabled && !capture
    let adviceRevision = guidance.revision
    let priorityEnabled =
      reliefEnabled && !capture && broker.directory == Broker.defaultDirectory
      && Bundle.main.bundleIdentifier == "local.yeoyu.monitor"
    let prefs = preferences
    let marks = marked
    let thresholds = rules
    let catalog = orca.catalog
    queue.async { [self] in
      do {
        var forest = Forest(detailed: true)
        if !capture, let jobs = broker.readCurrent()?.jobs { forest.recognizeWrappers(jobs) }
        let time = clock
        var observed = WatchReport()
        if !capture {
          observed = watcher.sample(
            forest, previous: previous, now: time, marked: marks, rules: thresholds)
        }
        let budgets = prefs.readings(observed, now: time)
        var state = try broker.turn { s, _ in
          if let enabled { s.enabled = enabled }
          if !capture {
            s.budgets = budgets.isEmpty ? nil : budgets
            s.observeTrees(observed, now: time)
          }
          if !capture && relief.stats.sample > 0 { s.relief = relief.stats }
        }
        var report = [Group]()
        var cpu = [Identity: Double]()
        var busy = [BusyTool]()
        do {
          if !capture {
            let before = relief.stats
            let after = relief.step(
              forest, report: observed, state: state, enabled: priorityEnabled, measuredAt: time)
            if before.failures != after.failures || before.skipped != after.skipped
              || before.active != after.active || before.lowered != after.lowered
              || before.restored != after.restored || before.ended != after.ended
              || before.enabled != after.enabled || before.agents != after.agents
              || before.eligibleWorkers != after.eligibleWorkers
              || before.linkedRuntimes != after.linkedRuntimes
              || before.eligibleSessions != after.eligibleSessions
            {
              state = try broker.turn { s, _ in
                s.relief = after
                // Repeated failures are counted, but must not displace the last
                // 48 scheduling decisions on every refresh.
                if after.failures > before.failures, let failure = after.lastFailure,
                  failure != before.lastFailure
                {
                  s.record("우선순위 조절 · " + failure)
                }
                if after.lowered > before.lowered {
                  s.record("AI 작업 우선순위 낮춤 · \(after.lowered-before.lowered)개")
                }
                if after.restored > before.restored {
                  s.record("AI 작업 우선순위 복원 · \(after.restored-before.restored)개")
                }
                if after.ended > before.ended {
                  s.record("우선순위 조절 중 작업 종료 · \(after.ended-before.ended)개")
                }
              }
            }
          }
          if automatic && state.enabled && state.streak >= 2 {
            busy = BusyTool.measure(
              forest, previous: previous, interval: time - lastTime, roots: state.roots)
          }
          if visible {
            report = forest.groups(
              roots: state.roots, previous: previous, interval: time - lastTime)
            let current = (time - (catalog?.sampled ?? 0) < 100) ? catalog : nil
            let projects = ProjectMap(adapter: current)
            report = projects.annotate(report, forest: forest, state: state)
            report = mergeSessions(
              report,
              jobs: state.jobs.filter { job in
                guard let current, let target = job.session,
                  let path = projects.path(for: job.owner)
                else {
                  return false
                }
                return current.confirmed(target, cwd: path)
              })
            if capture {
              // Capture only trees started by this isolated broker. No other
              // applications, project names, IDs or session evidence enter the image.
              report = report.filter { state.roots[$0.id] != nil }.sorted { $0.id.pid < $1.id.pid }
              var aliases = [String: String]()
              for i in report.indices {
                if let key = report[i].projectKey, aliases[key] == nil {
                  aliases[key] = "프로젝트 " + String(aliases.count + 1)
                }
                report[i].link = Association(
                  project: aliases[report[i].projectKey ?? ""] ?? "로컬 작업",
                  evidence: "예약 확인")
                if report[i].name.hasPrefix("세션 ") { report[i].name = "작업" }
              }
            }
            for row in forest.index.values {
              cpu[row.key] = row.cpu(since: previous, interval: time - lastTime)
            }
          }
          lastTime = time
          previous = forest
        }
        let stats = relief.stats
        let loweredKeys = relief.active
        let candidatesNow = relief.candidates
        let result = state
        let snapshot = observed
        let latestBusy = busy
        let next = report
        let perProcess = cpu
        let measured = previous
        DispatchQueue.main.async { [self] in
          busyTools = adviceRevision == guidance.revision ? latestBusy : []
          let state = result
          scheduler = state
          priorityImpact?.update(state.samples)
          if stats.lowered > reliefStats.lowered,
            priorityImpact?.after != nil || priorityImpact?.visible(at: clock) != true
          {
            priorityImpact = WorkImpact(.priority, samples: state.samples, now: clock)
          }
          reliefStats = stats
          lowered = loweredKeys
          candidates = candidatesNow
          if !capture {
            if !preferences.overrides.isEmpty {
              let live = Set(snapshot.trees.filter(\.live).map(\.id))
              preferences.overrides = preferences.overrides.filter { live.contains($0.key) }
            }
            watch = snapshot
            growth.update(snapshot.trees)
            if let measured {
              care.observe(
                snapshot, forest: measured,
                growth: growth.hotProjects(threshold: rules.tree.growth),
                now: time, enabled: state.enabled)
            }
            if let measured {
              let expired = marks.filter { measured.index[$0.pid]?.key != $0 }
              if !expired.isEmpty { marked.subtract(expired) }
            }
          }
          failure = nil
          if visible, revision == orca.revision, let measured {
            lastVisibleUpdate = Date()
            cpuByProcess = perProcess
            groups = next
            self.forest = measured
          }
          if trend.isEmpty {
            trend = state.samples
          } else if trend.last?.time != state.latest.time {
            if state.latest.time - (trend.last?.time ?? 0) > 30 { trend = [] }
            trend.append(state.latest)
            trend = Array(trend.suffix(60))
          }
          updated = Date()
          adviceImpact?.update(state.samples)
          assess(state, now: clock)
          onUpdate?(state)
        }
      } catch {
        relief.stop()
        DispatchQueue.main.async { self.failure = "상태를 읽지 못했습니다. 상태 폴더 권한과 디스크를 확인하세요." }
      }
    }
  }
}

struct Plot: View {
  var values: [Double]
  var tint: Color
  var floor: Double = 0.1
  var filled = false
  var body: some View {
    Canvas { ctx, size in
      guard !values.isEmpty else { return }
      if filled {
        for y in [0.25, 0.5, 0.75] {
          var grid = Path()
          grid.move(to: CGPoint(x: 0, y: size.height * y))
          grid.addLine(to: CGPoint(x: size.width, y: size.height * y))
          ctx.stroke(
            grid, with: .color(.secondary.opacity(0.2)),
            style: StrokeStyle(lineWidth: 0.8, dash: [3, 4]))
        }
      }
      let low = min(values.min() ?? 0, 0)
      let high = max(values.max() ?? 0, floor)
      var line = Path()
      var end = CGPoint.zero
      let width = size.width - 6
      let start = values.count == 1 ? width + 3 : 3.0
      for (i, x) in values.enumerated() {
        end = CGPoint(
          x: start + width * Double(i) / Double(max(1, values.count - 1)),
          y: 3 + (size.height - 6) * (1 - (x - low) / (high - low)))
        if i == 0 { line.move(to: end) } else { line.addLine(to: end) }
      }
      if filled {
        var area = line
        area.addLine(to: CGPoint(x: end.x, y: size.height))
        area.addLine(to: CGPoint(x: start, y: size.height))
        area.closeSubpath()
        ctx.fill(
          area,
          with: .linearGradient(
            Gradient(colors: [tint.opacity(0.35), tint.opacity(0.02)]), startPoint: .zero,
            endPoint: CGPoint(x: 0, y: size.height)))
      }
      ctx.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
      ctx.fill(
        Path(ellipseIn: CGRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4)), with: .color(tint)
      )
    }.frame(height: filled ? 52 : 30)
  }
}

struct Metric: View {
  let name: String
  let value: String
  let unit: String
  let detail: String
  let tint: Color
  let data: [Double]
  var base: Double = 0.1
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(name).foregroundStyle(muted).font(.system(size: 12, weight: .medium))
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        Text(value).font(.system(size: 26, weight: .semibold))
        Text(unit).foregroundStyle(muted).font(.system(size: 12))
      }
      Plot(values: data, tint: tint, floor: base)
      Text(detail).font(.system(size: 11.5)).foregroundStyle(muted)
    }.lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct Guide: View {
  @ObservedObject var m: Monitor
  @Environment(\.dismiss) var dismiss
  @State var copied = 0
  @State var page = -1
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("YEOYU · 도구 실행").font(.title2.weight(.semibold))
        Spacer()
        Button("사용 설명서") { Manual.open() }
      }
      Picker("", selection: $page) {
        Text("에이전트").tag(-1)
        Text("연결 진단").tag(4)
        Text("터미널 · IDE").tag(0)
        Text("테스트 · 배치").tag(1)
        Text("Orca").tag(3)
        Text("선택 연동").tag(2)
      }.labelsHidden().pickerStyle(.segmented)
      let cli = quote(binaryPath)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if page == -1 {
            LaunchPane(selection: m.selection)
          } else if page == 4 {
            DiagnosticsPane(monitor: m)
          } else if page == 3 {
            OrcaPane(monitor: m)
          } else if page == 0 {
            Text("관찰은 앱을 열면 시작됩니다. 조절하려는 명령은 Terminal, iTerm 또는 IDE 셸에서 아래처럼 실행하세요.")
            row(19, "새 Bash·Zsh 작업 자동 대기 · 도구 이름을 바꿔 사용하세요", cli + " supervise -- claude")
            row(17, "이 터미널에서만 빌드 조절 · 새 셸은 exit로 종료", cli + " guard -- /bin/zsh -f")
            row(18, "연결 확인 · 현재 셸의 scoped 목록과 요청 수", cli + " doctor")
            row(1, "현재 여유와 대기 수 확인", cli + " check")
            row(
              13, "실행하지 않고 1 GiB 이상 예약 가능한지 확인", cli + " plan job --memory-mib 1024 -- /bin/sleep 5"
            )
            row(2, "시작 조절 · 예시의 /bin/sleep 5를 원하는 명령으로 교체", cli + " run -- /bin/sleep 5")
            row(3, "디스크 작업 · 혼잡할 때 시작 유예", cli + " run io -- /usr/bin/du -sh .")
            row(4, "에이전트에게 전달할 안내문", AgentAdvice.reduce.message)
            Text(
              "일반 명령의 내부 스레드는 변경하지 않습니다. 과부하 때는 직접 실행한 에이전트의 무거운 하위 작업도 우선순위를 낮춥니다. 메뉴 막대에서 이 기능을 끌 수 있습니다."
            )
          } else if page == 1 {
            Text("다음 배정 · 한 묶음이 끝나면 예약을 반환하고 Mac의 여유에 따라 다음 묶음의 동시 실행 수를 다시 정합니다.")
            row(
              5, "독립 명령 · 최대 2개씩",
              cli + " batch --max 2 -- /bin/echo A ::: /bin/echo B ::: /bin/echo C")
            row(19, "Swift · 빌드 성공 시에만 테스트 실행", cli + " chain -- swift build ::: swift test")
            row(15, "Swift · 프로젝트별 예약 및 컴파일 병렬도", cli + " build -- swift build")
            row(16, "Cargo · 같은 프로젝트 빌드는 순서대로", cli + " build -- cargo test")
            row(6, "Jest · 로컬 실행 파일에 --maxWorkers 지정", cli + " run jest --")
            row(7, "Playwright · 로컬 테스트에 --workers 지정", cli + " run playwright --")
            Text(
              "테스트 인자도 ::: 로 나눌 수 있습니다. 실행 중인 워커는 유지됩니다. 직접 연동하는 프로그램은 request로 예약하고, 작업 경계에서 renew UUID --boundary로 재배정한 뒤 release로 반환하세요."
            )
          } else {
            Text(
              "Claude Code의 시작 안내는 이번 세션에서 한 번 전달됩니다. 사전 보호는 에이전트 탭에서 별도로 선택하세요. 명령을 읽거나 변경하지 않습니다. 옵션 없이 새 세션을 열면 해제됩니다."
            )
            row(8, "Claude Code · 이번 세션만", "claude --settings \"$(" + cli + " claude-settings)\"")
            Text(
              "Codex는 시작·재개 안내와 하위 에이전트 보호 중 하나를 선택합니다. Git 루트에서 기존 .codex/hooks.json이 없을 때만 만듭니다. 검토 후 신뢰하세요. 공유 저장소에 올리지 마세요."
            )
            row(9, "Codex · 프로젝트 훅 미리보기", cli + " codex-hooks")
            row(10, "Codex · 새 프로젝트 훅 생성", cli + " codex-enable")
            row(11, "Codex · 변경되지 않은 원본만 보관 후 해제", cli + " codex-disable")
            Text(
              "Antigravity는 프로젝트 보호에서 시작 안내나 하위 작업 보호를 선택하세요. Gemini CLI는 시작 조절과 지원되는 셸 작업 대기가 가능합니다."
            )

          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(height: 404)
      HStack {
        Text("자동 조절을 끄면 예약한 자동 안내가 해제됩니다.").foregroundStyle(muted)
        Spacer()
        Button("닫기") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.frame(width: 610).padding(24)
  }
  func row(_ n: Int, _ label: String, _ cmd: String) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 6) {
        Text(label).font(.headline)
        Text(cmd).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).lineLimit(2)
          .truncationMode(.middle)
      }
      Spacer()
      Button(copied == n ? "복사됨" : "복사") {
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        NSPasteboard.general.setString(cmd, forType: .string)
        copied = n
      }
    }.padding(12).background(mist, in: RoundedRectangle(cornerRadius: 9))
  }
}

private struct QuickMenuButton: NSViewRepresentable {
  let monitor: Monitor
  final class Button: NSButton {
    weak var monitor: Monitor?
    @objc func showOptions() { monitor?.openQuickMenu?(self) }
  }
  func makeNSView(context: Context) -> Button {
    let button = Button()
    button.title = ""
    button.image = NSImage(systemSymbolName: "ellipsis.circle", accessibilityDescription: "빠른 메뉴")
    button.bezelStyle = .inline
    button.isBordered = false
    button.setAccessibilityLabel("빠른 메뉴")
    button.toolTip = "빠른 메뉴 · 설정, 업데이트, 사용 설명서 및 종료"
    button.target = button
    button.action = #selector(Button.showOptions)
    return button
  }
  func updateNSView(_ button: Button, context: Context) { button.monitor = monitor }
}

struct Dashboard: View {
  @ObservedObject var m: Monitor
  @State var query = ""
  @State private var order = TableOrder(field: ProcessField.memory)
  @State private var newest = true
  @State private var selection: Int?
  private var scope: Int { selection ?? (m.watch.trees.isEmpty ? 2 : 3) }
  @State var expanded: Identity?
  var state: Scheduler { m.scheduler }
  var s: Sample { state.latest }
  var list: [Group] {
    let development = m.groups.filter(\.development)
    let rows = scope == 0 ? development : scope == 1 ? ProjectMap.totals(development) : m.groups
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return rows.map { original -> Group in
      var group = original
      group.deprioritized = m.lowered.intersection(group.memberKeys).count
      group.candidateCount = m.candidates.intersection(group.memberKeys).count
      return group
    }.filter { group in
      term.isEmpty || group.name.localizedCaseInsensitiveContains(term)
        || group.link.project.localizedCaseInsensitiveContains(term)
        || String(group.id.pid) == term
        || group.memberKeys.contains { key in
          String(key.pid) == term
            || m.forest.index[key.pid]?.safeName.localizedCaseInsensitiveContains(term) == true
        }
    }.sorted(by: order.precedes)

  }

  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        Text("YEOYU").font(.system(size: 17, weight: .bold)).tracking(0.6)
          .accessibilityLabel("YEOYU, 여유").padding(.trailing, 8)
        tab("메인", .live)
        tab("에이전트", .agents)
        tab("배정 분석", .analysis)
        if m.page == .disk { tab("디스크", .disk) }
        Spacer(minLength: 0)
        Button("빌드 · 테스트") { if !m.capture { ProjectBuild.choose(selection: m.selection) } }
          .buttonStyle(.plain)
        Button {
          m.guide = true
        } label: {
          Label("도구 실행", systemImage: "plus")
        }
        .buttonStyle(.plain)
        Button {
          m.showConnections()
        } label: {
          Label("AI 도구 연결", systemImage: "link")
        }
        .buttonStyle(.borderedProminent)
        .help("평소 쓰는 터미널과 IDE에서 새 빌드·테스트를 시작하기 전에 여유를 확인합니다.")
        Divider().frame(height: 18)
        Toggle(
          "자동 조절", isOn: Binding(get: { state.enabled }, set: { m.refresh(enabled: $0) })
        ).toggleStyle(.switch).controlSize(.small).tint(.blue)
          .help("연결한 작업의 시작과 다음 묶음을 조절합니다. 바쁜 AI 하위 작업은 우선순위를 낮췄다가 복원합니다.")
        Button {
          m.showSettings()
        } label: {
          Image(systemName: "gearshape").font(.title3)
        }
        .buttonStyle(.plain).accessibilityLabel("설정").keyboardShortcut(",", modifiers: .command)
        .help("설정 · 보호, 연결, 알림 및 정리")
        QuickMenuButton(monitor: m).frame(width: 27, height: 24)
      }.padding(.horizontal, 22).frame(height: 58)
      Divider()
      if let signal = m.updateSignal {
        HStack(spacing: 12) {
          Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(
            Color.accentColor)
          VStack(alignment: .leading, spacing: 3) {
            Text(signal.title).font(.headline)
            Text(signal.detail(jobs: state.jobs.count)).font(.callout)
          }
          Spacer()
          if case .available = signal {
            Button("업데이트 확인…") { m.checkVersion?() }.disabled(m.checkVersion == nil)
          }
          Button("업데이트 설정") {
            m.settingsPage = .updates
            m.settings = .updates
          }
        }.padding(.horizontal, 22).padding(.vertical, 10)
          .background(Color.accentColor.opacity(0.09))
        Divider()
      }
      if let error = m.failure { Text(error).foregroundStyle(.red) }
      if m.page == .agents {
        WatchPane(m: m, growth: m.growth, care: m.care)
      } else if m.page == .disk {
        DiskPane(
          model: m.storage,
          links: m.capture
            ? DiskModel.exampleLinks
            : DiskLink.connections(groups: m.groups, catalog: m.orca.catalog),
          free: m.capture ? 83.6 : (m.trend.last?.disk ?? -1), preview: m.capture)
      } else {
        resources
      }
    }.monospacedDigit().foregroundStyle(ink).background(surface)
      .sheet(isPresented: $m.connections) { ConnectionPane(m: m) }
      .sheet(
        item: $m.settings,
        onDismiss: {
          let action = m.afterSettings
          m.afterSettings = nil
          action?()
        }
      ) { _ in
        SettingsPanel(m: m, selection: m.selection, care: m.care, growth: m.growth)
      }
      .sheet(
        isPresented: $m.guide,
        onDismiss: {
          m.openAdvice = false
          if m.connectAfterGuide {
            m.connectAfterGuide = false
            m.connections = true
          }
        },
        content: {
          Guide(m: m, page: m.openAdvice ? 3 : -1)
        })
  }

  func tab(_ label: String, _ page: DashboardPage) -> some View {
    let selected = m.page == page
    return Button {
      m.page = page
    } label: {
      Text(label).fontWeight(selected ? .semibold : .medium)
        .foregroundStyle(selected ? ink : muted)
        .padding(.horizontal, 4).frame(height: 58).contentShape(Rectangle())
        .overlay(alignment: .bottom) {
          if selected { Capsule().fill(accent).frame(height: 3) }
        }
    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
  }

  @ViewBuilder var resources: some View {
    if m.page == .analysis {
      ControlStrip(state: state, relief: m.reliefStats)
      Divider()
      HStack(spacing: 22) {
        Metric(
          name: "Mac 전체 CPU", value: s.cpu < 0 ? "측정 중" : decimal(s.cpu),
          unit: s.cpu < 0 ? "" : "%", detail: "열 상태  " + s.thermalName, tint: accent,
          data: m.trend.map(\.cpu).filter { $0 >= 0 }, base: 100)
        Divider()
        PressureStrip(history: m.trend)
        Divider()
        Metric(
          name: "스왑 변화",
          value: s.delta.map { String(format: "%+.1f", $0) } ?? "—", unit: "MiB/s",
          detail: s.swap < 0 ? "사용량 미확인" : "현재 \(decimal(s.swap)) GiB 사용", tint: accent,
          data: m.trend.compactMap(\.delta))
        Divider()
        Metric(
          name: "동시 실행 목표", value: ControlStatus(state: state).direction,
          unit: "",
          detail: "배정 가능 메모리 \(decimal(state.remainingMiB / 1024)) GiB",
          tint: .indigo, data: m.trend.compactMap { $0.targetSlots.map(Double.init) }, base: 1
        )
        .help("CPU·메모리 압력이 지속되면 목표를 낮추고, 3회 연속 안정되면 동시 실행 수를 하나씩 늘립니다.")
      }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 22).padding(.vertical, 18)
      Divider()
      AnalysisPanel(state: state)
    } else {
      HStack(spacing: 0) {
        VStack(spacing: 18) {
          MacOverview(samples: m.trend, agents: m.watch)
          Divider()
          consumers
        }.padding(.horizontal, 24).padding(.vertical, 19).frame(maxWidth: .infinity)
        Divider()
        ScrollViewReader { proxy in
          ScrollView {
            VStack(spacing: 0) {
              Color.clear.frame(height: 1).id("control")
              requests.frame(width: 320).padding(20)
            }
          }.onChange(of: m.focusedAgent) { _ in proxy.scrollTo("control", anchor: .top) }
        }
        .frame(width: 360).background(Color.primary.opacity(0.032))
      }
    }
    Divider()
    HStack {
      Text("\(cores)코어 · \(Int(Double(ProcessInfo.processInfo.physicalMemory)/bytesPerGiB)) GiB")
      Divider().frame(height: 12)
      Text(m.updated, style: .time)
      Text("갱신 · \(m.trend.count)회 측정")
      Spacer()
      Button("디스크 I/O  " + (s.read == nil ? "—" : decimal(s.io) + " MiB/s") + "  ·  저장 공간 보기") {
        m.page = .disk
      }.buttonStyle(.link).help("읽기 \(decimal(s.read ?? 0)) · 쓰기 \(decimal(s.write ?? 0)) MiB/s")
    }.foregroundStyle(muted).font(.caption).padding(.horizontal, 20).padding(.vertical, 9)
      .background(mist)
  }
  var consumers: some View {
    let visible = scope == 3 ? [] : list
    let maxCPU = max(1, visible.compactMap(\.cpu).max() ?? 1)
    let maxMemory = max(1, visible.map(\.displayMemory).max() ?? 1)
    return VStack(spacing: 10) {
      HStack {
        Picker("표시 대상", selection: Binding(get: { scope }, set: { selection = $0 })) {
          Text("AI \(m.watch.trees.count)").tag(3)
          Text("개발 작업").tag(0)
          Text("프로젝트").tag(1)
          Text("전체").tag(2)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 297)
        TextField("이름 · 프로젝트 · PID", text: $query).textFieldStyle(.roundedBorder)
          .help("프로젝트 이름, 프로세스 이름 또는 PID로 검색")
        if !query.isEmpty {
          Button("검색 지우기") { query = "" }.buttonStyle(.link)
        }
      }
      if scope == 3 {
        AgentActivity(m: m, query: query)
      } else {
        UsageSummary(
          groups: visible, title: !query.isEmpty ? "검색 결과" : scope == 2 ? "현재 계정 전체" : "개발 작업 합계")
        HStack {
          SortTitle("프로젝트 / 프로세스", .name, $order, text: true)
          Spacer()
          SortTitle("조절 방식", .mode, $order, text: true).frame(width: 76)
          SortTitle("개수", .count, $order).frame(width: 54)
          SortTitle("CPU", .cpu, $order).frame(width: 66, alignment: .trailing)
          SortTitle("메모리", .memory, $order).frame(width: 77, alignment: .trailing)
        }.font(.caption).foregroundStyle(muted)
        ScrollView {
          LazyVStack(spacing: 0) {
            if visible.isEmpty {
              Text(query.isEmpty ? "실행 중인 작업이 없습니다." : "검색 결과가 없습니다.")
                .foregroundStyle(muted).padding(.vertical, 24)
            }
            ForEach(visible) { g in
              Divider()
              HStack {
                if !m.capture {
                  Button {
                    expanded = expanded == g.id ? nil : g.id
                  } label: {
                    Image(systemName: expanded == g.id ? "chevron.down" : "chevron.right").frame(
                      width: 12)
                  }.buttonStyle(.plain).accessibilityLabel("프로세스 트리 펼치기")
                }
                VStack(alignment: .leading, spacing: 4) {
                  Text(g.projectKey == nil && !m.capture ? g.name : g.link.project).fontWeight(
                    .semibold
                  ).lineLimit(1).truncationMode(.middle)
                  Text(
                    m.capture || g.rootCount > 0
                      ? g.name + " · " + g.link.detail
                      : (g.projectKey == nil
                        ? "PID \(g.id.pid)" : g.name + " · \(g.id.pid) · " + g.link.detail)
                  ).font(.caption)
                    .foregroundStyle(muted).lineLimit(1)
                }
                Spacer(minLength: 3)
                Text(g.mode).font(.system(size: 11, weight: .medium))
                  .foregroundStyle(g.managed || g.deprioritized > 0 ? accent : muted).frame(
                    width: 76)
                Text("\(g.count)").frame(width: 54)
                UsageValue(
                  text: g.cpu.map { decimal($0) + "%" } ?? "—", fraction: (g.cpu ?? 0) / maxCPU,
                  tint: .blue
                )
                .frame(width: 66)
                UsageValue(
                  text: g.displayMemory >= 1024
                    ? decimal(g.displayMemory / 1024) + " GiB" : decimal(g.displayMemory) + " MiB",
                  fraction: g.displayMemory / maxMemory, tint: .teal
                ).frame(width: 77)
              }.contextMenu {
                if !m.capture && g.rootCount == 0 && g.id.pid > 1
                  && m.forest.index[g.id.pid]?.label == nil
                {
                  Button(m.marked.contains(g.id) ? "에이전트 지정 해제" : "에이전트로 지정") {
                    if m.marked.contains(g.id) {
                      m.marked.remove(g.id)
                    } else {
                      m.marked.insert(g.id)
                    }
                    m.refresh()
                  }
                }
              }.frame(height: 49).help(g.link.project + " · " + g.link.detail + " · 하위 프로세스 포함")
              if expanded == g.id && !m.capture {
                ForEach(m.forest.tree(g), id: \.key) { row in
                  HStack {
                    Text(row.name).padding(.leading, CGFloat(row.depth * 13 + 20))
                    Text("PID \(row.key.pid)").foregroundStyle(muted)
                    Spacer()
                    Text(m.cpuByProcess[row.key].map { decimal($0) + "%" } ?? "—")
                      .frame(width: 66, alignment: .trailing)
                    Text("\(decimal(row.memory)) MiB").frame(width: 77, alignment: .trailing)
                  }.font(.caption).padding(.vertical, 3)
                }
              }
            }
          }
        }
        Text(
          m.capture
            ? "공유용 화면 · 이름과 식별자 숨김"
            : "막대는 열별 최댓값 기준 · CPU 100%는 한 코어 · 물리 메모리 미확인 \(visible.reduce(0) { $0 + $1.estimatedCount })개는 RSS로 표시"
        )
        .font(.caption).foregroundStyle(muted).frame(maxWidth: .infinity, alignment: .leading)
      }
    }
  }
  func leader(_ group: Group, metric: String, value: String) -> some View {
    Button {
      selection = 0
      query = String(group.id.pid)
      expanded = group.id
    } label: {
      HStack(spacing: 7) {
        Text(metric).font(.caption).foregroundStyle(muted).frame(width: 38, alignment: .leading)
        Text(
          group.projectKey == nil && !m.capture
            ? group.name : group.link.project + " · " + group.name
        )
        .lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 2)
        Text(value).fontWeight(.semibold)
        Image(systemName: "chevron.right").font(.caption).foregroundStyle(muted)
      }.contentShape(Rectangle())
    }.buttonStyle(.plain).help("이 프로세스 트리 보기 · CPU 100%는 한 코어")
  }

  var requests: some View {
    VStack(alignment: .leading, spacing: 10) {
      LiveControl(m: m)
      Divider().padding(.vertical, 6)
      if let impact = m.latestImpact {
        ImpactPanel(impact: impact)
        Divider()
      }
      ProtectionEvidence(m: m)
      Divider().padding(.vertical, 6)
      let leaders = WorkLeaders(groups: m.groups)
      HStack {
        Text("사용량이 큰 개발 작업").font(.headline)
        Spacer()

      }
      if let cpu = leaders.cpu {
        leader(cpu, metric: "CPU", value: decimal(cpu.cpu ?? 0) + "%")
      } else {
        Text("CPU 1% 이상인 개발 작업 없음").foregroundStyle(muted).font(.callout)
      }
      if let mem = leaders.memory {
        leader(
          mem, metric: "메모리",
          value: mem.displayMemory >= 1024
            ? decimal(mem.displayMemory / 1024) + " GiB" : decimal(mem.displayMemory) + " MiB")
      }
      Divider()

      HStack {
        Text("직접 배정").font(.headline)
        Spacer()
        Text("실행 \(ControlStatus(state:state).active)건 · 대기 \(state.waiting)건")
      }
      Text(ControlStatus(state: state).effect).font(.callout).foregroundStyle(muted)
        .help("현재 대기 중인 요청이 없으면 최근 기록 48개 중 1초 이상 기다린 뒤 시작한 요청을 합산합니다. 절약한 시간이 아닙니다.")
      if !state.jobs.isEmpty {
        ScrollView {
          let order = state.queue(now: clock).map { state.jobs[$0].id }
          ForEach(state.jobs) { job in
            VStack(alignment: .leading, spacing: 5) {
              HStack {
                Text(job.displayName + (m.capture ? "" : " · PID \(job.owner.pid)")).fontWeight(
                  .semibold)
                Spacer()
                Text(
                  job.started == nil
                    ? "대기 \((order.firstIndex(of: job.id) ?? 0) + 1)순위 · \(Int(max(0,clock-job.queued)))초"
                    : (job.detached || !state.enabled ? "관찰만" : "실행 \(job.granted)개")
                ).foregroundStyle(job.started == nil ? ink : accent)
              }
              Text(job.orphan ? "부모 종료 · 남은 자식 관찰 중" : job.reason).foregroundStyle(muted)
              if let n = job.routed {
                Text(n == 0 ? "세션 빌드 · 요청 미확인" : "세션 빌드 · 요청 \(n)건 확인").font(.caption)
              }
              if job.canResize, let next = job.suggested, next != job.granted {
                Text(next == 0 ? "다음 배치 대기 권장" : "다음 배치 권장 \(next)개").foregroundStyle(ink)
              }
              if job.peak > 0 {
                Text("최고 RSS \(decimal(job.peak)) MiB").font(.caption).foregroundStyle(muted)
              }
              Divider()
            }
          }
        }.frame(maxHeight: 130)
      }
      HStack {
        Text("최근 기록").font(.headline)
        Spacer()
        Button(newest ? "최신순 ↓" : "오래된순 ↑") { newest.toggle() }.buttonStyle(.link)
      }.padding(.top, 5)
      Divider()
      LazyVStack(alignment: .leading, spacing: 10) {
        ForEach(newest ? Array((state.decisions ?? []).reversed()) : (state.decisions ?? [])) {
          entry in
          HStack(alignment: .top, spacing: 9) {
            Text(
              Date(timeIntervalSince1970: entry.timestamp),
              format: .dateTime.hour().minute().second()
            ).foregroundStyle(muted)
            VStack(alignment: .leading, spacing: 3) {
              Text(entry.detail).lineLimit(2).fixedSize(horizontal: false, vertical: true)
              Text("동시 실행 목표 \(entry.capacity)개 · 대기 \(entry.waiting)건")
                .foregroundStyle(muted).font(.caption)
            }
            Spacer(minLength: 0)
          }.font(.system(size: 12))
        }
      }
      if m.guidance.automatic.enabled || !m.guidance.cycles.isEmpty || m.guidance.accepted > 0 {
        Text(m.guidance.overview + " · 접수 " + String(m.guidance.accepted) + "건").font(.caption)
          .foregroundStyle(muted)
      }
    }
  }
}

struct MenuSummary: View {
  @ObservedObject var m: Monitor
  var body: some View {
    let state = m.scheduler
    let sample = state.latest
    let current = ControlStatus(state: state, relief: m.reliefStats)
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("YEOYU").font(.system(size: 15, weight: .bold))
        Text("AI \(m.watch.live)").fontWeight(.medium)
        if m.watch.warnings > 0 { Text("주의 \(m.watch.warnings)").foregroundStyle(.red) }
        Spacer()
        Circle().fill(Color.blue).frame(width: 8, height: 8)
        Text("실행 \(current.active)건").fontWeight(.medium)
        Circle().fill(Color.orange).frame(width: 8, height: 8)
        Text("대기 \(state.waiting)건").fontWeight(.medium)
      }
      HStack {
        Label(
          m.failure == nil ? current.phase : "상태 확인 실패",
          systemImage: m.failure == nil ? current.icon : "exclamationmark.triangle.fill"
        )
        .font(.system(size: 14, weight: .semibold))
        Spacer()
        Text(state.enabled ? "자동 조절 켜짐" : "관찰만")
      }
      ActivityMeter(state: state)
      Text(m.failure ?? current.detail).lineLimit(3)
        .fixedSize(horizontal: false, vertical: true)
      Text(m.reliefStats.active > 0 || state.jobs.isEmpty ? m.reliefStats.summary : current.effect)
        .font(.callout).lineLimit(1).minimumScaleFactor(0.85)
      Divider()
      if let impact = m.latestImpact {
        Text(impact.summary).fontWeight(.semibold)
      } else if let top = WorkLeaders(groups: m.groups).cpu,
        Date().timeIntervalSince(m.lastVisibleUpdate) < 8
      {
        Text("개발 CPU 최다 · " + top.name + "  " + decimal(top.cpu ?? 0) + "%").lineLimit(1)
          .fontWeight(.semibold)
      } else {
        Text(state.enabled ? "새 빌드와 테스트는 Mac의 여유에 맞춰 시작합니다." : "조절이 꺼져 있습니다.").font(.callout)
      }
      HStack {
        Text(sample.cpu < 0 ? "CPU 측정 중" : "CPU \(Int(sample.cpu))%")
        Spacer()
        Text("메모리 \(sample.memoryName)")
        Spacer()
        Text("여유 \(decimal(sample.spare)) GiB")
      }.font(.system(size: 13, weight: .medium))
    }.foregroundStyle(Color(nsColor: .labelColor)).font(.system(size: 13))
      .monospacedDigit().padding(16).frame(width: 360, height: 232, alignment: .leading)
      .background(Color(nsColor: .windowBackgroundColor))
  }
}

struct AnalysisPanel: View {
  let state: Scheduler
  @State private var limit = min(4, cores)
  @State private var copied = false
  @State private var order = TableOrder(field: PredictionField.grant)
  @State private var newest = true
  let kinds: [Kind] = [.batch, .jest, .playwright, .job, .io]
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text("지금 시작한다면").font(.headline)
          Spacer()
          Stepper("최대 \(limit)개", value: $limit, in: 1...max(2, cores))
        }
        Text("현재 동시 실행 목표 \(state.capacity)개 · 일반 명령은 1개, 병렬 빌드는 워커 수만큼 계산합니다.").fontWeight(.medium)
        Text("아래는 각각 따로 요청한 경우의 예상치입니다. 실제 작업은 시작하지 않습니다.")
          .font(.callout).foregroundStyle(muted)
        HStack {
          SortTitle("작업 종류", .name, $order, text: true).frame(width: 90, alignment: .leading)
          SortTitle("예상 배정", .grant, $order)
          Spacer()
          SortTitle("개당 예약량", .memory, $order).frame(width: 90, alignment: .trailing)
          SortTitle("예측 근거", .samples, $order).frame(width: 76, alignment: .trailing)
        }.font(.caption).foregroundStyle(muted)
        ScrollView {
          VStack(spacing: 0) {
            ForEach(kinds.map(forecast).sorted(by: order.precedes), id: \.kind) { result in
              Divider()
              forecastRow(result)
            }
          }
        }
        Text(
          "배정 가능 \(Int(state.remainingMiB)) / 예산 \(Int(state.memoryBudget)) MiB · 일반 명령과 I/O는 시작만 조절"
        )
        .foregroundStyle(muted).font(.caption)
      }.frame(maxWidth: .infinity).padding(20)
      Divider()
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text("목표와 압력 변화").font(.headline)
          Spacer()
          Button(newest ? "최신순 ↓" : "오래된순 ↑") { newest.toggle() }.buttonStyle(.link)
        }
        Divider()
        ScrollView {
          let events =
            newest ? Array((state.transitions ?? []).reversed()) : (state.transitions ?? [])
          if events.isEmpty {
            Text("목표 수가 바뀌거나 압력이 지속되면 여기에 당시 측정값이 표시됩니다.")
              .frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(muted)
          }
          ForEach(Array(events.enumerated()), id: \.offset) { _, event in
            eventRow(event)
            Divider()
          }
        }
        Text("시각과 자원 수치만 복사합니다. 경로, 명령, PID와 세션 정보는 제외합니다.")
          .font(.caption).foregroundStyle(muted)
        Button {
          if let data = try? JSONEncoder().encode(ResourceReport(state)) {
            NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
            copied = NSPasteboard.general.setString(
              String(decoding: data, as: UTF8.self), forType: .string)
          }
        } label: {
          Label(copied ? "복사됨" : "익명 요약 복사", systemImage: copied ? "checkmark" : "doc.on.doc")
        }.onChange(of: state.latest.time) { _ in copied = false }
      }.frame(width: 335).padding(20)
    }
  }
  func forecast(_ kind: Kind) -> Forecast {
    let now = clock
    let request = Lease(
      owner: Identity(0, 0), kind: kind, limit: [.job, .io].contains(kind) ? 1 : limit,
      priority: 0, queued: now, touched: now)
    return state.forecast(request, now: now)
  }
  func forecastRow(_ f: Forecast) -> some View {
    return VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(f.title).fontWeight(.semibold).frame(
          width: 90, alignment: .leading)
        Text(f.wouldGrant == 0 ? "대기" : "\(f.wouldGrant) / \(f.limit)")
          .fontWeight(.semibold).foregroundStyle(f.wouldGrant == 0 ? ink : accent).frame(
            width: 42, alignment: .leading)
        GeometryReader { proxy in
          ZStack(alignment: .leading) {
            Capsule().fill(ink.opacity(0.08))
            Capsule().fill(accent).frame(
              width: proxy.size.width * CGFloat(f.wouldGrant) / CGFloat(f.limit))
          }
        }.frame(height: 7).accessibilityHidden(true)
        Text("\(f.estimateMiB) MiB").frame(width: 90, alignment: .trailing)
        Text(f.recentSamples > 0 ? "최근 \(f.recentSamples)회" : f.learned ? "이전 이력" : "기본값")
          .frame(width: 76, alignment: .trailing).foregroundStyle(muted)
      }
      if f.wouldGrant < f.limit {
        Text(f.reason).font(.caption).foregroundStyle(f.wouldGrant == 0 ? ink : muted)
      }
    }.padding(.vertical, 10).help(f.reason)
  }
  func eventRow(_ e: Transition) -> some View {
    let sample = Sample(pressure: e.pressure, heat: e.heat)
    return VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text("\(e.from) → \(e.to)개").bold().foregroundStyle(e.to > e.from ? accent : ink)
        Text("배정 \(e.reserved) · 대기 \(e.waiting)").foregroundStyle(muted)
        Spacer()
        Text(
          Date(timeIntervalSince1970: e.timestamp),
          format: .dateTime.month().day().hour().minute().second())
      }
      Text(
        "CPU \(e.cpu.map { "\(Int($0))%" } ?? "—") · 메모리 \(sample.memoryName) · 열 \(sample.thermalName)"
      )
      if let swap = e.swapMiBPerSecond, abs(swap) >= 1 {
        Text(String(format: "스왑 %+.0f MiB/s", swap)).foregroundStyle(muted)
      }
    }.font(.callout).padding(.vertical, 4)
  }
}

struct AutoAdvicePanel: View {
  @ObservedObject var m: Monitor
  var body: some View {
    let g = m.guidance
    let enabled = g.automatic.enabled
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("Orca 자동 안내").font(.headline)
        Spacer()
        if !enabled && !m.guide && !m.capture {
          Button("개별 선택…") {
            m.openAdvice = true
            m.guide = true
          }.buttonStyle(.link)
        }
        Toggle("Orca 자동 안내", isOn: Binding(get: { enabled }, set: { _ in m.toggleAutomatic() }))
          .labelsHidden().toggleStyle(.switch).controlSize(.small)
          .disabled(!m.scheduler.enabled || m.capture)
      }
      Text(
        !m.scheduler.enabled
          ? "상단의 자동 조절을 먼저 켜세요."
          : enabled
            ? "부하가 큰 개발 도구와 연결되는 채팅에만 보류와 재개를 요청합니다."
            : "부하가 큰 도구와 작업 폴더가 일치하는 채팅에 새 빌드와 테스트를 미뤄 달라고 요청합니다."
      )
      .font(.callout).fixedSize(horizontal: false, vertical: true)
      if enabled || !g.cycles.isEmpty || g.accepted > 0 || !g.status.isEmpty {
        HStack {
          Text("접수 \(g.accepted)건").fontWeight(.medium)
          Spacer()
          Text("보류 \(g.pauses)건 · 재개 \(g.resumes)건").monospacedDigit()
        }.help("이번 실행 중 Orca가 접수한 요청입니다. 실제 이행은 에이전트가 결정합니다.")
        if !g.status.isEmpty { Text(g.status).font(.caption).foregroundStyle(muted).lineLimit(2) }
      }
    }
  }
}
