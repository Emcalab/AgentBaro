import Darwin
import Foundation

public struct CommandResult: Sendable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32
    public let timedOut: Bool

    public var combinedOutput: String {
        if stderr.isEmpty { return stdout }
        if stdout.isEmpty { return stderr }
        return stdout + "\n" + stderr
    }
}

public final class CommandRunner: Sendable {
    public static let shared = CommandRunner()

    public init() {}

    /// Builds a generous PATH suitable for macOS GUI apps that don't inherit interactive shell profiles.
    public func enrichedEnvironment(extra: [String: String] = [:]) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = NSHomeDirectory()

        var searchDirs: [String] = [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.bun/bin",
            "\(home)/.volta/bin",
            "\(home)/.claude/local",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ]

        // Include newest nvm / fnm node bin directories if present
        searchDirs.append(contentsOf: discoveredNodeManagerBinDirs(home: home))

        if let existing = env["PATH"], !existing.isEmpty {
            searchDirs.append(contentsOf: existing.split(separator: ":").map(String.init))
        }

        var seen = Set<String>()
        let uniqueDirs = searchDirs.filter { seen.insert($0).inserted }
        env["PATH"] = uniqueDirs.joined(separator: ":")
        env["TERM"] = "xterm-256color"
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        env["NO_COLOR"] = "1"

