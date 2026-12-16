import Foundation

func agyHooks() -> [String: Any] {
  [
    "yeoyu": [
      "SessionStart": [["type": "command", "command": quote(binaryPath) + " hook agy-start"]]
    ]
  ]
}

// Only after an explicit CLI command or confirmation in the project picker.
// Share the same ownership, global scope and overwrite protections.
func projectHooks(
  _ tool: AgentTool, enable: Bool,
  at root: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
) throws -> String {
  guard let folder = tool.hookFolder else { throw Problem("프로젝트 훅을 지원하지 않습니다.") }
  let project = root.resolvingSymlinksInPath().standardizedFileURL
  // A dotfiles repository at HOME must never install a global hook.
  let homes = [FileManager.default.homeDirectoryForCurrentUser, Broker.home]
  guard !homes.contains(where: { $0.resolvingSymlinksInPath().path == project.path }) else {
    throw Problem("홈 디렉터리에는 프로젝트 훅을 설치하거나 해제할 수 없습니다.")
  }
  guard FileManager.default.fileExists(atPath: project.appendingPathComponent(".git").path) else {
    throw Problem("프로젝트 Git 루트에서 실행하세요.")
  }
  let dir = project.appendingPathComponent(folder, isDirectory: true)
  if tool == .codex, let home = getenv("CODEX_HOME"), let value = String(validatingUTF8: home),
    !value.isEmpty,
    URL(fileURLWithPath: value).resolvingSymlinksInPath().path == dir.resolvingSymlinksInPath().path
  {
    throw Problem("Codex 전역 설정 위치에는 프로젝트 훅을 만들거나 해제할 수 없습니다.")
  }
  if enable && mkdir(dir.path, 0o700) != 0 && errno != EEXIST { throw Problem("프로젝트 설정 폴더 생성 실패") }
  let fd = open(dir.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
  guard fd >= 0 else { throw Problem("실제 \(folder) 폴더를 확인하세요.") }
  defer { close(fd) }
  var info = stat()
  guard fstat(fd, &info) == 0, info.st_uid == getuid() else { throw Problem("현재 사용자 소유 폴더가 아닙니다.") }
  let name = "hooks.json"
  let bytes = try JSONSerialization.data(
    withJSONObject: tool == .agy ? agyHooks() : settings(codex: true),
    options: [.sortedKeys, .withoutEscapingSlashes, .prettyPrinted])
  if enable {
    let file = openat(fd, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
    guard file >= 0 else { throw Problem("설정 파일을 만들 수 없습니다. 기존 파일이 있으면 그대로 둡니다.") }
    let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
    try handle.write(contentsOf: bytes)
    try handle.close()
    return "\(folder)/hooks.json 생성 완료. \(tool.title)에서 검토 후 새 세션을 시작하세요."
  } else {
    let file = openat(fd, name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK)
    guard file >= 0 else { throw Problem("연결된 설정 파일이 없습니다.") }
    let handle = FileHandle(fileDescriptor: file, closeOnDealloc: true)
    guard fstat(file, &info) == 0, info.st_uid == getuid(), info.st_mode & S_IFMT == S_IFREG,
      info.st_size == bytes.count, try handle.readToEnd() == bytes
    else {
      throw Problem("이 앱이 생성한 원본과 달라 변경하지 않았습니다.")
    }
    let backup = "orm-disabled-" + UUID().uuidString + ".json"
    var current = stat()
    guard fstatat(fd, name, &current, AT_SYMLINK_NOFOLLOW) == 0, current.st_ino == info.st_ino,
      renameatx_np(fd, name, fd, backup, UInt32(RENAME_EXCL)) == 0
    else { throw Problem("설정 보관 실패") }
    return "프로젝트 훅 해제 · " + folder + "/" + backup + "에 보관"
  }
}
