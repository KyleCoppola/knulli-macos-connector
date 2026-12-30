import Darwin
import Foundation

/// Stops the adb or ssh process that a sync or transfer is waiting on.
/// The USB stay-awake shell is started outside this runner, so cancel does not drop that hold or the adb server.
public final class WorkCancel: @unchecked Sendable {
    public static let shared = WorkCancel()

    private let lock = NSLock()
    private var depth = 0
    private var bypass = 0
    private var cancelled = false
    private var processes: [Process] = []

    public func arm() {
        lock.lock()
        if depth == 0 { cancelled = false }
        depth += 1
        lock.unlock()
    }

    public func disarm() {
        lock.lock()
        depth = max(0, depth - 1)
        if depth == 0 {
            cancelled = false
            processes.removeAll()
        }
        lock.unlock()
    }

    public var shouldStop: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled && depth > 0
    }

    public func cancel() {
        lock.lock()
        cancelled = true
        let running = processes
        lock.unlock()
        for process in running where process.isRunning {
            process.terminate()
        }
    }

    public func matches(_ error: Error) -> Bool {
        if shouldStop { return true }
        if let connector = error as? ConnectorError, connector == .cancelled { return true }
        return false
    }

    /// Cleanup such as the "safe to turn off" toast must still run after Cancel.
    public func beginBypass() {
        lock.lock()
        bypass += 1
        lock.unlock()
    }

    public func endBypass() {
        lock.lock()
        bypass = max(0, bypass - 1)
        lock.unlock()
    }

    func isTracked(_ process: Process) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return processes.contains { $0 === process }
    }

    func track(_ process: Process) {
        lock.lock()
        let skip = bypass > 0 || depth == 0
        let stop = !skip && cancelled
        if !skip {
            processes.append(process)
        }
        lock.unlock()
        if stop, process.isRunning {
            process.terminate()
        }
    }

    func untrack(_ process: Process) {
        lock.lock()
        processes.removeAll { $0 === process }
        lock.unlock()
    }
}

public protocol ProcessRunning: Sendable {
    func run(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval?,
        onOutput: (@Sendable (String) -> Void)?,
        environment: [String: String]?
    ) async throws -> ProcessResult
}

extension ProcessRunning {
    public func run(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval?,
        onOutput: (@Sendable (String) -> Void)?
    ) async throws -> ProcessResult {
        try await run(
            executable: executable,
            arguments: arguments,
            timeout: timeout,
            onOutput: onOutput,
            environment: nil
        )
    }

    public func run(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval?
    ) async throws -> ProcessResult {
        try await run(executable: executable, arguments: arguments, timeout: timeout, onOutput: nil)
    }
}

private final class DataBox: @unchecked Sendable {
    var data = Data()
}

public struct FoundationProcessRunner: ProcessRunning {
    public init() {}

    public func run(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval?,
        onOutput: (@Sendable (String) -> Void)?,
        environment: [String: String]?
    ) async throws -> ProcessResult {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    let result = try Self.runSync(
                        executable: executable,
                        arguments: arguments,
                        timeout: timeout,
                        onOutput: onOutput,
                        environment: environment
                    )
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    static func runSync(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval?,
        onOutput: (@Sendable (String) -> Void)?,
        environment: [String: String]?
    ) throws -> ProcessResult {
        if onOutput != nil {
            return try runWithPty(
                executable: executable,
                arguments: arguments,
                timeout: timeout,
                onOutput: onOutput,
                environment: environment
            )
        }
        return try runWithPipes(
            executable: executable,
            arguments: arguments,
            timeout: timeout,
            environment: environment
        )
    }

    private static func runWithPipes(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval?,
        environment: [String: String]?
    ) throws -> ProcessResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.qualityOfService = .userInitiated
        Self.apply(environment, to: process)

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice

        try process.run()
        WorkCancel.shared.track(process)
        defer { WorkCancel.shared.untrack(process) }

        let outBox = DataBox()
        let errBox = DataBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = (try? stdout.fileHandleForReading.readToEnd()) ?? Data()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = (try? stderr.fileHandleForReading.readToEnd()) ?? Data()
            group.leave()
        }

        do {
            try wait(for: process, timeout: timeout)
        } catch {
            process.terminate()
            _ = group.wait(timeout: .now() + 1)
            throw error
        }
        guard group.wait(timeout: .now() + 2) == .success else { throw ConnectorError.timeout }
        guard let output = String(data: outBox.data, encoding: .utf8) else {
            throw ConnectorError.adbFailed("The device returned an unreadable file listing.")
        }

