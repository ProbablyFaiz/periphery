import AppKit
import Foundation
import Observation
import PeripheryCore
import os

private let log = Logger(subsystem: "com.probablyfaiz.periphery", category: "rex")

struct RexConfig: Codable, Sendable {
    var enabled: Bool?
    /// Host labels to watch, as in `rex hosts`. "local" is this Mac. Defaults to this Mac plus
    /// every host Rex knows about.
    var hosts: [String]?
    /// Path to the rex binary. Defaults to the CLI bundled with Rex, then ~/.local/bin, Homebrew.
    var path: String?
    /// Command used by the launch box. The instruction is appended as one argument.
    var launchCommand: [String]?
    /// Where to launch when a session's directory is a home folder, relative to that home
    /// (Claude Code never remembers trust for ~, so launching there always prompts). Default "src".
    var homeLaunchSubdirectory: String?
}

struct RexHost: Hashable, Identifiable, Sendable {
    /// nil = the local server.
    let label: String?
    var id: String { label ?? "local" }
    /// "mac", or the host without its user, e.g. "poirot".
    var name: String {
        guard let label else { return "mac" }
        return label.split(separator: "@").last.map(String.init) ?? label
    }
    var serverArgs: [String] { label.map { ["-S", $0] } ?? [] }
}

/// Watches agent status (Program Status Protocol) across Rex hosts, and launches/focuses agents.
@MainActor
@Observable
final class RexStore {
    private(set) var rows: [AgentRow] = []
    private(set) var idleCount = 0
    private(set) var hosts: [RexHost] = []
    private(set) var offline: Set<String> = []
    private(set) var sessions: [String: [RexSession]] = [:]  // by host id
    private(set) var isAvailable = false
    private(set) var lastLaunchError: String?
    /// "<host id>|<session id>" chosen in the launch box; persisted.
    var launchTarget: String? = UserDefaults.standard.string(forKey: "launch.target") {
        didSet { UserDefaults.standard.set(launchTarget, forKey: "launch.target") }
    }

    @ObservationIgnored private let config: () -> RexConfig?
    @ObservationIgnored private var sweeps: [String: RexSweep] = [:]
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var rexPath: String?

    var isEnabled: Bool { config()?.enabled ?? true }

    init(config: @escaping () -> RexConfig?) {
        self.config = config
    }

