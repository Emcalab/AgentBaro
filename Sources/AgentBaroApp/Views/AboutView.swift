import AppKit
import SwiftUI
import UsageCore

struct AboutView: View {
    @ObservedObject var viewModel: UsageViewModel
    let onClose: () -> Void

    private var lang: AppLanguage { viewModel.language }

    var body: some View {
        VStack(spacing: 14) {
            // App icon + title + version
            VStack(spacing: 8) {
                if let iconImage = NSApp.applicationIconImage {
                    Image(nsImage: iconImage)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 76, height: 76)
                }

                HStack(spacing: 6) {
                    Text(AppMetadata.appName)
                        .font(.system(size: 18, weight: .bold))
                    Text("v\(AppMetadata.bundleVersionDisplay)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                        .foregroundStyle(Color.accentColor)
                }

                Text(L10n.aboutTagline(lang))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }

            // Metadata card
            VStack(spacing: 6) {
                infoRow(
                    label: L10n.aboutVersionLabel(lang),
                    value: "v\(AppMetadata.bundleVersionDisplay) (\(AppMetadata.bundleBuildDisplay))"
                )
                Divider()
                infoRow(label: L10n.aboutLicenseLabel(lang), value: AppMetadata.licenseName)
                Divider()
                infoRow(label: L10n.aboutAuthorLabel(lang), value: AppMetadata.author)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.08), lineWidth: 1)
            )

            // Full MIT License text
            VStack(alignment: .leading, spacing: 5) {
                Text(AppMetadata.licenseName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)

                ScrollView {
                    Text(AppMetadata.mitLicenseText)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(8)
                }
                .frame(height: 132)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 1)
                )
            }

            // Footer buttons
            HStack(spacing: 8) {
                Text(AppMetadata.copyright)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)

                Spacer()

                Button {
                    NSWorkspace.shared.open(AppMetadata.repositoryURL)
                } label: {
                    Label("GitHub", systemImage: "arrow.up.right.square")
                        .font(.system(size: 11))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(L10n.closeButton(lang)) {
                    onClose()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(18)
        .frame(width: 380)
    }

    private func infoRow(label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.system(size: 11, weight: .medium))
        }
    }
}
