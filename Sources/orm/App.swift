import AppKit
import SwiftUI

final class AppController: NSObject, NSApplicationDelegate {
  static let menuIcon = NSImage(
    systemSymbolName: "chart.bar.fill", accessibilityDescription: "YEOYU")?
    .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 12, weight: .medium))
  @MainActor private let updates = UpdatePanel()
  #if canImport(Sparkle)
    @MainActor private let installer = SignedUpdates()
  #endif
  var monitor: Monitor
  var item: NSStatusItem?
  var automation: NSMenuItem?
  var window: NSWindow!
  var timer: Timer?
  var capture: String?
  var captureTools = false
  var captureOrca = false
  var captureDiagnostics = false
  init(_ b: Broker, capture: String?, useOrca: Bool) {
    monitor = Monitor(b, useOrca: useOrca)
    self.capture = capture
  }
  func applicationDidFinishLaunching(_ notification: Notification) {
    if capture == nil {
      item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      item?.button?.image = Self.menuIcon
      item?.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
      item?.button?.imagePosition = .imageLeading
      let menu = NSMenu()
      monitor.restoreAutomatic()
      let summary = NSMenuItem()
      let view = NSHostingView(rootView: MenuSummary(m: monitor))
      view.frame.size = view.fittingSize
      summary.view = view
      menu.addItem(summary)
      menu.addItem(.separator())
      for (title, action, key) in [
        ("빌드 · 테스트…", #selector(buildProject), "b"),
        ("도구 실행…", #selector(tools), "n"),
        ("실시간 작업 열기", #selector(show), ""), ("배정 분석 열기", #selector(analyze), ""),
        ("디스크 사용량 열기", #selector(storage), ""),
        ("자동 조절 전환", #selector(toggle), ""),
        ("Orca 자동 안내 켜기…", #selector(automaticAdvice), ""),
        ("사용 설명서", #selector(openManual), "?"),
        ("업데이트 확인…", #selector(checkUpdates), ""),
        ("새 버전 알림만 받기", #selector(toggleUpdates(_:)), ""),
        ("YEOYU 종료", #selector(quit), "q"),
      ] {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        entry.target = self
        if action == #selector(automaticAdvice) { automation = entry }

        if action == #selector(toggleUpdates(_:)) { entry.state = updates.enabled ? .on : .off }
      }
      #if canImport(Sparkle)
        let install = NSMenuItem(
          title: "자동 다운로드 및 설치", action: #selector(toggleInstall), keyEquivalent: "")
        install.target = self
        menu.insertItem(install, at: menu.numberOfItems - 1)
        installer.start(item: install)
        updates.suspended = installer.enabled
        menu.item(withTitle: "새 버전 알림만 받기")?.isHidden = installer.enabled
      #endif
      if let check = menu.item(withTitle: "업데이트 확인…") { updates.attach(check) }
      item?.menu = menu
    }
    monitor.capture = capture != nil
    let host = NSHostingView(
      rootView: captureTools
        ? AnyView(
          Guide(m: monitor, page: captureDiagnostics ? 4 : captureOrca ? 3 : -1).background(
            Color(nsColor: .windowBackgroundColor)))
        : AnyView(Dashboard(m: monitor)))
    window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1000, height: 740),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window.title = "YEOYU"
    window.contentView = host
    let screen = NSScreen.main?.visibleFrame.size ?? NSSize(width: 1120, height: 850)
    window.setContentSize(
      NSSize(width: min(1120, screen.width), height: min(812, screen.height - 38)))
    if captureTools {
      window.setContentSize(host.fittingSize)
    } else {
      window.contentMinSize = NSSize(width: 980, height: 690)
    }
    window.isReleasedWhenClosed = false
    window.center()
    monitor.onUpdate = { [weak self] state in
      #if canImport(Sparkle)
        if let self {
          self.installer.sample(
            state,
            interacting: self.window.isKeyWindow || self.monitor.guide
              || self.monitor.storage.progress != nil || NSApp.modalWindow != nil)
        }
      #endif
      guard let self else { return }
      let current = ControlStatus(state: state)
      let auto = self.monitor.guidance.automatic.enabled
      self.automation?.title =
        auto ? "Orca 자동 안내 끄기" : state.enabled ? "Orca 자동 안내 켜기…" : "자동 조절을 먼저 켜세요"
      self.item?.button?.title = " " + current.menuTitle(self.monitor.guidance)
      self.item?.button?.toolTip =
        "YEOYU · " + current.phase + " · " + self.monitor.guidance.overview
      self.item?.button?.setAccessibilityLabel(
        "YEOYU · " + current.menuTitle(self.monitor.guidance))
    }
    if capture == nil { show() } else { monitor.refresh() }
    timer = Timer.scheduledTimer(withTimeInterval: 3.1, repeats: true) { [weak self] _ in
      guard let self else { return }
      self.monitor.refresh(
        visible: self.capture != nil || (self.window.isVisible && !self.window.isMiniaturized))
    }
    timer?.tolerance = 0.25
    if let timer { RunLoop.main.add(timer, forMode: .common) }
    if let path = capture {
      // Capture this view only. Never ask for Screen Recording access.
      DispatchQueue.main.asyncAfter(deadline: .now() + 13) {
        guard self.monitor.failure == nil, self.monitor.trend.count >= 2,
          let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds)
        else { exit(75) }
        host.cacheDisplay(in: host.bounds, to: rep)
        guard let image = rep.representation(using: .png, properties: [:]) else { exit(75) }
        do {
          try image.write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)
          NSApp.terminate(nil)
        } catch { exit(75) }
      }
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if capture == nil { present() }
    return true
  }
  @objc @MainActor func buildProject() { ProjectBuild.choose(selection: monitor.selection) }
  @objc func automaticAdvice() {
    if !monitor.scheduler.enabled {
      present()
      return
    }
    monitor.toggleAutomatic()
    monitor.refresh(visible: window.isVisible)
  }
  @objc func tools() {
    present()
    monitor.guide = true
  }
  @objc func show() {
    monitor.page = .live
    present()
  }
  @objc func analyze() {
    monitor.page = .analysis
    present()
  }
  @objc func storage() {
    monitor.page = .disk
    present()
  }
  private func present() {
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    monitor.refresh()
  }
  @objc @MainActor func checkUpdates() {
    NSApp.activate(ignoringOtherApps: true)
    #if canImport(Sparkle)
      installer.check()
    #else
      updates.check()
    #endif
  }
  #if canImport(Sparkle)
    @objc @MainActor func toggleInstall() {
      NSApp.activate(ignoringOtherApps: true)
      installer.toggle()
      updates.suspended = installer.enabled
      item?.menu?.item(withTitle: "새 버전 알림만 받기")?.isHidden = installer.enabled
    }
  #endif
  @objc @MainActor func toggleUpdates(_ sender: NSMenuItem) {
    NSApp.activate(ignoringOtherApps: true)
    updates.toggle()
    sender.state = updates.enabled ? .on : .off
  }
  @objc func openManual() { Manual.open() }
  @objc func toggle() { monitor.refresh(enabled: !monitor.scheduler.enabled) }
  @objc func quit() { NSApp.terminate(nil) }
}
func launch(
  _ broker: Broker, capture: String?, useOrca: Bool, analysis: Bool = false, tools: Bool = false,
  orcaPane: Bool = false, diagnostics: Bool = false, disk: Bool = false
) throws {
  let app = NSApplication.shared
  var lock: Int32 = -1
  defer { if lock >= 0 { close(lock) } }
  if capture == nil {
    // Never interrupt the previous app. CLI clients may still share its ledger.
    if NSWorkspace.shared.runningApplications.contains(where: {
      $0.processIdentifier != getpid() && $0.bundleIdentifier == "local.orca.resources"
    }) {
      let message = "기존 Orca Resources를 메뉴 막대에서 종료한 뒤 YEOYU를 다시 여세요."
      if CommandLine.arguments.count == 1 {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
      }
      throw Problem(message)
    }
    try broker.turn()
    lock = open(
      broker.directory.appendingPathComponent("dashboard.lock").path,
      O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard lock >= 0, flock(lock, LOCK_EX | LOCK_NB) == 0 else {
      throw Problem("이미 대시보드가 실행 중이거나 잠금을 열 수 없습니다.")
    }
  }
  let controller = AppController(broker, capture: capture, useOrca: useOrca)
  controller.monitor.page = disk ? .disk : analysis ? .analysis : .live
  if disk && capture != nil {
    MainActor.assumeIsolated { controller.monitor.storage.loadExample() }
  }
  controller.captureTools = tools || orcaPane || diagnostics
  controller.captureDiagnostics = diagnostics
  controller.captureOrca = orcaPane
  app.setActivationPolicy(.accessory)
  app.delegate = controller
  withExtendedLifetime(controller) { app.run() }
}

enum Manual {
  static func open() {
    guard let url = Bundle.main.url(forResource: "Yeoyu-Manual", withExtension: "pdf"),
      NSWorkspace.shared.open(url)
    else {
      let error = NSAlert()
      error.messageText = "사용 설명서를 열 수 없습니다."
      error.informativeText = "배포 폴더에서 Yeoyu-Manual.pdf를 열어 주세요."
      error.runModal()
      return
    }
  }
}
