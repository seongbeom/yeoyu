import SwiftUI

extension Lease {
  var displayName: String {
    guard build == nil, agent == nil, routed == nil else { return label }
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
  var active: Int {
    state.jobs.filter { $0.started != nil && $0.granted > 0 && !$0.detached }.count
  }
  func menuTitle(_ g: Guidance) -> String {
    if !state.enabled { return "꺼짐" }
    if state.waiting > 0 { return "대기 \(state.waiting)" }
    if g.busy != nil { return "전송" }
    if g.cycles.values.contains(where: { $0.pausedAt != nil }) { return "보류 요청" }
    if active > 0 { return "실행 \(active)" }
    if g.automatic.enabled || !g.cycles.isEmpty { return "안내 켬" }
    return "관찰"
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
      && (state.capacity == 0 || state.streak >= 2 || state.diskLow || state.waiting > 0)
  }
  var direction: String {
    if !state.enabled { return "꺼짐" }
    if state.samples.isEmpty { return "측정 중" }
    if state.capacity == 0 { return "시작 보류" }
    if let last = state.transitions?.last, last.to == state.capacity, last.from != last.to,
      (0...15).contains(Date().timeIntervalSince1970 - last.timestamp)
    {
      return last.to < last.from ? "줄임" : "늘림"
    }
    return state.streak >= 2 ? "제한 중" : "유지"
  }

  var phase: String {
    if !state.enabled { return "자동 조절 꺼짐" }
    if state.samples.isEmpty { return "사용량 측정 중" }
    if state.jobs.isEmpty { return "사용량 관찰 중" }
    if state.capacity == 0 { return "새 작업 시작 보류" }
    if state.reserved > state.capacity { return "동시 실행 줄이는 중" }
    if state.waiting > 0 { return "다음 작업 대기 중" }
    if state.diskLow { return "빌드 한 번에 하나씩" }
    if state.streak >= 2 { return "동시 실행 제한 중" }
    if state.reason.contains("단계적 회복") { return "동시 실행 늘리는 중" }
    return active == 0 ? "조절할 작업 없음" : "자동 조절 중"
  }
  var detail: String {
    if !state.enabled { return "새 요청을 기다리지 않고 한 개씩 시작합니다." }
    if state.samples.isEmpty { return "CPU와 메모리 상태를 확인하고 있습니다." }
    if state.jobs.isEmpty { return "현재 시작을 늦춘 작업이 없습니다. 새 요청이 오면 Mac의 여유에 맞춰 배정합니다." }
    if state.capacity == 0 {
      return state.calm > 0
        ? "안정 상태 \(min(3, state.calm))/3회 확인 · 3회 연속 안정되면 하나씩 늘립니다."
        : state.reason + " · 3회 연속 안정되면 다시 시작합니다."
    }
    if let i = state.queue(now: clock).first {
      let reason = state.jobs[i].reason
      if reason.contains("같은 프로젝트") { return "같은 프로젝트에서 실행 중인 빌드가 끝나면 시작합니다." }
      if reason.contains("반환 대기") { return "진행 중인 작업이 끝나면 다음 요청을 검토합니다." }
      return reason
    }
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
  var guidance: Guidance
  var body: some View {
    let current = ControlStatus(state: state)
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
          Text(guidance.overview).font(.callout).lineLimit(1).minimumScaleFactor(0.8)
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
