import Foundation

enum InterfaceLanguage: String, CaseIterable {
  case system, ko, en, ja
  case zh = "zh-Hans"

  var title: String {
    switch self {
    case .system: return "macOS · Auto"
    case .ko: return "한국어"
    case .en: return "English"
    case .ja: return "日本語"
    case .zh: return "简体中文"
    }
  }

  static func resolve(_ preferred: [String]) -> Self {
    for identifier in preferred {
      switch identifier.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first {
      case "ko": return .ko
      case "en": return .en
      case "ja": return .ja
      case "zh": return .zh
      default: continue
      }
    }
    return .en
  }

  func text(_ key: String) -> String {
    guard self != .ko, let entry = Self.catalog[key] else { return key }
    switch self {
    case .ja: return entry.ja
    case .zh: return entry.zh
    default: return entry.en
    }
  }

  // Embedded so the command-line build and the app use the same catalog.
  static let catalog: [String: (en: String, ja: String, zh: String)] = [
    "스왑 급증 표본": ("Swap spikes", "スワップ急増", "交换内存激增"),
    "신규 배정 중단 표본": ("Zero capacity samples", "新規割当停止", "暂停分配样本"),
    "관리 작업 대기 합계": ("Managed queue time", "管理対象の合計待ち時間", "托管任务排队总时间"),
    "병렬도 축소": ("Reduced parallelism", "並列数の削減", "减少并行度"),
    "보류 이유": ("Hold reasons", "保留理由", "暂缓原因"),
    "스왑": ("Swap", "スワップ", "交换内存"),
    "시작 예약": ("Reserved starts", "開始予約", "启动预留"),
    "세션 예산": ("Session budget", "セッション予算", "会话预算"),
    "기타": ("Other", "その他", "其他"),
    "리포트": ("Reports", "レポート", "报告"),
    "일일 리포트": ("Daily report", "日次レポート", "每日报告"),
    "오늘": ("Today", "今日", "今天"),
    "시작 검사": ("Start checks", "開始前チェック", "启动检查"),
    "통과 횟수": ("Allowed", "許可回数", "通过次数"),
    "시작 보류 횟수": ("Holds", "保留回数", "暂缓次数"),
    "우선순위 낮춤 횟수": ("Priority reductions", "優先度の引き下げ", "降低优先级次数"),
    "복원 횟수": ("Restored", "復元回数", "恢复次数"),
    "CPU 90% 이상 표본": ("CPU ≥ 90% samples", "CPU 90%以上の標本", "CPU ≥ 90% 样本"),
    "메모리 위험 표본": ("Critical memory samples", "メモリ危険時の標本", "内存危急样本"),
    "Claude 재확인 후 통과": ("Claude allowed on retry", "Claude 再確認後に許可", "Claude 复查后通过"),
    "시간대별 기록": ("Hourly activity", "時間別の記録", "每小时活动"),
    "도구별 시작 검사": ("Checks by tool", "ツール別チェック", "各工具检查"),
    "우선순위 조절 전후": ("Before and after priority changes", "優先度調整の前後", "优先级调整前后"),
    "복원 전 종료": ("Ended before restore", "復元前に終了", "恢复前结束"),
    "조절 오류": ("Adjustment errors", "調整エラー", "调整错误"),
    "리포트를 저장하지 못했습니다.": ("Report could not be saved.", "保存できませんでした。", "无法保存报告。"),
    "아직 비교할 전후 측정값이 없습니다.": ("No paired readings yet.", "比較できる測定値がありません。", "暂无成对测量数据。"),
    "이 날짜에는 관측 기록이 없습니다.": ("No observations for this date.", "この日の記録はありません。", "当天无观测记录。"),
    "조절 직전과 약 15초 후의 Mac 전체 평균입니다. 다른 작업의 영향도 포함됩니다.": (
      "Mac averages before and about 15 seconds later include other activity.",
      "調整直前と約15秒後のMac全体の平均です。他の作業の影響も含みます。", "调整前与约15秒后的整机均值，包含其他任务的影响。"
    ),
    "검사 횟수에는 재시도가 포함됩니다. 약 1분마다 관측하며 빈 시간은 집계하지 않습니다. 이 Mac에 7일간 보관합니다.": (
      "Checks include retries. Samples are taken about once a minute. Gaps are excluded. Stored on this Mac for seven days.",
      "再試行を含みます。約1分ごとに観測し、欠測時間を除いてこのMacに7日間保存します。", "检查包含重试。约每分钟采样一次，排除缺失时段，在本机保存七天。"
    ),
    "자동 재확인": ("Auto retry", "自動再確認", "自动复查"),
    "중복 제외 · 반복되면 Claude Code를 다시 여세요.": (
      "Likely duplicates excluded. Reopen Claude Code if this persists.",
      "重複候補を除外。続く場合は Claude Code を開き直してください。", "已排除疑似重复项。如持续出现，请重新打开 Claude Code。"
    ),
    "YEOYU 설정": ("YEOYU Settings", "YEOYU 設定", "YEOYU 设置"),
    "언어": ("Language", "言語", "语言"),
    "사용 설명서": ("Manual", "ガイド", "手册"),
    "자동 조절": ("Auto control", "自動調整", "自动调节"),
    "도구 연결": ("Tools", "ツール連携", "工具连接"),
    "알림과 기준": ("Alerts", "通知と基準", "提醒与阈值"),
    "폴더와 정리": ("Cleanup", "整理", "清理"),
    "업데이트": ("Updates", "アップデート", "更新"),
    "설정 항목": ("Category", "カテゴリ", "分类"),
    "완료": ("Done", "完了", "完成"),
    "켬": ("On", "オン", "开"),
    "끔": ("Off", "オフ", "关"),
    "도구 설정은 다음 실행부터 적용됩니다.": (
      "Tool settings apply on next launch.", "ツール設定は次回の起動から反映されます。", "工具设置下次启动时生效。"
    ),
    "변경한 설정은 바로 적용됩니다.": ("Changes apply immediately.", "変更はすぐに反映されます。", "更改立即生效。"),
    "새 작업 대기 중": ("New tasks waiting", "新規タスク待機中", "新任务等待中"),
    "CPU 부하 완화 중": ("Reducing CPU load", "CPU 負荷を軽減中", "正在降低 CPU 负载"),
    "사용량 확인 중": ("Checking usage", "使用量を確認中", "正在检查用量"),
    "사용량만 표시 중": ("Monitoring only", "監視のみ", "仅监控"),
    "CPU와 메모리가 부족하면 연결한 작업의 시작을 늦춥니다. 끄면 대기 중인 작업이 시작될 수 있습니다.": (
      "Delay connected tasks under CPU or memory pressure. Turning this off may start waiting tasks.",
      "CPU やメモリの負荷が高いと連携タスクの開始を遅らせます。オフにすると待機中のタスクが始まる場合があります。",
      "CPU 或内存压力高时延迟已连接的任务。关闭后可能启动等待中的任务。"
    ),
    "실행 중인 AI 작업의 CPU 우선순위 낮추기": (
      "Lower CPU priority for running AI tasks", "実行中の AI タスクの CPU 優先度を下げる", "降低运行中 AI 任务的 CPU 优先级"
    ),
    "다른 앱이 CPU를 먼저 쓰도록 합니다. 부하가 줄면 원래 우선순위로 복원합니다.": (
      "Give other apps priority. Restore the original priority when load drops.",
      "他のアプリを優先し、負荷が下がると元に戻します。", "优先让其他应用使用 CPU。负载降低后恢复原优先级。"
    ),
    "자동 대기로 연 세션에서 확인한 횟수입니다. 시작 준비 작업도 포함됩니다. 일반 터미널의 AI 도구별 기록은 도구 연결에서 확인하세요.": (
      "Includes startup checks in sessions with automatic waiting. See Tools for terminal activity.",
      "自動待機セッションの起動準備も含みます。ターミナルの履歴はツール連携で確認できます。", "包括自动等待会话的启动检查。终端记录见工具连接。"
    ),
    "도구 연결 설정 보기": ("View tool settings", "ツール連携を開く", "查看工具设置"),
    "모든 프로젝트에서 실행 전 보호 설정…": (
      "Set up checks for all projects…", "全プロジェクトの実行前チェックを設定…", "设置所有项目的运行前检查…"
    ),
    "YEOYU에서 직접 여는 세션": ("Sessions launched from YEOYU", "YEOYU から起動するセッション", "从 YEOYU 启动的会话"),
    "아래 두 옵션은 다음에 ‘도구 실행’으로 여는 세션부터 적용됩니다. 명령 원문과 대화는 받지 않습니다.": (
      "These options apply to new sessions opened with Launch. YEOYU receives no command text or chats.",
      "以下は「起動」で開く次のセッションから有効です。コマンド本文や会話は受信しません。", "以下选项适用于通过“启动”打开的新会话。YEOYU 不接收命令原文或对话。"
    ),
    "시작할 때 빌드 병렬도 조절": ("Set build concurrency at launch", "起動時にビルド並列数を調整", "启动时调整构建并行度"),
    "지원 도구가 동시에 처리할 작업 수를 정합니다. 사용자가 직접 지정한 값이 우선합니다.": (
      "Set parallel jobs for supported tools. Explicit user values take precedence.",
      "対応ツールの並列数を設定します。手動設定を優先します。", "设置支持工具的并发任务数。手动指定值优先。"
    ),
    "새 셸 작업 자동 대기": ("Automatically wait before shell tasks", "新規シェルタスクを自動待機", "新 Shell 任务自动等待"),
    "연결한 Bash·Zsh가 최대 120초 기다립니다. 읽기 전용이면 자리를 예약하지 않고 여유만 확인합니다. 상태를 읽을 수 없으면 통과합니다.": (
      "Connected Bash and Zsh wait up to 120 seconds. Read-only checks reserve nothing. If status is unavailable, commands proceed.",
      "連携した Bash・Zsh は最大120秒待機します。読み取り専用なら予約せず確認します。状態が読めない場合は実行します。",
      "已连接的 Bash 和 Zsh 最多等待 120 秒。只读检查不预留资源。无法读取状态时放行。"
    ),
    "다음 세션부터 대기할 작업": ("Wait for", "次回の待機対象", "下次等待对象"),
    "지원 빌드·테스트만": ("Supported builds and tests", "対応ビルドとテスト", "支持的构建与测试"),
    "모든 셸 명령": ("All shell commands", "すべてのシェルコマンド", "所有 Shell 命令"),
    "빌드만 선택하면 조회는 즉시 실행합니다. 직접 실행·별도 스크립트·절대 경로는 빠질 수 있습니다.": (
      "Builds only lets reads proceed immediately. Direct calls, scripts and absolute paths may be missed.",
      "ビルドのみの場合、参照は即時実行します。直接実行、スクリプト、絶対パスは検出できない場合があります。", "仅构建模式下查询立即执行。直接调用、脚本或绝对路径可能漏检。"
    ),
    "이 Mac을 켠 뒤 확인한 AI 작업": ("AI checks since startup", "起動後の AI チェック", "开机以来的 AI 检查"),
    "연결한 도구에 YEOYU가 돌려준 응답입니다. 이전 버전의 공용 훅은 전체 집계에만 포함됩니다.": (
      "Responses to connected tools. Legacy shared hooks appear only in totals.",
      "連携ツールへの応答です。旧共通フックは合計のみに含みます。", "已连接工具的响应。旧版共享钩子仅计入总数。"
    ),
    "프로젝트와 세션별 기록도 포함합니다. 도구를 연결한 뒤 새로 열면 다음 작업부터 확인합니다.": (
      "Includes project and session records. Reopen a connected tool to begin checks.",
      "プロジェクトとセッションの記録を含みます。連携後にツールを開き直してください。", "包括项目和会话记录。连接后重新打开工具即可开始检查。"
    ),
    "도구 실행 열기…": ("Launch a tool…", "ツールを起動…", "启动工具…"),
    "macOS 알림 받기": ("macOS notifications", "macOS 通知", "macOS 通知"),
    "기준을 계속 넘으면 한 번만 알립니다. 꺼도 앱에 주의가 표시됩니다.": (
      "Notify once for sustained high usage. In-app warnings stay visible.",
      "超過が続くと一度だけ通知します。アプリ内の警告は常に表示します。", "持续超限时通知一次。应用内警告始终显示。"
    ),
    "AI 한 세션 전체": ("AI session", "AI セッション全体", "整个 AI 会话"),
    "프로세스 하나": ("Single process", "単一プロセス", "单个进程"),
    "CPU 100%는 한 코어입니다. 이 기준은 주의 표시에 쓰이며 자동 조절의 기준과 별개입니다.": (
      "100% CPU is one core. These thresholds affect alerts only.",
      "CPU 100% は1コアです。この基準は警告のみに使います。", "CPU 100% 表示一个核心。这些阈值仅用于提醒。"
    ),
    "이 Mac에 맞는 기본값 복원": ("Restore defaults for this Mac", "この Mac の初期値に戻す", "恢复本机默认值"),
    "개발 버전": ("Development", "開発版", "开发版"),
    "새 버전이 있으면 메인 화면에 안내가 뜨고 메뉴 막대에 ↑가 표시됩니다. 자동 확인은 선택 사항입니다.": (
      "New versions appear on Home and as ↑ in the menu bar. Automatic checks are optional.",
      "新バージョンはホームとメニューバーの ↑ で表示します。自動確認は任意です。", "新版本会在主页提示，菜单栏显示 ↑。可选择自动检查。"
    ),
    "자동 다운로드 및 설치": ("Download and install automatically", "自動ダウンロードとインストール", "自动下载并安装"),
    "서명을 확인한 뒤 작업이 없고 창을 사용하지 않을 때 앱을 다시 시작합니다.": (
      "After signature verification, restart when tasks and the window are idle.",
      "署名を確認し、タスクとウインドウがアイドルのときに再起動します。", "验证签名后，在无任务且窗口闲置时重启应用。"
    ),
    "새 버전 알림만 받기": ("Notify only", "通知のみ", "仅提醒"),
    "버전 번호와 변경 사항만 확인합니다. 다운로드와 설치는 직접 결정합니다.": (
      "Check version and release notes only. You choose when to install.",
      "バージョンと変更点のみ確認します。インストールは手動です。", "仅检查版本和更新说明。手动选择安装时间。"
    ),
    "지금 업데이트 확인…": ("Check for updates now…", "今すぐ確認…", "立即检查更新…"),
    "이번 실행에서 모든 AI 프로젝트 폴더 측정": (
      "Measure all AI project folders until quit", "終了まで全 AI プロジェクトを測定", "本次运行测量所有 AI 项目文件夹"
    ),
    "약 1분마다 의존성과 빌드 폴더 크기를 확인합니다. 프로젝트가 많으면 나누어 측정합니다.": (
      "Check dependency and build folders about once per minute, in batches for many projects.",
      "約1分ごとに依存関係とビルドのサイズを確認します。多数の場合は分割します。", "约每分钟检查依赖和构建目录大小。项目较多时分批检查。"
    ),
    "에이전트 화면에서 선택한 세션만 적용합니다. 세션이 끝난 뒤 10분간 쉬는 작업에 60초 예고 후 종료를 요청합니다. 앱을 종료하면 예약이 사라집니다.": (
      "Only sessions selected in Agents. After a session ends, jobs idle for 10 minutes receive 60 seconds’ notice before a quit request. Quitting YEOYU clears schedules.",
      "選択したセッションのみ。終了後10分間アイドルのタスクに60秒の予告後、終了を要求します。アプリ終了で予約は消えます。",
      "仅限选中的会话。会话结束后闲置 10 分钟的任务会在提前 60 秒提示后收到退出请求。退出应用会清除计划。"
    ),
    "자동 종료 일시 정지": ("Pause scheduled exits", "自動終了を一時停止", "暂停自动退出"),
    "모든 예약을 멈춥니다. 일시 정지 상태는 앱을 다시 열어도 유지됩니다.": (
      "Pause all schedules, even across restarts.", "すべての予約を停止します。再起動後も有効です。", "暂停所有计划，重启后仍有效。"
    ),
    "모든 예약 취소": ("Cancel all schedules", "すべての予約を取り消す", "取消所有计划"),
    "캐시와 워크트리 등록 정보는 정리 후보에서 직접 선택한 뒤 확인해야 휴지통으로 이동합니다.": (
      "Moving caches or worktree records to Trash requires selection and confirmation.",
      "キャッシュとワークツリー情報は選択して確認後にゴミ箱に移します。", "缓存和工作树记录需要手动选择并确认才能移至废纸篓。"
    ),
    "최근 종료 요청": ("Recent exit requests", "最近の終了要求", "最近的退出请求"),
    "YEOYU 메인 화면 열기": ("Open YEOYU", "YEOYU を開く", "打开 YEOYU"),
    "AI 도구 연결…": ("Connect AI tools…", "AI ツール連携…", "连接 AI 工具…"),
    "설정…": ("Settings…", "設定…", "设置…"),
    "빌드 · 테스트…": ("Build & test…", "ビルド・テスト…", "构建与测试…"),
    "도구 실행…": ("Launch a tool…", "ツール起動…", "启动工具…"),
    "에이전트 보기": ("Show agents", "エージェントを表示", "查看智能体"),
    "배정 분석 열기": ("Show allocations", "割り当てを表示", "查看分配"),
    "디스크 사용량 열기": ("Show disk usage", "ディスク使用量を表示", "查看磁盘用量"),
    "AI 작업 우선순위 자동 조절": ("Adjust AI priority automatically", "AI の優先度を自動調整", "自动调节 AI 优先级"),
    "자동 조절 전환": ("Toggle auto control", "自動調整を切り替え", "切换自动调节"),
    "Orca 자동 안내 켜기…": ("Enable Orca guidance…", "Orca 自動案内を有効化…", "开启 Orca 自动提示…"),
    "Orca 자동 안내 끄기": ("Disable Orca guidance", "Orca 自動案内を無効化", "关闭 Orca 自动提示"),
    "자동 조절을 먼저 켜세요": ("Enable auto control first", "先に自動調整を有効化", "请先开启自动调节"),
    "유휴 작업 종료 예약 취소": ("Cancel idle exits", "アイドル終了予約を取り消す", "取消闲置退出计划"),
    "유휴 작업 자동 종료 일시 정지": ("Pause idle exits", "アイドル終了を一時停止", "暂停闲置退出"),
    "유휴 작업 자동 종료 재개": ("Resume idle exits", "アイドル終了を再開", "恢复闲置退出"),
    "업데이트 확인…": ("Check for updates…", "更新を確認…", "检查更新…"),
    "YEOYU 종료": ("Quit YEOYU", "YEOYU を終了", "退出 YEOYU"),
    "메인": ("Home", "ホーム", "主页"),
    "에이전트": ("Agents", "エージェント", "智能体"),
    "배정 분석": ("Allocation", "割り当て", "资源分配"),
    "디스크": ("Disk", "ディスク", "磁盘"),
    "빌드 · 테스트": ("Build & test", "ビルド・テスト", "构建与测试"),
    "도구 실행": ("Launch", "起動", "启动"),
    "AI 도구 연결": ("Connect AI", "AI 連携", "连接 AI"),
    "설정": ("Settings", "設定", "设置"),
    "설정 · 보호, 연결, 알림 및 정리": ("Settings and language", "設定と言語", "设置与语言"),
    "평소 쓰는 터미널과 IDE에서 새 빌드·테스트를 시작하기 전에 여유를 확인합니다.": (
      "Check capacity before builds and tests in your terminal or IDE.",
      "端末や IDE でビルドやテスト前に余力を確認します。", "在终端或 IDE 开始构建和测试前检查可用资源。"
    ),
    "연결한 작업의 시작과 다음 묶음을 조절합니다. 바쁜 AI 하위 작업은 우선순위를 낮췄다가 복원합니다.": (
      "Pace connected jobs and temporarily lower priority for busy AI workers.",
      "連携タスクの開始を調整し、高負荷 AI の優先度を一時的に下げます。", "调节已连接任务的启动并暂时降低高负载 AI 子任务的优先级。"
    ),
    "Mac 사용량": ("Mac usage", "Mac 使用状況", "Mac 用量"),
    "전체 CPU": ("Total CPU", "CPU 全体", "总 CPU"),
    "여유 메모리": ("Available memory", "空きメモリ", "可用内存"),
    "메모리 압력": ("Memory pressure", "メモリプレッシャー", "内存压力"),
    "압축 ": ("Compressed ", "圧縮 ", "压缩 "),
    "스왑 ": ("Swap ", "スワップ ", "交换 "),
    "열 상태 ": ("Thermal ", "熱状態 ", "温度 "),
    "확인 중": ("Checking", "確認中", "检查中"),
    "측정 중": ("Sampling", "測定中", "测量中"),
    "정상": ("Normal", "正常", "正常"),
    "주의": ("Warning", "注意", "警告"),
    "위험": ("Critical", "危険", "危险"),
    "개발 작업": ("Dev", "開発", "开发"),
    "프로젝트": ("Projects", "プロジェクト", "项目"),
    "전체": ("All", "すべて", "全部"),
    "표시 대상": ("Scope", "表示対象", "范围"),
    "이름 · 프로젝트 · PID": ("Name · project · PID", "名前・プロジェクト・PID", "名称 · 项目 · PID"),
    "프로젝트 이름, 프로세스 이름 또는 PID로 검색": (
      "Search projects, processes or PIDs", "プロジェクト、プロセス、PID を検索", "搜索项目、进程或 PID"
    ),
    "검색 지우기": ("Clear", "クリア", "清除"),
    "검색 결과": ("Results", "検索結果", "搜索结果"),
    "현재 계정 전체": ("All processes for this account", "現在のユーザー全体", "当前账户所有进程"),
    "개발 작업 합계": ("Dev total", "開発合計", "开发总计"),
    "프로젝트 / 프로세스": ("Project / process", "プロジェクト / プロセス", "项目 / 进程"),
    "조절 방식": ("Mode", "方式", "方式"),
    "조절 상태": ("Control", "調整状況", "调节状态"),
    "개수": ("Qty", "数", "数量"),
    "메모리": ("Memory", "メモリ", "内存"),
    "실행 중인 작업이 없습니다.": ("No tasks running.", "実行中のタスクなし。", "没有运行中的任务。"),
    "검색 결과가 없습니다.": ("No results.", "結果なし。", "无结果。"),
    "감지된 AI가 없습니다. 전체 탭에서 다른 작업을 볼 수 있습니다.": (
      "No AI detected. Select All to see other tasks.", "AI 未検出。「すべて」で他のタスクを表示します。",
      "未检测到 AI。选择“全部”查看其他任务。"
    ),
    "일치하는 작업이 없습니다.": ("No matching tasks.", "一致するタスクなし。", "无匹配任务。"),
    "연결 설정": ("Connections", "連携設定", "连接设置"),
    "CPU 완화": ("Lowered", "優先度低下", "已降优先级"),
    "시작 대기": ("Waiting", "待機", "等待"),
    "우선순위 복원": ("Restored", "復元", "已恢复"),
    "실행 전 확인": ("Preflight checks", "実行前チェック", "运行前检查"),
    "이번 부팅 후 확인 요청 0건": ("No checks since startup", "起動後の確認なし", "开机后暂无检查"),
    "AI가 보여도 요청 기록이 없으면 실행 전 확인 여부를 알 수 없습니다.": (
      "Seeing an AI process alone does not confirm checks are active.", "AI プロセスの検出だけでは連携は確認できません。",
      "仅检测到 AI 进程无法确认检查已启用。"
    ),
    "모든 도구": ("All tools", "全ツール", "全部工具"),
    "전체 보기": ("Show all", "すべて表示", "显示全部"),
    "이번 부팅 누적": ("Since boot", "起動後累計", "开机以来"),
    "허용": ("Allowed", "許可", "允许"),
    "보류": ("Held", "保留", "暂缓"),
    "보류된 요청은 도구가 다시 시도해야 합니다.": (
      "Tools must retry held requests.", "保留時はツールで再試行が必要です。", "工具需要重试暂缓的请求。"
    ),
    "자동 조절 꺼짐": ("Auto control off", "自動調整オフ", "自动调节已关闭"),
    "사용량 측정 중": ("Measuring usage", "使用量を測定中", "测量用量中"),
    "메모리 압력 위험": ("Critical memory pressure", "メモリ不足", "内存压力危险"),
    "스왑 급변 · 회복 대기": ("Swap spike · recovering", "スワップ急変・回復待ち", "交换量突增 · 等待恢复"),
    "AI 메모리 지속 증가": ("AI memory growing", "AI メモリ増加中", "AI 内存持续增长"),
    "AI 메모리 사용량 급증": ("AI memory spike", "AI メモリ急増", "AI 内存突增"),
    "부하 감지 · 조절 대상 확인 중": ("High load · checking tasks", "高負荷・タスク確認中", "高负载 · 检查任务"),
    "사용량 관찰 중": ("Monitoring usage", "使用量を監視中", "监控用量中"),
    "새 작업 시작 보류": ("New tasks on hold", "新規タスク保留", "暂缓新任务"),
    "동시 실행 줄이는 중": ("Reducing concurrency", "並列数を削減中", "正在降低并发"),
    "빌드 한 번에 하나씩": ("One build at a time", "ビルドは一度に1件", "一次构建一个"),
    "동시 실행 제한 중": ("Limiting concurrency", "並列数を制限中", "正在限制并发"),
    "동시 실행 늘리는 중": ("Increasing concurrency", "並列数を増加中", "正在提高并发"),
    "조절할 작업 없음": ("No tasks to adjust", "調整対象なし", "无可调节任务"),
    "자동 조절 중": ("Adjusting tasks", "自動調整中", "自动调节中"),
    "관찰만": ("Observe", "監視のみ", "仅监控"),
    "자동 조절 켜짐": ("Auto on", "自動調整オン", "自动开启"),
    "상태 확인 실패": ("Status unavailable", "状態取得失敗", "状态不可用"),
    "메모리 최다": ("Top memory", "メモリ最大", "内存最高"),
    "쓰기": ("Writes", "書き込み", "写入"),
    "지속 시간": ("Duration", "継続時間", "持续时间"),
    "폴더 증가량": ("Folder growth", "フォルダ増加量", "目录增长"),
    "유휴 작업 정리 예약": ("Scheduled exits", "終了予約", "计划退出"),
    "명령 실행 전 확인": ("Checked sessions", "確認済みセッション", "已检查会话"),
    "조절 후보": ("Eligible", "対象", "可调节"),
    "실행": ("Running", "実行中", "运行"),
    "대기": ("Waiting", "待機", "等待"),
    "여유": ("Free", "空き", "可用"),
    "디스크 I/O  ": ("Disk I/O  ", "ディスク I/O  ", "磁盘 I/O  "),
    "  ·  저장 공간 보기": ("  ·  Storage", "  ·  ストレージ", "  ·  存储"),
    "미확인": ("Unknown", "未確認", "未知"),
    "따뜻함": ("Warm", "やや高温", "温热"),
    "높음": ("High", "高温", "高温"),
    "메모리 주의": ("Memory warning", "メモリ注意", "内存警告"),
    "관찰 중": ("Monitoring", "監視中", "监控中"),
    "종료 후 잔류": ("Left over", "終了後残留", "退出后残留"),
    "예산 초과": ("Over budget", "予算超過", "超出预算"),
    "최근 조절 이유": ("Last trigger", "直近の原因", "上次原因"),
    "최근 확인": ("Last check", "前回の確認", "上次检查"),
    "지금 새로 요청하면 보류": ("New requests would wait", "新規要求は保留", "新请求将暂缓"),
    "제한 배정": ("Limited allocation", "割り当て制限", "限制分配"),
    "셸 작업 보류": ("Shell task held", "シェル保留", "Shell 任务暂缓"),
    "셸 작업 허용": ("Shell task allowed", "シェル許可", "Shell 任务允许"),
    "여유 메모리 부족": ("Low available memory", "空きメモリ不足", "可用内存不足"),
    "연결된 셸": ("Shells checked", "確認済みシェル", "已检查 Shell"),
    "디스크 작업": ("Disk job", "ディスク作業", "磁盘任务"),
    "진행 중인 작업이 끝나면 다음 요청을 검토합니다.": (
      "Recheck after the current job finishes.", "実行中の作業が終わると再確認します。", "当前任务完成后重新检查。"
    ),
    "CPU 100%는 한 코어 · 막대는 열별 최댓값 기준 · 행을 선택하면 오른쪽에 세션 상세 표시": (
      "100% CPU = one core · Bars scale per column · Select a row for details",
      "CPU 100% は1コア・棒は列内の最大値基準・行を選択して詳細表示", "CPU 100% 为一个核心 · 按列最大值缩放 · 选择一行查看详情"
    ),
    "트리": ("Tree", "ツリー", "进程树"),
    "트리 전체": ("Full tree", "ツリー全体", "完整进程树"),
    "표시 구간": ("Time range", "表示範囲", "时间范围"),
    "프로세스": ("Processes", "プロセス", "进程"),
    "주의 기준": ("Threshold", "警告基準", "警告阈值"),
    "이 Mac의 부하 기록 · 이번 부팅": ("Load since startup", "起動後の負荷", "开机以来的负载"),
    "실행 중인 작업은 유지합니다.": ("Running tasks continue.", "実行中の作業は続行します。", "运行中的任务继续执行。"),
    "새 요청이 오면 Mac의 여유에 맞춰 배정합니다.": (
      "New tasks start as resources allow.", "余力に応じて新規タスクを開始します。", "根据资源余量启动新任务。"
    ),
    "작업이 끝나면 메모리 여유를 다시 확인하고 다음 작업을 시작합니다.": (
      "Check memory again before starting the next task.", "次のタスクの開始前にメモリを再確認します。", "下一任务开始前重新检查内存。"
    ),
    "보류 요청": ("Hold requested", "保留要求", "请求暂缓"),
    "전송": ("Sending", "送信中", "发送中"),
    "관찰": ("Monitor", "監視", "监控"),
    "꺼짐": ("Off", "オフ", "关"),
    "조절": ("Adjusted", "調整", "调节"),
    "잔류": ("Left over", "残留", "残留"),
    "종료": ("Exit", "終了", "退出"),
    "클릭하면 메인 화면 열기 · 우클릭하면 메뉴 열기": (
      "Click to open Home · Right-click for menu", "クリックでホーム・右クリックでメニュー", "单击打开主页 · 右键打开菜单"
    ),
    "새로고침": ("Refresh", "更新", "刷新"),
    "닫기": ("Close", "閉じる", "关闭"),
    "작업": ("Task", "タスク", "任务"),
    "모든 프로젝트": ("All projects", "全プロジェクト", "所有项目"),
    "새 세션": ("New session", "新規セッション", "新会话"),
    "프로젝트 추가": ("Add project", "プロジェクト追加", "添加项目"),
    "프로젝트 해제": ("Disconnect project", "プロジェクト解除", "断开项目"),
    "연결 확인…": ("Review…", "確認…", "检查…"),
    "연결 확인 필요": ("Review connections", "連携を確認", "检查连接"),
    "연결 설정이 최신입니다": ("Connections are up to date", "連携設定は最新です", "连接设置已是最新"),
    "평소 사용하는 도구를 선택하세요": ("Select the tools you use", "使用するツールを選択", "选择常用工具"),
    "이전 앱을 가리키는 연결이 있습니다. 새 작업을 확인할 수 있도록 다시 연결하세요.": (
      "Reconnect tools pointing to the previous app to check new tasks.", "旧アプリを参照するツールは再連携してください。",
      "请重新连接指向旧应用的工具，以检查新任务。"
    ),
    "YEOYU 규칙을 확인할 수 없습니다. 연결 확인에서 해당 도구의 파일을 살펴보세요. 설정은 그대로 두었습니다.": (
      "Cannot verify YEOYU rules. Review the file shown in Connections. Settings were left untouched.",
      "YEOYU のルールを確認できません。連携画面で対象ファイルを確認してください。設定は変更していません。", "无法验证 YEOYU 规则。请检查连接页面中列出的文件。设置未更改。"
    ),
    "Claude Code가 같은 작업을 여러 번 검사할 수 있습니다. 규칙을 한 개로 합치세요.": (
      "Claude Code may check a task repeatedly. Merge the rules into one.",
      "Claude Code が同じ作業を繰り返し確認する可能性があります。ルールを統合してください。", "Claude Code 可能会重复检查同一任务。请合并规则。"
    ),
    "새 검사 방식이 있습니다. 해당 도구의 규칙만 한 번 갱신하면 됩니다.": (
      "Update the affected tool’s rules once to use the new checks.", "対象ツールのルールを一度更新してください。",
      "更新相关工具的规则一次即可使用新检查。"
    ),
    "앱을 업데이트할 때마다 다시 설정할 필요는 없습니다. 변경이 필요하면 메인 화면에 표시됩니다.": (
      "Connections survive app updates. Home will flag any changes you need to make.",
      "更新ごとの再設定は不要です。必要な変更はホームに表示します。", "无需每次更新后重新设置。需要更改时主页会提示。"
    ),
    "이 Mac을 켠 뒤 확인한 작업 수입니다. 프로젝트별 설정도 포함됩니다. 0건이면 아직 확인 요청이 없었습니다.": (
      "Checks since startup, including project rules. Zero means no requests yet.",
      "起動後の確認数です。プロジェクト設定を含みます。0件は要求なしです。", "开机以来的检查次数，包括项目规则。零表示尚无检查请求。"
    ),
    "선택 → 변경할 파일 확인 → 연결하기 → 도구 다시 열기": (
      "Select → Review files → Connect → Reopen the tool", "選択 → ファイル確認 → 連携 → ツールを開き直す",
      "选择 → 查看文件 → 连接 → 重新打开工具"
    ),
    "설정은 새 세션부터 적용됩니다. 진행 중인 작업은 그대로 두세요. 프로젝트별 보호와 중복 연결하지 마세요.": (
      "Applies to new sessions. Keep current tasks running. Avoid duplicate project rules.",
      "次のセッションから有効です。現在の作業は続行し、プロジェクト設定との重複を避けてください。", "新会话开始生效。保留进行中的工作。请勿与项目规则重复连接。"
    ),
    "설치된 도구 선택": ("Select installed tools", "インストール済みを選択", "选择已安装工具"),
    "선택한 도구 연결…": ("Connect selected tools…", "選択したツールを連携…", "连接所选工具…"),
    "추가할 도구를 찾지 못했습니다. 사용할 도구를 직접 선택하세요.": (
      "No new tools found. Select tools manually.", "ツールが見つかりません。手動で選択してください。", "未找到新工具。请手动选择。"
    ),
    "중복 검사 발견": ("Duplicate checks", "重複チェック", "重复检查"),
    "이전 검사 규칙 사용 중": ("Older rules", "旧ルール", "旧规则"),
    "이전 앱 경로 사용 중": ("Old app path", "旧アプリのパス", "旧应用路径"),
    "파일 변경 · 설정 확인 필요": ("File changed · review", "ファイル変更・要確認", "文件已更改 · 请检查"),
    "설정 완료 · 최신": ("Configured", "設定済み", "已设置"),
    "미설정": ("Not set up", "未設定", "未设置"),
    "다시 연결…": ("Reconnect…", "再連携…", "重新连接…"),
    "규칙 갱신…": ("Update rules…", "ルール更新…", "更新规则…"),
    "해제…": ("Disconnect…", "解除…", "断开…"),
    "터미널에서 codex 실행 → Codex 안에서 /hooks": (
      "Run codex in Terminal → Enter /hooks in Codex", "端末で codex を起動 → Codex で /hooks",
      "在终端运行 codex → 在 Codex 内输入 /hooks"
    ),
    "승인 방법": ("Approval guide", "承認手順", "批准说明"),
    "IDE 내장 채팅에는 이 명령을 입력하지 마세요.": (
      "Do not enter this command in IDE chat.", "IDE 内のチャットには入力しないでください。", "不要在 IDE 内置聊天中输入此命令。"
    ),
    "취소": ("Cancel", "キャンセル", "取消"),
    "연결하기": ("Connect", "連携", "连接"),
    "선택한 도구의 사용자 설정에 추가할까요?": (
      "Add checks to the selected tools’ user settings?", "選択したツールのユーザー設定に追加しますか？", "添加至所选工具的用户设置？"
    ),
    "이 도구들의 규칙을 갱신할까요?": ("Update these tools’ rules?", "ルールを更新しますか？", "更新这些工具的规则？"),
    "규칙 갱신": ("Update rules", "ルール更新", "更新规则"),
    "YEOYU 연결 설정을 변경할까요?": (
      "Change this YEOYU connection?", "YEOYU の連携設定を変更しますか？", "更改 YEOYU 连接设置？"
    ),
    "다시 연결": ("Reconnect", "再連携", "重新连接"),
    "사용자 단위 연결을 해제할까요?": ("Disconnect for this user?", "ユーザー連携を解除しますか？", "断开用户级连接？"),
    "해제": ("Disconnect", "解除", "断开"),
    "메모리 위험": ("Critical memory pressure", "メモリ不足", "内存危险"),
    "스왑 급변": ("Swap spike", "スワップ急変", "交换量突增"),
    "메모리 지속 증가": ("Memory growing", "メモリ増加中", "内存持续增长"),
    "AI 메모리 급증": ("AI memory spike", "AI メモリ急増", "AI 内存突增"),
    "새 작업 대기": ("New tasks waiting", "新規タスク待機", "新任务等待"),
    "AI 메모리 증가": ("AI memory growing", "AI メモリ増加", "AI 内存增长"),
    "다음 측정 대기": ("Waiting for sample", "次の測定待ち", "等待下次测量"),
    "메모리 안정 확인 중": ("Memory recovery", "メモリ回復中", "内存恢复中"),
    "AI 작업": ("AI tasks", "AI タスク", "AI 任务"),
    "Mac이 안정되면 하나씩 복원합니다.": (
      "Restore priority one task at a time as load drops.", "安定後に優先度を順次復元します。", "负载降低后逐个恢复优先级。"
    ),
    "도구가 새 작업을 시작하기 전에 YEOYU에 실행 가능 여부를 묻습니다. 도구와 작업 종류만 전달합니다. 기존 설정을 유지하고 다음 파일에 확인 절차를 추가합니다.": (
      "Tools ask YEOYU before starting a task. Only tool and task types are sent. Checks are added to these files while preserving existing settings.",
      "開始前にツールと作業の種類のみを YEOYU に送ります。既存設定を維持し、次のファイルに確認を追加します。",
      "任务开始前仅向 YEOYU 发送工具和任务类型。保留原有设置，在以下文件添加检查。"
    ),
    "앱이 꺼져 있으면 요청을 통과시킵니다. 앱을 이동하거나 삭제하기 전에 여기에서 해제하세요.": (
      "Requests proceed if YEOYU is closed. Disconnect here before moving or removing the app.",
      "アプリ終了中は通過します。移動・削除前にここで解除してください。", "应用关闭时放行请求。移动或删除前请在此断开连接。"
    ),
    "설정이 달라졌다면 덮어쓰지 않습니다. 해제 후 도구를 다시 여세요.": (
      "Changed settings will not be overwritten. Reopen the tool after disconnecting.",
      "変更された設定は上書きしません。解除後に開き直してください。", "不会覆盖已更改的设置。断开后重新打开工具。"
    ),
    "각 파일에서 YEOYU의 기존 검사만 교체합니다. 설정이 달라진 도구는 건너뜁니다.": (
      "Replace only YEOYU checks. Skip tools with changed settings.",
      "YEOYU の確認のみを置換し、設定が変更されたツールは除外します。", "仅替换 YEOYU 检查，跳过设置已变更的工具。"
    ),
    "Claude Code는 시작 예약이나 메모리 회복 중 최대 10초간 다시 확인합니다.": (
      "Claude Code rechecks for up to 10 seconds during reservations or memory recovery.",
      "Claude Code は予約中やメモリ回復中に最大10秒間再確認します。", "Claude Code 在资源预留或内存恢复时最多复查 10 秒。"
    ),
    "갱신 후 해당 도구를 다시 여세요.": ("Reopen the tools after updating.", "更新後にツールを開き直してください。", "更新后重新打开工具。"),
    "이전 앱 대신 다음 경로로 연결합니다.": ("Reconnect to this app path.", "次のアプリに再連携します。", "重新连接至以下应用路径。"),
    "YEOYU가 등록한 부분만 교체합니다. 도구 안에서 빌드와 테스트를 선별합니다.": (
      "Only replace YEOYU rules. Builds and tests are detected inside the tool.",
      "YEOYU のルールのみを置換します。ビルドとテストはツール内で判定します。", "仅替换 YEOYU 规则。构建与测试在工具内识别。"
    ),
    "시작 예약이나 메모리 회복 중에는 최대 10초간 다시 확인합니다.": (
      "Recheck for up to 10 seconds during reservations or memory recovery.",
      "予約中やメモリ回復中に最大10秒間再確認します。", "资源预留或内存恢复时最多复查 10 秒。"
    ),
    "설정 후 도구를 다시 여세요.": ("Reopen the tool after setup.", "設定後にツールを開き直してください。", "设置后重新打开工具。"),

  ]
}

