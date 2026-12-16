import SwiftUI

struct TableOrder<Field: Equatable> {
  var field: Field
  var ascending = false

  mutating func select(_ next: Field, text: Bool = false) {
    ascending = next == field ? !ascending : text
    field = next
  }

  // Missing samples go last in both directions. Ties use a stable identity
  // so rows do not jump when the OS returns a different process order.
  func before<T: Comparable>(_ a: T?, _ b: T?, tie: Bool) -> Bool {
    guard let a, let b else { return a == b ? tie : a != nil }
    if a == b { return tie }
    return ascending ? a < b : a > b
  }

  func name(_ a: String, _ b: String, tie: Bool) -> Bool {
    let result = a.localizedStandardCompare(b)
    if result == .orderedSame { return tie }
    return result == (ascending ? .orderedAscending : .orderedDescending)
  }
}

struct SortTitle<Field: Equatable>: View {
  let label: String
  let field: Field
  @Binding var order: TableOrder<Field>
  var text = false

  init(_ label: String, _ field: Field, _ order: Binding<TableOrder<Field>>, text: Bool = false) {
    self.label = label
    self.field = field
    _order = order
    self.text = text
  }

  var body: some View {
    let chosen = field == order.field
    Button {
      order.select(field, text: text)
    } label: {
      HStack(spacing: 3) {
        Text(label).lineLimit(1).fontWeight(chosen ? .semibold : .medium)
        Image(
          systemName: chosen
            ? (order.ascending ? "chevron.up" : "chevron.down") : "chevron.up.chevron.down"
        )
        .font(.system(size: 9, weight: .semibold))
      }.foregroundStyle(chosen ? Color.primary : Color.secondary)
        .frame(minHeight: 22).contentShape(Rectangle())
    }.buttonStyle(.plain)
      .accessibilityValue(chosen ? (order.ascending ? "오름차순" : "내림차순") : "정렬 안 함")
      .help(label + " 정렬 · 다시 누르면 순서가 바뀝니다.")
  }
}

enum ProcessField { case name, mode, count, cpu, memory }
enum PredictionField { case name, grant, memory, samples }
enum DiskField { case name, size, delta, links }
enum SessionField { case name, requests }

extension Group {
  var rowTitle: String { projectKey == nil ? name : link.project }
}

extension TableOrder where Field == ProcessField {
  func precedes(_ a: Group, _ b: Group) -> Bool {
    let tie = a.id.pid < b.id.pid
    switch field {
    case .name: return name(a.rowTitle, b.rowTitle, tie: tie)
    case .mode: return name(a.mode, b.mode, tie: tie)
    case .count: return before(a.count, b.count, tie: tie)
    case .cpu: return before(a.cpu, b.cpu, tie: tie)
    case .memory: return before(a.displayMemory, b.displayMemory, tie: tie)
    }
  }
}

extension Forecast {
  var title: String {
    switch kind {
    case .batch: return "병렬 명령"
    case .job: return "일반 명령"
    case .io: return "디스크 I/O"
    case .jest: return "Jest"
    case .playwright: return "Playwright"
    case .manual: return "직접 요청"
    }
  }
}

extension TableOrder where Field == PredictionField {
  func precedes(_ a: Forecast, _ b: Forecast) -> Bool {
    let tie = a.kind.rawValue < b.kind.rawValue
    switch field {
    case .name: return name(a.title, b.title, tie: tie)
    case .grant: return before(a.wouldGrant, b.wouldGrant, tie: tie)
    case .memory: return before(a.estimateMiB, b.estimateMiB, tie: tie)
    case .samples: return before(a.recentSamples, b.recentSamples, tie: tie)
    }
  }
}
