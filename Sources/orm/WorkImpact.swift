import SwiftUI

// Only measurements of the whole Mac. No names, IDs, arguments or project paths.
// A change after an action is not an estimate of what that action saved.
struct WorkImpact: Codable {
  enum Action: String, Codable {
    case waiting = "시작 보류"
    case parallel = "병렬도 제한"
    case advice = "보류 요청 접수"
    case preflight = "사전 보호 응답"
    case priority = "우선순위 낮춤"
  }
  struct Reading: Codable {
    let cpu, free: Double
    init?(_ samples: [Sample]) {
      let window = samples.suffix(3)
      guard window.count == 3, window.allSatisfy({ (0...100).contains($0.cpu) && $0.spare >= 0 }),
        zip(window, window.dropFirst()).allSatisfy({ (0.1...7).contains($1.time - $0.time) })
      else { return nil }
      cpu = window.reduce(0) { $0 + $1.cpu } / 3
      free = window.reduce(0) { $0 + $1.spare } / 3
    }
  }
  let action: Action
  let time: Double
  let before: Reading
  var after: Reading?
  init?(_ action: Action, samples: [Sample], now: Double) {
    guard let last = samples.last, (0...6).contains(now - last.time), let reading = Reading(samples)
    else { return nil }
    self.action = action
    time = now
    before = reading
  }
  mutating func update(_ samples: [Sample]) {
    guard after == nil, let sample = samples.last, (15...22).contains(sample.time - time) else {
      return
    }
    after = Reading(samples.filter { $0.time > time })
  }
  func visible(at now: Double) -> Bool {
    (0...(after == nil ? 22.0 : 600.0)).contains(now - time)
  }
  var summary: String {
    guard let after else { return action.rawValue + " · 변화 측정 중" }
    return "\(action.rawValue) 뒤 CPU \(Int(before.cpu.rounded()))% → \(Int(after.cpu.rounded()))%"
  }
}

extension Scheduler {
  mutating func mark(_ action: WorkImpact.Action, now: Double) {
    if let impact, impact.after == nil, impact.visible(at: now) { return }
    if let next = WorkImpact(action, samples: samples, now: now) { impact = next }
  }
}

extension Monitor {
  var latestImpact: WorkImpact? {
    [scheduler.impact, adviceImpact, priorityImpact].compactMap { $0 }.filter {
      $0.visible(at: clock)
    }.max {
      $0.time < $1.time
    }
  }
}

struct WorkLeaders {
  let cpu, memory: Group?
  init(groups: [Group]) {
    let dev = groups.filter { $0.development }
    cpu = dev.filter { ($0.cpu ?? 0) >= 1 }.max { ($0.cpu ?? 0) < ($1.cpu ?? 0) }
    memory = dev.filter { $0.displayMemory > 0 }.max { $0.displayMemory < $1.displayMemory }
  }
}

struct ImpactPanel: View {
  let impact: WorkImpact
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      HStack {
        Text(impact.action.rawValue + " 전후").font(.headline)
        Spacer()
        Text(impact.after == nil ? "측정 중" : "약 15초 후").foregroundStyle(.secondary)
      }
      HStack(spacing: 14) {
        comparison(
          "Mac CPU", before: "\(Int(impact.before.cpu.rounded()))%",
          after: impact.after.map { "\(Int($0.cpu.rounded()))%" })
        comparison(
          "여유 메모리", before: decimal(impact.before.free),
          after: impact.after.map { decimal($0.free) + " GiB" })
      }.padding(.vertical, 5)
      Text("각 3회 평균 · 다른 작업의 영향도 포함합니다.").font(.caption).foregroundStyle(.secondary)
    }
  }

  private func comparison(_ label: String, before: String, after: String?) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(label).font(.callout)
      HStack(alignment: .firstTextBaseline, spacing: 6) {
        Text(before).foregroundStyle(Color.primary.opacity(0.7))
        Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
        Text(after ?? "…").font(.system(size: 17, weight: .semibold, design: .rounded))
      }.lineLimit(1).minimumScaleFactor(0.8)
    }.frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
  }
}
