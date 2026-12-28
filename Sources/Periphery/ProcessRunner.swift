import Foundation

/// Runs a command-line tool off the main thread and returns its stdout.
enum ProcessRunner {
    enum Failure: LocalizedError {
        case failed(String)
        case timedOut
        var errorDescription: String? {
            switch self {
            case .failed(let msg): msg.isEmpty ? "command failed" : msg
            case .timedOut: "command timed out"
            }
        }
    }

    /// `environment` is merged over the inherited environment.
    static func run(_ path: String, _ args: [String], environment: [String: String] = [:],
                    timeout: TimeInterval = 10) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            if !environment.isEmpty {
                process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
            }
            let stdout = Pipe(), stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            process.standardInput = FileHandle.nullDevice
            let once = ResumeOnce(continuation)

            // Drain both pipes while the process runs. Reading only after exit deadlocks once
            // output exceeds the pipe buffer (~64 KB): the child blocks on write, we block on exit.
            let outBuffer = LockedData(), errBuffer = LockedData()
            stdout.fileHandleForReading.readabilityHandler = { outBuffer.append($0.availableData) }
            stderr.fileHandleForReading.readabilityHandler = { errBuffer.append($0.availableData) }

            process.terminationHandler = { p in
                stdout.fileHandleForReading.readabilityHandler = nil
                stderr.fileHandleForReading.readabilityHandler = nil
                outBuffer.append(stdout.fileHandleForReading.readDataToEndOfFile())
                errBuffer.append(stderr.fileHandleForReading.readDataToEndOfFile())
                let out = String(decoding: outBuffer.data, as: UTF8.self)
                let err = String(decoding: errBuffer.data, as: UTF8.self)
                if p.terminationStatus == 0 {
                    once.resume(.success(out))
                } else {
                    once.resume(.failure(Failure.failed(err.trimmingCharacters(in: .whitespacesAndNewlines))))
                }
            }
            do {
                try process.run()
            } catch {
                once.resume(.failure(error))
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if process.isRunning { process.terminate() }
                once.resume(.failure(Failure.timedOut))
            }
        }
    }

    /// First executable among `candidates` (nil entries skipped).
    static func locate(_ candidates: [String?]) -> String? {
        candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}

/// Resumes a continuation exactly once, from whichever of termination/timeout happens first.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?

    init(_ continuation: CheckedContinuation<String, Error>) { self.continuation = continuation }

    func resume(_ result: Result<String, Error>) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(with: result)
    }
}

private final class LockedData: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()

    func append(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        lock.lock()
        storage.append(chunk)
        lock.unlock()
    }

    var data: Data {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}
