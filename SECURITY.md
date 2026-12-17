# 보안 문제 신고

[한국어](#한국어) · [English](#english) · [日本語](#日本語) · [简体中文](#简体中文)

[비공개 신고 · Report privately · 非公開で報告 · 私密报告](https://github.com/seongbeom/yeoyu/security/advisories/new)

## 한국어

저장소의 Security 탭에서 비공개 취약점 신고를 사용할 수 있다면 그 경로로 알려 주세요. 사용이 불가능하면 공개 이슈에는 비공개 연락 경로를 요청하는 내용만 적어 주세요. 재현 절차와 취약점 세부 사항은 공개하지 마세요.

신고에는 영향받는 버전, 필요한 권한과 가상 데이터로 만든 최소 재현 절차를 포함해 주세요. 장부, 토큰, 명령 원문, 세션 정보, 실제 프로젝트 경로는 보내지 마세요. `status`와 `sessions`는 식별자를 포함합니다. `report`도 시각과 자원 수치를 확인한 뒤 공유하세요.

오픈소스 빌드는 ad hoc 서명입니다. SHA-256은 같은 파일인지 확인하는 용도입니다. 배포자 신원이나 Apple 공증을 보장하지 않습니다.

## English

Use private vulnerability reporting in the repository's Security tab when available. Otherwise, open a public issue asking only for a private contact channel. Keep vulnerability details and reproduction steps private.

Include the affected version, required permissions and a minimal example using synthetic data. Omit state files, tokens, raw commands, session information and real project paths. `status` and `sessions` include identifiers. Review timestamps and metrics before sharing `report`.

Local builds use ad hoc signing. A SHA-256 match checks file integrity. It does not establish publisher identity or Apple notarization.

## 日本語

リポジトリの Security タブから非公開で報告できる場合は、その機能を使ってください。利用できない場合は、公開 Issue で非公開の連絡方法だけを尋ねてください。脆弱性の詳細や再現手順は公開しないでください。

対象バージョン、必要な権限、架空のデータを使った最小限の再現手順を添えてください。状態ファイル、トークン、コマンドの原文、セッション情報、実際のプロジェクトパスは送らないでください。`status` と `sessions` には識別子が含まれます。`report` も時刻と計測値を確認してから共有してください。

ローカルビルドはアドホック署名です。SHA-256 はファイルの整合性を確認するもので、配布者の身元や Apple の公証を保証するものではありません。

## 简体中文

如果仓库的 Security 标签页提供私密漏洞报告功能，请通过该渠道报告。否则，请在公开议题中仅询问私下联系方式。请勿公开漏洞细节和复现步骤。

请提供受影响的版本、所需权限和使用模拟数据的最小复现示例。请勿发送状态文件、令牌、原始命令、会话信息或真实项目路径。`status` 和 `sessions` 包含标识符。分享 `report` 前也请检查时间戳和指标。

本地构建采用 ad hoc 签名。SHA-256 用于验证文件完整性，无法证明发布者的身份或 Apple 公证状态。
