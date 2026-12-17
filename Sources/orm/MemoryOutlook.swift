import Foundation

// Fresh aggregates only. No project, process or agent identifiers are persisted here.
struct MemoryOutlook: Codable {
  let time: Double
  let agentsMiB: Double
  let growthMiBps: Double
  var projectedMiB: Double
  let growing: Int

  init(_ report: WatchReport, previous: MemoryOutlook?, now: Double) {
    // An exiting agent can hide another tree's burst in the net delta.
    // Compare the same tree across adjacent samples, using its own interval.
    let rates = report.trees.compactMap { tree -> Double? in
      guard tree.live, let before = tree.history.dropLast().last,
        tree.current.time == now, (1...9).contains(now - before.time)
      else { return nil }
      let gain = tree.current.memory - before.memory
      return gain > 32 ? gain / (now - before.time) : nil
    }
    self.init(
      total: report.total.memory, previous: previous, now: now,
      growing: rates.count, positiveRate: rates.reduce(0, +))
  }

  init(total: Double, previous: MemoryOutlook?, now: Double, growing: Int, positiveRate: Double = 0)
  {
    time = now
    agentsMiB = total
    self.growing = growing
    if let previous, (1...9).contains(now - previous.time) {
      let rate = max(positiveRate, 0, (total - previous.agentsMiB) / (now - previous.time))
      growthMiBps = rate
      // Reserve two sampling intervals for an observed burst. Release the
      // margin gradually, to avoid oscillating on every short-lived child.
      projectedMiB = max(
        rate >= 16 ? rate * 6 : 0, previous.projectedMiB > 64 ? previous.projectedMiB * 0.5 : 0)
    } else {
      growthMiBps = 0
      projectedMiB = 0
    }
  }
}

extension Scheduler {
  mutating func observeTrees(_ report: WatchReport, now: Double) {
    if let outlook, now - outlook.time < 1 { return }
    outlook = MemoryOutlook(report, previous: outlook, now: now)
    checkGrowth(report, now: now)
    if enabled && burstRisk
      && ((outlook?.growthMiBps ?? 0) >= 16 || (pressureHistory?.growingTrees ?? 0) > 0)
    {
      memoryRecovery = 3
    }
  }

  var growthReserve: Double {
    guard let outlook, abs(latest.time - outlook.time) < 10 else { return 0 }
    return min(memoryBudget, outlook.projectedMiB)
  }
  // Demand across active reservations can already consume the rest.
  var burstRisk: Bool {
    guard growthReserve > 0 else { return false }
    return unreservedMiB < 512 || growthReserve >= max(512, memoryBudget * 0.65)
  }
  var memoryHold: Bool {
    (memoryRecovery ?? 0) > 0 || latest.pressure >= 4
      || burstRisk
  }
  var holdReason: String {
    if latest.pressure >= 4 { return "메모리 위험" }
    if pressureHistory?.swapActive == true { return "스왑 급변 · 새 작업 대기" }
    if burstRisk && (pressureHistory?.growingTrees ?? 0) > 0 { return "메모리 지속 증가 · 새 작업 대기" }
    if burstRisk { return "AI 메모리 급증 · 새 작업 대기" }
    if (memoryRecovery ?? 0) > 0 { return "메모리 안정 확인 중 · \(3 - (memoryRecovery ?? 3))/3회" }
    return "AI 메모리 증가 · 다음 측정 대기"
  }
  var shellSummary: String {
    let tasks = jobs.filter { $0.shellTask == true }
    return
      "셸 실행 \(tasks.filter { $0.granted > 0 }.count) · 대기 \(tasks.filter { $0.started == nil }.count) · 대기 후 시작 \(shellDelayed ?? 0)"
  }
}
