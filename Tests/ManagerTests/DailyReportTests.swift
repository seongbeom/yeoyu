import XCTest

@testable import orm

final class DailyReportTests: XCTestCase {
  let start = Date(timeIntervalSince1970: 1_760_004_000)

  func testBaselineResetGapAndPriorityWindow() {
    var recorder = ReportRecorder()
    var state = Scheduler()
    var stats = ReliefStats(lowered: 24)
    state.guardResults = ["claude": GuardRecord(allows: 34, holds: 1)]
    func tick(_ t: Int, cpu: Double = 85) {
      let at = Double(t)
      state.samples.append(Sample(time: at + 0.125, cpu: cpu, pressure: 1, spare: 4))
      recorder.observe(state, stats, now: start.addingTimeInterval(at), uptime: at)
    }
    tick(0)
    tick(3)
    state.holdReasons = ["memory": 1]
    XCTAssertEqual(ResourcePolicy.category("메모리 주의 · 스왑 급변"), "swap")
    XCTAssertEqual(ResourcePolicy.category("방금 허용한 작업의 시작 예약"), "reservation")
    stats.lowered += 3
    tick(6)
    state.guardResults?["claude"]?.allows += 1
    state.intervention = InterventionTotals(delayed: 1, waitSeconds: 3.5, reduced: 1)
    for t in stride(from: 9, through: 24, by: 3) { tick(t, cpu: 50) }
    stats.lowered = 0
    tick(27)
    stats.lowered = 90
    tick(120, cpu: 95)
    let day = DailyReport.total(recorder.report.day(start))
    XCTAssertEqual(day["reason_memory"], 1)
    XCTAssertEqual(day["live"], 2)
    XCTAssertEqual(day["cpu_over_90"], 1)
    XCTAssertEqual(day["lowered"], 3)
    XCTAssertEqual(day["pairs"], 1)
    XCTAssertEqual(day["cpuBefore"], 850)
    XCTAssertEqual(day["cpuAfter"], 500)
    XCTAssertEqual(day["waitMs"], 3500)
    XCTAssertEqual(DailyReport.sum(day, "allows"), 1)
    XCTAssertEqual(DailyReport.sum(day, "holds"), 0)
  }

  func testMidnightAndRetention() {
    var recorder = ReportRecorder()
    let calendar = Calendar.current
    let midnight = calendar.startOfDay(for: start)
    var stats = ReliefStats()
    let before = midnight.addingTimeInterval(-3)
    recorder.observe(Scheduler(), stats, now: before, uptime: 1)
    stats.lowered += 1
    recorder.observe(Scheduler(), stats, now: midnight, uptime: 4)
    XCTAssertEqual(recorder.report.day(midnight)[0]["lowered"], 1)
    XCTAssertEqual(recorder.report.day(before)[23]["live"], 1)
    recorder.observe(
      Scheduler(), stats, now: calendar.date(byAdding: .day, value: 6, to: midnight)!, uptime: 500)
    XCTAssertTrue(DailyReport.total(recorder.report.day(before)).isEmpty)
    XCTAssertEqual(recorder.report.day(midnight)[0]["lowered"], 1)
  }

  func testPrivateArchiveImportRestartAndInvalidFile() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("report-v1.json")
    let field = folder.appendingPathComponent("totals.json")
    let hour = Int(start.timeIntervalSince1970 / 3600)
    try JSONEncoder().encode([
      "hourly": [String(hour): ["live": 2, "private": 998, "codex_holds": 1]]
    ]).write(to: field)
    var first = ReportRecorder()
    first.load(file: file, field: field, now: start)
    first.observe(Scheduler(), ReliefStats(), now: start, uptime: 10)
    first.save(file)
    XCTAssertFalse(first.report.saveFailed)
    XCTAssertFalse(try String(contentsOf: file, encoding: .utf8).contains("private"))
    var second = ReportRecorder()
    second.load(file: file, field: field, now: start)
    second.observe(Scheduler(), ReliefStats(), now: start, uptime: 11)
    let day = DailyReport.total(second.report.day(start))
    XCTAssertEqual(day["live"], 3)
    XCTAssertEqual(day["codex_holds"], 1)
    try Data("invalid".utf8).write(to: file)
    var third = ReportRecorder()
    third.load(file: file, field: field, now: start)
    third.save(file)
    XCTAssertTrue(third.report.saveFailed)
    XCTAssertEqual(try Data(contentsOf: file), Data("invalid".utf8))
  }
}
