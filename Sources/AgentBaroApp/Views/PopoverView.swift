import ServiceManagement
import SwiftUI
import UsageCore

struct PopoverView: View {
    @ObservedObject var viewModel: UsageViewModel
    let onQuit: () -> Void
    var scrollable: Bool = true
    var currentPopoverSize: (() -> NSSize)? = nil
    var onResizePopover: ((NSSize) -> Void)? = nil
    var onEndResizePopover: ((NSSize) -> Void)? = nil
    var onResetPopoverSize: (() -> Void)? = nil
    var onOpenAbout: (() -> Void)? = nil
    var onToggleLaunchAtLogin: (() -> Void)? = nil
    var launchAtLoginStatus: (() -> SMAppService.Status)? = nil

    private var lang: AppLanguage { viewModel.language }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            ZStack(alignment: .bottom) {
                VStack(spacing: 0) {
                    header(now: context.date)

                    Divider()

                    if scrollable {
                        ScrollView {
                            cardsStack(now: context.date)
                        }
                    } else {
                        cardsStack(now: context.date)
                    }

                    Divider()

                    footer
                        .padding(.bottom, scrollable ? 6 : 0)
                }

                if scrollable,
                   let currentPopoverSize,
                   let onResizePopover,
                   let onEndResizePopover,
                   let onResetPopoverSize {
                    resizeOverlay(
                        currentSize: currentPopoverSize,
                        onResize: onResizePopover,
                        onResizeEnd: onEndResizePopover,
                        onReset: onResetPopoverSize
                    )
                }
            }
        }
        .frame(
            minWidth: scrollable ? 330 : 356,
            idealWidth: 368,
            maxWidth: scrollable ? .infinity : 356,
            minHeight: scrollable ? 320 : nil,
            maxHeight: scrollable ? .infinity : nil
        )
    }

    private func resizeOverlay(
        currentSize: @escaping () -> NSSize,
        onResize: @escaping (NSSize) -> Void,
        onResizeEnd: @escaping (NSSize) -> Void,
        onReset: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 0) {
            PopoverResizeHandle(
                edge: .bottomLeft,
                currentSize: currentSize,
                onResize: onResize,
                onResizeEnd: onResizeEnd,
                onResetSize: onReset
            )
            .frame(width: 14, height: 10)
            .help(L10n.resizeHelp(lang))
            .accessibilityHidden(true)

            PopoverResizeHandle(
                edge: .bottom,
                currentSize: currentSize,
                onResize: onResize,
                onResizeEnd: onResizeEnd,
                onResetSize: onReset
            )
            .frame(maxWidth: .infinity)
            .frame(height: 5)
            .frame(maxHeight: 10, alignment: .bottom)
            .help(L10n.resizeHelp(lang))
            .accessibilityHidden(true)

            ZStack(alignment: .bottomTrailing) {
                PopoverResizeHandle(
                    edge: .bottomRight,
                    currentSize: currentSize,
                    onResize: onResize,
                    onResizeEnd: onResizeEnd,
                    onResetSize: onReset
                )
                ResizeGripIndicator()
                    .padding(.trailing, 3)
                    .padding(.bottom, 3)
            }
            .frame(width: 16, height: 16)
            .help(L10n.resizeHelp(lang))
            .accessibilityHidden(true)
        }
    }

    private func cardsStack(now: Date) -> some View {
        VStack(spacing: 10) {
            ForEach(viewModel.snapshots) { snapshot in
                AgentCardView(
                    snapshot: snapshot,
                    language: lang,
                    now: now,
                    isCopied: viewModel.copiedCommandAgent == snapshot.agent,
                    onCopyCommand: { cmd in
                        viewModel.copyCommand(cmd, for: snapshot.agent)
                    },
                    onOpenTerminal: { cmd in
                        viewModel.openTerminalWithCopiedCommand(cmd, for: snapshot.agent)
                    }
                )
            }
        }
        .padding(12)
    }

    private func header(now: Date) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "gauge.with.dots.needle.67percent")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(AppMetadata.appName)
                        .font(.system(size: 13, weight: .bold))
                    Button {
                        onOpenAbout?()
                    } label: {
                        Text("v\(AppMetadata.bundleVersionDisplay)")
                            .font(.system(size: 9.5, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                    .buttonStyle(.plain)
                    .help(L10n.aboutMenu(lang))
                }
                Text(L10n.recentUpdatedHeader(viewModel.lastUpdatedDisplayText(relativeTo: now), lang))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: { viewModel.refreshNow(manual: true) }) {
                if viewModel.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label(L10n.updateShort(lang), systemImage: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.isRefreshing)
            .keyboardShortcut("r", modifiers: .command)
            .help(L10n.updateButtonHelp(lang))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(RefreshInterval.allCases) { interval in
                    Button {
                        viewModel.refreshInterval = interval
                    } label: {
                        if viewModel.refreshInterval == interval {
                            Label(L10n.intervalDisplayName(interval, lang), systemImage: "checkmark")
                        } else {
                            Text(L10n.intervalDisplayName(interval, lang))
                        }
                    }
                }
            } label: {
                Label(L10n.intervalDisplayName(viewModel.refreshInterval, lang), systemImage: "timer")
                    .font(.system(size: 10.5))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            Menu {
                Menu(L10n.languageMenu(lang)) {
                    ForEach(AppLanguage.allCases) { option in
                        Button {
                            viewModel.language = option
                        } label: {
                            if viewModel.language == option {
                                Label(option.nativeDisplayName, systemImage: "checkmark")
                            } else {
                                Text(option.nativeDisplayName)
                            }
                        }
                    }
                }

                if let onToggleLaunchAtLogin {
                    let status = launchAtLoginStatus?() ?? .notRegistered
                    Button {
                        onToggleLaunchAtLogin()
                    } label: {
                        let title = status == .requiresApproval
                            ? L10n.launchAtLoginApproval(lang)
                            : L10n.launchAtLogin(lang)
                        if status == .enabled {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(title)
                        }
                    }
                }

                if let onResetPopoverSize {
                    Button(L10n.resetWindowSize(lang)) {
                        onResetPopoverSize()
                    }
                }

                if let onOpenAbout {
                    Divider()
                    Button(L10n.aboutMenu(lang)) {
                        onOpenAbout()
                    }
                }
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(L10n.settingsMenu(lang))

            Button(L10n.quitShort(lang)) {
                onQuit()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .keyboardShortcut("q", modifiers: .command)
            .padding(.trailing, scrollable ? 12 : 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
