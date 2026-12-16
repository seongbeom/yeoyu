# YEOYU · 여유

A local macOS menu bar app and CLI for scheduling builds, tests and coding agents around available CPU and memory. No account, daemon or cloud service required.

여러 프로젝트를 한꺼번에 열었을 때 어떤 작업이 Mac을 바쁘게 하는지 확인하세요. YEOYU는 연결한 작업의 메모리 사용량을 학습하고, 부하가 높아지면 다음 작업을 기다리게 합니다. 여유가 돌아오면 하나씩 다시 시작합니다.

[사용 설명서와 아키텍처 PDF](output/pdf/Yeoyu-Manual.pdf) · [명령과 선택 연동](docs/usage.md) · [검증 방법](docs/verification.md) · [MIT](LICENSE)

![프로젝트별 사용량과 다음 배치 대기를 보여 주는 YEOYU 화면](docs/sessions.png)

## 시작하기

**macOS 13 이상 · Apple Silicon 및 Intel**. 소스에서 빌드하려면 Xcode와 기본 명령행 도구가 필요합니다. 기존 YEOYU 또는 Orca Resources가 실행 중이면 메뉴 막대에서 먼저 종료하세요.

```sh
git clone https://github.com/seongbeom/yeoyu.git &&
cd yeoyu &&
./build.sh &&
open dist/Yeoyu/Yeoyu.app
```

앱을 열면 즉시 관찰을 시작합니다. 창을 닫아도 메뉴 막대에 **배정 수 / 목표 수**가 남습니다. **도구 실행 → 폴더 선택 → 실행**에서 설치된 에이전트를 열 수 있습니다. 각 도구의 로그인과 권한은 별도입니다.

ZIP을 전달받았다면 [설치·업데이트·제거 안내](Packaging/START-KO.txt)를 따르세요. 로컬 빌드는 ad hoc 서명입니다. Developer ID 서명과 Apple 공증은 없으며 다른 Mac의 보안 정책에 따라 실행이 제한될 수 있습니다. 보안 설정은 그대로 유지하세요.

## 어떤 작업을 조절하나요?

| 실행 방식 | 지원 범위 |
| --- | --- |
| 기존 프로세스 | 프로젝트·프로세스 트리별 관찰 |
| 앱에서 Codex, Claude Code, Antigravity(agy), Gemini CLI 열기 | 시작 시점 조절 후 약 10초 뒤 예약 반환, 이후 관찰 |
| `run --` | 일반 명령의 시작 시점 조절 |
| `batch`, Jest, Playwright | 묶음마다 배정 수 재계산 |
| Orca | [지시문 복사와 선택적 세션 대조](docs/orca.png). 채팅에 직접 붙여넣고 에이전트가 CLI로 실행할 때 적용 |

YEOYU는 실행 중인 사용자 작업을 강제 종료하지 않습니다. 훅은 선택 사항입니다. 기본 설정으로 에이전트 대화 안의 명령을 가로채지 않습니다.

```sh
./dist/Yeoyu/yeoyu check
./dist/Yeoyu/yeoyu plan batch --max 2
./dist/Yeoyu/yeoyu batch --max 2 -- /bin/echo A ::: /bin/echo B
```

## 구조와 개발

SwiftUI 앱과 CLI가 동일한 사용자별 장부를 잠깐씩 잠그고 측정과 배정을 처리합니다. 자식 프로세스가 실행되는 동안에는 잠금을 풀어 다른 터미널의 요청도 받습니다. 명령 원문, 환경, 프로젝트 경로는 장부에 기록하지 않습니다.

- [시스템 측정](Sources/Telemetry) → [중재와 저장](Sources/orm/Broker.swift) → [스케줄러](Sources/orm/Scheduler.swift)
- [실행 전 예상치와 배정 이력](docs/analysis.png) · [에이전트 실행 화면](docs/tools.png)
- [기여 안내](CONTRIBUTING.md) · [보안](SECURITY.md) · [참고한 오픈소스](Packaging/OPEN-SOURCE.txt)

제품 소개 페이지는 저장소 루트에서 `python3 -m http.server 4173 --bind 127.0.0.1 --directory docs`를 실행하고 [로컬 주소](http://127.0.0.1:4173/)를 여세요. 정적 페이지이며 표시되는 예시 수치는 시뮬레이션입니다.
