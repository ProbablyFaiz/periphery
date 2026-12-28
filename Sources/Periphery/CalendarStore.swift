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
        loops.append(poll(every: { [weak self] in .seconds(60 * max(1, self?.config.refreshMinutes ?? 5)) }) { [weak self] in
            await self?.refresh()
        })
        // Poll the config's mtime so edits (e.g. pasting a calendar URL) apply within seconds.
        loops.append(poll(every: .seconds(2)) { [weak self] in self?.reloadConfigIfChanged() })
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
        let cacheFile = AppPaths.caches.appending(path: "\(cacheKey(for: url)).ics")
        let text: String?
        var problem: String?
        var fresh = false

        do {
            text = try await fetch(url)
            fresh = true
            if !url.isFileURL { try? text?.write(to: cacheFile, atomically: true, encoding: .utf8) }
        } catch {
            text = try? String(contentsOf: cacheFile, encoding: .utf8)
            problem = "\(source.displayName): \(error.localizedDescription)"
                + (text == nil ? "" : " — showing cached data")
        }

        let events = text.map {
            CalendarFeed.events(fromICS: $0, calendarName: source.name ?? "", selfEmails: selfEmails, window: window)
        } ?? []
        return FeedResult(events: events, problem: problem, fresh: fresh)
    }

    /// The feed's text. `file://` feeds (handy for development and `just demo`) are read directly.
    private static func fetch(_ url: URL) async throws -> String {
        if url.isFileURL { return try String(contentsOf: url, encoding: .utf8) }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Periphery/0.1", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw FetchError.http(status) }
        guard let body = String(data: data, encoding: .utf8), body.contains("BEGIN:VCALENDAR") else {
            throw FetchError.notCalendar
        }
        return body
    }

    /// Feed URLs are secrets, so cache files are named by a hash of the URL.
    private static func cacheKey(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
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
