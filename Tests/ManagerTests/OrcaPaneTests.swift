import XCTest

@testable import orm

final class OrcaPaneTests: XCTestCase {
  func testRefreshAndDisable() {
    var link = OrcaLink(enabled: true)
    XCTAssertTrue(link.shouldLookup(now: 0))
    let token = link.begin()
    XCTAssertFalse(link.shouldLookup(now: 100))
    link.receive(OrcaAdapter(), token: token, now: 100)
    XCTAssertFalse(link.shouldLookup(now: 189))
    XCTAssertTrue(link.shouldLookup(now: 190))
    let stale = link.begin()
    link = OrcaLink(enabled: false)
    link.receive(OrcaAdapter(), token: stale, now: 191)
    XCTAssertNil(link.catalog)
    XCTAssertFalse(link.shouldLookup(now: 999))
    link = OrcaLink(enabled: true)
    let current = link.begin()
    link.receive(OrcaAdapter(), token: stale, now: 192)
    XCTAssertEqual(link.pending, current)
    XCTAssertNil(link.catalog)
  }

  func testOnlyStaticOutboundGuidance() {
    for advice in AgentAdvice.allCases {
      XCTAssertFalse(advice.message.contains(binaryPath))
      for term in ["yeoyu", " --", "hook", "PATH", "/"] {
        XCTAssertFalse(advice.message.contains(term))
      }
    }
  }

  private func place(_ kind: String = "chat", pane: String = "pane") -> AgentPlace {
    AgentPlace(
      kind: kind, agent: "codex", paneKey: pane, worktreeId: "local::/fixture",
      orcaSessionId: "55555555-5555-4444-9999-111111111111")
  }

  func testOnlyTheChosenLocalChat() throws {
    XCTAssertNil(ChatTarget(place("terminal")))
    let target = try XCTUnwrap(ChatTarget(place()))
    for mismatch in [[], [place("terminal")], [place(), place()], [place(pane: "other")]] {
      XCTAssertThrowsError(try target.arguments(.pause, after: mismatch))
    }
    XCTAssertEqual(
      try target.arguments(.reduce, after: [place()]),
      [
        "agent", "send", "orca_session_id:" + target.id.uuidString.lowercased(),
        AgentAdvice.reduce.message, "--now",
      ])
  }

  func testSinglePressureCycleHysteresisAndExpiry() throws {
    var s = Scheduler()
    let target = try XCTUnwrap(ChatTarget(place()))
    var cycle = GuidanceCycle(target: target, armed: 1)
    for t in 1...2 {
      s.observe(Sample(time: Double(t), cpu: 95, pressure: 2), processors: 8)
      XCTAssertEqual(cycle.next(s, now: Double(t)), t == 1 ? nil : .pause)
    }
    cycle.pausedAt = 2
    XCTAssertNil(cycle.next(s, now: 3))
    for t in 18...20 {
      s.observe(Sample(time: Double(t), cpu: 30, pressure: 1), processors: 8)
      XCTAssertEqual(cycle.next(s, now: Double(t)), t == 20 ? .recover : nil)
    }
    XCTAssertNil(cycle.next(s, now: 32))
    XCTAssertTrue(cycle.expired(302))
    s.enabled = false
    XCTAssertNil(cycle.next(s, now: 21))
    var g = Guidance()
    XCTAssertTrue(g.cycles.isEmpty)
    g.cycles[target.id] = cycle
    let old = g.revision
    g.stop()
    XCTAssertTrue(g.cycles.isEmpty)
    XCTAssertNotEqual(g.revision, old)
  }

  func testOnlyUniqueWorkingChatsAndLimit() throws {
    let work = [BusyTool(directory: "/fixture", cpu: 110)]
    var place = place()
    place.state = "working"
    let target = try XCTUnwrap(ChatTarget(place))
    XCTAssertEqual(AutomaticAdvice.candidates([place], work: work), [target])
    XCTAssertTrue(AutomaticAdvice.candidates([place, place], work: work).isEmpty)
    var terminal = self.place("terminal")
    terminal.state = "working"
    XCTAssertTrue(AutomaticAdvice.candidates([terminal], work: work).isEmpty)
    for status in [nil, "waiting", "blocked", "done", "unknown"] {
      place.state = status
      XCTAssertTrue(AutomaticAdvice.candidates([place], work: work).isEmpty)
      XCTAssertThrowsError(try target.arguments(.recover, after: [place], workingOnly: true))
    }
    let many = (0..<9).map { index in
      AgentPlace(
        kind: "chat", agent: "test", paneKey: "p\(index)", worktreeId: "local::/fixture\(index)",
        orcaSessionId: UUID().uuidString, state: "working")
    }
    let loads = (0..<9).map { BusyTool(directory: "/fixture\($0)/src", cpu: Double($0 + 100)) }
    let targets = AutomaticAdvice.candidates(many, work: loads)
    XCTAssertEqual(targets.count, 3)
    XCTAssertEqual(targets.first?.id, many.last?.uuid)
    XCTAssertTrue(AutomaticAdvice.candidates(many, work: work).isEmpty)
  }

