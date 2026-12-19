import Darwin
import Foundation

public struct CommandResult: Sendable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32
    public let timedOut: Bool
    /// Raw PTY bytes (decoded lossily) for interactive runs; empty for plain `run`.
    public var rawOutput: String = ""

    public var combinedOutput: String {
        if stderr.isEmpty { return stdout }
        if stdout.isEmpty { return stderr }
        return stdout + "\n" + stderr
    }
}

/// What an interactive PTY session should do next (see `CommandRunner.runInteractivePTY`).
public enum PTYAction: Sendable, Equatable {
    case wait
    case send(String)
    case finish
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

    /// Runs an interactive TUI CLI inside a pseudo-terminal (PTY).
    ///
    /// About every 100 ms `react` receives the screen as a person would see it (raw output replayed
    /// through `TerminalScreen`) plus the elapsed seconds, and decides what to type next or when to stop.
    /// When it returns `.finish` (or on timeout) the screen is captured, then the CLI is asked to quit
    /// with `gracefulExitInput` before being terminated, so it can shut down cleanly.
    public func runInteractivePTY(
        executablePath: String,
        arguments: [String] = [],
        workingDirectory: URL? = nil,
        rows: Int = 50,
        cols: Int = 120,
        timeoutSeconds: TimeInterval = 20,
        gracefulExitInput: [String] = ["\u{1B}", "\u{03}", "\u{03}"],
        react: (_ screen: String, _ elapsed: TimeInterval) -> PTYAction
    ) -> CommandResult {
        var masterFD: Int32 = -1
        var slaveFD: Int32 = -1
        var winSize = winsize(
            ws_row: UInt16(clamping: rows),
            ws_col: UInt16(clamping: cols),
            ws_xpixel: 0,
            ws_ypixel: 0
        )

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
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }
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
        var buffer = [UInt8](repeating: 0, count: 8192)
        let bufferSize = buffer.count

        func drain() {
            while true {
                let count = read(masterFD, &buffer, bufferSize)
                if count > 0 {
                    rawData.append(buffer, count: count)
                } else {
                    break
                }
            }
        }

        func sendText(_ text: String) {
            let bytes = Array(text.utf8)
            bytes.withUnsafeBufferPointer { pointer in
                if let base = pointer.baseAddress {
                    _ = Darwin.write(masterFD, base, pointer.count)
                }
            }
        }

        // Lossy decoding: a read can end in the middle of a multi-byte character (e.g. "█"),
        // and a failable UTF-8 decode would turn the whole capture into "".
        func currentScreen() -> String {
            TerminalScreen.render(String(decoding: rawData, as: UTF8.self), rows: rows, cols: cols)
        }

        let startTime = Date()
        let deadline = startTime.addingTimeInterval(timeoutSeconds)
        var finished = false

        while Date() < deadline {
            var pfd = pollfd(fd: masterFD, events: Int16(POLLIN), revents: 0)
            let pollRes = poll(&pfd, 1, 100)
            if pollRes > 0 {
                if (pfd.revents & Int16(POLLIN)) != 0 {
                    drain()
                } else if (pfd.revents & Int16(POLLHUP)) != 0 {
                    usleep(20_000)
                }
            }

            switch react(currentScreen(), Date().timeIntervalSince(startTime)) {
            case .wait:
                break
            case .send(let text):
                sendText(text)
            case .finish:
                finished = true
            }

            if finished || !process.isRunning {
                break
            }
        }

        let timedOut = !finished && process.isRunning && Date() >= deadline

        // Let the last frame flush, then capture the screen before the exit keys change it.
        Thread.sleep(forTimeInterval: 0.25)
        drain()
        let finalScreen = currentScreen()

        // Ask the CLI to quit on its own first. Killing Claude Code mid-render makes it disable its
        // fullscreen renderer on this machine ("didn't finish starting last time").
        if process.isRunning {
            for key in gracefulExitInput {
                sendText(key)
                Thread.sleep(forTimeInterval: 0.15)
                drain()
            }
            let exitDeadline = Date().addingTimeInterval(2.5)
            while process.isRunning && Date() < exitDeadline {
                drain()
                Thread.sleep(forTimeInterval: 0.05)
            }
        }
        if process.isRunning {
            process.terminate()
            Thread.sleep(forTimeInterval: 0.3)
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
        close(masterFD)

        return CommandResult(
            stdout: finalScreen,
            stderr: "",
            exitCode: process.terminationStatus,
            timedOut: timedOut,
            rawOutput: String(decoding: rawData, as: UTF8.self)
        )
    }

