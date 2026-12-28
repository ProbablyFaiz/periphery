import Foundation

/// Result of the sweep script (`RexStore.sweepScript`) run on a Rex server via `rex do … --json`.
public struct RexSweep: Decodable, Sendable {
    public var agents: [RexAgentBlock]
    public var sessions: [RexSession]

    enum CodingKeys: String, CodingKey { case agents, sessions }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Lua encodes an empty table as `{}`, not `[]`.
        agents = (try? c.decode([RexAgentBlock].self, forKey: .agents)) ?? []
        sessions = (try? c.decode([RexSession].self, forKey: .sessions)) ?? []
    }
}

public struct RexSession: Decodable, Sendable, Hashable {
    public let session_id: String
    public let label: String
    public let cwd: String?

    /// Filesystem path from a `file://host/path` URL.
    public var directory: String? {
        guard let cwd else { return nil }
        if cwd.hasPrefix("file://"), let url = URL(string: cwd) {
            return url.path.removingPercentEncoding ?? url.path
        }
        return cwd
    }
}

public struct RexAgentBlock: Decodable, Sendable {
    public let session_id: String
    public let session: String
    public let block_id: String
    public let records: [RexStatusRecord]
    public let title: String?

    enum CodingKeys: String, CodingKey { case session_id, session, block_id, records, title }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        session_id = try c.decode(String.self, forKey: .session_id)
        session = try c.decode(String.self, forKey: .session)
        block_id = try c.decode(String.self, forKey: .block_id)
        records = (try? c.decode([RexStatusRecord].self, forKey: .records)) ?? []
        title = try? c.decode(String.self, forKey: .title)
    }
}

/// A Program Status Protocol record (OSC 7501). `title`/`msg` are base64 on the wire; the
/// server may or may not decode them, so `decoded` handles both.
public struct RexStatusRecord: Decodable, Sendable {
    public let state: String
    public let id: String?
    public let kind: String?
    public let progress: Int?
    public let app: String?
    public let effective_app: String?
    public let title: String?
    public let msg: String?
    public let updated_at: String?
}

public struct AgentRow: Identifiable, Sendable, Hashable {
    public enum State: Int, Sendable, Comparable {
        // Order = display priority.
        case blocked = 0, error, working, done, idle

        public static func < (a: State, b: State) -> Bool { a.rawValue < b.rawValue }
    }

    public var id: String { "\(host)|\(blockID)" }
    public let host: String
    public let sessionID: String
    public let session: String
    public let blockID: String
    public let app: String
    public let state: State
    /// For `blocked`: permission, question or auth.
    public let kind: String?
    public let message: String?
    public let progress: Int?
    public let since: Date?

    public var needsAttention: Bool { state == .blocked || state == .error }

    public var stateLabel: String {
        switch state {
        case .blocked:
            switch kind {
            case "permission": "needs permission"
            case "question": "has a question"
            case "auth": "needs sign-in"
            default: "needs you"
            }
        case .error: "failed"
        case .working: progress.map { "working \($0)%" } ?? "working"
        case .done: "done"
        case .idle: "idle"
        }
    }

    public var appName: String {
        switch app {
        case "claude-code": "Claude Code"
        case "codex": "Codex"
        default: app
        }
    }
}

public enum AgentBoard {
    public struct Summary: Sendable {
        public let rows: [AgentRow]
        public let idleCount: Int
    }

    /// Visible rows: blocked and failed first, then working, then done agents finished within
    /// `doneRetention`, then idle agents.
    public static func summarize(_ sweeps: [(host: String, sweep: RexSweep)], now: Date,
                                 doneRetention: TimeInterval = 3600) -> Summary {
        var rows: [AgentRow] = []
        var idle = 0
        for (host, sweep) in sweeps {
            for block in sweep.agents {
                guard let row = row(for: block, host: host) else { continue }
                switch row.state {
                case .idle:
                    idle += 1
                    rows.append(row)
                case .done:
                    if let since = row.since, now.timeIntervalSince(since) > doneRetention { continue }
                    rows.append(row)
                default:
                    rows.append(row)
                }
            }
        }
        rows.sort { a, b in
            if a.state != b.state { return a.state < b.state }
            return (a.since ?? .distantPast) > (b.since ?? .distantPast)
        }
        return Summary(rows: rows, idleCount: idle)
    }

    static func row(for block: RexAgentBlock, host: String) -> AgentRow? {
        // The root record (no id) carries the program's overall state.
        guard let record = block.records.first(where: { $0.id == nil }) ?? block.records.first else { return nil }
        let state: AgentRow.State
        switch record.state {
        case "blocked": state = .blocked
        case "error": state = .error
        case "working": state = .working
        case "done": state = .done
        case "idle": state = .idle
        default: return nil
        }
        return AgentRow(
            host: host, sessionID: block.session_id, session: block.session, blockID: block.block_id,
            app: record.effective_app ?? record.app ?? "agent", state: state, kind: record.kind,
            message: record.msg.map(decodedText) ?? record.title.map(decodedText),
            progress: record.progress, since: record.updated_at.flatMap(parseDate)
        )
    }

    /// Base64 per the protocol, but tolerate servers that already decoded it.
    static func decodedText(_ s: String) -> String {
        if let data = Data(base64Encoded: s), let text = String(data: data, encoding: .utf8),
           !text.isEmpty, text.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
            return text
        }
        return s
    }

    /// RFC 3339 with arbitrary fractional precision (Rex emits nanoseconds).
    static func parseDate(_ s: String) -> Date? {
        let trimmed = s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: trimmed)
    }
}
