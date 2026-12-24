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
        case .en: return "AgentBaro — Left-click: Dashboard / Right-click: Menu"
        case .ko: return "AgentBaro — 좌클릭: 대시보드 / 우클릭: 메뉴"
        case .ja: return "AgentBaro — 左クリック: ダッシュボード / 右クリック: メニュー"
        case .zh: return "AgentBaro — 左键: 查看面板 / 右键: 菜单"
        }
    }

    public static func accessibilityStatusLabel(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "AgentBaro AI Usage"
        case .ko: return "AgentBaro AI 사용량"
        case .ja: return "AgentBaro AI 使用量"
        case .zh: return "AgentBaro AI 用量"
        }
    }

    public static func updateNow(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Update Now"
        case .ko: return "지금 업데이트"
        case .ja: return "今すぐ更新"
        case .zh: return "立即更新"
        }
    }

    public static func updateShort(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Update"
        case .ko: return "업데이트"
        case .ja: return "更新"
        case .zh: return "更新"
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

    public static func settingsMenu(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Settings"
        case .ko: return "설정"
        case .ja: return "設定"
        case .zh: return "设置"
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

    public static func launchAtLoginApproval(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Launch at Login (Approve in Settings...)"
        case .ko: return "로그인 시 자동 실행 (시스템 설정에서 허용...)"
        case .ja: return "ログイン時に自動起動 (設定で許可...)"
        case .zh: return "登录时自动启动 (在系统设置中允许...)"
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
        case .en: return "Fetch latest usage from all agents now (⌘R)"
        case .ko: return "지금 바로 모든 에이전트 사용량 수집 (⌘R)"
        case .ja: return "すべてのエージェントの使用量を今すぐ取得 (⌘R)"
        case .zh: return "立即获取所有代理的最新用量 (⌘R)"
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

    public static func badgeLoading(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Loading"
        case .ko: return "수집 중"
        case .ja: return "取得中"
        case .zh: return "加载中"
        }
    }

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

        // Structured Antigravity group + windowType (supports any future model groups automatically)
        if let group = window.windowGroup, let wType = window.windowType {
            let suffix: String
            switch (wType.lowercased(), lang) {
            case ("5h", .en): suffix = "5h"
            case ("5h", .ko): suffix = "5시간"
            case ("5h", .ja): suffix = "5時間"
            case ("5h", .zh): suffix = "5小时"
            case ("weekly", .en): suffix = "Weekly"
            case ("weekly", .ko): suffix = "주간"
            case ("weekly", .ja): suffix = "週間"
            case ("weekly", .zh): suffix = "每周"
            default: suffix = wType
            }
            return "\(group) · \(suffix)"
        }

        // Per-model Claude limits parsed from headers like "Current week (Fable only)"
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

        // Codex dynamic duration formatting (respects non-5h / non-7d server durations)
        if id.contains("codex-") || id.contains("demo-codex-") {
            if let mins = window.durationMinutes, mins > 0 {
                return localizedDurationLabel(minutes: mins, lang)
            }
            if id.contains("primary") || id.contains("5h") {
                return localizedDurationLabel(minutes: 300, lang)
            }
            if id.contains("secondary") || id.contains("weekly") || id.contains("7d") {
                return localizedDurationLabel(minutes: 10080, lang)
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
        if id.hasPrefix("agy-session") {
            return localizedDurationLabel(minutes: 300, lang)
        }
        if id.hasPrefix("agy-weekly") {
            switch lang {
            case .en: return "Weekly Limit"
            case .ko: return "주간 한도"
            case .ja: return "週間上限"
            case .zh: return "每周限额"
            }
        }
        if id.hasPrefix("agy-quota") {
            switch lang {
            case .en: return "Quota"
            case .ko: return "할당량"
            case .ja: return "クォータ"
            case .zh: return "配额"
            }
        }
        return window.label
    }

    private static func localizedDurationLabel(minutes: Int, _ lang: AppLanguage) -> String {
        if minutes >= 60 * 24 * 2 {
            let days = Int(round(Double(minutes) / (60.0 * 24.0)))
            switch lang {
            case .en: return "\(days)-Day Limit"
            case .ko: return "\(days)일 한도"
            case .ja: return "\(days)日間上限"
            case .zh: return "\(days)天限额"
            }
        }
        if minutes >= 60 {
            let hours = Int(round(Double(minutes) / 60.0))
            switch lang {
            case .en: return "\(hours)h Session"
            case .ko: return "\(hours)시간 세션"
            case .ja: return "\(hours)時間セッション"
            case .zh: return "\(hours)小时会话"
            }
        }
        switch lang {
        case .en: return "\(minutes)m Session"
        case .ko: return "\(minutes)분 세션"
        case .ja: return "\(minutes)分セッション"
        case .zh: return "\(minutes)分钟会话"
        }
    }

    public static func localizedCredit(_ credit: CreditInfo, _ lang: AppLanguage) -> String {
        let label: String
        let lower = credit.label.lowercased()
        if lower == "reset-coupon" {
            switch lang {
            case .en: label = "Free Reset Coupon"
            case .ko: label = "무료 리셋 쿠폰"
            case .ja: label = "無料リセットクーポン"
            case .zh: label = "免费重置券"
            }
        } else if lower == "credits-and-coupon" {
            switch lang {
            case .en: label = "Credits & Coupon"
            case .ko: label = "크레딧 · 쿠폰"
            case .ja: label = "クレジット・クーポン"
            case .zh: label = "额度与重置券"
            }
        } else if lower.contains("extra") || lower.contains("bonus") || credit.label.contains("보너스") {
            switch lang {
            case .en: label = "Extra / Bonus Credits"
            case .ko: label = "추가/보너스 크레딧"
            case .ja: label = "追加/ボーナスクレジット"
            case .zh: label = "额外/赠送额度"
            }
        } else if lower.contains("ai") {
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

    /// Localizes structured diagnostics in all 4 supported languages (never baking prose into cache).
    public static func diagnosticMessage(_ diagnostic: UsageDiagnostic, agent: AgentKind, _ lang: AppLanguage) -> String {
        let cli = agent.cliBinaryName
        switch (diagnostic, lang) {
        case (.waitingFirstFetch, _):
            return waitingFirstFetch(lang)

        case (.timeout, .en): return "\(cli) CLI timed out. Check your connection and try Update."
        case (.timeout, .ko): return "\(cli) CLI 응답 시간이 초과되었습니다. 네트워크 확인 후 다시 업데이트해 주세요."
        case (.timeout, .ja): return "\(cli) CLI がタイムアウトしました。接続を確認して更新してください。"
        case (.timeout, .zh): return "\(cli) CLI 响应超时，请检查网络后重试更新。"

        case (.parseFailed, .en): return "Could not read quota output from \(cli) CLI. Try Update again."
        case (.parseFailed, .ko): return "\(cli) CLI에서 사용량 출력을 읽지 못했습니다. 다시 업데이트해 주세요."
        case (.parseFailed, .ja): return "\(cli) CLI の使用量出力を読み取れませんでした。再更新してください。"
        case (.parseFailed, .zh): return "无法解析 \(cli) CLI 的用量输出，请稍后重试更新。"

        case (.rateLimited, .en): return "\(agent.displayName) usage endpoint is temporarily rate limited. Try again shortly."
        case (.rateLimited, .ko): return "\(agent.displayName) 사용량 조회가 일시적으로 제한되었습니다. 잠시 후 다시 시도해 주세요."
        case (.rateLimited, .ja): return "\(agent.displayName) の使用量取得が一時的に制限されています。しばらくしてから再試行してください。"
        case (.rateLimited, .zh): return "\(agent.displayName) 用量查询暂时受限，请稍后再试。"

        case (.loadFailed, .en): return "\(agent.displayName) CLI could not load usage data. Check network status."
        case (.loadFailed, .ko): return "\(agent.displayName) CLI가 사용량 데이터를 불러오지 못했습니다. 네트워크 상태를 확인해 주세요."
        case (.loadFailed, .ja): return "\(agent.displayName) CLI が使用量データを読み込めませんでした。ネットワークを確認してください。"
        case (.loadFailed, .zh): return "\(agent.displayName) CLI 无法加载用量数据，请检查网络连接。"

        case (.noUsageLimits, .en): return "No plan usage limits available for this account (e.g. API key / usage-billed org)."
        case (.noUsageLimits, .ko): return "현재 로그인 방식에서는 구독 사용량 한도를 제공하지 않습니다 (API 키/종량제 계정 등)."
        case (.noUsageLimits, .ja): return "このアカウント種別ではプラン使用量上限が表示されません（APIキー/従量課金など）。"
        case (.noUsageLimits, .zh): return "当前登录方式不提供订阅配额上限（如 API Key 或按量计费账户）。"

        case (.trustRequired(let path), .en):
            let cmd = trustCommand(workspacePath: path, cli: cli)
            return "Folder trust required. Run the command below in Terminal and trust the workspace once (\(cmd))."
        case (.trustRequired(let path), .ko):
            let cmd = trustCommand(workspacePath: path, cli: cli)
            return "폴더 신뢰 확인이 필요합니다. 터미널에서 아래 명령을 실행해 한 번만 신뢰해 주세요 (\(cmd))."
        case (.trustRequired(let path), .ja):
            let cmd = trustCommand(workspacePath: path, cli: cli)
            return "フォルダの信頼確認が必要です。ターミナルで下のコマンドを実行し一度許可してください (\(cmd))."
        case (.trustRequired(let path), .zh):
            let cmd = trustCommand(workspacePath: path, cli: cli)
            return "需要确认文件夹信任。请在终端运行下方命令并允许一次 (\(cmd))。"

        case (.unsupportedProvider(let provider), .en):
            return "Subscription usage limits are not available when signed in via \(provider)."
        case (.unsupportedProvider(let provider), .ko):
            return "\(provider) 경유 로그인에서는 구독 사용량 한도를 조회할 수 없습니다."
        case (.unsupportedProvider(let provider), .ja):
            return "\(provider) 経由のログインではサブスクリプション使用量上限を取得できません。"
        case (.unsupportedProvider(let provider), .zh):
            return "通过 \(provider) 登录时无法查询订阅配额上限。"

        case (.promptNotReady, .en):
            return "\(cli) CLI did not reach the interactive prompt. Run `\(cli)` in Terminal to finish any startup screen."
        case (.promptNotReady, .ko):
            return "\(cli) CLI가 입력 대기 상태에 도달하지 못했습니다. 터미널에서 `\(cli)` 실행 시 초기 안내 화면이 있는지 확인해 주세요."
        case (.promptNotReady, .ja):
            return "\(cli) CLI が入力プロンプトに到達しませんでした。ターミナルで `\(cli)` を実行して初期画面を確認してください。"
        case (.promptNotReady, .zh):
            return "\(cli) CLI 未进入输入提示符，请在终端运行 `\(cli)` 完成初始引导界面。"

        case (.exitedEarly(let code, let bySignal), .en):
            return bySignal ? "\(cli) CLI terminated by signal \(code)." : "\(cli) CLI exited unexpectedly (exit \(code))."
        case (.exitedEarly(let code, let bySignal), .ko):
            return bySignal ? "\(cli) CLI가 시그널(\(code))로 종료되었습니다." : "\(cli) CLI가 예기치 않게 종료되었습니다 (exit \(code))."
        case (.exitedEarly(let code, let bySignal), .ja):
            return bySignal ? "\(cli) CLI がシグナル \(code) で終了しました。" : "\(cli) CLI が予期せず終了しました (exit \(code))。"
        case (.exitedEarly(let code, let bySignal), .zh):
            return bySignal ? "\(cli) CLI 被信号 \(code) 终止。" : "\(cli) CLI 意外退出 (exit \(code))。"

        case (.staleFallback, .en): return "Refresh failed (showing cached data)"
        case (.staleFallback, .ko): return "갱신 실패 (캐시 데이터 표시 중)"
        case (.staleFallback, .ja): return "更新失敗 (キャッシュを表示中)"
        case (.staleFallback, .zh): return "刷新失败 (显示缓存数据)"

        case (.offlineLocalSession, .en): return "Live query failed (showing last local session)"
        case (.offlineLocalSession, .ko): return "실시간 조회 실패 (마지막 로컬 세션 표시 중)"
        case (.offlineLocalSession, .ja): return "ライブ取得失敗 (ローカル履歴を表示中)"
        case (.offlineLocalSession, .zh): return "实时查询失败 (显示本地历史会话)"

        case (.codexNoSessions, .en): return "Codex credentials found, but no CLI or recent sessions yet."
        case (.codexNoSessions, .ko): return "Codex 로그인 정보는 있으나 CLI 또는 최근 세션 기록이 없습니다."
        case (.codexNoSessions, .ja): return "Codex の認証はありますが、CLI または最近のセッション履歴がありません。"
        case (.codexNoSessions, .zh): return "检测到 Codex 登录凭据，但尚未安装 CLI 或暂无最近会话记录。"

        case (.collectionFailed, _):
            return genericError(lang)
        }
    }

    /// Builds a POSIX-safe shell command using `$HOME/...` (tilde does not expand inside double quotes).
    public static func trustCommand(workspacePath: String, cli: String) -> String {
        let expandedForDoubleQuotes: String
        if workspacePath == "~" {
            expandedForDoubleQuotes = "$HOME"
        } else if workspacePath.hasPrefix("~/") {
            let suffix = String(workspacePath.dropFirst(2))
            let escaped = suffix
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "$", with: "\\$")
                .replacingOccurrences(of: "`", with: "\\`")
            expandedForDoubleQuotes = "$HOME/\(escaped)"
        } else {
            let escaped = workspacePath
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
                .replacingOccurrences(of: "$", with: "\\$")
                .replacingOccurrences(of: "`", with: "\\`")
            expandedForDoubleQuotes = escaped
        }
        return "cd \"\(expandedForDoubleQuotes)\" && \(cli)"
    }

    public static func trustGuideMessage(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Folder trust required. Run this command in Terminal and trust the workspace once."
        case .ko: return "폴더 신뢰 확인이 필요합니다. 터미널에서 아래 명령을 실행해 한 번만 신뢰해 주세요."
        case .ja: return "フォルダの信頼確認が必要です。ターミナルで下のコマンドを実行し一度許可してください。"
        case .zh: return "需要确认文件夹信任。请在终端运行下方命令并允许一次。"
        }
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
            return "터미널에서 `\(agent.loginCommand)`으로 로그인한 뒤 업데이트를 눌러주세요."
        case .ja:
            return "ターミナルで `\(agent.loginCommand)` を実行してログイン後、更新を押してください。"
        case .zh:
            return "请在终端运行 `\(agent.loginCommand)` 登录，然后点击更新。"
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
        case .en: return "Copy command to clipboard"
        case .ko: return "명령어를 클립보드에 복사"
        case .ja: return "コマンドをクリップボードにコピー"
        case .zh: return "复制命令到剪贴板"
        }
    }

    public static func openTerminalHelp(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Copy command to clipboard and open Terminal"
        case .ko: return "명령어를 클립보드에 복사하고 터미널을 엽니다"
        case .ja: return "コマンドをコピーしてターミナルを開く"
        case .zh: return "复制命令并打开终端"
        }
    }

    public static func waitingFirstFetch(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Fetching initial usage..."
        case .ko: return "초기 사용량 수집 중..."
        case .ja: return "初回使用量を取得中..."
        case .zh: return "正在获取初始用量..."
        }
    }

    public static func genericError(_ lang: AppLanguage) -> String {
        switch lang {
        case .en: return "Unable to load usage data. Try Update Now."
        case .ko: return "사용량 정보를 불러오지 못했습니다. 다시 업데이트해 주세요."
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
