import Synchronization

/// A kind of input a paired device sends, with its bit in the host's `Permission` (Apollo's and Vibepollo's `crypto::PERM`;
/// HostInput.java).
public enum HostInput: UInt32, Sendable, CaseIterable {
    case controller = 0x0100
    case touch = 0x0200
    case pen = 0x0400
    case mouse = 0x0800
    case keyboard = 0x1000
}

/// Tells once per stream and kind of input that the PC drops what the player sends: the host lets this device stream but not
/// control it with that input (InputPermissionWatch.java). ``used(_:)`` is called for every input of the player, from any thread.
final class InputPermissionWatch: Sendable {
    private let denied: @Sendable (HostInput) -> Void
    /// The bits of the inputs the PC drops and the player was not told about yet; none before the stream runs.
    private let untold = Atomic<UInt32>(0)

    init(denied: @escaping @Sendable (HostInput) -> Void) {
        self.denied = denied
    }

    /// The stream runs; [permission] is what this stream's serverinfo said, -1 for a host without permissions.
    func streamStarted(permission: Int) {
        let bits = permission < 0 ? 0 : HostInput.allCases.reduce(0) { $0 | ($1.rawValue & ~UInt32(truncatingIfNeeded: permission)) }
        untold.store(bits, ordering: .relaxed)
    }

    func used(_ input: HostInput) {
        guard untold.load(ordering: .relaxed) & input.rawValue != 0 else { return }
        // Of two threads only one clears the bit, and that one tells
        guard untold.bitwiseAnd(~input.rawValue, ordering: .relaxed).oldValue & input.rawValue != 0 else { return }
        denied(input)
    }
}
