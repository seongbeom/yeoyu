import Foundation

// Only aggregate counts and reading sums leave the sampling queue.
struct DailyReport {
  typealias Counts = [String: Int]
  static let tools = ["claude", "codex", "agy", "omp"]
  static let reasons = ["memory", "swap", "disk", "cpu", "reservation", "budget", "other"]
  static let events =
    tools.flatMap { [$0 + "_allows", $0 + "_holds"] }
    + [
      "lowered", "restored", "ended", "failures", "claude_recheck_allows", "delayed", "waitMs",
      "reduced",
    ]
  static let fields = Set(
    events + reasons.map { "reason_" + $0 } + [
      "live", "critical", "cpu_over_90", "no_capacity", "protected",
      "native", "swap_active", "pairs", "cpuBefore", "cpuAfter", "freeBefore", "freeAfter",
    ])
  var hours = [Int: Counts]()
  var saveFailed = false

  func day(_ date: Date, calendar: Calendar = .current) -> [Counts] {
    var buckets = Array(repeating: Counts(), count: 24)
    for (stamp, counts) in hours {
      let time = Date(timeIntervalSince1970: Double(stamp))
      if calendar.isDate(date, inSameDayAs: time) {
        buckets[calendar.component(.hour, from: time)].merge(counts, uniquingKeysWith: +)
      }
    }
    return buckets
  }

  static func total(_ rows: [Counts]) -> Counts {
    rows.reduce(into: Counts()) { $0.merge($1, uniquingKeysWith: +) }
  }

  static func sum(_ counts: Counts, _ event: String) -> Int {
    tools.reduce(0) { $0 + counts[$1 + "_" + event, default: 0] }
  }
}

struct ReportRecorder {
  typealias Counts = DailyReport.Counts
  private(set) var report = DailyReport()
  private var previous: (time: Date, values: Counts)?
  private var pending: WorkImpact?
  private var lastMinute: Int?
  private var loaded = false
  private var unreadable = false

  // Import only known numeric fields from an existing opt-in field monitor once.
  // Never read its cursor into the report or run a separate monitor.
  mutating func load(file: URL, field: URL?, now: Date) {
    guard !loaded else { return }
    loaded = true
    let existing = FileManager.default.fileExists(atPath: file.path)
    guard let url = existing ? file : field else { return }
    do {
      var st = stat()
      guard lstat(url.path, &st) == 0, st.st_uid == getuid(), st.st_mode & S_IFMT == S_IFREG,
        st.st_nlink == 1, st.st_size < 1_048_576, st.st_mode & 0o022 == 0
      else { throw Problem("report") }
      let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
      guard fd >= 0 else { throw Problem("report") }
      let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
      var opened = stat()
      guard fstat(fd, &opened) == 0, opened.st_dev == st.st_dev, opened.st_ino == st.st_ino,
        let data = try handle.read(upToCount: 1_048_576)
      else { throw Problem("report") }
      struct Archive: Decodable {
        let hourly: [String: Counts]
        let updated: Int?
      }
      let archive = try JSONDecoder().decode(Archive.self, from: data)
      let rows = archive.hourly
      for (key, row) in rows {
        guard let stamp = Int(key), String(stamp) == key, stamp >= 0,
          stamp <= Int(now.timeIntervalSince1970) / (existing ? 1 : 3600)
        else { continue }
        let seconds = existing ? stamp : stamp * 3600
        guard seconds % 60 == 0, now.timeIntervalSince1970 - Double(seconds) < 7 * 86400 else {
          continue
        }
        report.hours[seconds] = row.filter {
          DailyReport.fields.contains($0.key) && (0...1_000_000_000).contains($0.value)
        }
      }
      if let updated = archive.updated, updated / 60 == Int(now.timeIntervalSince1970 / 60),
        report.hours[
          Int(Calendar.current.dateInterval(of: .hour, for: now)?.start.timeIntervalSince1970 ?? -1)
        ]?["live"] != nil
      {
        lastMinute = updated / 60
      }
    } catch {
      unreadable = existing
      report.saveFailed = existing
    }
  }