        return ProcessResult(
            exitCode: process.terminationStatus,
            stdout: output,
            stderr: String(data: errBox.data, encoding: .utf8) ?? ""
        )
    }

    private static func runWithPty(
        executable: URL,
        arguments: [String],
        timeout: TimeInterval?,
        onOutput: (@Sendable (String) -> Void)?,
        environment: [String: String]?
    ) throws -> ProcessResult {
        var masterFD: Int32 = 0
        var slaveFD: Int32 = 0
        var window = winsize(ws_row: 24, ws_col: 512, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&masterFD, &slaveFD, nil, nil, &window) == 0 else {
            return try runWithPipes(
                executable: executable,
                arguments: arguments,
                timeout: timeout,
                environment: environment
            )
        }

        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        process.qualityOfService = .userInitiated
        Self.apply(environment, to: process)

        let slaveHandle = FileHandle(fileDescriptor: slaveFD, closeOnDealloc: false)
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = slaveHandle
        process.standardError = slaveHandle

        let masterHandle = FileHandle(fileDescriptor: masterFD, closeOnDealloc: true)
        defer {
            try? masterHandle.close()
        }

        do { try process.run() } catch {
            close(slaveFD)
            throw error
        }
        WorkCancel.shared.track(process)
        defer { WorkCancel.shared.untrack(process) }
        close(slaveFD)

        var collected = Data()
        let started = Date()
        while process.isRunning {
            if WorkCancel.shared.shouldStop, WorkCancel.shared.isTracked(process) {
                process.terminate()
                process.waitUntilExit()
                throw ConnectorError.cancelled
            }
            if let timeout, Date().timeIntervalSince(started) > timeout {
                process.terminate()
                throw ConnectorError.timeout
            }
            let chunk = masterHandle.availableData
            if chunk.isEmpty {
                Thread.sleep(forTimeInterval: 0.05)
                continue
            }
            collected.append(chunk)
            if let text = String(data: chunk, encoding: .utf8) ?? String(data: chunk, encoding: .isoLatin1) {
                onOutput?(text)
            }
        }

        let remainder = masterHandle.availableData
        if !remainder.isEmpty {
            collected.append(remainder)
            if let text = String(data: remainder, encoding: .utf8) ?? String(data: remainder, encoding: .isoLatin1) {
                onOutput?(text)
            }
        }

        process.waitUntilExit()
        if WorkCancel.shared.shouldStop, WorkCancel.shared.isTracked(process) {
            throw ConnectorError.cancelled
        }
        let output = String(data: collected, encoding: .utf8)
            ?? String(data: collected, encoding: .isoLatin1)
            ?? ""
        return ProcessResult(exitCode: process.terminationStatus, stdout: output, stderr: "")
    }

    private static func apply(_ environment: [String: String]?, to process: Process) {
        guard let environment else { return }
        var merged = ProcessInfo.processInfo.environment
        for (key, value) in environment {
            merged[key] = value
        }
        process.environment = merged
    }

    private static func wait(for process: Process, timeout: TimeInterval?) throws {
        let deadline = timeout.map { Date().addingTimeInterval($0) }
        while process.isRunning {
            if WorkCancel.shared.shouldStop, WorkCancel.shared.isTracked(process) {
                process.terminate()
                process.waitUntilExit()
                throw ConnectorError.cancelled
            }
            if let deadline, Date() >= deadline {
                process.terminate()
                throw ConnectorError.timeout
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        if WorkCancel.shared.shouldStop, WorkCancel.shared.isTracked(process) {
            throw ConnectorError.cancelled
        }
    }
}

public struct MockProcessRunner: ProcessRunning {
    public typealias Handler = @Sendable (URL, [String]) throws -> ProcessResult
    private let handler: Handler

    public init(handler: @escaping Handler) {
        self.handler = handler
    }

    public func run(
        executable: URL,
        arguments: [String],
        timeout _: TimeInterval?,
        onOutput: (@Sendable (String) -> Void)?,
        environment _: [String: String]?
    ) async throws -> ProcessResult {
        let result = try handler(executable, arguments)
        if let onOutput {
            let combined = result.combinedOutput
            if !combined.isEmpty {
                onOutput(combined)
            }
        }
        return result
    }
}
