import Foundation

// Plain outbound text only. No agent calls, paths, IDs or command lines in
// the message. The recipient uses its own runner and permission checks.
enum AgentAdvice: String, CaseIterable {
  case reduce = "한 번에 하나"
  case pause = "새 테스트 보류"
  case recover = "단계적 재개"

  var message: String {
    switch self {
    case .reduce:
      return
        "이 작업에서는 빌드와 테스트를 직접 실행하되 한 번에 하나씩 진행해 주세요. 가능하면 테스트 워커도 하나로 줄이고 중복 실행은 피하세요. 이미 진행 중인 작업은 유지하고, 필수 검증은 생략하지 마세요."
    case .pause:
      return
        "새 빌드와 무거운 테스트 시작을 잠시 보류해 주세요. 진행 중인 작업은 유지하고, 가능한 코드 검토와 문서 작업부터 계속하세요. 재개 안내가 없으면 5분 후 이 기기의 여유를 직접 확인하고 하나씩 실행하세요. 검증하지 못했다면 결과에 명시하세요."
    case .recover:
      return
        "보류했던 빌드나 테스트가 남아 있다면 현재 상태를 직접 확인하고 한 번에 하나씩 재개해 주세요. 이미 끝난 검증은 반복하지 마세요. 여유가 유지될 때만 병렬도를 조금씩 늘리세요."
    }
  }
  static func recommended(_ state: Scheduler) -> Self {
    if state.streak >= 2 || state.capacity == 0 { return .pause }
    if state.calm >= 3 && state.latest.pressure == 1 && state.latest.heat < 2
      && state.latest.cpu >= 0 && state.latest.cpu < 75 && state.waiting == 0
    {
      return .recover
    }
    return .reduce
  }
}

struct ChatTarget: Identifiable, Equatable {
  let id: UUID
  let pane, worktree, provider: String
  init?(_ place: AgentPlace) {
    guard place.kind == "chat", let uuid = place.uuid, place.path != nil,
      !place.paneKey.isEmpty
    else { return nil }
    id = uuid
    pane = place.paneKey
    worktree = place.worktreeId
    provider = place.agent
  }
  var label: String { provider + " · " + String(id.uuidString.suffix(8)) }

  func arguments(_ advice: AgentAdvice, after refresh: [AgentPlace], workingOnly: Bool = false)
    throws -> [String]
  {
    let matches = refresh.filter { $0.uuid == id }
    guard matches.count == 1, let current = matches.first, ChatTarget(current) == self,
      !workingOnly || current.state == "working"
    else { throw Problem("대상이 변경됐습니다. 다시 조회하고 선택하세요.") }
    return [
      "agent", "send", "orca_session_id:" + id.uuidString.lowercased(), advice.message, "--now",
    ]
  }
}

// One explicit opt-in per target. Finite, in-memory and never retried.
// No live connection is created by opening the app or enabling lookup.
struct GuidanceCycle {
  let target: ChatTarget
  let armed: Double
  var pausedAt: Double?

  func expired(_ now: Double) -> Bool {
    now - armed >= 3600 || pausedAt.map { now - $0 >= 300 } == true
  }

  func next(_ state: Scheduler, now: Double) -> AgentAdvice? {
    guard state.enabled, !expired(now), !state.samples.isEmpty,
      now >= state.latest.time, now - state.latest.time < 10
    else { return nil }
    if let pausedAt {
      return now - pausedAt >= 15 && AgentAdvice.recommended(state) == .recover ? .recover : nil
    }
    return state.streak >= 2 ? .pause : nil
  }
}

struct Guidance {
  var cycles = [UUID: GuidanceCycle]()
  var automatic = AutomaticAdvice()
  var pauses = 0
  var resumes = 0
  var overview: String {
    if busy != nil || automatic.checking { return "Orca · 대상 확인 중" }
    let pending = cycles.values.filter { $0.pausedAt != nil }.count
    if pending > 0 { return "Orca · 보류 요청 후 회복 확인 중 \(pending)곳" }
    if automatic.enabled { return "Orca 자동 안내 켜짐" }
    return cycles.isEmpty ? "Orca 자동 안내 꺼짐" : "Orca · 선택한 채팅 \(cycles.count)곳 대기"
  }
  var busy: UUID?
  var status = ""
  var accepted = 0
  var revision = UUID()

