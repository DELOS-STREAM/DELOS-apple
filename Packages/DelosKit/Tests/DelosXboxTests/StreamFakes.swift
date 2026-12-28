#if DELOS_XBOX
import Foundation
import Testing
@testable import DelosXbox

/// A value two threads use in turn.
final class Box<T>: @unchecked Sendable {
    private let lock = NSRecursiveLock()
    private var stored: T
    init(_ value: T) { stored = value }
    var value: T {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

let offline = XboxNoAnswer(reason: "offline")

extension Lines {
    func holdNoSecret(_ more: [String] = [], sourceLocation: SourceLocation = #_sourceLocation) {
        for line in all + more { #expect(Secrets.found(in: line) == [], "\(line)", sourceLocation: sourceLocation) }
    }
}

/// The server's message that it ends the stream, or is about to.
func disconnect(_ reason: String) -> String {
    let content: JsonObject = ["reason": .text(reason)]
    let message: JsonObject = ["type": "TransactionStart", "id": "7", "target": "/streaming/sessionLifetimeManagement/serverInitiatedDisconnect",
                               "content": .text(content.description)]
    return message.description
}
#endif
