import SwiftUI

extension Duo {
    /// The backdrop's size on both displays, points: as wide as the opened device and as high as the closed one.
    static let backdropSize = CGSize(width: 951, height: 678)

    /// Where the background of DELOS lies, points of the window. Closed and open it is one rectangle hanging on the trailing top corner,
    /// which stays in the hand, so opening the device shows more of the same picture and moves nothing. Elsewhere it is the window.
    var backdrop: CGRect {
        guard rail != nil else { return window }
        let width = max(Self.backdropSize.width, window.width)
        return CGRect(x: window.width - width, y: 0, width: width, height: max(Self.backdropSize.height, window.height))
    }

    /// How far [rect] reaches past the area that has [stage]: ``column``, ``side`` or ``main``, or the window (a stream), which has nothing around it.
    func reach(_ rect: CGRect, from stage: Stage) -> EdgeInsets {
        func fills(_ area: CGRect) -> Bool {
            abs(stage.width * stage.scale - area.width) < 0.5 && abs(stage.height * stage.scale - area.height) < 0.5
        }
        let area = [main, column, side, layer].compactMap { $0 }.first(where: fills) ?? window
        return EdgeInsets(top: area.minY - rect.minY, leading: area.minX - rect.minX, bottom: rect.maxY - area.maxY, trailing: rect.maxX - area.maxX)
    }
}

extension Stage {
    /// The rail's width at the trailing edge of iPhone Duo's main area, stage pixels; 0 elsewhere.
    var railWidth: Double { duo == nil ? 0 : safe.trailing }
}

extension View {
    /// A scrim, or what else has to cover the whole window from inside iPhone Duo's main area. Nothing changes on any other device.
    func duoBleed() -> some View { modifier(DuoReach(backdrop: false)) }

    /// A background inside iPhone Duo's main area fills the window like the shell's (``Duo/backdrop``) and has the stage of that
    /// rectangle, so two of them lie exactly over each other. Nothing changes on any other device.
    func duoBackdrop() -> some View { modifier(DuoReach(backdrop: true)) }

    /// A film inside iPhone Duo's main area covers the whole window and has its stage.
    func duoFilm() -> some View { modifier(DuoFilm()) }

    /// Inside ``duoFilm()``: this part stays where the main area is.
    func duoFilmMain() -> some View { modifier(DuoFilmMain()) }
}

private struct DuoFilm: ViewModifier {
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        content.environment(\.stage, duo.map { $0.stage(in: $0.window) } ?? stage).duoBleed()
    }
}

private struct DuoFilmMain: ViewModifier {
    @Environment(\.duo) private var duo

    func body(content: Content) -> some View {
        let main = duo?.main ?? .zero, window = duo?.window ?? .zero
        content.padding(EdgeInsets(top: main.minY, leading: main.minX, bottom: window.maxY - main.maxY, trailing: window.maxX - main.maxX))
    }
}

private struct DuoReach: ViewModifier {
    let backdrop: Bool
    @Environment(\.duo) private var duo
    @Environment(\.streamDuo) private var stream
    @Environment(\.stage) private var stage

    func body(content: Content) -> some View {
        let rect = duo.map { backdrop ? $0.backdrop : $0.window }
        let reach = (backdrop ? nil : stream?.reach(from: stage)) ?? duo.flatMap { duo in rect.map { duo.reach($0, from: stage) } } ?? EdgeInsets()
        content
            .environment(\.stage, backdrop ? duo.flatMap { duo in rect.map { duo.stage(in: $0) } } ?? stage : stage)
            .padding(EdgeInsets(top: -reach.top, leading: -reach.leading, bottom: -reach.bottom, trailing: -reach.trailing))
    }
}