  @discardableResult
  mutating func observe(
    _ s: Scheduler, _ stats: ReliefStats, now: Date, uptime: Double,
    calendar: Calendar = .current
  ) -> Bool {
    let minute = Int(now.timeIntervalSince1970 / 60)
    let fresh = lastMinute != minute
    guard let hour = calendar.dateInterval(of: .hour, for: now)?.start else { return false }
    let key = Int(hour.timeIntervalSince1970)
    var row = report.hours[key] ?? [:]
    row["native"] = 1
    let sample = s.latest
    if fresh {
      lastMinute = minute
      let cutoff =
        calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now
      report.hours = report.hours.filter {
        Double($0.key) >= cutoff.timeIntervalSince1970 && $0.key <= key
      }
      row["live", default: 0] += 1
      if s.enabled { row["protected", default: 0] += 1 }
      if s.enabled && s.capacity == 0 { row["no_capacity", default: 0] += 1 }
      if sample.cpu >= 90 { row["cpu_over_90", default: 0] += 1 }
      if sample.pressure >= 4 { row["critical", default: 0] += 1 }
      if s.pressureHistory?.swapActive == true { row["swap_active", default: 0] += 1 }
    }
    let admission = s.intervention ?? InterventionTotals()
    var values = [
      "delayed": admission.delayed, "reduced": admission.reduced,
      "waitMs": Int(exactly: (admission.waitSeconds * 1000).rounded()) ?? 0,
      "lowered": stats.lowered, "restored": stats.restored, "ended": stats.ended,
      "failures": stats.failures, "claude_recheck_allows": s.claudeRechecks?.allows ?? 0,
    ]
    for reason in DailyReport.reasons {
      values["reason_" + reason] = s.holdReasons?[reason] ?? 0
    }
    for tool in DailyReport.tools {
      values[tool + "_allows"] = s.guardResults?[tool]?.allows ?? 0
      values[tool + "_holds"] = s.guardResults?[tool]?.holds ?? 0
    }
    if let old = previous, now > old.time, now.timeIntervalSince(old.time) <= 30 {
      for (name, value) in values {
        let delta = value - old.values[name, default: value]
        if delta > 0 { row[name, default: 0] += delta }
      }
      pending?.update(s.samples)
      if let pair = pending, let after = pair.after {
        row["pairs", default: 0] += 1
        for (prefix, reading) in [("Before", pair.before), ("After", after)] {
          row["cpu" + prefix, default: 0] += Int((reading.cpu * 10).rounded())
          row["free" + prefix, default: 0] += Int((reading.free * 100).rounded())
        }
        pending = nil
      }
      if pending?.visible(at: uptime) == false { pending = nil }
      if stats.lowered > old.values["lowered", default: 0], pending == nil {
        // The refresh begins before broker.turn takes its sample. The action
        // cannot predate that reading, even if the lock took a few milliseconds.
        pending = WorkImpact(.priority, samples: s.samples, now: max(uptime, sample.time))
      }
    } else {
      pending = nil
    }
    previous = (now, values)
    report.hours[key] = row
    return fresh
  }

  mutating func save(_ file: URL) {
    guard !unreadable else { return }
    struct Archive: Encodable {
      let hourly: [Int: Counts]
      let updated: Int
    }
    do {
      let data = try JSONEncoder().encode(
        Archive(hourly: report.hours, updated: (lastMinute ?? 0) * 60))
      try data.write(to: file, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
      report.saveFailed = false
    } catch { report.saveFailed = true }
  }

  mutating func refresh(_ s: Scheduler, _ stats: ReliefStats, directory: URL, uptime: Double)
    -> DailyReport
  {
    let now = Date()
    let file = directory.appendingPathComponent("report-v1.json")
    if !loaded {
      let field = directory.deletingLastPathComponent().appendingPathComponent(
        "YEOYU Field/totals.json")
      load(file: file, field: directory == Broker.defaultDirectory ? field : nil, now: now)
    }
    if observe(s, stats, now: now, uptime: uptime) { save(file) }
    return report
  }
}
