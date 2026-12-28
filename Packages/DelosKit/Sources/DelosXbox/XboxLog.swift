#if DELOS_XBOX
import DelosCore
import Foundation

/// The only way the XBOX code writes to a log. Callers write steps, states, HTTP statuses and error codes; as a second safety net every value
/// handed to ``hide(_:)`` (tokens, codes, names, ids, connection credentials) and everything that looks like one is replaced before a line
/// reaches `sink`.
package final class XboxLog: @unchecked Sendable {
    private let sink: @Sendable (String) -> Void
    private let lock = NSLock()
    // The longest first: a value that contains another one goes whole
    private var hidden: [String] = []

    package init(_ sink: @escaping @Sendable (String) -> Void) { self.sink = sink }

    /// Never lets `values` into a line from now on.
    func hide(_ values: String?...) {
        lock.withLock {
            // A one or two character name would only punch holes into every line; it is never written anyway
            for case let value? in values where value.count > 2 && !hidden.contains(value) {
                hidden.insert(value, at: hidden.firstIndex { $0.count < value.count } ?? hidden.endIndex)
            }
        }
    }

    package func line(_ text: String) { sink(clean(text)) }

    /// `text` without anything secret.
    func clean(_ text: String) -> String {
        var result = text
        for value in lock.withLock({ hidden }) {
            result = result.replacingOccurrences(of: value, with: Self.removed, options: .caseInsensitive)
        }
        for pattern in Self.secretLooks {
            result = pattern.stringByReplacingMatches(in: result, range: NSRange(result.startIndex..., in: result), withTemplate: Self.removed)
        }
        return result
    }

    static let removed = "(removed)"

    private static let secretLooks = [
        #"(?i)\b(bearer|XBL3\.0)\s+\S+"#,
        // Ids of consoles, users and sessions
        #"(?i)\b[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\b"#,
        #"(?i)\b[0-9A-F]{16}\b"#,
        // Tokens: long runs of Base64 or JWT characters
        #"[A-Za-z0-9_\-+=.!*]{40,}"#,
        // Addresses
        #"\b\d{1,3}(\.\d{1,3}){3}\b"#,
        #"(?i)(?<![0-9a-z:])[0-9a-f]{0,4}(:[0-9a-f]{0,4}){3,7}(?![0-9a-z:])"#,
    ].map { try! NSRegularExpression(pattern: $0) }

    /// The fields of `o` for a log: numbers, flags and codes with their values, of every other text only its name; without `codes` of every
    /// text only its name (an answer about a game, whose name may look like a code).
    static func fields(_ o: JsonObject, codes: Bool = true) -> String {
        "{" + o.fields.map { field in
            (code(field.name) ?? "?") + " " + {
                switch field.value {
                case .object(let object): fields(object, codes: codes)
                case .list(let list): "[\(list.count)]"
                case .null: "null"
                case .text(let text): (codes ? code(text) : nil) ?? "(text)"
                case .number(let text): text
                case .flag(let flag): "\(flag)"
                }
            }()
        }.joined(separator: ", ") + "}"
    }

    /// An error code as a service gives it, when it looks like one; never free text.
    static func code(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.count <= 64, value.allSatisfy({ $0.isLetter || $0.isNumber || "_.-".contains($0) }) else { return nil }
        return value
    }
}
#endif
