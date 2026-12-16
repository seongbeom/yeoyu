import AppKit
import SwiftUI

private let ink = Color(nsColor: .labelColor)
private let muted = Color(nsColor: .secondaryLabelColor)
private let accent = Color(nsColor: .systemBlue)
private let mist = Color(nsColor: .windowBackgroundColor)
private let surface = Color(nsColor: .textBackgroundColor)

enum DashboardPage { case live, analysis, disk }

final class Monitor: ObservableObject {
  @Published var scheduler = Scheduler()
  @Published var trend = [Sample]()
  @Published var groups = [Group]()
  @Published var page = DashboardPage.live
  @MainActor let storage = DiskModel()
  @Published var guide = false
  @Published var adviceImpact: WorkImpact?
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
    let catalog = orca.catalog
    queue.async { [self] in
      do {
        let state = try broker.turn { s, _ in if let enabled { s.enabled = enabled } }
        var report = [Group]()
        var cpu = [Identity: Double]()
        var busy = [BusyTool]()
        if visible || automatic {
          let forest = Forest(detailed: visible)
          let time = clock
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
        let latestBusy = busy
        let next = report
        let perProcess = cpu
        let measured = previous
        DispatchQueue.main.async { [self] in
          busyTools = adviceRevision == guidance.revision ? latestBusy : []
          scheduler = state
          failure = nil
          if visible, revision == orca.revision, let measured {
            lastVisibleUpdate = Date()
            cpuByProcess = perProcess
            groups = next
            forest = measured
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
      } catch { DispatchQueue.main.async { self.failure = "상태를 읽지 못했습니다. 상태 폴더 권한과 디스크를 확인하세요." } }
    }
  }
}

struct Plot: View {
  var values: [Double]
  var tint: Color
  var floor: Double = 0.1
  var body: some View {
    Canvas { ctx, size in
      guard !values.isEmpty else { return }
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
      ctx.stroke(line, with: .color(tint), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
      ctx.fill(
        Path(ellipseIn: CGRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4)), with: .color(tint)
      )
    }.frame(height: 30)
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
            row(17, "이 터미널에서만 빌드 조절 · 새 셸은 exit로 종료", cli + " guard -- /bin/zsh -f")
            row(18, "연결 확인 · 현재 셸의 scoped 목록과 요청 수", cli + " doctor")
            row(1, "현재 여유와 대기 수 확인", cli + " check")
            row(
              13, "실행하지 않고 1 GiB 이상 예약 가능한지 확인", cli + " plan job --memory-mib 1024 -- /bin/sleep 5"
            )
            row(2, "시작 조절 · 예시의 /bin/sleep 5를 원하는 명령으로 교체", cli + " run -- /bin/sleep 5")
            row(3, "디스크 작업 · 혼잡할 때 시작 유예", cli + " run io -- /usr/bin/du -sh .")
            row(4, "에이전트에게 전달할 안내문", AgentAdvice.reduce.message)
            Text("래퍼 없이 시작한 작업은 관찰만 합니다. 일반 명령의 내부 스레드는 변경하지 않습니다. 연결을 끝내려면 원래 명령을 직접 실행하세요.")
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
              "Claude Code에는 시작할 때만 안내를 전달합니다. 명령을 읽거나 변경하지 않습니다. 옵션 없이 새 세션을 열면 해제됩니다."
            )
            row(8, "Claude Code · 이번 세션만", "claude --settings \"$(" + cli + " claude-settings)\"")
            Text(
              "Codex는 시작·재개 안내만 제공합니다. Git 루트에서 기존 .codex/hooks.json이 없을 때만 만듭니다. 검토 후 신뢰하세요. 공유 저장소에 올리지 마세요."
            )
            row(9, "Codex · 프로젝트 훅 미리보기", cli + " codex-hooks")
            row(10, "Codex · 새 프로젝트 훅 생성", cli + " codex-enable")
            row(11, "Codex · 변경되지 않은 원본만 보관 후 해제", cli + " codex-disable")
            Text(
              "Antigravity는 에이전트 탭의 프로젝트 안내에서 .agents/hooks.json을 추가하거나 해제합니다. 시작 상태만 전달합니다. Gemini CLI는 시작 조절과 관찰을 지원합니다."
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

struct Dashboard: View {
  @ObservedObject var m: Monitor
  @State var query = ""
  @State private var order = TableOrder(field: ProcessField.memory)
  @State private var newest = true
  @State var scope = 2
  @State var expanded: Identity?
  var state: Scheduler { m.scheduler }
  var s: Sample { state.latest }
  var list: [Group] {
    let development = m.groups.filter(\.development)
    let rows = scope == 0 ? development : scope == 1 ? ProjectMap.totals(development) : m.groups
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return rows.filter { group in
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
      HStack(spacing: 16) {
        Text("YEOYU").font(.system(size: 18, weight: .semibold)).tracking(0.4)
          .accessibilityLabel("YEOYU, 여유")
        Text("\(cores)코어 · \(Int(Double(ProcessInfo.processInfo.physicalMemory)/bytesPerGiB)) GiB")
          .foregroundStyle(muted).font(.callout)
        Spacer()
        Picker("화면", selection: $m.page) {
          Text("실시간 작업").tag(DashboardPage.live)
          Text("배정 분석").tag(DashboardPage.analysis)
          if m.page == .disk { Text("디스크").tag(DashboardPage.disk) }
        }.labelsHidden().pickerStyle(.segmented).frame(width: m.page == .disk ? 254 : 196)
        Button("빌드 · 테스트…") { if !m.capture { ProjectBuild.choose(selection: m.selection) } }
        Button("도구 실행") { m.guide = true }
        Toggle(
          "자동 조절", isOn: Binding(get: { state.enabled }, set: { m.refresh(enabled: $0) })
        )
        .toggleStyle(.switch).controlSize(.small)
        .help("연결한 작업의 시작과 다음 묶음을 조절합니다. 다른 작업은 관찰만 합니다.")
      }.padding(.horizontal, 22).padding(.vertical, 16).background(mist)
      Divider()
      if let error = m.failure { Text(error).foregroundStyle(.red) }
      if m.page == .disk {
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
      .sheet(
        isPresented: $m.guide, onDismiss: { m.openAdvice = false },
        content: {
          Guide(m: m, page: m.openAdvice ? 3 : -1)
        })
  }

  @ViewBuilder var resources: some View {
    ControlStrip(state: state)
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
    if m.page == .analysis {
      AnalysisPanel(state: state)
    } else {
      HStack(spacing: 0) {
        consumers.frame(maxWidth: .infinity).padding(20)
        Divider()
        requests.frame(width: 335).padding(20)
      }
    }
    Divider()
    HStack {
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
    let visible = list
    let maxCPU = max(1, visible.compactMap(\.cpu).max() ?? 1)
    let maxMemory = max(1, visible.map(\.displayMemory).max() ?? 1)
    return VStack(spacing: 10) {
      HStack {
        Picker("", selection: $scope) {
          Text("개발 작업").tag(0)
          Text("프로젝트").tag(1)
          Text("전체").tag(2)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 234)
        TextField("이름 · PID", text: $query).textFieldStyle(.roundedBorder)
          .help("프로젝트 이름, 프로세스 이름 또는 PID로 검색")
        if !query.isEmpty {
          Button("검색 지우기") { query = "" }.buttonStyle(.link)
        }
      }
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
                .foregroundStyle(g.managed ? accent : muted).frame(width: 76)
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
  func leader(_ group: Group, metric: String, value: String) -> some View {
    Button {
      scope = 0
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
      let leaders = WorkLeaders(groups: m.groups)
      HStack {
        Text("사용량이 큰 개발 작업").font(.headline)
        Spacer()
        Button("연동 설정…") {
          m.openAdvice = true
          m.guide = true
        }.buttonStyle(.link)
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
      if let impact = m.latestImpact {
        ImpactPanel(impact: impact)
        Divider()
      }
      HStack {
        Text("연결 작업").font(.headline)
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
      ScrollView {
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
    let current = ControlStatus(state: state)
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("YEOYU").font(.system(size: 15, weight: .bold))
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
        Text(state.enabled ? "연결 작업 자동" : "관찰만")
      }
      ActivityMeter(state: state)
      Text(m.failure ?? current.detail).lineLimit(3)
        .fixedSize(horizontal: false, vertical: true)
      Text(current.effect).font(.callout).lineLimit(1).minimumScaleFactor(0.85)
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
