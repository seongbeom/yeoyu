import SwiftUI

extension Lease {
  var displayName: String {
    guard shellTask != true, shellHost != true, build == nil, agent == nil, routed == nil else {
      return label
    }
    switch kind {
    case .batch: return "병렬 명령"
    case .job: return "일반 명령"
    case .io: return "디스크 작업"
    case .manual: return "직접 요청"
    case .jest: return "Jest"
    case .playwright: return "Playwright"
    }
  }
}

// Keep status copy and the menu in sync with the allocator. A granted
// reservation may represent several parallel workers in a single build.
struct ControlStatus {
  let state: Scheduler
  var relief: ReliefStats? = nil
  var active: Int {
    state.jobs.filter { $0.started != nil && $0.granted > 0 && !$0.detached }.count
  }
  func menuTitle(_ g: Guidance, ui: InterfaceLanguage = .ko) -> String {
    if !state.enabled { return ui.text("꺼짐") }
    if state.memoryHold && state.shellConnections.sessions == 0 && state.waiting == 0 {
      return ui.text("메모리 주의")
    }
    if state.waiting > 0 { return ui.text("대기") + " \(state.waiting)" }
    if let count = relief?.active, count > 0 { return ui.text("조절") + " \(count)" }
    if g.busy != nil { return ui.text("전송") }
    if g.cycles.values.contains(where: { $0.pausedAt != nil }) { return ui.text("보류 요청") }
    if active > 0 { return ui.text("실행") + " \(active)" }
    if state.latest.cpu >= 0 { return "CPU \(Int(state.latest.cpu))%" }
    return ui.text("관찰")
  }
  var effect: String {
    if let job = state.jobs.filter({ $0.started == nil }).min(by: { $0.queued < $1.queued }) {
      return "가장 긴 대기 \(Int(max(0, clock-job.queued)))초 · \(job.displayName)"
    }
    let held = (state.decisions ?? []).compactMap(\.heldSeconds)
    guard !held.isEmpty else { return "최근 기록에 1초 이상 기다린 뒤 시작한 작업 없음" }
    return "대기 후 시작 \(held.count)건 · 누적 \(held.reduce(0,+))초"
  }
  var constrained: Bool {
    state.enabled
      && (state.memoryHold || state.capacity == 0 || state.streak >= 2 || state.diskLow
        || state.waiting > 0)
  }
  var direction: String {
    if !state.enabled { return "꺼짐" }
    if state.samples.isEmpty { return "측정 중" }
    if state.memoryHold || state.capacity == 0 { return "시작 보류" }
    if let last = state.transitions?.last, last.to == state.capacity, last.from != last.to,
      (0...15).contains(Date().timeIntervalSince1970 - last.timestamp)
    {
      return last.to < last.from ? "줄임" : "늘림"
    }
    return state.streak >= 2 ? "제한 중" : "유지"
  }

  var coverage: String {
    if !state.enabled { return "새 작업 자동 대기 꺼짐" }
    let (sessions, confirmed) = state.shellConnections
    let shell = sessions == 0 ? "자동 대기 세션 0개" : "자동 대기 확인 \(confirmed)/\(sessions)세션"
    let allows = state.guardAllows ?? 0
    let holds = state.guardHolds ?? 0
    let hooks = allows + holds == 0 ? "확인한 작업 0건" : "실행 허용 \(allows)회 · 보류 \(holds)회"
    return shell + " · " + hooks
  }

