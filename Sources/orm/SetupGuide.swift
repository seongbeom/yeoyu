import AppKit
import SwiftUI

struct Guide: View {
  @ObservedObject var m: Monitor
  @Environment(\.dismiss) var dismiss
  @State var copied = 0
  @State var page = -1
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("YEOYU · 도구 실행").font(.title2.weight(.semibold))
        Spacer()
        Manual.picker
      }
      Picker("", selection: $page) {
        Text("에이전트").tag(-1)
        Text("연결 진단").tag(4)
        Text("터미널 · IDE").tag(0)
        Text("테스트 · 배치").tag(1)
        Text("Orca").tag(3)
        Text("선택 연동").tag(2)
      }.labelsHidden().pickerStyle(.segmented)
      let cli = quote(binaryPath)
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if page == -1 {
            LaunchPane(selection: m.selection)
          } else if page == 4 {
            DiagnosticsPane(monitor: m)
          } else if page == 3 {
            OrcaPane(monitor: m)
          } else if page == 0 {
            Text("관찰은 앱을 열면 시작됩니다. 조절하려는 명령은 Terminal, iTerm 또는 IDE 셸에서 아래처럼 실행하세요.")
            row(19, "새 Bash·Zsh 작업 자동 대기 · 도구 이름을 바꿔 사용하세요", cli + " supervise -- claude")
            row(17, "이 터미널에서만 빌드 조절 · 새 셸은 exit로 종료", cli + " guard -- /bin/zsh -f")
            row(18, "연결 확인 · 현재 셸의 scoped 목록과 요청 수", cli + " doctor")
            row(1, "현재 여유와 대기 수 확인", cli + " check")
            row(
              13, "실행하지 않고 1 GiB 이상 예약 가능한지 확인", cli + " plan job --memory-mib 1024 -- /bin/sleep 5"
            )
            row(2, "시작 조절 · 예시의 /bin/sleep 5를 원하는 명령으로 교체", cli + " run -- /bin/sleep 5")
            row(3, "디스크 작업 · 혼잡할 때 시작 유예", cli + " run io -- /usr/bin/du -sh .")
            row(4, "에이전트에게 전달할 안내문", AgentAdvice.reduce.message)
            Text(
              "일반 명령의 내부 스레드는 변경하지 않습니다. 과부하 때는 직접 실행한 에이전트의 무거운 하위 작업도 우선순위를 낮춥니다. 메뉴 막대에서 이 기능을 끌 수 있습니다."
            )
          } else if page == 1 {
            Text("다음 배정 · 한 묶음이 끝나면 예약을 반환하고 Mac의 여유에 따라 다음 묶음의 동시 실행 수를 다시 정합니다.")
            row(
              5, "독립 명령 · 최대 2개씩",
              cli + " batch --max 2 -- /bin/echo A ::: /bin/echo B ::: /bin/echo C")
            row(19, "Swift · 빌드 성공 시에만 테스트 실행", cli + " chain -- swift build ::: swift test")
            row(15, "Swift · 프로젝트별 예약 및 컴파일 병렬도", cli + " build -- swift build")
            row(16, "Cargo · 같은 프로젝트 빌드는 순서대로", cli + " build -- cargo test")
            row(6, "Jest · 로컬 실행 파일에 --maxWorkers 지정", cli + " run jest --")
            row(7, "Playwright · 로컬 테스트에 --workers 지정", cli + " run playwright --")
            Text(
              "테스트 인자도 ::: 로 나눌 수 있습니다. 실행 중인 워커는 유지됩니다. 직접 연동하는 프로그램은 request로 예약하고, 작업 경계에서 renew UUID --boundary로 재배정한 뒤 release로 반환하세요."
            )
          } else {
            Text(
              "Claude Code의 시작 안내는 이번 세션에서 한 번 전달됩니다. 사전 보호는 에이전트 탭에서 별도로 선택하세요. 명령을 읽거나 변경하지 않습니다. 옵션 없이 새 세션을 열면 해제됩니다."
            )
            row(8, "Claude Code · 이번 세션만", "claude --settings \"$(" + cli + " claude-settings)\"")
            Text(
              "Codex는 시작·재개 안내와 하위 에이전트 보호 중 하나를 선택합니다. Git 루트에서 기존 .codex/hooks.json이 없을 때만 만듭니다. 검토 후 신뢰하세요. 공유 저장소에 올리지 마세요."
            )
            row(9, "Codex · 프로젝트 훅 미리보기", cli + " codex-hooks")
            row(10, "Codex · 새 프로젝트 훅 생성", cli + " codex-enable")
            row(11, "Codex · 변경되지 않은 원본만 보관 후 해제", cli + " codex-disable")
            Text(
              "Antigravity는 프로젝트 보호에서 시작 안내나 하위 작업 보호를 선택하세요. Gemini CLI는 시작 조절과 지원되는 셸 작업 대기가 가능합니다."
            )

          }
        }.frame(maxWidth: .infinity, alignment: .leading)
      }.frame(height: 404)
      HStack {
        Text("자동 조절을 끄면 예약한 자동 안내가 해제됩니다.").foregroundStyle(Color(nsColor: .secondaryLabelColor))
        Spacer()
        Button("닫기") { dismiss() }.keyboardShortcut(.defaultAction)
      }
    }.frame(width: 610).padding(24)
  }
  func row(_ n: Int, _ label: String, _ cmd: String) -> some View {
    HStack {
      VStack(alignment: .leading, spacing: 6) {
        Text(label).font(.headline)
        Text(cmd).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).lineLimit(2)
          .truncationMode(.middle)
      }
      Spacer()
      Button(copied == n ? "복사됨" : "복사") {
        NSPasteboard.general.prepareForNewContents(with: .currentHostOnly)
        NSPasteboard.general.setString(cmd, forType: .string)
        copied = n
      }
    }.padding(12).background(
      Color(nsColor: .windowBackgroundColor), in: RoundedRectangle(cornerRadius: 9))
  }
}

struct UpdateBanner: View {
  @ObservedObject var m: Monitor
  var body: some View {
    if let signal = m.updateSignal {
      HStack(spacing: 12) {
        Image(systemName: "arrow.down.circle.fill").font(.title2).foregroundStyle(
          Color.accentColor)
        VStack(alignment: .leading, spacing: 3) {
          Text(signal.title).font(.headline)
          Text(signal.detail(jobs: m.scheduler.pendingForUpdate)).font(.callout)
        }
        Spacer()
        if case .available = signal {
          Button("업데이트 확인…") { m.checkVersion?() }.disabled(m.checkVersion == nil)
        }
        Button("업데이트 설정") {
          m.settingsPage = .updates
          m.settings = .updates
        }
      }.padding(.horizontal, 22).padding(.vertical, 10)
        .background(Color.accentColor.opacity(0.09))
      Divider()
    }
  }
}
