# YEOYU 2.3.0 검증

macOS 15.5, Apple Silicon, Apple Swift 6.1.2, macOS 15.5 SDK에서 확인했습니다. 저장소 루트에서 실행하세요.

```sh
swift test -j 2
./build.sh
(cd dist && shasum -a 256 -c YEOYU-2.3.0.zip.sha256)
python3 Tests/distribution.py
python3 Tests/agents.py
python3 Tests/integration.py
```

| 검사 | 확인한 내용 |
| --- | --- |
| Swift 단위 테스트 32개 | 가상 압력 변화, 배정·회수·회복, 예측, 프로젝트 매핑, 늦게 도착한 Orca 응답 무시 |
| 배포 ZIP | 상대 링크, 고지·설명서, 양쪽 아키텍처 서명, 이동 후 실행, 경로·로그 제외 |
| 격리 실행 | 임시 HOME, 시스템 PATH, 네트워크와 외부 도구 차단, 앱 뷰 렌더링, 명령 인자 보존, 동시 명령과 후속 묶음, 기존 장부 호환 |
| 에이전트 | 가짜 실행 파일로 Codex·Claude·agy·Gemini 터미널 입출력과 종료, 프로젝트 훅 보호 확인 |
| 동시 요청 | 임시 장부의 두 세션에서 배정 수가 (2,0) → (0,0) → (0,1) → (2,1)로 변하는지 확인 |

선택 검사인 `python3 Tests/integration.py --tools`와 `python3 Tests/claude_offline.py`에는 로컬 패키지 캐시와 별도 도구가 필요합니다. Jest 29.7.0과 Playwright 1.63.0 테스트, 로컬 모의 응답을 사용한 Claude Code 훅을 확인했습니다. 실제 모델 호출이나 메시지 발송은 검사 범위에 없습니다.

Intel은 바이너리와 서명만 확인했습니다. 별도 Intel 기기 실행이나 공증 검증은 포함하지 않습니다. 배포 검사는 GUI 세션에서 앱 뷰를 별도로 렌더링합니다. 테스트 중 실행 중인 개발 앱을 종료하거나 두 번째 메뉴 막대 앱을 시작하지 않습니다.

빌드는 저장소에 포함된 PDF를 사용합니다. 같은 도구 버전에서 다른 경로에 소스를 복사하고 두 번 빌드한 뒤 ZIP의 SHA-256을 비교할 수 있습니다. PDF를 다시 인쇄하면 파일 메타데이터가 달라질 수 있습니다.
