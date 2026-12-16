import AppKit
import SwiftUI

private let ink = Color(nsColor: .labelColor)
private let muted = Color(nsColor: .secondaryLabelColor)
private let accent = Color(nsColor: .systemBlue)
private let amber = Color(nsColor: .systemOrange)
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
  let selection = LaunchSelection()
  var cpuByProcess = [Identity: Double]()
  @Published var failure: String?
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
    let catalog = orca.catalog
    queue.async { [self] in
      do {
        let state = try broker.turn { s, _ in if let enabled { s.enabled = enabled } }
        var report = [Group]()
        var cpu = [Identity: Double]()
        if visible {
          let forest = Forest()
          let time = clock
          report = forest.groups(roots: state.roots, previous: previous, interval: time - lastTime)
          let current = (time - (catalog?.sampled ?? 0) < 100) ? catalog : nil
          let projects = ProjectMap(adapter: current)
          report = projects.annotate(report, forest: forest, state: state)
          report = mergeSessions(
            report,
            jobs: state.jobs.filter { job in
              guard let current, let target = job.session, let path = projects.path(for: job.owner)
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
          lastTime = time
          previous = forest
        }
        let next = report
        let perProcess = cpu
        let measured = previous
        DispatchQueue.main.async { [self] in
          scheduler = state
          failure = nil
          if visible, revision == orca.revision, let measured {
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
            row(
              4, "다른 도구와 에이전트에 전달할 지시문",
              "먼저 " + cli + " check 로 확인하세요. 일반 명령은 " + cli + " run -- 뒤에 붙이고, 독립 작업은 " + cli
                + " batch -- 명령1 ::: 명령2 로 나누세요.")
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
              "Claude Code는 시작 안내와 일부 Jest·Playwright 명령 변경을 제안합니다. 승인 여부는 직접 결정하세요. 옵션 없이 새 세션을 열면 해제됩니다."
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
        Text("자동 조절을 끄면 새 요청은 1개씩 통과하고 훅 안내는 중단됩니다.").foregroundStyle(muted)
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
  @State var sortCPU = false
  @State var scope = 0
  @State var expanded: Identity?
  var state: Scheduler { m.scheduler }
  var s: Sample { state.latest }
  var color: Color { state.capacity == 0 || state.streak >= 2 ? amber : accent }
  var list: [Group] {
    let development = m.groups.filter(\.development)
    let rows = scope == 0 ? development : scope == 1 ? ProjectMap.totals(development) : m.groups
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return rows.filter { group in
      term.isEmpty || group.name.localizedCaseInsensitiveContains(term)
        || group.link.project.localizedCaseInsensitiveContains(term)
        || group.memberKeys.contains { key in
          String(key.pid) == term
            || m.forest.index[key.pid]?.safeName.localizedCaseInsensitiveContains(term) == true
        }
    }.sorted {
      if scope != 2 && $0.managed != $1.managed { return $0.managed }
      if scope != 2 && ($0.projectKey == nil) != ($1.projectKey == nil) {
        return $1.projectKey == nil
      }
      return sortCPU ? ($0.cpu ?? -1) > ($1.cpu ?? -1) : $0.rss > $1.rss
    }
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
          Text("디스크").tag(DashboardPage.disk)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 254)
        Button("도구 실행") { m.guide = true }
        Toggle(
          "연결 작업 자동 조절", isOn: Binding(get: { state.enabled }, set: { m.refresh(enabled: $0) })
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
      .sheet(isPresented: $m.guide) { Guide(m: m) }
  }

  @ViewBuilder var resources: some View {
    HStack(spacing: 22) {
      Metric(
        name: "CPU 사용률", value: s.cpu < 0 ? "측정 중" : decimal(s.cpu),
        unit: s.cpu < 0 ? "" : "%", detail: "열 상태  " + s.thermalName, tint: accent,
        data: m.trend.map(\.cpu).filter { $0 >= 0 }, base: 100)
      Divider()
      Metric(
        name: "메모리 압력", value: s.memoryName, unit: "",
        detail: s.compressed < 0
          ? "압축량 미확인" : "압축 \(decimal(s.compressed)) GiB · 여유 \(decimal(s.spare)) GiB",
        tint: s.pressure == 1 ? accent : amber, data: m.trend.map(\.compressed).filter { $0 >= 0 }
      ).help("그래프는 압축 메모리 변화를 표시합니다.")
      Divider()
      Metric(
        name: "스왑 변화",
        value: s.delta.map { String(format: "%+.1f", $0) } ?? "—", unit: "MiB/s",
        detail: s.swap < 0 ? "사용량 미확인" : "현재 \(decimal(s.swap)) GiB 사용", tint: accent,
        data: m.trend.compactMap(\.delta))
      Divider()
      Metric(
        name: "디스크 I/O", value: s.read == nil ? "—" : decimal(s.io),
        unit: "MiB/s", detail: s.disk < 0 ? "여유 미확인" : "여유 \(decimal(s.disk)) GiB",
        tint: accent, data: m.trend.compactMap { $0.read == nil ? nil : $0.io }
      )
      .help("읽기 \(decimal(s.read ?? 0)) · 쓰기 \(decimal(s.write ?? 0)) MiB/s")
    }.fixedSize(horizontal: false, vertical: true).padding(.horizontal, 22).padding(.vertical, 18)
    Divider()
    capacity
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
      Text("이 Mac에만 저장")
    }.foregroundStyle(muted).font(.caption).padding(.horizontal, 20).padding(.vertical, 9)
      .background(mist)
  }
  var capacity: some View {
    HStack(spacing: 14) {
      Circle().fill(state.enabled ? color : muted).frame(width: 7, height: 7)
      Text(state.enabled ? state.reason : "자동 조절 꺼짐").fontWeight(.medium)
        .lineLimit(1).minimumScaleFactor(0.8)
      if !state.enabled || state.reserved > state.capacity {
        Text(state.enabled ? "실행 중인 작업 유지" : "새 작업은 한 개씩 통과").foregroundStyle(muted)
      }
      Spacer()
      Text("배정 \(state.reserved) / 목표 \(state.capacity)")
        .help("현재 실행 중인 작업은 유지하고 다음 묶음부터 새 목표를 적용합니다.")
      Text("대기 \(state.waiting)건").foregroundStyle(muted)
    }.padding(.horizontal, 22).padding(.vertical, 12).background(ink.opacity(0.025))
  }
  var consumers: some View {
    VStack(spacing: 10) {
      HStack {
        Picker("", selection: $scope) {
          Text("개발 작업").tag(0)
          Text("프로젝트").tag(1)
          Text("전체").tag(2)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 234)
        TextField("이름 · PID", text: $query).textFieldStyle(.roundedBorder)
          .help("프로젝트 이름, 프로세스 이름 또는 PID로 검색")
        Picker("", selection: $sortCPU) {
          Text("메모리").tag(false)
          Text("CPU").tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 130)
      }
      HStack {
        Text("프로젝트  /  프로세스 트리")
        Spacer()
        Text("참여 상태").frame(width: 76)
        Text("프로세스").frame(width: 54)
        Text("CPU").frame(width: 66, alignment: .trailing)
        Text("RSS 합계").frame(width: 77, alignment: .trailing)
      }.font(.caption).foregroundStyle(muted)
      ScrollView {
        LazyVStack(spacing: 0) {
          if list.isEmpty {
            Text(query.isEmpty ? "실행 중인 작업이 없습니다." : "검색 결과가 없습니다.")
              .foregroundStyle(muted).padding(.vertical, 24)
          }
          ForEach(list.prefix(100)) { g in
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
                Text(g.link.project).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(
                  g.name + (m.capture || g.rootCount > 0 ? "" : " · \(g.id.pid)") + " · "
                    + g.link.detail
                ).font(.caption)
                  .foregroundStyle(muted).lineLimit(1)
              }
              Spacer(minLength: 3)
              Text(g.mode).font(.system(size: 11, weight: .medium))
                .foregroundStyle(g.managed ? accent : muted).frame(width: 76)
              Text("\(g.count)").frame(width: 54)
              Text(g.cpu.map { decimal($0) + "%" } ?? "—").frame(width: 66, alignment: .trailing)
              Text(g.rss >= 1024 ? decimal(g.rss / 1024) + " GiB" : decimal(g.rss) + " MiB").frame(
                width: 77, alignment: .trailing)
            }.frame(height: 49).help(g.link.project + " · " + g.link.detail + " · 하위 프로세스 포함")
            if expanded == g.id && !m.capture {
              ForEach(m.forest.tree(g), id: \.key) { row in
                HStack {
                  Text(row.name).padding(.leading, CGFloat(row.depth * 13 + 20))
                  Text("PID \(row.key.pid)").foregroundStyle(muted)
                  Spacer()
                  Text(m.cpuByProcess[row.key].map { decimal($0) + "%" } ?? "—")
                    .frame(width: 66, alignment: .trailing)
                  Text("\(decimal(row.rss)) MiB").frame(width: 77, alignment: .trailing)
                }.font(.caption).padding(.vertical, 3)
              }
            }
          }
        }
      }
      Text(
        m.capture
          ? "공유용 화면 · 이름과 식별자 숨김" : "화살표로 하위 프로세스를 펼치세요. CPU 100%는 한 코어 기준입니다."
      )
      .font(.caption).foregroundStyle(muted).frame(maxWidth: .infinity, alignment: .leading)
    }
  }
  var requests: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text("연결한 작업").font(.headline)
        Spacer()
        Text(
          "\(state.jobs.filter{!$0.detached && $0.started != nil && state.enabled}.count)건 · 대기 \(state.waiting)건"
        ).foregroundStyle(muted)
      }
      Divider()
      if state.jobs.isEmpty {
        Text("에이전트를 여기서 시작하면 실행 시점을 조절합니다. 이미 실행 중인 작업은 관찰만 합니다.")
          .font(.callout).foregroundStyle(muted).fixedSize(horizontal: false, vertical: true)
        Button("Codex · Claude Code · agy 등 실행") { m.guide = true }.buttonStyle(.link)
      } else {
        ScrollView {
          let order = state.queue(now: clock).map { state.jobs[$0].id }
          ForEach(state.jobs) { job in
            VStack(alignment: .leading, spacing: 5) {
              HStack {
                Text(m.capture ? job.label : job.title).fontWeight(
                  .semibold)
                Spacer()
                Text(
                  job.started == nil
                    ? "대기 \((order.firstIndex(of: job.id) ?? 0) + 1)순위 · \(Int(max(0,clock-job.queued)))초"
                    : (job.detached || !state.enabled ? "관찰만" : "실행 \(job.granted)개")
                ).foregroundStyle(job.started == nil ? amber : accent)
              }
              Text(job.orphan ? "부모 종료 · 남은 자식 관찰 중" : job.reason).foregroundStyle(muted)
              if let n = job.routed {
                Text(n == 0 ? "세션 빌드 · 요청 미확인" : "세션 빌드 · 요청 \(n)건 확인").font(.caption)
              }
              if job.canResize, let next = job.suggested, next != job.granted {
                Text(next == 0 ? "다음 배치 대기 권장" : "다음 배치 권장 \(next)개").foregroundStyle(amber)
              }
              Text("우선순위 \(job.priority) · 최고 RSS \(decimal(job.peak)) MiB").font(.caption)
                .foregroundStyle(muted)
              Divider()
            }
          }
        }.frame(maxHeight: 205)
      }
      HStack {
        Text("최근 판단").font(.headline)
        Spacer()
        Text("최대 48건").foregroundStyle(muted).font(.caption)
      }.padding(.top, 5)
      Divider()
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 10) {
          ForEach((state.decisions ?? []).reversed()) { entry in
            HStack(alignment: .top, spacing: 9) {
              Text(
                Date(timeIntervalSince1970: entry.timestamp),
                format: .dateTime.hour().minute().second()
              ).foregroundStyle(muted)
              VStack(alignment: .leading, spacing: 3) {
                Text(entry.detail).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text("배정 \(entry.reserved) / 목표 \(entry.capacity) · 대기 \(entry.waiting)")
                  .foregroundStyle(muted).font(.caption)
              }
              Spacer(minLength: 0)
            }.font(.system(size: 12))
          }
        }
      }
      if m.orca.enabled { Text("Orca · " + m.orca.status).font(.caption).foregroundStyle(muted) }
    }
  }
}

