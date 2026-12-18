# YEOYU 변경 기록

[한국어 안내](README.md) · [English](#english) · [공개 버전 목록](https://github.com/seongbeom/yeoyu/releases)

## 2.19.0 · 일일 리포트

- 메인 → 리포트 또는 메뉴 막대 우클릭 → 일일 리포트에서 최근 7일을 확인합니다. 시간대별 부하와 도구별 통과·보류 건수, 관리 작업의 대기 시간을 보여 줍니다.
- 우선순위 조절 직전과 약 15초 후의 CPU·여유 메모리를 비교합니다. Mac 전체 측정값에는 다른 작업의 영향도 포함됩니다.
- 명령이나 프로젝트 이름을 저장하지 않습니다. 숫자 집계는 이 Mac에만 보관합니다.

### English

Open Reports from the main window or right-click the menu bar graph. Compare hourly pressure, per-tool checks, managed wait time and readings before and after priority adjustments. Seven days of numeric summaries stay on this Mac. Changes reflect all activity on the Mac.

## 2.18.4 · 연결 경고 개선

- Claude Code·Codex·Antigravity에서 다른 설정을 저장하거나 JSON 서식을 바꿔도 현재 앱의 최신 규칙이 일치하면 연결 상태를 유지합니다. 업데이트 후 다시 연결할 필요가 없습니다.
- 연결 해제 시 나중에 추가한 설정을 보존합니다. 규칙이 중복되거나 바뀐 경우에는 덮어쓰지 않습니다.

### English

Unrelated edits and formatting changes no longer trigger a warning for intact current Claude Code, Codex and Antigravity rules. Disconnect keeps later edits. Duplicate or modified rules are left untouched.

## 2.18.3 · 언어 선택과 빌드 검사 개선

- 설정에서 macOS 자동 선택과 한국어·영어·일본어·중국어 간체를 지원합니다. 일부 상세 진단과 CLI 출력은 한국어입니다.
- 중첩 셸과 명령 치환 안의 빌드를 검사합니다. 예시를 출력하는 명령은 그대로 통과시킵니다.

- 메인 화면에서 도구별 연결 문제를 안내합니다. 사용자가 파일 목록을 검토하면 이전 규칙을 함께 갱신할 수 있습니다. Homebrew에서 새로 연결할 때는 버전 교체 후에도 유효한 경로를 확인합니다.
- Claude Code, Codex CLI, agy, omp의 사용자 연결에서 모노레포·Gradle·Docker 빌드를 더 많이 인식합니다. 단순 도움말과 버전 조회, 인용된 예시 명령은 건너뜁니다.
- 새 선별 방식은 기존 사용자의 설정 파일을 자동 변경하지 않습니다. **연결 확인 → 규칙 갱신** 후 도구를 다시 여세요. 변경할 규칙이 없으면 별도 승인이 필요 없습니다.
- Claude 자동 재확인 이후의 허용·보류 건수를 전체 응답의 일부로 표시합니다. 실행 완료 여부는 수집하지 않습니다.
- [이전 버전 점검과 복구 안내](docs/usability-review-2.18.2.md)

**검증 한계** · 이 버전의 CPU 우선순위 조절 코드는 이전 버전과 같습니다. 실제 Mac에서 기본값 복원과 연결 해제 후 복원은 통과했습니다. [GitHub의 macOS 후보 검사](https://github.com/seongbeom/yeoyu/actions/runs/50059492702)에서는 복원 검사가 실패했습니다. 해당 환경의 원인은 확인 중입니다. 사전 빌드 앱은 Apple 공증을 받지 않았습니다.

### English

Choose a language in Settings or follow macOS. Core screens support Korean, English, Japanese and Simplified Chinese. Some diagnostics and CLI output remain in Korean. Updated checks detect nested builds and skip printed examples. If Home flags a connection, review the affected rules once and reopen the tool. Updating the app does not edit your tool settings.

The priority controller is unchanged. Priority restoration passed on the physical test Mac but failed on the hosted macOS candidate runner. The cause is unresolved. The app is not notarized by Apple.

## 2.18.2 · Claude Code 빌드 대기와 메모리 회복 개선

- 메모리 주의 상태에서 순간적인 CPU 상승 때문에 빌드가 계속 보류되는 문제를 완화했습니다.
- Claude Code는 시작 예약과 메모리 회복 중 최대 10초간 자동으로 다시 확인합니다. 위험 상태에서는 계속 보류합니다.
- 기존 사용자는 AI 도구 연결 → 모든 프로젝트 → 규칙 갱신을 승인하고 도구를 다시 여세요. 앱 업데이트만으로 사용자 설정이 바뀌지 않습니다.
- 환경 변수와 프로젝트 옵션이 붙은 빌드 감지, 인용문·주석 구분, 시작 예약 중 업데이트 대기와 상태 파일 검사를 개선했습니다.

- 한국어·영어·일본어·중국어 간체로 된 웹 매뉴얼과 PDF를 제공합니다. 앱의 사용 설명서 메뉴에서도 언어를 선택할 수 있습니다.
- 기존 Claude 세션에서 같은 시작 요청의 보류가 반복되면, 각 검사에 현재의 판단을 돌려주고 추정 중복 응답은 별도로 집계합니다. 도구에 명령을 다시 보내거나 위험한 작업을 자동 허용하지 않습니다.
- [선택형 로컬 관찰 도구](Tools/README.md)를 추가했습니다. 앱을 설치해도 이 도구는 자동으로 실행되지 않습니다.

**English** · Claude Code rechecks temporary start reservations and memory recovery for up to 10 seconds. Existing users should approve **규칙 갱신** under **AI 도구 연결 → 모든 프로젝트**, then reopen the tool. Critical pressure still blocks heavy work.

## 2.18.1 · Claude Code의 반복 거절 수정

Claude Code가 한 번의 셸 요청에 여러 규칙을 실행하면 먼저 통과한 검사가 뒤따른 검사를 막는 문제가 있었습니다. 새 연결은 빌드·테스트 여부를 로컬 셸에서 한 번만 확인합니다. 환경 변수가 앞에 온 Vite 빌드도 선별합니다. 사용자의 명령과 프롬프트는 YEOYU에 보내지 않습니다.

Claude Code를 이미 연결했다면 **AI 도구 연결 → 모든 프로젝트 → 중복 검사 수정**이 표시되는지 확인하세요. 표시되면 수정을 승인하고 Claude Code를 다시 여세요. 다른 사용자 설정은 유지합니다.

기존 세션의 짧은 중복 호출은 동일한 호스트 프로세스와 시작 시각을 기준으로 제한적으로 묶습니다. 명령을 식별하지 않기 때문에 기존 세션에서 0.4초 안에 시작한 서로 다른 호출이 묶이거나 늦은 중복 호출은 거절될 수 있습니다. 정확한 적용을 위해 도구를 다시 여세요. 위험한 메모리 압력에서는 계속 새 작업을 보류합니다.

**English** · A single host-side Bash check prevents one Claude Code request from reserving a slot and then blocking itself. Approve **중복 검사 수정** if shown and reopen Claude Code. Existing sessions have a limited timing-based fallback. The app updater does not rewrite your settings.

## 2.18.0 · 여러 AI가 같은 Mac에서 일할 때

메뉴 막대의 그래프를 우클릭하거나 메인 상단에서 **AI 도구 연결**을 누르면 바로 설정할 수 있습니다. 설정을 저장하면 **설정 완료**가 표시됩니다. 이 Mac을 켠 뒤 확인한 작업이 없으면 **확인한 작업 0건**, 작업을 확인한 뒤에는 **실행 허용**과 **보류** 건수를 표시합니다.

**2.18.0** · macOS 13 이상 · Apple Silicon과 Intel · [2.9.0 공개판](https://github.com/seongbeom/yeoyu/releases/tag/v2.9.0) 이후의 변경 사항입니다. Homebrew 소스 설치와 [ZIP 다운로드](https://github.com/seongbeom/yeoyu/releases/tag/v2.18.0)를 지원합니다. ZIP판에서 자동 설치를 켠 사용자는 서명된 업데이트를 받을 수 있습니다.

### 업데이트 안내와 팀 설치

메뉴 막대 ↑와 메인 배너에서 새 버전을 확인하세요. ZIP판에서 자동 설치를 켜면 작업이 끝나기를 기다리는 동안에도 이유가 표시됩니다. 팀용 Homebrew판은 [로컬 소스 번들](Packaging/TEAM.md)로 배포하며 새 버전 알림과 수동 교체를 지원합니다.

### 처음 열면

메뉴 막대의 그래프를 한 번 누르면 메인이 열립니다. 어느 AI가 CPU와 메모리를 쓰는지 정렬하고, 세션을 눌러 사용량 추세와 자식 프로세스를 확인하세요. 부하가 계속되면 YEOYU가 조건에 맞는 빌드·테스트의 CPU 우선순위를 낮추고 안정되면 하나씩 되돌립니다. 작업을 마치는 데 시간이 더 걸릴 수 있습니다.

메인 화면의 **실행 전 확인**에서 도구별 허용과 보류를 선으로 표시합니다. 도구를 선택하면 해당 도구의 응답만 볼 수 있습니다. [실제 Mac에서의 관찰 결과](docs/verification.md)와 소개 페이지의 가상 작업 흐름은 구분해서 표시했습니다.

### 새 빌드가 겹치기 전에

1. **메인 → AI 도구 연결 → 모든 프로젝트**에서 Claude Code, Codex, Antigravity(agy), omp 중 사용할 도구를 고릅니다.
2. 변경할 사용자 설정을 확인한 뒤 **선택한 도구 연결**을 누릅니다. 터미널의 Codex CLI에서는 **Review hooks** 또는 `/hooks` → **PreToolUse**에서 출처와 명령을 확인한 항목만 승인하세요. IDE 내장 채팅에는 이 명령을 입력하지 마세요.
3. 도구를 다시 열고 평소처럼 작업합니다. **실행 전 확인**에서 최근 확인 결과와 사유를 확인하세요. 세션이 목록에 보이는 것만으로는 연결을 확인할 수 없습니다.

![도구를 선택하고 변경할 설정을 확인하는 화면](docs/user-guard.png)

| 사용 상황 | 메모리나 CPU가 부족할 때 |
| --- | --- |
| 앱만 실행 | 실행 중인 일부 하위 작업의 CPU 우선순위를 조절합니다. 새 명령을 막지 않습니다. |
| 모든 프로젝트에서 연결 | 도구가 지원하는 새 하위 작업과 지정된 빌드·테스트를 거절하고 이유를 돌려줍니다. 여유가 생기면 도구가 다시 요청해야 합니다. |
| 새 세션에서 자동 대기 | 연결된 Bash·Zsh 작업이 최대 120초 기다립니다. 여유가 돌아오면 실행하고 시간이 초과되면 시작하지 않습니다. 가벼운 명령도 기다릴 수 있습니다. |

### 이번에 더 달라진 점

- 메모리 증가 속도와 스왑 변화, 작업 종류별 사용 이력을 반영합니다. 한 세션의 사용량이 줄어도 다른 세션의 급증을 확인합니다.
- 연결된 작업들이 시작 가능 수를 공유합니다. 세션별 우선순위와 예산을 정하고, 실제 대기·우선순위 변경·병렬도 축소를 구분해 볼 수 있습니다.
- 에이전트가 종료된 뒤에도 남아 있는 프로세스와 수신 포트를 확인할 수 있습니다. 알림과 유휴 정리는 직접 켜야 합니다.

### 확인한 범위

- **실제 Mac에서 10분 관찰** · 61개 표본에서 세션 수 중앙값은 39개였습니다. 시작 때 이미 조절 중인 작업 1개가 있었고, 추가로 4건의 우선순위를 낮췄습니다. 2건을 복원했고 3건은 자연 종료했습니다. 이때 사용자 훅은 꺼져 있었습니다.
- **격리된 연결 시험** · 실제 CLI 4개와 Terminal, iTerm2, IntelliJ IDEA, Android Studio의 Zsh 초기화 스크립트 4개를 조합했습니다. 모의 메모리 압력에서 16가지 조합 모두 시험용 `npm test`를 거절했습니다. 정상 상태에서는 네 도구에서 안전한 대체 명령의 실행을 확인했습니다. IDE 전체 화면이나 원격 환경 시험은 포함하지 않았습니다.
- **대기 비용** · 소형 시험 작업 2개를 순차 실행할 때 두 작업의 최대 합산 RSS가 93.7 MiB에서 47.4 MiB로 낮아졌고 완료 시간은 0.84초에서 1.28초로 늘었습니다. 이 수치로 실제 Mac 전체의 메모리 절감량을 추정할 수 없습니다.

[검증 방법과 측정값](docs/verification.md) · [수동 연결과 해제](docs/usage.md#모든-프로젝트에서-실행-전-보호)

### 설치와 업데이트 시 주의할 점

- 전달받은 일반 ZIP과 SHA-256을 [설치 안내](Packaging/START-KO.txt)에 따라 확인하세요. 이 빌드는 ad hoc 서명이며 Developer ID 서명과 Apple 공증이 없습니다. 다른 Mac에서 실행이 차단되면 보안 설정을 유지하세요.
- 기존 작업이 끝나면 이전 앱에서 사용자 연결과 선택 훅을 해제하고 앱을 종료하세요. 압축을 푼 `Yeoyu` 폴더 전체를 고정된 위치에 둔 뒤 `Yeoyu.app`을 열고 다시 연결하세요. 이전 버전으로 돌아갈 때도 같은 순서를 따릅니다. 연결 이후 설정 파일을 직접 수정했다면 자동 해제가 파일을 덮어쓰지 않습니다.
- 기존 세션이나 기본 사용자 설정을 읽지 않는 원격·격리 환경에는 연결이 적용되지 않을 수 있습니다. 인식하지 못한 명령이나 상태를 읽을 수 없는 요청은 통과할 수 있습니다. 이미 할당된 메모리를 강제로 회수하지 않습니다.
- YEOYU의 실행 전 판단에는 도구와 작업 종류를 사용합니다. 명령 원문은 해당 도구 쪽에서 분류하며 YEOYU에 전달하지 않습니다. Orca 채팅 안내는 별도 선택 기능입니다.

### English

**2.18.0, changes since 2.9.0.** Open the menu bar graph to inspect CPU and memory by session. Sustained pressure can lower the priority of eligible build and test workers. YEOYU restores priority as pressure eases. It does not reclaim allocated memory.

To check new work in your usual terminal or IDE, opt in under **메인 → AI 도구 연결 → 모든 프로젝트**. Review the user settings for Claude Code, Codex, Antigravity or omp. In terminal-based Codex CLI, open **Review hooks** or `/hooks` → **PreToolUse** and approve only verified entries. Skip this step in built-in IDE chat. Restart the tool. New sessions using the default local profile can reject selected builds, tests and subagent requests. The tool must retry. A separate guarded Bash or Zsh session can wait up to 120 seconds and proceed when capacity returns.

Disconnect before moving, replacing or removing the app. This ad hoc build is not Apple notarized and may be blocked on another Mac. [Installation and limits](README.en.md) · [Published versions](https://github.com/seongbeom/yeoyu/releases)
