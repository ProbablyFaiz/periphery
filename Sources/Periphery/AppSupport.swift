import Foundation
import os

enum AppPaths {
    /// ~/Library/Caches/Periphery: last good calendar feeds and forecasts, and the Rex sweep script.
    static let caches: URL = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appending(path: "Periphery", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
}

extension Logger {
    static func periphery(_ category: String) -> Logger {
        Logger(subsystem: "com.probablyfaiz.periphery", category: category)
    }
}

/// Runs `tick` now, then again `interval` after each run finishes, until the task is cancelled.
/// The interval is re-read every time, so it can follow config changes.
@MainActor
func poll(every interval: @escaping @MainActor () -> Duration,
          _ tick: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    Task { @MainActor in
        while !Task.isCancelled {
            await tick()
            try? await Task.sleep(for: interval())
        }
    }
}

@MainActor
func poll(every interval: Duration, _ tick: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    poll(every: { interval }, tick)
}
