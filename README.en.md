# YEOYU · 여유

[한국어](README.md) · **English** · [日本語](README.ja.md) · [简体中文](README.zh-CN.md)

**A macOS menu bar app and CLI that schedules builds, tests and coding agents around available CPU and memory.**

See which projects are keeping your Mac busy. YEOYU learns how much memory each kind of job uses, delays new work under pressure and gradually restores concurrency as your Mac recovers. It runs locally without an account, a background service or Orca.

[Website and demo (Korean)](https://seongbeom.github.io/yeoyu/) · [Online manual (Korean)](https://seongbeom.github.io/yeoyu/manual.html)

![YEOYU showing CPU and memory by project and a batch waiting to start](docs/sessions.png)

## Quick start

**macOS 13+ · Apple Silicon and Intel · MIT**

Build from source with Xcode and its command line tools. If YEOYU or Orca Resources is already running, quit it from the menu bar first.

```sh
git clone https://github.com/seongbeom/yeoyu.git &&
cd yeoyu &&
./build.sh &&
open dist/Yeoyu/Yeoyu.app
```

Monitoring starts as soon as you open the app. Close the window and the menu bar still shows **running or waiting jobs**. You can use the CLI with the app closed.

The app and bundled PDF are currently in Korean. To launch an installed agent, choose **도구 실행** (Launch tools) → **폴더 선택** (Choose folder) → **실행** (Run). If the tool is missing, use **CLI 선택** (Choose CLI) to locate its executable. Each agent handles its own installation and sign-in.

## Reading automatic scheduling

The [menu](docs/menu.png) shows active jobs and why others wait. Click column headers to sort processes and forecasts. The concurrency target adapts to your Mac and counts each parallel build worker individually. Sustained pressure lowers the target without stopping work. After three stable samples, the target can rise one slot per sample.

## Installation and updates

Get the standard ZIP and checksum from [Releases](https://github.com/seongbeom/yeoyu/releases/latest). Choose **업데이트 확인** or opt into **자동 다운로드 및 설치**. Sparkle checks the signed GitHub Pages feed daily, downloads the update and reopens YEOYU when idle. Automatic installation is off by default. Upgrade manually once from 2.5 or earlier. This is an ad hoc build without Apple notarization. Run `./verify.sh` before contributing and `./verify.sh --release` before packaging.

## Schedule builds inside an agent session

Enable **세션 빌드 조절** (Schedule session builds) before launching a new agent. **추가 도구** (More tools) also lists OpenCode, GitHub Copilot, Aider and Cursor Agent (`cursor-agent`). The [diagnostics view](docs/diagnostics.png) tests command lookup and a simulated allocation. Check the session's request count to verify actual traffic.

Supported commands include Swift and Cargo `build` and `test`, `cargo check`, and npm or pnpm `run build` and `run test`. YEOYU adds `-j` only to bare Swift and Cargo commands. Builds in the same tool family and project run one at a time. Each `chain` step requires the previous step to succeed.

```sh
./dist/Yeoyu/yeoyu doctor --probe
./dist/Yeoyu/yeoyu plan build -- swift build
./dist/Yeoyu/yeoyu agent codex --auto-builds
```

Temporary launchers affect only the selected session's PATH. Absolute paths, shells that reset PATH and unsupported forms can bypass scheduling. End the session to disconnect. Temporary files with local paths may remain after a crash. Predictions use hashed directory identities. The AI prompt is copied locally and never sent by YEOYU.

## What gets scheduled?

| How you start work | What YEOYU does |
| --- | --- |
| Launch a process as usual | Shows CPU and memory by project and process tree. |
| Open Codex, Claude Code, Antigravity (`agy`) or Gemini CLI from YEOYU | Waits for capacity, launches a new Terminal session, then releases the reservation after about 10 seconds and keeps monitoring. |
| `run --` | Schedules the start of a command. The command controls its own threads. |
| `batch`, `run jest`, `run playwright` | Recalculates concurrency before each new group. |
| [Orca](docs/orca.png) | Copies instructions for you to paste into a chat. Scheduling applies when the agent runs commands through YEOYU. |

YEOYU leaves running tasks alone. It never kills processes or automatically intercepts every command inside an agent session.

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

- **Claude Code** · Use `"$yeoyu" agent claude --claude-hooks` for one session. Selected Jest and Playwright commands can prompt for approval. Omit the flag next time to disconnect.
- **Codex and Antigravity** · From the Git root, preview `"$yeoyu" codex-hooks` or `"$yeoyu" agy-hooks`. Use `codex-enable` or `agy-enable` for project guidance and `codex-disable` or `agy-disable` to remove it. Existing files are preserved. Review local paths before trusting a hook and keep the files and backups out of version control.
- **Gemini CLI** · Launch with `"$yeoyu" agent gemini` for startup scheduling and monitoring.
- **Orca** · Choose **도구 실행 → Orca → 지시문 복사** or run `"$yeoyu" instructions`. Include the installation path with `--local` only if you want to share it. The optional session lookup is read-only. YEOYU sends no chat messages.

</details>

<details>
<summary>Install a local ZIP, update or uninstall</summary>

If you received a build, put the ZIP and its checksum in one directory. Run `shasum -a 256 -c YEOYU-2.6.0.zip.sha256` there. After verification, extract the archive, move the entire `Yeoyu` folder and open `Yeoyu.app`. The CLI links `yeoyu` and `orm` live beside the app.

Local builds are ad hoc signed. They have no Developer ID signature or Apple notarization. Another Mac may block execution. Keep security settings intact and request an approved build if blocked.

To update or remove the app, let jobs finish, disable optional hooks at the original path and quit from the menu bar. Replace the entire folder to update, or move it to the Trash to uninstall. Keep any shared legacy `OrcaResources` state.

</details>

## Architecture and privacy

The SwiftUI app and CLI share a per-user ledger. They lock it briefly to sample the system and allocate slots, then release the lock while jobs run. The ledger excludes raw commands, arguments, environment variables and project paths. Review timestamps and metrics in `report` before sharing. `status` and `sessions` include identifiers.

[System metrics](Sources/Telemetry) → [Broker and storage](Sources/orm/Broker.swift) → [Scheduler](Sources/orm/Scheduler.swift)

<details>
<summary>Test the build and preview the product page</summary>

Run these checks from the repository root after building.

```sh
swift test -j 2
python3 Tests/distribution.py
python3 Tests/agents.py
python3 Tests/builds.py
python3 Tests/integration.py
```

Run `python3 -m http.server 4173 --bind 127.0.0.1 --directory docs` and open the [local preview](http://127.0.0.1:4173/). The interactive examples use simulated values.

</details>

[Allocation estimates](docs/analysis.png) · [Agent launcher](docs/tools.png) · [Contributing](CONTRIBUTING.md#english) · [Security](SECURITY.md#english) · [MIT license](LICENSE)

Additional resources in Korean · [Detailed CLI guide](docs/usage.md) · [Manual and architecture PDF](output/pdf/Yeoyu-Manual.pdf) · [Verification](docs/verification.md) · [ZIP instructions](Packaging/START-KO.txt) · [Open source references](Packaging/OPEN-SOURCE.txt)
