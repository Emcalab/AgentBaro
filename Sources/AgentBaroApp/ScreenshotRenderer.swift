import AppKit
import SwiftUI
import UsageCore

@MainActor
enum ScreenshotRenderer {
    static func renderAll(to outputDir: URL) throws {
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let readyVM = makeDemoViewModel(mode: .allConnected, language: .en)
        try renderSnapshot(
            viewModel: readyVM,
            colorScheme: .dark,
            appearanceName: .darkAqua,
            menuBarBadge: "68%",
            to: outputDir.appendingPathComponent("dashboard-dark.png")
        )

        let onboardingVM = makeDemoViewModel(mode: .mixedOnboarding, language: .en)
        try renderSnapshot(
            viewModel: onboardingVM,
            colorScheme: .light,
            appearanceName: .aqua,
            menuBarBadge: "34%",
            to: outputDir.appendingPathComponent("dashboard-onboarding.png")
        )
    }

    /// Renders a comprehensive visual QA matrix across all 4 languages, light/dark themes,
    /// and edge states (Connected, Cached/Stale, Loading, NotInstalled, NotLoggedIn, Error/TrustRequired)
    /// without touching the host user's live cache or UserDefaults.
    static func renderQAMatrix(to outputDir: URL) throws {
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        for lang in AppLanguage.allCases {
            let connectedVM = makeDemoViewModel(mode: .allConnected, language: lang)
            try renderSnapshot(
                viewModel: connectedVM,
                colorScheme: .dark,
                appearanceName: .darkAqua,
                menuBarBadge: "68%",
                to: outputDir.appendingPathComponent("qa-connected-\(lang.rawValue)-dark.png")
            )

            let onboardingVM = makeDemoViewModel(mode: .mixedOnboarding, language: lang)
            try renderSnapshot(
                viewModel: onboardingVM,
                colorScheme: .light,
                appearanceName: .aqua,
                menuBarBadge: "34%",
                to: outputDir.appendingPathComponent("qa-onboarding-\(lang.rawValue)-light.png")
            )

            let edgeVM = makeDemoViewModel(mode: .qaEdgeStates, language: lang)
            try renderSnapshot(
                viewModel: edgeVM,
                colorScheme: .light,
                appearanceName: .aqua,
                menuBarBadge: "~",
                to: outputDir.appendingPathComponent("qa-edgestates-\(lang.rawValue)-light.png")
            )
        }
    }

    private enum DemoMode {
        case allConnected
        case mixedOnboarding
        case qaEdgeStates
    }

    private static func makeDemoViewModel(mode: DemoMode, language: AppLanguage) -> UsageViewModel {
        // Isolated ViewModel: never loads live user cache or mutates live UserDefaults.
        let vm = UsageViewModel(loadCache: false, persistPreferences: false)
        let now = Date()
        vm.language = language
        vm.refreshInterval = .thirtyMinutes
        vm.lastUpdatedAt = now.addingTimeInterval(-120)
        vm.isRefreshing = false

        switch mode {
        case .allConnected:
            vm.snapshots = [
                AgentUsageSnapshot(
                    agent: .claude,
                    state: .ready,
                    planName: "Max",
                    windows: [
                        UsageWindow(
                            id: "demo-claude-5h",
                            label: "Current Session (5h)",
                            usedPercent: 68,
                            resetsAt: now.addingTimeInterval(6_000),
                            durationMinutes: 300
                        ),
                        UsageWindow(
                            id: "demo-claude-7d",
                            label: "Weekly Limit",
                            usedPercent: 24,
                            resetsAt: now.addingTimeInterval(3 * 86_400 + 7_200),
                            durationMinutes: 10080
                        )
                    ],
                    credit: CreditInfo(label: "extra-credits", balanceText: "$12.50 / $50.00"),
                    sourceDescription: "claude CLI (/usage)",
                    updatedAt: now
                ),
                AgentUsageSnapshot(
                    agent: .codex,
                    state: .ready,
                    planName: "Plus",
                    windows: [
                        UsageWindow(
                            id: "demo-codex-5h",
                            label: "5h Session",
                            usedPercent: 34,
                            resetsAt: now.addingTimeInterval(11_400),
                            durationMinutes: 300
                        ),
                        UsageWindow(
                            id: "demo-codex-7d",
                            label: "7-Day Limit",
                            usedPercent: 52,
                            resetsAt: now.addingTimeInterval(4 * 86_400),
                            durationMinutes: 10080
                        )
                    ],
                    credit: CreditInfo(label: "reset-coupon", balanceText: "1x Full reset (~12/26)"),
                    sourceDescription: "codex app-server",
                    updatedAt: now
                ),
                AgentUsageSnapshot(
                    agent: .antigravity,
                    state: .ready,
                    planName: "AI Pro",
                    windows: [
                        UsageWindow(
                            id: "agy-gemini-5h",
                            label: "Gemini · 5h",
                            usedPercent: 18,
                            resetsAt: now.addingTimeInterval(14_400),
                            durationMinutes: 300,
                            windowGroup: "Gemini",
                            windowType: "5h"
                        ),
                        UsageWindow(
                            id: "agy-3p-5h",
                            label: "Claude/GPT · 5h",
                            usedPercent: 0,
                            isUnusedFull: true
                        )
                    ],
                    credit: CreditInfo(label: "ai-credits", balanceText: "1,250 credits"),
                    sourceDescription: "agy usage --json",
                    updatedAt: now
                )
            ]

        case .mixedOnboarding:
            vm.snapshots = [
                AgentUsageSnapshot(
                    agent: .codex,
                    state: .ready,
                    planName: "Plus",
                    windows: [
                        UsageWindow(
                            id: "demo-codex-5h",
                            label: "5h Session",
                            usedPercent: 34,
                            resetsAt: now.addingTimeInterval(9_600),
                            durationMinutes: 300
                        ),
                        UsageWindow(
                            id: "demo-codex-7d",
                            label: "7-Day Limit",
                            usedPercent: 19,
                            resetsAt: now.addingTimeInterval(5 * 86_400),
                            durationMinutes: 10080
                        )
                    ],
                    sourceDescription: "codex app-server",
                    updatedAt: now
                ),
                AgentUsageSnapshot(
                    agent: .claude,
                    state: .notLoggedIn,
                    updatedAt: now
                ),
                AgentUsageSnapshot(
                    agent: .antigravity,
                    state: .notInstalled,
                    updatedAt: now
                )
            ]

        case .qaEdgeStates:
            vm.snapshots = [
                AgentUsageSnapshot(
                    agent: .claude,
                    state: .error,
                    diagnostic: .trustRequired(workspacePath: "~/Library/Application Support/AgentBaro/ClaudeWorkspace"),
                    updatedAt: now
                ),
                AgentUsageSnapshot(
                    agent: .codex,
                    state: .ready,
                    planName: "Plus",
                    windows: [
                        UsageWindow(
                            id: "codex-primary",
                            label: "3h Session",
                            usedPercent: 0,
                            resetsAt: now.addingTimeInterval(-60),
                            durationMinutes: 180
                        ),
                        UsageWindow(
                            id: "codex-secondary",
                            label: "7-Day Limit",
                            usedPercent: 92,
                            resetsAt: now.addingTimeInterval(2 * 86_400),
                            durationMinutes: 10080
                        )
                    ],
                    diagnostic: .offlineLocalSession,
                    sourceDescription: "local-codex-sessions",
                    updatedAt: now.addingTimeInterval(-1800),
                    isStale: true
                ),
                AgentUsageSnapshot(
                    agent: .antigravity,
                    state: .loading,
                    diagnostic: .waitingFirstFetch,
                    updatedAt: now
                )
            ]
        }

        return vm
    }

