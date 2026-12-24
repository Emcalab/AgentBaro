import Darwin
import Foundation

public struct CommandResult: Sendable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32
    public let timedOut: Bool
    /// True when the child exited because of an uncaught signal rather than normal `exit(code)`.
    public var terminatedBySignal: Bool = false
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

public final class CommandRunner: @unchecked Sendable {
    public static let shared = CommandRunner()

    /// Maximum bytes captured per stream so a runaway CLI can never exhaust memory.
    public static let maxCaptureBytes = 4 * 1024 * 1024

    private let lock = NSLock()
    private var activeProcesses: [Int32: Process] = [:]
    private var shuttingDown = false
    private var binaryPathCache: [String: (path: String?, checkedAt: Date)] = [:]
    private let negativeCacheTTL: TimeInterval = 300

    public init() {
        // Guard against unexpected SIGPIPE across all pipe/PTY writes.
        signal(SIGPIPE, SIG_IGN)
    }

    /// Clears cached binary lookup results (call on manual refresh or after a launch failure).
    public func clearBinaryCache() {
        lock.withLock { binaryPathCache.removeAll() }
    }

    /// Terminates every currently tracked child process and blocks new child launches during shutdown.
    public func terminateAllActiveProcesses() {
        let procs: [Process] = lock.withLock {
            shuttingDown = true
            return Array(activeProcesses.values)
        }
        for proc in procs {
            terminateProcessSafely(proc, graceSeconds: 0.25)
        }
    }

    private func isShuttingDown() -> Bool {
        lock.withLock { shuttingDown }
    }

    /// Builds a generous PATH suitable for macOS GUI apps that don't inherit interactive shell profiles.
    public func enrichedEnvironment(
        extra: [String: String] = [:],
        prependDir: String? = nil,
        stripKeys: Set<String> = []
    ) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        for key in stripKeys {
            env.removeValue(forKey: key)
        }
        let home = NSHomeDirectory()

        var searchDirs: [String] = []
        if let prependDir, !prependDir.isEmpty {
            searchDirs.append(prependDir)
        }

        // Include newest nvm / fnm / mise / asdf / nodenv / pnpm directories
        searchDirs.append(contentsOf: discoveredNodeManagerBinDirs(home: home))

        searchDirs.append(contentsOf: [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            "\(home)/.local/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.bun/bin",
            "\(home)/.volta/bin",
            "\(home)/.claude/local",
            "\(home)/.local/share/mise/shims",
            "\(home)/.asdf/shims",
            "\(home)/.nodenv/shims",
            "\(home)/Library/pnpm",
            "/usr/bin",
            "/bin",
            "/usr/sbin",
            "/sbin"
        ])

        if let existing = env["PATH"], !existing.isEmpty {
            searchDirs.append(contentsOf: existing.split(separator: ":").map(String.init))
        }

        var seen = Set<String>()
        let uniqueDirs = searchDirs.filter { !$0.isEmpty && seen.insert($0).inserted }
        env["PATH"] = uniqueDirs.joined(separator: ":")
        env["TERM"] = "xterm-256color"
        env["LANG"] = "en_US.UTF-8"
        env["LC_ALL"] = "en_US.UTF-8"
        env["NO_COLOR"] = "1"

