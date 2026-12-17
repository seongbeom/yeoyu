import SwiftUI

enum WatchField { case title, cpu, memory, write, count, mode }

extension WatchReport {
  func matching(
    query: String, scope: Int, order: TableOrder<WatchField>, modes: [Identity: String] = [:]
  ) -> [AgentTree] {
    let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
    return trees.filter { tree in
      (scope == 0 || (scope == 1 && !tree.live) || (scope == 2 && tree.warning != nil))
        && (query.isEmpty || tree.name.localizedCaseInsensitiveContains(query)
          || ProjectMap.label(tree.project).localizedCaseInsensitiveContains(query)
          || tree.members.contains {
            String($0.pid) == query
              || ports[$0]?.contains(where: { String($0) == query }) == true
          })
    }.sorted { a, b in
      let tie = a.id.pid < b.id.pid
      switch order.field {
      case .mode: return order.name(modes[a.id] ?? "", modes[b.id] ?? "", tie: tie)
      case .title: return order.name(a.name, b.name, tie: tie)
      case .cpu: return order.before(a.current.cpu, b.current.cpu, tie: tie)
      case .memory: return order.before(a.current.memory, b.current.memory, tie: tie)
      case .write: return order.before(a.current.write, b.current.write, tie: tie)
      case .count: return order.before(a.members.count, b.members.count, tie: tie)
      }
    }
  }
}