    func start() {
        guard isEnabled else { return }
        rexPath = Self.locateRex(config()?.path)
        isAvailable = rexPath != nil
        log.info("rex binary: \(self.rexPath ?? "not found", privacy: .public)")
        guard isAvailable else { return }
        loop = Task { [weak self] in
            await self?.discoverHosts()
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    // MARK: Status

    private func discoverHosts() async {
        if let configured = config()?.hosts, !configured.isEmpty {
            hosts = configured.map { $0 == "local" ? RexHost(label: nil) : RexHost(label: $0) }
            return
        }
        var found = [RexHost(label: nil)]
        if let out = try? await rex(["hosts", "--json"]),
           let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
           let list = json["hosts"] as? [[String: Any]] {
            for entry in list {
                if let host = entry["host"] as? [String: Any], let label = host["label"] as? String, !label.isEmpty {
                    found.append(RexHost(label: label))
                }
            }
        }
        hosts = found
    }

    func refresh() async {
        guard let script = Self.scriptURL?.path else { return }
        await withTaskGroup(of: (String, RexSweep?).self) { group in
            for host in hosts {
                group.addTask { [weak self] in
                    guard let self else { return (host.id, nil) }
                    let out = try? await self.rex(host.serverArgs + ["do", script, "--json"], timeout: 12)
                    return (host.id, out.flatMap { try? JSONDecoder().decode(RexSweep.self, from: Data($0.utf8)) })
                }
            }
            for await (hostID, sweep) in group {
                if let sweep {
                    sweeps[hostID] = sweep
                    sessions[hostID] = sweep.sessions
                    offline.remove(hostID)
                } else {
                    sweeps[hostID] = nil
                    offline.insert(hostID)
                }
            }
        }
        let named = hosts.compactMap { h in sweeps[h.id].map { (host: h.name, sweep: $0) } }
        let summary = AgentBoard.summarize(named, now: Date())
        rows = summary.rows
        idleCount = summary.idleCount
    }

    // MARK: Actions

    /// Switches the Rex app to the agent's session, focuses its pane, and brings Rex forward.
    func focus(_ row: AgentRow) async {
        guard let host = hosts.first(where: { $0.name == row.host }) else { return }
        if let clientID = await appClientID(on: host) {
            _ = try? await rex(host.serverArgs + ["-C", clientID, "do", "session.select", "session_id=\(row.sessionID)"])
        }
        _ = try? await rex(host.serverArgs + ["focus", "-s", row.sessionID, row.blockID])
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.superlogical.rex").first?.activate()
    }

    /// Opens a new pane in `session` (in its working directory) running Claude Code with the
    /// instruction. Rex passes argv through intact, so the instruction needs no shell quoting.
    func launch(instruction: String, host: RexHost, session: RexSession) async {
        let command = (config()?.launchCommand ?? ["claude"]) + [instruction]
        var args = host.serverArgs + ["run", "-s", session.session_id, "--interactive", "--focus=false",
                                      "--label", "agent"]
        if let dir = Self.launchDirectory(for: session, subdirectory: config()?.homeLaunchSubdirectory ?? "src",
                                          home: homeDirectory(for: host)) {
            args += ["-c", dir]
        }
        args += ["--"] + command
        do {
            _ = try await rex(args)
            lastLaunchError = nil
            try? await Task.sleep(for: .seconds(2))
            await refresh()
        } catch {
            lastLaunchError = error.localizedDescription
            log.error("launch failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// The session's directory, except that a home folder becomes `<home>/<subdirectory>`
    /// (e.g. ~/src). rex doesn't expand "~", so an unknown directory resolves against `home`.
    static func launchDirectory(for session: RexSession, subdirectory: String, home: String?) -> String? {
        let homePattern = #"^/(Users|home)/[^/]+/?$"#
        guard let dir = session.directory ?? home else { return nil }
        guard !subdirectory.isEmpty, dir.range(of: homePattern, options: .regularExpression) != nil else { return dir }
        return (dir.hasSuffix("/") ? String(dir.dropLast()) : dir) + "/" + subdirectory
    }

    /// A host's home directory: this Mac's, or inferred from its sessions' directories.
    private func homeDirectory(for host: RexHost) -> String? {
        if host.label == nil { return NSHomeDirectory() }
        for session in sessions[host.id] ?? [] {
            if let dir = session.directory,
               let match = dir.range(of: #"^/(Users|home)/[^/]+"#, options: .regularExpression) {
                return String(dir[match])
            }
        }
        return nil
    }

    private func appClientID(on host: RexHost) async -> String? {
        guard let out = try? await rex(host.serverArgs + ["client", "ls", "--json"]),
              let json = try? JSONSerialization.jsonObject(with: Data(out.utf8)) as? [String: Any],
              let clients = json["clients"] as? [[String: Any]]
        else { return nil }
        let app = clients.first { (($0["info"] as? [String: Any])?["kind"] as? String) == "app" }
        return app?["client_id"] as? String
    }

    // MARK: Process plumbing

    enum RexError: LocalizedError {
        case failed(String)
        case timedOut
        var errorDescription: String? {
            switch self {
            case .failed(let msg): msg.isEmpty ? "rex failed" : msg
            case .timedOut: "rex timed out"
            }
        }
    }

    nonisolated private func rex(_ args: [String], timeout: TimeInterval = 10) async throws -> String {
        guard let path = await rexPath else { throw RexError.failed("rex not found") }
        return try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            let stdout = Pipe(), stderr = Pipe()
            process.standardOutput = stdout
            process.standardError = stderr
            process.standardInput = FileHandle.nullDevice

            let once = ResumeOnce(continuation)
            process.terminationHandler = { p in
                let out = String(decoding: stdout.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                let err = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                if p.terminationStatus == 0 {
                    once.resume(.success(out))
                } else {
                    once.resume(.failure(RexError.failed(err.trimmingCharacters(in: .whitespacesAndNewlines))))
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
                once.resume(.failure(RexError.timedOut))
            }
        }
    }

    private static func locateRex(_ configured: String?) -> String? {
        let home = NSHomeDirectory()
        // Rex ships its CLI inside the app; the Application Support copy tracks server updates.
        let candidates = [
            configured,
            "\(home)/Library/Application Support/com.superlogical.rex/RexServer/Versions/Current/Rex Server.app/Contents/MacOS/rex",
            "/Applications/Rex.app/Contents/Helpers/Rex Server.rex/Contents/MacOS/rex",
            "\(home)/.local/bin/rex", "/opt/homebrew/bin/rex", "/usr/local/bin/rex",
        ]
        return candidates.compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// The sweep script, written to Caches so `rex do` can read it.
    private static let scriptURL: URL? = {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(path: "Periphery")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appending(path: "agents.lua")
        do {
            try sweepScript.write(to: url, atomically: true, encoding: .utf8)
            return url
        } catch {
            return nil
        }
    }()

    /// Runs server-side: one round trip per host returns every session (with a working
    /// directory) and every terminal pane reporting program status.
    private static let sweepScript = """
    local agents, sessions = {}, {}
    local listed = rex.call("session.list") or {}
    for _, s in ipairs(listed.sessions or {}) do
      rex.call("session.attach", { session_id = s.session_id })
      local res = rex.call("session.list_blocks", { session_id = s.session_id })
      local cwd = nil
      for _, b in ipairs((res and res.blocks) or {}) do
        if b.creator_name == "com.superlogical.terminal" then
          local function call(m)
            return rex.call("block.method", { session_id = s.session_id, block_id = b.block_id, method = m })
          end
          if cwd == nil then
            local p = call("pwd")
            cwd = p and p.pwd
          end
          local st = call("program_status")
          if st and st.records and #st.records > 0 then
            local t = call("title")
            table.insert(agents, {
              session_id = s.session_id, session = s.label, block_id = b.block_id,
              records = st.records, title = t and t.title,
            })
          else
            -- Fallback for Claude Code builds that don't report program status: its process is
            -- named after its version (e.g. "2.1.323") and it puts a spinner in the title while working.
            local t = call("title")
            local owner = t and t.owner and t.owner.name or ""
            local title = (t and t.title) or ""
            if owner:match("^%d+%.%d+%.%d+$") then
              local working = false
              for _, g in ipairs({ "◐", "◓", "◑", "◒" }) do
                if title:sub(1, #g) == g then working = true end
              end
              table.insert(agents, {
                session_id = s.session_id, session = s.label, block_id = b.block_id, title = title,
                records = { { state = working and "working" or "idle", app = "claude-code", inferred = true } },
              })
            end
          end
        end
      end
      table.insert(sessions, { session_id = s.session_id, label = s.label, cwd = cwd })
    end
    return { agents = agents, sessions = sessions }
    """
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
