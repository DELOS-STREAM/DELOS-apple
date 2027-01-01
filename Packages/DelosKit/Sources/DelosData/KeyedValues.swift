import Observation

/// Values by key whose readers hear only of the keys they read. A dictionary in an `@Observable` type is one value: a picture that arrives for
/// one game drew every cover of the library again (DELOS-apple#88).
@MainActor
public final class KeyedValues<Value: Equatable> {
    @MainActor @Observable
    final class Cell {
        var value: Value?
    }

    private var cells: [String: Cell] = [:]

    public init() {}

    /// How many keys have a value; nobody is told when it changes.
    public var count: Int { cells.values.count { $0.value != nil } }
    public var isEmpty: Bool { count == 0 }

    public subscript(key: String) -> Value? {
        get { cell(key).value }
        set {
            let cell = cell(key)
            if cell.value != newValue { cell.value = newValue }
        }
    }

    /// A key that is read before it has a value gets its cell too: its reader waits for the value.
    private func cell(_ key: String) -> Cell {
        if let cell = cells[key] { return cell }
        let cell = Cell()
        cells[key] = cell
        return cell
    }
}
