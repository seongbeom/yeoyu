import SwiftUI

struct BuildDiagnostics: Encodable {
  struct Session: Encodable {
    let agent: String
    let requests: Int
  }
  let enabled: Bool
  let sessions: [Session]
  let running, waiting, remainingTrees, learnedProfiles: Int
  let candidates: [String]
  let scoped: [String]

  init(_ state: Scheduler) {
    enabled = state.enabled
    sessions = state.jobs.compactMap {
      guard let n = $0.routed else { return nil }
      return Session(agent: $0.label, requests: n)
    }
    running = state.jobs.filter { $0.build != nil && $0.started != nil }.count
    waiting = state.jobs.filter { $0.build != nil && $0.started == nil }.count
    remainingTrees = state.jobs.filter(\.orphan).count
    learnedProfiles = state.history.keys.filter { $0.hasPrefix("build.") }.count
    let tools = BuildScope.available(in: BuildScope.path)
    candidates = tools.map(\.rawValue)
    // An agent may replace PATH for a single shell. Report only a wrapper
    // that would win executable lookup in THIS process.
    if let value = getenv(BuildScope.marker), let dir = String(validatingUTF8: value) {
      let paths = BuildScope.path.components(separatedBy: ":")
      scoped = tools.compactMap { tool in
        let first = paths.first { folder in
          access((folder.isEmpty ? "." : folder) + "/" + tool.rawValue, X_OK) == 0
        }
        return first == dir ? tool.rawValue : nil
      }
    } else {
      scoped = []
    }
  }
}

extension Scheduler {
  // Use fixed vocabulary only. Never copy arbitrary historical detail or a
  // path, command, timestamp, per-project key or session identifier.
  var explanation: String {
    let cpu = latest.cpu < 0 ? "측정 중" : "\(Int(latest.cpu))%"
    let summary =
      "CPU \(cpu) · 메모리 압력 \(latest.memoryName) · 발열 \(latest.thermalName)\n"
      + "배정 \(reserved) / 목표 \(capacity) · 대기 \(waiting)건 · 남은 예산 \(Int(remainingMiB)) MiB"
    let advice: String
    if !enabled {
      advice = "자동 조절이 꺼져 있습니다. 연결한 작업의 대기를 적용하려면 자동 조절을 켜세요."
    } else if capacity == 0 {
      advice = "새 작업을 보류합니다. 안정 표본을 3회 확인한 뒤 한 개씩 다시 늘립니다."
    } else if jobs.contains(where: { $0.started == nil && $0.reason == "같은 프로젝트의 빌드 반환 대기" }) {
      advice = "같은 프로젝트의 빌드가 끝나면 대기 작업을 다시 배정합니다."
    } else if waiting > 0 && reserved >= capacity {
      advice = "기존 작업의 예약 반환을 기다립니다. 대기 중인 작업을 중복 실행하지 마세요."
    } else if waiting > 0 {
      advice = "연결된 작업에서 요청별 대기 이유와 메모리 예산을 확인하세요."
    } else if latest.pressure > 1 || latest.heat >= 2 {
      advice = "현재 대기는 없습니다. 새 빌드는 동시 실행 수를 낮춰 시작하세요."
    } else {
      advice = "현재 대기는 없습니다. 실행 전에 배정 분석에서 예상 동시 실행 수를 확인하세요."
    }
    return summary + "\n" + advice
  }

  var reviewPrompt: String {
    "이 Mac의 개발 작업 상태를 요약하고 다음 빌드 전 확인할 사항을 제안해 주세요. 특정 작업이 원인이라고 단정하거나 명령을 실행하지 마세요.\n\n"
      + explanation
  }
}

struct DiagnosticsPane: View {
  @ObservedObject var monitor: Monitor
  @State private var copied = false
  @State private var testing = false
  @State private var outcome = ""
  @State private var order = TableOrder(field: SessionField.requests)
  var body: some View {
    let state = monitor.scheduler
    let info = BuildDiagnostics(state)
    VStack(alignment: .leading, spacing: 11) {
      HStack {
        Text("세션 빌드 조절").font(.headline)
        Spacer()
        Text("실행 \(info.running) · 대기 \(info.waiting) · 학습 이력 \(info.learnedProfiles)개")
          .foregroundStyle(.secondary)
      }
      HStack {
        Button(testing ? "검사 중…" : "모의 연결 검사") {
          testing = true
          Task {
            let success = await Task.detached { (try? BuildScope.probe()) != nil }.value
            outcome = success ? "임시 경로와 모의 배정 정상 · 실제 연결은 요청 수로 확인" : "임시 경로 또는 모의 배정 실패"
            testing = false
          }
        }.disabled(testing || monitor.capture)
        Text(outcome.isEmpty ? "실제 에이전트나 빌드를 실행하지 않습니다." : outcome)
          .font(.caption).foregroundStyle(.secondary)
      }
      if info.sessions.isEmpty {
        Text("연결한 세션이 없습니다. 에이전트에서 ‘세션 빌드 조절’을 켜고 새로 실행하세요.")
      }
      if !info.sessions.isEmpty {
        HStack {
          SortTitle("도구", .name, $order, text: true)
          Spacer()
          SortTitle("빌드 요청", .requests, $order)
        }
      }
      let sorted = info.sessions.sorted { a, b in
        if order.field == .name {
          return order.name(a.agent, b.agent, tie: a.requests > b.requests)
        }
        return order.before(a.requests, b.requests, tie: a.agent < b.agent)
      }
      ForEach(Array(sorted.enumerated()), id: \.offset) { _, session in
        HStack {
          Text(session.agent).fontWeight(.medium)
          Spacer()
          Text(session.requests == 0 ? "빌드 요청 미확인" : "요청 \(session.requests)건 확인")
            .foregroundStyle(session.requests == 0 ? Color.secondary : Color.accentColor)
        }
      }
      Text(
        "Swift·Cargo 빌드와 테스트, Cargo check, npm·pnpm의 build·test를 지원합니다. 절대 경로 실행이나 PATH를 바꾸는 셸은 빠질 수 있습니다. 요청 수는 완료 횟수와 다릅니다."
      )
      .font(.callout).foregroundStyle(.secondary)
      Divider()
      Text("남은 프로세스 트리 \(info.remainingTrees)개").font(.headline)
      Text("예약을 소유한 프로세스가 종료된 뒤에도 관찰된 자식입니다. 강제 종료하지 않습니다.")
        .font(.callout).foregroundStyle(.secondary)
      Divider()
      HStack {
        Text("로컬 진단").font(.headline)
        Spacer()
        Button(copied ? "복사됨" : "AI에 물어볼 내용 복사") {
          NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
          copied = NSPasteboard.general.setString(state.reviewPrompt, forType: .string)
        }
      }
      Text(state.reviewPrompt).font(.callout).textSelection(.enabled)
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
      Text("이 Mac에만 복사됩니다. 외부에 보내기 전에 위 내용을 확인하세요.").font(.caption).foregroundStyle(.secondary)
    }.onChange(of: state.reviewPrompt) { _ in copied = false }
  }
}