    /// Convenience wrapper: waits `initialDelaySeconds`, types `sendInput`, then stops once `stopWhen`
    /// matches the rendered screen (or on timeout).
    public func runInteractivePTY(
        executablePath: String,
        arguments: [String] = [],
        workingDirectory: URL? = nil,
        initialDelaySeconds: TimeInterval = 1.6,
        sendInput: String,
        timeoutSeconds: TimeInterval = 10,
        stopWhen: @Sendable (String) -> Bool
    ) -> CommandResult {
        var sent = false
        return runInteractivePTY(
            executablePath: executablePath,
            arguments: arguments,
            workingDirectory: workingDirectory,
            timeoutSeconds: timeoutSeconds
        ) { screen, elapsed in
            if !sent {
                guard elapsed >= initialDelaySeconds else { return .wait }
                sent = true
                return .send(sendInput)
            }
            return stopWhen(screen) ? .finish : .wait
        }
    }

    /// Runs a stdio JSON-RPC server command, sends newline-delimited JSON messages, and stops as soon
    /// as a response matching `responseID` is received on stdout (or on timeout).
    public func runJSONRPC(
        executablePath: String,
        arguments: [String],
        requests: [String],
        responseID: Int,
        workingDirectory: URL? = nil,
        timeoutSeconds: TimeInterval = 10
    ) -> CommandResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        process.environment = enrichedEnvironment()
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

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

        let inFD = stdinPipe.fileHandleForWriting.fileDescriptor
        let outFD = stdoutPipe.fileHandleForReading.fileDescriptor
        let errFD = stderrPipe.fileHandleForReading.fileDescriptor
        _ = fcntl(inFD, F_SETNOSIGPIPE, 1)
        _ = fcntl(outFD, F_SETFL, fcntl(outFD, F_GETFL) | O_NONBLOCK)
        _ = fcntl(errFD, F_SETFL, fcntl(errFD, F_GETFL) | O_NONBLOCK)

        // Write newline-delimited JSON-RPC messages sequentially (SIGPIPE-safe if CLI exits early)
        for req in requests {
            if let data = (req + "\n").data(using: .utf8) {
                _ = try? stdinPipe.fileHandleForWriting.write(contentsOf: data)
            }
        }

        var stdoutData = Data()
        var stderrData = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        let bufferSize = buffer.count
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        var matchedLine: String?

        func drain(_ fd: Int32, into data: inout Data) {
            while true {
                let count = read(fd, &buffer, bufferSize)
                if count > 0 {
                    data.append(buffer, count: count)
                } else {
                    break
                }
            }
        }

        func findMatchingResponseLine(in data: Data) -> String? {
            let text = String(decoding: data, as: UTF8.self)
            for rawLine in text.split(whereSeparator: \.isNewline) {
                let line = String(rawLine).trimmingCharacters(in: .whitespacesAndNewlines)
                guard line.hasPrefix("{"),
                      let lineData = line.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any] else {
                    continue
                }
                if let idNum = json["id"] as? Int, idNum == responseID {
                    return line
                }
                if let idStr = json["id"] as? String, idStr == String(responseID) {
                    return line
                }
            }
            return nil
        }

        while Date() < deadline {
            var pfds = [
                pollfd(fd: outFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: errFD, events: Int16(POLLIN), revents: 0)
            ]
            _ = poll(&pfds, 2, 100)
            drain(outFD, into: &stdoutData)
            drain(errFD, into: &stderrData)

            if let found = findMatchingResponseLine(in: stdoutData) {
                matchedLine = found
                break
            }
            if !process.isRunning {
                drain(outFD, into: &stdoutData)
                drain(errFD, into: &stderrData)
                matchedLine = findMatchingResponseLine(in: stdoutData)
                break
            }
        }

        let timedOut = matchedLine == nil && process.isRunning && Date() >= deadline

        try? stdinPipe.fileHandleForWriting.close()
        if process.isRunning {
            process.terminate()
            let exitDeadline = Date().addingTimeInterval(0.8)
            while process.isRunning && Date() < exitDeadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()

        let finalStdout = matchedLine ?? String(decoding: stdoutData, as: UTF8.self)
        let finalStderr = String(decoding: stderrData, as: UTF8.self)
        return CommandResult(
            stdout: finalStdout,
            stderr: finalStderr,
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
