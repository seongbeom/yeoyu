import XCTest

@testable import orm

final class ThroughputTests: XCTestCase {
  func testBatchUsesAvailableHeadroom() throws {
    var scheduler = Scheduler()
    var states = [String: Scheduler]()
    func phase(_ name: String, _ count: Int, pressure: Int, spare: Double, expected: Int) {
      for _ in 0..<count {
        scheduler.observe(
          Sample(
            time: scheduler.latest.time + 3, cpu: 45, pressure: pressure, spare: spare, delta: 0),
          processors: 8, memoryGiB: 16)
      }
      // Probe an independent request at each point in the same pressure trace.
      states[name] = scheduler
      var probe = scheduler
      let now = probe.latest.time
      probe.jobs.append(
        Lease(
          owner: Identity(90001, 1), kind: .batch, limit: 2, priority: 0, queued: now, touched: now)
      )
      probe.allocate(now: now)
      XCTAssertEqual(probe.jobs[0].granted, expected, name)
    }
    phase("normal", 4, pressure: 1, spare: 8, expected: 2)
    phase("limited", 2, pressure: 2, spare: 2, expected: 1)
    phase("recovering", 2, pressure: 1, spare: 8, expected: 1)
    phase("recovered", 1, pressure: 1, spare: 8, expected: 2)
    phase("critical", 2, pressure: 4, spare: 0.5, expected: 0)
    if let path = ProcessInfo.processInfo.environment["YEOYU_TEST_TRACE_PATH"] {
      try JSONEncoder().encode(states).write(
        to: URL(fileURLWithPath: path), options: .withoutOverwriting)
    }
  }
}
