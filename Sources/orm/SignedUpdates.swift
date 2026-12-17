import Foundation

extension Scheduler {
  var pendingForUpdate: Int { jobs.count + guardSlots }
}

struct InstallWindow {
  private(set) var clearSince: Double?
  mutating func ready(jobs: Int, interacting: Bool, now: Double) -> Bool {
    guard jobs == 0 && !interacting else {
      clearSince = nil
      return false
    }
    if clearSince == nil { clearSince = now }
    return now - (clearSince ?? now) >= 10
  }
}

enum UpdateSignal: Equatable {
  case available(String)
  case ready(String, paused: Bool)

  var title: String {
    switch self {
    case .available(let version): return "새 버전 \(version)이 있습니다"
    case .ready(let version, let paused):
      return "업데이트 \(version) 준비 완료" + (paused ? " · 자동 설치 꺼짐" : "")
    }
  }

  func detail(jobs: Int) -> String {
    switch self {
    case .available: return "변경 사항과 설치 방법을 확인하세요."
    case .ready(_, true): return "이미 받은 업데이트는 앱 종료 시 설치될 수 있습니다."
    case .ready where jobs > 0: return "작업과 시작 예약 \(jobs)건이 정리되면 설치를 진행합니다."
    case .ready: return "다른 앱으로 전환하세요. 작업과 창 사용이 10초간 없으면 다시 열립니다."
    }
  }
}

#if canImport(Sparkle)
  import AppKit
  import Sparkle

  // The Sparkle framework is present only in packaged builds. Never start
  // an updater in CLI, capture or unit-test processes.
  @MainActor
  final class SignedUpdates: NSObject, SPUUpdaterDelegate {
    private lazy var controller = SPUStandardUpdaterController(
      startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil)
    private var updater: SPUUpdater { controller.updater }
    private var window = InstallWindow()
    private weak var item: NSMenuItem?
    private var resume: (() -> Void)?
    private var automatic = false
    private var foundVersion: String?
    private var readyVersion: String?
    var signal: UpdateSignal? {
      if let readyVersion { return .ready(readyVersion, paused: automatic && !enabled) }
      return foundVersion.map(UpdateSignal.available)
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
      foundVersion = item.displayVersionString
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater) { foundVersion = nil }
    func updater(_ updater: SPUUpdater, didAbortWithError error: Error) {
      if resume == nil { foundVersion = nil }
    }

    var enabled: Bool {
      updater.automaticallyChecksForUpdates && updater.automaticallyDownloadsUpdates
    }

    func start(item: NSMenuItem) {
      self.item = item
      updater.userAgentString = "YEOYU"
      controller.startUpdater()
      refresh()
    }

    func check() {
      if updater.canCheckForUpdates { controller.checkForUpdates(nil) }
    }

    func toggle() {
      if enabled {
        window = InstallWindow()
        updater.automaticallyDownloadsUpdates = false
        updater.automaticallyChecksForUpdates = false
      } else {
        let alert = NSAlert()
        alert.messageText = "업데이트를 자동으로 설치할까요?"
        alert.informativeText =
          "하루 한 번 공개 버전을 확인하고 서명된 새 앱을 내려받습니다. 연결된 작업이 끝나고 창을 사용하지 않을 때 YEOYU를 다시 엽니다. 이미 준비된 업데이트는 앱 종료 시 설치될 수 있습니다."
        alert.addButton(withTitle: "자동 설치 켜기")
        alert.addButton(withTitle: "취소")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        updater.automaticallyChecksForUpdates = true
        updater.automaticallyDownloadsUpdates = true
      }
      refresh()
    }

    private func refresh() {
      item?.state = enabled ? .on : .off
      item?.title = "자동 다운로드 및 설치"
    }

    // Only advance on a fresh successful broker sample. Running CLI builds
    // retain their leases even when the user explicitly quits the dashboard.
    func sample(_ scheduler: Scheduler, interacting: Bool) {
      guard let install = resume, !automatic || enabled else { return }
      if window.ready(jobs: scheduler.pendingForUpdate, interacting: interacting, now: clock) {
        resume = nil
        readyVersion = nil
        foundVersion = nil
        refresh()
        install()
      }
    }

    func updater(
      _ updater: SPUUpdater, willInstallUpdateOnQuit item: SUAppcastItem,
      immediateInstallationBlock handler: @escaping () -> Void
    ) -> Bool {
      guard enabled else { return false }
      window = InstallWindow()
      resume = handler
      readyVersion = item.displayVersionString
      automatic = true
      refresh()
      return true
    }

    func updater(
      _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
      untilInvokingBlock handler: @escaping () -> Void
    ) -> Bool {
      window = InstallWindow()
      resume = handler
      readyVersion = item.displayVersionString
      automatic = false
      refresh()
      return true
    }
  }
#endif
