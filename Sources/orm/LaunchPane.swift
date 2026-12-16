import SwiftUI

// Keep selections in memory for this app run. Do not write recents, project
// paths, command lines or authentication material to the resource ledger.
final class LaunchSelection: ObservableObject {
  @Published var project: URL?
  @Published var paths = [AgentTool: URL]()
  @Published var claudeHooks = false
  @Published var autoBuilds = false
  @Published var more = false
  @Published var message = ""
  @Published var opening = false
  func discover() {
    for tool in AgentTool.allCases {
      if let path = paths[tool], tool.accepts(path) { continue }
      paths[tool] = tool.find()
    }
  }
}

struct LaunchPane: View {
  @ObservedObject var selection: LaunchSelection
  @State private var pending: Change?
  struct Change: Identifiable {
    let id = UUID()
    let tool: AgentTool
    let enable: Bool
    let project: URL
    let folder: String
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack {
        Image(systemName: "folder")
        Text(selection.project?.path ?? "작업할 폴더를 선택하세요")
          .lineLimit(1).truncationMode(.middle)
        Spacer()
        Button(selection.project == nil ? "폴더 선택…" : "변경…") { chooseFolder() }
      }.padding(.vertical, 4)
      Divider()
      HStack {
        Picker("도구", selection: $selection.more) {
          Text("기본 도구").tag(false)
          Text("추가 도구").tag(true)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 200)
        Spacer()
        Toggle("세션 빌드 조절", isOn: $selection.autoBuilds)
      }
      let tools = selection.more ? AgentTool.allCases.suffix(4) : AgentTool.allCases.prefix(4)
      ForEach(Array(tools), id: \.self) { tool in
        row(tool)
        Divider()
      }
      Text(
        selection.autoBuilds
          ? "이 세션의 PATH에 임시 도구를 추가합니다. Swift·Cargo·npm·pnpm의 지원 명령만 조절하고 세션 종료 시 제거합니다. 연결 진단에서 실제 요청을 확인하세요."
          : "새 Terminal에서 시작한 뒤 약 10초 후 예약을 반환합니다. 이후 빌드도 조절하려면 ‘세션 빌드 조절’을 켜세요."
      )
      .font(.callout).fixedSize(horizontal: false, vertical: true)
      if !selection.message.isEmpty {
        Text(selection.message).font(.callout).textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
      .onAppear { selection.discover() }
      .alert(item: $pending) { change in
        let target = change.project.appendingPathComponent(change.folder + "/hooks.json").path
        let detail =
          change.enable
          ? "Git 루트에 새 파일을 만듭니다. 시작 시 자원 상태를 에이전트에 전달합니다. Codex 안내에는 실행 경로도 포함됩니다. 파일에는 이 앱의 로컬 경로가 포함됩니다. 저장소에 올리지 마세요. 도구에서 내용을 검토하고 필요한 신뢰 설정을 확인하세요."
          : "이 앱이 만든 내용과 같을 때만 파일을 같은 폴더에 백업하고 연결을 해제합니다."
        return Alert(
          title: Text(change.tool.title + (change.enable ? " 시작 안내 추가" : " 시작 안내 해제")),
          message: Text(target + "\n\n" + detail),
          primaryButton: .default(Text(change.enable ? "추가" : "해제")) {
            do {
              selection.message = try projectHooks(
                change.tool, enable: change.enable, at: change.project)
            } catch { selection.message = String(describing: error) }
          }, secondaryButton: .cancel(Text("취소")))
      }
  }

  func row(_ tool: AgentTool) -> some View {
    let path = selection.paths[tool]
    return HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 4) {
        Text(tool.title).font(.headline)
        Text(path == nil ? "CLI를 찾지 못했습니다" : "CLI 감지됨")
          .foregroundStyle(.secondary).font(.caption)
      }.frame(width: 135, alignment: .leading)
      Spacer(minLength: 0)
      if let folder = tool.hookFolder {
        Menu("프로젝트 안내") {
          Button("시작 안내 추가…") { request(tool, folder, enable: true) }
          Button("시작 안내 해제…") { request(tool, folder, enable: false) }
        }.frame(width: 117).disabled(selection.project == nil)
      } else if tool == .claude {
        Toggle("이번 세션 안내·제안", isOn: $selection.claudeHooks)
          .help("세션 시작 안내와 일부 테스트 명령의 변경을 제안합니다. 기존 설정 파일은 바꾸지 않습니다.")
      }
      Button(path == nil ? "CLI 선택…" : "경로 변경…") { locate(tool) }
        .help(path?.path ?? "설치된 " + tool.rawValue + " 실행 파일을 선택하세요.")
      Button("실행") { start(tool) }
        .disabled(path == nil || selection.opening)
        .accessibilityLabel(tool.title + " 실행")
    }.frame(minHeight: 38)
  }

  func request(_ tool: AgentTool, _ folder: String, enable: Bool) {
    guard let project = selection.project else { return }
    pending = Change(tool: tool, enable: enable, project: project, folder: folder)
  }

  @MainActor func chooseFolder() {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.allowsMultipleSelection = false
    panel.directoryURL = selection.project
    panel.prompt = "폴더 선택"
    if panel.runModal() == .OK {
      selection.project = panel.url?.resolvingSymlinksInPath()
      selection.message = ""
    }
  }

  @MainActor func locate(_ tool: AgentTool) {
    let panel = NSOpenPanel()
    panel.title = tool.rawValue + " 실행 파일 선택"
    panel.directoryURL = selection.paths[tool]?.deletingLastPathComponent()
    panel.showsHiddenFiles = true
    panel.resolvesAliases = false
    guard panel.runModal() == .OK, let url = panel.url else { return }
    guard tool.accepts(url) else {
      selection.message =
        "이름이 " + tool.rawValue + "인 CLI 실행 파일을 선택하세요. 데스크톱 앱과 CLI는 별도로 설치될 수 있습니다."
      return
    }
    selection.paths[tool] = url
    selection.message = ""
  }

  @MainActor func start(_ tool: AgentTool) {
    if selection.project == nil { chooseFolder() }
    guard let project = selection.project, let path = selection.paths[tool] else { return }
    let launch = TerminalLaunch(
      project: project, tool: tool, executable: path,
      claudeHooks: tool == .claude && selection.claudeHooks, autoBuilds: selection.autoBuilds)
    selection.opening = true
    do {
      try launch.openTerminal { error in
        selection.opening = false
        selection.message = error ?? (tool.title + " 시작을 요청했습니다. Terminal에서 진행 상태를 확인하세요.")
        if error == nil && tool == .claude { selection.claudeHooks = false }
      }
    } catch {
      selection.opening = false
      selection.message = String(describing: error)
    }
  }
}
