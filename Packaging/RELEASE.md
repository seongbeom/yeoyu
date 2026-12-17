# YEOYU 배포 절차

## 커밋과 버전

- 한 커밋에 한 가지 사용자 문제와 회귀 테스트를 담습니다. 제목은 동사로 시작하고, 재현 조건과 검증 명령을 본문에 적습니다. 기기 경로, 로그, 설정과 서명 키는 커밋하지 않습니다.
- 앱 동작이나 번들을 바꾸면 수정 커밋만 올리고 끝내지 않습니다. 배포 커밋에서 버전, 빌드 번호, 변경 기록, 네 언어 README와 설명서, 두 홈페이지, 업데이트 안내와 Homebrew 해시를 맞춥니다. 단순 문서 정정은 별도로 커밋할 수 있습니다.
- 호환되는 수정은 패치, 새 기능은 마이너, 호환성을 깨는 변경은 메이저 버전을 올립니다. macOS 빌드 번호는 매번 증가합니다. 공개한 태그와 자산은 덮어쓰지 않습니다.
- 개발 중 공유가 필요하면 작업 브랜치를 사용합니다. release/로 시작하는 브랜치에서는 후보 빌드와 이전 연결 규칙 복원 검사를 실행합니다. 공개용 main에는 검증한 배포 커밋을 반영합니다.

## Mac에서 준비

Info.plist와 사용자 문서 및 docs/update.json을 먼저 수정합니다. CHANGELOG.md의 해당 버전 제목은 두 개의 # 뒤에 버전과 제목을 씁니다. 이 절이 GitHub 릴리스 본문이 됩니다. 이전 버전의 검증 기록과 이전 훅 테스트용 고정 해시는 유지합니다.

```sh
./Packaging/manual.sh
YEOYU_BUILD_JOBS=1 ./verify.sh --release
python3 Packaging/brew-tap.py --release
python3 Packaging/sign_release.py
python3 Packaging/release.py check
```

통합 ZIP을 두 번 빌드해 바이트를 비교하고 새 HOME에서 압축 해제, 이동, 서명, CLI와 앱, 업데이트 설치를 확인합니다. 서명은 관리 Mac의 키체인에서 진행합니다. Sparkle 서명과 Apple Developer ID 공증은 별개입니다. 공개 전에 문서, 스크린샷과 변경 파일 목록을 검토하고 git diff --cached --check를 통과한 뒤 배포 커밋을 만듭니다. 빌드 입력이 바뀌면 패키지를 다시 만듭니다.

## 호스팅 환경과 배포 Mac의 역할

GitHub의 macOS 후보 작업은 `./verify.sh --hosted-candidate`로 실행합니다. 셸의 nice 값만으로는 Darwin의 실제 우선순위를 알 수 없습니다. `Tests/priority_host.py`는 검사기가 직접 띄운 임시 프로세스만 대상으로 하며, 접근 실패와 시스템 호출 오류가 있으면 검사를 중단합니다.

| 환경 | 필수 확인 |
| --- | --- |
| 호스팅 환경의 기본 우선순위가 31 | 31 → 4 → 31, 즉시 및 100ms 뒤 복원 |
| 호스팅 환경의 초기 우선순위가 31 이외 | 변경 요청이 거부되고 원래 우선순위가 그대로 유지되는지 확인 |
| 관리 Mac | `./verify.sh --release`로 실제 앱의 우선순위 복원, 보조 프로세스 연결 해제, 잘못된 프로세스 식별 거부 및 단계적 회복 검사 |

후보 작업이 통과하더라도 배포 Mac의 검사는 필요합니다. `python3 Packaging/release.py check`와 `publish`는 배포 ZIP을 임시 폴더에 직접 풀어 서명을 검증한 뒤 해당 앱으로 복원을 확인합니다. 이 단계가 실패하면 새 태그와 릴리스를 만들지 않습니다. 기존 공개 태그와 파일은 보존합니다.

## main 반영 전 검사

관리자는 작업을 로컬 main에 커밋한 뒤 `python3 Packaging/release.py stage`를 실행합니다. 공개 저장소의 `verify/<커밋 앞 12자>` 브랜치에 같은 커밋을 올려 Quality를 실행합니다. 사전 검사는 홈페이지나 자동 설치 피드를 변경하지 않습니다. GitHub Actions가 제공한 `check` 성공이 필요합니다. 다른 커밋의 성공, 건너뜀, 실패, 대기는 인정하지 않습니다.

문서와 검사 도구만 고친 경우에는 검사 통과 후 `git push origin main`을 실행합니다. 앱을 배포할 경우 아래 절차를 사용합니다. 그 사이 다른 커밋이 main에 들어왔다면 최신 main과 통합하고 새 커밋을 다시 검사합니다. main 삭제와 강제 푸시는 허용하지 않습니다.

## 공개와 사후 확인

공개 및 기존 사용자용 업데이트 승인이 있는 경우에만 깨끗한 main에서 실행합니다.

```sh
python3 Packaging/release.py publish
python3 Packaging/release.py audit
```

1. 로컬 ZIP, 업데이트 ZIP, Homebrew 소스와 각각의 SHA-256, 서명 및 버전 일치를 확인합니다.
2. 태그를 먼저 올리고 GitHub Releases에 파일 여섯 개를 공개합니다. 공개 파일을 다시 내려받아 검증한 뒤 main에 홈페이지와 자동 업데이트 피드를 반영합니다.
3. GitHub Actions의 Quality와 Pages 성공을 확인합니다. 실제 홈페이지 두 언어, 최신 릴리스, 공개 appcast.xml과 update.json, Homebrew formula가 일치하는지 확인합니다. 일반 ZIP은 앱에서 업데이트를 선택할 수 있고 Homebrew는 brew upgrade로 갱신합니다.
4. main 푸시 시 published 검사가 최신 태그와 제품 소스 차이, 공개 자산 누락, 버전과 소스 해시 불일치를 검사합니다. CI에는 쓰기 권한과 서명 키를 주지 않습니다.

원격 확인 중 실패하면 main 전환을 중단합니다. 같은 커밋과 파일로 재실행하면 공개된 자산을 다시 확인합니다. 미완성 초안이 있으면 관리자가 파일과 해시를 검사한 뒤 처리합니다. 태그가 다른 커밋을 가리키거나 공개 파일이 잘못됐다면 새 버전과 더 높은 빌드 번호로 수정본을 냅니다. 기존 사용자에게 이전 빌드 번호를 강제로 설치하지 않습니다.
