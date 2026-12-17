import Foundation

// A count is one episode, not one poll. A short dip does not create a new
// incident. Persist only fixed categories and times, never process names.
struct Episode: Codable {
  var count = 0
  var since: Double?
  var last: Double?
  mutating func observe(_ detected: Bool, at now: Double) {
    if let last, now < last || now - last >= 15 { since = nil }
    guard detected else { return }
    if since == nil {
      count += 1
      since = now
    }
    last = now
  }
}

struct PressureHistory: Codable {
  var swap = Episode()
  var growing = Episode()
  var overload = Episode()
  var leaks = Episode()
  var swapActive = false
  var growingTrees = 0
  var leakCandidates = 0
  var summary: String {
    let rows = [("스왑 급변", swap), ("메모리 지속 증가", growing), ("부하 지속", overload), ("누수 의심", leaks)]
    return rows.filter { $0.1.count > 0 }.map { "\($0.0) \($0.1.count)회" }.joined(separator: " · ")
  }
}

extension AgentTree {
  // Require a continuous observation of the same live tree. Memory growth
  // may also be normal caching. This is a lead for investigation only.
  func steadyRate(seconds: Double, minimum: Double) -> Double? {
    guard live, let end = history.last else { return nil }
    var increases = 0
    var intervals = 0
    var last = end
    for point in history.dropLast().reversed() {
      let step = last.time - point.time
      guard (0...9).contains(step) else { return nil }
      if step < 1 { continue }
      intervals += 1
      if last.memory - point.memory >= 1 { increases += 1 }
      last = point
      let span = end.time - point.time
      if span >= seconds {
        let gain = end.memory - point.memory
        guard intervals >= 6, increases * 4 >= intervals * 3, gain >= minimum else { return nil }
        return gain / span
      }
    }
    return nil
  }
  var growingRate: Double? { steadyRate(seconds: 30, minimum: 96) }
  var possibleLeak: Bool { steadyRate(seconds: 120, minimum: 256) != nil }
}

extension Scheduler {
  mutating func checkSwap(_ sample: Sample, memoryGiB: Double) -> Bool {
    var history = pressureHistory ?? PressureHistory()
    let rates = samples.suffix(3)
    let rising =
      rates.count == 3
      && rates.allSatisfy {
        sample.time - $0.time < 12 && ($0.delta ?? 0) > 6
      }
    let fast = (sample.delta ?? 0) >= max(32, memoryGiB)
    let tight = sample.spare >= 0 && sample.spare < min(6, max(2, memoryGiB * 0.14))
    // Under contention the swap file may grow and shrink by hundreds of
    // MiB between samples. Net growth alone misses this alternating pattern.
    let saturated = sample.swap >= memoryGiB * 0.35 && sample.cpu >= 85
    let churn = rates.filter { abs($0.delta ?? 0) >= max(32, memoryGiB) }.count >= 2
    let stress = sample.pressure >= 2 || (sample.spare >= 0 && sample.spare < memoryGiB * 0.20)
    history.swapActive =
      (sample.pressure >= 2 && (rising || fast)) || (tight && (rising || fast))
      || (saturated && churn && stress)
    history.swap.observe(rising || history.swapActive, at: sample.time)
    pressureHistory = history
    return history.swapActive
  }

  mutating func checkGrowth(_ report: WatchReport, now: Double) {
    var history = pressureHistory ?? PressureHistory()
    let live = report.trees.filter { $0.live && $0.current.time == now }
    let rates = live.compactMap(\.growingRate)
    history.growingTrees = rates.count
    history.leakCandidates = live.filter(\.possibleLeak).count
    history.growing.observe(!rates.isEmpty, at: now)
    history.leaks.observe(history.leakCandidates > 0, at: now)
    pressureHistory = history
    // Slow but sustained increases can be invisible to the burst detector.
    // Use the larger estimate to avoid counting the same bytes twice.
    if let forecast = outlook {
      outlook?.projectedMiB = max(forecast.projectedMiB, rates.reduce(0, +) * 15)
    }
  }
}