struct MenuSummary: View {
  @ObservedObject var m: Monitor
  var body: some View {
    let state = m.scheduler
    let sample = state.latest
    VStack(alignment: .leading, spacing: 7) {
      HStack {
        Text("YEOYU").font(.headline)
        Spacer()
        Text("배정 \(state.reserved)/\(state.capacity) · 대기 \(state.waiting)")
      }
      Text(m.failure ?? (state.enabled ? state.reason : "자동 조절 끔"))
        .foregroundStyle(
          !state.enabled
            ? Color.secondary
            : state.capacity == 0 || state.streak > 0 || m.failure != nil ? .orange : .primary
        )
        .lineLimit(2)
      HStack {
        Text(sample.cpu < 0 ? "CPU 측정 중" : "CPU \(Int(sample.cpu))%")
        Spacer()
        Text("메모리 \(sample.memoryName)")
        Spacer()
        Text("배정 가능 \(Int(state.remainingMiB)) MiB")
      }.font(.caption).foregroundStyle(.secondary)
    }.monospacedDigit().padding(.horizontal, 16).frame(width: 302, height: 90)
  }
}

struct AnalysisPanel: View {
  let state: Scheduler
  @State private var limit = min(4, cores)
  @State private var copied = false
  let kinds: [Kind] = [.batch, .jest, .playwright, .job, .io]
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text("지금 시작한다면").font(.headline)
          Spacer()
          Stepper("최대 \(limit)개", value: $limit, in: 1...max(2, cores))
        }
        Text("종류별로 하나씩 요청했을 때의 예상치입니다. 실행하거나 예약하지 않습니다.")
          .font(.callout).foregroundStyle(muted)
        HStack {
          Text("작업 종류").frame(width: 90, alignment: .leading)
          Text("예상 배정")
          Spacer()
          Text("개당 예약량").frame(width: 90, alignment: .trailing)
          Text("예측 근거").frame(width: 76, alignment: .trailing)
        }.font(.caption).foregroundStyle(muted)
        ScrollView {
          VStack(spacing: 0) {
            ForEach(kinds, id: \.self) { kind in
              Divider()
              forecastRow(kind)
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
          Text("최근 24건").foregroundStyle(muted)
        }
        Divider()
        ScrollView {
          let events = (state.transitions ?? []).reversed()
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
  func forecastRow(_ kind: Kind) -> some View {
    let now = clock
    let request = Lease(
      owner: Identity(0, 0), kind: kind, limit: [.job, .io].contains(kind) ? 1 : limit,
      priority: 0, queued: now, touched: now)
    let f = state.forecast(request, now: now)
    let label: [Kind: String] = [
      .job: "일반 명령", .batch: "병렬 명령", .io: "디스크 I/O",
      .jest: "Jest", .playwright: "Playwright",
    ]
    return VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text(label[kind] ?? kind.rawValue).fontWeight(.semibold).frame(
          width: 90, alignment: .leading)
        Text(f.wouldGrant == 0 ? "대기" : "\(f.wouldGrant) / \(f.limit)")
          .fontWeight(.semibold).foregroundStyle(f.wouldGrant == 0 ? amber : accent).frame(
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
        Text(f.reason).font(.caption).foregroundStyle(f.wouldGrant == 0 ? amber : muted)
      }
    }.padding(.vertical, 10).help(f.reason)
  }
  func eventRow(_ e: Transition) -> some View {
    let sample = Sample(pressure: e.pressure, heat: e.heat)
    return VStack(alignment: .leading, spacing: 4) {
      HStack {
        Text("\(e.from) → \(e.to)개").bold().foregroundStyle(e.to > e.from ? accent : amber)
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
