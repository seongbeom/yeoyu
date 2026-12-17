// Standalone fixture, never included in the application.
import AppKit

let clockStart = Date()
var clock: Double { Date().timeIntervalSince(clockStart) }
struct Scheduler {
  let jobs: [Int]
  let guardSlots: Int
}

@main
@MainActor final class UpdateHost: NSObject, NSApplicationDelegate {
  let updates = SignedUpdates()
  let entry = NSMenuItem()
  static func main() {
    let app = NSApplication.shared
    let host = UpdateHost()
    app.delegate = host
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(host) { app.run() }
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    let info = Bundle.main.infoDictionary ?? [:]
    let directory = Bundle.main.bundleURL.deletingLastPathComponent()
    guard info["CFBundleVersion"] as? String == "1" else {
      try? Data("ok".utf8).write(to: directory.appendingPathComponent("reopened"))
      NSApp.terminate(nil)
      return
    }
    updates.start(item: entry)
    Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
      Task { @MainActor in
        self.updates.sample(
          Scheduler(jobs: clock < 3 ? [1] : [], guardSlots: clock < 6 ? 1 : 0), interacting: false)
        if clock > 60 { NSApp.terminate(nil) }
      }
    }
  }
}
