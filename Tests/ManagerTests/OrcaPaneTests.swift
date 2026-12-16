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
}
