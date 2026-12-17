import SwiftUI

// A transient review list. Only aggregate counts leave the process.
struct ConnectionTarget: Hashable {
  let tool: AgentTool
  let root: URL
  private let inode: ino_t
  private let device: dev_t
  let file: URL
  let existing: Bool

  init?(_ tool: AgentTool, project: String) {
    guard let folder = tool == .claude ? ".claude" : tool.hookFolder,
      project.hasPrefix("/"),
      !project.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    else { return nil }
    let base = URL(fileURLWithPath: project, isDirectory: true).resolvingSymlinksInPath()
    var info = stat()
    guard base.path != "/", base.path != Broker.home.resolvingSymlinksInPath().path,
      base.path != FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path,
      lstat(base.path, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFDIR
    else { return nil }
    inode = info.st_ino
    device = info.st_dev
    guard lstat(base.appendingPathComponent(".git").path, &info) == 0,
      [S_IFDIR, S_IFREG].contains(info.st_mode & S_IFMT)
    else { return nil }
    let dir = base.appendingPathComponent(folder)
    if lstat(dir.path, &info) == 0 {
      guard info.st_mode & S_IFMT == S_IFDIR, info.st_uid == getuid() else { return nil }
    } else if errno != ENOENT {
      return nil
    }
    self.tool = tool
    root = base
    file = dir.appendingPathComponent(tool.projectHookFile)
    existing = lstat(file.path, &info) == 0 || errno != ENOENT
  }

  static func discover(
    _ forest: Forest, resolve: (Identity) -> String? = { ProjectMap().path(for: $0) }
  ) -> [Self] {
    let targets = forest.index.values.compactMap { row -> Self? in
      guard row.key.stamp > 0, let tool = row.launchedAgent ?? AgentTool(rawValue: row.name),
        [.claude, .codex, .agy].contains(tool), let path = resolve(row.key)
      else { return nil }
      return Self(tool, project: path)
    }
    return Set(targets).sorted {
      ($0.tool.rawValue, $0.root.path) < ($1.tool.rawValue, $1.root.path)
    }
  }

  // A new session inherits private startup files. No persistent project hook.
  func session(executable: URL?, workers: Bool, buildsOnly: Bool = false) throws -> TerminalLaunch {
    guard let current = Self(tool, project: root.path), current.root == root,
      current.inode == inode, current.device == device
    else {
      throw Problem("프로젝트 폴더가 바뀌었습니다. 새로고침하세요.")
    }
    guard let executable, tool.accepts(executable) else {
      throw Problem("도구 실행에서 CLI를 먼저 선택하세요.")
    }
    return TerminalLaunch(
      project: root, tool: tool, executable: executable,
      claudeHooks: false, workerDefaults: workers, guardShells: true, buildsOnly: buildsOnly)
  }

  func apply(enable: Bool, allShells: Bool = true) throws -> String {
    guard let current = Self(tool, project: root.path), current.root == root,
      current.inode == inode, current.device == device, current.existing != enable
    else {
      throw Problem("폴더 또는 설정이 변경됐습니다. 목록을 다시 확인하세요.")
    }
    return try projectHooks(
      tool, enable: enable, protection: true, includeShell: allShells && tool != .claude, at: root)
  }

  static func counts(_ targets: [Self]) -> [String: [String: Int]] {
    Dictionary(grouping: targets, by: { $0.tool.rawValue }).mapValues { group in
      ["projects": group.count, "existingFiles": group.filter(\.existing).count]
    }
  }
}

struct ConnectionPane: View {
  @ObservedObject var m: Monitor
  @Environment(\.dismiss) private var dismiss
  @State private var folders = Set<String>()
  @State private var notice = ""
  @State private var allShells = false
  @State private var targets = [ConnectionTarget]()
  @State private var chosen = Set<ConnectionTarget>()
  @State private var results = [ConnectionTarget: String]()
  @State private var confirm = false
  private enum Mode { case user, session, add, remove }
  @State private var mode = Mode.user
  @State private var refresh = 0
  @State private var opening: ConnectionTarget?
  private var disable: Bool { mode == .remove }
  @State private var loading = true

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack {
        Text(m.tr("AI 도구 연결")).font(.title2.bold())
        Spacer()
        Button(m.tr("새로고침")) { reload() }.disabled(loading)
        Button(m.tr("닫기")) { dismiss() }.keyboardShortcut(.cancelAction)
      }
      Picker(m.tr("작업"), selection: $mode) {
        Text(m.tr("모든 프로젝트")).tag(Mode.user)
        Text(m.tr("새 세션")).tag(Mode.session)
        Text(m.tr("프로젝트 추가")).tag(Mode.add)
        Text(m.tr("프로젝트 해제")).tag(Mode.remove)
      }.pickerStyle(.segmented).labelsHidden().onChange(of: mode) { _ in reload() }
      if mode == .user {
        UserGuardPane(m: m, refresh: refresh)
      } else if mode == .session {
        sessionList
      } else {
        HStack {
          Text(disable ? "YEOYU에서 만든 설정만 해제합니다." : "다음부터 이 폴더에서 직접 열어도 적용됩니다.")
          Spacer()
          Button("Git 폴더 추가…") { pickFolder() }.disabled(m.capture || loading)
        }
        if !notice.isEmpty { Text(notice).font(.callout) }
        if !disable {
          Toggle("Codex·agy는 가벼운 조회까지 모든 셸 요청 보류 허용", isOn: $allShells)
        }
        HStack {
          if loading {
            ProgressView().controlSize(.small)
          } else {
            let available = Set(targets.filter { $0.existing == disable && results[$0] == nil })
            Text("대상 \(available.count)곳 · 선택 \(chosen.count)곳").font(.callout)
            Spacer()
            if !disable {
              Button("가능한 곳 모두 선택") { chosen = available }.disabled(available.isEmpty)
            }
            Button("선택 해제") { chosen.removeAll() }.disabled(chosen.isEmpty)
          }
        }
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            if targets.isEmpty && !loading {
              Text("Git 폴더 추가를 눌러 연결할 프로젝트를 선택하세요.")
            }
            ForEach(targets, id: \.self) { item in
              let available = item.existing == disable && results[item] == nil
              VStack(alignment: .leading, spacing: 4) {
                HStack {
                  Toggle(
                    item.tool.title + " · " + ProjectMap.label(item.root.path),
                    isOn: Binding(
                      get: { chosen.contains(item) },
                      set: { checked in
                        if checked { chosen.insert(item) } else { chosen.remove(item) }
                      })
                  ).disabled(!available).fontWeight(.medium)
                  Spacer()
                  if results[item] == nil {
                    Text(item.existing ? "기존 파일 있음" : "설정 파일 없음").font(.callout)
                  }
                }
                Text(item.file.path).font(.callout).textSelection(.enabled).fixedSize(
                  horizontal: false, vertical: true)
                if let result = results[item] { Text(result).fontWeight(.medium) }
              }
              Divider()
            }
          }.frame(maxWidth: .infinity, alignment: .leading)
        }.frame(height: 235)
        Text(
          disable
            ? "도구를 다시 열면 적용됩니다. 직접 수정한 파일은 보존합니다."
            : "기본은 하위 에이전트와 Claude Code의 지정 빌드·테스트입니다. 도구에서 훅 검토를 마치세요. 보류된 요청은 다시 시도해야 합니다. 자동 재개는 새 세션에서 지원합니다."
        ).fixedSize(horizontal: false, vertical: true)
        Text("파일 생성 후 실제 적용은 설정 → 도구 연결에서 확인하세요. 아래는 부팅 이후 전체 응답입니다.").font(.callout)
        HStack {
          Text("허용 \(m.scheduler.guardAllows ?? 0)회 · 보류 \(m.scheduler.guardHolds ?? 0)회").font(
            .headline)
          Spacer()
          Button("선택한 \(chosen.count)곳 \(disable ? m.tr("해제") : "연결")…") { confirm = true }
            .buttonStyle(.borderedProminent).disabled(
              chosen.isEmpty || loading || (!disable && !m.scheduler.enabled))
        }
      }
      if !m.scheduler.enabled {
        HStack {
          Text("연결하려면 자동 조절을 켜세요. 해제는 언제든 할 수 있습니다.")
          Spacer()
          Button("자동 조절 켜기") { m.refresh(enabled: true) }.disabled(m.capture)
        }
      }
    }.padding(24).frame(width: 630).background(Color(nsColor: .windowBackgroundColor)).onAppear {
      reload()
    }
    .alert(disable ? "선택한 프로젝트 보호를 해제할까요?" : "선택한 Git 프로젝트에 보호 설정을 추가할까요?", isPresented: $confirm) {
      Button(m.tr("취소"), role: .cancel) {}
      Button(disable ? "백업 후 해제" : "검토한 파일만 생성") {
        guard disable || m.scheduler.enabled else { return }
        guard !m.capture else { return }
        for target in chosen {
          do {
            results[target] = try target.apply(enable: !disable, allShells: disable || allShells)
          } catch {
            results[target] = String(describing: error)
          }
        }
        chosen.removeAll()
      }
    } message: {
      Text(
        disable
          ? "YEOYU가 생성한 동일한 보호 파일만 같은 폴더에 백업합니다. 다른 설정은 유지합니다."
          : "신뢰하는 프로젝트만 선택하세요. 같은 프로젝트의 다른 세션에도 적용될 수 있습니다. 기존 파일은 유지합니다. 앱 경로가 들어 있는 설정과 백업은 저장소에 올리지 마세요."
      )
    }
  }

  private var sessionList: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("신뢰하는 프로젝트에서 새 Terminal 세션을 엽니다. 기존 세션과 설정 파일은 그대로 둡니다.")
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 12) {
          if loading {
            ProgressView().controlSize(.small)
          } else if targets.isEmpty {
            Text("실행 중인 CLI의 Git 프로젝트가 없습니다. 메인 → 도구 실행에서 폴더를 선택하세요.")
          }
          ForEach(targets, id: \.self) { item in
            HStack {
              VStack(alignment: .leading, spacing: 4) {
                Text(item.tool.title + " · " + ProjectMap.label(item.root.path)).font(.headline)
                Text(item.root.path).font(.callout).lineLimit(2).truncationMode(.middle)
                  .textSelection(.enabled).help(item.root.path)
                if let message = results[item] { Text(message).font(.callout) }
              }
              Spacer()
              Button("자동 대기로 열기") { start(item) }
                .disabled(opening != nil || !m.scheduler.enabled || m.capture)
            }
            Divider()
          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(height: 288)
      Text(
        m.selection.buildsOnly
          ? "지원하는 빌드·테스트만 최대 120초 기다립니다. 조회는 즉시 실행하며 별도 스크립트·절대 경로는 빠질 수 있습니다. 설정 → 도구 연결에서 범위를 바꿀 수 있습니다."
          : "모든 Bash·Zsh 작업이 최대 120초 기다립니다. 하위 에이전트는 모든 프로젝트에서 설정하세요."
      ).font(.callout).fixedSize(horizontal: false, vertical: true)
      Text(ControlStatus(state: m.scheduler).coverage).fontWeight(.medium)
    }
  }

  @MainActor private func start(_ item: ConnectionTarget) {
    guard opening == nil, mode == .session, m.scheduler.enabled, !m.capture else { return }
    let selection = m.selection
    do {
      let launch = try item.session(
        executable: selection.paths[item.tool] ?? item.tool.find(),
        workers: selection.workerDefaults, buildsOnly: selection.buildsOnly)
      opening = item
      try launch.openTerminal { error in
        opening = nil
        if mode == .session {
          results[item] = error ?? "Terminal에 요청했습니다. 실제 연결 여부는 첫 셸 사용 후 표시됩니다."
        }
      }
    } catch {
      opening = nil
      results[item] = String(describing: error)
    }
  }

  @MainActor func pickFolder() {
    let panel = NSOpenPanel()
    panel.canChooseDirectories = true
    panel.canChooseFiles = false
    guard panel.runModal() == .OK, let path = panel.url?.path else { return }
    guard Self.tools.contains(where: { ConnectionTarget($0, project: path) != nil }) else {
      notice = "본인 소유의 Git 루트 폴더를 선택하세요."
      return
    }
    folders.insert(path)
    notice = ""
    reload()
  }
  private static let tools: [AgentTool] = [.codex, .claude, .agy]
  func reload() {
    chosen.removeAll()
    results.removeAll()
    targets = []
    guard mode != .user else {
      loading = false
      return
    }
    loading = true
    let selectedMode = mode
    let snapshot = m.forest
    let extra = folders
    let tools = Self.tools
    DispatchQueue.global(qos: .userInitiated).async {
      let manual = extra.flatMap { path in tools.compactMap { ConnectionTarget($0, project: path) }
      }
      let list = Set(ConnectionTarget.discover(snapshot) + manual).sorted {
        ($0.root.path, $0.tool.rawValue) < ($1.root.path, $1.tool.rawValue)
      }
      DispatchQueue.main.async {
        guard selectedMode == self.mode, folders == extra else { return }
        targets = list
        loading = false
      }
    }
  }
}
