import AppKit
import Foundation

MainActor.assumeIsolated {
    let args = CommandLine.arguments

    if let flagIndex = args.firstIndex(of: "--render-screenshots") {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outputPath: String
        if flagIndex + 1 < args.count {
            outputPath = args[flagIndex + 1]
        } else {
            outputPath = FileManager.default.currentDirectoryPath + "/docs/screenshots"
        }

        do {
            try ScreenshotRenderer.renderAll(to: URL(fileURLWithPath: outputPath, isDirectory: true))
            exit(0)
        } catch {
            fputs("Screenshot rendering failed: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    if let flagIndex = args.firstIndex(of: "--render-icns") {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outputPath: String
        if flagIndex + 1 < args.count {
            outputPath = args[flagIndex + 1]
        } else {
            outputPath = FileManager.default.currentDirectoryPath + "/Assets/AppIcon.icns"
        }

        let sourcePath: URL? = {
            if let srcFlag = args.firstIndex(of: "--source"), srcFlag + 1 < args.count {
                return URL(fileURLWithPath: args[srcFlag + 1])
            }
            let defaultSrc = URL(fileURLWithPath: outputPath)
                .deletingLastPathComponent()
                .appendingPathComponent("AppIconSource.png")
            return FileManager.default.fileExists(atPath: defaultSrc.path) ? defaultSrc : nil
        }()

        let previewURL: URL? = {
            if let pFlag = args.firstIndex(of: "--preview"), pFlag + 1 < args.count {
                return URL(fileURLWithPath: args[pFlag + 1])
            }
            return nil
        }()

        do {
            try AppIconRenderer.renderICNS(
                from: sourcePath,
                to: URL(fileURLWithPath: outputPath),
                previewPNGURL: previewURL
            )
            exit(0)
        } catch {
            fputs("ICNS rendering failed: \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
