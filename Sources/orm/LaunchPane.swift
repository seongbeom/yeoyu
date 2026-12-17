import SwiftUI

// Keep selections in memory for this app run. Do not write recents, project
// paths, command lines or authentication material to the resource ledger.
final class LaunchSelection: ObservableObject {
  @Published var project: URL?
  @Published var paths = [AgentTool: URL]()
  @Published var protect = false
  @Published var claudePlugin = false
  @Published var claudeHooks = false
  @Published var category = 0
  @Published var protectOmp = false
  @Published var ompAll = false
  @Published var workerDefaults = !UserDefaults.standard.bool(forKey: "SkipWorkerDefaults") {
    didSet { UserDefaults.standard.set(!workerDefaults, forKey: "SkipWorkerDefaults") }
  }
  @Published var guardShells = !UserDefaults.standard.bool(forKey: "SkipShellBudget") {
    didSet { UserDefaults.standard.set(!guardShells, forKey: "SkipShellBudget") }
  }
  @Published var buildsOnly = !UserDefaults.standard.bool(forKey: "GuardEveryShell") {
    didSet { UserDefaults.standard.set(!buildsOnly, forKey: "GuardEveryShell") }
  }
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
    let protection: Bool
    let includeShell: Bool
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
        Picker("도구", selection: $selection.category) {
          Text("기본").tag(0)
          Text("추가").tag(1)
          Text("기타").tag(2)
        }.labelsHidden().pickerStyle(.segmented).frame(width: 200)
        Spacer()
        Toggle("빌드 병렬도 자동 설정", isOn: $selection.workerDefaults)
          .help(
            "시작할 때 Cargo, CMake, CTest, Go, Rayon, OpenMP 등의 기본 병렬도를 정합니다. 이번 세션에만 적용하고 기존 설정은 유지합니다."
          )
      }
      let tools = AgentTool.allCases.dropFirst(selection.category * 4).prefix(4)
      ForEach(Array(tools), id: \.self) { tool in
        row(tool)
        Divider()
      }
      HStack {
        Toggle("새 셸 작업 자동 대기", isOn: $selection.guardShells)
        Picker("대기 대상", selection: $selection.buildsOnly) {
          Text("지원 빌드·테스트").tag(true)
          Text("모든 명령").tag(false)
        }.labelsHidden().disabled(!selection.guardShells)
      }
      Text(
        selection.buildsOnly
          ? "Bash·Zsh에서 swift build, cargo test, npm test 등은 대기하고 조회는 통과합니다. 절대 경로, 별도 스크립트, 연결을 지운 도구는 제외될 수 있습니다."
          : "Bash·Zsh가 가벼운 조회도 기다립니다. 기존 시작 파일이나 격리 환경에 따라 적용되지 않을 수 있습니다."
      )
      .font(.callout).fixedSize(horizontal: false, vertical: true)
      if !selection.message.isEmpty {
        Text(selection.message).font(.callout).textSelection(.enabled)
          .fixedSize(horizontal: false, vertical: true)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
      .onAppear { selection.discover() }
      .alert(item: $pending) { change in
        let target = change.project.appendingPathComponent(
          change.folder + "/" + change.tool.projectHookFile
        ).path
        let detail =
          change.enable
          ? change.tool == .claude
            ? "하위 에이전트와 지원 빌드·테스트를 과부하 때 보류합니다. Git 루트에 앱 경로가 든 새 파일을 생성하며 기존 설정은 덮어쓰지 않습니다. 저장소에 올리지 마세요. 실행 중인 Claude Code에서는 /hooks를 확인하세요."
            : change.includeShell
              ? "과부하 때 하위 에이전트와 모든 셸 호출을 거절합니다. 간단한 조회도 포함됩니다. 명령 원문은 전달하지 않습니다. Git 루트에 앱 경로가 든 새 파일을 생성합니다. 저장소에 올리지 마세요."
              : change.protection
                ? "새 하위 에이전트 생성만 과부하 때 거절합니다. 명령 입력은 연결하지 않습니다. Git 루트에 앱 경로가 든 새 파일을 생성합니다. 저장소에 올리지 마세요."
                : "Git 루트에 새 파일을 만듭니다. 시작 시 자원 상태를 에이전트에 전달합니다. 파일에는 이 앱의 로컬 경로가 포함됩니다. 저장소에 올리지 마세요. 도구에서 내용을 검토하고 필요한 신뢰 설정을 확인하세요."
          : "이 앱이 만든 내용과 같을 때만 파일을 같은 폴더에 백업하고 연결을 해제합니다."
        return Alert(
          title: Text(
            change.tool.title
              + (change.tool == .claude
                ? " 프로젝트 보호"
                : change.includeShell ? " 전체 셸 보호" : change.protection ? " 하위 에이전트 보호" : " 시작 안내")
              + (change.enable ? " 추가" : " 해제")),
          message: Text(target + "\n\n" + detail),
          primaryButton: .default(Text(change.enable ? "추가" : "해제")) {
            do {
              selection.message = try projectHooks(
                change.tool, enable: change.enable, protection: change.protection,
                includeShell: change.includeShell,
                at: change.project)
              if change.tool == .claude && change.enable {
                selection.protect = false
                selection.claudeHooks = false
                selection.claudePlugin = false
              }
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
        Menu("프로젝트 보호") {
          if tool == .codex || tool == .agy {
            Button("하위 작업과 모든 셸 보호 켜기…") {
              request(tool, folder, enable: true, protection: true, includeShell: true)
            }
            Button("하위 작업과 모든 셸 보호 해제…") {
              request(tool, folder, enable: false, protection: true, includeShell: true)
            }
            Divider()
            Button("하위 에이전트 보호 켜기…") { request(tool, folder, enable: true, protection: true) }
            Button("하위 에이전트 보호 해제…") { request(tool, folder, enable: false, protection: true) }
            Divider()
          }
          Button("시작 안내 추가…") { request(tool, folder, enable: true) }
          Button("시작 안내 해제…") { request(tool, folder, enable: false) }
        }.frame(width: 117).disabled(selection.project == nil)
      } else if tool == .omp {
        Picker(
          "이번 세션",
          selection: Binding(
            get: { selection.ompAll ? 2 : selection.protectOmp ? 1 : 0 },
            set: {
              selection.ompAll = $0 == 2
              selection.protectOmp = $0 > 0
            })
        ) {
          Text("기본").tag(0)
          Text("하위 작업 보호").tag(1)
          Text("셸도 보호").tag(2)
        }.labelsHidden().frame(width: 117).help("이번 세션의 하위 작업 또는 셸까지 보호합니다. 과부하 때 조회도 거절할 수 있습니다.")
      } else if tool == .claude {
        Menu("프로젝트 보호") {
          Button("빌드·테스트와 하위 작업 보호 켜기…") {
            request(tool, ".claude", enable: true, protection: true)
          }
          Button("프로젝트 보호 해제…") { request(tool, ".claude", enable: false, protection: true) }
        }.frame(width: 117).disabled(selection.project == nil)
        Picker(
          "이번 세션",
          selection: Binding(
            get: {
              selection.claudePlugin ? 3 : selection.protect ? 2 : selection.claudeHooks ? 1 : 0
            },
            set: {
              selection.claudePlugin = $0 == 3
              selection.protect = $0 == 2
              selection.claudeHooks = $0 == 1
            })
        ) {
          Text("기본").tag(0)
          Text("시작 안내").tag(1)
          Text("사전 보호").tag(2)
          Text("플러그인").tag(3)
        }.labelsHidden().frame(width: 117).help(
          "사전 보호와 내장 플러그인은 이번 세션에서만 작동합니다. 프로젝트 보호를 켰다면 기본을 선택하세요.")
      }
      Button(path == nil ? "CLI 선택…" : "경로 변경…") { locate(tool) }
        .help(path?.path ?? "설치된 " + tool.rawValue + " 실행 파일을 선택하세요.")
      Button("실행") { start(tool) }
        .disabled(path == nil || selection.opening)
        .accessibilityLabel(tool.title + " 실행")
    }.frame(minHeight: 38)
  }

  func request(
    _ tool: AgentTool, _ folder: String, enable: Bool, protection: Bool = false,
    includeShell: Bool = false
  ) {
    guard let project = selection.project else { return }
    pending = Change(
      tool: tool, enable: enable, project: project, folder: folder, protection: protection,
      includeShell: includeShell)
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
      claudeHooks: tool == .claude && selection.claudeHooks,
      protection: (tool == .claude && selection.protect) || (tool == .omp && selection.protectOmp),
      workerDefaults: selection.workerDefaults, guardShells: selection.guardShells,
      buildsOnly: selection.buildsOnly,
      ompAll: tool == .omp && selection.ompAll,
      claudePlugin: tool == .claude && selection.claudePlugin)
    selection.opening = true
    do {
      try launch.openTerminal { error in
        selection.opening = false
        selection.message = error ?? (tool.title + " 시작을 요청했습니다. Terminal에서 진행 상태를 확인하세요.")
        if error == nil {
          selection.protectOmp = false
          selection.ompAll = false
        }
        if error == nil && tool == .claude {
          selection.claudePlugin = false
          selection.claudeHooks = false
          selection.protect = false
        }
      }
    } catch {
      selection.opening = false
      selection.message = String(describing: error)
    }
  }
}