        for (key, value) in extra {
            env[key] = value
        }
        return env
    }

    /// Locates a CLI binary across standard macOS paths, node version managers, and login zsh fallback.
    public func findBinary(named binaryName: String, allowCache: Bool = true) -> String? {
        // Strict validation prevents path traversal or shell metacharacters on this public API.
        guard !binaryName.isEmpty,
              binaryName.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" || $0 == ".") }) else {
            return nil
        }

        let fm = FileManager.default
        if allowCache {
            let cached: (found: Bool, path: String?) = lock.withLock {
                guard let entry = binaryPathCache[binaryName] else { return (false, nil) }
                if let p = entry.path {
                    return fm.isExecutableFile(atPath: p) ? (true, p) : (false, nil)
                }
                if Date().timeIntervalSince(entry.checkedAt) < negativeCacheTTL {
                    return (true, nil)
                }
                return (false, nil)
            }
            if cached.found {
                return cached.path
            }
        }

        let env = enrichedEnvironment()
        if let pathEnv = env["PATH"] {
            for dir in pathEnv.split(separator: ":") {
                let candidate = "\(dir)/\(binaryName)"
                if isRegularExecutable(atPath: candidate) {
                    lock.withLock { binaryPathCache[binaryName] = (candidate, Date()) }
                    return candidate
                }
            }
        }

        // Safe positional-arg lookup via login shell (no string interpolation of binaryName).
        let result = run(
            executablePath: "/bin/zsh",
            arguments: ["-lc", "whence -p -- \"$1\" 2>/dev/null", "agentbaro", binaryName],
            timeoutSeconds: 4
        )
        if !result.timedOut && result.exitCode == 0 {
            let resolved = result.stdout
                .split(whereSeparator: \.isNewline)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .last ?? ""
            if resolved.hasPrefix("/") && isRegularExecutable(atPath: resolved) {
                lock.withLock { binaryPathCache[binaryName] = (resolved, Date()) }
                return resolved
            }
        }

        lock.withLock { binaryPathCache[binaryName] = (nil, Date()) }
        return nil
    }

    /// Runs a non-interactive CLI command with monotonic timeout protection, bounded capture,
    /// non-blocking poll draining (zero thread/FD leaks or Box races), and lossy UTF-8 decoding.
    public func run(
        executablePath: String,
        arguments: [String],
        environment: [String: String]? = nil,
        timeoutSeconds: TimeInterval = 12
    ) -> CommandResult {
        guard !isShuttingDown() else {
            return CommandResult(stdout: "", stderr: "Application is shutting down", exitCode: -1, timedOut: false)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        let binDir = URL(fileURLWithPath: executablePath).deletingLastPathComponent().path
        process.environment = environment ?? enrichedEnvironment(prependDir: binDir)

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe
        process.standardInput = FileHandle.nullDevice

        let outRead = stdoutPipe.fileHandleForReading
        let errRead = stderrPipe.fileHandleForReading
        let outWrite = stdoutPipe.fileHandleForWriting
        let errWrite = stderrPipe.fileHandleForWriting

        defer {
            try? outRead.close()
            try? errRead.close()
            try? outWrite.close()
            try? errWrite.close()
        }

        let exitSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            exitSemaphore.signal()
        }

        do {
            try process.run()
        } catch {
            clearBinaryCache()
            return CommandResult(
                stdout: "",
                stderr: "Failed to launch \(ParserHelpers.abbreviateHomePath(executablePath)): \(error.localizedDescription)",
                exitCode: -1,
                timedOut: false
            )
        }

        // Parent must close write ends immediately so EOF arrives cleanly when the child exits.
        try? outWrite.close()
        try? errWrite.close()

        let pid = process.processIdentifier
        registerActiveProcess(process, pid: pid)
        defer { unregisterActiveProcess(pid: pid) }

        var outFD = outRead.fileDescriptor
        var errFD = errRead.fileDescriptor
        if !configureNonBlocking(outFD) || !configureNonBlocking(errFD) {
            terminateProcessSafely(process, graceSeconds: 0.2)
            return CommandResult(stdout: "", stderr: "Failed to configure non-blocking pipes", exitCode: -1, timedOut: false)
        }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(max(0.1, timeoutSeconds)))
        var stdoutData = Data()
        var stderrData = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        var timedOut = false
        var outputOverflowed = false

        while outFD >= 0 || errFD >= 0 {
            let now = clock.now
            if now >= deadline {
                timedOut = true
                break
            }
            let remainingMs = remainingMilliseconds(from: now, to: deadline, capMs: 100)
            var pfds = [
                pollfd(fd: outFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: errFD, events: Int16(POLLIN), revents: 0)
            ]
            let res = poll(&pfds, 2, remainingMs)
            if res < 0 && errno == EINTR { continue }

            if outFD >= 0 {
                let status = drainNonBlocking(fd: outFD, buffer: &buffer, into: &stdoutData, limit: Self.maxCaptureBytes)
                if status == .overflow {
                    outputOverflowed = true
                    break
                }
                if status == .eof || status == .error || (pfds[0].revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                    if status == .ok {
                        if drainNonBlocking(fd: outFD, buffer: &buffer, into: &stdoutData, limit: Self.maxCaptureBytes) == .overflow {
                            outputOverflowed = true
                            break
                        }
                    }
                    outFD = -1
                }
            }
            if errFD >= 0 {
                let status = drainNonBlocking(fd: errFD, buffer: &buffer, into: &stderrData, limit: Self.maxCaptureBytes)
                if status == .overflow {
                    outputOverflowed = true
                    break
                }
                if status == .eof || status == .error || (pfds[1].revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                    if status == .ok {
                        if drainNonBlocking(fd: errFD, buffer: &buffer, into: &stderrData, limit: Self.maxCaptureBytes) == .overflow {
                            outputOverflowed = true
                            break
                        }
                    }
                    errFD = -1
                }
            }

            // If process has already exited and no more bytes are ready after draining, allow a short grace drain then exit
            if !process.isRunning && (outFD >= 0 || errFD >= 0) {
                let postExitDeadline = clock.now.advanced(by: .milliseconds(150))
                while (outFD >= 0 || errFD >= 0) && clock.now < postExitDeadline {
                    if outFD >= 0 {
                        let s = drainNonBlocking(fd: outFD, buffer: &buffer, into: &stdoutData, limit: Self.maxCaptureBytes)
                        if s != .ok { outFD = -1 }
                    }
                    if errFD >= 0 {
                        let s = drainNonBlocking(fd: errFD, buffer: &buffer, into: &stderrData, limit: Self.maxCaptureBytes)
                        if s != .ok { errFD = -1 }
                    }
                    if outFD >= 0 || errFD >= 0 {
                        usleep(10_000)
                    }
                }
                break
            }
        }

        var exitSignaled = false
        if timedOut || outputOverflowed || process.isRunning {
            let remainingForExit = timedOut || outputOverflowed ? 0.0 : remainingSeconds(from: clock.now, to: deadline)
            if remainingForExit > 0 {
                if exitSemaphore.wait(timeout: .now() + remainingForExit) == .success {
                    exitSignaled = true
                } else {
                    timedOut = true
                }
            }
            if process.isRunning {
                terminateProcessSafely(process, graceSeconds: 0.25)
            }
        }
        if !exitSignaled {
            _ = exitSemaphore.wait(timeout: .now() + 1.0)
        }

        return CommandResult(
            stdout: String(decoding: stdoutData, as: UTF8.self),
            stderr: String(decoding: stderrData, as: UTF8.self),
            exitCode: process.isRunning ? -1 : process.terminationStatus,
            timedOut: timedOut || outputOverflowed,
            terminatedBySignal: !process.isRunning && process.terminationReason == .uncaughtSignal
        )
    }

    /// Runs an interactive TUI CLI inside a pseudo-terminal (PTY) with incremental VT100 rendering,
    /// SIGPIPE protection, partial-write retry, bounded capture, and monotonic deadlines.
    ///
    /// `react` receives the currently visible viewport (`visibleText`) and elapsed seconds.
    public func runInteractivePTY(
        executablePath: String,
        arguments: [String] = [],
        workingDirectory: URL? = nil,
        extraEnvironment: [String: String] = [:],
        stripEnvironmentKeys: Set<String> = [],
        rows: Int = 50,
        cols: Int = 120,
        timeoutSeconds: TimeInterval = 20,
        gracefulExitInput: [String] = ["\u{1B}", "\u{03}", "\u{03}"],
        react: (_ visibleScreen: String, _ elapsed: TimeInterval) -> PTYAction
    ) -> CommandResult {
        var masterFD: Int32 = -1
        var slaveFD: Int32 = -1
        var winSize = winsize(
            ws_row: UInt16(clamping: rows),
            ws_col: UInt16(clamping: cols),
            ws_xpixel: 0,
            ws_ypixel: 0
        )

        guard !isShuttingDown() else {
            return CommandResult(stdout: "", stderr: "Application is shutting down", exitCode: -1, timedOut: false)
        }

        guard openpty(&masterFD, &slaveFD, nil, nil, &winSize) == 0 else {
            return CommandResult(stdout: "", stderr: "Unable to allocate PTY", exitCode: -1, timedOut: false)
        }

        // Prevent child/sibling processes from inheriting masterFD or extra raw slaveFD across exec.
        if fcntl(masterFD, F_SETFD, FD_CLOEXEC) != 0
            || fcntl(slaveFD, F_SETFD, FD_CLOEXEC) != 0
            || !configureNonBlocking(masterFD)
            || fcntl(masterFD, F_SETNOSIGPIPE, 1) != 0 {
            close(masterFD)
            close(slaveFD)
            return CommandResult(stdout: "", stderr: "Unable to configure PTY descriptor", exitCode: -1, timedOut: false)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }
        let binDir = URL(fileURLWithPath: executablePath).deletingLastPathComponent().path
        var env = enrichedEnvironment(extra: extraEnvironment, prependDir: binDir, stripKeys: stripEnvironmentKeys)
        env.removeValue(forKey: "NO_COLOR")
        process.environment = env

        let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: false)
        process.standardInput = slaveHandle
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle

        let exitSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            exitSemaphore.signal()
        }

        do {
            try process.run()
        } catch {
            close(masterFD)
            close(slaveFD)
            clearBinaryCache()
            return CommandResult(
                stdout: "",
                stderr: "Failed to launch interactive CLI: \(error.localizedDescription)",
                exitCode: -1,
                timedOut: false
            )
        }

        close(slaveFD)
        defer { close(masterFD) }

        let pid = process.processIdentifier
        registerActiveProcess(process, pid: pid)
        defer { unregisterActiveProcess(pid: pid) }

        var rawData = Data()
        var utf8Carry = Data()
        var terminal = TerminalScreen(rows: rows, cols: cols)
        var buffer = [UInt8](repeating: 0, count: 8192)
        var masterClosed = false
        var outputOverflowed = false

        func feedDecodedChunk(_ chunk: Data) {
            guard !chunk.isEmpty else { return }
            var combined = utf8Carry
            combined.append(chunk)
            utf8Carry.removeAll(keepingCapacity: true)

            // Hold back up to 3 trailing bytes if they form an incomplete multi-byte UTF-8 character.
            let incompleteCount = trailingIncompleteUTF8ByteCount(in: combined)
            let validCount = combined.count - incompleteCount
            if validCount > 0 {
                let text = String(decoding: combined.prefix(validCount), as: UTF8.self)
                terminal.feed(text)
            }
            if incompleteCount > 0 {
                utf8Carry = Data(combined.suffix(incompleteCount))
            }
        }

        func drainMaster() -> Bool {
            guard !masterClosed else { return false }
            var readAny = false
            for _ in 0..<32 {
                let count = read(masterFD, &buffer, buffer.count)
                if count > 0 {
                    readAny = true
                    let chunk = Data(bytes: buffer, count: count)
                    if rawData.count + count <= Self.maxCaptureBytes {
                        rawData.append(chunk)
                    } else {
                        outputOverflowed = true
                        return true
                    }
                    feedDecodedChunk(chunk)
                } else if count == 0 {
                    masterClosed = true
                    break
                } else {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK { break }
                    masterClosed = true
                    break
                }
            }
            return readAny
        }

        func sendText(_ text: String, deadline: ContinuousClock.Instant) {
            guard !masterClosed else { return }
            let bytes = Array(text.utf8)
            var offset = 0
            while offset < bytes.count {
                if ContinuousClock().now >= deadline { break }
                let written = bytes.withUnsafeBufferPointer { ptr -> Int in
                    guard let base = ptr.baseAddress else { return -1 }
                    return Darwin.write(masterFD, base.advanced(by: offset), bytes.count - offset)
                }
                if written > 0 {
                    offset += written
                } else if written < 0 {
                    if errno == EINTR { continue }
                    if errno == EAGAIN || errno == EWOULDBLOCK {
                        var pfd = pollfd(fd: masterFD, events: Int16(POLLOUT), revents: 0)
                        _ = poll(&pfd, 1, 50)
                        continue
                    }
                    break
                } else {
                    break
                }
            }
        }

        let clock = ContinuousClock()
        let startInstant = clock.now
        let deadline = startInstant.advanced(by: .seconds(max(0.2, timeoutSeconds)))
        var lastReactInstant = startInstant.advanced(by: .milliseconds(-200))
        var finished = false
        var lastVisibleScreen = ""

        while clock.now < deadline {
            if !masterClosed {
                let remMs = remainingMilliseconds(from: clock.now, to: deadline, capMs: 80)
                var pfd = pollfd(fd: masterFD, events: Int16(POLLIN), revents: 0)
                let pollRes = poll(&pfd, 1, remMs)
                if pollRes < 0 && errno == EINTR { continue }
                if pollRes > 0 {
                    if (pfd.revents & Int16(POLLIN)) != 0 {
                        _ = drainMaster()
                    }
                    if (pfd.revents & Int16(POLLERR | POLLNVAL)) != 0 {
                        masterClosed = true
                    } else if (pfd.revents & Int16(POLLHUP)) != 0 {
                        _ = drainMaster()
                        masterClosed = true
                    }
                }
            }

            if outputOverflowed { break }

            let now = clock.now
            let elapsedSinceLastReact = startInstant.duration(to: now) - startInstant.duration(to: lastReactInstant)
            let shouldReact = masterClosed || !process.isRunning || elapsedSinceLastReact >= .milliseconds(80)

            if shouldReact {
                lastReactInstant = now
                let visible = terminal.visibleText
                lastVisibleScreen = visible
                let elapsed = durationToSeconds(startInstant.duration(to: now))

                switch react(visible, elapsed) {
                case .wait:
                    break
                case .send(let text):
                    sendText(text, deadline: deadline)
                case .finish:
                    finished = true
                }
            }

            if finished || masterClosed || !process.isRunning {
                break
            }
        }

        let timedOut = (!finished && (clock.now >= deadline || outputOverflowed))

        // Drain remaining PTY bytes FIRST, then flush any trailing UTF-8 carry bytes so split chars stay intact.
        if !finished {
            _ = drainMaster()
        }
        if !utf8Carry.isEmpty {
            terminal.feed(String(decoding: utf8Carry, as: UTF8.self))
            utf8Carry.removeAll()
        }
        if !finished {
            lastVisibleScreen = terminal.visibleText
        }
        let finalScreen = lastVisibleScreen.isEmpty ? terminal.visibleText : lastVisibleScreen

        // Ask the CLI to quit gracefully before signaling.
        if process.isRunning && !masterClosed {
            let exitDeadline = clock.now.advanced(by: .seconds(2.5))
            for key in gracefulExitInput {
                if !process.isRunning { break }
                sendText(key, deadline: exitDeadline)
                usleep(120_000)
                _ = drainMaster()
            }
            while process.isRunning && clock.now < exitDeadline {
                _ = drainMaster()
                usleep(40_000)
            }
        }
        if process.isRunning {
            terminateProcessSafely(process, graceSeconds: 0.3)
        }
        _ = exitSemaphore.wait(timeout: .now() + 1.0)

        return CommandResult(
            stdout: finalScreen,
            stderr: "",
            exitCode: process.isRunning ? -1 : process.terminationStatus,
            timedOut: timedOut,
            terminatedBySignal: !process.isRunning && process.terminationReason == .uncaughtSignal,
            rawOutput: String(decoding: rawData, as: UTF8.self)
        )
    }

    /// Convenience wrapper for simple PTY flows.
    public func runInteractivePTY(
        executablePath: String,
        arguments: [String] = [],
        workingDirectory: URL? = nil,
        initialDelaySeconds: TimeInterval = 1.6,
        sendInput: String,
        timeoutSeconds: TimeInterval = 10,
        stopWhen: (String) -> Bool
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

    /// A staged JSON-RPC step: send `messages` (newline-delimited JSON), then wait for a response
    /// matching `expectResponseID` (where `method == nil` and `result` or `error` is present).
    public struct JSONRPCStep: Sendable {
        public let messages: [String]
        public let expectResponseID: Int

        public init(messages: [String], expectResponseID: Int) {
            self.messages = messages
            self.expectResponseID = expectResponseID
        }
    }

    /// Executes a staged stdio JSON-RPC conversation (e.g. `initialize` → wait for `id:1` → `initialized` + request → wait for `id:2`).
    /// Uses non-blocking stdin/stdout/stderr with `POLLOUT`/`POLLIN`, monotonic deadlines, incremental line scanning,
    /// and fail-fast handling if any step receives a JSON-RPC `error`.
    public func runJSONRPCStaged(
        executablePath: String,
        arguments: [String],
        steps: [JSONRPCStep],
        workingDirectory: URL? = nil,
        timeoutSeconds: TimeInterval = 10
    ) -> CommandResult {
        guard !steps.isEmpty else {
            return CommandResult(stdout: "", stderr: "No JSON-RPC steps provided", exitCode: -1, timedOut: false)
        }

        guard !isShuttingDown() else {
            return CommandResult(stdout: "", stderr: "Application is shutting down", exitCode: -1, timedOut: false)
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        let binDir = URL(fileURLWithPath: executablePath).deletingLastPathComponent().path
        process.environment = enrichedEnvironment(prependDir: binDir)
        if let workingDirectory {
            process.currentDirectoryURL = workingDirectory
        }

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        let inWrite = stdinPipe.fileHandleForWriting
        let inRead = stdinPipe.fileHandleForReading
        let outRead = stdoutPipe.fileHandleForReading
        let outWrite = stdoutPipe.fileHandleForWriting
        let errRead = stderrPipe.fileHandleForReading
        let errWrite = stderrPipe.fileHandleForWriting

        defer {
            try? inWrite.close()
            try? inRead.close()
            try? outRead.close()
            try? outWrite.close()
            try? errRead.close()
            try? errWrite.close()
        }

        let exitSemaphore = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            exitSemaphore.signal()
        }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(max(0.2, timeoutSeconds)))

        do {
            try process.run()
        } catch {
            clearBinaryCache()
            return CommandResult(
                stdout: "",
                stderr: "Failed to launch \(ParserHelpers.abbreviateHomePath(executablePath)): \(error.localizedDescription)",
                exitCode: -1,
                timedOut: false
            )
        }

        // Close child-side descriptors in parent immediately
        try? inRead.close()
        try? outWrite.close()
        try? errWrite.close()

        let pid = process.processIdentifier
        registerActiveProcess(process, pid: pid)
        defer { unregisterActiveProcess(pid: pid) }

        var inFD = inWrite.fileDescriptor
        var outFD = outRead.fileDescriptor
        var errFD = errRead.fileDescriptor

        guard configureNonBlocking(inFD),
              fcntl(inFD, F_SETNOSIGPIPE, 1) == 0,
              configureNonBlocking(outFD),
              configureNonBlocking(errFD) else {
            terminateProcessSafely(process, graceSeconds: 0.2)
            return CommandResult(stdout: "", stderr: "Failed to configure JSON-RPC pipes", exitCode: -1, timedOut: false)
        }

        var stepIndex = 0
        var pendingWrite = Data()
        var pendingWriteOffset = 0

        func enqueueStep(_ index: Int) {
            pendingWrite.removeAll(keepingCapacity: true)
            pendingWriteOffset = 0
            for msg in steps[index].messages {
                if let data = (msg + "\n").data(using: .utf8) {
                    pendingWrite.append(data)
                }
            }
        }

        enqueueStep(0)

        var stdoutData = Data()
        var stdoutScanOffset = 0
        var stderrData = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        var finalMatchedLine: String?
        var protocolFailed = false
        var outputOverflowed = false

        func inspectNewStdoutLines() {
            while let nlIndex = stdoutData[stdoutScanOffset...].firstIndex(of: 0x0A) {
                let lineData = stdoutData[stdoutScanOffset..<nlIndex]
                stdoutScanOffset = nlIndex + 1
                let line = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                guard line.hasPrefix("{"),
                      let parsedData = line.data(using: .utf8),
                      let json = try? JSONSerialization.jsonObject(with: parsedData) as? [String: Any] else {
                    continue
                }
                // Strictly match JSON-RPC responses: no non-null "method", non-null "result" or "error", exact int id.
                let hasMethod = hasNonNullValue(json["method"])
                let hasResult = hasNonNullValue(json["result"])
                let hasError = hasNonNullValue(json["error"])
                guard !hasMethod,
                      hasResult || hasError,
                      let respID = ParserHelpers.intValue(json["id"]),
                      respID == steps[stepIndex].expectResponseID else {
                    continue
                }
                if hasError {
                    finalMatchedLine = line
                    protocolFailed = true
                    return
                }
                if stepIndex + 1 < steps.count {
                    stepIndex += 1
                    enqueueStep(stepIndex)
                } else {
                    finalMatchedLine = line
                    return
                }
            }
        }

        while clock.now < deadline && finalMatchedLine == nil && !protocolFailed && !outputOverflowed {
            let needWrite = (inFD >= 0 && pendingWriteOffset < pendingWrite.count)
            if outFD < 0 && errFD < 0 && !needWrite {
                break
            }

            let remMs = remainingMilliseconds(from: clock.now, to: deadline, capMs: 100)
            var pfds = [
                pollfd(fd: outFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: errFD, events: Int16(POLLIN), revents: 0),
                pollfd(fd: needWrite ? inFD : -1, events: Int16(POLLOUT), revents: 0)
            ]

            let res = poll(&pfds, 3, remMs)
            if res < 0 && errno == EINTR { continue }

            // Flush pending non-blocking stdin writes
            if needWrite && (pfds[2].revents & Int16(POLLOUT | POLLERR | POLLHUP)) != 0 {
                let written = pendingWrite.withUnsafeBytes { raw -> Int in
                    guard let base = raw.baseAddress else { return -1 }
                    return Darwin.write(inFD, base.advanced(by: pendingWriteOffset), pendingWrite.count - pendingWriteOffset)
                }
                if written > 0 {
                    pendingWriteOffset += written
                } else if written < 0 && errno != EINTR && errno != EAGAIN && errno != EWOULDBLOCK {
                    inFD = -1
                }
            }

            if outFD >= 0 {
                let status = drainNonBlocking(fd: outFD, buffer: &buffer, into: &stdoutData, limit: Self.maxCaptureBytes)
                inspectNewStdoutLines()
                if status == .overflow {
                    outputOverflowed = true
                    break
                }
                if status == .eof || status == .error || (pfds[0].revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                    outFD = -1
                }
            }

            if errFD >= 0 {
                let status = drainNonBlocking(fd: errFD, buffer: &buffer, into: &stderrData, limit: Self.maxCaptureBytes)
                if status == .overflow {
                    outputOverflowed = true
                    break
                }
                if status == .eof || status == .error || (pfds[1].revents & Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 {
                    errFD = -1
                }
            }

            if !process.isRunning && outFD < 0 && errFD < 0 {
                break
            }
        }

        // Also check a trailing line without newline if the child exited cleanly
        if finalMatchedLine == nil && stdoutScanOffset < stdoutData.count {
            stdoutData.append(0x0A)
            inspectNewStdoutLines()
        }

        let timedOut = (finalMatchedLine == nil && !protocolFailed && (clock.now >= deadline || outputOverflowed))

        try? inWrite.close()
        if process.isRunning {
            terminateProcessSafely(process, graceSeconds: 0.4)
        }
        _ = exitSemaphore.wait(timeout: .now() + 1.0)

        let finalStdout = finalMatchedLine ?? String(decoding: stdoutData, as: UTF8.self)
        let finalStderr = String(decoding: stderrData, as: UTF8.self)
        return CommandResult(
            stdout: finalStdout,
            stderr: finalStderr,
            exitCode: process.isRunning ? -1 : process.terminationStatus,
            timedOut: timedOut,
            terminatedBySignal: !process.isRunning && process.terminationReason == .uncaughtSignal
        )
    }

    /// Backwards-compatible wrapper that sends all requests in a single stage.
    public func runJSONRPC(
        executablePath: String,
        arguments: [String],
        requests: [String],
        responseID: Int,
        workingDirectory: URL? = nil,
        timeoutSeconds: TimeInterval = 10
    ) -> CommandResult {
        runJSONRPCStaged(
            executablePath: executablePath,
            arguments: arguments,
            steps: [JSONRPCStep(messages: requests, expectResponseID: responseID)],
            workingDirectory: workingDirectory,
            timeoutSeconds: timeoutSeconds
        )
    }

    // MARK: - Helpers

    private enum DrainStatus {
        case ok
        case eof
        case error
        case overflow
    }

    private func drainNonBlocking(fd: Int32, buffer: inout [UInt8], into data: inout Data, limit: Int) -> DrainStatus {
        for _ in 0..<32 {
            let count = read(fd, &buffer, buffer.count)
            if count > 0 {
                if data.count + count > limit {
                    return .overflow
                }
                data.append(buffer, count: count)
            } else if count == 0 {
                return .eof
            } else {
                if errno == EINTR { continue }
                if errno == EAGAIN || errno == EWOULDBLOCK { return .ok }
                return .error
            }
        }
        return .ok
    }

    private func configureNonBlocking(_ fd: Int32) -> Bool {
        let flags = fcntl(fd, F_GETFL)
        guard flags >= 0 else { return false }
        return fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0
    }

    private func hasNonNullValue(_ value: Any?) -> Bool {
        guard let value else { return false }
        return !(value is NSNull)
    }

    private func registerActiveProcess(_ process: Process, pid: Int32) {
        guard pid > 0 else { return }
        let killImmediately: Bool = lock.withLock {
            if shuttingDown { return true }
            activeProcesses[pid] = process
            return false
        }
        if killImmediately {
            terminateProcessSafely(process, graceSeconds: 0.1)
        }
    }

    private func unregisterActiveProcess(pid: Int32) {
        guard pid > 0 else { return }
        _ = lock.withLock { activeProcesses.removeValue(forKey: pid) }
    }

    private func terminateProcessSafely(_ process: Process, graceSeconds: TimeInterval) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        let pgid = getpgid(pid)
        let ownsGroup = (pgid == pid && pid > 0)

        if ownsGroup {
            _ = kill(-pid, SIGTERM)
        } else {
            process.terminate()
        }

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(graceSeconds))
        while process.isRunning && clock.now < deadline {
            usleep(25_000)
        }
        if process.isRunning {
            if ownsGroup {
                _ = kill(-pid, SIGKILL)
            } else {
                _ = kill(pid, SIGKILL)
            }
        }
    }

    private func remainingMilliseconds(from now: ContinuousClock.Instant, to deadline: ContinuousClock.Instant, capMs: Int32) -> Int32 {
        let secs = durationToSeconds(now.duration(to: deadline))
        if secs <= 0 { return 0 }
        let ms = Int32(min(Double(capMs), ceil(secs * 1000.0)))
        return max(1, ms)
    }

    private func remainingSeconds(from now: ContinuousClock.Instant, to deadline: ContinuousClock.Instant) -> TimeInterval {
        max(0, durationToSeconds(now.duration(to: deadline)))
    }

    private func durationToSeconds(_ duration: Duration) -> TimeInterval {
        let c = duration.components
        return Double(c.seconds) + Double(c.attoseconds) / 1e18
    }

    private func trailingIncompleteUTF8ByteCount(in data: Data) -> Int {
        guard !data.isEmpty else { return 0 }
        let checkCount = min(3, data.count)
        for back in 1...checkCount {
            let b = data[data.count - back]
            if (b & 0x80) == 0 {
                // ASCII byte — nothing incomplete after it
                return 0
            }
            if (b & 0xC0) == 0xC0 {
                // Leading byte of a multi-byte UTF-8 sequence
                let expectedLength: Int
                if (b & 0xE0) == 0xC0 { expectedLength = 2 }
                else if (b & 0xF0) == 0xE0 { expectedLength = 3 }
                else if (b & 0xF8) == 0xF0 { expectedLength = 4 }
                else { return 0 }
                return back < expectedLength ? back : 0
            }
        }
        return 0
    }

    private func isRegularExecutable(atPath path: String) -> Bool {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
            return false
        }
        return fm.isExecutableFile(atPath: path)
    }

    private func discoveredNodeManagerBinDirs(home: String) -> [String] {
        let fm = FileManager.default
        var results: [String] = []

        let nvmVersionsDir = "\(home)/.nvm/versions/node"
        if let versions = try? fm.contentsOfDirectory(atPath: nvmVersionsDir) {
            let sorted = versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            for v in sorted {
                let binDir = "\(nvmVersionsDir)/\(v)/bin"
                if fm.fileExists(atPath: binDir) {
                    results.append(binDir)
                }
            }
        }

        for fnmVersionsDir in [
            "\(home)/Library/Application Support/fnm/node-versions",
            "\(home)/.fnm/node-versions"
        ] {
            if let versions = try? fm.contentsOfDirectory(atPath: fnmVersionsDir) {
                let sorted = versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
                for v in sorted {
                    let binDir = "\(fnmVersionsDir)/\(v)/installation/bin"
                    if fm.fileExists(atPath: binDir) {
                        results.append(binDir)
                    }
                }
            }
        }

        return results
    }
}
