import Foundation
import XCTest

@testable import orm

final class BrokerFileTests: XCTestCase {
  func testReadsAndTurnsRejectUnsafeFilesWithoutReplacingThem() throws {
    let fm = FileManager.default
    let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let broker = Broker(directory: dir)
    defer { try? fm.removeItem(at: dir) }
    try broker.turn { state, _ in state.enabled = false }
    let ledger = dir.appendingPathComponent("ledger-v1.json")
    let backup = dir.appendingPathComponent("backup")
    let bytes = try Data(contentsOf: ledger)
    XCTAssertEqual(broker.readCurrent()?.enabled, false)
    try fm.moveItem(at: ledger, to: backup)
    func rejected() throws {
      XCTAssertNil(broker.readCurrent())
      XCTAssertThrowsError(try broker.turn { state, _ in state.enabled = true })
      XCTAssertEqual(try Data(contentsOf: backup), bytes)
      try fm.removeItem(at: ledger)
    }
    try fm.createSymbolicLink(at: ledger, withDestinationURL: backup)
    try rejected()
    try fm.linkItem(at: backup, to: ledger)
    try rejected()
    try fm.createDirectory(at: ledger, withIntermediateDirectories: false)
    try rejected()
    try Data().write(to: ledger)
    try rejected()
    try Data(repeating: 0, count: Broker.ledgerLimit).write(to: ledger)
    try rejected()
    try bytes.write(to: ledger)
    try fm.setAttributes([.posixPermissions: 0o666], ofItemAtPath: ledger.path)
    try rejected()
    try fm.moveItem(at: backup, to: ledger)
    XCTAssertFalse(try broker.turn().enabled)
  }

  func testStartReservationRestartsUpdateGracePeriod() {
    var window = InstallWindow()
    var state = Scheduler()
    XCTAssertFalse(window.ready(jobs: state.pendingForUpdate, interacting: false, now: 0))
    state.guardStarts = [9]
    XCTAssertEqual(state.pendingForUpdate, 1)
    XCTAssertFalse(window.ready(jobs: state.pendingForUpdate, interacting: false, now: 10))
    state.expireGuards(now: 13)
    XCTAssertEqual(state.pendingForUpdate, 0)
    XCTAssertFalse(window.ready(jobs: state.pendingForUpdate, interacting: false, now: 13))
    XCTAssertFalse(window.ready(jobs: state.pendingForUpdate, interacting: false, now: 22))
    XCTAssertTrue(window.ready(jobs: state.pendingForUpdate, interacting: false, now: 23))
  }

  func testBoundedHistoryPreservesGeneralEstimates() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let broker = Broker(directory: dir)
    try broker.turn { state, _ in
      for i in 0..<180 {
        state.history["build.\(i)"] = History(peak: 512, seconds: 2, updated: Double(i))
      }
      state.history["job"] = History(peak: 640, seconds: 2)
    }
    let state = try XCTUnwrap(broker.readCurrent())
    XCTAssertEqual(state.history.count, 129)
    XCTAssertNotNil(state.history["job"])
    XCTAssertNotNil(state.history["build.179"])
    XCTAssertNil(state.history["build.0"])
  }
}
