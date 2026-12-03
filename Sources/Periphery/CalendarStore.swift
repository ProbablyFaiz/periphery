import CryptoKit
import Foundation
import Observation
import PeripheryCore

@MainActor
@Observable
final class CalendarStore {
    private(set) var events: [CalendarEvent] = []
    private(set) var lastSync: Date?
    private(set) var problems: [String] = []
    private(set) var config = PeripheryConfig()
    private(set) var configError: String?

    var isConfigured: Bool { !config.validSources.isEmpty }
    var daysAhead: Int { min(max(config.daysAhead ?? 5, 0), 14) }

    @ObservationIgnored private var loops: [Task<Void, Never>] = []
    @ObservationIgnored private var configMTime: Date?
    @ObservationIgnored private var isRefreshing = false

    func start() {
        ConfigStore.ensureExists()
        reloadConfig()
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                let minutes = Double(max(1, self?.config.refreshMinutes ?? 5))
                try? await Task.sleep(for: .seconds(minutes * 60))
            }
        })
        // Poll the config's mtime so edits (e.g. pasting a calendar URL) apply within seconds.
        loops.append(Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                self?.reloadConfigIfChanged()
            }
        })
    }

    private func reloadConfigIfChanged() {
        guard ConfigStore.modificationDate() != configMTime else { return }
        reloadConfig()
        Task { await refresh() }
    }

    private func reloadConfig() {
        configMTime = ConfigStore.modificationDate()
        switch ConfigStore.load() {
        case .success(let c):
            config = c
            configError = nil
        case .failure(let e):
            configError = (e as? DecodingError).map(Self.describe) ?? e.localizedDescription
        }
    }

    func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }

        let sources = config.validSources
        guard !sources.isEmpty else {
            events = []
            problems = []
            return
        }

        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let window = DateInterval(start: today, end: cal.date(byAdding: .day, value: daysAhead + 1, to: today)!)
        // You are anyone whose calendar you've subscribed to, plus anything listed explicitly.
        let me = Set((config.selfEmails ?? []).map { $0.lowercased() } + sources.compactMap(\.ownerEmail))

        var collected: [CalendarEvent] = []
        var newProblems: [String] = []
        var anySuccess = false
        await withTaskGroup(of: FeedResult.self) { group in
            for source in sources {
                group.addTask { await FeedFetcher.load(source, selfEmails: me, window: window) }
            }
            for await result in group {
                collected += result.events
                if let p = result.problem { newProblems.append(p) }
                if result.fresh { anySuccess = true }
            }
        }

        // The same invite often appears in several calendars.
        var seen = Set<String>()
        events = collected
            .filter { seen.insert($0.id).inserted }
            .filter { (config.showDeclined ?? false) || !$0.isDeclined }
            .sorted { ($0.start, $0.title) < ($1.start, $1.title) }
        problems = newProblems.sorted()
        if anySuccess { lastSync = Date() }
    }

    private static func describe(_ e: DecodingError) -> String {
        switch e {
        case .dataCorrupted(let c): "Invalid JSON: \(c.underlyingError?.localizedDescription ?? c.debugDescription)"
        case .keyNotFound(let k, _): "Missing key “\(k.stringValue)”"
        case .typeMismatch(_, let c), .valueNotFound(_, let c):
            "Wrong value at “\(c.codingPath.map(\.stringValue).joined(separator: "."))”"
        @unknown default: e.localizedDescription
        }
    }
}

struct FeedResult: Sendable {
    var events: [CalendarEvent]
    var problem: String?
    var fresh: Bool
}

/// Fetches and parses one feed off the main actor, falling back to the last good copy on disk.
enum FeedFetcher {
    static func load(_ source: CalendarSource, selfEmails: Set<String>, window: DateInterval) async -> FeedResult {
        guard let url = source.resolvedURL else { return FeedResult(events: [], problem: nil, fresh: false) }
        let cacheFile = cacheURL(for: url)
        var text: String?
        var problem: String?
        var fresh = false

        do {
            if url.isFileURL {
                text = try String(contentsOf: url, encoding: .utf8)
                return FeedResult(
                    events: CalendarFeed.events(fromICS: text!, calendarName: source.name ?? "", selfEmails: selfEmails, window: window),
                    problem: nil, fresh: true)
            }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("Periphery/0.1", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200 else { throw FetchError.http(status) }
            guard let body = String(data: data, encoding: .utf8), body.contains("BEGIN:VCALENDAR") else {
                throw FetchError.notCalendar
            }
            text = body
            fresh = true
            try? data.write(to: cacheFile, options: .atomic)
        } catch {
            problem = "\(source.displayName): \(error.localizedDescription)"
            if let cached = try? String(contentsOf: cacheFile, encoding: .utf8) {
                text = cached
                problem! += " — showing cached data"
            }
        }

        let events = text.map {
            CalendarFeed.events(fromICS: $0, calendarName: source.name ?? "", selfEmails: selfEmails, window: window)
        } ?? []
        return FeedResult(events: events, problem: problem, fresh: fresh)
    }

    private static func cacheURL(for url: URL) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "Periphery")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return dir.appending(path: "\(digest).ics")
    }

    enum FetchError: LocalizedError {
        case http(Int)
        case notCalendar
        var errorDescription: String? {
            switch self {
            case .http(let s): s == 404 ? "Feed not found (404) — check the URL" : "HTTP \(s)"
            case .notCalendar: "Response wasn’t an iCal feed"
            }
        }
    }
}