    private static func renderSnapshot(
        viewModel: UsageViewModel,
        colorScheme: ColorScheme,
        appearanceName: NSAppearance.Name,
        menuBarBadge: String,
        to url: URL
    ) throws {
        let appearance = NSAppearance(named: appearanceName)
        NSApp.appearance = appearance

        let showcaseView = ScreenshotShowcaseView(
            viewModel: viewModel,
            menuBarBadge: menuBarBadge,
            isDark: colorScheme == .dark
        )
        .environment(\.colorScheme, colorScheme)

        let hostingView = NSHostingView(rootView: showcaseView)
        hostingView.appearance = appearance
        let fittingSize = hostingView.fittingSize
        hostingView.frame = NSRect(origin: .zero, size: fittingSize)
        hostingView.layoutSubtreeIfNeeded()

        let scale: CGFloat = 2.0
        let pixelWidth = Int(ceil(fittingSize.width * scale))
        let pixelHeight = Int(ceil(fittingSize.height * scale))

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "ScreenshotRenderer", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Failed to allocate bitmap representation"
            ])
        }
        rep.size = fittingSize

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.cgContext.interpolationQuality = .high
            hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let pngData = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "ScreenshotRenderer", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Failed to encode PNG"
            ])
        }

        try pngData.write(to: url, options: .atomic)
        print("Rendered screenshot: \(url.lastPathComponent) (\(pixelWidth)x\(pixelHeight)px)")
    }
}

private struct ScreenshotShowcaseView: View {
    @ObservedObject var viewModel: UsageViewModel
    let menuBarBadge: String
    let isDark: Bool

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(
                colors: isDark
                    ? [Color(red: 0.08, green: 0.10, blue: 0.16), Color(red: 0.14, green: 0.11, blue: 0.22)]
                    : [Color(red: 0.85, green: 0.90, blue: 0.98), Color(red: 0.92, green: 0.88, blue: 0.96)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    Spacer()
                    HStack(spacing: 4) {
                        Image(systemName: "gauge.with.dots.needle.67percent")
                            .font(.system(size: 12, weight: .semibold))
                        Text(menuBarBadge)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(Color.accentColor.opacity(0.22))
                    )

                    Image(systemName: "wifi")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text("Sat 21:00")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    (isDark ? Color.black.opacity(0.45) : Color.white.opacity(0.65))
                )

                PopoverView(viewModel: viewModel, onQuit: {}, scrollable: false)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.primary.opacity(isDark ? 0.18 : 0.10), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(isDark ? 0.45 : 0.18), radius: 22, x: 0, y: 12)
                    .padding(.horizontal, 36)
                    .padding(.bottom, 32)
            }
        }
        .frame(width: 428)
        .fixedSize(horizontal: false, vertical: true)
    }
}
