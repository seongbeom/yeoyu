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
  private let quickMenu = NSMenu()
  private var menuLabels = [(NSMenuItem, String)]()
  private func translateMenu() {
    for (item, original) in menuLabels { item.title = monitor.tr(original) }
  }

  var automation: NSMenuItem?
  var connectionItem: NSMenuItem?
  var priorityItem: NSMenuItem?
  var cancelCleanup: NSMenuItem?
  var pauseCleanup: NSMenuItem?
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
      monitor.loadLanguage()
      item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      item?.button?.image = Self.menuIcon
      item?.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
      item?.button?.imagePosition = .imageLeading
      let menu = quickMenu
      if let button = item?.button { bindStatusButton(button) }
      monitor.openQuickMenu = { [weak self] button in
        self?.openMenu(at: button)
      }
      monitor.restoreAutomatic()
      let summary = NSMenuItem()
      let view = NSHostingView(rootView: MenuSummary(m: monitor))
      view.frame.size = view.fittingSize
      summary.view = view
      menu.addItem(summary)
      menu.addItem(.separator())
      for (title, action, key) in [
        ("YEOYU 메인 화면 열기", #selector(show), "1"),
        ("AI 도구 연결…", #selector(connectTools), ""),
        ("설정…", #selector(settings), ","),
        ("빌드 · 테스트…", #selector(buildProject), "b"),
        ("도구 실행…", #selector(tools), "n"),
        ("에이전트 보기", #selector(agents), "a"),
        ("일일 리포트", #selector(dailyReport), ""),
        ("배정 분석 열기", #selector(analyze), ""),
        ("디스크 사용량 열기", #selector(storage), ""),
        ("AI 작업 우선순위 자동 조절", #selector(toggleRelief(_:)), ""),
        ("자동 조절 전환", #selector(toggle), ""),
        ("Orca 자동 안내 켜기…", #selector(automaticAdvice), ""),
        ("유휴 작업 종료 예약 취소", #selector(cancelIdle), ""),
        ("유휴 작업 자동 종료 일시 정지", #selector(pauseIdle), ""),
        ("사용 설명서", #selector(openManual(_:)), ""),
        ("업데이트 확인…", #selector(checkUpdates), ""),
        ("새 버전 알림만 받기", #selector(toggleUpdates(_:)), ""),
        ("YEOYU 종료", #selector(quit), "q"),
      ] {
        let entry = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        menuLabels.append((entry, title))
        entry.target = self
        if action == #selector(openManual(_:)) {
          let languages = NSMenu()
          for edition in Manual.allCases {
            let item = languages.addItem(
              withTitle: edition.rawValue, action: action,
              keyEquivalent: edition == .ko ? "?" : "")
            item.target = self
            item.representedObject = edition.rawValue
          }
          entry.submenu = languages
        }
        if action == #selector(connectTools) { connectionItem = entry }
        if action == #selector(toggleRelief(_:)) {
          priorityItem = entry
          entry.state = monitor.reliefEnabled ? .on : .off
        }
        if action == #selector(cancelIdle) {
          cancelCleanup = entry
          entry.isHidden = true
        }
        if action == #selector(pauseIdle) { pauseCleanup = entry }
        if action == #selector(automaticAdvice) { automation = entry }

        if action == #selector(toggleUpdates(_:)) { entry.state = updates.enabled ? .on : .off }
      }
      #if canImport(Sparkle)
        let install = NSMenuItem(
          title: "자동 다운로드 및 설치", action: #selector(toggleInstall), keyEquivalent: "")
        menuLabels.append((install, install.title))
        install.target = self
        menu.insertItem(install, at: menu.numberOfItems - 1)
        installer.start(item: install)
        monitor.installUpdates = installer.enabled
        monitor.toggleInstaller = { [weak self] in self?.toggleInstall() }
        updates.suspended = installer.enabled
        menu.item(withTitle: "새 버전 알림만 받기")?.isHidden = installer.enabled
      #endif
      monitor.checkVersion = { [weak self] in self?.checkUpdates() }
      monitor.notifyUpdates = updates.enabled
      if let entry = menu.item(withTitle: "새 버전 알림만 받기") {
        monitor.toggleNotifier = { [weak self, weak entry] in
          if let entry { self?.toggleUpdates(entry) }
        }
      }
      monitor.languageChanged = { [weak self] in self?.translateMenu() }
      translateMenu()
      if let check = menu.item(withTitle: monitor.tr("업데이트 확인…")) { updates.attach(check) }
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
            interacting: self.window.isKeyWindow || self.monitor.guide || self.monitor.connections
              || self.monitor.settings != nil || self.monitor.storage.progress != nil
              || NSApp.modalWindow != nil)
        }
      #endif
      guard let self else { return }
      #if canImport(Sparkle)
        let signal = self.installer.signal ?? self.updates.signal
      #else
        let signal = self.updates.signal
      #endif
      if self.monitor.updateSignal != signal { self.monitor.updateSignal = signal }
      let current = ControlStatus(state: state, relief: self.monitor.reliefStats)
      let auto = self.monitor.guidance.automatic.enabled
      self.automation?.title =
        self.monitor.tr(auto ? "Orca 자동 안내 끄기" : state.enabled ? "Orca 자동 안내 켜기…" : "자동 조절을 먼저 켜세요")
      self.priorityItem?.state = self.monitor.reliefEnabled ? .on : .off
      let watch = self.monitor.watch
      let cleanup = self.monitor.care.cleanup
      self.cancelCleanup?.isHidden = cleanup.armed.isEmpty
      self.pauseCleanup?.title = self.monitor.tr(
        self.monitor.care.paused ? "유휴 작업 자동 종료 재개" : "유휴 작업 자동 종료 일시 정지")
      self.pauseCleanup?.isHidden = cleanup.armed.isEmpty && !self.monitor.care.paused
      let timer = cleanup.soonest.map { self.monitor.tr("종료") + " \($0)s" }
      let review = self.monitor.connectionReview
      self.connectionItem?.title =
        review.pending.isEmpty
        ? self.monitor.tr("AI 도구 연결…") : self.monitor.tr("AI 도구 연결") + " · \(review.pending.count)…"
      let badge = signal == nil ? "" : " ↑"
      self.item?.button?.title =
        badge + " " + (timer ?? current.menuTitle(self.monitor.guidance, ui: self.monitor.ui))
        + (watch.warnings > 0
          ? " · !\(watch.warnings)"
          : watch.leftovers > 0 ? " · " + self.monitor.tr("잔류") + " \(watch.leftovers)" : "")

      self.item?.button?.toolTip =
        "YEOYU · " + self.monitor.tr("클릭하면 메인 화면 열기 · 우클릭하면 메뉴 열기") + "\n"
        + self.monitor.ui.phase(current)
        + (review.pending.isEmpty ? "" : "\n" + review.title)
        + (signal.map { "\n" + $0.title } ?? "")
      self.item?.button?.setAccessibilityLabel(
        "YEOYU · " + current.menuTitle(self.monitor.guidance, ui: self.monitor.ui)
          + (signal.map { " · " + $0.title } ?? ""))
    }
    if capture == nil {
      show()
      let key = "UserGuardIntroductionV1"
      if !UserDefaults.standard.bool(forKey: key)
        || monitor.connectionReview.statuses.values.contains("repair")
      {
        UserDefaults.standard.set(true, forKey: key)
        monitor.connections = true
      }
    } else {
      monitor.refresh()
    }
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
  // Assigning NSStatusItem.menu would intercept the primary click.
  func bindStatusButton(_ button: NSButton) {
    button.target = self
    button.action = #selector(statusClick(_:))
    button.sendAction(on: [.leftMouseUp, .rightMouseUp])
    button.setAccessibilityHelp("메인 화면 열기. 보조 클릭으로 빠른 메뉴 열기.")
    button.toolTip = "YEOYU · 클릭하면 메인 화면 열기 · 우클릭하면 메뉴 열기"
  }
  static func wantsMenu(_ kind: NSEvent.EventType?, flags: NSEvent.ModifierFlags) -> Bool {
    kind == .rightMouseUp || (kind == .leftMouseUp && flags.contains(.control))
  }
  @objc private func statusClick(_ sender: NSButton) {
    let event = NSApp.currentEvent
    if Self.wantsMenu(event?.type, flags: event?.modifierFlags ?? []) {
      openMenu(at: sender)
    } else {
      show()
    }
  }
  private func openMenu(at button: NSView) {
    let y = button.isFlipped ? button.bounds.maxY : button.bounds.minY
    quickMenu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: y), in: button)
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    if capture == nil { show() }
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
  @objc func connectTools() {
    present()
    monitor.showConnections()
  }
  @objc func settings() {
    present()
    monitor.showSettings()
  }
  @objc func tools() {
    monitor.settings = nil
    present()
    monitor.guide = true
  }
  @objc func show() {
    monitor.afterSettings = nil
    monitor.settings = nil
    monitor.guide = false
    monitor.page = .live
    present()
  }
  @objc func agents() {
    monitor.settings = nil
    monitor.guide = false
    monitor.page = .agents
    present()
  }
  @objc func dailyReport() {
    monitor.settings = nil
    monitor.guide = false
    monitor.page = .report
    present()
  }
  @objc func analyze() {
    monitor.settings = nil
    monitor.guide = false
    monitor.page = .analysis
    present()
  }
  @objc func storage() {
    monitor.settings = nil
    monitor.guide = false
    monitor.page = .disk
    present()
  }
  private func present() {
    if !monitor.capture { monitor.connectionReview = ConnectionReview.current() }
    NSApp.activate(ignoringOtherApps: true)
    if window.isMiniaturized { window.deminiaturize(nil) }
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
      monitor.installUpdates = installer.enabled
      updates.suspended = installer.enabled
      quickMenu.item(withTitle: "새 버전 알림만 받기")?.isHidden = installer.enabled
    }
  #endif
  @objc @MainActor func toggleUpdates(_ sender: NSMenuItem) {
    NSApp.activate(ignoringOtherApps: true)
    updates.toggle()
    monitor.notifyUpdates = updates.enabled
    sender.state = updates.enabled ? .on : .off
  }
  @objc func openManual(_ sender: NSMenuItem) {
    if let name = sender.representedObject as? String { Manual(rawValue: name)?.open() }
  }
  func applicationWillTerminate(_ notification: Notification) {
    timer?.invalidate()
    monitor.shutdown()
  }
  @objc func toggleRelief(_ sender: NSMenuItem) {
    monitor.setPriority(!monitor.reliefEnabled)
    sender.state = monitor.reliefEnabled ? .on : .off
  }
  @objc func toggle() { monitor.refresh(enabled: !monitor.scheduler.enabled) }
  @objc @MainActor func cancelIdle() {
    monitor.care.cancelAll()
    monitor.refresh(visible: window.isVisible)
  }
  @objc @MainActor func pauseIdle() {
    monitor.care.setPaused(!monitor.care.paused)
    monitor.refresh(visible: window.isVisible)
  }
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

enum Manual: String, CaseIterable {
  case ko = "한국어"
  case en = "English"
  case ja = "日本語"
  case zh = "简体中文"

  var filename: String {
    switch self {
    case .ko: return "Yeoyu-Manual"
    case .en: return "Yeoyu-Manual-en"
    case .ja: return "Yeoyu-Manual-ja"
    case .zh: return "Yeoyu-Manual-zh-CN"
    }
  }

  static var picker: some View { picker(for: .ko) }
  static func picker(for ui: InterfaceLanguage) -> some View {
    Menu(ui.text("사용 설명서")) {
      ForEach(allCases, id: \.self) { edition in
        Button(edition.rawValue) { edition.open() }
      }
    }.fixedSize()
  }

  func open() {
    guard let url = Bundle.main.url(forResource: filename, withExtension: "pdf"),
      NSWorkspace.shared.open(url)
    else {
      let error = NSAlert()
      error.messageText = "사용 설명서를 열 수 없습니다."
      error.informativeText = "배포 폴더에서 \(filename).pdf를 열어 주세요."
      error.runModal()
      return
    }
  }
}
