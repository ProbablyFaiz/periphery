import Foundation

/// The newest list on a "rolling to-dos" Notion page: a heading line (e.g. "12/2+") followed
/// by checkbox items, with older lists further down the page.
public struct TodoList: Sendable, Equatable {
    public var title: String
    /// The heading block; new items go after the last item (or right after this if empty).
    public var headerBlockID: String?
    /// The heading's block type ("paragraph", "heading_2", …); renames must use the same key.
    public var headerBlockType: String?
    public var items: [TodoItem]

    public init(title: String, headerBlockID: String?, headerBlockType: String? = nil, items: [TodoItem]) {
        self.title = title
        self.headerBlockID = headerBlockID
        self.headerBlockType = headerBlockType
        self.items = items
    }

    public var remaining: Int { items.filter { !$0.checked }.count }
    /// Where a new item should be inserted to stay in this list.
    public var insertAfterBlockID: String? { items.last?.id ?? headerBlockID }
}

public struct TodoItem: Sendable, Equatable, Identifiable {
    public let id: String
    public var text: String
    public var checked: Bool

    public init(id: String, text: String, checked: Bool) {
        self.id = id
        self.text = text
        self.checked = checked
    }

    private static let pendingPrefix = "pending-"

    /// A locally added item that Notion hasn't assigned a block id to yet.
    public static func pending(text: String) -> TodoItem {
        TodoItem(id: pendingPrefix + UUID().uuidString, text: text, checked: false)
    }

    public var isPending: Bool { id.hasPrefix(Self.pendingPrefix) }
}

public enum NotionTodos {
    /// Parses the first list from a page's top-level blocks (`results` of
    /// `GET /v1/blocks/{page}/children`). A list starts at the first non-empty text block
    /// that isn't a to-do and runs through the to-dos that follow it; blank paragraphs are
    /// skipped, and the next non-empty text block ends it.
    public static func currentList(fromBlocksJSON data: Data) throws -> TodoList? {
        let response = try JSONDecoder().decode(BlockList.self, from: data)
        var title: String?
        var headerID: String?
        var headerType: String?
        var items: [TodoItem] = []

        for block in response.results where !(block.in_trash ?? false) {
            if block.type == "to_do" {
                let content = block.to_do
                items.append(TodoItem(id: block.id, text: content?.plainText ?? "", checked: content?.checked ?? false))
                continue
            }
            let text = block.textContent?.plainText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if text.isEmpty { continue }
            if title == nil && items.isEmpty {
                title = text
                headerID = block.id
                headerType = block.type
            } else {
                break  // the next (older) list begins
            }
        }
        guard title != nil || !items.isEmpty else { return nil }
        return TodoList(title: title ?? "To-do", headerBlockID: headerID, headerBlockType: headerType, items: items)
    }

    // MARK: Request bodies (JSON for `ntn api … -d`)

    public static func checkedBody(_ checked: Bool) -> String {
        json(["to_do": ["checked": checked]])
    }

    public static func appendBody(text: String, afterBlockID: String?) -> String {
        var body: [String: Any] = [
            "children": [[
                "object": "block", "type": "to_do",
                "to_do": ["rich_text": [["type": "text", "text": ["content": text]]], "checked": false],
            ]],
        ]
        if let afterBlockID {
            body["position"] = ["type": "after_block", "after_block": ["id": afterBlockID]]
        }
        return json(body)
    }

    /// Replaces a text block's content, e.g. renaming a list heading.
    public static func textBody(_ text: String, blockType: String) -> String {
        json([blockType: ["rich_text": [["type": "text", "text": ["content": text]]]]])
    }

    /// A new list = a plain paragraph heading at the top of the page (matching how the page's
    /// existing lists are written). New items then go right after it.
    public static func newListBody(title: String) -> String {
        json([
            "children": [[
                "object": "block", "type": "paragraph",
                "paragraph": ["rich_text": [["type": "text", "text": ["content": title]]]],
            ]],
            "position": ["type": "start"],
        ])
    }

    /// Default name for a new list: today's month/day, e.g. "12/3".
    public static func defaultListTitle(for date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.month, .day], from: date)
        return "\(c.month ?? 1)/\(c.day ?? 1)"
    }

    private static func json(_ object: Any) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    // MARK: Decoding

    private struct BlockList: Decodable { let results: [Block] }

    private struct Block: Decodable {
        let id: String
        let type: String
        let in_trash: Bool?
        let to_do: TextContent?
        let paragraph: TextContent?
        let heading_1: TextContent?
        let heading_2: TextContent?
        let heading_3: TextContent?
        let bulleted_list_item: TextContent?

        var textContent: TextContent? { paragraph ?? heading_1 ?? heading_2 ?? heading_3 ?? bulleted_list_item }
    }

    private struct TextContent: Decodable {
        let rich_text: [RichText]?
        let checked: Bool?
        var plainText: String { (rich_text ?? []).map(\.plain_text).joined() }
    }

    private struct RichText: Decodable { let plain_text: String }
}
