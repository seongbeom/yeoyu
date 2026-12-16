import SwiftUI

// Only the owner of the current request may update the visible associations.
// A lookup finishing after the user switches off must not restore old data.
struct OrcaLink {
  private(set) var enabled: Bool
  private(set) var catalog: OrcaAdapter?
  private(set) var pending: UUID?
  private(set) var revision = UUID()
  private var next: Double = 0

  init(enabled: Bool) { self.enabled = enabled }

  var status: String {
    guard enabled else { return "꺼짐" }
    if pending != nil { return "조회 중…" }
    guard let catalog, !catalog.agents.isEmpty else { return "확인된 로컬 세션 없음" }
    return "로컬 에이전트 \(catalog.agents.count)개 · 터미널 \(catalog.terminals.count)개"
  }
  func shouldLookup(now: Double) -> Bool { enabled && pending == nil && now >= next }
  mutating func begin() -> UUID {
    let token = UUID()
    pending = token
    return token
  }
  mutating func receive(_ value: OrcaAdapter, token: UUID, now: Double) {
    guard enabled, pending == token else { return }
    pending = nil
    catalog = value
    next = now + 90
    revision = UUID()
  }
}

struct OrcaPane: View {
  @ObservedObject var monitor: Monitor
  @State private var selected: UUID?
  @State private var choice = AgentAdvice.reduce
  @State private var copied = false
  @State private var draft: Proposal?
  struct Proposal: Identifiable {
    let id = UUID()
    let target: ChatTarget
    let advice: AgentAdvice?
  }
  private var chats: [AgentPlace] {
    guard monitor.orca.enabled, !monitor.capture else { return [] }
    return (monitor.orca.catalog?.agents ?? []).filter { ChatTarget($0) != nil }
  }
  private var target: ChatTarget? {
    chats.first { $0.uuid == selected }.flatMap(ChatTarget.init)
  }
  private var busy: Bool { monitor.guidance.busy != nil }
  private var armed: Bool { selected.flatMap { monitor.guidance.cycles[$0] } != nil }

  private func confirmation(_ request: Proposal) -> Alert {
    let recipient = request.target
    let text =
      request.advice?.message
      ?? ("1시간 동안 부하가 두 번 연속 높으면 보류 한 번, 이후 5분 안에 안정되면 재개 한 번을 보냅니다.\n\n"
        + AgentAdvice.pause.message + "\n\n" + AgentAdvice.recover.message)
    return Alert(
      title: Text(recipient.provider + " · " + recipient.id.uuidString),
      message: Text(text + "\n\n현재 작업에 전달되며 모델 호출이 발생할 수 있습니다. 실행 여부는 에이전트가 결정합니다."),
      primaryButton: .default(Text(request.advice == nil ? "이 채팅만 자동 안내" : "이 채팅에 한 번 보내기")) {
        guard !monitor.guidance.automatic.enabled, monitor.orca.enabled, !monitor.capture, !busy,
          target == recipient
        else { return }
        if let advice = request.advice {
          monitor.send(recipient, advice: advice, automatic: false)
        } else if monitor.scheduler.enabled {
          monitor.guidance.cycles[recipient.id] = GuidanceCycle(target: recipient, armed: clock)
          monitor.guidance.status = recipient.label + " · 부하 감시 시작"
        }
      }, secondaryButton: .cancel(Text("취소")))
  }

  private func label(_ place: AgentPlace) -> String {
    "\(place.agent) · \(ProjectMap.label(place.path)) · \(place.short ?? "")"
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 11) {
      AutoAdvicePanel(m: monitor)
      Divider()
      if !monitor.guidance.automatic.enabled {
        HStack {
          Text("개별 채팅 선택").font(.headline)
          Spacer()
          Text(monitor.orca.status).foregroundStyle(.secondary)
          Toggle(
            "세션 대조", isOn: Binding(get: { monitor.orca.enabled }, set: { monitor.setOrca($0) })
          )
          .labelsHidden().toggleStyle(.switch).disabled(monitor.capture)
        }
        Text("에이전트가 원래 도구에서 직접 실행합니다. YEOYU는 명령이나 답변을 받지 않습니다.")
          .fixedSize(horizontal: false, vertical: true)
        if monitor.orca.enabled {
          HStack {
            Picker("로컬 채팅", selection: $selected) {
              Text("대상 선택").tag(nil as UUID?)
              ForEach(chats, id: \.paneKey) { place in Text(label(place)).tag(place.uuid) }
            }
            Button("다시 조회") { monitor.lookupOrca() }.disabled(monitor.orca.pending != nil)
          }
        } else {
          Text("위 스위치를 켜고 받을 채팅을 선택하세요. 조회만으로는 보내지 않습니다.").foregroundStyle(.secondary)
        }
        Divider()
        HStack {
          Text("현재 권장 · " + AgentAdvice.recommended(monitor.scheduler).rawValue).fontWeight(.medium)
          Spacer()
          Button(copied ? "복사됨" : "문구 복사") {
            NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
            copied = NSPasteboard.general.setString(choice.message, forType: .string)
          }
        }
        Picker("안내", selection: $choice) {
          ForEach(AgentAdvice.allCases, id: \.self) { option in Text(option.rawValue).tag(option) }
        }.pickerStyle(.segmented).labelsHidden().onChange(of: choice) { _ in copied = false }
        Text(choice.message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
          .padding(10).frame(maxWidth: .infinity, alignment: .leading)
          .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
        HStack {
          Button("한 번 보내기…") {
            if let target { draft = Proposal(target: target, advice: choice) }
          }.disabled(busy || target == nil || armed)
          if armed {
            Button("이 채팅 안내 해제") {
              if let selected { monitor.guidance.cycles.removeValue(forKey: selected) }
            }
          } else {
            Button("부하에 따라 자동 안내…") {
              if let target { draft = Proposal(target: target, advice: nil) }
            }.disabled(busy || target == nil || !monitor.scheduler.enabled)
          }
          Spacer()
          Text("자동 안내 \(monitor.guidance.cycles.count)곳 · 접수 \(monitor.guidance.accepted)건")
          if !monitor.guidance.cycles.isEmpty { Button("모두 해제") { monitor.guidance.stop() } }
        }.alert(item: $draft) { confirmation($0) }
        Text("개별 예약은 1시간 동안 보류와 재개를 각 한 번까지 보냅니다. 앱을 끄면 해제됩니다.")
          .font(.callout).foregroundStyle(.secondary)
      }
    }.onAppear { if monitor.scheduler.streak >= 2 { choice = .pause } }
  }
}
