# YEOYU · 여유 — Mac용 AI 에이전트 자원 모니터

**한국어** · [English](README.en.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md)

**여러 AI가 일해도 Mac에는 여유를.**

YEOYU는 Claude Code, Codex CLI, Antigravity(agy), omp 등 여러 AI를 함께 쓰는 개발자를 위한 무료 오픈소스 macOS 메뉴 막대 앱입니다. 세션별 CPU와 메모리를 보여주고, 과부하가 이어지면 일부 빌드와 테스트의 CPU 우선순위를 낮춥니다.

macOS 13+ · Apple Silicon & Intel · MIT · [제품 소개](https://seongbeom.github.io/yeoyu/) · [매뉴얼](https://seongbeom.github.io/yeoyu/manual.html) · [릴리즈 노트](CHANGELOG.md) · [ZIP 2.19.0](https://github.com/seongbeom/yeoyu/releases/tag/v2.19.0)

Claude Code를 이미 연결했다면 **AI 도구 연결 → 모든 프로젝트 → 규칙 갱신**이 표시되는지 확인하세요. 표시되면 수정을 승인하고 Claude Code를 다시 여세요. 다른 사용자 설정은 유지합니다. Claude Code는 일시적인 시작 예약이나 메모리 회복 중 최대 10초간 다시 확인합니다.

**사용 설명서와 아키텍처** · [한국어](https://seongbeom.github.io/yeoyu/manual.html) · [English](https://seongbeom.github.io/yeoyu/manual.en.html) · [日本語](https://seongbeom.github.io/yeoyu/manual.ja.html) · [简体中文](https://seongbeom.github.io/yeoyu/manual.zh-CN.html)

**언어 설정** — 메인 화면 오른쪽 위 톱니바퀴 → **언어**에서 한국어, 영어, 일본어, 중국어 간체 중 하나를 고릅니다. 기본값 **macOS · Auto**는 앱 시작 시 시스템의 선호 언어 순서를 따릅니다. 메뉴, 메인 화면, 설정, 연결 안내에 적용되며 일부 상세 진단과 CLI 출력은 한국어입니다.

## Homebrew · 설치

Homebrew와 Xcode 15 이상이 필요합니다. 이 Mac에서 소스를 빌드한 뒤 메뉴 막대 앱을 엽니다.

```sh
brew tap seongbeom/yeoyu https://github.com/seongbeom/yeoyu.git &&
brew install --formula seongbeom/yeoyu/yeoyu &&
open "$(brew --prefix yeoyu)/Yeoyu.app"
```

**Homebrew update** · `brew update && brew upgrade seongbeom/yeoyu/yeoyu`

## YEOYU 2.19.0 · 여유

메인 → 리포트에서 최근 7일의 작업 보류, 우선순위 조절, CPU·메모리 변화를 확인하세요.  [일일 리포트 예시](docs/daily.png)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/sessions-dark.png">
  <img src="docs/sessions.png" alt="AI별 CPU·메모리, 대기 이유와 조절 전후 변화를 보여 주는 YEOYU 예시 화면">
</picture>

**메인 화면**에서 도구별 선을 누르면 이번 부팅의 허용·보류 건수를 볼 수 있습니다. **설정 → 업데이트**에서 알림을 켜면 새 버전을 발견했을 때 메뉴 막대에 ↑와 메인 화면에 안내가 표시됩니다. 아래 2.19.0은 설명용 가상 버전입니다.

<details>
<summary>메인 화면의 새 버전 안내와 업데이트 설정</summary>

![메인 화면의 새 버전 안내와 업데이트 설정](docs/update-available.png)
![메인 화면의 새 버전 안내와 업데이트 설정 · 2.19.0](docs/update-ready.png)

</details>

## 메모리가 부족할 때 세 작업은 어떻게 달라지나요?

![Claude 빌드의 우선순위 하향, Codex CLI의 새 테스트 보류, 연결된 Zsh 작업의 자동 대기 예시](docs/flow-ko.png)

**실행 중인 빌드**는 계속됩니다. **연결된 AI**가 보낸 새 요청이 보류되면 해당 도구가 다시 요청해야 합니다. **자동 대기 셸**은 최대 120초 동안 여유가 생기면 스스로 시작합니다. 메인 화면의 **실행 전 확인**에서 도구 이름을 누르면 허용·보류 횟수를 볼 수 있습니다. 이 횟수는 명령의 실제 실행 여부와 다릅니다.

[실측과 한계](docs/verification.md) · [도구별 연결과 해제](docs/usage.md) · [English](README.en.md)

## 설치만 하면 어디까지 되나요?

| 원하는 동작 | 처음 한 번 할 일 | 부하가 높을 때 |
| --- | --- | --- |
| 실행 중인 작업 조절 | `Yeoyu.app` 열기 | AI가 실행한 일부 빌드·테스트의 CPU 우선순위를 낮춥니다. 안정되면 하나씩 복원합니다. |
| 평소 쓰던 터미널·IDE에서 새 작업 확인 | **메인 → AI 도구 연결 → 모든 프로젝트** | 지원하는 새 하위 작업과 지정 빌드·테스트를 거절합니다. 도구가 다시 요청해야 합니다. |
| 여유가 생길 때까지 자동 대기 | **메인 → AI 도구 연결 → 새 세션** | 연결된 Bash·Zsh 작업이 최대 120초 기다립니다. 시간이 초과되면 시작하지 않습니다. |

**메뉴 막대의 그래프를 한 번 누르면 메인이 열립니다.** 우클릭하면 빠른 메뉴가 열립니다. **실행 전 확인**에서 도구별 최근 확인 결과와 보류 이유를 확인하세요. 감지된 세션 수는 보호된 작업 수와 다릅니다.

### 평소 쓰는 도구 연결하기

1. **메뉴 막대 그래프 우클릭 → AI 도구 연결…** 또는 메인 상단의 **AI 도구 연결**을 누르세요. [모든 프로젝트](docs/user-guard.png)에서 **설치된 도구 선택**을 누르세요. 사용할 도구(Claude Code, Codex, Antigravity, omp)만 체크한 뒤 **선택한 도구 연결…**을 누르세요.
2. 프로젝트별 보호를 쓰고 있다면 먼저 해제해 중복을 피하세요. 사용자 설정에 추가할 훅 또는 확장을 확인하고 **연결하기**를 누르세요.
3. 도구를 다시 여세요. 기본 사용자 설정을 읽는 새 로컬 세션부터 적용됩니다. 앱을 이동하거나 지우기 전에는 같은 화면에서 해제하세요.

**터미널에서 Codex CLI를 쓰는 경우** · `codex` 실행 → 시작할 때 **Review hooks** 선택 또는 Codex CLI 안에서 `/hooks` 입력 → **PreToolUse**. **Unnamed hook**으로 보일 수 있습니다. [출처와 명령을 확인](docs/codex-approval.png)한 뒤 필요한 항목만 승인하세요. IDE 내장 채팅만 쓴다면 이 단계를 건너뛰세요. CLI에서 승인해도 내장 채팅에 적용되는지는 별도로 확인해야 합니다.

**설정 완료**는 설정이 저장됐다는 뜻입니다. **확인한 작업 0건**이면 이 Mac을 켠 뒤 해당 도구에서 확인 요청이 없었습니다. 작업이 들어오면 실행 허용과 보류 건수가 표시됩니다. [화면 예시](docs/guard-status.png)

이미 열린 세션과 인식하지 못한 스크립트는 실행 전 확인을 건너뛸 수 있습니다. 사용 중인 메모리를 강제로 회수하지 않으며 작업이 더 오래 걸릴 수 있습니다. [보호 범위와 해제](docs/usage.md#모든-프로젝트에서-실행-전-보호) · [검증 기록](docs/verification.md) · [도구 비교](docs/comparison.md)

## Claude Code는 어떻게 YEOYU와 연결되나요?

**Claude Code가 작업 직전에 YEOYU를 호출합니다.** 연결은 한 번 승인하고, 그다음부터는 해당 설정을 읽는 새 로컬 Claude Code 세션에서 자동으로 동작합니다. Claude 웹 채팅이나 모든 IDE 채팅이 이 설정을 읽는 것은 아닙니다.

### 처음 한 번

1. 앱을 계속 사용할 위치에 두세요. **메인 → AI 도구 연결 → 모든 프로젝트 → Claude Code → 선택한 도구 연결…**에서 변경될 파일을 확인하세요.
2. **연결하기**를 승인하면 YEOYU가 `~/.claude/settings.json`의 `hooks.PreToolUse`에 규칙을 추가합니다. 이 파일은 해당 Mac 사용자에게 적용됩니다. 프로젝트마다 설정하거나 Claude에 별도로 프롬프트를 보낼 필요가 없습니다.
3. Claude Code를 새로 열고, 신뢰하는 프로젝트에서 평소 하던 테스트를 한 번 요청하세요. 메인 오른쪽 **실행 전 확인**에서 Claude Code의 허용 또는 보류 건수가 늘었는지 확인하세요.

### 예를 들어 Claude가 npm test를 실행한다면

```mermaid
flowchart TD
  C["Claude Code가 작업을 계획"] --> F{"Claude의 실행 전 규칙과 일치?"}
  F -->|"파일 조회 등"| L["기존 권한 절차대로 진행"]
  F -->|"지정 빌드·테스트 또는 하위 에이전트"| Y["YEOYU가 Mac의 여유 확인"]
  Y -->|"여유 있음"| L
  Y -->|"과부하"| H["이번 요청 보류 · 원인과 재시도 시간 전달"]
  H -.->|"도구가 다시 요청할 경우"| F
```

| Claude Code가 하려는 일 | Claude가 로컬에서 실행하는 확인 명령 | 결과 |
| --- | --- | --- |
| 코드 읽기, `pwd` 등 | 해당 규칙 없음 | 기존 권한 절차 유지 |
| `npm test`, `swift build`, `cargo test` 등 | `orm protect claude-build` | 새 빌드·테스트를 시작해도 되는지 확인 |
| 하위 에이전트 생성 (`Agent`, `Task`) | `orm protect claude-agent` | 추가 작업 시작 전 확인 |

`orm`은 YEOYU 앱 안의 실행 파일입니다. Claude가 실행한 로컬 셸에서 `plutil`과 `grep`으로 빌드 여부를 한 번 확인하고 고정된 작업 종류로 호출합니다. 이 연결에서는 표준 입력을 `/dev/null`로 닫아 YEOYU에 명령 원문, 프롬프트, 도구 입력 JSON을 전달하지 않습니다. 환경 변수나 대화 내용을 수집하지 않습니다.

**과부하일 때** YEOYU는 해당 요청에만 `deny`와 이유, 재시도 권장 시간을 돌려줍니다. 이미 실행 중인 작업은 계속됩니다. Claude가 스스로 재시도할지는 보장되지 않습니다. 최대 120초 기다렸다가 자동으로 시작하려면 **AI 도구 연결 → 새 세션 → 자동 대기로 열기**를 사용하세요.

**한 번 요청했는데 보류가 수십 건씩 늘어나나요?** [이전 Claude 연결의 규칙 갱신](docs/usage.md)을 확인하세요.

**어디까지 확인할 수 있나요?** 허용은 YEOYU가 시작을 막지 않았다는 뜻입니다. Claude의 자체 권한 확인과 명령의 성공 여부는 별개입니다. 앱이 꺼졌거나 자동 조절이 꺼졌거나 최신 측정이 12초 이상 오래됐으면 이 규칙은 작업을 막지 않습니다. 사용자 지정 스크립트와 원격 환경은 대상에서 빠질 수 있습니다.

**해제하려면** 앱을 옮기거나 지우기 전에 **AI 도구 연결 → 모든 프로젝트 → Claude Code → 해제…**를 누르고 Claude Code를 새로 여세요. 연결 후 사용자가 설정을 수정했다면 자동으로 덮어쓰지 않습니다. [설정 충돌과 확인 방법](docs/usage.md#claude-code-연결-확인)도 참고하세요.

[Claude Code 공식 훅 문서](https://code.claude.com/docs/en/hooks) · [등록 규칙과 지원 명령](Sources/orm/UserGuard.swift) · [자원 판단 조건](Sources/orm/ResourcePolicy.swift) · [실제 CLI 검증](docs/verification.md)

## 설치와 업데이트

| 설치 경로 | 업데이트 알림 | 새 버전 설치 |
| --- | --- | --- |
| Homebrew 소스 빌드 | 설정에서 선택 | `brew update && brew upgrade seongbeom/yeoyu/yeoyu` |
| ZIP 앱 | 설정에서 선택 | 서명된 후속 버전이 공개되면 자동 설치 가능 |

Homebrew판은 앱 내 자동 설치를 사용하지 않습니다. 로컬 팀 번들로 설치한 경우 [이전 탭 제거 안내](Packaging/TEAM.md)를 확인한 뒤 공개판으로 전환하세요.

[GitHub Releases](https://github.com/seongbeom/yeoyu/releases/tag/v2.19.0)에서 일반 ZIP과 체크섬을 받을 수 있습니다. 일반 ZIP과 같은 버전의 체크섬을 확인하고, 압축을 푼 `Yeoyu` 폴더 전체를 옮긴 뒤 `Yeoyu.app`을 여세요. 이 빌드는 Developer ID 서명과 Apple 공증이 없어 다른 Mac에서 차단될 수 있습니다. 보안 설정은 유지하세요.

자동 설치는 기본으로 꺼져 있습니다. 켜면 Sparkle이 GitHub Pages의 서명된 피드에서 공개된 업데이트를 확인합니다. 2.5 이하에서 처음 전환할 때는 수동 설치가 필요합니다. [설치·업데이트·제거 안내](Packaging/START-KO.txt)

### 소스에서 빌드하기

Xcode와 명령행 도구가 필요합니다. 아래 명령은 GitHub의 기본 브랜치를 받습니다. 이미 소스를 받았다면 해당 폴더에서 마지막 두 줄만 실행하세요. 기존 앱은 먼저 종료하세요.

```sh
git clone https://github.com/seongbeom/yeoyu.git &&
cd yeoyu &&
./build.sh &&
open dist/Yeoyu/Yeoyu.app
```

기여 전에는 `./verify.sh`, 배포 전에는 `./verify.sh --release`를 실행합니다.

## 자동 조절 확인하기

**메인 → AI**에서 CPU·메모리·조절 상태로 정렬하세요. 행을 누르면 사용량 추세와 상위 프로세스가 나타납니다. **자동 조절 기록**에는 우선순위 변경, 대기 후 배정, 병렬도 축소가 따로 표시됩니다. [도구별 응답](docs/connections.png) · [설정](docs/settings.png) · [메뉴 막대](docs/menu.png)

**에이전트** 탭에서는 수신 포트와 부모 종료 후 남은 프로세스를 확인할 수 있습니다. 우선순위 조절은 메뉴 막대에서 끌 수 있습니다. 알림과 유휴 정리는 직접 켜야 합니다. [세션 예산과 자동 조절](docs/usage.md#설정-한눈에-보기)

동시 실행 목표는 기기와 부하에 따라 자동으로 정해집니다. 일반 명령은 하나로 세고 병렬 빌드는 워커 수만큼 셉니다. 부하가 두 번 연속 높으면 새 작업의 배정을 줄이고 기존 작업은 유지합니다. 세 번 연속 안정되면 한 번에 하나씩 늘립니다. [계산 기준](docs/usage.md#배정과-회복) · [오픈소스 구현 비교](docs/comparison.md)

## 앱에서 바로 빌드하기

1. 메뉴 막대나 첫 화면에서 **빌드 · 테스트**를 누릅니다.
2. 신뢰하는 프로젝트 폴더를 선택합니다. YEOYU가 Package.swift, Cargo.toml, package.json을 찾아 해당 도구의 작업 목록을 보여줍니다.
3. 원하는 작업을 선택하고 **Terminal에서 실행**을 누릅니다. Swift와 Cargo는 시작 시점과 병렬도를, npm과 pnpm은 시작 시점을 조절합니다. 프로젝트 스크립트가 실행될 수 있습니다. 필요한 개발 도구는 미리 설치하세요.

대시보드에서 CPU와 메모리를 가장 많이 쓰는 개발 작업을 누르면 해당 프로세스 트리가 열립니다. 새 작업을 기다리게 하거나 병렬도를 제한하면 Mac 전체의 CPU와 여유 메모리를 약 15초 전후로 비교합니다. 각 시점의 세 번 측정한 평균이며 다른 앱의 변화도 포함합니다. 화면의 수치는 예시 데이터입니다.

| 메뉴 막대 | 의미 |
| --- | --- |
| CPU 42% | 이 Mac 전체의 CPU 사용률입니다. |
| 대기 1 | 연결한 요청 1건이 자원을 기다립니다. 메뉴에 대기 시간이 표시됩니다. |
| 실행 2 | 연결 작업 2건이 시작됐습니다. |
| 보류 요청 | 선택 연동에서 안내를 접수했습니다. 실제 이행은 에이전트가 결정합니다. |

## 어떤 작업을 조절하나요?

| 실행 방식 | YEOYU의 동작 |
| --- | --- |
| **빌드 · 테스트** | 프로젝트별 메모리 사용량을 학습합니다. 같은 프로젝트의 같은 도구 계열 빌드는 순서대로 시작합니다. |
| 평소처럼 프로세스 실행 | 프로젝트와 프로세스 트리별로 CPU와 메모리 사용량을 보여 줍니다. |
| 앱에서 Codex, Claude Code, Antigravity(`agy`), Gemini CLI 열기 | 여유가 생기면 새 Terminal 세션을 열고 약 10초 뒤 예약을 반환합니다. 이후에도 사용량을 관찰합니다. |
| `run --` | 명령의 시작 시점만 조절합니다. 내부 스레드 수는 명령에서 지정합니다. |
| `batch`, `run jest`, `run playwright` | 다음 묶음을 실행할 때마다 동시 실행 수를 다시 계산합니다. |
| [Orca](docs/orca.png) | 에이전트에게 작업량 조절 요청 |

YEOYU는 실행 중인 프로세스를 강제 종료하지 않습니다. 에이전트의 명령을 가로채거나 변경하지 않습니다.

## CLI 사용해 보기

빌드한 뒤 저장소 루트에서 배정 예측을 확인하고, 가벼운 명령 세 개를 최대 두 개씩 실행해 보세요.

```sh
yeoyu="$PWD/dist/Yeoyu/yeoyu"
"$yeoyu" check
"$yeoyu" plan batch --max 2
"$yeoyu" batch --max 2 -- /bin/echo A ::: /bin/echo B ::: /bin/echo C
"$yeoyu" history
```

`plan`은 실제 작업을 시작하지 않고 배정량을 예측합니다. `wouldGrant`가 0이면 `reason`과 `queuePosition`을 확인하세요. 기본 대기 한도는 묶음당 120초입니다.

[디스크 화면](docs/disk.png)은 메뉴 막대 → 디스크 사용량 열기에서 엽니다. **작업 분석**을 누르면 연결된 프로젝트와 Git 워크트리를 크기순으로 봅니다. **폴더 선택**으로 한 저장소를 측정하거나 `yeoyu disk --worktrees .`로 경로 없는 JSON을 확인하세요. 같은 범위에서 **다시 측정**하면 변화량이 표시됩니다. 공유 폴더는 한 번만 계산합니다. 연결 미확인은 삭제 가능하다는 뜻이 아닙니다. Mac의 여유가 5 GiB 미만일 때 자동 조절은 새로 연결된 빌드를 한 번에 하나씩 배정합니다.

<details>
<summary>내 프로젝트에서 빌드와 테스트 실행하기</summary>

같은 셸에서 작업할 프로젝트로 이동하세요. 사용하는 도구에 맞는 예시를 골라 경로를 바꾸면 됩니다.

```sh
"$yeoyu" run -- swift build -j 2
"$yeoyu" run jest -- src/a.test.js ::: src/b.test.js
"$yeoyu" run playwright -- tests/a.spec.ts ::: tests/b.spec.ts
```

실행 파일과 인자를 나눠 전달하고 독립적인 묶음은 `:::`로 구분합니다. Jest와 Playwright는 프로젝트의 `node_modules/.bin`에 있는 실행 파일을 사용합니다. YEOYU가 묶음마다 워커 수를 정하므로 중첩 예약이나 충돌하는 병렬도 옵션은 피하세요.

</details>

<details>
<summary>에이전트 연결과 해제</summary>

이미 열린 Claude Code는 **에이전트 → 프로젝트 보호 설정…**에서 Git 루트를 확인하고 프로젝트 보호를 켜세요. `/hooks`에서 적용 여부를 확인합니다. 한 번만 쓰려면 **도구 실행 → Claude Code → 플러그인 → 실행**을 선택하세요. YEOYU로 연 Node·Python 도구는 실행 기록과 대조해 표시합니다.

**새 세션 → 자동 대기로 열기**를 누르면 선택한 프로젝트에서 같은 도구를 새 Terminal 세션으로 엽니다. 기존 작업과 설정 파일을 유지합니다. 연결이 확인된 Bash·Zsh 작업만 기다렸다가 자동으로 시작합니다.

**메인 → AI 도구 연결 → 프로젝트 추가**에서 신뢰하는 Git 폴더와 도구를 선택하세요. 실행 중인 세션이 없어도 **Git 폴더 추가**로 지정할 수 있습니다. Claude Code는 지정 빌드·테스트와 하위 작업을, Codex·agy는 하위 작업을 확인합니다. Codex·agy의 모든 셸까지 포함하는 옵션은 조회도 보류합니다. 도구에서 검토한 뒤 새 세션을 여세요. 기존 설정은 그대로 둡니다.

**에이전트 → 세션 예산**에서 우선 또는 백그라운드를 선택할 수 있습니다. 메인에서 가장 큰 세션과 실제 대기 수를 확인하세요. 연결이 없으면 앱은 임의의 외부 명령을 차단하지 못합니다.

실행 전 보호와 CLI가 같은 예산을 사용합니다. 보호를 통과한 작업은 최대 4초 동안 실행 자리 하나와 768 MiB를 예약합니다. 이 예약은 실제 메모리 사용량의 상한이 아닙니다.

- `"$yeoyu" agent claude --plugin` · `"$yeoyu" claude-protect-enable` / `"$yeoyu" claude-protect-disable`
- **Claude Code** · `"$yeoyu" agent claude --claude-hooks` · 이번 세션에 시작 안내만 보냅니다. 명령 실행 전 훅은 사용하지 않습니다.
- **Codex와 Antigravity** · Git 루트에서 `"$yeoyu" codex-hooks` 또는 `"$yeoyu" agy-hooks`로 설정을 미리 확인하세요. 프로젝트 시작 안내는 `codex-enable` 또는 `agy-enable`로 켜고 `codex-disable` 또는 `agy-disable`로 해제합니다. 기존 파일은 유지합니다. 훅을 신뢰하기 전에 로컬 경로를 검토하고 설정과 백업은 저장소에 올리지 마세요.
- **Gemini CLI** · `"$yeoyu" agent gemini`로 시작 시점을 조절하고 이후 사용량을 관찰합니다.
- **Orca** · [자동 안내](docs/usage.md#기존-orca-채팅에-안내하기) 또는 개별 채팅을 선택합니다. 자동 안내는 부하가 큰 도구와 채팅의 작업 폴더가 일치하고 대상이 한 곳으로 좁혀질 때만 동작합니다. 모델 이용료가 들 수 있으며 메뉴에서 끌 수 있습니다.

</details>

<details>
<summary>로컬 ZIP 설치, 업데이트, 제거</summary>

빌드한 ZIP과 체크섬 파일을 전달받았다면 같은 폴더에 놓고 그 위치에서 `shasum -a 256 -c YEOYU-2.19.0.zip.sha256`을 실행하세요. 확인 후 압축을 풀고 `Yeoyu` 폴더 전체를 옮긴 뒤 `Yeoyu.app`을 엽니다. 같은 폴더에 CLI 링크 `yeoyu`와 `orm`이 있습니다.

로컬 빌드는 ad hoc 서명입니다. Developer ID 서명과 Apple 공증은 없어 다른 Mac에서 실행이 제한될 수 있습니다. 차단되면 보안 설정을 그대로 두고 승인된 배포본을 요청하세요.

수동 업데이트나 제거 전에는 작업이 끝날 때까지 기다리고, 기존 경로에서 선택 훅을 해제한 뒤 메뉴 막대에서 앱을 종료하세요. 업데이트하려면 폴더 전체를 교체하고, 제거하려면 휴지통으로 옮깁니다. 이전 버전과 공유 중인 `OrcaResources` 데이터는 보존하세요.

</details>

## 아키텍처와 개인정보

SwiftUI 앱과 CLI가 사용자별 장부를 공유합니다. 시스템을 측정하고 배정할 때만 잠깐 잠그고 작업이 실행되는 동안에는 잠금을 풉니다. 명령 원문, 인자, 환경 변수, 프로젝트 경로는 장부에 저장하지 않습니다. `report`는 시각과 수치를 확인한 뒤 공유하세요. `status`와 `sessions`에는 식별자가 포함됩니다.

[시스템 측정](Sources/Telemetry) → [중재와 저장](Sources/orm/Broker.swift) → [스케줄러](Sources/orm/Scheduler.swift)

[프로세스 관계 확인](Sources/orm/AgentWatch.swift) → [우선순위 변경과 복원](Sources/orm/LiveRelief.swift) · [새 하위 작업의 시작 판단](Sources/orm/ResourcePolicy.swift)

별도 권한 없이 같은 사용자의 작업만 조절합니다. 앱이 종료되거나 응답이 끊기면 보조 프로세스가 우선순위 복원을 시도합니다. 사전 보호는 도구가 전달한 작업 종류로 판단합니다. 재시도는 도구가 결정합니다.

<details>
<summary>빌드 검증과 제품 소개 페이지 미리보기</summary>

빌드한 뒤 저장소 루트에서 다음 검사를 실행하세요.

```sh
swift test -j 2
python3 Tests/distribution.py
python3 Tests/agents.py
python3 Tests/builds.py
python3 Tests/effect.py
python3 Tests/integration.py
```

`python3 -m http.server 4173 --bind 127.0.0.1 --directory docs`를 실행하고 [로컬 미리보기](http://127.0.0.1:4173/)를 여세요. 체험 화면의 예시 수치는 시뮬레이션입니다.

</details>

[배정 예측](docs/analysis.png) · [에이전트 실행 화면](docs/tools.png) · [기여 안내](CONTRIBUTING.md#한국어) · [보안](SECURITY.md#한국어) · [MIT 라이선스](LICENSE)

상세 자료 · [CLI 사용 안내](docs/usage.md) · [사용 설명서와 아키텍처 PDF](output/pdf/Yeoyu-Manual.pdf) · [검증 기록](docs/verification.md) · [ZIP 설치 안내](Packaging/START-KO.txt) · [참고한 오픈소스](Packaging/OPEN-SOURCE.txt)
