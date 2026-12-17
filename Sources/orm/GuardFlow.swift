import SwiftUI

/// Responses since boot. These are admission decisions, never proof of execution.
struct GuardFlow {
  struct Row: Identifiable {
    let id: String
    let title: String
    let result: GuardRecord
    var count: Int { result.allows + result.holds }
  }

  let rows: [Row]
  let total: GuardRecord
  let rechecks: GuardRecord
  let repeats: Int
  init(_ state: Scheduler) {
    var items = GuardSource.allCases.compactMap { source -> Row? in
      guard let record = state.guardResults?[source.rawValue],
        record.allows > 0 || record.holds > 0
      else { return nil }
      return Row(id: source.rawValue, title: source.title, result: record)
    }
    // Older clients can contribute to the aggregate without a source.
    let known = items.reduce(into: GuardRecord()) {
      $0.allows += $1.result.allows
      $0.holds += $1.result.holds
    }
    total = GuardRecord(
      allows: max(state.guardAllows ?? 0, known.allows),
      holds: max(state.guardHolds ?? 0, known.holds))
    if total.allows > known.allows || total.holds > known.holds {
      items.append(
        Row(
          id: "other", title: "기타",
          result: GuardRecord(
            allows: total.allows - known.allows, holds: total.holds - known.holds)))
    }
    rows = items
    rechecks = state.claudeRechecks ?? GuardRecord()
    repeats = state.repeatedClaudeHolds ?? 0
  }
}

struct GuardFlowView: View {
  let flow: GuardFlow
  var ui: InterfaceLanguage = .ko
  @State private var selected: String?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  private let allow = Color(nsColor: .systemGreen)
  private let hold = Color(nsColor: .systemOrange)

  var body: some View {
    let focus = flow.rows.first { $0.id == selected }
    let result = focus?.result ?? flow.total
    let count = result.allows + result.holds
    if flow.rows.isEmpty {
      Label(ui.text("이번 부팅 후 확인 요청 0건"), systemImage: "tray")
        .font(.callout.weight(.medium))
      Text(ui.text("AI가 보여도 요청 기록이 없으면 실행 전 확인 여부를 알 수 없습니다."))
        .font(.callout)
    } else {
      HStack {
        Text(focus?.title ?? ui.text("모든 도구")).fontWeight(.medium)
        Text(ui == .ko ? "확인 \(count)건" : "× \(count)")
        Spacer()
        if focus != nil {
          Button(ui.text("전체 보기")) { selected = nil }.buttonStyle(.link)
        } else {
          Text(ui.text("이번 부팅 누적")).foregroundStyle(.secondary)
        }
      }.font(.callout)
      HStack(spacing: 0) {
        VStack(spacing: 0) {
          ForEach(flow.rows) { row in
            let chosen = focus?.id == row.id
            Button {
              withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                selected = chosen ? nil : row.id
              }
            } label: {
              HStack(spacing: 3) {
                Text(row.title).lineLimit(1)
                Spacer(minLength: 0)
                Text("\(row.count)").fontWeight(.semibold)
              }.font(.callout).padding(.horizontal, 5).frame(width: 112, height: 25)
                .background(
                  chosen ? Color.accentColor.opacity(0.15) : .clear,
                  in: RoundedRectangle(cornerRadius: 5))
            }.buttonStyle(.plain)
              .help("이 도구만 보기 · 허용 \(row.result.allows)건 · 보류 \(row.result.holds)건")
              .accessibilityLabel(
                "\(row.title) · 허용 \(row.result.allows)건 · 보류 \(row.result.holds)건"
              )
              .accessibilityAddTraits(chosen ? .isSelected : [])
          }
        }
        Canvas { context, size in
          let step = size.height / CGFloat(flow.rows.count)
          let mid = size.height / 2
          for (i, row) in flow.rows.enumerated() where focus == nil || focus?.id == row.id {
            let origin = mid + (CGFloat(i) - CGFloat(flow.rows.count - 1) / 2) * min(25, step)
            for (value, offset, color) in [
              (row.result.allows, -15.0, allow), (row.result.holds, 15.0, hold),
            ] where value > 0 {
              var path = Path()
              path.move(to: CGPoint(x: 0, y: origin))
              path.addCurve(
                to: CGPoint(x: size.width, y: mid + offset),
                control1: CGPoint(x: size.width * 0.48, y: origin),
                control2: CGPoint(x: size.width * 0.52, y: mid + offset))
              let width = 1.5 + 7 * CGFloat(value) / CGFloat(max(1, count))
              context.stroke(path, with: .color(color.opacity(0.72)), lineWidth: width)
            }
          }
        }.frame(height: max(60, CGFloat(flow.rows.count) * 25)).accessibilityHidden(true)
        VStack(spacing: 0) {
          outcome(ui.text("허용"), result.allows, allow)
          outcome(ui.text("보류"), result.holds, hold)
        }
      }.monospacedDigit()
      if focus == nil || focus?.id == "claude" {
        if flow.rechecks.allows + flow.rechecks.holds > 0 {
          Text(
            ui != .ko
              ? "Claude · \(ui.text("자동 재확인")) · \(ui.text("허용")) \(flow.rechecks.allows) · \(ui.text("보류")) \(flow.rechecks.holds)"
              : "이 중 Claude 자동 재확인 후 허용 \(flow.rechecks.allows)건 · 보류 \(flow.rechecks.holds)건"
          )
          .font(.caption).monospacedDigit()
        }
        if focus?.id == "claude" && flow.repeats > 0 {
          Text(
            ui != .ko
              ? "\(flow.repeats) · " + ui.text("중복 제외 · 반복되면 Claude Code를 다시 여세요.")
              : "중복 추정 응답 \(flow.repeats)건은 제외했습니다. 반복되면 Claude Code를 다시 여세요."
          )
          .font(.caption).fixedSize(horizontal: false, vertical: true)
        }
      }
      if result.holds > 0 {
        Text(ui.text("보류된 요청은 도구가 다시 시도해야 합니다.")).font(.caption)
      }
    }
  }

  private func outcome(_ title: String, _ value: Int, _ tint: Color) -> some View {
    HStack(spacing: 6) {
      Circle().fill(value > 0 ? tint : .secondary.opacity(0.3)).frame(width: 7, height: 7)
      Text(title).font(.callout)
      Spacer(minLength: 0)
      Text("\(value)").font(.system(size: 15, weight: .semibold, design: .rounded))
    }.frame(width: ui == .ko ? 72 : 92, height: 30)
  }
}
