import SwiftUI

// The system graphs use the same sample window. Agent CPU is per core, so
// display the share of the whole Mac only in the summary, not in each row.
struct MacOverview: View {
  let samples: [Sample]
  let agents: WatchReport
  var ui: InterfaceLanguage = .ko
  private var seconds: Int { max(0, Int((samples.last?.time ?? 0) - (samples.first?.time ?? 0))) }
  private var duration: String {
    if seconds < 1 { return ui.text("측정 중") }
    if ui != .ko { return "\(seconds) s" }
    if seconds < 60 { return "최근 \(seconds)초" }
    return "최근 \(seconds / 60)분 \(seconds % 60)초"
  }
  var body: some View {
    let last = samples.last
    let total = agents.total
    let cpu = last.flatMap { $0.cpu >= 0 ? decimal($0.cpu) : nil }
    let free = last.flatMap { $0.spare >= 0 ? decimal($0.spare) : nil }
    VStack(alignment: .leading, spacing: 13) {
      HStack {
        Text(ui.text("Mac 사용량")).font(.system(size: 16, weight: .semibold))
        Spacer()
        Text(duration).foregroundStyle(
          Color.primary.opacity(0.73)
        ).font(.callout)
      }
      HStack(spacing: 24) {
        chart(
          ui.text("전체 CPU"), cpu, "%", .blue, samples.map { $0.cpu }, floor: 100,
          detail: total.cpu.map { "AI · \(decimal($0 / Double(max(1,cores))))% CPU" }
            ?? ui.text("열 상태 ") + ui.text(last?.thermalName ?? "확인 중"))
        chart(
          ui.text("여유 메모리"), free, "GiB", .teal, samples.map { $0.spare }, floor: 1,
          detail: agents.trees.isEmpty
            ? ui.text("압축 ")
              + (last.map { $0.compressed >= 0 ? decimal($0.compressed) + " GiB" : "—" } ?? "—")
            : "AI · \(decimal(total.memory / 1024)) GiB")
      }
      HStack(spacing: 9) {
        Text(ui.text("메모리 압력")).foregroundStyle(Color.primary.opacity(0.73))
        Text(ui.text(last?.memoryName ?? "측정 중")).fontWeight(.semibold)
        Canvas { ctx, size in
          let width = size.width / CGFloat(max(1, samples.count))
          for (i, sample) in samples.enumerated() {
            let level = sample.pressure
            let height = size.height * (level >= 4 ? 1 : level == 2 ? 0.68 : 0.37)
            let color: Color =
              level >= 4 ? .red : level == 2 ? .orange : level == 1 ? .teal : .secondary
            ctx.fill(
              Path(
                roundedRect: CGRect(
                  x: CGFloat(i) * width, y: size.height - height,
                  width: max(1, width - 1), height: height), cornerRadius: 1), with: .color(color))
          }
        }.frame(height: 16).accessibilityHidden(true)
        Text(ui.text("스왑 ") + (last?.delta.map { String(format: "%+.1f MiB/s", $0) } ?? "—"))
          .foregroundStyle(Color.primary.opacity(0.73))
      }.font(.callout)
        .help("오른쪽이 현재입니다. 낮음은 정상, 중간은 주의, 높음은 위험입니다. 압력이 높으면 새 작업을 보류합니다.")
    }
  }
  private func chart(
    _ label: String, _ value: String?, _ unit: String, _ tint: Color,
    _ data: [Double], floor: Double, detail: String
  ) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack(alignment: .firstTextBaseline, spacing: 5) {
        Text(value ?? "—").font(.system(size: 31, weight: .semibold, design: .rounded))
        Text(unit).font(.headline)
        Spacer(minLength: 2)
        Text(label).font(.headline).foregroundStyle(Color.primary.opacity(0.73))
      }
      Plot(
        values: Array(data.reversed().prefix(while: { $0 >= 0 }).reversed()), tint: tint,
        floor: floor, filled: true)
      Text(detail).font(.callout).foregroundStyle(Color.primary.opacity(0.73))
    }.lineLimit(1).minimumScaleFactor(0.85).accessibilityElement(children: .combine)
  }
}

