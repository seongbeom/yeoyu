import SwiftUI

struct ReportPane: View {
  @ObservedObject var m: Monitor
  @State private var selected: Date?
  @State private var metric = 0
  @State private var hover: Int?
  @State private var sort = 2
  @State private var descending = true
  private let measures = [
    "시작 보류 횟수", "우선순위 낮춤 횟수", "CPU 90% 이상 표본", "메모리 위험 표본", "스왑 급증 표본", "신규 배정 중단 표본",
  ]
  private let names = ["Claude Code", "Codex CLI", "Antigravity", "omp"]

  private func value(_ row: DailyReport.Counts) -> Int {
    if metric == 0 { return DailyReport.sum(row, "holds") }
    return row[
      ["", "lowered", "cpu_over_90", "critical", "swap_active", "no_capacity"][metric], default: 0]
  }

  var body: some View {
    let dates = (0..<7).compactMap {
      Calendar.current.date(
        byAdding: .day, value: -$0, to: Calendar.current.startOfDay(for: m.updated))
    }
    let rows = m.daily.day(selected ?? m.updated)
    let counts = DailyReport.total(rows)
    let live = counts["live", default: 0]
    let held = DailyReport.sum(counts, "holds")
    let allowed = DailyReport.sum(counts, "allows")
    return ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        HStack {
          Text(m.tr("일일 리포트")).font(.title.bold())
          Spacer()
          Picker("", selection: $selected) {
            Text(m.tr("오늘")).tag(Date?.none)
            ForEach(dates.dropFirst(), id: \.self) { date in
              Text(date, format: .dateTime.month(.twoDigits).day(.twoDigits)).tag(Optional(date))
            }
          }.labelsHidden().pickerStyle(.segmented).frame(width: 486)
        }
        if m.daily.saveFailed { Text(m.tr("리포트를 저장하지 못했습니다.")).foregroundStyle(.red) }
        if live > 0 {
          HStack(spacing: 12) {
            stat("시작 검사", "\(allowed+held)", "통과 횟수", allowed)
            stat(
              "시작 보류 횟수", "\(held)", "Claude 재확인 후 통과", counts["claude_recheck_allows", default: 0])
            stat(
              "우선순위 낮춤 횟수", "\(counts["lowered",default:0])", "복원 횟수",
              counts["restored", default: 0])
            stat(
              "메모리 위험 표본", "\(counts["critical",default:0]) / \(live)", "CPU 90% 이상 표본",
              counts["cpu_over_90", default: 0])
          }
          hourly(rows)
          if held > 0 {
            HStack(spacing: 16) {
              Text(m.tr("보류 이유")).font(.headline)
              ForEach(DailyReport.reasons, id: \.self) { key in
                if let count = counts["reason_" + key], count > 0 {
                  Text(m.tr(reasonLabel(key)) + "  " + String(count))
                }
              }
            }.font(.callout)
          }
          HStack(alignment: .top, spacing: 24) {
            breakdown(counts)
            Divider()
            comparison(counts)
          }
          Divider()
          HStack(spacing: 22) {
            Text(m.tr("관리 작업 대기 합계")).fontWeight(.semibold)
            Text(
              counts["native"] == nil
                ? "—" : String(format: "%.1f s", Double(counts["waitMs", default: 0]) / 1000))
            Text(
              m.tr("병렬도 축소") + "  "
                + (counts["native"] == nil ? "—" : String(counts["reduced", default: 0])))
            Spacer()
            Text(
              m.tr("자동 조절 켜짐") + "  " + String(counts["protected", default: 0]) + " / "
                + String(live))
          }.font(.callout)
          Text(m.tr("검사 횟수에는 재시도가 포함됩니다. 약 1분마다 관측하며 빈 시간은 집계하지 않습니다. 이 Mac에 7일간 보관합니다."))
            .font(.callout).foregroundStyle(.secondary)
        } else {
          Text(m.tr("이 날짜에는 관측 기록이 없습니다.")).frame(maxWidth: .infinity, minHeight: 240)
        }
      }.padding(24).frame(maxWidth: 1150)
    }.frame(maxWidth: .infinity, maxHeight: .infinity)
      .onChange(of: dates.first) { _ in
        if let selected, !dates.contains(selected) { self.selected = nil }
      }
  }

  private func reasonLabel(_ key: String) -> String {
    [
      "memory": "메모리", "cpu": "CPU", "swap": "스왑", "disk": "디스크", "reservation": "시작 예약",
      "budget": "세션 예산",
    ][key] ?? "기타"
  }

  private func stat(_ label: String, _ number: String, _ detail: String, _ count: Int) -> some View
  {
    VStack(alignment: .leading, spacing: 6) {
      Text(m.tr(label)).font(.headline)
      Text(number).font(.system(size: 25, weight: .semibold, design: .rounded))
      Text(m.tr(detail) + "  " + String(count)).font(.callout).foregroundStyle(.secondary)
    }.lineLimit(1).minimumScaleFactor(0.75).padding(14).frame(
      maxWidth: .infinity, alignment: .leading
    )
    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
  }

  private func hourly(_ rows: [DailyReport.Counts]) -> some View {
    let values = rows.map(value)
    let peak = max(1, values.max() ?? 0)
    return VStack(spacing: 10) {
      HStack {
        Text(m.tr("시간대별 기록")).font(.headline)
        if let h = hover {
          Text(
            String(format: "%02d:00", h) + "   "
              + (rows[h]["live"] == nil ? "—" : String(values[h]))
          ).foregroundStyle(.secondary)
        }
        Spacer()
        Picker("", selection: $metric) {
          ForEach(measures.indices, id: \.self) { i in Text(m.tr(measures[i])).tag(i) }
        }.labelsHidden().frame(width: 210)
      }
      HStack(alignment: .bottom, spacing: 4) {
        ForEach(0..<24, id: \.self) { i in
          let n = values[i]
          let observed = rows[i]["live"] != nil
          VStack(spacing: 4) {
            Text(n > 0 ? String(n) : "").font(.caption.bold())
            RoundedRectangle(cornerRadius: 3).fill(
              observed ? (n > 0 ? Color.accentColor : Color.secondary.opacity(0.5)) : .clear
            )
            .frame(height: max(2, 76 * CGFloat(n) / CGFloat(peak)))
            Text(String(format: "%02d", i)).font(.caption).foregroundStyle(.secondary)
          }.frame(maxWidth: .infinity, minHeight: 118, alignment: .bottom).contentShape(Rectangle())
            .onHover { inside in if inside { hover = i } else if hover == i { hover = nil } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(format: "%02d:00", i) + " " + (observed ? String(n) : "—"))
        }
      }
    }
  }

  private func breakdown(_ counts: DailyReport.Counts) -> some View {
    let order = names.indices.sorted { i, j in
      if sort != 0 {
        let suffix = sort == 1 ? "_allows" : "_holds"
        let a = counts[DailyReport.tools[i] + suffix, default: 0]
        let b = counts[DailyReport.tools[j] + suffix, default: 0]
        if a != b { return descending ? a > b : a < b }
      }
      return sort == 0 && descending ? names[i] > names[j] : names[i] < names[j]
    }
    return Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 9) {
      GridRow {
        sortButton("도구별 시작 검사", 0).frame(maxWidth: .infinity, alignment: .leading)
        sortButton("통과 횟수", 1)
        sortButton("시작 보류 횟수", 2)
      }.font(.headline)
      ForEach(order, id: \.self) { i in
        let tool = DailyReport.tools[i]
        GridRow {
          Text(names[i])
          Text(String(counts[tool + "_allows", default: 0])).gridColumnAlignment(.trailing)
          Text(String(counts[tool + "_holds", default: 0])).gridColumnAlignment(.trailing)
        }
      }
    }.frame(maxWidth: .infinity)
  }

  private func sortButton(_ key: String, _ column: Int) -> some View {
    Button {
      if sort == column {
        descending.toggle()
      } else {
        sort = column
        descending = column != 0
      }
    } label: {
      HStack(spacing: 4) {
        Text(m.tr(key))
        if sort == column {
          Image(systemName: descending ? "chevron.down" : "chevron.up").font(.caption)
        }
      }
    }.buttonStyle(.plain)
  }

  private func comparison(_ counts: DailyReport.Counts) -> some View {
    let pairs = counts["pairs", default: 0]
    func change(_ key: String, scale: Double) -> String {
      ["Before", "After"].map {
        String(format: "%.1f", Double(counts[key + $0, default: 0]) / scale / Double(max(1, pairs)))
      }.joined(separator: " → ")
    }
    return VStack(alignment: .leading, spacing: 8) {
      Text(m.tr("우선순위 조절 전후") + "  ·  " + String(pairs)).font(.headline)
      if pairs > 0 {
        HStack {
          Text("CPU")
          Spacer()
          Text(change("cpu", scale: 10) + " %")
        }
        HStack {
          Text(m.tr("여유 메모리"))
          Spacer()
          Text(change("free", scale: 100) + " GiB")
        }
        Text(m.tr("조절 직전과 약 15초 후의 Mac 전체 평균입니다. 다른 작업의 영향도 포함됩니다.")).font(.callout)
          .foregroundStyle(.secondary)
      } else {
        Text(m.tr("아직 비교할 전후 측정값이 없습니다.")).foregroundStyle(.secondary)
      }
      HStack {
        Text(m.tr("복원 전 종료") + "  " + String(counts["ended", default: 0]))
        Spacer()
        Text(m.tr("조절 오류") + "  " + String(counts["failures", default: 0]))
      }.font(.callout)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}
