# YEOYU — macOS 用 AI エージェントの CPU・メモリモニター

[한국어](README.md) · [English](README.en.md) · **日本語** · [简体中文](README.zh-CN.md)

**複数の AI が同時にビルドやテストを始めても、Mac に余裕を。**

YEOYU は Claude Code、Codex CLI、Antigravity（agy）、omp を使う開発者向けの無料のオープンソースアプリです。Mac のメニューバーからセッションごとの CPU とメモリを確認でき、高負荷が続くと一部のビルドの CPU 優先度を下げます。

macOS 13+ · Apple Silicon & Intel · MIT · [製品紹介](https://seongbeom.github.io/yeoyu/en.html) · [変更履歴](CHANGELOG.md) · [ZIP 2.18.2](https://github.com/seongbeom/yeoyu/releases/tag/v2.18.2) · [マニュアル](https://seongbeom.github.io/yeoyu/manual.ja.html) · [PDF](output/pdf/Yeoyu-Manual-ja.pdf)

Claude Code を接続済みで **AI 도구 연결 → 모든 프로젝트** に **규칙 갱신** が表示された場合は、修正を承認し Claude Code を開き直してください。アプリの更新だけで設定は変更されません。 Claude Code は開始枠の予約中やメモリ回復中に最大10秒間再確認します。

**開発版の言語設定** — ホームの歯車 → **言語**で韓国語、英語、日本語、簡体字中国語を選べます。**macOS · Auto** は起動時の優先言語に従います。メニュー、ホーム、設定、連携案内に対応し、一部の診断と CLI 出力は韓国語です。2.18.2 にはこの設定はありません。

## Homebrew · インストール

Homebrew と Xcode 15 以降が必要です。この Mac でビルドしてメニューバーのアプリを開きます。

```sh
brew tap seongbeom/yeoyu https://github.com/seongbeom/yeoyu.git &&
brew install --formula seongbeom/yeoyu/yeoyu &&
open "$(brew --prefix yeoyu)/Yeoyu.app"
```

**Homebrew update** · `brew update && brew upgrade seongbeom/yeoyu/yeoyu`

## YEOYU 2.18.2 · リリース

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/sessions-dark.png">
  <img src="docs/sessions.png" alt="AI ごとの CPU とメモリ使用量、待機理由、調整前後の変化">
</picture>

ツールを選ぶと起動後の許可・保留件数を表示します。設定 → アップデートで通知を有効にすると、メニューバーの矢印とメイン画面でお知らせします。2.19.0 は表示例です。

<details>
<summary>メイン画面の更新通知</summary>

![メイン画面の更新通知](docs/update-available.png)
![メイン画面の更新通知 · 2.19.0](docs/update-ready.png)

</details>

Homebrew 版は Xcode が必要です。更新は手動です。署名付きリリースの自動インストールは ZIP 版で利用できます。 [Offline team bundle](Packaging/TEAM.md)

## Claude Code との連携

「AI 도구 연결 → 모든 프로젝트」で承認すると、`~/.claude/settings.json` に `PreToolUse` 規則を追加します。新しいローカルセッションでは、指定のビルド・テストや子エージェントを開始する直前に Claude Code が種類だけを伝えます。標準入力は閉じており、コマンド本文やプロンプトは渡しません。保留された場合は再試行が必要です。メイン画面で応答件数を確認し、アプリの移動前に「해제…」で解除してください。

## メモリが不足するとどうなりますか？

![実行中のビルドの優先度変更、新しいテストの保留とシェルの待機の例](docs/flow-en.png)

実行中のビルドは継続します。保留されたリクエストは連携ツールが再試行します。自動待機シェルは最長 120 秒待ち、余裕が戻れば開始します。実行前の許可はコマンドが実行された証拠にはなりません。

[計測と制限事項](docs/verification.md) · [English](README.en.md)

## アプリを開くだけでできること

**メニューバーのグラフをクリックするとメイン画面が開きます。** 右クリックまたはウィンドウ右上の **•••** でメニューを表示します。

**アプリを開くと自動調整が始まります。** 高負荷が続くと、検出したエージェント配下で CPU を多く使う一部の子プロセスの優先度を一時的に下げ、安定すると一つずつ戻します。処理時間が延びる場合があります。**에이전트** または `yeoyu effect` で適用状況を確認できます。メニューバーの **AI 작업 우선순위 자동 조절** で無効にできます。

**普段のターミナルや IDE から利用する** · 初回起動時または **메인 → AI 도구 연결 → 모든 프로젝트** で Claude Code、Codex、Antigravity、omp を選択して承認します。ツールを開き直してください。ユーザー設定にフックまたは拡張機能を追加します。標準設定を読む新しいローカルセッションで、負荷が高いときにサブエージェントと指定ビルド・テストを拒否します。再試行はツール側で行います。判定はツール側で行い、コマンド本文は YEOYU に渡しません。アプリの移動や削除の前に同じ画面で解除してください。変更されたファイルは保持します。[設定画面](docs/user-guard.png)

**Codex CLI のみ** · ターミナルで `codex` を起動し、**Review hooks** を選ぶか、Codex CLI 内で `/hooks` を入力して **PreToolUse** を開きます。**Unnamed hook** と表示される場合があります。[出所とコマンドを確認](docs/codex-approval.png)し、必要な項目だけを承認してください。IDE 内蔵チャットのみを使う場合はこの手順を省いてください。CLI で承認しても内蔵チャットでの動作は確認できません。

## インストールと更新

[公開版](https://github.com/seongbeom/yeoyu/releases/latest)のバージョンを確認してください。ZIP とチェックサムを照合し、展開した Yeoyu フォルダごと移動して Yeoyu.app を開きます。Developer ID 署名および Apple の公証はありません。起動がブロックされてもセキュリティ設定は変更しないでください。

**업데이트 확인** または **자동 다운로드 및 설치** を選択します。自動インストールは初期状態でオフです。Sparkle が GitHub Pages の署名済みフィードを毎日確認し、ダウンロード後に処理が終わると再起動します。2.5 以前からは最初の 1 回だけ手動で更新してください。変更時は `./verify.sh`、配布前は `./verify.sh --release` を実行してください。

### はじめに

Xcode とコマンドラインツールで公開ブランチをビルドします。ソースがある場合はそのフォルダで最後の 2 行だけを実行します。既存のアプリは先に終了してください。

```sh
git clone https://github.com/seongbeom/yeoyu.git &&
cd yeoyu &&
./build.sh &&
open dist/Yeoyu/Yeoyu.app
```

アプリを開くとすぐに計測が始まります。ウインドウを閉じても、メニューバーに **実行中または待機中の件数** が表示されます。アプリを終了しても CLI は使えます。

アプリの表示と付属の PDF は現在韓国語です。インストール済みのエージェントを開くには、**도구 실행**（ツールを起動）→ **폴더 선택**（フォルダを選択）→ **실행**（実行）の順に選びます。ツールが見つからない場合は **CLI 선택**（CLI を選択）から実行ファイルを指定します。各ツールのインストールとログインは個別に行ってください。

## 自動調整の見方

[メニュー](docs/menu.png)に実行中の件数と待機理由を表示します。プロセスと予測の表は列見出しで並べ替えられます。並列数の目標は Mac の状態に応じて自動調整され、並列ビルドはワーカーごとに数えます。負荷が続くと実行中の処理を保ったまま目標を下げ、3 回連続で安定すると 1 枠ずつ戻します。

右上の **설정**（⌘,）で自動調整、連携、通知、整理、更新を管理できます。通知とアイドル時の終了要求は初期状態でオフです。確認済みの作業または明示的に予約したセッションだけに通常の終了を要求します。キャッシュと古い Git 登録情報は選択と確認の後でゴミ箱へ移動します。[設定画面](docs/settings.png)

メイン画面で優先度の変更、待機後の割り当て、並列数の削減を確認できます。他のセッションがメモリを解放しても、急増を予測に反映します。[ツール別の応答](docs/connections.png)

**複数の AI を使う場合**は **도구 실행** でフォルダとツールを選びます。新規起動では **새 셸 작업 자동 대기** が初期状態で有効です。対応する Bash と Zsh の処理が同じキューに入り、アプリは今後 6 秒間のメモリ増加に備えて割り当てを減らします。**에이전트** で受付を確認できます。応答には初期化処理も含まれます。読み取り専用のシェルは空きができるまで待機できますが、実行枠は予約できません。状態を読み取れない場合はそのまま実行します。直接実行、既存のセッション、一部の隔離環境は対象外です。次回の起動時に選択を解除できます。

**메인 → AI** で CPU、メモリ、調整状態の列をクリックして並べ替えます。行を選ぶと、そのセッションのプロセスツリーが開きます。AI が見つからない場合は現在のユーザーの全プロセスを表示します。[ダークモード](docs/sessions-dark.png)

## エージェントと残った作業を確認

**에이전트** では CPU、メモリ、ディスク入出力、待ち受けポートを表示します。親の終了後も観測済みの子を追跡します。注意はアプリ内に表示し、強制終了はしません。

**도구 실행** で Codex、Antigravity、Claude Code はプロジェクト単位、Claude Code と omp はセッション単位でサブエージェントの保護を選べます。最新の Claude Code は一部のビルドとテストも手元で判定します。コマンド本文は YEOYU に渡りません。[画面例](docs/agents.png) · [設定と制約（韓国語）](docs/usage.md#에이전트-보호)

## メニューバーからビルドする

メニューバーの **빌드 · 테스트** から信頼できるプロジェクトと作業を選び、Terminal で実行します。Swift と Cargo は開始時刻と並列数、npm と pnpm は開始時刻を調整します。ツールは別途インストールしてください。CPU・メモリの使用量が多い開発作業を選ぶとプロセスツリーを確認できます。調整前と約15秒後の各3回の平均には他のアプリの影響も含まれます。

ダッシュボードの **사용량이 큰 개발 작업** から使用量が大きいプロセスを開けます。CPU と空きメモリの変化には他のアプリの影響も含まれます。

## どこまで調整できるか

| 起動方法 | YEOYU の動作 |
| --- | --- |
| 通常どおりにプロセスを起動 | プロジェクト別、プロセスツリー別に CPU とメモリの使用量を表示します。 |
| YEOYU から Codex、Claude Code、Antigravity（`agy`）、Gemini CLI を起動 | 空きができるとターミナルで新しいセッションを開きます。約 10 秒後に予約を解放し、その後も計測を続けます。 |
| `run --` | コマンドの開始時刻を調整します。スレッド数はコマンド側で指定します。 |
| `batch`、`run jest`、`run playwright` | 次のグループを実行する前に並列数を再計算します。 |
| [Orca](docs/orca.png) | エージェントへの負荷調整の依頼 |

実行中のプロセスを強制終了することはありません。エージェントとの対話中に実行されるすべてのコマンドが自動的に調整されるわけではありません。

## CLI を試す

ビルド後、リポジトリのルートで次の例を実行します。割り当ての見込みを確認してから、3 つの軽いコマンドを最大 2 つずつ並列に実行します。

```sh
yeoyu="$PWD/dist/Yeoyu/yeoyu"
"$yeoyu" check
"$yeoyu" plan batch --max 2
"$yeoyu" batch --max 2 -- /bin/echo A ::: /bin/echo B ::: /bin/echo C
"$yeoyu" history
```

`plan` はジョブを起動せずに割り当てを予測します。`wouldGrant` が 0 の場合は、`reason` と `queuePosition` を確認してください。待ち時間の上限は既定でグループごとに 120 秒です。

[ディスク画面](docs/disk.png)の **작업 분석** でプロジェクトと登録済みの Git ワークツリーを使用量順に表示します。フォルダを指定するか、`yeoyu disk --worktrees .` でパスを含まない JSON を確認できます。同じ範囲を再計測すると増減が分かります。共有フォルダは一度だけ集計します。関連付けが不明なフォルダも使用中の可能性があります。空きが 5 GiB 未満の場合、自動調整は新規の管理対象ビルドを一つずつ開始します。

<details>
<summary>自分のプロジェクトでビルドとテストを実行する</summary>

同じシェルで対象のプロジェクトに移動します。利用するツールに合う例を選び、パスを置き換えてください。

```sh
"$yeoyu" run -- swift build -j 2
"$yeoyu" run jest -- src/a.test.js ::: src/b.test.js
"$yeoyu" run playwright -- tests/a.spec.ts ::: tests/b.spec.ts
```

実行ファイルと引数は分けて渡します。独立したグループは `:::` で区切ります。Jest と Playwright ではプロジェクト内の `node_modules/.bin` にある実行ファイルを使い、グループごとにワーカー数を設定します。予約の入れ子や、競合する並列数オプションの指定は避けてください。

</details>

<details>
<summary>エージェントの連携と解除</summary>

実行中の Claude Code では **에이전트 → 프로젝트 보호 설정…** から Git ルートを確認し、プロジェクト保護を有効にします。`/hooks` で確認してください。今回だけ使う場合は **도구 실행 → Claude Code → 플러그인 → 실행** を選びます。YEOYU から起動した Node・Python ツールは起動記録と照合します。

**새 세션 → 자동 대기로 열기** で、同じツールとプロジェクトを新しい Terminal セッションで開けます。既存のセッションと設定は保持されます。接続を引き継いだ Bash・Zsh の処理だけが待機後に自動で始まります。

**메인 → AI 도구 연결 → 프로젝트 추가** で信頼する Git フォルダとツールを選びます。フックを確認して新規セッションを開いてください。既存の設定は保持します。Claude Code は指定ビルド・テストとサブエージェント、Codex・agy はサブエージェントが対象です。全シェルを選ぶと軽い検索も保留されます。

**에이전트 → 세션 예산** で優先度を選び、バックグラウンドの開始を制限できます。メイン画面でメモリ使用量が最大のセッションと待機数を確認できます。未接続の外部コマンドは保留できません。

実行前フックと CLI は共通の予算を使います。承認された処理に実行枠 1 つと 768 MiB を最大 4 秒間確保します。実際のメモリ使用量の上限ではありません。

- `"$yeoyu" agent claude --plugin` · `"$yeoyu" claude-protect-enable` / `"$yeoyu" claude-protect-disable`
- **Claude Code** · `"$yeoyu" agent claude --claude-hooks` · 開始時の案内だけを送ります。ツール実行前のフックは使用しません。
- **Codex と Antigravity** · Git ルートで `"$yeoyu" codex-hooks` または `"$yeoyu" agy-hooks` を実行して内容を確認します。プロジェクトの開始時に案内を表示するには `codex-enable` または `agy-enable`、解除するには `codex-disable` または `agy-disable` を使います。既存ファイルは保持されます。フックを信頼する前にローカルパスを確認し、設定とバックアップはバージョン管理から除外してください。
- **Gemini CLI** · `"$yeoyu" agent gemini` で起動のタイミングを調整し、その後の使用量を計測します。
- **Orca** · 任意の自動案内では負荷の高い開発ツールと作業フォルダが一致するチャットを最大3件選びます。設定は再起動後も有効で、モデル利用料が発生する場合があります。メニューで解除できます。個別に選ぶ場合は **연동 설정** で1時間の予約ができます。コマンドや返答は受け取りません。

</details>

<details>
<summary>ローカル ZIP のインストール、更新、アンインストール</summary>

ビルド済みの ZIP とチェックサムファイルを同じフォルダに置き、そこで `shasum -a 256 -c YEOYU-2.18.2.zip.sha256` を実行します。確認後に解凍し、`Yeoyu` フォルダ全体を移動して `Yeoyu.app` を開きます。CLI のリンク `yeoyu` と `orm` はアプリと同じフォルダにあります。

ローカルビルドはアドホック署名のみで、Developer ID 署名と 別の Mac で実行がブロックされた場合は、セキュリティ設定を変更せず、承認済みのビルドを依頼してください。

更新や削除の前にジョブの終了を待ち、元の場所で任意のフックを解除して、メニューバーからアプリを終了します。更新する場合はフォルダ全体を置き換え、削除する場合はゴミ箱に移動します。旧版と共有している `OrcaResources` のデータは残してください。

</details>

## アーキテクチャとプライバシー

SwiftUI アプリと CLI は、ユーザーごとに同じ状態ファイルを使います。計測と割り当ての間だけロックし、ジョブの実行中は解放します。コマンドの原文、引数、環境変数、プロジェクトのパスは記録しません。`report` は時刻と計測値を確認してから共有してください。`status` と `sessions` には識別子が含まれます。

[システム計測](Sources/Telemetry) → [調整と保存](Sources/orm/Broker.swift) → [スケジューラ](Sources/orm/Scheduler.swift)

[プロセスの親子関係](Sources/orm/AgentWatch.swift) → [優先度の変更と復元](Sources/orm/LiveRelief.swift) · [開始前の判定](Sources/orm/ResourcePolicy.swift)

同じユーザーの子プロセスのみを対象とします。アプリの終了や通信断の際は、追加権限を持たない補助プロセスが優先度の復元を試みます。事前判定にはツールが選択したイベント種別を使い、再試行はツール側が決めます。

<details>
<summary>ビルドの検証と製品紹介ページのプレビュー</summary>

ビルド後、リポジトリのルートで次のテストを実行します。

```sh
swift test -j 2
python3 Tests/distribution.py
python3 Tests/agents.py
python3 Tests/builds.py
python3 Tests/effect.py
python3 Tests/integration.py
```

`python3 -m http.server 4173 --bind 127.0.0.1 --directory docs` を実行して、[ローカルプレビュー](http://127.0.0.1:4173/)を開きます。デモの数値はシミュレーションです。

</details>

[割り当て予測](docs/analysis.png) · [エージェントの起動](docs/tools.png) · [貢献ガイド](CONTRIBUTING.md#日本語) · [セキュリティ](SECURITY.md#日本語) · [MIT ライセンス](LICENSE)

韓国語の資料 · [CLI 詳細ガイド](docs/usage.md) · [マニュアルと構成図の PDF](output/pdf/Yeoyu-Manual.pdf) · [検証記録](docs/verification.md) · [ZIP の使い方](Packaging/START-KO.txt) · [参考にしたオープンソース](Packaging/OPEN-SOURCE.txt)