  mutating func stop() {
    cycles.removeAll()
    automatic.checking = false
    revision = UUID()
  }
}

extension Monitor {
  // Called on the main queue, even when the window is hidden.
  func assess(_ state: Scheduler, now: Double) {
    guard !capture else { return }
    if guidance.automatic.enabled && !state.enabled { setAutomatic(false) }
    guard orca.enabled || guidance.automatic.enabled, state.enabled else {
      if !guidance.cycles.isEmpty { guidance.stop() }
      return
    }
    guard guidance.busy == nil else { return }
    if guidance.automatic.enabled && guidance.cycles.isEmpty {
      findWorkingChats(state, now: now)
      return
    }
    guard !guidance.cycles.isEmpty else { return }
    for cycle in guidance.cycles.values.sorted(by: { $0.armed < $1.armed }) {
      if cycle.expired(now)
        || (guidance.automatic.enabled && cycle.pausedAt == nil
          && (state.streak < 2 || now - cycle.armed > 45))
      {
        guidance.cycles.removeValue(forKey: cycle.target.id)
        guidance.status = cycle.target.label + " · 자동 안내 만료"
      } else if let advice = cycle.next(state, now: now) {
        send(cycle.target, advice: advice, automatic: true)
        return
      }
    }
  }

  func send(_ target: ChatTarget, advice: AgentAdvice, automatic: Bool) {
    let allWorking = guidance.automatic.enabled
    guard !capture, allWorking ? automatic : orca.enabled, guidance.busy == nil else { return }
    let revision = guidance.revision
    let service = adviceService
    guidance.busy = target.id
    guidance.status = "전송 전 대상 확인 중…"
    DispatchQueue.global(qos: .utility).async {
      let result = Result {
        let places = try service.read()
        let args = try target.arguments(advice, after: places, workingOnly: allWorking)
        return (places, args)
      }
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        guard self.orca.enabled || self.guidance.automatic.enabled,
          self.guidance.revision == revision,
          !automatic || self.guidance.cycles[target.id]?.next(self.scheduler, now: clock) == advice
        else {
          self.guidance.busy = nil
          self.guidance.status = "상태 변경으로 전송 취소"
          return
        }
        guard case .success((let places, let args)) = result,
          !allWorking || advice != .pause
            || AutomaticAdvice.candidates(places, work: self.busyTools).contains(target)
        else {
          self.guidance.busy = nil
          self.guidance.cycles.removeValue(forKey: target.id)
          self.guidance.status = "대상 확인 실패 · 전송하지 않았습니다."
          return
        }
        DispatchQueue.global(qos: .utility).async {
          let ok = service.deliver(args)
          DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.guidance.busy = nil
            guard self.guidance.revision == revision else { return }
            if ok {
              self.guidance.accepted += 1
              if advice == .pause {
                self.guidance.pauses += 1
                if self.adviceImpact?.after != nil || self.adviceImpact?.visible(at: clock) != true
                {
                  self.adviceImpact = WorkImpact(
                    .advice, samples: self.scheduler.samples, now: clock)
                }
              }
              if advice == .recover { self.guidance.resumes += 1 }
            }
            if ok && automatic && advice == .pause {
              self.guidance.cycles[target.id]?.pausedAt = clock
            } else {
              self.guidance.cycles.removeValue(forKey: target.id)
            }
            self.guidance.status =
              target.label + " · "
              + (ok ? advice.rawValue + " 접수 · 이행 여부 미확인" : "접수 미확인 · 자동 재시도 없음")
          }
        }
      }
    }
  }
}

extension OrcaAdapter {
  static func deliver(_ args: [String]) -> Bool {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = args + ["--environment", "local", "--json"]
    process.standardInput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    process.standardOutput = output
    do { try process.run() } catch { return false }
    let bytes = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0,
      let response = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any]
    else { return false }
    return response["ok"] as? Bool == true
  }
}
