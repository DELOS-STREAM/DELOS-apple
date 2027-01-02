import DelosData
import DelosInput
import Foundation
import Observation

/// A screen of the interface (`Screen` in DELOS for Android's `shell/ShellState.kt`, as far as the screens exist here).
public enum Screen: Hashable, Sendable {
    /// First run: the logo, the tagline and "Get started".
    case boot
    /// Creating a profile, or changing the current one's avatar and name ([editing]).
    case createProfile(editing: Bool)
    /// The start screen: the greeting, the profile chip and the PCs.
    case start
    /// The current profile and what can be done with it.
    case profile
    /// Pairing: the PCs found on the network, entering an address, searching again.
    case pair
    /// The PIN to type on the PC [hostID] while pairing with it waits; leaving it cancels the attempt.
    case pin(hostID: String)
    /// Pairing with the one-time [code] from the PC's web UI instead of a PIN shown here; leaving it cancels the attempt.
    case pairCode(hostID: String, code: OneTimeCode)
    /// A paired PC's library: its apps.
    case home(hostID: String)
    /// A stream of the app [appID] of the PC [hostID].
    case stream(hostID: String, appID: Int)
    /// A stream of the paired PlayStation console [consoleID].
    case playStationStream(consoleID: String)
    /// The PlayStation settings of a PS5 ([ps5]) or a PS4 (#180): the PlayStation tab's button asks which first.
    case playStationSettings(ps5: Bool)
    /// Internet play's PSN sign-in from the PlayStation settings: pairing's sign-in screen without the steps (Android's
    /// `Screen.PairPs(PsPairStep.InternetSignIn)`); back and a done sign-in return to the switch.
    case playStationInternetSignIn
    /// Adding a PlayStation from its settings: the find step the start screen's circle opens.
    case playStationPair
    #if DELOS_XBOX
    /// A page of the XBOX side: the sign-in, the account's consoles, a start that failed.
    case xbox(XboxStep)
    /// The XBOX stream settings and the account.
    case xboxSettings
    #if DELOS_XBOX_CLOUD
    /// The Game Pass games to play from the cloud.
    case xboxCloud
    #endif
    /// A stream of the XBOX side: [target] as ``XboxLauncher`` takes it, [name] what the player calls it.
    case xboxStream(target: String, name: String)
    #endif
    /// Settings: the tabs, the rows of the selected one and the help of the focused row.
    case settings
    /// The paired PCs and what can be done with each (Android's `Screen.Devices`).
    case devices
    /// Choosing the cover, wide cover, background and logo of the app [appID] of the PC [hostID] (`Screen.Artwork`).
    case artwork(hostID: String, appID: Int)
    /// The stream settings the app [appID] of the PC [hostID] overrides (`Screen.GameSettings`).
    case appSettings(hostID: String, appID: Int)
    /// The on-screen controls without a stream (`Screen.OscPreview`: Settings → Controls → Preview on-screen controls).
    case oscPreview
    /// The device, its displays and controllers, the diagnostic log and the vibration tests (`Screen.DebugInfo`: Settings → About
    /// → Debug info).
    case debugInfo
    /// The interface haptics trial of an iPhone's debug build (``HapticsTrial``: Settings → About → Interface haptics trial).
    case hapticsTrial
    /// The SteamGridDB key from a phone by a QR code (`Screen.PhoneKey`: Settings → Covers → Scan QR code).
    case phoneKey
    /// The uploaded log or the GitHub draft of [code] for the phone, on an Apple TV (`Screen.ReportCode`); back returns to where the
    /// report was started.
    case reportCode(ReportCode)
    /// The controls tutorial (`Screen.Tutorial`): after the first profile ([TutorialRun/first]), once for a player who saw an older
    /// tutorial ([TutorialRun/returning]: the app opens on it, with the welcome film first), or again from Settings → About
    /// ([TutorialRun/replay]: with the welcome film first, ending back where it was opened).
    case tutorial(run: TutorialRun)
    /// The device benchmark (owner, 2026-12-14; Android `Screen.DeviceBenchmark`, ShellState.kt:72-76): after the tutorial, at a
    /// start when this benchmark revision has not run yet, or from Settings. Continue and B go back.
    case deviceBenchmark
    /// The stream menu over a synthetic picture (``StreamMenuPreview``): a step of the interface test, never opened by the player.
    case streamMenuPreview
    /// What DELOS found on this device (Settings → About → Device details; Android `Screen.DeviceDetails`), the device benchmark's
    /// second slide as a page. OK and B go back to its row.
    case deviceDetails

