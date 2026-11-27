/// Reed-Solomon erasure code: GF(256), polynomial 0x11D, with a Cauchy parity matrix.
enum PSFEC {
    private struct Tables: Sendable {
        var exp = [Int](repeating: 0, count: 512)
        var log = [Int](repeating: 0, count: 256)
        var product = [UInt8](repeating: 0, count: 65536)
        init() {
            var x = 1
            for i in 0..<255 {
                exp[i] = x; log[x] = i
                x <<= 1
                if x & 0x100 != 0 { x ^= 0x11D }
            }
            for i in 255..<512 { exp[i] = exp[i - 255] }
            for a in 1..<256 { for b in 1..<256 { product[a << 8 | b] = UInt8(exp[log[a] + log[b]]) } }
        }
    }
    private static let tables = Tables()
    static func mul(_ a: Int, _ b: Int) -> Int { Int(tables.product[a << 8 | b]) }
    static func inv(_ a: Int) -> Int { precondition(a != 0); return tables.exp[255 - tables.log[a]] }
    static func matrix(sources: Int, parities: Int) -> [[Int]] {
        precondition(sources > 0 && parities >= 0 && sources + parities <= 256)
        return (0..<parities).map { i in (0..<sources).map { j in inv(i ^ (parities + j)) } }
    }
    /// out ^= coefficient · unit over the first size bytes.
    private static func mulAdd(_ out: inout [UInt8], _ unit: [UInt8], _ coefficient: Int, _ size: Int) {
        let row = coefficient << 8
        for b in 0..<size { out[b] ^= tables.product[row | Int(unit[b])] }
    }
    static func encode(_ sources: [[UInt8]], parities: Int) -> [[UInt8]] {
        let m = matrix(sources: sources.count, parities: parities)
        let size = sources.map(\.count).max()!
        return (0..<parities).map { i in
            var out = [UInt8](repeating: 0, count: size)
            for j in sources.indices { mulAdd(&out, sources[j], m[i][j], sources[j].count) }
            return out
        }
    }
    /// Restores missing source units in place from any S of the S + F equal-length units.
    static func decode(_ units: inout [[UInt8]?], sources: Int, parities: Int) -> Bool {
        guard sources > 0, parities >= 0, sources + parities <= 256, units.count == sources + parities else { return false }
        let missing = (0..<sources).filter { units[$0] == nil }
        if missing.isEmpty { return true }
        let present = units.indices.filter { units[$0] != nil }
        guard present.count >= sources, let size = units[present[0]]?.count,
              present.allSatisfy({ units[$0]?.count == size }) else { return false }
        let c = matrix(sources: sources, parities: parities)
        let rows = Array(present.prefix(sources))
        let a = rows.map { index in index < sources ? (0..<sources).map { $0 == index ? 1 : 0 } : c[index - sources] }
        guard let inverse = invert(a) else { return false }
        for m in missing {
            var out = [UInt8](repeating: 0, count: size)
            for k in 0..<sources where inverse[m][k] != 0 { mulAdd(&out, units[rows[k]]!, inverse[m][k], size) }
            units[m] = out
        }
        return true
    }
    private static func invert(_ matrix: [[Int]]) -> [[Int]]? {
        let n = matrix.count
        var a = matrix
        var r = (0..<n).map { i in (0..<n).map { $0 == i ? 1 : 0 } }
        for col in 0..<n {
            guard let pivot = (col..<n).first(where: { a[$0][col] != 0 }) else { return nil }
            if pivot != col { a.swapAt(pivot, col); r.swapAt(pivot, col) }
            let inverse = inv(a[col][col])
            for k in 0..<n { a[col][k] = mul(a[col][k], inverse); r[col][k] = mul(r[col][k], inverse) }
            for row in 0..<n where row != col && a[row][col] != 0 {
                let factor = a[row][col]
                for k in 0..<n { a[row][k] ^= mul(factor, a[col][k]); r[row][k] ^= mul(factor, r[col][k]) }
            }
        }
        return r
    }
}
