import AppKit
import SwiftUI
import UsageCore

@MainActor
enum ScreenshotRenderer {
    static func renderAll(to outputDir: URL) throws {
        try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

        let readyVM = makeDemoViewModel(mode: .allConnected)
        try renderSnapshot(
            viewModel: readyVM,
            colorScheme: .dark,
            appearanceName: .darkAqua,
            menuBarBadge: "68%",
            to: outputDir.appendingPathComponent("dashboard-dark.png")
        )

        let onboardingVM = makeDemoViewModel(mode: .mixedOnboarding)
        try renderSnapshot(
            viewModel: onboardingVM,
            colorScheme: .light,
            appearanceName: .aqua,
            menuBarBadge: "34%",
            to: outputDir.appendingPathComponent("dashboard-onboarding.png")
        )
    }

    private enum DemoMode {
        case allConnected
        case mixedOnboarding
    }

    private static func makeDemoViewModel(mode: DemoMode) -> UsageViewModel {
        let vm = UsageViewModel()
        let now = Date()
        vm.language = .en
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
                            label: "현재 세션 (5h)",
                            usedPercent: 68,
                            resetsAt: now.addingTimeInterval(6_000)
                        ),
                        UsageWindow(
                            id: "demo-claude-7d",
                            label: "주간 한도",
                            usedPercent: 24,
                            resetsAt: now.addingTimeInterval(3 * 86_400 + 7_200)
                        )
                    ],
                    credit: CreditInfo(label: "추가/보너스 크레딧", balanceText: "$12.50 / $50.00"),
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
                            label: "5시간 세션",
                            usedPercent: 34,
                            resetsAt: now.addingTimeInterval(11_400)
                        ),
                        UsageWindow(
                            id: "demo-codex-7d",
                            label: "7일 한도",
                            usedPercent: 52,
                            resetsAt: now.addingTimeInterval(4 * 86_400)
                        )
                    ],
                    credit: CreditInfo(label: "크레딧 잔액", balanceText: "$25.00"),
                    sourceDescription: "로컬 세션 (~/.codex)",
                    updatedAt: now
                ),
                AgentUsageSnapshot(
                    agent: .antigravity,
                    state: .ready,
                    planName: "AI Pro",
                    windows: [
                        UsageWindow(
                            id: "demo-agy-5h",
                            label: "5시간 세션",
                            usedPercent: 18,
                            resetsAt: now.addingTimeInterval(14_400)
                        ),
                        UsageWindow(
                            id: "demo-agy-7d",
                            label: "주간 한도",
                            usedPercent: 41,
                            resetsAt: now.addingTimeInterval(5 * 86_400)
                        )
                    ],
                    credit: CreditInfo(label: "AI 크레딧", balanceText: "1,250 credits"),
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
                            label: "5시간 세션",
                            usedPercent: 34,
                            resetsAt: now.addingTimeInterval(9_600)
                        ),
                        UsageWindow(
                            id: "demo-codex-7d",
                            label: "7일 한도",
                            usedPercent: 19,
                            resetsAt: now.addingTimeInterval(5 * 86_400)
                        )
                    ],
                    sourceDescription: "로컬 세션 (~/.codex)",
                    updatedAt: now
                ),
                AgentUsageSnapshot(
                    agent: .claude,
                    state: .notLoggedIn,
                    detailMessage: "터미널에서 `claude login`으로 로그인해 주세요.",
                    updatedAt: now
                ),
                AgentUsageSnapshot(
                    agent: .antigravity,
                    state: .notInstalled,
                    detailMessage: "Antigravity CLI(`agy`)가 설치되어 있지 않습니다. 설치 후 `agy`를 실행해 Google 계정으로 로그인해 주세요.",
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

        // Render via NSHostingView into a 2x Retina bitmap so native AppKit colors & materials resolve accurately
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
        print("Rendered screenshot: \(url.path) (\(pixelWidth)x\(pixelHeight)px)")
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
                // Simulated macOS menu bar strip (zero personal info)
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

                // Actual AgentBar PopoverView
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