  func testBackoffAndStaleLoad() {
    var auto = AutomaticAdvice()
    var s = Scheduler()
    for t in 1...2 { s.observe(Sample(time: Double(t), cpu: 99, pressure: 4), processors: 4) }
    XCTAssertFalse(auto.shouldLookup(s, now: 2, wall: 1000))
    auto.enabled = true
    XCTAssertTrue(auto.shouldLookup(s, now: 2, wall: 1000))
    XCTAssertFalse(auto.shouldLookup(s, now: 15, wall: 1000))
    auto.lastAttempt = 1000
    XCTAssertFalse(auto.shouldLookup(s, now: 2, wall: 1599))
    auto.handled = true
    XCTAssertFalse(auto.shouldLookup(s, now: 2, wall: 1800))
    s.calm = 3
    s.streak = 0
    XCTAssertFalse(auto.shouldLookup(s, now: 2, wall: 1800))
    XCTAssertFalse(auto.handled)
  }

  @MainActor
  func testAutomaticCycleWithFakeService() async throws {
    var agent = place()
    agent.state = "working"
    let monitor = Monitor(Broker(directory: FileManager.default.temporaryDirectory), useOrca: false)
    monitor.guidance.automatic.enabled = true
    monitor.busyTools = [BusyTool(directory: "/fixture/src", cpu: 100)]
    let pause = expectation(description: "pause")
    let recover = expectation(description: "resume")
    monitor.adviceService = AdviceService(
      running: { true }, read: { [agent] },
      deliver: { args in
        if args[3] == AgentAdvice.pause.message {
          pause.fulfill()
        } else if args[3] == AgentAdvice.recover.message {
          recover.fulfill()
        } else {
          XCTFail("unexpected guidance")
        }
        return true
      })
    var s = Scheduler()
    for t in [4.0, 1.0] { s.observe(Sample(time: clock - t, cpu: 99, pressure: 4), processors: 4) }
    monitor.scheduler = s
    monitor.assess(s, now: clock)
    await fulfillment(of: [pause], timeout: 5)
    for _ in 0..<100 where monitor.guidance.busy != nil {
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTAssertEqual(monitor.guidance.pauses, 1)
    monitor.guidance.cycles[try XCTUnwrap(agent.uuid)]?.pausedAt = clock - 20
    s.samples = [Sample(time: clock, cpu: 35, pressure: 1)]
    s.calm = 3
    s.streak = 0
    s.capacity = 2
    monitor.scheduler = s
    monitor.assess(s, now: clock)
    await fulfillment(of: [recover], timeout: 5)
    for _ in 0..<100 where monitor.guidance.busy != nil {
      try await Task.sleep(nanoseconds: 10_000_000)
    }
    XCTAssertEqual(monitor.guidance.resumes, 1)
    XCTAssertTrue(monitor.guidance.cycles.isEmpty)
    s.enabled = false
    monitor.assess(s, now: clock)
    XCTAssertFalse(monitor.guidance.automatic.enabled)
  }

  func testMenuReflectsActualWaiting() {
    var s = Scheduler()
    let g = Guidance()
    XCTAssertEqual(ControlStatus(state: s).menuTitle(g), "관찰")
    s.jobs = [
      Lease(owner: Identity(1, 1), kind: .job, limit: 1, priority: 0, queued: 1, touched: 1)
    ]
    s.capacity = 0
    s.allocate(now: 2)
    XCTAssertEqual(ControlStatus(state: s).menuTitle(g), "대기 1")
    s.capacity = 2
    s.memoryBudget = 10000
    s.allocate(now: 6)
    XCTAssertEqual(ControlStatus(state: s).menuTitle(g), "실행 1")
    XCTAssertEqual(s.decisions?.last?.heldSeconds, 5)
    XCTAssertTrue(ControlStatus(state: s).effect.contains("5초"))
  }
}