struct AgentActivity: View {
  @ObservedObject var m: Monitor
  let query: String
  @State private var order = TableOrder(field: WatchField.cpu)
  @State private var hover: Identity?
  var body: some View {
    let modes = Dictionary(uniqueKeysWithValues: m.watch.trees.map { ($0.id, m.coverage($0)) })
    let trees = m.watch.matching(query: query, scope: 0, order: order, modes: modes)
    let highlighted = m.overviewTree?.id
    let cpu = max(1, trees.compactMap(\.current.cpu).max() ?? 0)
    let memory = max(1, trees.map(\.current.memory).max() ?? 0)
    VStack(spacing: 5) {
      ScrollView {
        LazyVStack(spacing: 2, pinnedViews: [.sectionHeaders]) {
          Section {
            if trees.isEmpty {
              Text(
                query.isEmpty
                  ? m.tr("감지된 AI가 없습니다. 전체 탭에서 다른 작업을 볼 수 있습니다.") : m.tr("일치하는 작업이 없습니다.")
              )
              .foregroundStyle(Color.primary.opacity(0.73)).padding(.vertical, 26)
            }
            ForEach(trees) { tree in
              Button {
                if m.focusedAgent == tree.id { m.page = .agents } else { m.focusedAgent = tree.id }
              } label: {
                HStack(spacing: 10) {
                  VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                      Text(tree.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                      if tree.warning != nil {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                          .accessibilityLabel(m.tr("주의"))
                      }
                    }
                    Text(ProjectMap.label(tree.project)).font(.callout).foregroundStyle(
                      Color.primary.opacity(0.73)
                    )
                    .lineLimit(1).truncationMode(.middle)
                  }
                  Spacer(minLength: 0)
                  let lowered = !m.lowered.isDisjoint(with: tree.members)
                  Text(modes[tree.id] ?? "").font(.system(size: 11, weight: .medium))
                    .foregroundStyle(lowered ? Color.primary : Color.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(lowered ? Color.blue.opacity(0.14) : Color.clear, in: Capsule())
                    .lineLimit(1).minimumScaleFactor(0.85).frame(width: 108)
                  Text("\(tree.members.count)").frame(width: 48)
                  UsageValue(
                    text: tree.current.cpu.map { decimal($0) + "%" } ?? "—",
                    fraction: (tree.current.cpu ?? 0) / cpu, tint: .blue
                  ).frame(width: 84)
                  UsageValue(
                    text: tree.current.memory >= 1024
                      ? decimal(tree.current.memory / 1024) + " GiB"
                      : decimal(tree.current.memory) + " MiB",
                    fraction: tree.current.memory / memory, tint: .teal
                  ).frame(width: 86)
                  Image(systemName: "chevron.right").font(.caption.weight(.medium)).foregroundStyle(
                    .secondary
                  ).frame(width: 10)
                }.padding(.horizontal, 10).frame(height: 54).contentShape(Rectangle())
                  .background(
                    highlighted == tree.id
                      ? Color.blue.opacity(0.12)
                      : hover == tree.id ? Color.primary.opacity(0.06) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 8))
              }.buttonStyle(.plain).onHover { over in hover = over ? tree.id : nil }
                .help((tree.warning.map { $0 + " · " } ?? "") + "사용량 추이와 하위 프로세스 보기")
            }
          } header: {
            HStack(spacing: 10) {
              SortTitle(m.tr("에이전트"), .title, $order, text: true)
              Spacer()
              SortTitle(m.tr("조절 상태"), .mode, $order, text: true).frame(width: 108)
              SortTitle(m.tr("개수"), .count, $order).frame(width: 48)
              SortTitle("CPU", .cpu, $order).frame(width: 84, alignment: .trailing)
              SortTitle(m.tr("메모리"), .memory, $order).frame(width: 86, alignment: .trailing)
              Color.clear.frame(width: 10, height: 1)
            }.font(.callout).padding(.horizontal, 10)
              .padding(.bottom, 4)
              .background(Color(nsColor: .textBackgroundColor))
          }
        }
      }
      Text(m.tr("CPU 100%는 한 코어 · 막대는 열별 최댓값 기준 · 행을 선택하면 오른쪽에 세션 상세 표시"))
        .font(.caption).foregroundStyle(Color.primary.opacity(0.73)).frame(
          maxWidth: .infinity, alignment: .leading)
    }
  }
}