struct WatchPane: View {
  @ObservedObject var m: Monitor
  @ObservedObject var growth: GrowthWatch
  @ObservedObject var care: SessionCare
  @State private var query = ""
  @State private var scope = 0
  @State private var minutes = 5
  @State private var processOrder = 0
  @State private var order = TableOrder(field: WatchField.cpu)
  @State private var cleanup: CleanupProject?
  @State private var portError = false
  @State private var showProtection = false
  private func shellLink(_ tree: AgentTree) -> String {
    guard m.scheduler.enabled else { return "자동 조절 꺼짐" }
    let lineage = Set(m.forest.lineage(tree.id))
    guard
      let host = m.scheduler.jobs.first(where: {
        $0.shellHost == true && !$0.orphan && lineage.contains($0.owner)
          && !lineage.isDisjoint(with: $0.children)
      })
    else { return "셸 자동 대기 미연결" }
    return (host.shellChecks ?? 0) > 0 ? "자동 대기 기능 사용 중" : "자동 대기 설정됨 · 확인 0건"
  }
  var report: WatchReport { m.watch }
  var body: some View {
    let filtered = report.matching(query: query, scope: scope, order: order)
    let total = report.total
    let policy = ResourcePolicy(m.scheduler, now: clock)
    VStack(spacing: 0) {
      HStack(spacing: 16) {
        Label("실행 \(report.live)", systemImage: "cpu")
        Text("잔류 \(report.leftovers)")
        Text("주의 \(report.warnings)")
        Divider().frame(height: 18)
        Text("AI CPU " + (total.cpu.map { decimal($0) + "%" } ?? "—"))
        Text("메모리 " + decimal(total.memory / 1024) + " GiB")
        Spacer()
        if !care.finished.isEmpty {
          Menu("종료한 세션") {
            ForEach(care.finished, id: \.self) { path in
              Button(ProjectMap.label(path) + " 정리 후보…") { cleanup = CleanupProject(id: path) }
            }
          }.fixedSize()
        }
        Button("주의 기준…") { m.showSettings(.alerts) }
      }.font(.headline).padding(.horizontal, 20).padding(.vertical, 14)
      HStack(spacing: 14) {
        let s = m.scheduler
        Label(m.reliefStats.summary, systemImage: "speedometer").fontWeight(.medium)
        Spacer()
        if let issue = m.reliefStats.lastFailure {
          Text("최근 오류 · " + issue).font(.callout)
        } else {
          Text(s.memoryHold ? s.holdReason : "메모리 증가 대비 \(Int(s.growthReserve)) MiB")
        }
        Button("조절 내역") { showProtection.toggle() }
          .popover(isPresented: $showProtection) {
            VStack(alignment: .leading, spacing: 12) {
              Text("자동 조절 내역").font(.headline)
              Text(
                "빠른 대응 \(m.reliefStats.accelerated ?? 0)회 · 적용 합계 \(Int(m.reliefStats.seconds))초")
              Text("제외 \(m.reliefStats.skipped ?? 0)회 · 실패 \(m.reliefStats.failures)회")
              if let count = m.reliefStats.retryingWorkers, count > 0 {
                Text("재확인 대기 \(count)개 · 30초에서 최대 5분 간격")
              }
              Text("적용 합계는 우선순위를 낮춘 시간을 작업별로 합산합니다.").font(.callout).foregroundStyle(.secondary)
              Divider()
              Text(ControlStatus(state: s).coverage)
              Text(s.shellSummary)
              Text(s.memoryHold ? s.holdReason : "메모리 증가 대비 \(Int(s.growthReserve)) MiB")
            }.frame(width: 330, alignment: .leading).padding(18)
          }
        Button("연결 설정") { m.connections = true }.disabled(m.capture)
      }.padding(.horizontal, 20).padding(.vertical, 10).background(Color.blue.opacity(0.06))
      Divider()
      HStack(spacing: 0) {
        VStack(spacing: 12) {
          HStack {
            Picker("필터", selection: $scope) {
              Text("전체").tag(0)
              Text("잔류").tag(1)
              Text("주의").tag(2)
            }.labelsHidden().pickerStyle(.segmented).frame(width: 175)
            TextField("에이전트 · 폴더 · PID · 포트", text: $query).textFieldStyle(.roundedBorder)
          }
          HStack {
            SortTitle("에이전트", .title, $order, text: true)
            Spacer()
            SortTitle("개수", .count, $order).frame(width: 44)
            SortTitle("CPU", .cpu, $order).frame(width: 63)
            SortTitle("GiB", .memory, $order).frame(width: 53)
            SortTitle("쓰기", .write, $order).frame(width: 50)
          }.font(.caption)
          ScrollViewReader { proxy in
            ScrollView {
              LazyVStack(spacing: 3) {
                if filtered.isEmpty {
                  VStack(spacing: 12) {
                    Image(systemName: "waveform.path.ecg").font(.largeTitle).foregroundStyle(
                      .secondary)
                    Text(report.trees.isEmpty ? "감지된 에이전트가 없습니다" : "조건에 맞는 작업이 없습니다").font(
                      .headline)
                    Text("메인에서 프로세스를 보조 클릭해 직접 지정할 수 있습니다.").foregroundStyle(.secondary)
                  }.multilineTextAlignment(.center).padding(.vertical, 44)
                }
                ForEach(filtered) { tree in
                  let chosen =
                    (filtered.first(where: { $0.id == m.focusedAgent }) ?? filtered.first)?.id
                    == tree.id
                  Button {
                    m.focusedAgent = tree.id
                  } label: {
                    HStack {
                      VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                          Circle().fill(
                            tree.warning != nil ? Color.red : tree.live ? .teal : .secondary
                          ).frame(width: 7, height: 7)
                          Text(tree.name).fontWeight(.semibold)
                          Text(tree.warning == nil ? m.coverage(tree) : "주의").font(.caption)
                        }
                        Text(ProjectMap.label(tree.project)).foregroundStyle(.secondary).font(
                          .callout)
                      }.lineLimit(1).truncationMode(.middle)
                      Spacer(minLength: 0)
                      Text("\(tree.members.count)").frame(width: 44)
                      Text(tree.current.cpu.map { decimal($0) + "%" } ?? "—").frame(width: 63)
                      Text(decimal(tree.current.memory / 1024)).frame(width: 53)
                      Text(tree.current.write.map(decimal) ?? "—").frame(width: 50)
                    }.padding(.leading, 9).frame(height: 58).background(
                      chosen ? Color.accentColor.opacity(0.12) : Color.clear,
                      in: RoundedRectangle(cornerRadius: 9)
                    )
                    .contentShape(Rectangle())
                  }.buttonStyle(.plain)
                }
              }
            }
            .onAppear {
              if let target = m.focusedAgent { proxy.scrollTo(target, anchor: .center) }
            }
          }
          Text("CPU 100%는 한 코어 · 쓰기 단위 MiB/s · 분리된 자식 포함").font(.caption).foregroundStyle(
            .secondary)
        }.padding(18).frame(minWidth: 425, maxWidth: .infinity)
        Divider()
        if let tree = filtered.first(where: { $0.id == m.focusedAgent }) ?? filtered.first {
          ScrollView {
            details(tree).padding(20).frame(maxWidth: .infinity, alignment: .leading)
          }.frame(minWidth: 515, maxWidth: .infinity).background(
            Color(nsColor: .windowBackgroundColor))
        } else {
          VStack(alignment: .leading, spacing: 14) {
            Text("자동으로 감지하는 도구").font(.title3.bold())
            Text(
              "Claude Code · Codex · Antigravity · Gemini CLI · OpenCode · GitHub Copilot · Cursor Agent · Aider · Goose · Amp · omp · Ollama"
            )
            Text("실행 파일 이름과 부모 관계를 사용합니다. 인터프리터로만 보이는 도구는 직접 지정하세요.")
            Divider()
            Text("사전 보호").font(.headline)
            Text(
              "연결 설정에서 Claude Code, Codex, agy 또는 omp를 선택하세요. 연결된 도구의 새 하위 에이전트와 지정 빌드·테스트만 보류합니다."
            )
          }.padding(36).frame(
            minWidth: 515, maxWidth: .infinity, maxHeight: .infinity, alignment: .leading
          )
          .background(Color(nsColor: .windowBackgroundColor))
        }
      }
      Divider()
      HStack {
        Label(
          "보호 판단 · " + policy.reason, systemImage: policy.holding ? "pause.circle" : "gauge.medium")
        Spacer()
        Text("사전 보호 · 허용 \(m.scheduler.guardAllows ?? 0)회 · 보류 \(m.scheduler.guardHolds ?? 0)회")
        Button("기록 보기") { m.page = .analysis }.buttonStyle(.link)
      }.padding(.horizontal, 20).padding(.vertical, 12)
    }.sheet(item: $cleanup) { CleanupSheet(project: $0) }
      .alert("포트를 다시 확인해 주세요", isPresented: $portError) { Button("닫기") {} }
  }

  func rank(_ id: Identity) -> Double {
    guard let sample = report.processes[id] else { return -1 }
    switch processOrder {
    case 1: return sample.cpu ?? -1
    case 2: return sample.memory
    case 3: return sample.write ?? -1
    default: return sample.read ?? -1
    }
  }
  @ViewBuilder func details(_ tree: AgentTree) -> some View {
    let points = tree.history.filter { tree.current.time - $0.time <= Double(minutes * 60) }
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(tree.name).font(.title2.bold())
        Text(tree.status).fontWeight(.medium)
        Spacer()
        Picker("표시 구간", selection: $minutes) {
          ForEach([1, 5, 15], id: \.self) { Text("\($0)분").tag($0) }
        }.labelsHidden().pickerStyle(.segmented).frame(width: 144)
      }
      HStack {
        Text(ProjectMap.label(tree.project)).lineLimit(1).truncationMode(.middle)
        Text("PID \(String(tree.id.pid))").foregroundStyle(.secondary)
        if tree.id.stamp > 1_000_000 {
          Text(Date(timeIntervalSince1970: Double(tree.id.stamp) / 1e6), style: .time)
            .foregroundStyle(.secondary)
          Text("시작").foregroundStyle(.secondary)
        }
        Spacer()
        if m.marked.contains(tree.id) {
          Button("지정 해제") {
            m.marked.remove(tree.id)
            m.refresh()
          }
        }
      }.font(.callout)
      if tree.live {
        HStack {
          BudgetMenu(m: m, tree: tree)
          if let limits = SessionTier.background.limits, m.preferences.tier(tree) == .background {
            Text("CPU \(limits.cpu)% · 메모리 \(limits.memory) MiB · 동시 1건").font(.callout)
          } else if m.preferences.tier(tree) == .focus {
            Text("연결한 작업의 대기 순서 우선").font(.callout)
          }
        }
        if let rate = tree.growingRate {
          Text(
            (tree.possibleLeak ? "누수 의심 · 2분 이상 증가" : "30초 이상 증가") + " · 최근 초당 \(decimal(rate)) MiB"
          )
          .font(.callout.bold()).help("캐시나 정상 작업도 증가할 수 있습니다. 이 수치만으로 누수를 확정하지 않습니다.")
        }
        Text("CPU · " + m.coverage(tree) + "   /   " + shellLink(tree)).font(.callout)
          .help(
            "CPU 조절은 확인된 빌드·테스트 중 포트가 열렸거나 분리된 작업을 제외합니다. 확인 횟수에는 준비 작업도 포함합니다. 개별 명령의 대기 여부는 다를 수 있습니다."
          )
      }
      if tree.live, !m.capture, let path = tree.project,
        ["Claude", "Claude Code", "Codex", "Antigravity", "Antigravity (agy)"].contains(tree.name)
      {
        HStack {
          Button("프로젝트 보호 설정…") {
            m.selection.project = URL(fileURLWithPath: path, isDirectory: true)
            m.selection.category = 0
            m.selection.message = tree.name + " 행에서 ‘프로젝트 보호’를 선택하세요. Git 루트와 대상 파일을 확인한 뒤 적용합니다."
            m.guide = true
          }
          Text(tree.name.hasPrefix("Claude") ? "Claude Code에서 /hooks 확인" : "훅 검토 후 새 세션부터 적용").font(
            .callout)
        }
      }
      if tree.live, let past = points.dropLast().last {
        let dt = tree.current.time - past.time
        if (1...9).contains(dt) {
          let rate = (tree.current.memory - past.memory) / dt
          HStack {
            Label("메모리 변화", systemImage: "memorychip")
            Spacer()
            Text((rate > 0 ? "+" : "") + decimal(rate) + " MiB/s").monospacedDigit()
            if rate >= 16 { Text("빠르게 증가").fontWeight(.medium) }
          }.help("직전 측정과 비교한 이 트리의 증감입니다. 다른 세션의 감소에 가려진 급증도 반영해 다음 배정량을 계산합니다.")
        }
      }
      HStack {
        Button(tree.live ? "트리 종료 요청…" : "잔류 작업 종료 요청…") { care.confirm(tree) }
          .disabled(m.capture)
        Spacer()
        if care.cleanup.armed.contains(tree.id) {
          Text(
            care.paused
              ? "일시 정지" : care.cleanup.countdown[tree.id].map { "종료 요청까지 \($0)초" } ?? "유휴 감시 중")
          Button("예약 취소") { care.cancel(tree.id) }
        } else {
          Button("유휴 시 자동 종료…") { care.arm(tree) }
            .disabled(m.capture || tree.name == "직접 지정")
        }
      }.controlSize(.small)
      if !care.message.isEmpty { Text(care.message).font(.callout) }
      if !tree.live {
        Label("부모 종료 후 남은 작업입니다. 유지할 서버인지 원래 터미널에서 확인하세요.", systemImage: "info.circle").font(
          .callout)
      }
      if let warning = tree.warning {
        Label(warning, systemImage: "exclamationmark.circle").fontWeight(.semibold)
      }
      HStack(spacing: 18) {
        Metric(
          name: "CPU", value: tree.current.cpu.map(decimal) ?? "—", unit: "%", detail: "한 코어 기준",
          tint: .blue, data: points.compactMap(\.cpu), base: 100)
        Metric(
          name: "메모리", value: decimal(tree.current.memory / 1024), unit: "GiB", detail: "물리 사용량 우선",
          tint: .teal, data: points.map(\.memory))
        Metric(
          name: "디스크 쓰기", value: tree.current.write.map(decimal) ?? "—", unit: "MiB/s",
          detail: "읽기 " + (tree.current.read.map(decimal) ?? "—") + " MiB/s", tint: .indigo,
          data: points.compactMap(\.write))
      }.padding(14).background(
        Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
      HStack {
        Text("프로세스 트리").font(.headline)
        Spacer()
        Picker("정렬", selection: $processOrder) {
          Text("트리 순서").tag(0)
          Text("CPU 높은 순").tag(1)
          Text("메모리 큰 순").tag(2)
          Text("쓰기 많은 순").tag(3)
          Text("읽기 많은 순").tag(4)
        }.labelsHidden().frame(width: 115).controlSize(.small)
        Text("CPU · 메모리 · 읽기 / 쓰기 (MiB/s)").font(.caption).foregroundStyle(.secondary)
      }
      let hierarchy = m.forest.tree(tree.group)
      let displayed =
        processOrder == 0
        ? hierarchy
        : hierarchy.sorted {
          let a = rank($0.key)
          let b = rank($1.key)
          return a == b ? $0.key.pid < $1.key.pid : a > b
        }
      ForEach(displayed, id: \.key) { row in
        let load = report.processes[row.key]
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Text((processOrder == 0 && row.depth > 0 ? "└ " : "") + row.name).padding(
              .leading, processOrder == 0 ? CGFloat(min(6, row.depth) * 9) : 0
            )
            .lineLimit(1)
            if m.lowered.contains(row.key) {
              Text("낮춤").font(.caption.bold()).foregroundStyle(.blue)
            }
            Text(String(row.key.pid)).font(.caption).foregroundStyle(.secondary)
            if tree.detached.contains(row.key) {
              Text("분리").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Text(load?.cpu.map { decimal($0) + "%" } ?? "—").frame(width: 64, alignment: .trailing)
            Text("\(Int(row.memory)) MiB").frame(width: 82, alignment: .trailing)
            Text((load?.read.map(decimal) ?? "—") + " / " + (load?.write.map(decimal) ?? "—"))
              .frame(width: 104, alignment: .trailing)
            Button {
              care.confirm(tree, process: row.key)
            } label: {
              Image(systemName: "xmark.circle")
            }
            .buttonStyle(.plain).help("이 프로세스만 종료 요청…")
            .accessibilityLabel("개별 프로세스 종료 요청")
            .disabled(m.capture)
          }.font(.callout)
          if let ports = report.ports[row.key], !ports.isEmpty {
            ScrollView(.horizontal) {
              HStack {
                ForEach(ports, id: \.self) { port in
                  Button("localhost · " + String(port)) {
                    guard !m.capture, row.key.listeners.contains(port),
                      let url = URL(string: "http://localhost:\(port)/"),
                      NSWorkspace.shared.open(url)
                    else {
                      portError = true
                      return
                    }
                  }.buttonStyle(.link).help("이 PID의 수신 포트를 다시 확인한 뒤 기본 브라우저로 엽니다.")
                }
              }
            }
          }
        }
      }
      Divider()
      if let project = tree.project {
        HStack {
          Text("프로젝트 폴더").font(.headline)
          Spacer()
          Button(growth.watches(project) ? "측정 중지" : "1분마다 측정") {
            growth.toggle(project)
            growth.update(report.trees)
          }.disabled(m.capture || growth.all)
          Button("정리 후보…") { cleanup = CleanupProject(id: project) }.disabled(m.capture)
          Button("워크트리 보기") {
            m.page = .disk
            m.storage.scan([project], selection: project)
          }.disabled(m.capture)
        }
        if let possible = report.possible[project], !possible.isEmpty {
          DisclosureGroup("같은 프로젝트 · 소속 미확인 \(possible.count)개") {
            Text("같은 폴더에 있지만 이 세션에서 실행했다는 증거가 없어 집계와 종료 대상에서 제외했습니다.").font(.callout)
              .foregroundStyle(.secondary)
            ForEach(possible, id: \.self) { key in
              if let row = m.forest.index[key.pid], row.key == key {
                HStack {
                  Text(row.safeName)
                  Text("PID \(key.pid)")
                  Spacer()
                  Text("\(Int(row.footprint ?? row.rss)) MiB")
                }
              }
            }
          }
        }
        if growth.watches(project) {
          let folders = growth.points[project] ?? []
          if folders.isEmpty {
            Text(growth.busy ? "크기 측정 중…" : "측정 가능한 폴더 없음 또는 시간 초과").foregroundStyle(.secondary)
          }
          ForEach(folders) { item in
            HStack {
              Text(item.name)
              Spacer()
              Text(decimal(Double(item.folder.total) / bytesPerMiB) + " MiB")
              if let rate = item.rate {
                Text((rate >= 0 ? "+" : "") + decimal(rate) + " MiB/분").fontWeight(.medium)
                if rate >= Double(m.rules.tree.growth) { Text("급증").foregroundStyle(.red) }
              } else {
                Text(item.folder.partial ? "일부 측정" : "기준값")
              }
            }.font(.callout)
          }
        }
      }
      if !tree.events.isEmpty {
        Text("최근 주의 기록").font(.headline)
        ForEach(Array(tree.events.reversed().enumerated()), id: \.offset) { _, note in
          Text(note).font(.callout)
        }
      }
    }
  }
}
