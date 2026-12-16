import SwiftUI
import XCTest

@testable import orm

final class DisplayTests: XCTestCase {
  func testColumnOrderingKeepsMissingDataLastAndSortsAcrossModes() {
    var order = TableOrder(field: ProcessField.memory)
    let first = Group(id: Identity(1, 1), name: "tool 2", count: 1, rss: 200, cpu: 5, managed: true)
    let second = Group(id: Identity(2, 1), name: "tool 10", count: 3, rss: 300, cpu: 1)
    let missing = Group(id: Identity(3, 1), name: "tool 20", count: 3, rss: 100)
    func ids() -> [Int32] { [missing, first, second].sorted(by: order.precedes).map { $0.id.pid } }
    XCTAssertEqual(ids(), [2, 1, 3])
    order.select(.cpu)
    XCTAssertEqual(ids(), [1, 2, 3])
    order.select(.cpu)
    XCTAssertEqual(ids(), [2, 1, 3])
    order.select(.count)
    XCTAssertEqual(ids(), [2, 3, 1])
    order.select(.name, text: true)
    XCTAssertEqual(ids(), [1, 2, 3])
  }

  func testUpdateRequiresUninterruptedIdleTime() {
    var window = InstallWindow()
    XCTAssertFalse(window.ready(jobs: 1, interacting: false, now: 0))
    XCTAssertFalse(window.ready(jobs: 0, interacting: false, now: 5))
    XCTAssertFalse(window.ready(jobs: 0, interacting: true, now: 17))
    XCTAssertFalse(window.ready(jobs: 0, interacting: false, now: 20))
    XCTAssertFalse(window.ready(jobs: 1, interacting: false, now: 29))
    XCTAssertFalse(window.ready(jobs: 0, interacting: false, now: 31))
    XCTAssertTrue(window.ready(jobs: 0, interacting: false, now: 41))
  }

  func testPhysicalFootprintFallbackDoesNotChangeSchedulerRSS() throws {
    let shell = TaskRow(
      key: Identity(21, 1), parent: 1, name: "zsh", ns: 0, rss: 500, footprint: 120)
    let child = TaskRow(key: Identity(22, 2), parent: 21, name: "worker", ns: 0, rss: 45)
    let forest = Forest([shell, child])
    let group = try XCTUnwrap(forest.groups(roots: [:]).first)
    XCTAssertEqual(group.rss, 545)
    XCTAssertEqual(group.displayMemory, 165)
    XCTAssertEqual(group.estimatedCount, 1)
    XCTAssertEqual(forest.tree(group).map(\.memory).reduce(0, +), group.displayMemory)
  }

  func testControlStatusDistinguishesJobsFromSlots() {
    var s = Scheduler()
    s.samples = [Sample()]
    s.capacity = 0
    s.calm = 2
    s.jobs = [
      Lease(
        owner: Identity(1, 1), kind: .batch, limit: 4, priority: 0,
        queued: 0, touched: 0, granted: 4, started: 1)
    ]
    XCTAssertEqual(ControlStatus(state: s).active, 1)
    XCTAssertEqual(s.reserved, 4)
    XCTAssertTrue(ControlStatus(state: s).detail.contains("2/3"))
    s.capacity = 2
    XCTAssertTrue(ControlStatus(state: s).phase.contains("줄이는"))
    s.jobs[0].detached = true
    XCTAssertEqual(ControlStatus(state: s).active, 0)
    s.enabled = false
    XCTAssertTrue(ControlStatus(state: s).phase.contains("꺼짐"))
  }

  @MainActor
  func testVisualFixtures() throws {
    guard let folder = ProcessInfo.processInfo.environment["YEOYU_TEST_SCREENSHOTS"] else {
      throw XCTSkip("Use YEOYU_TEST_SCREENSHOTS to render isolated fixtures.")
    }
    let _ = NSApplication.shared
    let m = Monitor(Broker(), useOrca: false)
    m.capture = true
    let sampler = (0..<55).map { i -> Sample in
      let f = Double(i)
      let pressure = i == 31 || i == 32 ? 4 : i > 46 || i > 25 && i < 36 ? 2 : 1
      return Sample(
        time: f * 3, cpu: 53 + 18 * sin(f / 3) + 6 * cos(f), pressure: pressure,
        spare: 4.8, compressed: 2.7, swap: 1.9, delta: max(0, 8 * sin(f / 4)),
        disk: 87.1, read: abs(92 * sin(f / 5)), write: abs(18 * cos(f / 2)))
    }
    for sample in sampler { m.scheduler.observe(sample, processors: 12) }
    m.trend = m.scheduler.samples
    let point = clock - 16
    let prior = [6.0, 3.0, 0.0].map { Sample(time: point - $0, cpu: 91, spare: 2.6) }
    let later = [9.0, 12.0, 15.0].map { Sample(time: point + $0, cpu: 52, spare: 4.1) }
    m.scheduler.impact = WorkImpact(.parallel, samples: prior, now: point)
    m.scheduler.impact?.update(later)
    m.scheduler.capacity = 3
    m.scheduler.jobs = [
      Lease(
        owner: Identity(0, 0), kind: .batch, limit: 4, priority: 0,
        queued: clock - 7, touched: clock, granted: 2, started: clock - 7, reason: "2개 실행 중"),
      Lease(
        owner: Identity(0, 0), kind: .job, limit: 1, priority: 0,
        queued: clock - 4, touched: clock, granted: 1, started: clock - 4, reason: "1개 실행 중"),
      Lease(
        owner: Identity(0, 0), kind: .io, limit: 1, priority: 0,
        queued: clock - 3, touched: clock, reason: "진행 중인 작업이 끝나면 다음 요청을 검토합니다."),
    ]
    for (i, name) in ["Swift", "Codex", "Claude", "Xcode", "node", "Antigravity", "Safari", "zsh"]
      .enumerated()
    {
      m.groups.append(
        Group(
          id: Identity(pid_t(i), 1), name: name, count: 10 - i,
          rss: 3718 / (Double(i) + 1), cpu: [147, 23, 78, 128, 5, 11, 36, 0][i],
          link: Association(project: "프로젝트 \(i+1)", evidence: "프로젝트 확인"), managed: i == 0 || i == 4,
          development: true))
    }
    func render<V: View>(_ view: V, size: NSSize, name: String, dark: Bool) throws {
      let host = NSHostingView(rootView: view.environment(\.colorScheme, dark ? .dark : .light))
      let window = NSWindow(
        contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered,
        defer: false)
      window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      window.contentView = host
      host.layoutSubtreeIfNeeded()
      // Let SwiftUI finish laying out the tables and button labels offscreen.
      RunLoop.main.run(until: Date().addingTimeInterval(0.15))
      host.layoutSubtreeIfNeeded()
      let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
      host.cacheDisplay(in: host.bounds, to: rep)
      let data = try XCTUnwrap(rep.representation(using: .png, properties: [:]))
      try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }
    m.page = .analysis
    try render(
      Dashboard(m: m), size: NSSize(width: 1120, height: 812), name: "planning", dark: false)
    m.page = .disk
    m.storage.loadExample()
    try render(
      Dashboard(m: m), size: NSSize(width: 1120, height: 812), name: "storage", dark: false)
    m.page = .live
    for dark in [false, true] {
      let suffix = dark ? "-dark" : ""
      try render(
        MenuSummary(m: m), size: NSSize(width: 360, height: 232), name: "menu" + suffix, dark: dark)
      try render(
        Dashboard(m: m), size: NSSize(width: dark ? 980 : 1120, height: dark ? 690 : 812),
        name: "overview" + suffix, dark: dark)
    }
  }
}
