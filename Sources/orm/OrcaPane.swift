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

enum AgentInstructions {
  // Keep the account name out of shell examples. A local path is only
  // included with the user's explicit opt-in.
  static func make(path: String? = nil, home: URL = Broker.home) -> String {
    let command: String
    if let path, path.hasPrefix(home.path + "/") {
      command = "\"$HOME\"/" + quote(String(path.dropFirst(home.path.count + 1)))
    } else {
      command = path.map(quote) ?? "yeoyu"
    }
    return """
      이 작업과 하위 작업에 YEOYU를 사용해 주세요.\(path == nil ? "" : "\n아래 yeoyu 대신 \(command) 을 실행하세요.")
      빌드와 테스트 전에 yeoyu check 로 상태를 확인하세요.
      Swift와 Cargo는 yeoyu build -- 뒤에 빌드 명령을 붙이세요. 그 밖의 명령은 yeoyu run -- 뒤에 실행 파일과 인자를 나눠 붙이세요.
      독립 작업은 yeoyu batch -- 명령1 ::: 명령2 로 나눠 실행하세요.
      Jest와 Playwright는 각각 yeoyu run jest -- 와 yeoyu run playwright -- 뒤에 테스트 인자를 붙이세요.
      중첩 예약은 피하세요. 대기 중에는 같은 명령을 다시 시작하지 말고, 실행 파일이 없거나 대기 시간이 초과되면 이유를 알려 주세요.
      """
  }
}

struct OrcaPane: View {
  @ObservedObject var monitor: Monitor
  @State private var includePath = false
  @State private var copied = false
  private var instructions: String {
    AgentInstructions.make(path: includePath ? binaryPath : nil)
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Text("Orca 세션 대조").font(.headline)
        Spacer()
        Text(monitor.orca.status).foregroundStyle(.secondary)
        Toggle("세션 대조", isOn: Binding(get: { monitor.orca.enabled }, set: { monitor.setOrca($0) }))
          .labelsHidden().toggleStyle(.switch).disabled(monitor.capture)
      }
      Text("이 앱을 열어 둔 동안에만 로컬 패널과 프로세스를 대조합니다. 대화 내용은 읽지 않으며 메시지를 보내지 않습니다.")
        .fixedSize(horizontal: false, vertical: true)
      if monitor.orca.enabled {
        HStack {
          Button("다시 조회") { monitor.lookupOrca() }.disabled(monitor.orca.pending != nil)
          Text("Orca 실행과 시스템 jq가 필요합니다.").foregroundStyle(.secondary)
        }
      }
      Divider()
      HStack {
        Text("Orca에 작업 맡기기").font(.headline)
        Spacer()
        Button(copied ? "복사됨" : "지시문 복사") {
          NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
          copied = NSPasteboard.general.setString(instructions, forType: .string)
        }
      }
      Text("아래 지시문을 복사해 원하는 채팅에 붙여넣으세요. 세션 대조를 켜지 않아도 됩니다.")
      Toggle("이 Mac의 앱 경로 포함", isOn: $includePath)
        .onChange(of: includePath) { _ in copied = false }
      Text(
        includePath
          ? "채팅을 보내기 전에 설치 경로가 공유돼도 괜찮은지 확인하세요."
          : "Orca 셸에서 yeoyu 명령을 찾지 못하면 경로를 포함하세요."
      ).foregroundStyle(.secondary)
      Text(instructions).font(.callout).textSelection(.enabled).fixedSize(
        horizontal: false, vertical: true
      )
      .padding(10).frame(maxWidth: .infinity, alignment: .leading)
      .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
    }
  }
}
