# YEOYU · 여유

[한국어](README.md) · [English](README.en.md) · **日本語** · [简体中文](README.zh-CN.md)

**Mac の CPU とメモリの空き状況に合わせて、ビルド、テスト、コーディングエージェントの起動を調整するメニューバーアプリと CLI です。**

どのプロジェクトが Mac に負荷をかけているかを確認できます。YEOYU はジョブの種類ごとにメモリ使用量を学習します。負荷が高い間は新しいジョブを待機させ、余裕が戻ると並列数を少しずつ増やします。アカウントや常駐サービス、Orca は不要です。

[製品紹介とデモ（韓国語）](https://seongbeom.github.io/yeoyu/) · [オンラインマニュアル（韓国語）](https://seongbeom.github.io/yeoyu/manual.html)

![プロジェクト別の CPU とメモリ使用量、次のバッチの待機状況を示す YEOYU の画面](docs/sessions.png)

## はじめに

**macOS 13 以降 · Apple Silicon / Intel · MIT**

ソースからのビルドには Xcode とコマンドラインツールが必要です。YEOYU または Orca Resources がすでに起動している場合は、先にメニューバーから終了してください。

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

## インストールと更新

[公式リリース](https://github.com/seongbeom/yeoyu/releases/latest)から通常版 ZIP とチェックサムを取得します。**업데이트 확인** または **자동 다운로드 및 설치** を選択します。自動インストールは初期状態でオフです。Sparkle が GitHub Pages の署名済みフィードを毎日確認し、ダウンロード後に処理が終わると再起動します。2.5 以前からは最初の 1 回だけ手動で更新してください。Apple の公証はありません。変更時は `./verify.sh`、配布前は `./verify.sh --release` を実行してください。

## エージェントへの負荷調整の依頼

メニューバーの **Orca 자동 안내** を一度有効にすると、再起動後も設定を保持します。負荷が続くと全プロジェクトの作業中のローカルチャット最大3件に新しいビルドとテストの保留を依頼し、5分以内に安定すれば作業中の同じチャットに再開を依頼します。今後のチャットにも適用され、モデル料金が発生する場合があります。同じメニューで解除できます。1件のみの場合は **개별 선택** を使います。YEOYU はコマンドや返答を受け取りません。

選択したチャットごとに 1 時間だけ有効にできます。負荷が 2 回続いたときに保留を 1 回、その後 5 分以内に安定すれば再開を 1 回依頼します。モデル呼び出しが発生する場合があります。受付は実行を保証しません。チャットのスイッチで解除できます。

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

- **Claude Code** · `"$yeoyu" agent claude --claude-hooks` · 開始時の案内だけを送ります。ツール実行前のフックは使用しません。
- **Codex と Antigravity** · Git ルートで `"$yeoyu" codex-hooks` または `"$yeoyu" agy-hooks` を実行して内容を確認します。プロジェクトの開始時に案内を表示するには `codex-enable` または `agy-enable`、解除するには `codex-disable` または `agy-disable` を使います。既存ファイルは保持されます。フックを信頼する前にローカルパスを確認し、設定とバックアップはバージョン管理から除外してください。
- **Gemini CLI** · `"$yeoyu" agent gemini` で起動のタイミングを調整し、その後の使用量を計測します。
- **Orca** · 選択したチャットごとに 1 時間だけ有効にできます。負荷が 2 回続いたときに保留を 1 回、その後 5 分以内に安定すれば再開を 1 回依頼します。モデル呼び出しが発生する場合があります。受付は実行を保証しません。チャットのスイッチで解除できます。

</details>

<details>
<summary>ローカル ZIP のインストール、更新、アンインストール</summary>

ビルド済みの ZIP とチェックサムファイルを同じフォルダに置き、そこで `shasum -a 256 -c YEOYU-2.8.0.zip.sha256` を実行します。確認後に解凍し、`Yeoyu` フォルダ全体を移動して `Yeoyu.app` を開きます。CLI のリンク `yeoyu` と `orm` はアプリと同じフォルダにあります。

ローカルビルドはアドホック署名のみで、Developer ID 署名と Apple の公証はありません。別の Mac で実行がブロックされた場合は、セキュリティ設定を変更せず、承認済みのビルドを依頼してください。

更新や削除の前にジョブの終了を待ち、元の場所で任意のフックを解除して、メニューバーからアプリを終了します。更新する場合はフォルダ全体を置き換え、削除する場合はゴミ箱に移動します。旧版と共有している `OrcaResources` のデータは残してください。

</details>

## アーキテクチャとプライバシー

SwiftUI アプリと CLI は、ユーザーごとに同じ状態ファイルを使います。計測と割り当ての間だけロックし、ジョブの実行中は解放します。コマンドの原文、引数、環境変数、プロジェクトのパスは記録しません。`report` は時刻と計測値を確認してから共有してください。`status` と `sessions` には識別子が含まれます。

[システム計測](Sources/Telemetry) → [調整と保存](Sources/orm/Broker.swift) → [スケジューラ](Sources/orm/Scheduler.swift)

<details>
<summary>ビルドの検証と製品紹介ページのプレビュー</summary>

ビルド後、リポジトリのルートで次のテストを実行します。

```sh
swift test -j 2
python3 Tests/distribution.py
python3 Tests/agents.py
python3 Tests/builds.py
python3 Tests/integration.py
```

`python3 -m http.server 4173 --bind 127.0.0.1 --directory docs` を実行して、[ローカルプレビュー](http://127.0.0.1:4173/)を開きます。デモの数値はシミュレーションです。

</details>

[割り当て予測](docs/analysis.png) · [エージェントの起動](docs/tools.png) · [貢献ガイド](CONTRIBUTING.md#日本語) · [セキュリティ](SECURITY.md#日本語) · [MIT ライセンス](LICENSE)

韓国語の資料 · [CLI 詳細ガイド](docs/usage.md) · [マニュアルと構成図の PDF](output/pdf/Yeoyu-Manual.pdf) · [検証記録](docs/verification.md) · [ZIP の使い方](Packaging/START-KO.txt) · [参考にしたオープンソース](Packaging/OPEN-SOURCE.txt)
