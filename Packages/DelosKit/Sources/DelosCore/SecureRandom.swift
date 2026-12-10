import Foundation

/// Random bytes for keys, salts, nonces and tokens: the system's cryptographically secure generator (`arc4random_buf`,
/// what `SystemRandomNumberGenerator` uses on Apple systems), which cannot fail.
public enum SecureRandom {
    public static func bytes(_ count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        bytes.withUnsafeMutableBytes { arc4random_buf($0.baseAddress, $0.count) }
        return bytes
    }
}
