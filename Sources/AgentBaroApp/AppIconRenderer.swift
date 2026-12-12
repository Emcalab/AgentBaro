import AppKit
import SwiftUI

@MainActor
enum AppIconRenderer {
    /// Renders a standard macOS `.icns` file from `Assets/AppIconSource.png` (or vector fallback)
    /// clipped to Apple's continuous squircle silhouette with subtle outer shadow.
    static func renderICNS(from sourceImageURL: URL?, to icnsURL: URL, previewPNGURL: URL? = nil) throws {
        try FileManager.default.createDirectory(
            at: icnsURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )

        let sourceImage: NSImage? = sourceImageURL.flatMap { NSImage(contentsOf: $0) }

        let entries: [(osType: String, points: Int, scale: Int)] = [
            ("icp4", 16, 1),
            ("ic11", 16, 2),
            ("icp5", 32, 1),
            ("ic12", 32, 2),
            ("ic07", 128, 1),
            ("ic13", 128, 2),
            ("ic08", 256, 1),
            ("ic14", 256, 2),
            ("ic09", 512, 1),
            ("ic10", 512, 2)
        ]

        var body = Data()
        for entry in entries {
            let png = try renderPNGData(sourceImage: sourceImage, points: entry.points, scale: entry.scale)
            body.append(contentsOf: entry.osType.utf8)
            var chunkLength = UInt32(8 + png.count).bigEndian
            withUnsafeBytes(of: &chunkLength) { body.append(contentsOf: $0) }
            body.append(png)

            if entry.osType == "ic09", let previewPNGURL {
                try FileManager.default.createDirectory(
                    at: previewPNGURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try png.write(to: previewPNGURL, options: .atomic)
            }
        }

        var icns = Data("icns".utf8)
        var totalLength = UInt32(8 + body.count).bigEndian
        withUnsafeBytes(of: &totalLength) { icns.append(contentsOf: $0) }
        icns.append(body)

        try icns.write(to: icnsURL, options: .atomic)
        print("Rendered AppIcon.icns at \(icnsURL.path) (\(icns.count) bytes)")
    }

    private static func renderPNGData(sourceImage: NSImage?, points: Int, scale: Int) throws -> Data {
        let pointSize = CGFloat(points)
        let pixelSize = points * scale
        let view = AgentBaroSquircleIconView(sourceImage: sourceImage)
            .frame(width: pointSize, height: pointSize)

        let hostingView = NSHostingView(rootView: view)
        hostingView.frame = NSRect(x: 0, y: 0, width: pointSize, height: pointSize)
        hostingView.layoutSubtreeIfNeeded()

        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSize,
            pixelsHigh: pixelSize,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            throw NSError(domain: "AppIconRenderer", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Unable to allocate icon bitmap"
            ])
        }
        rep.size = NSSize(width: pointSize, height: pointSize)

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.cgContext.interpolationQuality = .high
            hostingView.cacheDisplay(in: hostingView.bounds, to: rep)
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw NSError(domain: "AppIconRenderer", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Unable to encode icon PNG"
            ])
        }
        return data
    }
}

private struct AgentBaroSquircleIconView: View {
    let sourceImage: NSImage?

    var body: some View {
        GeometryReader { geo in
            let s = min(geo.size.width, geo.size.height)
            let pad = s * 0.085
            let inner = s - pad * 2
            let corner = inner * 0.225

            ZStack {
                if let sourceImage {
                    Image(nsImage: sourceImage)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: inner, height: inner)
                        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: corner, style: .continuous)
                                .stroke(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.65), Color.black.opacity(0.08)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: max(0.75, s * 0.01)
                                )
                        )
                        .shadow(color: Color.black.opacity(0.22), radius: s * 0.032, x: 0, y: s * 0.018)
                } else {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.72, green: 0.88, blue: 1.0), Color(red: 0.65, green: 0.78, blue: 0.99)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: inner, height: inner)
                        .shadow(color: Color.black.opacity(0.20), radius: s * 0.03, x: 0, y: s * 0.016)
                }
            }
            .frame(width: s, height: s)
        }
    }
}
