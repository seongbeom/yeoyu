# YEOYU — macOS CPU and memory monitor for AI coding agents

[한국어](README.md) · **English** · [日本語](README.ja.md) · [简体中文](README.zh-CN.md)

**Keep builds and tests from piling up on your Mac.**

YEOYU is a free, open-source Mac menu bar app for developers running Claude Code, Codex CLI, Antigravity (agy) and omp. Track CPU and memory by session and automatically lower the priority of selected builds and tests during sustained load.

macOS 13+ · Apple Silicon & Intel · MIT · [Website](https://seongbeom.github.io/yeoyu/en.html) · [Release notes](CHANGELOG.md#english) · [ZIP 2.19.0](https://github.com/seongbeom/yeoyu/releases/tag/v2.19.0) · [Manual](https://seongbeom.github.io/yeoyu/manual.en.html) · [PDF](output/pdf/Yeoyu-Manual-en.pdf)

If Claude Code was connected previously, approve **규칙 갱신** under **AI 도구 연결 → 모든 프로젝트** if shown, then reopen Claude Code. The updater does not edit your settings. Claude Code rechecks temporary start reservations and memory recovery for up to 10 seconds.

**Language** — Open the gear on Home → **Language**. Choose Korean, English, Japanese or Simplified Chinese. **macOS · Auto** follows preferred languages at launch. This covers menus, Home, settings and connection guidance. Some diagnostics and CLI output remain in Korean.

## Homebrew · Install

Requires Homebrew and Xcode 15+. Compile locally and open the menu bar app.

```sh
brew tap seongbeom/yeoyu https://github.com/seongbeom/yeoyu.git &&
brew install --formula seongbeom/yeoyu/yeoyu &&
open "$(brew --prefix yeoyu)/Yeoyu.app"
```

**Homebrew update** · `brew update && brew upgrade seongbeom/yeoyu/yeoyu`

## YEOYU 2.19.0 · Release

Open Reports to compare seven days of holds, priority changes, CPU and available memory.  [Sample daily report](docs/daily.png)

<picture>
  <img src="docs/sessions-en.png" alt="YEOYU showing agent activity, wait reasons and changes after scheduling">
</picture>

Select a tool to see allowed and deferred requests since boot. Opt in under Settings → Updates for a menu bar arrow and an in-app banner. Version 2.19.0 below is simulated.

<details>
<summary>A new release notice in the main window</summary>

![A new release notice in the main window](docs/update-available.png)
![A new release notice in the main window · 2.19.0](docs/update-ready.png)

</details>

Homebrew source builds require Xcode. Updates are manual. Only ZIP builds support automatic installation of signed releases. [Offline team bundle](Packaging/TEAM.md)

## How does Claude Code connect?

After you approve Claude Code under **AI 도구 연결 → 모든 프로젝트**, YEOYU adds `PreToolUse` rules to `~/.claude/settings.json`. A single shell handler checks Bash events locally with `plutil` and `grep`. Agent/Task calls have a separate handler. It invokes the local helper with a fixed category and closed standard input. The helper receives no prompt or command text through this hook. Under pressure it denies that request and returns a reason. Claude must retry. A permission to proceed does not guarantee that the command ran.

Watch the Claude Code counters under 실행 전 확인. Zero checks can mean that the session does not load these settings. Disconnect with 해제… before moving the app. If the settings changed, YEOYU avoids overwriting them. [Hook definitions](Sources/orm/UserGuard.swift)

## What changes when memory runs low?

![Example of Claude build priority dropping, a Codex test request being deferred, and a Zsh task waiting](docs/flow-en.png)

**Running builds** continue. **Connected AI tools** must retry a deferred request. A **guarded shell** waits up to 120 seconds and starts the task if capacity returns. Select a tool under 실행 전 확인 on the dashboard to inspect its responses. An approval does not confirm that a task ran.

[Measurements and limits](docs/verification.md) · [Integration guide](docs/usage.md)

## What happens when you open the app?

**Click the menu bar graph to open the main dashboard.** Right-click it or use **•••** in the window for quick actions.

**Open the app to enable automatic relief.** Under sustained load, YEOYU temporarily lowers the macOS priority of selected CPU-intensive workers under detected agents. It restores them one at a time as load eases. Tasks may take longer. Check actual changes in **에이전트** or `yeoyu effect`. Disable this in the menu bar under **AI 작업 우선순위 자동 조절**.

**Use your usual terminal or IDE.** Right-click the menu bar graph and choose **AI 도구 연결…** (Connect AI tools). Under **모든 프로젝트** (All projects), click **설치된 도구 선택** (Select installed tools) and review the choices for Claude Code, Codex, Antigravity and omp. Click **선택한 도구 연결…**, review the files and click **연결하기** (Connect). Open a new session. [설정 완료](docs/guard-status.png) means setup is complete. 확인한 작업 0건 means no requests checked since boot. This adds a user hook or extension for new local sessions that load the default profile. Under pressure it denies new subagents and selected builds or tests. The host must retry. Tool-side filters keep command text out of YEOYU. Check actual replies in the dashboard. Disconnect in the same panel before moving or removing the app. Modified files are preserved. [Setup](docs/user-guard.png)

In a terminal, run `codex`. Choose **Review hooks** at startup or enter `/hooks` inside Codex CLI, then select **PreToolUse**. An entry may say **Unnamed hook**. [Check its source and command](docs/codex-approval.png) before approving it. Skip this step for built-in IDE chat. CLI approval does not confirm coverage there.

## Installation and updates

Download the ZIP and checksum from [GitHub Releases](https://github.com/seongbeom/yeoyu/releases/tag/v2.19.0). Verify the matching ZIP and checksum, move the entire extracted Yeoyu folder into place and open Yeoyu.app. This ad hoc build lacks Developer ID signing and Apple notarization. If macOS blocks it, leave your security settings intact.

Choose **업데이트 확인** or opt into **자동 다운로드 및 설치**. Sparkle checks the signed GitHub Pages feed daily, downloads the update and reopens YEOYU when idle. Automatic installation is off by default. Upgrade manually once from 2.5 or earlier. Run `./verify.sh` before contributing and `./verify.sh --release` before packaging.

### Quick start

Build the public default branch with Xcode and its command line tools. If you already have the source, use only the last two lines in that folder. Quit the existing app first.

```sh
git clone https://github.com/seongbeom/yeoyu.git &&
cd yeoyu &&
./build.sh &&
open dist/Yeoyu/Yeoyu.app
```

Monitoring starts as soon as you open the app. Close the window and the menu bar still shows **running or waiting jobs**. You can use the CLI with the app closed.

The manual is available in four languages. Some tool dialogs use Korean. To launch an installed agent, choose **도구 실행** (Launch tools) → **폴더 선택** (Choose folder) → **실행** (Run). If the tool is missing, use **CLI 선택** (Choose CLI) to locate its executable. Each agent handles its own installation and sign-in.

## Reading automatic scheduling

The [menu](docs/menu.png) shows active jobs and why others wait. Click column headers to sort processes and forecasts. The concurrency target adapts to your Mac and counts each parallel build worker individually. Sustained pressure lowers the target without stopping work. After three stable samples, the target can rise one slot per sample.

Open **설정** at the top right, or press Command-comma, for automatic control, tool integration, alerts, cleanup and updates. Notifications and idle exit requests are opt-in. The app requests a graceful exit only after confirmation or an explicit session rule. Only selected, reviewed cache folders and stale Git registration records can move to Trash. [Settings](docs/settings-en.png)

The dashboard counts actual priority changes, delayed starts and reduced parallelism. A growing session still contributes to the forecast when another frees memory. [Per-tool guard responses](docs/connections.png)

**Running multiple agents?** Open **도구 실행** and select a project and tool. **새 셸 작업 자동 대기** is on by default for new launches. Eligible Bash and Zsh tasks share a queue. The app reserves headroom for six seconds of projected growth. Check **에이전트** or run "yeoyu effect" to verify requests. Startup checks count as responses. In a read-only sandbox a connected shell can wait for headroom, but cannot reserve a shared slot. If it cannot read the state, it proceeds. Direct execution, existing sessions and some sandboxes may skip the check. Clear the option before the next launch to opt out.

In **메인 → AI**, click a CPU, memory or control status column to sort. Select a row to open its process tree. With no agents detected, the dashboard starts with all processes for the current user. [Dark mode](docs/sessions-dark.png)

## Track agents and their remaining work

Open **에이전트** for per-tree CPU, memory, disk activity and listening ports. Previously observed children can stay visible after their parent exits. The app shows alerts locally. You can opt into macOS notifications and request a graceful exit.

Under **도구 실행**, enable subagent protection per project for Codex, Antigravity or Claude Code, or for one Claude Code or omp session. Current Claude Code versions can also match selected builds and tests locally. YEOYU receives no command text. [Example](docs/agents.png) · [Setup and limits in Korean](docs/usage.md#에이전트-보호)

## Build from the menu bar

Choose **빌드 · 테스트** in the menu bar, pick a trusted project, choose a task and click **Terminal에서 실행**. YEOYU schedules Swift and Cargo builds and tests with an adaptive worker count. For npm and pnpm, it schedules when a script starts. Install the tools first. Select a top CPU or memory user to inspect its process tree. The dashboard compares three-sample averages before and about 15 seconds after a scheduling action. Other apps also affect these readings.

The dashboard uses the heading **사용량이 큰 개발 작업** for the busiest development processes. A change in CPU or free memory does not prove that YEOYU caused it.

## What gets scheduled?

| How you start work | What YEOYU does |
| --- | --- |
| Launch a process as usual | Shows CPU and memory by project and process tree. |
| Open Codex, Claude Code, Antigravity (`agy`) or Gemini CLI from YEOYU | Waits for capacity, launches a new Terminal session, then releases the reservation after about 10 seconds and keeps monitoring. |
| `run --` | Schedules the start of a command. The command controls its own threads. |
| `batch`, `run jest`, `run playwright` | Recalculates concurrency before each new group. |
| [Orca](docs/orca.png) | Ask agents to reduce parallel work |

It never kills processes or automatically intercepts every command inside an agent session.

## Try the CLI

From the repository root after building, preview a batch and run three small commands with at most two running at once.

```sh
yeoyu="$PWD/dist/Yeoyu/yeoyu"
"$yeoyu" check
"$yeoyu" plan batch --max 2
"$yeoyu" batch --max 2 -- /bin/echo A ::: /bin/echo B ::: /bin/echo C
"$yeoyu" history
```

`plan` estimates capacity without starting work. If `wouldGrant` is zero, check `reason` and `queuePosition`. The default wait limit is 120 seconds per group.

Open [Disk](docs/disk.png) and click **작업 분석** to rank projects and registered Git worktrees by allocated size. Select a folder or run `yeoyu disk --worktrees .` for path-free JSON. Re-scan the same scope to see changes. Shared folders count once. An unmatched folder may still be in use. Below 5 GiB free, automatic scheduling admits one new managed build at a time.

<details>
<summary>Run builds and tests in your own project</summary>

Keep the same shell open and change to your project directory. Use the example that matches your tool and replace the sample paths.

```sh
"$yeoyu" run -- swift build -j 2
"$yeoyu" run jest -- src/a.test.js ::: src/b.test.js
"$yeoyu" run playwright -- tests/a.spec.ts ::: tests/b.spec.ts
```

Pass the executable and its arguments separately. Use `:::` to separate independent groups. Jest and Playwright use the binaries in the project's `node_modules/.bin`. YEOYU sets the worker count for each group. Avoid nested reservations and conflicting worker flags.

</details>

<details>
<summary>Connect or disconnect an agent</summary>

For a running Claude Code session, select **에이전트 → 프로젝트 보호 설정…**, verify the Git root and enable project protection. Check `/hooks` in Claude Code. For one session only, choose **도구 실행 → Claude Code → 플러그인 → 실행**. YEOYU identifies linked Node and Python tools using its launch records.

Choose **새 세션 → 자동 대기로 열기** to open a new Terminal session for that tool and project. Existing sessions and configuration stay intact. Only Bash and Zsh tasks that inherit the connection can wait and start automatically.

Use **메인 → AI 도구 연결 → 프로젝트 추가** to select a trusted Git folder and tool. Review the hooks in the host and start a new session. Existing files are preserved. Claude Code checks selected builds, tests and subagents. Codex and agy check subagents unless you include all shell calls, which also covers simple queries.

**에이전트 → 세션 예산** lets you prioritize a session or restrict background starts. Check the largest session and actual queue on the dashboard. Unconnected external commands cannot be held back.

Preflight hooks and the CLI share one budget. Each approval reserves one slot and 768 MiB for up to four seconds. This does not cap physical memory use.

- `"$yeoyu" agent claude --plugin` · `"$yeoyu" claude-protect-enable` / `"$yeoyu" claude-protect-disable`
- **Claude Code** · `"$yeoyu" agent claude --claude-hooks` · Only the session-start hint is sent. No tool-call hooks.
- **Codex and Antigravity** · From the Git root, preview `"$yeoyu" codex-hooks` or `"$yeoyu" agy-hooks`. Use `codex-enable` or `agy-enable` for project guidance and `codex-disable` or `agy-disable` to remove it. Existing files are preserved. Review local paths before trusting a hook and keep the files and backups out of version control.
- **Gemini CLI** · Launch with `"$yeoyu" agent gemini` for startup scheduling and monitoring.
- **Orca** · Optional automatic guidance targets up to three working local chats matching busy development tools by workspace. This opt-in persists and may incur model costs. Turn it off in the same menu. For just one chat, use **연동 설정** for a one-hour reservation. Agents keep their own commands and replies.

</details>

<details>
<summary>Install a local ZIP, update or uninstall</summary>

If you received a build, put the ZIP and its checksum in one directory. Run `shasum -a 256 -c YEOYU-2.19.0.zip.sha256` there. After verification, extract the archive, move the entire `Yeoyu` folder and open `Yeoyu.app`. The CLI links `yeoyu` and `orm` live beside the app.

Local builds are ad hoc signed. They have no Developer ID signature or Apple notarization. Another Mac may block execution. Keep security settings intact and request an approved build if blocked.

To update or remove the app, let jobs finish, disable optional hooks at the original path and quit from the menu bar. Replace the entire folder to update, or move it to the Trash to uninstall. Keep any shared legacy `OrcaResources` state.

</details>

## Architecture and privacy

The SwiftUI app and CLI share a per-user ledger. They lock it briefly to sample the system and allocate slots, then release the lock while jobs run. The ledger excludes raw commands, arguments, environment variables and project paths. Review timestamps and metrics in `report` before sharing. `status` and `sessions` include identifiers.

[System metrics](Sources/Telemetry) → [Broker and storage](Sources/orm/Broker.swift) → [Scheduler](Sources/orm/Scheduler.swift)

[Process ancestry](Sources/orm/AgentWatch.swift) → [Priority changes and rollback](Sources/orm/LiveRelief.swift) · [Preflight decisions](Sources/orm/ResourcePolicy.swift)

Only same-user workers are eligible. An unprivileged helper attempts rollback on exit or loss of contact. Optional preflight checks use the event type selected by the host. The host decides whether to retry.

<details>
<summary>Test the build and preview the product page</summary>

Run these checks from the repository root after building.

```sh
swift test -j 2
python3 Tests/distribution.py
python3 Tests/agents.py
python3 Tests/builds.py
python3 Tests/effect.py
python3 Tests/integration.py
```

Run `python3 -m http.server 4173 --bind 127.0.0.1 --directory docs` and open the [local preview](http://127.0.0.1:4173/). The interactive examples use simulated values.

</details>

[Allocation estimates](docs/analysis.png) · [Agent launcher](docs/tools.png) · [Contributing](CONTRIBUTING.md#english) · [Security](SECURITY.md#english) · [MIT license](LICENSE)

Additional resources in Korean · [Detailed CLI guide](docs/usage.md) · [Manual and architecture PDF](output/pdf/Yeoyu-Manual.pdf) · [Verification](docs/verification.md) · [ZIP instructions](Packaging/START-KO.txt) · [Open source references](Packaging/OPEN-SOURCE.txt)