  var phase: String {
    if !state.enabled { return "자동 조절 꺼짐" }
    if state.samples.isEmpty { return "사용량 측정 중" }
    if state.memoryHold {
      if state.latest.pressure >= 4 { return "메모리 압력 위험" }
      if state.pressureHistory?.swapActive == true { return "스왑 급변 · 회복 대기" }
      if state.burstRisk && (state.pressureHistory?.growingTrees ?? 0) > 0 { return "AI 메모리 지속 증가" }
      if state.burstRisk { return "AI 메모리 사용량 급증" }
      return "메모리 회복 확인 중 · \(3 - (state.memoryRecovery ?? 3))/3회"
    }
    if let relief, relief.active > 0 { return relief.summary }
    if state.waiting > 0 { return "새 작업 \(state.waiting)건 대기 중" }
    if state.guardSlots > 0 { return "시작 전 자원 \(state.guardSlots)건 예약 중" }
    if state.jobs.isEmpty { return constrained ? "부하 감지 · 조절 대상 확인 중" : "사용량 관찰 중" }
    if state.capacity == 0 { return "새 작업 시작 보류" }
    if state.reserved > state.capacity { return "동시 실행 줄이는 중" }
    if state.diskLow { return "빌드 한 번에 하나씩" }
    if state.streak >= 2 { return "동시 실행 제한 중" }
    if state.reason.contains("단계적 회복") { return "동시 실행 늘리는 중" }
    return active == 0 ? "조절할 작업 없음" : "자동 조절 중"
  }
  var detail: String {
    if !state.enabled { return "새 요청을 기다리지 않고 한 개씩 시작합니다." }
    if state.samples.isEmpty { return "CPU와 메모리 상태를 확인하고 있습니다." }
    if state.memoryHold {
      let count = relief?.active ?? 0
      let running = count > 0 ? "우선순위 낮춤 \(count)개" : "실행 중인 작업은 유지합니다."
      let waiting = state.waiting > 0 ? "대기 \(state.waiting)건 · 회복 확인 후 재검토" : "현재 대기 없음"
      return waiting + " · " + running
    }
    if state.capacity == 0 {
      return state.calm > 0
        ? "안정 상태 \(min(3, state.calm))/3회 확인 · 3회 연속 안정되면 하나씩 늘립니다."
        : state.reason + " · 3회 연속 안정되면 다시 시작합니다."
    }
    if let i = state.queue(now: clock).first {
      let job = state.jobs[i]
      let prefix = job.displayName + " · "
      if job.reason.contains("같은 프로젝트") { return prefix + "같은 프로젝트의 빌드가 끝나면 다시 확인합니다." }
      if state.guardSlots > 0 && job.reason.contains("반환 대기") {
        return prefix + "다른 작업의 시작 예약이 풀리면 다시 확인합니다."
      }
      return prefix + (job.reason.isEmpty ? "배정 가능 여부 확인 중" : job.reason)
    }
    if let relief, relief.active > 0 {
      return "Mac이 안정되면 하나씩 복원합니다. 지금까지 복원 \(relief.restored)개 · 종료 \(relief.ended)개"
    }
    if state.guardSlots > 0 { return "시작 전에 \(Int(state.guardMiB)) MiB를 최대 4초간 확보합니다." }
    if state.jobs.isEmpty, let relief, relief.enabled {
      return "AI \(relief.agents)개 감지 · 우선순위 조절 후보 \(relief.eligibleWorkers ?? 0)개 · 현재 조절 없음"
    }
    if state.jobs.isEmpty { return "새 요청이 오면 Mac의 여유에 맞춰 배정합니다." }
    if state.reserved > state.capacity { return "진행 중인 작업은 유지하고, 끝난 만큼 배정 수를 줄입니다." }
    if state.diskLow { return "Mac의 남은 공간이 5 GiB 미만입니다." }
    if state.streak > 0 || state.calm < 3 || state.reason.contains("단계적 회복") { return state.reason }
    if active == 0 { return "일반 작업은 관찰 중입니다. YEOYU에 연결한 작업만 조절합니다." }
    return "작업이 끝나면 메모리 여유를 다시 확인하고 다음 작업을 시작합니다."
  }
  var icon: String {
    if !state.enabled { return "pause.circle" }
    if constrained { return "exclamationmark.triangle.fill" }
    return active > 0 ? "waveform.path.ecg" : "eye"
  }
}

struct ActivityMeter: View {
  let state: Scheduler
  var body: some View {
    let running = ControlStatus(state: state).active
    let total = max(1, running + state.waiting)
    GeometryReader { box in
      HStack(spacing: 0) {
        Color.blue.frame(width: box.size.width * CGFloat(running) / CGFloat(total))
        Color.orange.frame(width: box.size.width * CGFloat(state.waiting) / CGFloat(total))
      }
    }.frame(height: 8).background(Color.secondary.opacity(0.14)).clipShape(Capsule())
      .accessibilityLabel("실행 \(running)건, 대기 \(state.waiting)건")
      .help("파란색은 실행 중인 작업, 주황색은 대기 중인 작업입니다.")
  }
}

