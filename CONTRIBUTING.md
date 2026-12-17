# YEOYU에 기여하기

[한국어](#한국어) · [English](#english) · [日本語](#日本語) · [简体中文](#简体中文)

```sh
./verify.sh
./verify.sh --release
```

## 한국어

[커밋과 배포 절차](Packaging/RELEASE.md)에서 버전 변경, 검증, 공개 파일과 업데이트 피드 전환 순서를 확인하세요.

소개 페이지를 고쳤다면 `python3 Tests/docs.py`와 [오프라인 브라우저 검사](docs/verification.md)를 실행하세요. 공개 시 GitHub의 About 설명과 홈페이지도 함께 확인합니다. 아래 값은 배포 준비용 제안입니다.

- **Description** · YEOYU (여유) — Open-source macOS menu bar app for monitoring AI coding agents, adjusting build CPU priority and checking new tasks in Claude Code, Codex CLI, Antigravity and omp.
- **Website** · https://seongbeom.github.io/yeoyu/
- **Topics** · `macos`, `swift`, `swiftui`, `menu-bar-app`, `ai-agents`, `claude-code`, `codex-cli`, `antigravity`, `process-monitor`, `memory-pressure`, `resource-management`, `developer-tools`
- **Social preview** · [한국어](docs/flow-ko.png) · [English](docs/flow-en.png)

기여자는 작업 브랜치에서 PR을 열어 주세요. main에는 GitHub Actions의 `check`를 통과한 커밋만 반영합니다. 워크플로에서 외부 액션은 전체 커밋 해시로 고정하고 Dependabot 변경은 검토 후 반영합니다.

재현 가능한 작은 변경을 권장합니다. 문제가 생긴 macOS와 Swift 버전, 기대한 결과, 관찰한 결과를 적어 주세요. 공개 예시는 가상의 작업과 임시 폴더로 재현하세요. 한국어와 영어 모두 가능합니다.

1. [로컬 검증](docs/verification.md)에 따라 앱을 빌드하고 관련 테스트를 실행합니다.
2. 스케줄러 변경은 실제 부하를 만들지 않고 합성 표본으로 확인합니다. 훅은 임시 프로젝트에서만 시험합니다.
3. 네 언어의 README를 함께 갱신합니다. 실행 방법을 바꾸면 [사용 안내](docs/usage.md)와 [설명서 원본](docs/manual.html)도 갱신합니다. PDF를 갱신할 때는 Chrome이 설치된 Mac에서 `./Packaging/manual.sh`를 실행하고 모든 쪽을 확인한 후 다시 빌드합니다.
4. 커밋 전에 `git diff --cached --check`와 파일 목록을 확인합니다. 장부, 세션 로그, 실제 경로를 담은 설정, 개인 스크린샷은 제외하세요.

기여는 [MIT](LICENSE) 조건으로 제공할 수 있는 코드와 자료만 받습니다. 외부 자료는 출처와 라이선스를 알려 주세요. 보안 문제에는 [보안 안내](SECURITY.md#한국어)를 따르세요.

## English

Small, reproducible changes are welcome. Include your macOS and Swift versions, what you expected and what happened. Use synthetic jobs and temporary directories in public examples. English and Korean are welcome.

1. Build with `./build.sh` and run `swift test -j 2` and the relevant [integration checks](README.en.md).
2. Test scheduling with synthetic samples and hooks in temporary projects.
3. Keep the four README files in sync. For changes to how the app runs, update the [detailed guide](docs/usage.md) and [manual source](docs/manual.html) in Korean. To refresh the PDF, run `./Packaging/manual.sh` on a Mac with Chrome, check all pages and rebuild.
4. Run `git diff --cached --check` and review the file list. Exclude state files, session logs, configuration with local paths and private screenshots.

Only contribute material you can license under [MIT](LICENSE). Identify sources and licenses for third-party material. See [Security](SECURITY.md#english) for vulnerability reports.

## 日本語

小さく再現しやすい変更を歓迎します。macOS と Swift のバージョン、期待した結果と実際の結果を記載してください。公開例には架空のジョブと一時フォルダを使います。英語と韓国語での報告を受け付けています。

1. `./build.sh` でビルドし、`swift test -j 2` と関連する[結合テスト](README.ja.md)を実行します。
2. スケジューラは模擬データを使い、フックは一時プロジェクトでテストします。
3. 4 言語の README を同期してください。起動方法を変更したら、韓国語の[詳細ガイド](docs/usage.md)と[マニュアル原稿](docs/manual.html)も更新します。PDF を更新する場合は Chrome のある Mac で `./Packaging/manual.sh` を実行し、全ページを確認してから再ビルドします。
4. `git diff --cached --check` とファイル一覧を確認します。状態ファイル、セッションログ、ローカルパスを含む設定、個人のスクリーンショットは除外してください。

[MIT](LICENSE) で提供できる資料に限ります。外部資料の出典とライセンスを明記してください。脆弱性の報告は[セキュリティ](SECURITY.md#日本語)を参照してください。

## 简体中文

欢迎提交便于复现的小改动。请注明 macOS 和 Swift 版本、预期结果及实际结果。公开示例请使用模拟任务和临时目录。可用英语或韩语提交说明。

1. 运行 `./build.sh` 构建，再运行 `swift test -j 2` 和相关[集成测试](README.zh-CN.md)。
2. 调度器使用模拟数据进行测试，钩子仅在临时项目中测试。
3. 同步更新四种语言的 README。如果更改了运行方式，也请更新韩语版[详细指南](docs/usage.md)和[手册源文件](docs/manual.html)。如需更新 PDF，请在装有 Chrome 的 Mac 上运行 `./Packaging/manual.sh`，核对所有页面后重新构建。
4. 运行 `git diff --cached --check` 并检查文件列表。排除状态文件、会话日志、含有本地路径的配置和私人截图。

请仅提交可按 [MIT](LICENSE) 许可发布的内容，并注明外部材料的来源和许可证。报告漏洞请参阅[安全说明](SECURITY.md#简体中文)。
