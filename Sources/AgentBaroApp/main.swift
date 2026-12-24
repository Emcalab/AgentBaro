import AppKit
import Darwin
import Foundation
import UsageCore

private enum SingleInstanceLockResult {
    case acquired(Int32)
    case alreadyLocked
    case openFailed
}

/// Acquires a non-blocking single-instance advisory lock with `O_CLOEXEC | O_NOFOLLOW`
/// so spawned child CLIs never inherit the lock FD and `open()` errors never mimic an active instance.
private func acquireSingleInstanceLock() -> SingleInstanceLockResult {
    let fm = FileManager.default
    let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        ?? fm.temporaryDirectory
    let dir = appSupport.appendingPathComponent("AgentBaro", isDirectory: true)
    try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let lockPath = dir.appendingPathComponent("agentbaro.lock").path
    let fd = Darwin.open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
    guard fd >= 0 else { return .openFailed }
    if flock(fd, LOCK_EX | LOCK_NB) != 0 {
        let err = errno
        Darwin.close(fd)
        return (err == EWOULDBLOCK || err == EAGAIN) ? .alreadyLocked : .openFailed
    }
    return .acquired(fd)
}

MainActor.assumeIsolated {
    // Ignore SIGPIPE process-wide so unexpected child pipe/PTY disconnects never terminate the app.
    signal(SIGPIPE, SIG_IGN)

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

    if let flagIndex = args.firstIndex(of: "--qa-render") {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

        let outputPath: String
        if flagIndex + 1 < args.count {
            outputPath = args[flagIndex + 1]
        } else {
            outputPath = FileManager.default.temporaryDirectory.appendingPathComponent("AgentBaro-QA").path
        }

        do {
            try ScreenshotRenderer.renderQAMatrix(to: URL(fileURLWithPath: outputPath, isDirectory: true))
            exit(0)
        } catch {
            fputs("QA visual matrix rendering failed: \(error.localizedDescription)\n", stderr)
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

    // Prevent duplicate menu bar instances; only exit if another instance actually holds the lock.
    let lockFD: Int32?
    switch acquireSingleInstanceLock() {
    case .acquired(let fd):
        lockFD = fd
    case .alreadyLocked:
        if let bundleID = Bundle.main.bundleIdentifier {
            let others = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .filter { $0.processIdentifier != ProcessInfo.processInfo.processIdentifier }
            others.first?.activate()
        }
        exit(0)
    case .openFailed:
        lockFD = nil
    }

    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)

    // Anchor delegate lifetime explicitly because `NSApplication.delegate` is weak.
    withExtendedLifetime(delegate) {
        app.run()
    }

    if let lockFD {
        Darwin.close(lockFD)
    }
}
