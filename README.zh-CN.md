# YEOYU — macOS AI 编程助手 CPU 和内存监控工具

[한국어](README.md) · [English](README.en.md) · [日本語](README.ja.md) · **简体中文**

**多个 AI 同时构建和测试，也给 Mac 留点余量。**

YEOYU 是一款免费开源的 Mac 菜单栏应用，适用于 Claude Code、Codex CLI、Antigravity (agy) 和 omp。按会话查看 CPU 和内存占用，持续高负载时自动调低部分构建和测试的 CPU 优先级。

macOS 13+ · Apple Silicon & Intel · MIT · [产品介绍](https://seongbeom.github.io/yeoyu/en.html) · [更新说明](CHANGELOG.md) · [ZIP 2.18.2](https://github.com/seongbeom/yeoyu/releases/tag/v2.18.2) · [使用手册](https://seongbeom.github.io/yeoyu/manual.zh-CN.html) · [PDF](output/pdf/Yeoyu-Manual-zh-CN.pdf)

如果已连接 Claude Code，在 **AI 도구 연결 → 모든 프로젝트** 中看到 **규칙 갱신** 时，请确认修复并重新打开 Claude Code。应用更新不会自动改写用户设置。 Claude Code 在启动名额被占用或内存恢复期间会自动复查，最长 10 秒。

**开发版语言设置** — 主页齿轮 → **语言**，可选择韩语、英语、日语或简体中文。**macOS · Auto** 在启动时采用系统首选语言。菜单、主页、设置和连接提示支持切换，部分诊断与 CLI 输出仍为韩语。2.18.2 尚无此选项。

## Homebrew · 安装

需要 Homebrew 和 Xcode 15 或更高版本。在本机编译后打开菜单栏应用。

```sh
brew tap seongbeom/yeoyu https://github.com/seongbeom/yeoyu.git &&
brew install --formula seongbeom/yeoyu/yeoyu &&
open "$(brew --prefix yeoyu)/Yeoyu.app"
```

**Homebrew update** · `brew update && brew upgrade seongbeom/yeoyu/yeoyu`

## YEOYU 2.18.2 · 发布

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/sessions-dark.png">
  <img src="docs/sessions.png" alt="各 AI 的 CPU 和内存用量、等待原因及调整前后的变化">
</picture>

点击工具名称即可查看开机以来允许和暂缓的请求数。在设置中打开更新提醒，新版本可用时，菜单栏会显示箭头，主界面会显示提示。图中的 2.19.0 仅为示例。

<details>
<summary>主窗口中的更新提醒</summary>

![主窗口中的更新提醒](docs/update-available.png)
![主窗口中的更新提醒 · 2.19.0](docs/update-ready.png)

</details>

Homebrew 源码安装需使用 Xcode，升级需要手动操作。只有 ZIP 版支持自动安装签名更新。 [Offline team bundle](Packaging/TEAM.md)

## 如何连接 Claude Code？

在“AI 도구 연결 → 모든 프로젝트”中确认后，YEOYU 将 `PreToolUse` 规则加入 `~/.claude/settings.json`。新的本机会话会在指定的构建、测试或子代理启动前调用 YEOYU。标准输入已关闭，只传递任务类别，不传递命令原文或提示词。暂缓后需要工具重新请求。请在主界面检查实际响应次数，移动应用前点击“해제…”断开连接。

## 内存不足时会发生什么？

![构建优先级降低、新测试请求被暂缓和终端任务等待示例](docs/flow-en.png)

运行中的构建会继续。被暂缓的请求必须由已连接的工具重试。自动等待的 Shell 最多等待 120 秒，在资源恢复后启动任务。允许请求并不代表命令已执行。

[实测与限制](docs/verification.md) · [English](README.en.md)

## 打开应用后，哪些功能会自动生效？

**单击菜单栏的图表即可打开主面板。** 右键单击图表或点击窗口右上角的 **•••** 可打开快捷菜单。

**打开应用即可自动调节。** 当系统持续高负载时，YEOYU 会暂时调低已识别智能体下部分高 CPU 占用子进程的优先级，负载稳定后逐个恢复。任务可能耗时更长。可在 **에이전트** 或通过 `yeoyu effect` 查看实际调整次数，在菜单栏的 **AI 작업 우선순위 자동 조절** 关闭此功能。

**继续使用熟悉的终端或 IDE** · 首次启动时或在 **메인 → AI 도구 연결 → 모든 프로젝트** 选择 Claude Code、Codex、Antigravity 或 omp 并确认。重新打开工具。用户级钩子或扩展适用于读取默认配置的新本地会话。资源紧张时拒绝新子智能体和指定的构建、测试，工具需重新请求。命令在工具端筛选，原文不会传给 YEOYU。在主界面检查实际响应。移动或卸载前请在原界面断开连接，变更过的文件会保留。[设置界面](docs/user-guard.png)

**仅适用于 Codex CLI** · 在终端运行 `codex`，启动时选择 **Review hooks**，或在 Codex CLI 中输入 `/hooks`，然后打开 **PreToolUse**。条目可能显示为 **Unnamed hook**。[核对来源和命令](docs/codex-approval.png)后，只批准需要的条目。如果只用 IDE 内置聊天，请跳过此步骤。CLI 的批准不能证明内置聊天已受保护。

## 安装和更新

请先核对[公开版本](https://github.com/seongbeom/yeoyu/releases/latest)。校验同版本的 ZIP 和校验文件，将解压后的整个 Yeoyu 文件夹移到固定位置，再打开 Yeoyu.app。此版本没有 Developer ID 签名，也未经过 Apple 公证。如果 macOS 阻止启动，请保留安全设置。

选择 **업데이트 확인** 或启用 **자동 다운로드 및 설치**。自动安装默认关闭。启用后 Sparkle 每天检查 GitHub Pages 上的签名更新源，下载新版并在空闲时重新启动。2.5 及更早版本首次升级需手动安装。贡献代码前请运行 `./verify.sh`，分发前请运行 `./verify.sh --release`。

### 快速开始

使用 Xcode 和命令行工具构建公开的默认分支。如果已有源码，在该目录中只执行最后两行。请先退出旧应用。

```sh
git clone https://github.com/seongbeom/yeoyu.git &&
cd yeoyu &&
./build.sh &&
open dist/Yeoyu/Yeoyu.app
```

打开应用后，监测会立即开始。关闭窗口后，菜单栏仍会显示 **运行中或等待中的任务数**。退出应用后，CLI 仍可独立使用。

目前应用界面和随附的 PDF 使用韩语。要启动已安装的智能体，请依次选择 **도구 실행**（启动工具）→ **폴더 선택**（选择文件夹）→ **실행**（运行）。如果找不到工具，请通过 **CLI 선택**（选择 CLI）指定可执行文件。各个工具需要单独安装和登录。

## 如何查看自动调度

[菜单](docs/menu.png)显示正在运行的任务数和等待原因。点击列标题可对进程和预测结果排序。并发目标根据 Mac 的状态自动调整，并行构建按工作进程数计算。持续高负载时，系统会降低目标并保留正在运行的任务。连续三次检测到稳定状态后，逐个恢复名额。

点击右上角 **설정**（⌘,），管理自动调节、工具连接、通知、清理及更新。通知和空闲退出请求默认关闭。仅在确认或明确为该会话开启规则后请求正常退出。只有经过选择与确认的缓存和过期 Git 注册记录才会移入废纸篓。[设置界面](docs/settings.png)

主界面显示优先级调整、等待后分配以及降低并行度的次数。即使其他会话释放了内存，也会将单个会话的内存突增计入预测。[各工具的响应](docs/connections.png)

**同时使用多个 AI 时**，在 **도구 실행** 中选择文件夹和工具。新会话默认开启 **새 셸 작업 자동 대기**。受支持的 Bash 和 Zsh 任务共享队列，应用会为未来 6 秒的预计内存增长预留空间。在 **에이전트** 中查看实际收到的请求。响应次数包含初始化检查。只读环境中的已连接 shell 可以等待资源恢复，但无法预留执行名额。无法读取状态时将直接执行。直接执行、已有会话及部分沙盒环境可能跳过检查。下次启动时可以取消勾选。

在 **메인 → AI** 中，点击 CPU、内存或调整状态列即可排序。选择一行可打开该会话的进程树。未检测到 AI 时，默认显示当前用户的全部进程。[深色模式](docs/sessions-dark.png)

## 查看智能体及其遗留任务

在 **에이전트** 中查看进程树的 CPU、内存、磁盘读写与监听端口。父进程退出后，已观测到的子进程仍可跟踪。可选择开启 macOS 通知，不强制结束进程。

在 **도구 실행** 中为 Codex、Antigravity 和 Claude Code 按项目启用子智能体保护，或仅为当前 Claude Code 和 omp 会话启用。新版 Claude Code 还能在本地筛选部分构建和测试。YEOYU 不接收命令原文。[示例](docs/agents.png) · [设置和限制（韩语）](docs/usage.md#에이전트-보호)

## 从菜单栏构建

从菜单栏选择 **빌드 · 테스트**，选择可信的项目和操作，在 Terminal 中运行。Swift 和 Cargo 支持调整启动时机和并行度，npm 与 pnpm 只调整启动时机。请先安装工具。点击 CPU 或内存占用最高的开发任务可以展开进程树。面板对比调整前和约 15 秒后的各三次采样平均值，其他应用也会影响结果。

在 **사용량이 큰 개발 작업** 下可以点开高负载进程。CPU 和可用内存的变化也可能来自其他应用。

## 哪些任务可以调度？

| 启动方式 | YEOYU 的行为 |
| --- | --- |
| 像平时一样启动进程 | 按项目和进程树显示 CPU 和内存用量。 |
| 从 YEOYU 启动 Codex、Claude Code、Antigravity（`agy`）或 Gemini CLI | 等待资源充足后，在“终端”中新开会话。约 10 秒后释放预留资源，随后继续监测。 |
| `run --` | 调整命令的启动时机，线程数由命令本身决定。 |
| `batch`、`run jest`、`run playwright` | 每批任务开始前重新计算并发数。 |
| [Orca](docs/orca.png) | 请求智能体降低负载 |

YEOYU 不会强制结束正在运行的进程，也不会自动拦截智能体会话中的所有命令。

## 试用 CLI

构建完成后，在仓库根目录运行以下示例。先预览资源分配，再运行三个简单的命令，最多同时运行两个。

```sh
yeoyu="$PWD/dist/Yeoyu/yeoyu"
"$yeoyu" check
"$yeoyu" plan batch --max 2
"$yeoyu" batch --max 2 -- /bin/echo A ::: /bin/echo B ::: /bin/echo C
"$yeoyu" history
```

`plan` 只估算可分配的资源，不会启动任务。如果 `wouldGrant` 为 0，请查看 `reason` 和 `queuePosition`。每批任务的默认等待上限为 120 秒。

在[磁盘界面](docs/disk.png)点击 **작업 분석**，按占用空间查看项目和已注册的 Git 工作树。也可以选择文件夹，或运行 `yeoyu disk --worktrees .` 获取不含路径的 JSON。再次测量相同范围即可查看变化。共享文件夹只统计一次，未匹配的文件夹可能仍在使用。当可用空间不足 5 GiB 时，自动调度每次只启动一个新的受管构建。

<details>
<summary>在自己的项目中运行构建和测试</summary>

在同一个终端会话中切换到项目目录。选择适合你的工具的示例，并替换示例路径。

```sh
"$yeoyu" run -- swift build -j 2
"$yeoyu" run jest -- src/a.test.js ::: src/b.test.js
"$yeoyu" run playwright -- tests/a.spec.ts ::: tests/b.spec.ts
```

请将可执行文件和参数分开传入，用 `:::` 分隔相互独立的任务组。对于 Jest 和 Playwright，YEOYU 会使用项目中 `node_modules/.bin` 下的可执行文件，按批次设置工作进程数。请避免嵌套申请资源或传入冲突的并发参数。

</details>

<details>
<summary>连接或断开智能体</summary>

对于已启动的 Claude Code，在 **에이전트 → 프로젝트 보호 설정…** 中确认 Git 根目录并启用项目保护。通过 `/hooks` 检查是否生效。仅本次使用时，选择 **도구 실행 → Claude Code → 플러그인 → 실행**。YEOYU 会根据启动记录识别由其启动的 Node 和 Python 工具。

选择 **새 세션 → 자동 대기로 열기**，即可在新终端会话中打开同一工具和项目。已有会话和配置保持不变。只有继承连接的 Bash 或 Zsh 任务才能等待并自动开始。

在 **메인 → AI 도구 연결 → 프로젝트 추가** 中选择受信任的 Git 文件夹和工具。审核钩子后启动新会话。已有配置保持不变。Claude Code 检查指定的构建、测试和子智能体，Codex 和 agy 默认只检查子智能体。选中所有 Shell 调用后，简单查询也可能被暂缓。

**에이전트 → 세션 예산** 可设置优先级或限制后台任务启动。在主界面查看占用内存最多的会话和实际等待数。无法阻止未连接的外部命令。

执行前钩子和 CLI 使用同一预算。每次批准都会预留一个执行名额和 768 MiB，最长四秒。这不会限制实际内存用量。

- `"$yeoyu" agent claude --plugin` · `"$yeoyu" claude-protect-enable` / `"$yeoyu" claude-protect-disable`
- **Claude Code** · `"$yeoyu" agent claude --claude-hooks` · 仅提供会话启动提示，不使用工具调用前的钩子。
- **Codex 和 Antigravity** · 在 Git 根目录运行 `"$yeoyu" codex-hooks` 或 `"$yeoyu" agy-hooks` 预览配置。用 `codex-enable` 或 `agy-enable` 启用项目启动提示，用 `codex-disable` 或 `agy-disable` 解除。已有文件会保留。信任钩子前请核对本地路径，配置及备份文件不要提交到版本库。
- **Gemini CLI** · 使用 `"$yeoyu" agent gemini` 调整启动时机并监测后续资源用量。
- **Orca** · 可选的自动提示最多发送到三个与高负载开发工具工作目录匹配的本地活动聊天。选择会在重启后保留，可能产生模型费用，可从菜单关闭。如需指定单个聊天，可从 **연동 설정** 预约一小时。不接收命令或回复。

</details>

<details>
<summary>从本地 ZIP 安装、更新或卸载</summary>

如果收到了构建产物，请将 ZIP 和校验文件放在同一个目录中，并在该目录运行 `shasum -a 256 -c YEOYU-2.18.2.zip.sha256`。验证通过后解压，移动整个 `Yeoyu` 文件夹，再打开 `Yeoyu.app`。CLI 链接 `yeoyu` 和 `orm` 与应用位于同一目录。

本地构建仅使用 ad hoc 签名，没有 Developer ID 签名，也未经 Apple 公证。其他 Mac 可能会阻止运行。遇到这种情况，请保留现有安全设置并申请获批的版本。

更新或卸载前，请等待任务完成，在原安装路径解除可选钩子，然后从菜单栏退出。更新时替换整个文件夹，卸载时将文件夹移到废纸篓。请保留与旧版共享的 `OrcaResources` 数据。

</details>

## 架构与隐私

SwiftUI 应用和 CLI 共享当前用户的状态文件。采集系统指标和分配资源时会短暂加锁，任务运行期间会释放锁。状态文件不保存原始命令、参数、环境变量或项目路径。分享 `report` 前请检查时间戳和指标。`status` 和 `sessions` 的输出含有标识符。

[系统指标](Sources/Telemetry) → [协调与存储](Sources/orm/Broker.swift) → [调度器](Sources/orm/Scheduler.swift)

[进程父子关系](Sources/orm/AgentWatch.swift) → [调整和恢复优先级](Sources/orm/LiveRelief.swift) · [启动前检查](Sources/orm/ResourcePolicy.swift)

仅调节同一用户的子进程。应用退出或失去联系时，无额外权限的辅助进程会尝试恢复优先级。启动前检查只使用工具选定的事件类型，是否重试由工具决定。

<details>
<summary>验证构建并预览产品介绍页</summary>

构建完成后，在仓库根目录运行以下测试。

```sh
swift test -j 2
python3 Tests/distribution.py
python3 Tests/agents.py
python3 Tests/builds.py
python3 Tests/effect.py
python3 Tests/integration.py
```

运行 `python3 -m http.server 4173 --bind 127.0.0.1 --directory docs`，然后打开[本地预览](http://127.0.0.1:4173/)。交互演示使用模拟数据。

</details>

[分配预测](docs/analysis.png) · [智能体启动界面](docs/tools.png) · [贡献指南](CONTRIBUTING.md#简体中文) · [安全说明](SECURITY.md#简体中文) · [MIT 许可证](LICENSE)

韩语资料 · [CLI 详细指南](docs/usage.md) · [使用手册与架构图 PDF](output/pdf/Yeoyu-Manual.pdf) · [验证记录](docs/verification.md) · [ZIP 使用说明](Packaging/START-KO.txt) · [参考的开源项目](Packaging/OPEN-SOURCE.txt)