    /// The start and the library offer the device benchmark at a start (Shell.kt:363 `Screen.Start || Screen.Home`).
    var offersDeviceBenchmark: Bool {
        switch self {
        case .start, .home: true
        default: false
        }
    }

    /// A PC's or a console's stream (on Android another activity, so nothing of the shell comes over it).
    var isStream: Bool {
        switch self {
        case .stream, .playStationStream: true
        #if DELOS_XBOX
        case .xboxStream: true
        #endif
        default: false
        }
    }

    /// What a stream lays over its picture, shown without one: on iPhone Duo it has the whole window, as a stream.
    var showsStreamPart: Bool { self == .oscPreview || self == .streamMenuPreview }

    var isTutorial: Bool {
        if case .tutorial = self { return true }
        return false
    }

    /// Full-screen experiences without the top bar and hint bar.
    var hidesChrome: Bool {
        switch self {
        case .boot, .stream, .playStationStream, .oscPreview, .tutorial, .deviceBenchmark, .streamMenuPreview: true
        #if DELOS_XBOX
        case .xboxStream: true
        #endif
        default: false
        }
    }

    /// The screens of the top navigation (Android's `Screen.main`): the library, Settings, Profile and Devices. They show
    /// the navigation in the status bar.
    var showsNavigation: Bool {
        switch self {
        case .home, .settings, .profile, .devices: true
        #if DELOS_XBOX_CLOUD
        case .xboxCloud: true
        #endif
        default: false
        }
    }

    /// The cloud's library shows its games' backgrounds under the XBOX side's own and has the whole of iPhone Duo's main area.
    var isXboxCloud: Bool {
        #if DELOS_XBOX_CLOUD
        self == .xboxCloud
        #else
        false
        #endif
    }

    /// Every screen with somewhere to go back to shows the arrow, the dashboard too: a finger or a pointer returns to the
    /// start screen with it (owner, 2026-11-29, Android `shell.screen.back`; a controller has B and the arrow hides for it).
    /// An in-screen page or search uses the universal back button to close its capture instead.
    func showsTopBarBack(canGoBack: Bool, capturingBack: Bool) -> Bool {
        capturingBack || canGoBack
    }

    /// The tallest thing this screen's status bar can show (L1, ``BarReach``; Android ShellState.kt `Screen.barReach`): the
    /// navigation and the PC on the main screens, the settings badge (PC and PlayStation settings), the start screen's mode pill;
    /// else the back button where the screen goes back ([canGoBack]: shown without a controller); else only the brand.
    func barReach(canGoBack: Bool) -> BarReach {
        if showsNavigation || self == .start { return .pills }
        if case .playStationSettings = self { return .pills }
        #if DELOS_XBOX
        if self == .xboxSettings { return .pills }
        #endif
        return canGoBack ? .back : .brand
    }

    /// The top bar's back button animates in and out here: on the dashboard it comes and goes only with game info.
    var animatesTopBarBack: Bool {
        if case .home = self { return true }
        return isXboxCloud
    }

    /// Settings, Profile and Devices take each other's place on the stack ([Navigator.openFromNavigation]).
    var replacesOnNavigation: Bool { self == .settings || self == .profile || self == .devices }

    /// Whether the left menu button opens the side menu here (Android's `Screen.sideMenu`: the main screens and the start
    /// screen).
    var hasSideMenu: Bool { showsNavigation && !isXboxCloud || self == .start }

