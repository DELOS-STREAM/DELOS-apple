import DelosInput

/// The stream menu's left-to-right tour (Android `StreamMenuTour.kt:13`).
enum StreamMenuTour {
    enum Kind: Equatable { case info, `try` }
    struct Step: Equatable {
        let item: BarItem
        let kind: Kind
    }

    static let chipNext = "next"
    static let chipBack = "back"
    static let chipEnd = "end"

    static func steps(_ tiles: [(BarItem, Bool)]) -> [Step] {
        tiles.map { Step(item: $0.0, kind: $0.1 ? .try : .info) }
    }

    static func key(_ command: MenuCommand, step: Step) -> TourKey {
        switch command {
        case .right: .next
        case .left: .back
        case .back: .end
        case .accept: step.kind == .try ? .try : .act
        default: .pass
        }
    }
}

enum TourKey: Equatable { case next, back, end, `try`, act, pass }

/// One opening from the saved step (Android `StreamMenuTour.kt:48`).
struct TourRun {
    let steps: [StreamMenuTour.Step]
    private(set) var index: Int
    private(set) var trying = false
    private(set) var ended: Bool

    init(steps: [StreamMenuTour.Step], start: Int) {
        self.steps = steps
        index = min(max(0, start), max(0, steps.count - 1))
        ended = steps.isEmpty
    }

    var step: StreamMenuTour.Step { steps[index] }

    mutating func next() {
        trying = false
        if index >= steps.count - 1 { ended = true } else { index += 1 }
    }

    mutating func back() {
        trying = false
        if index > 0 { index -= 1 }
    }

    mutating func end() { trying = false; ended = true }
    mutating func tried() { trying = true }
    mutating func pageClosed() { if trying { next() } }
}
