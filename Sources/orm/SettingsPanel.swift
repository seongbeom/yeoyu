import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
  case protection = "자동 조절"
  case tools = "도구 연결"
  case alerts = "알림과 기준"
  case cleanup = "폴더와 정리"
  case updates = "업데이트"
  var id: Self { self }
}

struct SettingsPanel: View {
  @ObservedObject var m: Monitor
  @ObservedObject var selection: LaunchSelection
  @ObservedObject var care: SessionCare
  @ObservedObject var growth: GrowthWatch
  @Environment(\.dismiss) var dismiss

  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text(m.tr("YEOYU 설정")).font(.title2.bold())
        Spacer()
        Picker(
          m.tr("언어"), selection: Binding(get: { m.languageChoice }, set: { m.selectLanguage($0) })
        ) {
          ForEach(InterfaceLanguage.allCases, id: \.self) { language in
            Text(language.title).tag(language)
          }
        }.fixedSize()
        Manual.picker(for: m.ui)
      }
      Picker(m.tr("설정 항목"), selection: $m.settingsPage) {
        ForEach(SettingsPage.allCases) { page in Text(m.tr(page.rawValue)).tag(page) }
      }.labelsHidden().pickerStyle(.segmented)
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          switch m.settingsPage {
          case .protection: protection
          case .tools: tools
          case .alerts: alerts
          case .cleanup: cleanup
          case .updates: updates
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 6).padding(
          .vertical, 2)
      }.id(m.settingsPage)
      Divider()
      HStack {
        Text(m.settingsPage == .tools ? m.tr("도구 설정은 다음 실행부터 적용됩니다.") : m.tr("변경한 설정은 바로 적용됩니다."))
          .font(
            .callout
          ).foregroundStyle(.secondary)
        Spacer()
        Button(m.tr("완료")) { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.padding(24).frame(width: 600, height: 554)
      .background(Color(nsColor: .windowBackgroundColor))
  }

  func section(_ title: String, _ body: String) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.headline)
      Text(body).fixedSize(horizontal: false, vertical: true).foregroundStyle(.secondary)
    }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
      .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
  }

  func option(_ title: String, _ body: String, _ value: Binding<Bool>) -> some View {
    HStack(spacing: 16) {
      VStack(alignment: .leading, spacing: 5) {
        Text(title).fontWeight(.medium)
        Text(body).font(.callout).foregroundStyle(.secondary).fixedSize(
          horizontal: false, vertical: true)
      }
      Spacer()
      HStack(spacing: 8) {
        Text(value.wrappedValue ? m.tr("켬") : m.tr("끔")).font(.callout.weight(.medium))
          .foregroundStyle(value.wrappedValue ? Color.accentColor : Color.secondary)
        Toggle(title, isOn: value).labelsHidden().toggleStyle(.switch)
      }.fixedSize()
    }.padding(.horizontal, 4)
  }

  @ViewBuilder var protection: some View {
    let state = m.scheduler
    let status =
      state.memoryHold
      ? m.ui.status(state.holdReason)
      : state.waiting > 0
        ? m.tr("새 작업 대기 중") : m.reliefStats.active > 0 ? m.tr("CPU 부하 완화 중") : m.tr("사용량 확인 중")
    section(
      state.enabled ? status : m.tr("사용량만 표시 중"),
      m.ui != .ko
        ? "AI \(m.watch.live) · \(m.tr("조절 후보")) \(m.reliefStats.eligibleWorkers ?? 0) · \(m.tr("CPU 완화")) \(m.reliefStats.active) · \(m.tr("대기")) \(state.waiting)"
        : "AI \(m.watch.live)개 감지  ·  조절 후보 \(m.reliefStats.eligibleWorkers ?? 0)개  ·  우선순위 낮춤 \(m.reliefStats.active)개  ·  시작 대기 \(state.waiting)건"
    )
    option(
      m.tr("자동 조절"), m.tr("CPU와 메모리가 부족하면 연결한 작업의 시작을 늦춥니다. 끄면 대기 중인 작업이 시작될 수 있습니다."),
      Binding(get: { state.enabled }, set: { m.refresh(enabled: $0) }))
    Divider()
    option(
      m.tr("실행 중인 AI 작업의 CPU 우선순위 낮추기"), m.tr("다른 앱이 CPU를 먼저 쓰도록 합니다. 부하가 줄면 원래 우선순위로 복원합니다."),
      Binding(get: { m.reliefEnabled }, set: m.setPriority)
    ).disabled(!state.enabled)
    Divider()
    let verified = state.shellConnections.confirmed
    section(
      m.ui != .ko
        ? m.tr("명령 실행 전 확인") + " · \(verified)"
        : verified > 0 ? "명령 실행 전 확인 · \(verified)개 세션" : "명령 실행 전 확인 0건",
      m.tr("자동 대기로 연 세션에서 확인한 횟수입니다. 시작 준비 작업도 포함됩니다. 일반 터미널의 AI 도구별 기록은 도구 연결에서 확인하세요."))
    Button(m.tr("도구 연결 설정 보기")) { m.settingsPage = .tools }.buttonStyle(.link)
  }

  @ViewBuilder var tools: some View {
    Button(m.tr("모든 프로젝트에서 실행 전 보호 설정…")) {
      m.afterSettings = { [weak m] in m?.connections = true }
      dismiss()
    }.buttonStyle(.borderedProminent).disabled(m.capture)
    section(
      m.tr("YEOYU에서 직접 여는 세션"), m.tr("아래 두 옵션은 다음에 ‘도구 실행’으로 여는 세션부터 적용됩니다. 명령 원문과 대화는 받지 않습니다."))
    option(
      m.tr("시작할 때 빌드 병렬도 조절"), m.tr("지원 도구가 동시에 처리할 작업 수를 정합니다. 사용자가 직접 지정한 값이 우선합니다."),
      $selection.workerDefaults)
    Divider()
    option(
      m.tr("새 셸 작업 자동 대기"),
      m.tr("연결한 Bash·Zsh가 최대 120초 기다립니다. 읽기 전용이면 자리를 예약하지 않고 여유만 확인합니다. 상태를 읽을 수 없으면 통과합니다."),
      $selection.guardShells)
    Picker(m.tr("다음 세션부터 대기할 작업"), selection: $selection.buildsOnly) {
      Text(m.tr("지원 빌드·테스트만")).tag(true)
      Text(m.tr("모든 셸 명령")).tag(false)
    }.disabled(!selection.guardShells)
    Text(m.tr("빌드만 선택하면 조회는 즉시 실행합니다. 직접 실행·별도 스크립트·절대 경로는 빠질 수 있습니다.")).font(.callout)
    Divider()
    Text(m.tr("이 Mac을 켠 뒤 확인한 AI 작업")).font(.headline)
    HStack {
      ForEach(GuardSource.allCases, id: \.rawValue) { source in
        let record = m.scheduler.guardResults?[source.rawValue]
        VStack(alignment: .leading, spacing: 4) {
          Text(source.title).fontWeight(.medium)
          Text(
            m.ui == .ko
              ? (record ?? GuardRecord()).workSummary
              : "\(m.tr("허용")) \(record?.allows ?? 0) · \(m.tr("보류")) \(record?.holds ?? 0)"
          ).monospacedDigit()
        }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
      }
    }.help(m.tr("연결한 도구에 YEOYU가 돌려준 응답입니다. 이전 버전의 공용 훅은 전체 집계에만 포함됩니다."))
    Divider()
    Text(m.tr("프로젝트와 세션별 기록도 포함합니다. 도구를 연결한 뒤 새로 열면 다음 작업부터 확인합니다."))
      .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    Button(m.tr("도구 실행 열기…")) {
      m.afterSettings = { [weak m] in m?.guide = true }
      dismiss()
    }
  }

  @ViewBuilder var alerts: some View {
    option(
      m.tr("macOS 알림 받기"), m.tr("기준을 계속 넘으면 한 번만 알립니다. 꺼도 앱에 주의가 표시됩니다."),
      Binding(get: { care.notifications }, set: care.setNotifications))
    if !care.message.isEmpty { Text(care.message).font(.callout) }
    HStack(alignment: .top, spacing: 16) {
      limits(m.tr("AI 한 세션 전체"), $m.rules.tree)
      limits(m.tr("프로세스 하나"), $m.rules.process)
    }
    Stepper(
      m.tr("폴더 증가량") + "  \(m.rules.tree.growth) MiB/min", value: $m.rules.tree.growth,
      in: 10...10000, step: 10)
    Text(m.tr("CPU 100%는 한 코어입니다. 이 기준은 주의 표시에 쓰이며 자동 조절의 기준과 별개입니다.")).font(.callout)
      .foregroundStyle(
        .secondary)
    Button(m.tr("이 Mac에 맞는 기본값 복원")) { m.rules = WatchRules() }
  }

  func limits(_ title: String, _ value: Binding<WatchLimits>) -> some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).font(.headline)
      Stepper("CPU  \(value.wrappedValue.cpu)%", value: value.cpu, in: 5...20000, step: 25)
      Stepper(m.tr("메모리") + "  \(value.wrappedValue.memory) GiB", value: value.memory, in: 1...1024)
      Stepper(
        m.tr("쓰기") + "  \(value.wrappedValue.write) MiB/s", value: value.write, in: 1...5000,
        step: 5)
      Stepper(
        m.tr("지속 시간") + "  \(value.wrappedValue.seconds) s", value: value.seconds, in: 3...300)
    }.frame(maxWidth: .infinity, alignment: .leading).padding(14).background(
      Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
  }

  @ViewBuilder var updates: some View {
    let version =
      Bundle.main.bundleIdentifier == "local.yeoyu.monitor"
      ? Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String : nil
    section(
      "YEOYU " + (version ?? m.tr("개발 버전")),
      m.tr("새 버전이 있으면 메인 화면에 안내가 뜨고 메뉴 막대에 ↑가 표시됩니다. 자동 확인은 선택 사항입니다."))
    if m.toggleInstaller != nil {
      option(
        m.tr("자동 다운로드 및 설치"), m.tr("서명을 확인한 뒤 작업이 없고 창을 사용하지 않을 때 앱을 다시 시작합니다."),
        Binding(get: { m.installUpdates }, set: { _ in m.toggleInstaller?() }))
      Divider()
    }
    if !m.installUpdates {
      option(
        m.tr("새 버전 알림만 받기"), m.tr("버전 번호와 변경 사항만 확인합니다. 다운로드와 설치는 직접 결정합니다."),
        Binding(get: { m.notifyUpdates }, set: { _ in m.toggleNotifier?() })
      ).disabled(m.toggleNotifier == nil)
    }
    Button(m.tr("지금 업데이트 확인…")) {
      m.afterSettings = m.checkVersion
      dismiss()
    }.disabled(m.checkVersion == nil)
  }

  @ViewBuilder var cleanup: some View {
    option(
      m.tr("이번 실행에서 모든 AI 프로젝트 폴더 측정"), m.tr("약 1분마다 의존성과 빌드 폴더 크기를 확인합니다. 프로젝트가 많으면 나누어 측정합니다."),
      Binding(get: { growth.all }, set: growth.setAll))
    Divider()
    section(
      m.tr("유휴 작업 정리 예약") + " \(care.cleanup.armed.count)",
      m.tr("에이전트 화면에서 선택한 세션만 적용합니다. 세션이 끝난 뒤 10분간 쉬는 작업에 60초 예고 후 종료를 요청합니다. 앱을 종료하면 예약이 사라집니다."))
    option(
      m.tr("자동 종료 일시 정지"), m.tr("모든 예약을 멈춥니다. 일시 정지 상태는 앱을 다시 열어도 유지됩니다."),
      Binding(get: { care.paused }, set: care.setPaused))
    if !care.cleanup.armed.isEmpty { Button(m.tr("모든 예약 취소")) { care.cancelAll() } }
    Divider()
    Text(m.tr("캐시와 워크트리 등록 정보는 정리 후보에서 직접 선택한 뒤 확인해야 휴지통으로 이동합니다.")).foregroundStyle(.secondary)
      .fixedSize(horizontal: false, vertical: true)
    if !care.log.isEmpty {
      Text(m.tr("최근 종료 요청")).font(.headline)
      ForEach(Array(care.log.enumerated()), id: \.offset) { _, line in Text(line).font(.callout) }
    }
  }
}
