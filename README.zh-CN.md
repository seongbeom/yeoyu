# YEOYU · 여유

[한국어](README.md) · [English](README.en.md) · [日本語](README.ja.md) · **简体中文**

**YEOYU 是一款 macOS 菜单栏应用，也提供命令行工具。它会根据可用的 CPU 和内存资源，安排构建、测试和编程智能体的启动时机。**

你可以看到哪些项目占用了 Mac 的资源。YEOYU 会根据每类任务的实际内存用量预测需求。负载过高时，新任务会排队等待。系统恢复稳定后，并发数会逐步回升。所有调度都在本机完成，无需注册账号、安装后台服务或使用 Orca。

[产品介绍与演示（韩语）](https://seongbeom.github.io/yeoyu/) · [在线手册（韩语）](https://seongbeom.github.io/yeoyu/manual.html)

![YEOYU 显示各项目的 CPU 和内存用量，以及正在等待的下一批任务](docs/sessions.png)

## 快速开始

**macOS 13 及以上版本 · Apple Silicon 和 Intel · MIT**

从源码构建需要 Xcode 及其命令行工具。如果 YEOYU 或 Orca Resources 已在运行，请先从菜单栏退出。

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

## 安装和更新

从[官方发布页](https://github.com/seongbeom/yeoyu/releases/latest)获取普通 ZIP 和校验文件。选择 **업데이트 확인** 或启用 **자동 다운로드 및 설치**。自动安装默认关闭。启用后 Sparkle 每天检查 GitHub Pages 上的签名更新源，下载新版并在空闲时重新启动。2.5 及更早版本首次升级需手动安装。此版本未经 Apple 公证。贡献代码前请运行 `./verify.sh`，分发前请运行 `./verify.sh --release`。

## 请求智能体降低负载

在菜单栏启用一次 **Orca 자동 안내** 即可，重启后仍然有效。压力持续升高时，YEOYU 请求所有项目中最多三个正在工作的本地聊天暂缓新构建与测试。如果五分钟内恢复稳定，则请求仍在工作的原聊天逐步恢复。此选项也适用于今后的聊天，可能产生模型费用。可在同一菜单关闭。如只需指定一个聊天，请使用 **개별 선택**。YEOYU 不接收命令或回复。

每个选定的聊天可单独启用一小时。连续两次高负载后请求暂停一次，随后五分钟内恢复稳定则请求逐步恢复一次。发送可能会触发模型调用。接收不保证执行。关闭聊天开关即可停用。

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

- **Claude Code** · `"$yeoyu" agent claude --claude-hooks` · 仅提供会话启动提示，不使用工具调用前的钩子。
- **Codex 和 Antigravity** · 在 Git 根目录运行 `"$yeoyu" codex-hooks` 或 `"$yeoyu" agy-hooks` 预览配置。用 `codex-enable` 或 `agy-enable` 启用项目启动提示，用 `codex-disable` 或 `agy-disable` 解除。已有文件会保留。信任钩子前请核对本地路径，配置及备份文件不要提交到版本库。
- **Gemini CLI** · 使用 `"$yeoyu" agent gemini` 调整启动时机并监测后续资源用量。
- **Orca** · 每个选定的聊天可单独启用一小时。连续两次高负载后请求暂停一次，随后五分钟内恢复稳定则请求逐步恢复一次。发送可能会触发模型调用。接收不保证执行。关闭聊天开关即可停用。

</details>

<details>
<summary>从本地 ZIP 安装、更新或卸载</summary>

如果收到了构建产物，请将 ZIP 和校验文件放在同一个目录中，并在该目录运行 `shasum -a 256 -c YEOYU-2.8.0.zip.sha256`。验证通过后解压，移动整个 `Yeoyu` 文件夹，再打开 `Yeoyu.app`。CLI 链接 `yeoyu` 和 `orm` 与应用位于同一目录。

本地构建仅使用 ad hoc 签名，没有 Developer ID 签名，也未经 Apple 公证。其他 Mac 可能会阻止运行。遇到这种情况，请保留现有安全设置并申请获批的版本。

更新或卸载前，请等待任务完成，在原安装路径解除可选钩子，然后从菜单栏退出。更新时替换整个文件夹，卸载时将文件夹移到废纸篓。请保留与旧版共享的 `OrcaResources` 数据。

</details>

## 架构与隐私

SwiftUI 应用和 CLI 共享当前用户的状态文件。采集系统指标和分配资源时会短暂加锁，任务运行期间会释放锁。状态文件不保存原始命令、参数、环境变量或项目路径。分享 `report` 前请检查时间戳和指标。`status` 和 `sessions` 的输出含有标识符。

[系统指标](Sources/Telemetry) → [协调与存储](Sources/orm/Broker.swift) → [调度器](Sources/orm/Scheduler.swift)

<details>
<summary>验证构建并预览产品介绍页</summary>

构建完成后，在仓库根目录运行以下测试。

```sh
swift test -j 2
python3 Tests/distribution.py
python3 Tests/agents.py
python3 Tests/builds.py
python3 Tests/integration.py
```

运行 `python3 -m http.server 4173 --bind 127.0.0.1 --directory docs`，然后打开[本地预览](http://127.0.0.1:4173/)。交互演示使用模拟数据。

</details>

[分配预测](docs/analysis.png) · [智能体启动界面](docs/tools.png) · [贡献指南](CONTRIBUTING.md#简体中文) · [安全说明](SECURITY.md#简体中文) · [MIT 许可证](LICENSE)

韩语资料 · [CLI 详细指南](docs/usage.md) · [使用手册与架构图 PDF](output/pdf/Yeoyu-Manual.pdf) · [验证记录](docs/verification.md) · [ZIP 使用说明](Packaging/START-KO.txt) · [参考的开源项目](Packaging/OPEN-SOURCE.txt)
