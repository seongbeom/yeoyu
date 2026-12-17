import Foundation

// A separate numeric schema keeps project names, identifiers and free-form
// decision text out of reports, even if an older ledger includes them.
struct Transition: Codable {
  let timestamp: Double
  let from, to, reserved, waiting, pressure, heat: Int
  let cpu, swapMiBPerSecond, ioMiBPerSecond: Double?

  init(sample: Sample, from: Int, state: Scheduler) {
    timestamp = Date().timeIntervalSince1970
    self.from = from
    to = state.capacity
    reserved = state.reserved
    waiting = state.waiting
    pressure = sample.pressure
    heat = sample.heat
    cpu = sample.cpu < 0 ? nil : sample.cpu.rounded()
    swapMiBPerSecond = sample.delta?.rounded()
    ioMiBPerSecond = sample.read == nil && sample.write == nil ? nil : sample.io.rounded()
  }
}

struct ResourceReport: Encodable {
  let enabled: Bool
  let current: Transition
  let availableMiB, budgetMiB: Int
  let transitions: [Transition]
  init(_ state: Scheduler) {
    current = Transition(sample: state.latest, from: state.capacity, state: state)
    enabled = state.enabled
    budgetMiB = Int(state.memoryBudget)
    availableMiB = Int(state.remainingMiB)
    transitions = state.transitions ?? []
  }
}

struct Forecast: Encodable {
  let kind: Kind
  let limit, wouldGrant, estimateMiB, availableMiB, recentSamples: Int
  let learned, minimumApplied: Bool
  let queuePosition: Int?
  let reason: String
}

extension Scheduler {
  var unreservedMiB: Double {
    memoryBudget - growthReserve - guardMiB - jobs.reduce(0) { $0 + $1.charge }
  }
  var remainingMiB: Double { max(0, unreservedMiB) }

  // Run the normal allocator on a disposable snapshot. Existing reservations
  // and the priority queue must affect the answer exactly as for a real job.
  func forecast(_ request: Lease, now: Double) -> Forecast {
    var copy = self
    let index = jobs.count
    copy.expireGuards(now: now)
    let freeSlots = copy.capacity - copy.reserved
    let freeMemory = copy.remainingMiB
    copy.jobs.append(request)
    copy.allocate(now: now)
    let result = copy.jobs[index]
    let observations = history[result.historyKey]
    let position = copy.queue(now: now).firstIndex(of: index).map { $0 + 1 }
    var reason = result.reason
    if enabled && result.granted > 0 && result.granted < result.limit
      && !(diskLow && result.build != nil)
    {
      let memorySlots = Int(freeMemory / cost(of: result))
      if result.granted < min(freeSlots, memorySlots) {
        reason = "다른 대기 작업과 나눠 배정"
      } else if memorySlots < freeSlots {
        reason = "남은 메모리 예산으로 최대 \(memorySlots)개"
      } else {
        reason = "현재 목표에서 추가 배정 가능 \(freeSlots)개"
      }
    }
    return Forecast(
      kind: result.kind, limit: result.limit, wouldGrant: result.granted,
      estimateMiB: Int(ceil(cost(of: result))), availableMiB: Int(freeMemory),
      recentSamples: observations?.recentMiB?.count ?? 0, learned: observations != nil,
      minimumApplied: Double(result.minimumMiB ?? 0) >= unit(result.kind, key: result.historyKey),
      queuePosition: position, reason: reason)
  }
}
