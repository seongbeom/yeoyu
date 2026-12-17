import AppKit

struct ReleaseNotice: Decodable {
  let version: String
  let notes: [String]

  static func components(_ text: String) throws -> [Int] {
    let pieces = text.split(separator: ".", omittingEmptySubsequences: false)
    guard pieces.count == 3 else { throw Problem("버전 형식을 확인할 수 없습니다.") }
    return try pieces.map {
      guard $0.count <= 8, let value = Int($0), value >= 0, String(value) == $0 else {
        throw Problem("버전 형식을 확인할 수 없습니다.")
      }
      return value
    }
  }

  func compare(to installed: String) throws -> ComparisonResult {
    let current = try Self.components(installed)
    let latest = try Self.components(version)
    if latest == current { return .orderedSame }
    return current.lexicographicallyPrecedes(latest) ? .orderedDescending : .orderedAscending
  }

  static func parse(_ data: Data) throws -> Self {
    let notice = try JSONDecoder().decode(Self.self, from: data)
    _ = try components(notice.version)
    guard data.count <= 4096, (1...4).contains(notice.notes.count),
      notice.notes.allSatisfy({
        (1...120).contains($0.count) && $0.rangeOfCharacter(from: .controlCharacters) == nil
      })
    else { throw Problem("업데이트 설명을 읽을 수 없습니다.") }
    return notice
  }
}

// Only fetch a small public announcement. No machine identifier, version,
// telemetry, cookies, release-supplied links, downloaded code or installer.
final class ReleaseLookup: NSObject, URLSessionTaskDelegate {
  static let endpoint = URL(string: "https://seongbeom.github.io/yeoyu/update.json")!
  static let installation = URL(string: "https://github.com/seongbeom/yeoyu#readme")!

  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse,
    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
  ) {
    completionHandler(nil)
  }

  func latest() async throws -> ReleaseNotice {
    let config = URLSessionConfiguration.ephemeral
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.urlCache = nil
    config.timeoutIntervalForResource = 10
    let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: Self.endpoint)
    request.setValue("YEOYU", forHTTPHeaderField: "User-Agent")
    let (bytes, response) = try await session.bytes(for: request)
    guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == Self.endpoint,
      response.expectedContentLength <= 4096
    else { throw URLError(.badServerResponse) }
    var data = Data()
    for try await byte in bytes {
      guard data.count < 4096 else { throw URLError(.dataLengthExceedsMaximum) }
      data.append(byte)
    }
    return try ReleaseNotice.parse(data)
  }
}

struct UpdateSchedule {
  let defaults: UserDefaults
  var enabled: Bool {
    get { defaults.bool(forKey: "updates.daily") }
    nonmutating set { defaults.set(newValue, forKey: "updates.daily") }
  }
  func takeDueCheck(at now: Date) -> Bool {
    guard enabled else { return false }
    if let last = defaults.object(forKey: "updates.lastAttempt") as? Date,
      (0..<86400).contains(now.timeIntervalSince(last))
    {
      return false
    }
    defaults.set(now, forKey: "updates.lastAttempt")
    return true
  }
}

@MainActor
final class UpdatePanel {
  var suspended = false {
    didSet {
      if suspended {
        background?.cancel()
        resetNotice()
      }
    }
  }
  private(set) var signal: UpdateSignal?
  private func resetNotice() {
    signal = nil
    entry?.title = "업데이트 확인…"
  }
  private var pending = false

  private let schedule = UpdateSchedule(defaults: .standard)
  private var background: Task<Void, Never>?
  private weak var entry: NSMenuItem?
  private var timer: Timer?
  var enabled: Bool { schedule.enabled }

  func attach(_ item: NSMenuItem) {
    entry = item
    scheduleCheck()
    timer = Timer.scheduledTimer(withTimeInterval: 1800, repeats: true) { [weak self] _ in
      Task { @MainActor in self?.scheduleCheck() }
    }
    timer?.tolerance = 60
  }

  func toggle() {
    if !enabled {
      let alert = NSAlert()
      alert.messageText = "새 버전을 하루 한 번 확인할까요?"
      alert.informativeText =
        "앱 실행 중 GitHub Pages에서 버전 정보만 조회하고 새 버전이 있으면 메인 화면과 메뉴 막대에 표시합니다. 자동 설치는 하지 않습니다. 같은 메뉴에서 언제든 끌 수 있습니다."
      alert.addButton(withTitle: "자동 확인 켜기")
      alert.addButton(withTitle: "취소")
      guard alert.runModal() == .alertFirstButtonReturn else { return }
    }
    schedule.enabled.toggle()
    if enabled {
      scheduleCheck()
    } else {
      background?.cancel()
      resetNotice()
    }
  }

  private func scheduleCheck() {
    guard !suspended, !pending, background == nil,
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
        as? String,
      schedule.takeDueCheck(at: Date())
    else { return }
    background = Task {
      defer { background = nil }
      guard let notice = try? await ReleaseLookup().latest(), !Task.isCancelled, enabled, !suspended
      else { return }
      guard (try? notice.compare(to: version)) == .orderedDescending else {
        resetNotice()
        return
      }
      signal = .available(notice.version)
      entry?.title = "새 버전 \(notice.version) 확인…"
    }
  }

  func check() {
    guard !pending,
      let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
        as? String
    else { return }
    let alert = NSAlert()
    alert.messageText = "YEOYU \(version) · 업데이트 확인"
    alert.informativeText =
      "GitHub Pages에서 공개 버전 정보를 한 번 조회합니다. 작업이나 Mac 사용량을 보내지 않습니다. 설치는 직접 진행하세요."
    alert.addButton(withTitle: "확인")
    alert.addButton(withTitle: "취소")
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    pending = true
    Task {
      defer { pending = false }
      let result = NSAlert()
      do {
        let notice = try await ReleaseLookup().latest()
        let comparison = try notice.compare(to: version)
        if comparison == .orderedDescending {
          signal = .available(notice.version)
        } else {
          resetNotice()
        }
        switch comparison {
        case .orderedDescending: result.messageText = "새 버전 YEOYU \(notice.version)이 있습니다"
        case .orderedSame: result.messageText = "YEOYU \(version)이 최신 버전입니다"
        case .orderedAscending: result.messageText = "현재 앱이 공개 버전보다 최신입니다"
        }
        result.informativeText =
          "현재 \(version) · 공개 \(notice.version)\n\n"
          + notice.notes.map { "• " + $0 }.joined(separator: "\n")
          + "\n\n새 버전으로 바꿀 때는 작업을 마치고 앱을 종료한 뒤 처음 설치한 경로의 업데이트 안내를 따르세요."
      } catch {
        result.messageText = "공개 버전을 확인하지 못했습니다"
        result.informativeText = "현재 버전은 \(version)입니다. 네트워크 연결을 확인하거나 GitHub에서 직접 확인하세요."
      }
      result.addButton(withTitle: "닫기")
      result.addButton(withTitle: "GitHub 설치 안내")
      NSApp.activate(ignoringOtherApps: true)
      if result.runModal() == .alertSecondButtonReturn {
        NSWorkspace.shared.open(ReleaseLookup.installation)
      }
    }
  }
}