    /// Whether the focused game's blurred background fills the screen behind this one (`heroShown = shell.screen == Screen.Home`
    /// of Android's `Shell.kt`): the library only. The app settings have their own blurred banner at the top and nothing else
    /// behind them; the library's background there was a second, tilting copy of the same art that faded out as the
    /// library went away.
    var showsGameBackground: Bool {
        if case .home = self { true } else { false }
    }
}

/// Where the interface is: a back stack of screens, each with its own ``FocusModel``, so going back returns to the item
/// that was focused. B (Escape, the Menu button of the Siri Remote) pops the top screen; at the root it does nothing
/// and the system handles it.
@MainActor
@Observable
public final class Navigator {
    /// A screen on the stack with the focus it keeps.
    public struct Entry {
        public let screen: Screen
        public let focus: FocusModel
    }

    public private(set) var stack: [Entry] {
        // Only the top screen's focus may move on by itself (``FocusModel/parked``)
        didSet {
            for (index, entry) in stack.enumerated() { entry.focus.parked = index != stack.count - 1 }
            rest(oldValue)
            if oldValue.last?.focus !== stack.last?.focus { screenChanged?() }
        }
    }
    /// Settings that were closed: they wait, with their focus, for the next opening (``KeptScreen``).
    private(set) var resting: Entry?
    /// How long the player has done nothing.
    @ObservationIgnored let playerRest = PlayerRest()

    /// Settings that left the stack rest while the screen shown lets them (``Screen/restsSettings``). On iPhone Duo they would take part in the
    /// other pages' ways between its poses (``DuoTravelScene/shell``).
    private func rest(_ before: [Entry]) {
        let left = before.last { $0.screen == .settings } ?? resting
        let rests = current.restsSettings && !stack.contains { $0.screen == .settings } && DuoDevice.shared.window == nil
        let next = rests ? left : nil
        next?.focus.parked = true
        if resting?.focus !== next?.focus { resting = next }
    }

    /// Settings nobody has opened yet rest as well: they are built ahead (``SettingsAhead``).
    func restSettings() {
        guard resting == nil, current.restsSettings, !stack.contains(where: { $0.screen == .settings }), DuoDevice.shared.window == nil else { return }
        let focus = FocusModel(initial: SettingsScreen.initialFocus)
        focus.parked = true
        resting = Entry(screen: .settings, focus: focus)
    }

    /// The Settings that rest go: they are another profile's, or the memory is short.
    func forgetResting() { resting = nil }

    /// Another screen is shown now. Set by the root that shows this navigator: SwiftUI makes the root's value anew whenever the app's body runs, with
    /// a navigator nobody shows.
    @ObservationIgnored var screenChanged: (@MainActor () -> Void)?
    /// The focus of a sheet or a list of values the screen shown has open (the library filter, the Artwork filter, Settings'
    /// search and pickers): while it is set the focus engine of tvOS keeps every other item, the top navigation's too, from
    /// taking the system focus (``ShellRouter/modalFocus``). Cleared when the screen changes.
    var screenModal: FocusModel?
    /// True while a text field is being typed in: the controller and the keyboard's arrows, Return and Escape belong to
    /// the field, not to the focus.
    public var isEditingText = false {
        didSet { if oldValue, !isEditingText { textEditingEnded = .now } }
    }
    @ObservationIgnored private var textEditingEnded = Date.distantPast
    /// An A or Return that is still being pressed when a screen changes belongs to the screen that is gone: until this
    /// time ``swallowsAccept(at:)`` is true (``armInputGate()``).
    @ObservationIgnored private var inputGateUntil = Date.distantPast
    /// How long after a screen change (and after a layer opens) an accept is ignored.
    static let inputGate: TimeInterval = 0.4

    /// Ignores `accept` for ``inputGate`` seconds: called after every navigation, and by whoever opens a layer.
    public func armInputGate(at now: Date = .now) {
        inputGateUntil = now.addingTimeInterval(Self.inputGate)
    }

    /// A text field has started or stopped being typed in. On tvOS this is not told: the system keyboard is a screen of its
    /// own that takes the remote and ends itself (Menu closes it without the app hearing of it), and a focused field is
    /// not a field being typed in, so the commands never belong to a field there.
    func textEditing(_ editing: Bool) {
        #if !os(tvOS)
        isEditingText = editing
        #endif
    }

