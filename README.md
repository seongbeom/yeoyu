# YEOYU · 여유

**한국어** · [English](README.en.md) · [日本語](README.ja.md) · [简体中文](README.zh-CN.md)

**Mac의 CPU와 메모리 여유에 맞춰 빌드, 테스트, 코딩 에이전트의 시작 시점을 조절하는 macOS 메뉴 막대 앱과 CLI입니다.**

여러 프로젝트 중 어떤 작업이 Mac을 바쁘게 하는지 확인하세요. YEOYU는 작업 종류별로 메모리 사용량을 학습하고, 부하가 높아지면 새 작업을 기다리게 합니다. 여유가 돌아오면 동시 실행 수를 조금씩 늘립니다. 계정, 별도 백그라운드 서비스, Orca 없이 이 Mac에서 동작합니다.

[제품 소개와 데모](https://seongbeom.github.io/yeoyu/) · [온라인 사용 설명서](https://seongbeom.github.io/yeoyu/manual.html)

![프로젝트별 CPU와 메모리 사용량, 다음 배치 대기를 보여 주는 YEOYU 예시 화면](docs/sessions.png)

## 시작하기

**macOS 13 이상 · Apple Silicon 및 Intel · MIT**

소스에서 빌드하려면 Xcode와 명령행 도구가 필요합니다. YEOYU 또는 Orca Resources가 이미 실행 중이면 메뉴 막대에서 먼저 종료하세요.

```sh
git clone https://github.com/seongbeom/yeoyu.git &&
cd yeoyu &&
./build.sh &&
open dist/Yeoyu/Yeoyu.app
```

앱을 열면 바로 관찰을 시작합니다. 창을 닫아도 메뉴 막대에서 **실행 또는 대기 건수**를 볼 수 있습니다. 앱을 종료해도 CLI는 계속 사용할 수 있습니다.

설치된 에이전트를 열려면 **도구 실행 → 폴더 선택 → 실행**을 누르세요. 도구를 찾지 못하면 **CLI 선택**에서 실행 파일을 지정하세요. 각 도구의 설치와 로그인은 별도입니다.

## 자동 조절 읽는 법

[메뉴 막대 요약](docs/menu.png)과 [어두운 모드](docs/menu-dark.png)에서 실행 중인 작업과 대기 이유를 확인하세요. **실시간 작업**과 **배정 분석**에서 열 제목을 누르면 정렬 순서가 바뀝니다.

동시 실행 목표는 기기와 부하에 따라 자동으로 정해집니다. 일반 명령은 하나로 세고 병렬 빌드는 워커 수만큼 셉니다. 부하가 두 번 연속 높으면 새 작업의 배정을 줄이고 기존 작업은 유지합니다. 세 번 연속 안정되면 한 번에 하나씩 늘립니다. [계산 기준](docs/usage.md#배정과-회복) · [오픈소스 구현 비교](docs/comparison.md)

## 설치와 업데이트

[공식 배포본](https://github.com/seongbeom/yeoyu/releases/latest)에서 일반 ZIP과 SHA-256을 받으세요. 메뉴의 **업데이트 확인** 또는 **자동 다운로드 및 설치**를 사용합니다. 자동 설치는 기본 꺼짐입니다. 켜면 Sparkle이 GitHub Pages에서 서명된 버전을 확인하고 새 앱을 내려받아 작업이 끝난 뒤 다시 엽니다. 2.5 이하에서 처음 전환할 때는 수동 설치가 필요합니다. Apple 공증은 없습니다. 기여 전에는 `./verify.sh`, 배포 전에는 `./verify.sh --release`를 실행합니다.

## 세션 빌드 조절

**도구 실행 → 세션 빌드 조절**을 켠 뒤 새로 실행하세요. **추가 도구**에서 OpenCode, GitHub Copilot, Aider, Cursor Agent(`cursor-agent`)도 열 수 있습니다. [연결 진단](docs/diagnostics.png)의 모의 검사는 경로와 배정 로직을 점검합니다. 실제 연결 여부는 해당 세션의 빌드 요청 수로 확인하세요.

Swift·Cargo의 `build`와 `test`, `cargo check`, npm·pnpm의 `run build`와 `run test`를 지원합니다. 추가 인자가 없는 Swift·Cargo에만 `-j`를 붙입니다. 같은 프로젝트의 동일 도구 계열은 순서대로 실행합니다. `chain`은 앞 단계가 성공해야 다음 단계를 요청합니다.

```sh
./dist/Yeoyu/yeoyu doctor --probe
./dist/Yeoyu/yeoyu plan build -- swift build
./dist/Yeoyu/yeoyu agent codex --auto-builds
```

선택한 세션의 PATH에만 임시 실행 파일을 추가합니다. 절대 경로, PATH를 초기화하는 셸, 지원하지 않는 형식은 빠질 수 있습니다. 세션을 끝내면 연결이 해제됩니다. 앱과 CLI 경로가 담긴 임시 파일은 비정상 종료 시 남을 수 있습니다. 빌드 예측에는 폴더의 파일시스템 식별값을 해시해 사용합니다. AI 질문은 이 Mac에만 복사하며 외부로 전송하지 않습니다.

## 어떤 작업을 조절하나요?

| 실행 방식 | YEOYU의 동작 |
| --- | --- |
| 평소처럼 프로세스 실행 | 프로젝트와 프로세스 트리별로 CPU와 메모리 사용량을 보여 줍니다. |
| 앱에서 Codex, Claude Code, Antigravity(`agy`), Gemini CLI 열기 | 여유가 생기면 새 Terminal 세션을 열고 약 10초 뒤 예약을 반환합니다. 이후에도 사용량을 관찰합니다. |
| `run --` | 명령의 시작 시점만 조절합니다. 내부 스레드 수는 명령에서 지정합니다. |
| `batch`, `run jest`, `run playwright` | 다음 묶음을 실행할 때마다 동시 실행 수를 다시 계산합니다. |
| [Orca](docs/orca.png) | 지시문을 복사해 채팅에 붙여넣습니다. 에이전트가 YEOYU를 통해 명령을 실행할 때 배정이 적용됩니다. |

YEOYU는 실행 중인 프로세스를 강제 종료하지 않습니다. 에이전트 대화 안에서 실행하는 모든 명령을 자동으로 가로채지도 않습니다.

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

- **Claude Code** · `"$yeoyu" agent claude --claude-hooks`를 쓰면 이번 세션에만 훅을 적용합니다. 일부 Jest·Playwright 명령에 대해 변경 승인을 요청할 수 있습니다. 다음에는 옵션을 빼고 실행하세요.
- **Codex와 Antigravity** · Git 루트에서 `"$yeoyu" codex-hooks` 또는 `"$yeoyu" agy-hooks`로 설정을 미리 확인하세요. 프로젝트 시작 안내는 `codex-enable` 또는 `agy-enable`로 켜고 `codex-disable` 또는 `agy-disable`로 해제합니다. 기존 파일은 유지합니다. 훅을 신뢰하기 전에 로컬 경로를 검토하고 설정과 백업은 저장소에 올리지 마세요.
- **Gemini CLI** · `"$yeoyu" agent gemini`로 시작 시점을 조절하고 이후 사용량을 관찰합니다.
- **Orca** · **도구 실행 → Orca → 지시문 복사**를 누르거나 `"$yeoyu" instructions`를 실행하세요. 설치 경로를 공유할 때만 `--local`을 붙이세요. 선택 기능인 세션 대조는 조회 전용입니다. YEOYU가 채팅에 메시지를 보내지는 않습니다.

</details>

<details>
<summary>로컬 ZIP 설치, 업데이트, 제거</summary>

빌드한 ZIP과 체크섬 파일을 전달받았다면 같은 폴더에 놓고 그 위치에서 `shasum -a 256 -c YEOYU-2.6.0.zip.sha256`을 실행하세요. 확인 후 압축을 풀고 `Yeoyu` 폴더 전체를 옮긴 뒤 `Yeoyu.app`을 엽니다. 같은 폴더에 CLI 링크 `yeoyu`와 `orm`이 있습니다.

로컬 빌드는 ad hoc 서명입니다. Developer ID 서명과 Apple 공증은 없어 다른 Mac에서 실행이 제한될 수 있습니다. 차단되면 보안 설정을 그대로 두고 승인된 배포본을 요청하세요.

수동 업데이트나 제거 전에는 작업이 끝날 때까지 기다리고, 기존 경로에서 선택 훅을 해제한 뒤 메뉴 막대에서 앱을 종료하세요. 업데이트하려면 폴더 전체를 교체하고, 제거하려면 휴지통으로 옮깁니다. 이전 버전과 공유 중인 `OrcaResources` 데이터는 보존하세요.

</details>

## 아키텍처와 개인정보

SwiftUI 앱과 CLI가 사용자별 장부를 공유합니다. 시스템을 측정하고 배정할 때만 잠깐 잠그고 작업이 실행되는 동안에는 잠금을 풉니다. 명령 원문, 인자, 환경 변수, 프로젝트 경로는 장부에 저장하지 않습니다. `report`는 시각과 수치를 확인한 뒤 공유하세요. `status`와 `sessions`에는 식별자가 포함됩니다.

[시스템 측정](Sources/Telemetry) → [중재와 저장](Sources/orm/Broker.swift) → [스케줄러](Sources/orm/Scheduler.swift)

<details>
<summary>빌드 검증과 제품 소개 페이지 미리보기</summary>

빌드한 뒤 저장소 루트에서 다음 검사를 실행하세요.

```sh
swift test -j 2
python3 Tests/distribution.py
python3 Tests/agents.py
python3 Tests/builds.py
python3 Tests/integration.py
```

`python3 -m http.server 4173 --bind 127.0.0.1 --directory docs`를 실행하고 [로컬 미리보기](http://127.0.0.1:4173/)를 여세요. 체험 화면의 예시 수치는 시뮬레이션입니다.

</details>

[배정 예측](docs/analysis.png) · [에이전트 실행 화면](docs/tools.png) · [기여 안내](CONTRIBUTING.md#한국어) · [보안](SECURITY.md#한국어) · [MIT 라이선스](LICENSE)

상세 자료 · [CLI 사용 안내](docs/usage.md) · [사용 설명서와 아키텍처 PDF](output/pdf/Yeoyu-Manual.pdf) · [검증 기록](docs/verification.md) · [ZIP 설치 안내](Packaging/START-KO.txt) · [참고한 오픈소스](Packaging/OPEN-SOURCE.txt)
