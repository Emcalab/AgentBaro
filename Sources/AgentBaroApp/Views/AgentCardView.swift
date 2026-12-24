import SwiftUI
import UsageCore

struct AgentCardView: View {
    let snapshot: AgentUsageSnapshot
    let language: AppLanguage
    let now: Date
    let isCopied: Bool
    let onCopyCommand: (String) -> Void
    let onOpenTerminal: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            headerRow

            switch snapshot.state {
            case .loading:
                loadingContent
            case .ready:
                readyContent
            case .notInstalled:
                guideContent(
                    command: snapshot.agent.installCommand,
                    message: L10n.notInstalledGuide(for: snapshot.agent, language)
                )
            case .notLoggedIn:
                guideContent(
                    command: snapshot.agent.loginCommand,
                    message: L10n.notLoggedInGuide(for: snapshot.agent, language)
                )
            case .error:
                errorContent
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Image(systemName: snapshot.agent.symbolName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(statusColor)

            Text(snapshot.agent.displayName)
                .font(.system(size: 13, weight: .semibold))

            if let plan = snapshot.planName, !plan.isEmpty {
                Text(plan)
                    .font(.system(size: 10, weight: .medium))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    .foregroundStyle(Color.accentColor)
            }

            Spacer()

            statusBadge
        }
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch snapshot.state {
        case .loading:
            badge(L10n.badgeLoading(language), color: .secondary)
        case .ready:
            if snapshot.isStale {
                badge(L10n.badgeCached(language), color: .orange)
            } else {
                badge(L10n.badgeConnected(language), color: .green)
            }
        case .notInstalled:
            badge(L10n.badgeNotInstalled(language), color: .secondary)
        case .notLoggedIn:
            badge(L10n.badgeNotLoggedIn(language), color: .orange)
        case .error:
            badge(L10n.badgeError(language), color: .red)
        }
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.15)))
            .foregroundStyle(color)
    }

    private var statusColor: Color {
        switch snapshot.state {
        case .loading: return .secondary
        case .ready: return snapshot.isStale ? .orange : .accentColor
        case .notInstalled: return .secondary
        case .notLoggedIn: return .orange
        case .error: return .red
        }
    }

    private var loadingContent: some View {
        HStack(spacing: 6) {
            ProgressView()
                .controlSize(.small)
            Text(resolvedDiagnosticText ?? L10n.waitingFirstFetch(language))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
    }

    private var readyContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(snapshot.windows) { window in
                let safePct = window.usedPercent.safePercent
                let roundedPct = Int(round(safePct))
                let windowTitle = L10n.localizedWindowLabel(window, language)

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(windowTitle)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(L10n.usedPercent(roundedPct, language))
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(usageBarColor(safePct))
                    }

                    GeometryReader { geo in
                        let fillWidth = safePct <= 0
                            ? 0
                            : max(4, geo.size.width * CGFloat(safePct / 100.0))
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                            if fillWidth > 0 {
                                Capsule()
                                    .fill(usageBarColor(safePct))
                                    .frame(width: fillWidth)
                            }
                        }
                    }
                    .frame(height: 6)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(windowTitle)
                    .accessibilityValue(L10n.usedPercent(roundedPct, language))

                    if let resetText = formattedResetText(for: window) {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 9))
                            Text(L10n.resetPrefix(resetText, language))
                                .font(.system(size: 10))
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }

            if let credit = snapshot.credit {
                HStack(spacing: 5) {
                    Image(systemName: "ticket.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.purple)
                    Text(L10n.localizedCredit(credit, language))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.purple.opacity(0.10)))
            }

            if snapshot.isStale, let warning = resolvedDiagnosticText {
                Text(warning)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(warning)
            }

            if let source = snapshot.sourceDescription {
                Text(L10n.sourcePrefix(source, language))
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private func guideContent(command: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(message)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 6) {
                Text(command)
                    .font(.system(size: 10.5, design: .monospaced))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))

                Button(action: { onCopyCommand(command) }) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(L10n.copyCommandHelp(language))

                Button {
                    onOpenTerminal(command)
                } label: {
                    Text(L10n.terminalButton(language))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.accentColor)
                        )
                }
                .buttonStyle(.plain)
                .help(L10n.openTerminalHelp(language))
            }
        }
    }

    @ViewBuilder
    private var errorContent: some View {
        if case .trustRequired(let workspacePath)? = snapshot.diagnostic {
            guideContent(
                command: L10n.trustCommand(workspacePath: workspacePath, cli: snapshot.agent.cliBinaryName),
                message: L10n.trustGuideMessage(language)
            )
        } else {
            Text(resolvedDiagnosticText ?? L10n.genericError(language))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var resolvedDiagnosticText: String? {
        if let diagnostic = snapshot.diagnostic {
            return L10n.diagnosticMessage(diagnostic, agent: snapshot.agent, language)
        }
        if let detail = snapshot.detailMessage, !detail.isEmpty {
            return ParserHelpers.abbreviateHomePath(detail)
        }
        return nil
    }

    private func usageBarColor(_ percent: Double) -> Color {
        if percent >= 85 { return .red }
        if percent >= 60 { return .orange }
        return .green
    }

    private func formattedResetText(for window: UsageWindow) -> String? {
        if let resetsAt = window.resetsAt {
            let interval = resetsAt.timeIntervalSince(now)
            if interval <= 0 {
                return L10n.resetCompleted(language)
            }
            guard interval.isFinite, interval < 365 * 86_400 * 10 else {
                return nil
            }
            let diff = Int(interval)
            let days = diff / 86400
            let hours = (diff % 86400) / 3600
            let minutes = (diff % 3600) / 60

            let clockText: String
            if days > 0 {
                clockText = resetsAt.formatted(
                    Date.FormatStyle(locale: language.locale)
                        .month(.defaultDigits)
                        .day()
                        .hour()
                        .minute()
                )
            } else {
                clockText = resetsAt.formatted(
                    Date.FormatStyle(locale: language.locale)
                        .hour()
                        .minute()
                )
            }

            return L10n.formatCountdown(days: days, hours: hours, minutes: minutes, clockText: clockText, language)
        }
        if window.isUnusedFull {
            return L10n.unusedFullRemaining(language)
        }
        if let desc = window.resetDescription {
            if desc.contains("미사용") || desc.lowercased().contains("unused") {
                return L10n.unusedFullRemaining(language)
            }
            return desc
        }
        return nil
    }
}