    /// What the screen shown says about its buttons for the hint bar (adjust, reset), and who said it.
    var screenHints = ScreenHints() {
        didSet {
            let next = ScreenChrome(screenHints)
            if next != chrome { chrome = next }
            if settingsSearch != screenHints.settingsSearch { settingsSearch = screenHints.settingsSearch }
        }
    }
    /// Settings' search is open. Apart from ``chrome``: only the top bar follows it, not the whole root.
    private(set) var settingsSearch = false
    /// Something open inside the screen takes Back, so the arrow is there though the screen itself may have nowhere to go back to.
    var capturesBack: Bool { settingsSearch || chrome.overview || chrome.playStationPairing }
    /// What of ``screenHints`` the shell around the screen depends on: the root reads this, not the hints, which change with the focus.
    private(set) var chrome = ScreenChrome(ScreenHints())
    @ObservationIgnored private weak var hintsOwner: AnyObject?

    /// The screen [owner] says what its buttons do now.
    func setHints(_ hints: ScreenHints, from owner: AnyObject) {
        hintsOwner = owner
        if hints != screenHints { screenHints = hints }
    }

    /// The screen [owner] is gone: its hints go with it, unless the next screen has already said its own (a screen that is
    /// leaving is removed after the one that comes has appeared).
    func clearHints(of owner: AnyObject) {
        guard hintsOwner === owner else { return }
        hintsOwner = nil
        screenHints = ScreenHints()
    }

    /// While set, every controller and keyboard command goes here first; true: consumed (the stream screen owns the
    /// controller). Set with ``takeInput(_:capture:)``.
    @ObservationIgnored public var commandCapture: (@MainActor (MenuCommand) -> Bool)?
    /// The screen (its focus model, or the stream's controller) that installed ``commandCapture``.
    @ObservationIgnored private weak var inputOwner: AnyObject?

    /// [owner]'s screen takes the commands before the focus gets them. A screen that is left is removed after the next one
    /// appeared (the transition), so its release must not clear what the new screen has just installed: only the owner clears.
    func takeInput(_ owner: AnyObject, capture: @escaping @MainActor (MenuCommand) -> Bool) {
        inputOwner = owner
        commandCapture = capture
    }

    func owns(_ owner: AnyObject) -> Bool { inputOwner === owner }

    /// [owner]'s screen is gone: its capture and its hints go, unless another screen took them meanwhile.
    func releaseInput(_ owner: AnyObject) {
        clearHints(of: owner)
        guard inputOwner === owner else { return }
        inputOwner = nil
        commandCapture = nil
    }
    /// Ends the repeats of a held direction (``MenuInput/cancelRepeats()``); set by the screen that owns the input.
    @ObservationIgnored public var cancelRepeats: (@MainActor () -> Void)?
    /// How often the command being handled has repeated while its direction is held (0: a new press).
    @ObservationIgnored public internal(set) var commandRepeat = 0
    /// Whether the command being handled is the Siri Remote's Menu or Play/Pause (tvOS): not a button of a game
    /// controller, whose buttons the stream sends to the PC.
    @ObservationIgnored public internal(set) var commandFromRemote = false
    /// Whether the command being handled (an accept) is the keyboard's Return or Enter, not Space, A or a click: the library
    /// filter applies its choices with it.
    @ObservationIgnored public internal(set) var commandFromReturn = false
    /// Whether the command being handled (options) is a controller's X, not its right menu button or a key.
    @ObservationIgnored public internal(set) var commandFromX = false
    /// Whether the command being handled (back) is a tap of the status bar's arrow: it closes what is open or leaves, and moves no focus.
    @ObservationIgnored var commandFromArrow = false

    public init(root: Screen, focus: AnyHashable? = nil) {
        stack = [Entry(screen: root, focus: FocusModel(initial: focus))]
    }

    public var current: Screen { stack[stack.count - 1].screen }
    public var focus: FocusModel { stack[stack.count - 1].focus }
    public var canGoBack: Bool { stack.count > 1 }

