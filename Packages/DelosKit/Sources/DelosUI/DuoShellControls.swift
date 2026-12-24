import DelosData
import DelosInput
import SwiftUI

#if os(iOS)
/// The clamshell's lower half outside a stream: DELOS Geranos drives DELOS itself through [input], as a controller does.
struct DuoShellControls: View {
    let input: MenuInput?
    let values: StreamSettings
    /// The profile's palette: the controls' pressed colour.
    let palette: Palette
    @State private var controls: GeranosControls?

    var body: some View {
        ZStack {
            if let controls {
                GeranosCanvas(controls: controls, palette: palette)
                GeranosTouchSurface(controls: controls)
            }
        }
        .onAppear {
            guard controls == nil else { return }
            var on = values
            on.set(.geranos, .bool(true))
            controls = GeranosControls(values: on)
        }
    }
}
#endif
