import Testing
@testable import DelosMedia

@Suite struct DecoderLoadTests {
    @Test func theDecoderIsBehindOnlyWhenFramesKeepWaiting() {
        var load = DecoderLoad()
        // A burst that is caught up within the patience, again and again
        for burst in 0..<10 {
            let start = Double(burst)
            for frame in 0..<48 {
                let behind = load.isBehind(waiting: 8, at: start + Double(frame) / 100)
                #expect(!behind)
            }
            let behind1 = load.isBehind(waiting: 1, at: start + 0.49)
            #expect(!behind1)
        }
        // Two waiting is a stream at the decoder's speed, for however long
        for frame in 0..<500 {
            let behind = load.isBehind(waiting: 2, at: 20 + Double(frame) / 100)
            #expect(!behind)
        }
        // Three or more for half a second
        let behind2 = load.isBehind(waiting: 3, at: 30)
        #expect(!behind2)
        let behind3 = load.isBehind(waiting: 12, at: 30.49)
        #expect(!behind3)
        let behind4 = load.isBehind(waiting: 16, at: 30.5)
        #expect(behind4)
    }
}
