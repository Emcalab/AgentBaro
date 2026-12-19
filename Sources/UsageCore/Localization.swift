import Foundation

public enum AppLanguage: String, CaseIterable, Identifiable, Codable, Sendable {
    case en
    case ko
    case ja
    case zh

    public var id: String { rawValue }

    public var nativeDisplayName: String {
        switch self {
        case .en: return "English"
        case .ko: return "한국어"
        case .ja: return "日本語"
        case .zh: return "中文"
        }
    }

    public var locale: Locale {
        switch self {
        case .en: return Locale(identifier: "en_US")
        case .ko: return Locale(identifier: "ko_KR")
        case .ja: return Locale(identifier: "ja_JP")
        case .zh: return Locale(identifier: "zh_Hans")
        }
    }
}

public enum L10n {
    // MARK: - Menu Bar & Context Menu

    public static func statusTooltip(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "AgentBaro — Left-click: Dashboard / Right-click: Update Now"
        case .ko: return "AgentBaro — 좌클릭: 사용량 보기 / 우클릭: 즉시 Update"
        case .ja: return "AgentBaro — 左クリック: ダッシュボード / 右クリック: 今すぐ更新"
        case .zh: return "AgentBaro — 左键: 查看用量 / 右键: 立即更新"
        }
    }

    public static func updateNow(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Update Now"
        case .ko: return "Update Now"
        case .ja: return "今すぐ更新"
        case .zh: return "立即更新"
        }
    }

    public static func updating(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Updating..."
        case .ko: return "업데이트 중..."
        case .ja: return "更新中..."
        case .zh: return "更新中..."
        }
    }

    public static func lastUpdatedMenu(_ value: String, _ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Last updated: \(value)"
        case .ko: return "마지막 갱신: \(value)"
        case .ja: return "最終更新: \(value)"
        case .zh: return "上次更新: \(value)"
        }
    }

    public static func recentUpdatedHeader(_ value: String, _ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Updated: \(value)"
        case .ko: return "최근 갱신: \(value)"
        case .ja: return "更新: \(value)"
        case .zh: return "更新: \(value)"
        }
    }

    public static func notUpdatedYet(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Not updated yet"
        case .ko: return "아직 수집 전"
        case .ja: return "未取得"
        case .zh: return "尚未更新"
        }
    }

    public static func collecting(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Collecting..."
        case .ko: return "수집 중..."
        case .ja: return "取得中..."
        case .zh: return "获取中..."
        }
    }

    public static func updatingWithPrevious(_ previous: String, _ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Updating... (prev: \(previous))"
        case .ko: return "갱신 중... (이전: \(previous))"
        case .ja: return "更新中... (前回: \(previous))"
        case .zh: return "更新中... (上次: \(previous))"
        }
    }

    public static func refreshIntervalMenu(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Refresh Interval"
        case .ko: return "자동 수집 주기"
        case .ja: return "自動更新間隔"
        case .zh: return "自动刷新间隔"
        }
    }

    public static func intervalDisplayName(_ interval: RefreshInterval, _ lang: AppLanguage) -> String {
        switch (interval, lang) {
        case (.tenMinutes, .en): return "Every 10 min"
        case (.thirtyMinutes, .en): return "Every 30 min (Default)"
        case (.sixtyMinutes, .en): return "Every 1 hour"
        case (.manualOnly, .en): return "Manual only"

        case (.tenMinutes, .ko): return "10분마다"
        case (.thirtyMinutes, .ko): return "30분마다 (기본)"
        case (.sixtyMinutes, .ko): return "1시간마다"
        case (.manualOnly, .ko): return "수동 업데이트만"

        case (.tenMinutes, .ja): return "10分ごと"
        case (.thirtyMinutes, .ja): return "30分ごと (既定)"
        case (.sixtyMinutes, .ja): return "1時間ごと"
        case (.manualOnly, .ja): return "手動更新のみ"

        case (.tenMinutes, .zh): return "每 10 分钟"
        case (.thirtyMinutes, .zh): return "每 30 分钟 (默认)"
        case (.sixtyMinutes, .zh): return "每 1 小时"
        case (.manualOnly, .zh): return "仅手动更新"
        }
    }

    public static func languageMenu(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Language"
        case .ko: return "언어 (Language)"
        case .ja: return "言語 (Language)"
        case .zh: return "语言 (Language)"
        }
    }

    public static func launchAtLogin(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Launch at Login"
        case .ko: return "로그인 시 자동 실행"
        case .ja: return "ログイン時に自動起動"
        case .zh: return "登录时自动启动"
        }
    }

    public static func launchAtLoginErrorTitle(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Unable to Change Launch at Login"
        case .ko: return "로그인 시 자동 실행 설정 실패"
        case .ja: return "自動起動の設定に失敗しました"
        case .zh: return "无法更改登录时启动设置"
        }
    }

    public static func launchAtLoginErrorBody(_ error: String, _ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Please install AgentBaro.app in /Applications and try again.\n(\(error))"
        case .ko: return "AgentBaro.app을 /Applications 폴더에 설치한 뒤 다시 시도해 주세요.\n(\(error))"
        case .ja: return "AgentBaro.app を /Applications にインストールしてから再試行してください。\n(\(error))"
        case .zh: return "请先将 AgentBaro.app 安装到 /Applications 后再试。\n(\(error))"
        }
    }

    public static func openDashboard(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Open Dashboard"
        case .ko: return "대시보드 열기"
        case .ja: return "ダッシュボードを開く"
        case .zh: return "打开面板"
        }
    }

    public static func resetWindowSize(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Reset Window Size"
        case .ko: return "창 크기 초기화"
        case .ja: return "ウィンドウサイズをリセット"
        case .zh: return "重置窗口大小"
        }
    }

    public static func quitApp(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Quit AgentBaro"
        case .ko: return "AgentBaro 종료"
        case .ja: return "AgentBaro を終了"
        case .zh: return "退出 AgentBaro"
        }
    }

    public static func quitShort(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Quit"
        case .ko: return "종료"
        case .ja: return "終了"
        case .zh: return "退出"
        }
    }

    public static func rightClickHint(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Right-click: Menu"
        case .ko: return "우클릭: 빠른 메뉴"
        case .ja: return "右クリック: メニュー"
        case .zh: return "右键: 快捷菜单"
        }
    }

    public static func updateButtonHelp(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Fetch latest usage from all agents now"
        case .ko: return "지금 바로 모든 에이전트 사용량 수집"
        case .ja: return "すべてのエージェントの使用量を今すぐ取得"
        case .zh: return "立即获取所有代理的最新用量"
        }
    }

    public static func resizeHelp(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Drag to resize (double-click to reset)"
        case .ko: return "드래그하여 창 크기 조절 (더블클릭: 기본 크기)"
        case .ja: return "ドラッグでサイズ変更 (ダブルクリックで初期化)"
        case .zh: return "拖动调整大小 (双击恢复默认)"
        }
    }

    // MARK: - Card Status, Usage & Guides

    public static func badgeConnected(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Connected"
        case .ko: return "연결됨"
        case .ja: return "接続済み"
        case .zh: return "已连接"
        }
    }

    public static func badgeCached(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Cached"
        case .ko: return "캐시됨"
        case .ja: return "キャッシュ"
        case .zh: return "已缓存"
        }
    }

    public static func badgeNotInstalled(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Not Installed"
        case .ko: return "미설치"
        case .ja: return "未インストール"
        case .zh: return "未安装"
        }
    }

    public static func badgeNotLoggedIn(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Sign In"
        case .ko: return "미로그인"
        case .ja: return "未ログイン"
        case .zh: return "未登录"
        }
    }

    public static func badgeError(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Check"
        case .ko: return "확인 필요"
        case .ja: return "要確認"
        case .zh: return "需检查"
        }
    }

    public static func usedPercent(_ pct: Int, _ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "\(pct)% used"
        case .ko: return "\(pct)% 사용"
        case .ja: return "\(pct)% 使用"
        case .zh: return "已用 \(pct)%"
        }
    }

    public static func resetPrefix(_ text: String, _ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Resets: \(text)"
        case .ko: return "갱신: \(text)"
        case .ja: return "リセット: \(text)"
        case .zh: return "重置: \(text)"
        }
    }

    public static func resetCompleted(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Reset completed (refreshes on next session)"
        case .ko: return "리셋 완료 (새 세션 시 갱신)"
        case .ja: return "リセット済み (次回セッションで更新)"
        case .zh: return "已重置 (下次会话更新)"
        }
    }

    public static func unusedFullRemaining(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Unused (100% left)"
        case .ko: return "미사용 (100% 남음)"
        case .ja: return "未使用 (100% 残り)"
        case .zh: return "未使用 (剩余 100%)"
        }
    }

    public static func formatCountdown(days: Int, hours: Int, minutes: Int, clockText: String, _ lang: AppLanguage) -> String {
        switch lang {
        case .en:
            if days > 0 { return "in \(days)d \(hours)h (\(clockText))" }
            if hours > 0 { return "in \(hours)h \(minutes)m (\(clockText))" }
            return "in \(max(1, minutes))m (\(clockText))"
        case .ko:
            if days > 0 { return "\(days)일 \(hours)시간 후 (\(clockText))" }
            if hours > 0 { return "\(hours)시간 \(minutes)분 후 (\(clockText))" }
            return "\(max(1, minutes))분 후 (\(clockText))"
        case .ja:
            if days > 0 { return "\(days)日 \(hours)時間後 (\(clockText))" }
            if hours > 0 { return "\(hours)時間 \(minutes)分後 (\(clockText))" }
            return "\(max(1, minutes))分後 (\(clockText))"
        case .zh:
            if days > 0 { return "\(days)天 \(hours)小时后 (\(clockText))" }
            if hours > 0 { return "\(hours)小时 \(minutes)分钟后 (\(clockText))" }
            return "\(max(1, minutes))分钟后 (\(clockText))"
        }
    }

    public static func sourcePrefix(_ source: String, _ lang: AppLanguage) -> String {
        let localizedSource: String = {
            if source == "local-codex-sessions" || source.contains("로컬 세션") {
                switch lang {
                case .en: return "Local session (~/.codex)"
                case .ko: return "로컬 세션 (~/.codex)"
                case .ja: return "ローカルセッション (~/.codex)"
                case .zh: return "本地会话 (~/.codex)"
                }
            }
            return source
        }()
        switch lang {
        case .en: return "Source: \(localizedSource)"
        case .ko: return "소스: \(localizedSource)"
        case .ja: return "取得元: \(localizedSource)"
        case .zh: return "来源: \(localizedSource)"
        }
    }

    public static func localizedWindowLabel(_ window: UsageWindow, _ lang: AppLanguage) -> String {
        let id = window.id
        // Per-model Claude limits parsed from headers like "Current week (Fable only)"; label holds the model name.
        if id.hasPrefix("claude-model-weekly-") {
            switch lang {
            case .en: return "Weekly (\(window.label))"
            case .ko: return "주간 (\(window.label))"
            case .ja: return "週間 (\(window.label))"
            case .zh: return "每周限额 (\(window.label))"
            }
        }
        if id.hasPrefix("claude-model-session-") {
            switch lang {
            case .en: return "Current Session (\(window.label))"
            case .ko: return "현재 세션 (\(window.label))"
            case .ja: return "現在のセッション (\(window.label))"
            case .zh: return "当前会话 (\(window.label))"
            }
        }
        if id.contains("claude-session") || id.contains("demo-claude-5h") {
            switch lang {
            case .en: return "Current Session (5h)"
            case .ko: return "현재 세션 (5h)"
            case .ja: return "現在のセッション (5h)"
            case .zh: return "当前会话 (5h)"
            }
        }
        if id.contains("claude-weekly-sonnet") {
            switch lang {
            case .en: return "Weekly (Sonnet)"
            case .ko: return "주간 (Sonnet)"
            case .ja: return "週間 (Sonnet)"
            case .zh: return "每周限额 (Sonnet)"
            }
        }
        if id.contains("claude-weekly-opus") {
            switch lang {
            case .en: return "Weekly (Opus)"
            case .ko: return "주간 (Opus)"
            case .ja: return "週間 (Opus)"
            case .zh: return "每周限额 (Opus)"
            }
        }
        if id.contains("claude-weekly") || id.contains("demo-claude-7d") {
            switch lang {
            case .en: return "Weekly Limit"
            case .ko: return "주간 한도"
            case .ja: return "週間上限"
            case .zh: return "每周限额"
            }
        }
        if id.contains("codex-primary") || id.contains("codex-5h") || id.contains("demo-codex-5h") {
            switch lang {
            case .en: return "5h Session"
            case .ko: return "5시간 세션"
            case .ja: return "5時間セッション"
            case .zh: return "5小时会话"
            }
        }
        if id.contains("codex-secondary") || id.contains("codex-weekly") || id.contains("demo-codex-7d") {
            switch lang {
            case .en: return "7-Day Limit"
            case .ko: return "7일 한도"
            case .ja: return "7日間上限"
            case .zh: return "7天限额"
            }
        }
        if id.contains("agy-gemini-5h") || id.contains("demo-agy-5h") {
            switch lang {
            case .en: return "Gemini · 5h"
            case .ko: return "Gemini · 5시간"
            case .ja: return "Gemini · 5時間"
            case .zh: return "Gemini · 5小时"
            }
        }
        if id.contains("agy-gemini-weekly") || id.contains("demo-agy-7d") {
            switch lang {
            case .en: return "Gemini · Weekly"
            case .ko: return "Gemini · 주간"
            case .ja: return "Gemini · 週間"
            case .zh: return "Gemini · 每周"
            }
        }
        if id.contains("agy-3p-5h") {
            switch lang {
            case .en: return "Claude/GPT · 5h"
            case .ko: return "Claude/GPT · 5시간"
            case .ja: return "Claude/GPT · 5時間"
            case .zh: return "Claude/GPT · 5小时"
            }
        }
        if id.contains("agy-3p-weekly") {
            switch lang {
            case .en: return "Claude/GPT · Weekly"
            case .ko: return "Claude/GPT · 주간"
            case .ja: return "Claude/GPT · 週間"
            case .zh: return "Claude/GPT · 每周"
            }
        }
        return window.label
    }

    public static func localizedCredit(_ credit: CreditInfo, _ lang: AppLanguage) -> String {
        let label: String
        if credit.label == "reset-coupon" {
            switch lang {
            case .en: label = "Free Reset Coupon"
            case .ko: label = "무료 리셋 쿠폰"
            case .ja: label = "無料リセットクーポン"
            case .zh: label = "免费重置券"
            }
        } else if credit.label.contains("보너스") || credit.label.lowercased().contains("extra") {
            switch lang {
            case .en: label = "Extra / Bonus Credits"
            case .ko: label = "추가/보너스 크레딧"
            case .ja: label = "追加/ボーナスクレジット"
            case .zh: label = "额外/赠送额度"
            }
        } else if credit.label.lowercased().contains("ai") {
            switch lang {
            case .en: label = "AI Credits"
            case .ko: label = "AI 크레딧"
            case .ja: label = "AIクレジット"
            case .zh: label = "AI 额度"
            }
        } else {
            switch lang {
            case .en: label = "Credits"
            case .ko: label = "크레딧 잔액"
            case .ja: label = "クレジット残高"
            case .zh: label = "额度余额"
            }
        }

        let balance: String
        if credit.isUnlimited {
            switch lang {
            case .en: balance = "Unlimited"
            case .ko: balance = "무제한"
            case .ja: balance = "無制限"
            case .zh: balance = "无限制"
            }
        } else {
            balance = credit.balanceText
        }
        return "\(label): \(balance)"
    }

    public static func notInstalledGuide(for agent: AgentKind, _ lang: AppLanguage) -> String {
        switch lang {
        case .en:
            return "\(agent.displayName) CLI (`\(agent.cliBinaryName)`) is not installed. Install it and run `\(agent.loginCommand)`."
        case .ko:
            return "\(agent.displayName) CLI(`\(agent.cliBinaryName)`)가 설치되어 있지 않습니다. 설치 후 `\(agent.loginCommand)`으로 로그인해 주세요."
        case .ja:
            return "\(agent.displayName) CLI (`\(agent.cliBinaryName)`) が未インストールです。導入後 `\(agent.loginCommand)` でログインしてください。"
        case .zh:
            return "未安装 \(agent.displayName) CLI (`\(agent.cliBinaryName)`)。安装后请运行 `\(agent.loginCommand)` 登录。"
        }
    }

    public static func notLoggedInGuide(for agent: AgentKind, _ lang: AppLanguage) -> String {
        switch lang {
        case .en:
            return "Please sign in from Terminal using `\(agent.loginCommand)`, then click Update."
        case .ko:
            return "터미널에서 `\(agent.loginCommand)`으로 로그인한 뒤 Update를 눌러주세요."
        case .ja:
            return "ターミナルで `\(agent.loginCommand)` を実行してログイン後、更新を押してください。"
        case .zh:
            return "请在终端运行 `\(agent.loginCommand)` 登录，然后点击 Update。"
        }
    }

    public static func terminalButton(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Terminal"
        case .ko: return "터미널"
        case .ja: return "ターミナル"
        case .zh: return "终端"
        }
    }

    public static func copyCommandHelp(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Copy command"
        case .ko: return "명령어 복사"
        case .ja: return "コマンドをコピー"
        case .zh: return "复制命令"
        }
    }

    public static func openTerminalHelp(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Copy command and open Terminal"
        case .ko: return "명령어를 복사하고 터미널을 엽니다"
        case .ja: return "コマンドをコピーしてターミナルを開く"
        case .zh: return "复制命令并打开终端"
        }
    }

    public static func waitingFirstFetch(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Waiting for initial refresh..."
        case .ko: return "첫 수집 대기 중..."
        case .ja: return "初回取得を待機中..."
        case .zh: return "等待首次获取..."
        }
    }

    public static func genericError(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Unable to load usage data. Try Update Now."
        case .ko: return "사용량 정보를 불러오지 못했습니다. 다시 Update 해주세요."
        case .ja: return "使用量を取得できませんでした。再更新をお試しください。"
        case .zh: return "无法加载用量数据，请稍后重试更新。"
        }
    }

    // MARK: - About Window

    public static func aboutMenu(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "About AgentBaro"
        case .ko: return "AgentBaro 정보"
        case .ja: return "AgentBaro について"
        case .zh: return "关于 AgentBaro"
        }
    }

    public static func aboutTagline(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "A lightweight native macOS menu bar barometer for your AI coding CLI quotas."
        case .ko: return "AI 코딩 CLI 사용량과 리셋 주기를 한눈에 확인하는 macOS 메뉴바 앱입니다."
        case .ja: return "AIコーディングCLIの使用量とリセット時間をひと目で確認できるmacOSメニューバーアプリです。"
        case .zh: return "一款轻量级原生 macOS 菜单栏工具，用于实时查看 AI 编程 CLI 的配额与重置时间。"
        }
    }

    public static func aboutVersionLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Version"
        case .ko: return "버전"
        case .ja: return "バージョン"
        case .zh: return "版本"
        }
    }

    public static func aboutLicenseLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "License"
        case .ko: return "라이선스"
        case .ja: return "ライセンス"
        case .zh: return "许可证"
        }
    }

    public static func aboutAuthorLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Developer"
        case .ko: return "개발자"
        case .ja: return "開発者"
        case .zh: return "开发者"
        }
    }

    public static func closeButton(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Close"
        case .ko: return "닫기"
        case .ja: return "閉じる"
        case .zh: return "关闭"
        }
    }
}
