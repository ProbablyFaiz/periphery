import Foundation

/// A single iCalendar content line, e.g. `DTSTART;TZID=America/Los_Angeles:20261203T143000`.
public struct ICSProperty: Sendable, Equatable {
    public var name: String
    public var params: [String: String]
    public var value: String
}

/// A BEGIN/END block (VCALENDAR, VEVENT, VALARM, ...).
public struct ICSComponent: Sendable {
    public var name: String
    public var properties: [ICSProperty] = []
    public var children: [ICSComponent] = []

    public func first(_ name: String) -> ICSProperty? { properties.first { $0.name == name } }
    public func all(_ name: String) -> [ICSProperty] { properties.filter { $0.name == name } }
    public func components(named name: String) -> [ICSComponent] { children.filter { $0.name == name } }
}

/// Minimal RFC 5545 parser: line unfolding, parameters (with quoting), nested components.
public enum ICSParser {
    public static func parse(_ text: String) -> [ICSComponent] {
        var roots: [ICSComponent] = []
        var stack: [ICSComponent] = []
        for line in unfoldedLines(text) {
            guard let prop = parseContentLine(line) else { continue }
            switch prop.name {
            case "BEGIN":
                stack.append(ICSComponent(name: prop.value.uppercased()))
            case "END":
                guard let done = stack.popLast() else { continue }
                if stack.isEmpty {
                    roots.append(done)
                } else {
                    stack[stack.count - 1].children.append(done)
                }
            default:
                if !stack.isEmpty { stack[stack.count - 1].properties.append(prop) }
            }
        }
        return roots
    }

    static func unfoldedLines(_ text: String) -> [String] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var out: [String] = []
        for raw in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            if let first = raw.first, first == " " || first == "\t", !out.isEmpty {
                out[out.count - 1] += raw.dropFirst()
            } else if !raw.isEmpty {
                out.append(String(raw))
            }
        }
        return out
    }

    static func parseContentLine(_ line: String) -> ICSProperty? {
        var inQuotes = false
        var colon: String.Index?
        for i in line.indices {
            let c = line[i]
            if c == "\"" {
                inQuotes.toggle()
            } else if c == ":" && !inQuotes {
                colon = i
                break
            }
        }
        guard let colon else { return nil }
        let head = line[..<colon]
        let value = String(line[line.index(after: colon)...])

        let parts = splitOutsideQuotes(head, separator: ";")
        guard let name = parts.first, !name.isEmpty else { return nil }
        var params: [String: String] = [:]
        for part in parts.dropFirst() {
            guard let eq = part.firstIndex(of: "=") else { continue }
            let key = part[..<eq].uppercased()
            var val = String(part[part.index(after: eq)...])
            if val.count >= 2, val.hasPrefix("\""), val.hasSuffix("\"") {
                val = String(val.dropFirst().dropLast())
            }
            params[key] = val
        }
        return ICSProperty(name: name.uppercased(), params: params, value: value)
    }

    private static func splitOutsideQuotes(_ s: Substring, separator: Character) -> [Substring] {
        var parts: [Substring] = []
        var inQuotes = false
        var start = s.startIndex
        for i in s.indices {
            let c = s[i]
            if c == "\"" { inQuotes.toggle() }
            if c == separator && !inQuotes {
                parts.append(s[start..<i])
                start = s.index(after: i)
            }
        }
        parts.append(s[start...])
        return parts
    }

    /// Decodes TEXT value escapes (`\n`, `\,`, `\;`, `\\`).
    public static func unescapeText(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = ""
        out.reserveCapacity(s.count)
        var it = s.makeIterator()
        while let c = it.next() {
            if c == "\\", let n = it.next() {
                switch n {
                case "n", "N": out.append("\n")
                default: out.append(n)
                }
            } else {
                out.append(c)
            }
        }
        return out
    }
}
