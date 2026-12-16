# AI 개발 작업의 실행 제어 비교

2026-12-16 기준으로 공개 소스의 관련 부분과 YEOYU 2.7.0을 대조했습니다. 링크는 확인한 커밋에 고정했습니다. 다른 앱을 실행해 성능을 비교한 결과는 아닙니다.

| 프로젝트 | 확인한 구현 | YEOYU에서 지원하는 범위 | 남은 차이 |
| --- | --- | --- | --- |
| Guardian | [시스템 압력과 CPU 변화](https://github.com/jdetle/guardian/blob/9bf008a4a365292e7fe679af8f0e8b6d2d961810/app/Guardian/Features/SystemMonitor/SystemView.swift#L9-L64), [세션과 작업 대기열](https://github.com/jdetle/guardian/blob/9bf008a4a365292e7fe679af8f0e8b6d2d961810/app/Guardian/App/MenuBarView.swift#L42-L95) | 메뉴에 현재 판단과 원인, 대기 수를 표시하고 CPU·압력·스왑·동시 실행 목표의 변화를 함께 표시 | 별도 컨테이너 분석은 지원하지 않음. 사용자가 확인한 로컬 Orca 채팅에서 보류·재개 안내 가능 |
| Agent Meter | [프로세스별 물리 메모리와 CPU](https://github.com/deadblue22/agent-meter/blob/d1bfeeab1c9fa2b14670789aad2e5b461c34adc3/Sources/AgentMeter/Procs.swift#L8-L67), [세션 트리와 남은 프로세스](https://github.com/deadblue22/agent-meter/blob/d1bfeeab1c9fa2b14670789aad2e5b461c34adc3/Sources/AgentMeter/Report.swift#L18-L68) | 현재 계정의 트리와 프로젝트별 사용량, 물리 메모리 우선 표시, 미확인 항목은 RSS로 추정 | 대화 기록을 읽지 않으므로 종료한 세션과 남은 프로세스를 모두 연결할 수 없음 |
| Swarm Brake | [무거운 명령 구분](https://github.com/antivirusakash/swarm-brake/blob/8e67e61fd6cba9c7f70b0c7b79b1c26b6dd4234c/bin/swarm-brake#L155-L173), [메모리·부하·스왑·동시 작업 수 점검](https://github.com/antivirusakash/swarm-brake/blob/8e67e61fd6cba9c7f70b0c7b79b1c26b6dd4234c/bin/swarm-brake#L228-L253) | 사용자가 직접 요청한 CLI 작업만 대기·배정. 에이전트의 명령은 받지 않음 | 임의의 셸 스크립트를 분석해 영상 렌더링이나 브라우저 실행을 자동 선별하지 않음. 직접 연동해야 함 |
| AgentTaskScheduler | [예측 메모리·소요 시간·잠금·선행 작업](https://github.com/Natsuki-Kaede/AgentTaskScheduler/blob/91c75fa69afa6c5f1488ce52176cd9cb9abe24d3/src/app/scheduling.rs#L53-L130), [압력 감시](https://github.com/Natsuki-Kaede/AgentTaskScheduler/blob/91c75fa69afa6c5f1488ce52176cd9cb9abe24d3/src/app/pressure.rs#L48-L76) | 실측 RSS와 소요 시간 이력, 명시한 최소 예약량, 프로젝트 빌드 잠금, 성공 후 다음 단계를 요청하는 `chain` | 여러 선행 조건을 갖는 작업 그래프와 실행 중인 작업별 종료 시각 예측은 미지원 |

## YEOYU가 실제로 조절하는 시점

1. **작업 요청**에서 [빌드 형식](../Sources/orm/Builds.swift)을 구분하고 기존 작업과 최근 부하를 봅니다. 일반 터미널에서 이미 실행 중인 작업은 관찰합니다.
2. **시작 전**에 [배정기](../Sources/orm/Scheduler.swift)가 목표 동시 실행 수, 이미 배정한 수, 남은 메모리와 대기 순서를 계산합니다. 압력이 지속되면 새 요청을 보류할 수 있습니다.
3. **실행 중**인 작업은 강제 종료하지 않습니다. 한 묶음이 끝나면 예약량을 반환합니다. 다음 묶음을 시작할 때 워커 수를 다시 계산하고, 안정 상태가 이어지면 목표를 단계적으로 높입니다.
4. **화면 확인**은 [메뉴 요약](menu.png)과 [실시간 작업](sessions.png)에서 합니다. 한 빌드가 여러 칸을 쓸 수 있어 실행 건수와 배정 수가 다릅니다. YEOYU 2.9.0에서는 Mac의 빌드와 테스트를 메뉴에서 시작하고 조절 전후 사용량을 확인할 수 있습니다. Orca는 선택 연동입니다. 접수와 이행을 구분합니다.

비교한 네 프로젝트에서 설계 아이디어만 참고했습니다. 별도로 자동 업데이트에 사용한 Sparkle의 라이선스는 [배포 고지](../Packaging/OPEN-SOURCE.txt)에 명시했습니다.