struct ControlStrip: View {
  let state: Scheduler
  var relief: ReliefStats? = nil
  var body: some View {
    let current = ControlStatus(state: state, relief: relief)
    HStack(spacing: 16) {
      Image(systemName: current.icon).font(.title2)
        .foregroundStyle(current.constrained ? Color.primary : .blue)
      VStack(alignment: .leading, spacing: 5) {
        Text(current.phase).font(.system(size: 16, weight: .semibold))
        Text(current.detail).font(.callout).lineLimit(2).help(current.detail)
      }
      Spacer(minLength: 0)
      VStack(alignment: .leading, spacing: 7) {
        HStack {
          Circle().fill(Color.blue).frame(width: 8, height: 8)
          Text("실행 \(current.active)건").fontWeight(.semibold)
          Circle().fill(Color.orange).frame(width: 8, height: 8)
          Text("대기 \(state.waiting)건")
          Spacer()
          Text("연결 작업").font(.callout).lineLimit(1).minimumScaleFactor(0.8)
        }
        ActivityMeter(state: state)
      }.frame(width: 315)
    }.padding(.horizontal, 22).padding(.vertical, 13)
      .background((current.constrained ? Color.orange : .blue).opacity(0.09))
  }
}

struct PressureStrip: View {
  let history: [Sample]
  var body: some View {
    let sample = history.last
    let elapsed = max(0, Int((sample?.time ?? 0) - (history.first?.time ?? 0)))
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text("메모리 압력").fontWeight(.medium)
        Spacer()
        Text("최근 \(elapsed)초").font(.caption).foregroundStyle(.secondary)
      }
      HStack(alignment: .firstTextBaseline) {
        Text(sample?.memoryName ?? "측정 중").font(.system(size: 26, weight: .semibold))
        Spacer()
        HStack(spacing: 4) {
          Circle().fill(Color.teal).frame(width: 7, height: 7)
          Text("정상")
          Circle().fill(Color.orange).frame(width: 7, height: 7)
          Text("주의")
          Circle().fill(Color.red).frame(width: 7, height: 7)
          Text("위험")
        }.font(.caption)
      }
      Canvas { context, size in
        let width = size.width / CGFloat(max(1, history.count))
        for (i, entry) in history.enumerated() {
          let height = size.height * (entry.pressure == 4 ? 1 : entry.pressure == 2 ? 0.66 : 0.33)
          let tint: Color =
            entry.pressure == 4
            ? .red : entry.pressure == 2 ? .orange : entry.pressure == 1 ? .teal : .gray
          context.fill(
            Path(
              roundedRect: CGRect(
                x: CGFloat(i) * width, y: size.height - height,
                width: max(1, width - 1), height: height), cornerRadius: 1), with: .color(tint))
        }
      }.frame(height: 30)
      Text(
        sample.map {
          $0.spare < 0
            ? "여유 미확인"
            : "여유 \(decimal($0.spare)) GiB"
              + ($0.compressed >= 0 ? " · 압축 \(decimal($0.compressed)) GiB" : "")
        }
          ?? "측정 중"
      ).font(.callout)
    }.lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity, alignment: .leading)
      .help("오른쪽이 현재입니다. 막대가 높을수록 메모리 압력이 큽니다. 낮음은 정상, 중간은 주의, 높음은 위험입니다.")
  }
}

struct UsageValue: View {
  let text: String
  let fraction: Double
  let tint: Color
  var body: some View {
    VStack(alignment: .trailing, spacing: 5) {
      Text(text).lineLimit(1).minimumScaleFactor(0.85)
      GeometryReader { box in
        ZStack(alignment: .leading) {
          Capsule().fill(Color.secondary.opacity(0.12))
          Capsule().fill(tint).frame(width: box.size.width * CGFloat(min(1, max(0, fraction))))
        }
      }.frame(height: 5)
    }
  }
}

struct UsageSummary: View {
  let groups: [Group]
  let title: String
  var body: some View {
    let cpu = groups.compactMap(\.cpu)
    let memory = groups.reduce(0.0) { $0 + $1.displayMemory }
    HStack(spacing: 12) {
      Text(title).fontWeight(.semibold)
      Text("프로세스 \(groups.reduce(0) { $0 + $1.count })개")
      Spacer()
      let share = cpu.reduce(0, +) / Double(max(1, cores))
      UsageValue(
        text: cpu.isEmpty ? "CPU 측정 중" : "전체 CPU의 \(decimal(share))%", fraction: share / 100,
        tint: .blue
      ).frame(width: 124)
      UsageValue(
        text: "메모리 \(decimal(memory / 1024)) GiB",
        fraction: memory * bytesPerMiB / Double(ProcessInfo.processInfo.physicalMemory), tint: .teal
      ).frame(width: 124)
    }.font(.callout).lineLimit(1).minimumScaleFactor(0.8)
      .help("이 합계는 Mac 전체 코어와 물리 메모리 기준입니다. 아래 행은 한 코어 기준이며 물리 메모리를 읽지 못한 프로세스는 RSS로 추정합니다.")
  }
}