struct LiveControl: View {
  @ObservedObject var m: Monitor
  var body: some View {
    let state = m.scheduler
    let current = ControlStatus(state: state, relief: m.reliefStats)
    let busy = state.enabled && (m.reliefStats.active > 0 || current.constrained)
    let history = state.pressureHistory

    VStack(alignment: .leading, spacing: 11) {
      HStack {
        Circle().fill(!state.enabled ? Color.secondary : busy ? .blue : .teal)
          .frame(width: 8, height: 8)
        Text(m.tr("자동 조절")).font(.system(size: 16, weight: .semibold))
        Spacer()
        if !state.enabled { Button(m.tr("연결 설정")) { m.connections = true }.disabled(m.capture) }
      }
      Text(m.ui.phase(current)).font(.system(size: 19, weight: .semibold))
      if m.reliefStats.active > 0, let cause = m.reliefStats.lastCause {
        Text(m.tr("최근 조절 이유") + " · " + m.ui.status(cause)).font(.callout.weight(.medium))
      }
      Text(m.ui.detail(current)).font(.callout).fixedSize(horizontal: false, vertical: true)
      HStack(spacing: 12) {
        metric(m.tr("CPU 완화"), m.reliefStats.active, .blue)
        metric(m.tr("시작 대기"), state.waiting, .indigo)
        metric(m.tr("우선순위 복원"), m.reliefStats.restored, .teal)
      }.help("지금 우선순위를 낮춘 작업, 실제 대기 중인 요청, 앱 실행 후 우선순위를 복원한 횟수입니다. 보류된 요청은 자동 대기열에 들어가지 않습니다.")
      if state.enabled {
        let policy = ResourcePolicy(state, now: clock)
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            Image(systemName: "shield")
            Text(m.tr("실행 전 확인")).fontWeight(.semibold)
            Spacer()
            Button(m.tr("연결 설정")) { m.connections = true }.buttonStyle(.link).disabled(m.capture)
          }
          GuardFlowView(flow: GuardFlow(state), ui: m.ui)
          if let last = state.decisions?.last(where: { $0.detail.hasPrefix("사전 보호 · ") }) {
            Text(
              m.tr("최근 확인") + " · " + m.ui.status(String(last.detail.dropFirst("사전 보호 · ".count)))
            ).font(.callout)
            Text(Date(timeIntervalSince1970: last.timestamp), style: .relative).font(.caption)

          }
          if policy.holding {
            Text(m.tr("지금 새로 요청하면 보류") + " · " + m.ui.status(policy.reason)).font(
              .callout.weight(.medium))
          }
          Text(
            m.ui == .ko
              ? "별도 자동 대기 · 연결된 셸 \(state.shellConnections.confirmed)/\(state.shellConnections.sessions)개 확인"
              : m.tr("연결된 셸")
                + " \(state.shellConnections.confirmed)/\(state.shellConnections.sessions)"
          ).font(.caption)
        }.fixedSize(horizontal: false, vertical: true).padding(11)
          .background(Color.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
      }
      if let tree = m.overviewTree {
        Divider()
        SessionInspector(m: m, tree: tree)
      }
      if let history, !history.summary.isEmpty {
        DisclosureGroup(m.tr("이 Mac의 부하 기록 · 이번 부팅")) {
          VStack(alignment: .leading, spacing: 5) {
            Text(history.summary)
            ForEach(m.watch.trees.filter { $0.live && ($0.growingRate != nil || $0.possibleLeak) })
            { tree in
              Button(
                tree.name + " · " + ProjectMap.label(tree.project)
                  + (tree.possibleLeak ? " · 누수 의심" : " · 지속 증가")
              ) {
                m.focusedAgent = tree.id
                m.page = .agents
              }.buttonStyle(.link).lineLimit(1)
            }
            Text("15초 이내에 반복된 감지는 한 건으로 셉니다. 캐시가 늘어도 누수로 의심될 수 있습니다.").font(.caption)
          }.frame(maxWidth: .infinity, alignment: .leading)
        }.font(.callout)
      }
      if let failure = m.reliefStats.lastFailure {
        Text("조절 실패 \(m.reliefStats.failures)회 · 최근 " + failure).font(.callout.bold())
      }
    }
  }
  private func metric(_ title: String, _ count: Int, _ color: Color) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(title).font(.callout)
      Text("\(count)").font(.system(size: 24, weight: .semibold, design: .rounded))
        .foregroundStyle(count > 0 ? color : Color.primary)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

extension Monitor {
  var overviewTree: AgentTree? {
    if let chosen = watch.trees.first(where: { $0.id == focusedAgent }) { return chosen }
    return watch.trees.filter(\.live).max { $0.current.memory < $1.current.memory }
  }
}

