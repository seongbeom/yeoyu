import SwiftUI

struct ConnectionReview: Equatable {
  var statuses = [GuardSource: String]()

  static func current() -> Self {
    Self(
      statuses: Dictionary(
        uniqueKeysWithValues: GuardSource.allCases.map {
          ($0, UserGuard(source: $0).status())
        }))
  }

  var pending: [GuardSource] {
    GuardSource.allCases.filter { source in
      guard let value = statuses[source] else { return false }
      return ["repair", "outdated", "moved", "changed"].contains(value)
    }
  }

  var updates: [GuardSource] {
    pending.filter { statuses[$0] == "outdated" || statuses[$0] == "repair" }
  }

  var heading: String {
    if !pending.isEmpty { return "연결을 확인할 도구 \(pending.count)개" }
    return statuses.values.contains("installed") ? "연결 설정이 최신입니다" : "평소 사용하는 도구를 선택하세요"
  }

  var title: String {
    let names = pending.map { $0 == .agy ? "Antigravity" : $0.title }.joined(separator: ", ")
    return names + " · 연결 확인 필요"
  }

  var detail: String {
    if statuses.values.contains("moved") {
      return "이전 앱을 가리키는 연결이 있습니다. 새 작업을 확인할 수 있도록 다시 연결하세요."
    }
    if statuses.values.contains("changed") {
      return "YEOYU 규칙을 확인할 수 없습니다. 연결 확인에서 해당 도구의 파일을 살펴보세요. 설정은 그대로 두었습니다."
    }
    if statuses[.claude] == "repair" {
      return "Claude Code가 같은 작업을 여러 번 검사할 수 있습니다. 규칙을 한 개로 합치세요."
    }
    return "새 검사 방식이 있습니다. 해당 도구의 규칙만 한 번 갱신하면 됩니다."
  }

  func confirmation(_ source: GuardSource, ui: InterfaceLanguage = .ko) -> String {
    var lines = ["~/" + source.userFile]
    if statuses[source] == "moved" {
      lines.append(ui.text("이전 앱 대신 다음 경로로 연결합니다.") + "\n" + UserGuard.registrationPath(binaryPath))
    }
    lines.append(ui.text("YEOYU가 등록한 부분만 교체합니다. 도구 안에서 빌드와 테스트를 선별합니다."))
    if source == .claude {
      lines.append(ui.text("시작 예약이나 메모리 회복 중에는 최대 10초간 다시 확인합니다."))
    }
    lines.append(ui.text("설정 후 도구를 다시 여세요."))
    return lines.joined(separator: "\n\n")
  }
}

struct ConnectionBanner: View {
  @ObservedObject var m: Monitor

  var body: some View {
    let review = m.connectionReview
    if !review.pending.isEmpty {
      HStack(spacing: 12) {
        Image(systemName: "link").font(.title2)
        VStack(alignment: .leading, spacing: 3) {
          Text(m.ui.status(review.title)).font(.headline)
          Text(m.tr(review.detail)).font(.callout)
        }
        Spacer()
        Button(m.tr("연결 확인…")) { m.showConnections() }.buttonStyle(.borderedProminent)
      }.padding(.horizontal, 22).padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.08))
      Divider()
    }
  }
}
