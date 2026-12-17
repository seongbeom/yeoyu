import SwiftUI

// Only count completed admission decisions. A request may be checked many
// times or cancelled before it ever starts. Do not estimate "RAM saved".
struct InterventionTotals: Codable {
  var delayed = 0
  var waitSeconds = 0.0
  var reduced = 0
  var requested = 0
  var granted = 0
  mutating func account(job: Lease, admitted: Int, age: Double) {
    if age >= 0.15 {
      delayed += 1
      waitSeconds += age
    }
    if admitted < job.limit
      && (job.build?.parallel == true || (job.canResize && job.kind != .manual))
    {
      reduced += 1
      requested += job.limit
      granted += admitted
    }
  }
}

struct ProtectionEvidence: View {
  @ObservedObject var m: Monitor
  var body: some View {
    let s = m.scheduler
    let totals = s.intervention ?? InterventionTotals()
    let workers = m.reliefStats
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        Text("자동 조절 기록").font(.headline)
        Spacer()
        Button("AI별 보기") { m.page = .agents }.buttonStyle(.link)
      }
      HStack(spacing: 8) {
        count("누적 우선순위 낮춤", workers.lowered)
        count("대기 후 배정", totals.delayed)
        count("병렬도 축소", totals.reduced)
      }.help("우선순위 변경은 앱 실행 이후의 실측입니다. 대기와 병렬도 변경은 이 Mac의 이번 부팅 중 기록이며 취소된 요청은 제외합니다.")
      if totals.reduced > 0 || totals.delayed > 0 {
        HStack {
          Text("누적 대기 \(Int(totals.waitSeconds))초")
          Spacer()
          if totals.reduced > 0 { Text("병렬 요청 \(totals.requested) → 배정 \(totals.granted)") }
        }.font(.callout)
      }
      if s.guardSlots > 0 {
        Text("실행 전 예약 \(s.guardSlots)건 · \(Int(s.guardMiB)) MiB · 최대 4초").font(.callout)
      }
      let margin = s.growthReserve
      let used = max(0, s.memoryBudget - margin - s.remainingMiB)
      HStack {
        Text("새 작업용 메모리")
        Spacer()
        Text("\(Int(s.remainingMiB)) MiB 남음").fontWeight(.medium)
      }
      GeometryReader { box in
        let unit = box.size.width / max(1, s.memoryBudget)
        HStack(spacing: 0) {
          Color.indigo.frame(width: used * unit)
          Color.blue.frame(width: margin * unit)
          Color.secondary.opacity(0.14)
        }.clipShape(Capsule())
      }.frame(height: 7).accessibilityHidden(true)
      HStack {
        Circle().fill(.indigo).frame(width: 8, height: 8)
        Text("배정 \(Int(used))")
        Circle().fill(.blue).frame(width: 8, height: 8)
        Text("급증 대비 \(Int(margin)) MiB")
      }.font(.callout)
        .help("동시에 증가하는 세션을 따로 계산해 다음 6초간 필요한 양을 예상합니다. 실제 메모리 반환량과 다릅니다.")
    }.monospacedDigit()
  }

  func count(_ label: String, _ value: Int) -> some View {
    VStack(alignment: .leading, spacing: 3) {
      Text(label).font(.caption).lineLimit(1).minimumScaleFactor(0.85)
      Text("\(value)회").font(.system(size: 18, weight: .semibold))
        .foregroundStyle(value > 0 ? Color.primary : Color.secondary)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

extension Monitor {
  func coverage(_ tree: AgentTree) -> String {
    if !tree.live { return tr("종료 후 잔류") }
    let active = lowered.intersection(tree.members).count
    if active > 0 { return ui == .ko ? "우선순위 낮춤 \(active)개" : tr("CPU 완화") + " \(active)" }
    if scheduler.enabled, let budget = scheduler.budget(tree.id, now: clock) {
      return budget.exceeded ? tr("예산 초과") : budget.tier.title
    }
    let eligible = candidates.intersection(tree.members).count
    if scheduler.enabled && reliefEnabled && eligible > 0 {
      return ui == .ko ? "조절 후보 \(eligible)개" : tr("조절 후보") + " \(eligible)"
    }
    return tr("관찰 중")
  }
}