struct SessionInspector: View {
  @ObservedObject var m: Monitor
  let tree: AgentTree
  @State private var minutes = 5
  @State private var byCPU = false

  var body: some View {
    let points = tree.history.filter { tree.current.time - $0.time <= Double(minutes * 60) }
    let rows = m.forest.tree(tree.group).sorted { a, b in
      let x = byCPU ? (m.watch.processes[a.key]?.cpu ?? -1) : a.memory
      let y = byCPU ? (m.watch.processes[b.key]?.cpu ?? -1) : b.memory
      return x == y ? a.key.pid < b.key.pid : x > y
    }
    VStack(alignment: .leading, spacing: 10) {
      HStack {
        Text(tree.name).font(.title3.bold()).lineLimit(1)
        Text(tree.id == m.focusedAgent ? tree.status : m.tr("메모리 최다")).font(.caption)
        Spacer()
        Button(m.tr("트리 전체")) {
          m.focusedAgent = tree.id
          m.page = .agents
        }.controlSize(.small)
      }
      HStack {
        Text(ProjectMap.label(tree.project)).lineLimit(1).truncationMode(.middle)
        Spacer()
        Picker(m.tr("표시 구간"), selection: $minutes) {
          ForEach([1, 5, 15], id: \.self) { Text(m.ui == .ko ? "\($0)분" : "\($0)m").tag($0) }
        }.labelsHidden().pickerStyle(.segmented).controlSize(.small).frame(width: 126)
      }.font(.callout)
      if let issue = tree.warning {
        Label(m.ui.status(issue), systemImage: "exclamationmark.triangle.fill").font(
          .callout.bold()
        )
        .foregroundStyle(Color.primary)
      }
      HStack(spacing: 18) {
        graph("CPU", points.compactMap(\.cpu), Double(m.rules.tree.cpu), "%", .blue)
        graph(
          m.tr("메모리"), points.map { $0.memory / 1024 }, Double(m.rules.tree.memory), " GiB", .teal)
      }
      HStack {
        Text(m.tr("프로세스") + " \(rows.count)").fontWeight(.medium)
        Spacer()
        Button("CPU" + (byCPU ? " ↓" : "")) { byCPU = true }.frame(width: 68, alignment: .trailing)
        Button(m.tr("메모리") + (!byCPU ? " ↓" : "")) { byCPU = false }.frame(
          width: 82, alignment: .trailing)
      }.buttonStyle(.plain).font(.callout)
      ForEach(rows.prefix(3), id: \.key) { row in
        HStack {
          Circle().fill(m.lowered.contains(row.key) ? Color.blue : Color.secondary.opacity(0.4))
            .frame(width: 6, height: 6)
          Text(row.name).lineLimit(1).truncationMode(.middle)
          Spacer()
          Text(m.watch.processes[row.key]?.cpu.map { decimal($0) + "%" } ?? "—").frame(
            width: 68, alignment: .trailing)
          Text(row.memory >= 1024 ? decimal(row.memory / 1024) + " GiB" : "\(Int(row.memory)) MiB")
            .frame(width: 82, alignment: .trailing)
        }.font(.callout).help(
          "PID \(row.key.pid) · " + (m.lowered.contains(row.key) ? "우선순위 낮춤" : "관찰 중"))
      }
      if tree.live {
        HStack {
          BudgetMenu(m: m, tree: tree).controlSize(.small)
          Spacer()
          Text(m.coverage(tree)).font(.callout)
        }
      }
    }
  }

  private func graph(
    _ name: String, _ values: [Double], _ limit: Double, _ unit: String, _ tint: Color
  ) -> some View {
    let high = max(limit * 1.12, values.max() ?? 0)
    return VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(name).font(.callout)
        Spacer()
        Text(values.last.map { decimal($0) + unit } ?? "—").fontWeight(.semibold)
      }
      Plot(values: values, tint: tint, floor: high).overlay {
        Canvas { ctx, size in
          let y = 3 + (size.height - 6) * (1 - limit / high)
          var line = Path()
          line.move(to: CGPoint(x: 0, y: y))
          line.addLine(to: CGPoint(x: size.width, y: y))
          ctx.stroke(
            line, with: .color(.red.opacity(0.8)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        }
      }
      Text(m.tr("주의 기준") + " \(Int(limit))" + unit).font(.caption)
    }
  }
}