extension Monitor {
  private static let preferenceKey = "YeoyuInterfaceLanguage"
  var ui: InterfaceLanguage { languageChoice == .system ? systemLanguage : languageChoice }
  func tr(_ key: String) -> String { ui.text(key) }

  func loadLanguage(
    _ defaults: UserDefaults = .standard, preferred: [String] = Locale.preferredLanguages
  ) {
    systemLanguage = .resolve(preferred)
    languageChoice =
      InterfaceLanguage(rawValue: defaults.string(forKey: Self.preferenceKey) ?? "") ?? .system
  }

  func selectLanguage(_ choice: InterfaceLanguage, defaults: UserDefaults = .standard) {
    if choice == .system { systemLanguage = .resolve(Locale.preferredLanguages) }
    languageChoice = choice
    defaults.set(choice.rawValue, forKey: Self.preferenceKey)
    languageChanged?()
  }
}

extension InterfaceLanguage {
  // Only split system-generated status labels. Never rewrite user or project names.
  func status(_ value: String) -> String {
    if self == .ko { return value }
    return value.components(separatedBy: " · ").map { text($0) }.joined(separator: " · ")
  }

  func phase(_ control: ControlStatus) -> String {
    let state = control.state
    guard self != .ko, state.enabled, !state.samples.isEmpty else { return text(control.phase) }
    if state.memoryHold {
      if control.phase.hasPrefix("메모리 회복") {
        return text("메모리 안정 확인 중") + " \(3 - (state.memoryRecovery ?? 3))/3"
      }
      return text(control.phase)
    }
    if let active = control.relief?.active, active > 0 {
      return text("CPU 부하 완화 중") + " · \(active)"
    }
    if state.waiting > 0 { return text("새 작업 대기 중") + " · \(state.waiting)" }
    if state.guardSlots > 0 { return text("실행 전 확인") + " · \(state.guardSlots)" }
    return text(control.phase)
  }

  func detail(_ control: ControlStatus) -> String {
    guard self != .ko else { return control.detail }
    let state = control.state
    if !state.enabled { return text("사용량만 표시 중") }
    if state.samples.isEmpty { return text("사용량 측정 중") }
    if state.memoryHold { return text("실행 중인 작업은 유지합니다.") }
    if state.waiting > 0 { return status(control.detail) }
    if let relief = control.relief, relief.active > 0 { return text("Mac이 안정되면 하나씩 복원합니다.") }
    if state.guardSlots > 0 { return "\(Int(state.guardMiB)) MiB · ≤ 4 s" }
    if state.jobs.isEmpty && state.capacity > 0 { return text("새 요청이 오면 Mac의 여유에 맞춰 배정합니다.") }
    return status(control.detail)
  }
}
