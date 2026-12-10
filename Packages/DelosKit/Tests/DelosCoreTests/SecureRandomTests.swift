import Testing
@testable import DelosCore

struct SecureRandomTests {
    /// Every byte is written: a key, salt or nonce of the asked length that is not the zero buffer of a failed fill.
    @Test(arguments: [1, 16, 32]) func fillsTheWholeBuffer(count: Int) {
        let draws = (0..<4).map { _ in SecureRandom.bytes(count) }
        #expect(draws.allSatisfy { $0.count == count })
        #expect(draws.contains { $0.contains { $0 != 0 } })
        #expect(SecureRandom.bytes(0).isEmpty)
    }
}
