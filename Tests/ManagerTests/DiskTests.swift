import XCTest

@testable import orm

final class DiskTests: XCTestCase {
  private let fm = FileManager.default
  private var base: URL!

  override func setUpWithError() throws {
    base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try fm.createDirectory(at: base, withIntermediateDirectories: true)
    base = base.resolvingSymlinksInPath()
  }
  override func tearDownWithError() throws {
    try fm.removeItem(at: base)
  }
  @discardableResult
  private func file(_ path: String, value: String? = nil) throws -> URL {
    let url = base.appendingPathComponent(path)
    try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try (value.map { Data($0.utf8) } ?? Data(repeating: 42, count: 16384)).write(to: url)
    return url
  }

  func testSharedRootsAndNestedFoldersCountOnce() throws {
    let first = try file("client/node_modules/lib")
    let package = try file("client/sub/.build/object")
    let paths = ["client", "client/sub", "client"].map { base.appendingPathComponent($0).path }
    let scan = DiskScanner().scan(paths)
    XCTAssertEqual(scan.folders.count, 2)
    XCTAssertEqual(scan.total, try allocated(first) + allocated(package))
    let parent = try XCTUnwrap(scan.folders.first { $0.path == paths[0] })
    XCTAssertEqual(parent.bytes[.dependencies], try allocated(first))
    XCTAssertNil(parent.bytes[.build])
    XCTAssertEqual(
      scan.folders.first { $0.path == paths[1] }?.bytes[.build], try allocated(package))
  }

  private func allocated(_ url: URL) throws -> Int64 {
    var s = stat()
    guard stat(url.path, &s) == 0 else { throw Problem("fixture") }
    return s.st_blocks * 512
  }

  func testLinksBudgetAndGrowth() throws {
    let blob = try file("tree/.integration/value")
    try fm.linkItem(at: blob, to: base.appendingPathComponent("tree/copy"))
    try fm.createSymbolicLink(
      at: base.appendingPathComponent("tree/outside"), withDestinationURL: base)
    try file("outside/other")
    let paths = [base.appendingPathComponent("tree").path]
    let first = try XCTUnwrap(DiskScanner().scan(paths).folders.first)
    XCTAssertEqual(first.total, try allocated(blob))
    let next = try file("tree/dist/final")
    let second = try XCTUnwrap(DiskScanner().scan(paths).folders.first)
    XCTAssertEqual(second.change(from: first), try allocated(next))
    let increase = try allocated(next)
    try fm.removeItem(at: next)
    XCTAssertEqual(DiskScanner().scan(paths).folders.first?.change(from: second), -increase)
    let limited = try XCTUnwrap(DiskScanner(limit: 1).scan(paths).folders.first)
    XCTAssertTrue(limited.partial)
    XCTAssertNil(limited.change(from: first))
    XCTAssertNil(second.change(from: limited))
    XCTAssertTrue(DiskScanner().scan(paths, cancelled: { true }).folders.isEmpty)
  }

  func testGitRegistrationIsReciprocalAndDoesNotReadConfig() throws {
    let main = base.appendingPathComponent("main")
    let peer = base.appendingPathComponent("topic space")
    let record = main.appendingPathComponent(".git/worktrees/topic")
    try file("main/.git/worktrees/topic/gitdir", value: peer.path + "/.git\n")
    try file("topic space/.git", value: "gitdir: " + record.path + "\n")
    try file("main/.git/worktrees/broken/gitdir", value: base.path + "/other/.git\n")
    try file("other/.git", value: "gitdir: /tmp/unrelated")
    try file("main/.git/config", value: "not a valid config")
    try file("topic space/pkg/Package.swift")
    let scan = DiskScanner().scan([peer.path + "/pkg"])
    XCTAssertEqual(Set(scan.folders.map(\.path)), [main.path, peer.path])
    XCTAssertEqual(scan.skipped, 1)
    XCTAssertEqual(DiskScanner().scan([main.path], includePeers: false).folders.count, 1)
    let json = String(decoding: try JSONEncoder().encode(scan.summary), as: UTF8.self)
    XCTAssertFalse(json.contains(base.path))
    XCTAssertFalse(json.contains("topic space"))
  }

  func testBroadRootsNeverScanned() {
    let report = DiskScanner().scan(["/", "/Users", Broker.home.path, base.path + "/gone"])
    XCTAssertEqual(report.skipped, 4)
    XCTAssertTrue(report.folders.isEmpty)
  }
  func testMatchingUsesDeepestRootAndDirectoryBoundary() {
    let links = ["app", "app/lib", "app/lib/pkg", "app2"].map {
      DiskLink(path: "/root/" + $0, title: "tool", detail: "")
    }
    let folders = ["/root/app", "/root/app/lib"].map { DiskFolder(path: $0, key: DiskKey(stat())) }
    let groups = DiskLink.grouped(links, folders: folders)
    XCTAssertEqual(groups["/root/app"]?.count, 1)
    XCTAssertEqual(groups["/root/app/lib"]?.count, 2)
  }

  func testLowDiskSerializesOnlyConnectedBuildsAndReleasesOnRecovery() throws {
    var s = Scheduler()
    s.capacity = 8
    s.memoryBudget = 16000
    s.samples = [Sample(disk: 4.9)]
    let job = Lease(
      owner: Identity(10, 10), kind: .job, limit: 4, priority: 0, queued: 0, touched: 0)
    var first = job
    first.build = try XCTUnwrap(BuildProfile(["swift", "build"]))
    var next = job
    next.id = UUID()
    next.build = try XCTUnwrap(BuildProfile(["cargo", "test"]))
    var simple = job
    simple.id = UUID()
    simple.limit = 1
    let forecast = s.forecast(first, now: 1)
    XCTAssertEqual(forecast.wouldGrant, 1)
    XCTAssertTrue(forecast.reason.contains("디스크"))
    s.jobs = [first, next, simple]
    s.allocate(now: 1)
    XCTAssertEqual(s.jobs.map(\.granted), [1, 0, 1])
    s.samples.append(Sample(disk: 5))
    s.allocate(now: 2)
    XCTAssertEqual(s.jobs.map(\.granted), [1, 4, 1])
    s.samples.append(Sample(disk: 1))
    s.allocate(now: 3)
    XCTAssertEqual(s.jobs.map(\.granted), [1, 4, 1])
    s.enabled = false
    s.jobs = [first, next]
    s.allocate(now: 4)
    XCTAssertEqual(s.jobs.map(\.granted), [1, 1])
  }
}
