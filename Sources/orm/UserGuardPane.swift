import SwiftUI

extension GuardRecord {
  var workSummary: String {
    if allows == 0 && holds == 0 { return "확인한 작업 0건" }
    return "실행 허용 \(allows)건 · 보류 \(holds)건"
  }
}

struct CodexApprovalGuide: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("터미널에서 Codex를 쓰는 경우").font(.headline)
      Text("1. Mac의 터미널에서 codex를 실행하세요. 시작할 때 검토 화면이 뜨면 Review hooks를 선택하세요.")
      Text("2. 이미 Codex CLI를 열었다면 그 안에 /hooks를 입력하세요. PreToolUse를 선택하고 Enter를 누르세요.")
      Text(
        "3. Unnamed hook으로 보일 수 있습니다. 출처가 ~/.codex/hooks.json이고 명령이 사용 중인 Yeoyu.app을 가리키는지 확인하세요.")
      Text("하위 작업     protect codex-agent\n빌드·테스트   protect codex-build").font(
        .callout.monospaced())
      Text("검토가 필요한 항목만 각각 승인하세요. 다른 항목까지 함께 승인하지 마세요. 이미 승인했다면 다시 할 필요가 없습니다.")
      Divider()
      Text("IDE 내장 채팅은 별도로 동작합니다. CLI에서 승인해도 현재 채팅에 적용되는지는 확인할 수 없습니다.").font(.callout)
    }.fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
      .padding(18).frame(width: 390)
  }
}

struct UserGuardPane: View {
  @ObservedObject var m: Monitor
  @State private var installed = [GuardSource: String]()
  @State private var chosen = Set<GuardSource>()
  @State private var confirming = false
  @State private var batch: [GuardSource]?
  @State private var repairing: GuardSource?
  @State private var showCodexGuide = false
  @State private var remove: GuardSource?
  @State private var result = [GuardSource: String]()
  @State private var busy = false
  @State private var selectionHint = ""
  let refresh: Int
  var previewInstalled = Set<GuardSource>()
  var previewReview: ConnectionReview?

