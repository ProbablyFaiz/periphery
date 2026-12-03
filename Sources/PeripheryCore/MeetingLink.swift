import Foundation

public struct MeetingLink: Sendable, Hashable {
    public enum Provider: String, Sendable {
        case meet, zoom, teams, webex, facetime, slack

        public var displayName: String {
            switch self {
            case .meet: "Meet"
            case .zoom: "Zoom"
            case .teams: "Teams"
            case .webex: "Webex"
            case .facetime: "FaceTime"
            case .slack: "Huddle"
            }
        }
    }

    public let provider: Provider
    public let url: URL

    public init(provider: Provider, url: URL) {
        self.provider = provider
        self.url = url
    }

    /// For Zoom, a `zoommtg://` URL that opens the native client directly instead of a browser tab.
    public var zoomNativeURL: URL? {
        guard provider == .zoom,
              let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = comps.host
        else { return nil }
        let path = comps.path.split(separator: "/")
        guard path.count >= 2, path[0] == "j" || path[0] == "w" else { return nil }
        var native = URLComponents()
        native.scheme = "zoommtg"
        native.host = host
        native.path = "/join"
        var items = [URLQueryItem(name: "action", value: "join"), URLQueryItem(name: "confno", value: String(path[1]))]
        if let pwd = comps.queryItems?.first(where: { $0.name == "pwd" })?.value {
            items.append(URLQueryItem(name: "pwd", value: pwd))
        }
        native.queryItems = items
        return native.url
    }
}

public enum MeetingLinkDetector {
    private static let urlTail = #"[^\s<>"'\)\]]*"#

    private static let patterns: [(MeetingLink.Provider, NSRegularExpression)] = {
        let raw: [(MeetingLink.Provider, String)] = [
            (.meet, #"https://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}(?:\?[^\s<>"']*)?"#),
            (.zoom, #"https://(?:[\w-]+\.)?zoom(?:gov)?\.(?:us|com)/(?:j|w|my|s)/"# + urlTail),
            (.teams, #"https://teams\.(?:microsoft|live)\.com/(?:l/meetup-join|meet)/"# + urlTail),
            (.webex, #"https://[\w-]+\.webex\.com/"# + urlTail),
            (.facetime, #"https://facetime\.apple\.com/join"# + urlTail),
            (.slack, #"https://app\.slack\.com/huddle/"# + urlTail),
        ]
        return raw.map { ($0.0, try! NSRegularExpression(pattern: $0.1, options: [.caseInsensitive])) }
    }()

    /// Scans fields in priority order (pass conference property first, description last) and
    /// returns the first recognised video-call link.
    public static func detect(in fields: [String?]) -> MeetingLink? {
        for field in fields {
            guard let field, !field.isEmpty else { continue }
            let text = decodeEntities(field)
            let range = NSRange(text.startIndex..., in: text)
            for (provider, regex) in patterns {
                guard let match = regex.firstMatch(in: text, range: range),
                      let r = Range(match.range, in: text)
                else { continue }
                let trimmed = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!>"))
                if let url = URL(string: trimmed) { return MeetingLink(provider: provider, url: url) }
            }
        }
        return nil
    }

    private static func decodeEntities(_ s: String) -> String {
        guard s.contains("&") else { return s }
        return s
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#61;", with: "=")
            .replacingOccurrences(of: "&#x3D;", with: "=")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }
}
