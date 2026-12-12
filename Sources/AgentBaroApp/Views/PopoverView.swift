import SwiftUI
import UsageCore

struct PopoverView: View {
    @ObservedObject var viewModel: UsageViewModel
    let onQuit: () -> Void
    var scrollable: Bool = true
    var currentPopoverSize: (() -> NSSize)? = nil
    var onResizePopover: ((NSSize) -> Void)? = nil
    var onResetPopoverSize: (() -> Void)? = nil
    var onOpenAbout: (() -> Void)? = nil

    private var lang: AppLanguage { viewModel.language }

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                header

                Divider()

                if scrollable {
                    ScrollView {
                        cardsStack
                    }
                } else {
                    cardsStack
                }

                Divider()

                footer
            }

            if scrollable, let currentPopoverSize, let onResizePopover, let onResetPopoverSize {
                resizeOverlay(
                    currentSize: currentPopoverSize,
                    onResize: onResizePopover,
                    onReset: onResetPopoverSize
                )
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
        onReset: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 0) {
            PopoverResizeHandle(
                edge: .bottomLeft,
                currentSize: currentSize,
                onResize: onResize,
                onResetSize: onReset
            )
            .frame(width: 16, height: 14)
            .help(L10n.resizeHelp(lang))

            PopoverResizeHandle(
                edge: .bottom,
                currentSize: currentSize,
                onResize: onResize,
                onResetSize: onReset
            )
            .frame(maxWidth: .infinity)
            .frame(height: 7)
            .frame(maxHeight: 14, alignment: .bottom)
            .help(L10n.resizeHelp(lang))

            ZStack(alignment: .bottomTrailing) {
                PopoverResizeHandle(
                    edge: .bottomRight,
                    currentSize: currentSize,
                    onResize: onResize,
                    onResetSize: onReset
                )
                ResizeGripIndicator()
                    .padding(.trailing, 3)
                    .padding(.bottom, 3)
            }
            .frame(width: 18, height: 18)
            .help(L10n.resizeHelp(lang))
        }
    }

    private var cardsStack: some View {
        VStack(spacing: 10) {
            ForEach(viewModel.snapshots) { snapshot in
                AgentCardView(
                    snapshot: snapshot,
                    language: lang,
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

    private var header: some View {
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
                Text(L10n.recentUpdatedHeader(viewModel.lastUpdatedDisplayText, lang))
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button(action: { viewModel.refreshNow() }) {
                if viewModel.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("Update", systemImage: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(viewModel.isRefreshing)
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

            Text(L10n.rightClickHint(lang))
                .font(.system(size: 9.5))
                .foregroundStyle(.tertiary)

            Button(L10n.quitShort(lang)) {
                onQuit()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.trailing, scrollable ? 12 : 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}
