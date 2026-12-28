import AppKit
import Foundation
import Observation
import PeripheryCore

struct NotionConfig: Codable, Sendable {
    var enabled: Bool?
    /// The rolling to-dos page: a Notion URL or page id.
    var todoPage: String?
    /// Workspace id the page lives in (see `ntn whoami`). Defaults to `ntn`'s default workspace,
    /// which changes whenever you log in to another one.
    var workspace: String?
    /// Path to the `ntn` CLI. Defaults to ~/.local/bin/ntn, then Homebrew.
    var path: String?
}

/// Shows and edits the newest list on a rolling to-dos page, via the `ntn` CLI (which carries
/// your Notion login, so there's no integration token to manage).
@MainActor
@Observable
final class NotionStore {
    private(set) var list: TodoList?
    private(set) var error: String?
    private(set) var isAvailable = false

    @ObservationIgnored private let config: () -> NotionConfig?
    @ObservationIgnored private var ntnPath: String?
    @ObservationIgnored private var loop: Task<Void, Never>?
    /// Writes in flight; polling pauses so it can't overwrite optimistic edits.
    @ObservationIgnored private var pendingWrites = 0

    init(config: @escaping () -> NotionConfig?) {
        self.config = config
    }

    var pageID: String? { config()?.todoPage.flatMap(Self.extractPageID) }
    var isEnabled: Bool { (config()?.enabled ?? true) && pageID != nil }
    var pageURL: URL? { pageID.flatMap { URL(string: "https://www.notion.so/\($0.replacingOccurrences(of: "-", with: ""))") } }

    func start() {
        ntnPath = ProcessRunner.locate([config()?.path, "\(NSHomeDirectory())/.local/bin/ntn",
                                        "/opt/homebrew/bin/ntn", "/usr/local/bin/ntn"])
        isAvailable = ntnPath != nil
        loop = poll(every: .seconds(30)) { [weak self] in await self?.refresh() }
    }

    func refresh() async {
        guard isEnabled, pendingWrites == 0, let page = pageID else { return }
        do {
            let out = try await ntn(["api", "v1/blocks/\(page)/children", "page_size==100"])
            guard pendingWrites == 0 else { return }
            list = try NotionTodos.currentList(fromBlocksJSON: Data(out.utf8))
            error = nil
        } catch {
            self.error = "Notion: \(error.localizedDescription)"
        }
    }

    // MARK: Edits (optimistic, then confirmed by a refresh)

    func toggle(_ item: TodoItem) {
        guard let index = list?.items.firstIndex(where: { $0.id == item.id }) else { return }
        let checked = !item.checked
        list?.items[index].checked = checked
        write(["api", "v1/blocks/\(item.id)", "-X", "PATCH", "-d", NotionTodos.checkedBody(checked)])
    }

    func add(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let page = pageID else { return }
        let after = list?.insertAfterBlockID
        list?.items.append(.pending(text: text))
        write(["api", "v1/blocks/\(page)/children", "-X", "PATCH", "-d",
               NotionTodos.appendBody(text: text, afterBlockID: after)])
    }

    /// Starts a new list at the top of the page; the previous list stays below it.
    func startNewList(title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let page = pageID else { return }
        list = TodoList(title: title, headerBlockID: nil, items: [])
        write(["api", "v1/blocks/\(page)/children", "-X", "PATCH", "-d", NotionTodos.newListBody(title: title)])
    }

    /// Renames the current list's heading.
    func renameList(to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != list?.title, let header = list?.headerBlockID else { return }
        let type = list?.headerBlockType ?? "paragraph"
        list?.title = title
        write(["api", "v1/blocks/\(header)", "-X", "PATCH", "-d", NotionTodos.textBody(title, blockType: type)])
    }

    func remove(_ item: TodoItem) {
        list?.items.removeAll { $0.id == item.id }
        guard !item.isPending else { return }
        // Notion moves deleted blocks to the trash, so this is recoverable.
        write(["api", "v1/blocks/\(item.id)", "-X", "DELETE"])
    }

    private func write(_ args: [String]) {
        pendingWrites += 1
        Task {
            do {
                _ = try await ntn(args)
                error = nil
            } catch {
                self.error = "Couldn’t save to Notion: \(error.localizedDescription)"
            }
            pendingWrites -= 1
            await refresh()  // reconcile with what Notion actually has
        }
    }

    func openInNotion() {
        if let pageURL { NSWorkspace.shared.open(pageURL) }
    }

    private var ntnEnvironment: [String: String] {
        config()?.workspace.map { ["NOTION_WORKSPACE_ID": $0] } ?? [:]
    }

    nonisolated private func ntn(_ args: [String]) async throws -> String {
        guard let path = await ntnPath else { throw ProcessRunner.Failure.failed("ntn not found") }
        return try await ProcessRunner.run(path, args, environment: ntnEnvironment, timeout: 15)
    }

    /// Accepts a page id (dashed or not) or any Notion URL ending in one.
    static func extractPageID(_ raw: String) -> String? {
        let hex = raw.lowercased().replacingOccurrences(of: "-", with: "")
        guard let match = hex.range(of: #"[0-9a-f]{32}(?=$|[?#])"#, options: .regularExpression)
                ?? hex.range(of: #"[0-9a-f]{32}"#, options: [.regularExpression, .backwards])
        else { return nil }
        let id = String(hex[match])
        let parts = [id.prefix(8), id.dropFirst(8).prefix(4), id.dropFirst(12).prefix(4), id.dropFirst(16).prefix(4), id.dropFirst(20)]
        return parts.map(String.init).joined(separator: "-")
    }
}