  private var content: some View {
    VStack(alignment: .leading, spacing: 14) {
      let review = ConnectionReview(statuses: installed)
      HStack {
        Text(
          review.pending.isEmpty || m.ui == .ko
            ? m.tr(review.heading) : m.tr("연결 확인 필요") + " · \(review.pending.count)"
        ).font(.title3.bold())
        Spacer()
        if review.updates.count > 1 {
          Button(
            m.ui == .ko
              ? "규칙 \(review.updates.count)개 함께 갱신…" : m.tr("규칙 갱신…") + " × \(review.updates.count)"
          ) { batch = review.updates }
          .disabled(busy || !m.scheduler.enabled)
        }
      }
      Text(
        review.pending.isEmpty
          ? m.tr("앱을 업데이트할 때마다 다시 설정할 필요는 없습니다. 변경이 필요하면 메인 화면에 표시됩니다.")
          : m.tr(review.detail)
      )
      .fixedSize(horizontal: false, vertical: true)
      VStack(spacing: 0) {
        ForEach(GuardSource.allCases, id: \.self) { source in
          if source != GuardSource.allCases.first { Divider() }
          row(source)
        }
      }.padding(.horizontal, 14).background(
        Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
      if installed.values.contains("installed") {
        Text(m.tr("이 Mac을 켠 뒤 확인한 작업 수입니다. 프로젝트별 설정도 포함됩니다. 0건이면 아직 확인 요청이 없었습니다."))
          .font(.callout).fixedSize(horizontal: false, vertical: true)
      } else if review.pending.isEmpty {
        Text(m.tr("선택 → 변경할 파일 확인 → 연결하기 → 도구 다시 열기")).font(.callout.bold())
      }

      Text(m.tr("설정은 새 세션부터 적용됩니다. 진행 중인 작업은 그대로 두세요. 프로젝트별 보호와 중복 연결하지 마세요."))
        .font(.callout).fixedSize(horizontal: false, vertical: true)
      if !selectionHint.isEmpty && chosen.isEmpty { Text(selectionHint).font(.callout) }
      HStack {
        Button(m.tr("설치된 도구 선택")) {
          chosen = Set(
            GuardSource.allCases.filter { source in
              guard installed[source] == "off", let tool = AgentTool(rawValue: source.rawValue)
              else { return false }
              return m.selection.paths[tool] != nil || tool.find() != nil
            })
          selectionHint = chosen.isEmpty ? m.tr("추가할 도구를 찾지 못했습니다. 사용할 도구를 직접 선택하세요.") : ""
        }.disabled(!installed.values.contains("off"))
        Spacer()
        if busy {
          ProgressView().controlSize(.small)
        } else if !chosen.isEmpty {
          Text(m.ui == .ko ? "\(chosen.count)개 선택" : "× \(chosen.count)").font(.callout)
        }
        Button(m.tr("선택한 도구 연결…")) { confirming = true }
          .buttonStyle(.borderedProminent).disabled(chosen.isEmpty || !m.scheduler.enabled)
      }.disabled(m.capture || busy)
    }
  }

  var body: some View {
    content.onAppear { reload() }.onChange(of: refresh) { _ in reload() }
      .alert(m.tr("선택한 도구의 사용자 설정에 추가할까요?"), isPresented: $confirming) {
        Button(m.tr("취소"), role: .cancel) {}
        Button(m.tr("연결하기")) { apply(chosen, enable: true) }
      } message: {
        Text(
          m.tr(
            "도구가 새 작업을 시작하기 전에 YEOYU에 실행 가능 여부를 묻습니다. 도구와 작업 종류만 전달합니다. 기존 설정을 유지하고 다음 파일에 확인 절차를 추가합니다."
          ) + "\n\n"
            + chosen.map { "~/" + $0.userFile }.sorted().joined(separator: "\n")
            + "\n\n" + m.tr("앱이 꺼져 있으면 요청을 통과시킵니다. 앱을 이동하거나 삭제하기 전에 여기에서 해제하세요."))
      }
      .alert(
        m.tr("이 도구들의 규칙을 갱신할까요?"),
        isPresented: Binding(get: { batch != nil }, set: { if !$0 { batch = nil } }),
        presenting: batch
      ) { targets in
        Button(m.tr("취소"), role: .cancel) {}
        Button(m.tr("규칙 갱신")) { apply(Set(targets), enable: true, repair: true) }
      } message: { targets in
        Text(batchMessage(targets))
      }
      .alert(
        m.tr("YEOYU 연결 설정을 변경할까요?"),
        isPresented: Binding(get: { repairing != nil }, set: { if !$0 { repairing = nil } }),
        presenting: repairing
      ) { source in
        Button(m.tr("취소"), role: .cancel) {}
        let moved = installed[source] == "moved"
        Button(moved ? m.tr("다시 연결") : m.tr("규칙 갱신")) {
          apply([source], enable: true, repair: !moved, relink: moved)
        }
      } message: { source in
        Text(ConnectionReview(statuses: installed).confirmation(source, ui: m.ui))
      }
      .alert(
        m.tr("사용자 단위 연결을 해제할까요?"),
        isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }),
        presenting: remove
      ) { source in
        Button(m.tr("취소"), role: .cancel) {}
        Button(m.tr("해제")) { apply([source], enable: false) }
      } message: { source in
        Text("~/" + source.userFile + "\n" + m.tr("설정이 달라졌다면 덮어쓰지 않습니다. 해제 후 도구를 다시 여세요."))
      }
  }

  private func batchMessage(_ targets: [GuardSource]) -> String {
    var message = targets.map { $0.title + " · ~/" + $0.userFile }.joined(separator: "\n")
    message += "\n\n" + m.tr("각 파일에서 YEOYU의 기존 검사만 교체합니다. 설정이 달라진 도구는 건너뜁니다.")
    if targets.contains(.claude) {
      message += " " + m.tr("Claude Code는 시작 예약이나 메모리 회복 중 최대 10초간 다시 확인합니다.")
    }
    return message + " " + m.tr("갱신 후 해당 도구를 다시 여세요.")
  }

  private func row(_ source: GuardSource) -> some View {
    let title = source == .agy ? "Antigravity" : source == .codex ? "Codex CLI" : source.title
    let status = installed[source]
    let record = m.scheduler.guardResults?[source.rawValue]
    let note =
      status == "repair"
      ? m.tr("중복 검사 발견")
      : status == "outdated"
        ? m.tr("이전 검사 규칙 사용 중")
        : status == "moved"
          ? m.tr("이전 앱 경로 사용 중")
          : status == "changed"
            ? m.tr("파일 변경 · 설정 확인 필요") : status == "installed" ? m.tr("설정 완료 · 최신") : m.tr("미설정")
    return VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 10) {
        if status == "off" {
          Toggle(
            "",
            isOn: Binding(
              get: { chosen.contains(source) },
              set: { on in
                if on { chosen.insert(source) } else { chosen.remove(source) }
              })
          ).labelsHidden().accessibilityLabel(title).disabled(m.capture || busy)
        } else {
          Image(systemName: status == "installed" ? "checkmark.circle" : "exclamationmark.triangle")
        }
        Text(title).fontWeight(.semibold)
        Text(note).font(.callout)
        Spacer()
        if status == "installed" {
          Text((record ?? GuardRecord()).workSummary).font(.callout).monospacedDigit()
        }
        if status == "repair" || status == "outdated" || status == "moved" {
          Button(status == "moved" ? m.tr("다시 연결…") : m.tr("규칙 갱신…")) { repairing = source }
            .controlSize(.small).buttonStyle(.borderedProminent)
            .disabled(m.capture || busy || !m.scheduler.enabled)
        }
        if status == "installed" || status == "moved" || status == "repair" || status == "outdated"
        {
          Button(m.tr("해제…")) { remove = source }.controlSize(.small).disabled(m.capture || busy)
        }
      }
      Text("~/" + source.userFile).font(.caption.monospaced()).textSelection(.enabled)
      if source == .codex
        && (status == "installed" || status == "outdated" || chosen.contains(.codex))
      {
        HStack {
          Text(m.tr("터미널에서 codex 실행 → Codex 안에서 /hooks")).textSelection(.enabled)
          Button(m.tr("승인 방법")) { showCodexGuide = true }
            .buttonStyle(.link).popover(isPresented: $showCodexGuide) { CodexApprovalGuide() }
        }.font(.callout)
        Text(m.tr("IDE 내장 채팅에는 이 명령을 입력하지 마세요.")).font(.callout)
      }
      if let message = result[source] { Text(message).font(.callout) }
    }.padding(.vertical, 10)
  }

  private func reload() {
    guard !busy else { return }
    chosen.removeAll()
    result = [:]
    selectionHint = ""
    if m.capture {
      installed =
        previewReview?.statuses
        ?? Dictionary(
          uniqueKeysWithValues: GuardSource.allCases.map {
            ($0, previewInstalled.contains($0) ? "installed" : "off")
          })
    } else {
      m.connectionReview = ConnectionReview.current()
      installed = m.connectionReview.statuses
    }
  }

  private func apply(
    _ sources: Set<GuardSource>, enable: Bool, repair: Bool = false, relink: Bool = false
  ) {
    guard !busy, !m.capture, !enable || m.scheduler.enabled else { return }
    busy = true
    DispatchQueue.global(qos: .userInitiated).async {
      var errors = [GuardSource: String]()
      for source in sources {
        do {
          try UserGuard(source: source).apply(enable: enable, repair: repair, relink: relink)
        } catch {
          errors[source] = "변경하지 못했습니다. 기존 파일과 권한을 확인하세요."
        }
      }
      let failures = errors
      DispatchQueue.main.async {
        busy = false
        reload()
        result = failures
        if enable {
          let names = GuardSource.allCases.filter { sources.contains($0) && failures[$0] == nil }
            .map(\.title).joined(separator: ", ")
          if !names.isEmpty { selectionHint = names + " 설정 저장됨 · 작업이 끝나면 도구를 다시 여세요." }
        }
      }
    }
  }
}