        for (key, value) in extra {
            env[key] = value
        }
        return env
    }

    /// Locates a CLI binary across standard macOS paths, node version managers, and login zsh fallback.
    public func findBinary(named binaryName: String) -> String? {
        let fm = FileManager.default
        let env = enrichedEnvironment()

        if let pathEnv = env["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/\(binaryName)"
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }

        // Fallback to user's login shell in case PATH is customized in ~/.zprofile or ~/.zshrc
        let result = run(
            executablePath: "/bin/zsh",
            arguments: ["-lc", "command -v \(binaryName)"],
            timeoutSeconds: 4
        )
        let resolved = result.stdout
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .last ?? ""

        if !resolved.isEmpty && fm.isExecutableFile(atPath: resolved) {
            return resolved
        }
        return nil
    }

    /// Runs a non-interactive CLI command with timeout protection and deadlock-safe pipe draining.
    public func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]? = nil,
        timeoutSeconds: TimeInterval = 12
    ) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = environment ?? enrichedEnvironment()

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        final class Box: @unchecked Sendable {
            var stdoutData = Data()
            var stderrData = Data()
        }
        let box = Box()
        let group = DispatchGroup()

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            box.stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        group.enter()
        DispatchQueue.global(qos: .utility).async {
            box.stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        do {
            try process.run()
        } catch {
            return CommandResult(
                stdout: "",
                stderr: "Failed to launch \(executablePath): \(error.localizedDescription)",
                exitCode: -1,
                timedOut: false
            )
        }

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var timedOut = false
        while process.isRunning {
            if Date() >= deadline {
                timedOut = true
                process.terminate()
                Thread.sleep(forTimeInterval: 0.25)
                if process.isRunning {
                    kill(process.processIdentifier, SIGKILL)
                }
                break
            }
            Thread.sleep(forTimeInterval: 0.05)
        }

        process.waitUntilExit()
        _ = group.wait(timeout: .now() + 2)

        let stdout = String(data: box.stdoutData, encoding: .utf8) ?? ""
        let stderr = String(data: box.stderrData, encoding: .utf8) ?? ""
        return CommandResult(
            stdout: stdout,
            stderr: stderr,
            exitCode: process.terminationStatus,
            timedOut: timedOut
        )
    }

    /// Runs an interactive TUI CLI inside a pseudo-terminal (PTY), sends a slash command (e.g. "/usage"),
    /// captures stripped output until `stopWhen` matches or timeout expires, then cleanly terminates the process.
    public func runInteractivePTY(
        executablePath: String,
        arguments: [String] = [],
        initialDelaySeconds: TimeInterval = 1.6,
        sendInput: String,
        timeoutSeconds: TimeInterval = 10,
        stopWhen: @Sendable (String) -> Bool
    ) -> CommandResult {
        var masterFD: Int32 = -1
        var slaveFD: Int32 = -1
        var winSize = winsize(ws_row: 40, ws_col: 120, ws_xpixel: 0, ws_ypixel: 0)

        guard openpty(&masterFD, &slaveFD, nil, nil, &winSize) == 0 else {
            return CommandResult(
                stdout: "",
                stderr: "Unable to allocate PTY",
                exitCode: -1,
                timedOut: false
            )
        }

        let flags = fcntl(masterFD, F_GETFL)
        _ = fcntl(masterFD, F_SETFL, flags | O_NONBLOCK)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        var env = enrichedEnvironment()
        env.removeValue(forKey: "NO_COLOR")
        process.environment = env

        let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: false)
        process.standardInput = slaveHandle
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle

        do {
            try process.run()
        } catch {
            close(masterFD)
            close(slaveFD)
            return CommandResult(
                stdout: "",
                stderr: "Failed to launch interactive CLI: \(error.localizedDescription)",
                exitCode: -1,
                timedOut: false
            )
        }

        // Parent closes slave end after spawn
        close(slaveFD)

        var rawData = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let startTime = Date()
        let deadline = startTime.addingTimeInterval(timeoutSeconds)
        var sentCommand = false
        var timedOut = false
        var matched = false

        while Date() < deadline {
            // Drain any readable bytes from PTY master
            var pfd = pollfd(fd: masterFD, events: Int16(POLLIN), revents: 0)
            let pollRes = poll(&pfd, 1, 100)
            if pollRes > 0 && (pfd.revents & Int16(POLLIN)) != 0 {
                while true {
                    let count = read(masterFD, &buffer, buffer.count)
                    if count > 0 {
                        rawData.append(buffer, count: count)
                    } else {
                        break
                    }
                }
            }

            let stripped = ANSIStripper.strip(String(data: rawData, encoding: .utf8) ?? "")

            if !sentCommand && Date().timeIntervalSince(startTime) >= initialDelaySeconds {
                if let payload = sendInput.data(using: .utf8) {
                    payload.withUnsafeBytes { ptr in
                        if let base = ptr.baseAddress {
                            _ = write(masterFD, base, payload.count)
                        }
                    }
                }
                sentCommand = true
            }

            if sentCommand && stopWhen(stripped) {
                matched = true
                // Allow a brief grace moment for the last lines of the table/card to flush
                Thread.sleep(forTimeInterval: 0.35)
                while true {
                    let count = read(masterFD, &buffer, buffer.count)
                    if count > 0 {
                        rawData.append(buffer, count: count)
                    } else {
                        break
                    }
                }
                break
            }

            if !process.isRunning {
                break
            }
        }

        if !matched && process.isRunning {
            timedOut = Date() >= deadline
        }

        // Politely send Ctrl+C then terminate if still running
        var ctrlC: UInt8 = 0x03
        _ = write(masterFD, &ctrlC, 1)
        if process.isRunning {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.2)
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        close(masterFD)

        let finalOutput = ANSIStripper.strip(String(data: rawData, encoding: .utf8) ?? "")
        return CommandResult(
            stdout: finalOutput,
            stderr: "",
            exitCode: process.terminationStatus,
            timedOut: timedOut
        )
    }

    private func discoveredNodeManagerBinDirs(home: String) -> [String] {
        let fm = FileManager.default
        var results: [String] = []

        let nvmVersionsDir = "\(home)/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmVersionsDir) {
            for v in versions.sorted().reversed() {
                let binDir = "\(nvmVersionsDir)/\(v)/bin"
                if fm.fileExists(atPath: binDir) {
                    results.append(binDir)
                }
            }
        }

        let fnmVersionsDir = "\(home)/.fnm/node-versions"
        if let versions = try? fm.contentsOfDirectory(atPath: fnmVersionsDir) {
            for v in versions.sorted().reversed() {
                let binDir = "\(fnmVersionsDir)/\(v)/installation/bin"
                if fm.fileExists(atPath: binDir) {
                    results.append(binDir)
                }
            }
        }

        return results
    }
}
