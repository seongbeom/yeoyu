import AppKit

// Detection checks file presence only. A project cannot supply shell text,
// a display label or a default command through its manifest.
enum ProjectBuild: String, CaseIterable {
  case swiftBuild = "swift build"
  case swiftTest = "swift test"
  case cargoBuild = "cargo build"
  case cargoCheck = "cargo check"
  case cargoTest = "cargo test"
  case npmBuild = "npm run build"
  case npmTest = "npm test"
  case pnpmBuild = "pnpm run build"
  case pnpmTest = "pnpm test"

  var marker: String {
    switch self {
    case .swiftBuild, .swiftTest: return "Package.swift"
    case .cargoBuild, .cargoCheck, .cargoTest: return "Cargo.toml"
    default: return "package.json"
    }
  }
  var arguments: [String] { rawValue.split(separator: " ").map(String.init) }
  static func choices(at folder: URL) -> [Self] {
    allCases.filter { item in
      let url = folder.appendingPathComponent(item.marker)
      return (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    }
  }
  func prepare(
    in folder: URL, binary: String = binaryPath,
    temporary: URL = FileManager.default.temporaryDirectory
  ) throws -> URL {
    guard Self.choices(at: folder).contains(self) else { throw Problem("프로젝트 폴더를 다시 확인하세요.") }
    return try TerminalScript.prepare(
      project: folder, arguments: [binary, "build", "--"] + arguments, temporary: temporary)
  }

  @MainActor static func choose(selection: LaunchSelection) {
    NSApp.activate(ignoringOtherApps: true)
    let picker = NSOpenPanel()
    picker.canChooseFiles = false
    picker.canChooseDirectories = true
    picker.allowsMultipleSelection = false
    picker.directoryURL = selection.project
    picker.message = "Package.swift, Cargo.toml 또는 package.json이 있는 프로젝트를 선택하세요."
    picker.prompt = "작업 선택"
    guard picker.runModal() == .OK, let folder = picker.url else { return }
    let recipes = choices(at: folder)
    guard !recipes.isEmpty else {
      showError("이 폴더에 Package.swift, Cargo.toml 또는 package.json이 없습니다.")
      return
    }
    let alert = NSAlert()
    alert.messageText = "빌드 또는 테스트 실행"
    alert.informativeText =
      folder.path
      + "\n\nSwift·Cargo는 시작 시점과 병렬도를, npm·pnpm은 시작 시점을 조절합니다. 도구와 스크립트가 설치된 신뢰하는 프로젝트에서만 실행하세요. 결과는 Terminal에서 확인할 수 있습니다."
    let actions = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 300, height: 28))
    actions.addItems(withTitles: recipes.map(\.rawValue))
    alert.accessoryView = actions
    alert.addButton(withTitle: "Terminal에서 실행")
    alert.addButton(withTitle: "취소")
    guard alert.runModal() == .alertFirstButtonReturn,
      recipes.indices.contains(actions.indexOfSelectedItem)
    else { return }
    do {
      let script = try recipes[actions.indexOfSelectedItem].prepare(in: folder)
      TerminalScript.open(script) { if let error = $0 { showError(error) } }
    } catch { showError(String(describing: error)) }
  }
  @MainActor private static func showError(_ message: String) {
    let alert = NSAlert()
    alert.messageText = message
    alert.runModal()
  }
}
