import Foundation

struct CalendarSource: Codable, Hashable, Sendable {
    var name: String?
    var url: String

    /// `webcal://` is just https in disguise.
    var resolvedURL: URL? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("file://") { return URL(string: trimmed) }  // local feeds, handy for dev
        let https = trimmed.hasPrefix("webcal://") ? "https://" + trimmed.dropFirst("webcal://".count) : trimmed
        guard https.hasPrefix("http"), !https.contains("PASTE") else { return nil }
        return URL(string: https)
    }

    var displayName: String { name ?? resolvedURL?.host ?? "Calendar" }
}

/// Lives at ~/.config/periphery/config.json (outside the repo — calendar URLs are secrets).
struct PeripheryConfig: Codable, Sendable {
    var calendars: [CalendarSource] = []
    /// Display (by name, e.g. "Gigabyte M32U") used for the default widget position.
    var display: String?
    var daysAhead: Int?
    var showDeclined: Bool?
    /// Your email address(es), used to detect events you've declined. Google's primary
    /// calendar feed usually reveals this automatically.
    var selfEmails: [String]?
    var refreshMinutes: Int?
    var weather: WeatherConfig?

    var validSources: [CalendarSource] { calendars.filter { $0.resolvedURL != nil } }
}

enum ConfigStore {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".config/periphery", directoryHint: .isDirectory)
    }

    /// `PERIPHERY_CONFIG` overrides the path (used by `make demo`).
    static var url: URL {
        if let override = ProcessInfo.processInfo.environment["PERIPHERY_CONFIG"], !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath)
        }
        return directory.appending(path: "config.json")
    }

    static let template = """
    {
      "calendars": [
        {
          "name": "Calendar",
          "url": "PASTE_GOOGLE_SECRET_ICAL_ADDRESS_HERE"
        }
      ],
      "display": "Gigabyte M32U",
      "daysAhead": 3,
      "showDeclined": false,
      "refreshMinutes": 5
    }

    """

    static func ensureExists() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: url.path) else { return }
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        // 0600: the file holds secret calendar URLs.
        fm.createFile(atPath: url.path, contents: Data(template.utf8), attributes: [.posixPermissions: 0o600])
    }

    static func load() -> Result<PeripheryConfig, Error> {
        Result {
            let data = try Data(contentsOf: url)
            return try JSONDecoder().decode(PeripheryConfig.self, from: data)
        }
    }

    static func modificationDate() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
    }
}