    /// Opens [screen] above the current one, with the focus on [focus] (nil: the first item that appears).
    public func push(_ screen: Screen, focus: AnyHashable? = nil) {
        armInputGate()
        screenModal = nil
        stack.append(Entry(screen: screen, focus: FocusModel(initial: focus)))
    }

    /// Goes back one screen. False at the root.
    @discardableResult
    public func back() -> Bool {
        guard canGoBack else { return false }
        armInputGate()
        screenModal = nil
        stack.removeLast()
        return true
    }

    /// Replaces the whole stack with [screen] (the first run is over, or starts again).
    public func reset(to screen: Screen, focus: AnyHashable? = nil) {
        armInputGate()
        screenModal = nil
        stack = [Entry(screen: screen, focus: FocusModel(initial: focus))]
    }

    /// Back to the start screen with the focus it kept, and on to [screen] from there; without one on the stack it is made.
    func toStart(then screen: Screen? = nil, focus: AnyHashable? = nil) {
        armInputGate()
        screenModal = nil
        let start = stack.lastIndex { $0.screen == .start }.map { Array(stack[...$0]) } ?? [Entry(screen: .start, focus: FocusModel(initial: nil))]
        stack = start + (screen.map { [Entry(screen: $0, focus: FocusModel(initial: focus))] } ?? [])
    }

    /// Goes back to the [entries] the stack had before (the interface test ends): the same screens, each with its focus.
    func restore(_ entries: [Entry]) {
        guard !entries.isEmpty, entries.map({ ObjectIdentifier($0.focus) }) != stack.map({ ObjectIdentifier($0.focus) }) else { return }
        armInputGate()
        screenModal = nil
        stack = entries
    }

    /// Opens the library of the PC [hostID] above the start screen (from the start screen, or once pairing is done:
    /// B then returns to the start screen, not to the pairing screens).
    public func openHome(hostID: String) {
        if let start = stack.firstIndex(where: { $0.screen == .start }) {
            stack.removeSubrange((start + 1)...)
            stack[start].focus.focus(StartScreen.pcID(hostID))
        } else {
            stack = [Entry(screen: .start, focus: FocusModel(initial: StartScreen.pcID(hostID)))]
        }
        push(.home(hostID: hostID), focus: HomeScreen.initialFocus)
    }

    /// Opens a screen of the top navigation ([Screen.showsNavigation]). Settings, Profile and Devices take each other's
    /// place, so B returns to the screen below them (Android: their `back` is the library); the current one stays.
    public func openFromNavigation(_ screen: Screen, focus: AnyHashable? = nil) {
        guard current != screen else { return }
        if current.replacesOnNavigation, canGoBack { stack.removeLast() }
        if screen == .settings, focus == AnyHashable(SettingsScreen.initialFocus), let resting {
            armInputGate()
            screenModal = nil
            stack.append(resting)
        } else {
            push(screen, focus: focus)
        }
    }

    /// Drops the libraries of the PC [hostID] from the stack (the PC was removed or unpaired): what is below the screen
    /// shown must not lead back into a PC that is gone. The screen shown stays.
    public func dropLibrary(of hostID: String) {
        let top = stack.count - 1
        var index = 0
        stack.removeAll { entry in
            defer { index += 1 }
            if index == top { return false }
            if case .home(let id) = entry.screen { return id == hostID }
            return false
        }
    }

    /// Starts streaming the app [appID] of the PC [hostID].
    public func openStream(hostID: String, appID: Int) {
        push(.stream(hostID: hostID, appID: appID))
    }

    /// Return ends typing and is then delivered as a key press too: an A or Return within this time after the field
    /// let go of the keyboard is the same press and must not activate the focused item. The same holds for the time
    /// after a screen change or a layer opening (``armInputGate(at:)``): the press that is still down is not a new one.
    func swallowsAccept(at now: Date = .now) -> Bool {
        now.timeIntervalSince(textEditingEnded) < 0.3 || now < inputGateUntil
    }
}
