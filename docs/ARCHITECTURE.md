# Architecture

## Purpose

How DELOS for Apple is divided into modules, which way they may depend on each other, and where each part of the app
belongs.

## Modules

The app target (`App/`) only starts the interface. All code is in the Swift package `Packages/DelosKit`:

| Module | Contents | May import SwiftUI |
|---|---|---|
| `DelosUI` | Design tokens, fonts, icons, shaders, components, the focus engine, the screens | Yes |
| `DelosData` | Stored data: hosts, profiles, settings, playtime, artwork, game metadata | No |
| `DelosHost` | Discovery, pairing, the HTTP(S) client of the host, the client identity, Wake-on-LAN | No |
| `DelosCore` | The C streaming core `delos-common-c` (C target `CDelosCommon`) and its Swift wrapper | No |
| `DelosMedia` | Video decoding and rendering, audio; Opus decoding (C target `COpus`) | No |
| `DelosInput` | Controllers, keyboard, touch, rumble, motion; on iPhone and iPad IOKit's calls through the C target `CDelosIOKit` (the connection to the [Kishi haptics driver](#kishi-haptics-driver)) | No |
| `DelosMercury` | The drops and the mesh of the [liquid focus border](#the-liquid-focus-border), pure numbers; optimized in Debug builds too | No |
| `DelosShelf` | The recent games of the Apple TV Top Shelf, shared with the Top Shelf extension (Foundation only) | No |

Modules that are still empty contain one file that names their phase.

```mermaid
graph LR
  App --> DelosUI
  DelosUI --> DelosData
  DelosUI --> DelosInput
  DelosUI --> DelosMedia
  DelosData --> DelosHost
  DelosData --> DelosMedia
  DelosHost --> DelosCore
  DelosMedia --> DelosCore
  DelosMedia --> COpus
  DelosCore --> CDelosCommon
  CDelosCommon --> OpenSSL
  DelosInput --> DelosCore
  DelosInput --> CDelosIOKit
  DelosUI --> DelosMercury
  DelosUI --> DelosShelf
  TopShelf --> DelosShelf
```

`DelosPlayStation` (PlayStation Remote Play, LAN and internet) is described in [PLAYSTATION.md](PLAYSTATION.md), `DelosXbox` (XBOX console and
cloud play, in development and in no release) in [XBOX.md](XBOX.md).

Every module is compiled in the Swift 6 language mode with warnings as errors.

## The stage

Sizes in the specification of DELOS for Android are pixels of a 1920 × 1080 stage. `Stage` is the port of Android's
`StagePlanner` (docs/DESIGN_SYSTEM.md L14 of DELOS for Android): it scales the stage to the window by the axis with less
room (the other axis gets more stage pixels). Where the panel's real size is known (`StageSizing.mmPerPoint`: an iPhone
or an iPad), one stage pixel has the physical size it has on the AYN Odin 2 Portal, where DELOS was designed (1920 ×
1080 at 318.976 ppi, `Stage.referenceMmPerPixel`); a window with more room grows it up to 120 % of that
(`Stage.maxPhysical`), and the stage is never smaller than 1080 × 720 stage pixels (`minStageWidth`, `minStageHeight`;
the smallest supported display is 4 in at 4:3, where text is 86 % of the Odin's). An iPhone 16 in landscape (852 × 393
points) is therefore a compact 1790 × 825 stage, an iPad 11 a 2405 × 1680 one. Apple TV, a Mac and the iPhone and iPad
app on a Mac have no known size and keep the point rule: one stage pixel is never smaller than 0.43 points. The Mac
takes 84 % of the window's fit (`StageSizing.macFitShare`), the iPad Pro 13-inch's density, so a 1920 × 1080-point screen (a
4K TV) is a 2286 × 1286 stage with the iPad's layouts (owner, 2026-12-20). Apple TV takes 68.4 % (`StageSizing.tvFitShare`):
a 2807 × 1579 stage, so every screen has its tablet layout with all of its information (owner, 2026-12-24). Android's TV takes
80 %, 2400 × 1350 drawn to the screen's edges; Apple TV keeps its title-safe area, and the same layout stands inside it, with
everything 14 % smaller than there. `HomeStandardInfoTests` lays Home's right column out on that stage.

`PanelSize` gives the size of a point: Apple publishes no API for a panel's size, so it comes from the panel's published
density by model identifier (`SIMULATOR_MODEL_IDENTIFIER` on a simulator) and the screen's `nativeScale` (Display Zoom
draws a point at more pixels):

| Panel | ppi | Models |
|---|---|---|
| iPhone @3x, 5.4 in | 476 | 12 mini, 13 mini |
| iPhone @3x | 458 | XS, XS Max, 11 Pro, 11 Pro Max, 12 Pro Max, 13 Pro Max, 14 Plus |
| iPhone @3x | 460 | every other, and an @3x model the table does not name yet |
| iPhone @2x, iPad mini | 326 | XR, 11, SE; iPad mini 5th and 6th generation, A17 Pro |
| iPad | 264 | every other |

Android's believability checks for a vendor's reported density have nothing to check here; the 13-inch iPad Pro (13.03
in by its pixels) counts as held in the hands.

`StageShape` (wide, standard, tall, compact) names the layout family, and `Stage.safe` holds the safe area in stage
pixels: the window fills the screen, and content anchored to an edge keeps clear of the safe area itself. Views read the
stage from the environment and write sizes as `stage.px(26)`; text as `stage.tpx(26)`, which keeps the platform's
smallest text (`Stage.minimumText`): 11 points on iPhone, iPad and the Mac whatever the interface scale, at most 26 stage pixels
(`Stage.smallestText(scale:)`; a player on an iPhone Duo found the text "teeny tiny", 2026-12-24; Android L18), Apple TV's own there. A layout
counts the size that is drawn (`Stage.textStagePx`), never the design's constant: the stream menu's labels and pills, the popover's help,
the badges, the start screen (`StartFit`). Where the raised size has no room the box keeps its design: the capitals over the streaming
time fill their line and rise over it (`Eyebrow`). The statistics, the glyphs in a button's disc, the full
keyboard's legends and the on-screen controls keep their own sizes. Only a font size goes into `tpx`: a line's or a letter's spacing is a share of
it (`stage.tpx(24) * 0.45`, never `stage.tpx(24 * 0.45)`, which that floor raises to a whole letter's height).

The interface scale (Settings → Appearance → Interface scale: Automatic or 80 to 120 % in steps of 5, `InterfaceSize`,
stored as `ui_interface_size`; the old `ui_scale` is dropped, not migrated) scales the whole stage: a larger interface is
a larger stage pixel and so fewer stage pixels, and every layout takes the variant its stage has room for. The status and
hint bars are zoomed as a whole by 1.15 (`BarZoom`, `ZoomedBar`, the prototype's CSS zoom): `Stage.zoomed(by:)` makes
one stage pixel larger and the stage as much narrower and lower, so a bar keeps its proportions and has as many stage
pixels across as it really has room for; the content area (`ScreenInsets`, `StatusBarLayout.edge(safe:)`) counts the
zoomed bars.

### iPhone Duo

iPhone Duo has a layout of its own, built from the window it reports; every other device has none (`Environment(\.duo)` is nil) and is
laid out as before. The rules of its look are in DELOS for Android's `docs/DESIGN_SYSTEM.md`, "iPhone Duo"; how to build a new screen for it is in
[IPHONE_DUO.md](IPHONE_DUO.md).

- **What it is.** `DuoProbe` reports the window's size, safe area, fold and camera (`UIView.reservedRegions`, iOS 27.1) to `DuoDevice`. A phone's
  window whose shorter side is over `OrientationRule.largestPhoneSide` is iPhone Duo's, unless the system says the device has no hinge or the
  window is on a monitor. The hinge's angle is not used: its interaction says when to ask for the fold again and when the device is fully open.
- **Opening** (`DuoUnfold`, measured on iOS 27.2). The window becomes the inner display's while the hinge is still between 90 and 164 degrees, with a slow
  hand for a second and back, and iOS blurs the moving half itself. So until the hinge is `fullyOpen` or the fold becomes active (it rests partly open)
  the closed picture stands unchanged on the trailing half (`Duo.unfolded` false). `DelosRoot` then waits `DuoMotion.hold` (320 ms) and unfolds in one
  animation (`DuoMotion.unfold`, 880 ms). A hinge that rests for 1.5 s while iOS calls it neither open nor bent counts as open, so the picture never
  stays held for ever. A stream is laid out for the whole window at once, without the hold. Closing keeps the unfolded layout until the window is the outer display's, which is shown at once.
- **Poses** (`DuoPose`): closed, tent (the outer display on its side: DELOS's ordinary landscape), open, book, clamshell and tall. Where and
  what everything is comes from `Duo`: `main` is the whole interface (held: the closed display's 466 × 669 points at the trailing edge; unfolded: the
  window), `column` where a screen stands (unfolded the leading half, in the clamshell the half above the fold), `side` its panel (between the fold and
  the rail, or below the fold). `DelosRoot` gives a screen its column (`duoColumn`), the library the whole of `main`, and is the only place that turns a
  pose into a layout. One stage scale in every pose; the interface scale does not count, its row is hidden.
- **Motion.** The library's row is scaled as a whole (`DuoRowGlide`) about the cover it holds, and `DuoGapGlide` brings the covers beside it from their old
  distance, all in the pose's one animation. The row's content has its new length at once, so the last cover rests at the new end from the first frame.
  What does not grow with a cover (badges, the hint, the ring, a placeholder title's distance from the hint) is scaled against the row (`CoverTurn`): the
  turn starts in a change of its own, without an animation, and settles in the next, because the change that brings the new covers has none. No cover
  dissolves at the row's edges meanwhile (`RowSpots.rest`), for its place there is not where it is drawn.
  The game's name or logo is laid out at its new size at once and scaled there from the old one (`HomeDuoNameGlide`). The streaming time and the badges keep
  their views, so they travel; only what the narrower column has no room for comes and goes. A description whose lines fit the closed display's width in the
  wide column too keeps them and travels; a longer one breaks its lines anew and cross-fades, with the lines it came in with (`KeepsLines`). `side` and the
  library's boxes fade in at the end (`DuoMotion.side`). `DuoDevice.settling` lasts 1.5 s from a change of the pose; another screen ends it, which only the
  navigator that is shown reports (`Navigator.screenChanged`).
- **From one layout to another.** `DuoChange.plan` alone decides what a report of the window does, and `DelosRoot` does it: `set` (the layout is there at
  once: the first report, no layout, or an upright or a stream's layout in place of the held picture), `glide` (in by `DuoMotion.path(from:to:)`,
  which is none towards the outer display) or `hold` (the closed picture first, then the glide). With reduced motion the picture fades out, changes and
  fades in.
  - **Elements travel** (`DuoTravel.swift`): Game info, the start screen, the PCs, pairing with a PC and a console, the profile, the profile's making, the
    page around a code, the device's details, Artwork, every settings list, the device benchmark, the tutorial but its film, dialogs and the side menu are scenes (`duoTravels(_:part:)`; the screen and its
    panel are one, `DuoTravelScene.shell`, a layer has its own). A scene's new layout is there at
    once, without an animation, and each element with an id (`duoTravel(_:)`) is drawn where it stood and moves to its new place with one clock
    (`DuoTravel`, the movement's curve), also from the page into the panel and back, and from a scrolled page: the page is scrolled for the new pose in the
    first frame (`OverviewDuoOpening`). The view that moves is the real one. The clock starts with the first frame shown and steps at most a thirtieth of a
    second, so the slow first layout swallows nothing of the movement. Only the elements are drawn again on the way; nothing is laid out again but a picture
    or a card's surface that grows (`DuoSized`, `DuoSurface`).
  - What an element looks like is its `look` (a text's lines). With another one the old look moves along and fades over the first 40 % of the way, and
    the new one comes between 30 and 70 % (`DuoLeaving` draws the old one from the view as it was). A text's size changes on the way (`size`). An element that
    only one of the layouts has, or shows (`DuoCut`: the part of the window a scroll view is seen in), fades where it is: away before a travelling element
    comes over it, in once the last has passed.
  - Of two elements whose paths cross the farther traveller is not seen while they meet (`DuoWays.crossing`); two that both step back for a third one do so
    for each other, too. `pair` names the element whose stepping back this one shares (a label its circle's), `yields` one that steps back for every other
    (what is known about an image, for the image). An element in an element is a part of it.
  - **The pin.** What places a scene (`duoPlaced`, `DuoColumn`, `DuoLayer`) glides, and says in `duoPlace` where the scene begins in the window in the new
    layout. While something travels `DuoTravels` holds the scene there, so an element's way is its own alone. Therefore a scene fills its place, its content at
    the top leading corner, and is one `geometryGroup()`: a view that is new has no old place to glide from, and would stand beside the rest by as much as
    the parent has still to go. `DuoLeaving` lays the old looks out from `duoPlace`.
  - **Scroll views** in a scene are rooms (`DuoRoom`). An element's place is known in the content, the content's in the scroll view, the scroll view's in the
    window: in a scroll view's content nothing reports what moves around it (a screen that comes in). `scrollEdgeFade(…, room:)` tells what is seen
    (`duoRoomWindow`) and opens its mask from the old part to the new one on the way (`DuoRoomGate`), and the items' dissolve is off, whose layers would cut
    what comes from outside of its item. Such a scroll view needs `scrollClipDisabled`. Game info's page has a mask of its own (`DuoRoomEdge`).
    A row that scrolls sideways (the circles) moves whole, its faded ends with it (`DuoCut.moving`), and what was scrolled out of sight stays unseen.
  - **An old look** is drawn from the content as the element's body had it last (`DuoOwner.picture`), kept as the movement starts. `duoTravel` therefore stands
    on a view, never on the `content` of a view modifier, which draws nothing elsewhere. A removal's own fade in a scene would show the view at the new
    layout's place: `duoFade(in:out:travels:)` ends it at once.
  - `.animation(_:body:)` and a transition's animation drive the place of what is in them too: in a scene they are nil while something travels
    (`DuoTravel.travelling`). Appearing by a pose is the scene's; what comes later (a game's details) fades by `duoEnters(_:)`.
  - What is drawn larger by something around it (a focused card's lift) has that in its place (`DuoStand.zoom`). What follows an element without being
    a part of it asks where that is now (`DuoTravelScene.drawn(_:rest:place:)`): the glow around the tutorial's cards, the edge its lit stage cuts at.
    An element that neither layout shows is not drawn on the way: the part it lies outside of comes past there.
  - A focus ring of its own layer follows the element's frame as drawn, which `onGeometryChange` reports on the way; the frame of an item for a scroll is the
    one it comes to rest in (`DuoTravelScene.rest(_:)`).
  - The rest glides by its layout: the library, the shell's bars, context menus and toasts. A size measured on the way is set through `DuoMotion.glide` there;
    without it the element jumps to its new size in one frame.
  - A settings list is another view in each arrangement (`duoSwap()`: with the help in the focused row or in the panel, or with the dock). The next one takes
    the place at once, on its focused row (`SettingsListScroll`), and each row's icon, name, value, control and badges are elements of their own
    (`SettingRow.element(_:)`), as are the plate, the tabs and the help. It starts with the rows that the display has room for (`PacedRows.seen`).
  - A list with an anchor brings its focused item to its line once the item is laid out and at rest (`FocusReveal.settle`), so every pose rests where a
    fresh start does. A row whose gaps change with the pose is put there with the next frame (`FocusScroll`): folded, nothing travels that would hide a glide.
- **The focus** stays on its item through every change of the pose. An item that is drawn anew leaves and registers again; `FocusModel.unregister` waits
  for it while `DuoDevice.settling`. A variant of `ViewThatFits` keeps its state while another one is shown and comes back with the frame it had, which no
  geometry change reports: `FocusItem` then registers that frame again as it appears.
- **Context menus unfolded** (`DuoMenuPlacement`): beside, over or under the element, clear of its focus ring; where no side has the room, on the other
  side of the fold (`Duo.menuRoom(anchor:rows:)`).
- **The settings' focus plate** (`SettingsFocusPlate`) lives outside its row and comes in with it by itself, at the time the row's entrance names
  (`SettingsPlateEntrance`, `EntrancePresentation.starts`). A plate drawn in the row's fading layer was dark until the layer was gone: Liquid Glass sees no
  background there (owner, 2026-12-30). `EntrancePresentation.whenFinished` tells it the end; observing `active` alone sometimes missed it. On iPhone Duo the plate is a plain fill (`RowPlateFill`): Liquid Glass inside
  a list with dissolving edges can show its raw colours.
- **The focused row that opens** (`rowCarriesHelp`: Settings, an app's settings, PlayStation settings; `DuoRows`). The plate, the row that opens, the
  one that closes, the rows that make room and the list's scroll are one movement: 520 ms on `SettingsPlateGeometry.opening`, which never overshoots.
  - The plate is laid out with the rows (`DuoRowsLayout`), so SwiftUI moves it as one more of them. It must not glide to a row's anchor: an anchor is
    where the row is in this frame, so in a list whose rows move, a glide to it began anew in every frame, stood still and then flew past.
  - The same layout works out the scroll and takes the rows that much further up. `SettingsListTravel` then moves the scroll view at once and the rows back
    by as much, which is not seen, whenever it happens. An animation of the scroll's own started a few frames after the rows' in quick presses.
  - A row's text moves with its row (`geometryGroup`), is cut at the row's height of the moment and fades in after 200 ms, when the plate stands around it.
  - The press's spring moves its scale only (`PressLook`, `FocusLift`): around the whole row it opened a tapped row on its own 120 ms.
  - The pointer's move and the player's own scroll leave the list where it is; the next move of the focus is judged from there.
  - The rows keep their dissolve's layer (`dissolveStays`): a row whose effect was switched on was not drawn for two or three frames.
- **Bars.** Closed, open and in the book the navigation, the clock and the screen's own actions (`duoRailActions`) are in the vertical `DuoRail`
  at the trailing edge, under the camera; in the other poses the ordinary top bar is back. The background is one rectangle on the trailing
  top corner (`Duo.backdrop`), and scrims inside `main` use `duoBleed()`. The side menu stands at the leading edge, in the clamshell above the fold (`Duo.menu`).
- **The library** (`HomeDuoLayout`): closed a column; unfolded a dashboard, the words over the fold's leading side, `HomeDuoBoxes` (picture, how long, when it
  came out) over the other, one row under both; upright and in the clamshell one layout, words above the fold and covers below. Up from a cover leads to the
  picture, from there to the rail.
  - Every cover keeps its ratio in every pose, the wide first one 988:450 and the others 2:3 (`CoverGeometry`). The width decides the row's height: closed and
    upright the wide cover with its ring is as wide as the content, open it ends before the fold, flat and bent alike. A library without descriptions has a
    higher row (420) while the display is flat.
  - Flat the fold does not exist for the row. Partly open no cover rests on it, its focus ring counted (`CoverGeometry.fold`); the words and the boxes do
    not move. `CoverRow` has the row's rests: the covers keep their places in the content, and those after the fold are drawn further on (`ScrollSpot.shift`,
    an offset). Between two rests that way follows the scroll and has the row's own speed at both, so a cover crosses the fold in one movement, whether a
    focus step, the trip round the row or a finger moves it. A finger's scroll ends at the nearest rest (`CoverRowRest`). The row ends with as many covers
    after the fold as fit there whole. A cover's focus frame is where it will rest (`ScrollSpot.restShift`), so its menu and the overview's flight find it.
  - No other row needs this: every other screen stands in `column` or `side`, its rows end there, and what lies over the interface has one side of the fold.
  - Without covers (loading, offline, no games, nothing past the filter) the message stands on one side of an active fold and the profile's panel
    (`ProfileDuoSide`: time and stream settings) on the other, without a paired PC the ways to pair one (`PairDuoSide`). No half stays empty (design system, D14).
  - Closed, the room above the row goes to the description (up to six lines, as many as the text needs) and the title (`HomeDuoLayout.block`).
  - A chip on a narrow cover shows its icon alone where its words do not fit (`HomeDuoChips`); in another pose the two cross-fade (`DuoChipFade`).
- **The welcome film** (`WelcomeIntro`, `WelcomeLayout.swift`). The ring stands in the middle of the whole display (`Duo.filmCenter`) in every pose, over
  the fold too, as nothing is to be read or touched yet; dust, curtain and wave start there and stay there. Behind the wave's front
  (`IntroTimeline.settle`) the ring glides to its place and the words rise under it. The end uses both halves of the inner display
  (`Duo.welcome`): open flat and in the book the brand on the leading half and the poses with Continue on the trailing one, upright and in the clamshell
  above and below the fold. Flat and bent are one layout, so bending moves nothing; turning and opening glide. The outer display keeps the one centred
  column. `WelcomePlaces` is the geometry of every device's welcome, and Continue is the same focus item (`begin`) in all of them. The lit pose starts with
  the one the device is in and changes every 1.8 s; with reduced motion it stays and nothing glides.
- **The panels.** `DuoSide` picks the panel of the screen in front. No half is empty in the book and the clamshell (design system, D14): the
  tutorial's end keeps its lessons there, all of them checked. What a stream lays over its picture and is shown without one (the preview of the on-screen
  controls, the interface test's stream menu: `Screen.showsStreamPart`) has the whole window, divided as in a stream.
- **The stream** has the whole window and divides it itself (`StreamDuo`): closed and tall, the whole picture with the controls below it; open, book
  and tent, the picture over the window; clamshell, the picture on the whole upper half, down to the middle of the fold (`StreamDuo.upperHalf`), and DELOS Geranos below, or without touch controls the menu's
  row; only what is touched or read keeps clear of the fold. The controls' room has a touch view of its own, so its fingers never reach the picture. A fold releases held controls once.
- **The stream menu** is the dock of every other device, one scrolling row (`StreamMenu`), in `StreamDuo.menu`: the window, in the book the half
  under the hand and in the clamshell the lower half, so no tile, page or hint is in the active fold. Its pages open over their tile as elsewhere; the
  clamshell's half is too low for that, so there a page stands in the middle over the tiles, which fade, and under the statistics, and a hint of the
  menu's tour takes the statistics' place, never the picture's. On a narrow part the Screenshot
  button stands under the game's name, beside the hints; in the clamshell it is round, the mirror of the menu's button. A value's popup stands at its
  row in every pose. Over the number pad in the clamshell it is the value's field alone (`RowPopoverLayout.fieldAlone`).
- **The clamshell's statistics** (`StreamDuoStrip`) are the overlay itself (`StreamStatsOverlay`: its readings, look and size), never on the picture. A strip
  stands between the two round buttons under the fold: the pinned readings, for Compact alone, for Full with as many of the others as fit, the most
  important first, in three columns over the tiles. With DELOS Geranos, a page or the full keyboard on that half Full is two lines, the second one running. It keeps 24 stage px from every
  control that shows (`GeranosControls.places`, the open drawer's too): it goes to the topmost row with room, Full gives way to Compact and Compact to
  fewer readings; the gaps between the readings shrink before one leaves, and a size over 100 % gets its room from the last pinned reading,
  while Full's text grows only as far as the readings' names have room. The menu's round button has the half's top left corner.
  With Compact DELOS Geranos makes room for it here too: the strip and the button have the row under the fold, the controls stand under it.
  With Full the button stands on the middle of Geranos' top row while that shows, and with the gamepad layout right of LT (`StreamDuoStrip.button(beside:row:)`):
  the controls keep the layout they have on every screen, and the button glides back to the corner when the menu or the keyboard takes their place (L19).
  On the open display and in the book DELOS Geranos, while it shows (`GeranosControls.shownPlaces`), lies on the picture
  (`StreamDuo.controlsOnPicture`): there Full is the same strip in two lines between its controls and beside an active fold, and lets every finger through. The controls move for Compact only, which hangs from the top edge as without them (design system, L19).
  The strip glides between its places in one pose. In another pose, and where controls take its row (`displaced`), the statistics fade out at the
  old place, plate and text as one, and in at the new one once the picture has all but arrived and the controls have gone (`StatsSpot`).
- **The picture and the pose.** The stream's drawable gets its new size after the layer's frame is committed (`MetalRenderer.resize`): a picture is presented at
  once and the frame with the layout, so a new one would stand in the old frame, small or stretched. Between tall and the clamshell the finished view is
  moved from the old place to the new one (`PictureWay`), never resized on the way. There and closed the renderer's layer is the picture's own
  rectangle on whole pixels (`VideoSurface.picture`), not the video view, so the last picture fills the new place until the next one comes; with
  Ambient mode, which draws around the picture, it is the whole view. There the view only moves and its picture takes the new size with the next
  frame: scaled on the way, the last picture would be smaller than both. The menu's focused tile stays in the middle of the
  row: the row scrolls with the picture's own movement (`FocusReveal.middle`, `ScrollGlide.turn`). The game's name with the hints, the help under the tiles
  where its width changes, a value's popup and the tour's hint are gone at once and come back in their place (`DuoReturns`). Where a pose comes at once
  (`DuoMotion.cuts`: the outer display turns, reduced motion) no view of the stream animates its own way, so the system turns one picture.
- **The display is turned** (closed and tent, and in a stream open and tall: `DuoDevice.turnsWhole(to:)`). The new layout is made in the layout pass of
  the turned window itself: a turn of the run loop later UIKit has committed the first frame, with the picture in the new place and the menu in
  the old one. Until that turn ends UIKit's animations are off (`DuoProbe`), for inside its turn it would move every view from the old
  layout to the new one, each its own way. The drawable's new size waits for the commit (a run loop observer after Core Animation's); the main queue
  may be served before it. DELOS's own screens on the inner display turn as they are, and travel once turned.
- **Text keyboard** (`DuoKeyboard`): in `main` closed and open, two halves clear of the fold in the book, the lower half in the clamshell. As the device
  opens, iOS takes its keyboard from one display to the other and reports none for a moment: a dialog that is being typed in keeps the button hidden that
  steps out for the keyboard.
- **Orientation.** Portrait is allowed on iPhone Duo's displays only (`OrientationRule`, asked again after every fold). `UIRequiresFullScreen` is set for
  iPad alone: on iPhone it left the app in a narrow band of the opened device.
- **The display.** `UIScreen.main` kept the outer display's size while the app was on the inner one (iOS 27.2
  simulator). `AppScene` (DelosMedia) is the app's own foreground window scene; the stream's display size
  (`StreamDevice.current`, the stream view's `DisplayInfo`) is the window in pixels (`WindowPixels`), in landscape also while it is upright, and the refresh
  rate, HDR headroom, brightness, diagnostics and keyboard frames come from the screen the window is on.
- **Automatic resolution** is the HD class in the window's shape at the stream's start: 1280 × 880 folded, 1280 × 900
  unfolded. Settings and an app's settings show the value for the display the app is on now and follow a fold.
- **Native resolution** is the display's own size with even sides: 2034 × 1398 folded, 2852 × 2006 unfolded
  ([Settings](#settings), `StreamResolution.even`). Until 1.7.3 the stream asked for 2853 × 2007: the PC's encoder often
  does not start at an odd size, no picture came and the stream ended with "This device couldn't start the video decoder" (a player,
  2026-12-24). The one pixel left over stays black: the picture is drawn pixel for pixel, never stretched by it
  (`PictureGeometry.oddSide`). The native size of the other display becomes the closest size of this one when Settings opens.
- **The stream menu's swipe** starts at the very edge on both displays ([The stream menu](#the-stream-menu)).
- **A fold during a stream** keeps the stream's resolution and codec (the PC is not asked again). The stream view lays
  out again: `MetalRenderer.resize` sets the new drawable size, and every pass sizes itself from the drawable each
  frame, so DELOS Pearl's textures, DELOS Tide's ring and the upscaler's textures are made again at the new output
  size, and the picture is fitted with the scale mode (Fit: whole, centred, thin bars on the axis that differs, about
  2 % of the height). Touches are measured against the new size (`onLayout`). The brightness set in the stream menu
  is given back to each display that had it changed.
- **System bars.** DELOS draws its own bars; the one system navigation bar (PSN sign-in) has an icon on its Cancel
  button, which iPhone Duo needs to show an item in a vertical bar.

Checked in the iPhone Duo simulator (iOS 27.2) in every pose, light and dark. Not checked: the device itself, a real stream on it, and whether the
motion sensors' axes differ between the two halves.

## The status bar

`TopBar` (`StatusBar` of DELOS for Android, `StatusBar.swift`) is on every screen but the stream: the brand at the top
left (the start screen leaves it out for the profile chip; on iPhone and iPad the back button comes first), on the
screens of the top navigation the connected PC in a glass pill beside it (green dot while online) and `TopNav` in the
middle, and at the right Wi-Fi, the battery with its percentage and the clock, in a 104 px bar 72 px from the sides.

| Part | Source | Shown |
|---|---|---|
| Wi-Fi | `NWPathMonitor` (`DeviceStatus`) | Wi-Fi while the default network is a satisfied Wi-Fi path, else Wi-Fi off (cellular and Ethernet too, as on Android). iOS gives apps no signal strength, so there are no bars |
| Battery | `UIDevice` battery monitoring; on the Mac IOKit's power sources | The iOS-style battery of Android's `BatteryIndicator`: filled green to the level, red at 20 % and below while not charging, a bolt and a pulse while charging (a Mac on the charger shows the bolt); none where the level is unknown (simulators, Apple TV, a Mac without a battery) |
| Clock | `StatusClock`, every minute | The `Hm` or `hm` pattern of the app's locale (the narrow space before AM / PM becomes a space); Settings → Appearance → Clock: System follows the device's 24-Hour Time (the locale's hour cycle), 12-hour, 24-hour |

A compact stage gets `CompactStatusBar`: 56 px navigation buttons, the PC only as its dot with the PC glyph (the name
is its accessibility label), no wordmark under 1280 bar pixels, and `StatusBarLayout.fit` (Android's `fitStatusBar`)
places the navigation on the bar's middle while 24 px stay to both clusters, else in the middle of the free space,
tightening the inner gaps and last dropping the battery's percentage when even that is too narrow. The clusters are
measured by hidden copies.

## Focus

On iPhone, iPad and Mac every screen that can go back shows a back button at the top left: a touch or mouse user has no
B button, and neither OS has a system back (Android's system back covers this there; on the Mac Escape also goes back).


On tvOS the system focus engine moves the focus. On iPhone, iPad and Mac a game controller does not drive SwiftUI's
focus, so `MenuInput` (DelosInput) turns the D-pad, the left stick, A, B, X, Y, L1, R1, the left menu button (View,
Select, Create: `buttonOptions`), the right menu button (Menu, Start, Options: `buttonMenu`) and the arrow, Return,
Escape and menu keys into commands, and `FocusModel` (DelosUI) moves the focus
to the best item in the pressed direction (`FocusGeometry`, Android's `RowFirst` finder: a candidate lies beyond the current
item by its far edge, one in the beam, that is overlapping it on the other axis, beats any that is not (`beamBeats`, with the
same ahead and far tests), and the weight `13 * major² + minor²` decides, sideways as well; there is no extra cone of its own).
A row's start is measured at the scroll viewport's clip, so a row partly scrolled out of view starts at its visible edge, and
grid items do not count as an ordinary row. Up and Down remember the item they left: reversing the direction returns to
it (Android `RowNavigation`). A focus on an item that is not there (a library that is still loading
or has no games) falls to the first item in reading order (`FocusModel.focusFirstItem`), never to an arbitrary one. A direction held down repeats as a held key does on
Android (after 500 ms, every 50 ms), of which `HoldPace` lets one through every 150 ms (owner, 2026-12-24, Android
`ui/HoldPace.kt`: twenty covers a second are more than anybody reads); a press of its own is never dropped, and a held Left or
Right on a slider gets every repeat (`View.sliderHold(_:)`). The handler gets the number of the repeat among all of them
(`Navigator.commandRepeat`), which the settings use to speed up a slider, as fast as before, and to stop a held Up at the first
row. While a direction repeats `HoldPace.holding` is true, and Home waits for the release or the end of the row ([The library row](#the-library-row)).
`FocusItem` wraps a view for both engines. It registers its frame when the frame changes and refreshes its action, cue,
menu and `moves` at every drawing (`FocusModel.refresh`), so A runs what the item shows now (a settings switch flips the
value it shows, a row switched on by another one takes A). A modifier around a `FocusItem` must not come and go with the
item's state: the item would be replaced, and the old item's leaving removes the new one's registration, which takes it
out of the D-pad.
A `FocusItem` can name where a direction leads instead of the nearest item (`moves`): the avatar grid continues a
row's end in the next row. Items can form a restoring group (`FocusModel.restoreFocus(in:items:)`): a move that enters the
group from outside lands on the group's item that had the focus last instead of the nearest one, so Down from the top
navigation returns to the cover the focus went up from (on tvOS the system's move into the group is redirected the same way).
Its `tap` is what a touch does when it is not what A does; it gets whether the item had the focus
before the tap (a settings row's first tap only focuses it, the second changes it, `RowTouch`); a tap always focuses the item
first. `focusingOnFirstTap()` gives an item without its own `tap` the same rule with A's action: the library's covers, whose
first tap only focuses the game (its background, info and chips follow) and whose second starts or resumes it; a pointer's
click activates at once, as its hover has focused the item (`ItemTouch.of`). The top navigation and the other buttons act on
the first tap.

Every focusable group keeps the focus spacing rule (docs/ENGINEERING_RULES.md, "Focus never touches the neighbour"):
`FocusSpacing` and `FocusLook` compute a focused item's reach (growth, ring outset and width, scaled with the item when the
ring is drawn inside its scale) and the least gap, the larger of `2 × reach + 8` and `reach + 24` (the focus air; dense lists
and key grids keep only `2 × reach + 8`); the layouts' gap constants are checked against it by `FocusSpacingTests`.

The shared patterns (Android docs/DESIGN_SYSTEM.md, "Patterns": one implementation per pattern, the same names) are:

| Pattern | Apple API | Tests |
|---|---|---|
| Focus air | `FocusSpacing.air`, `FocusLook.reach/minGap/clearGap/air/peakReach/tip`, `FocusGap` | `FocusSpacingTests` |
| Mercury, the liquid focus border | `FocusBorder`, `GlowingBorder`, `FocusWaves`, `View.wavesStill(under:)`, `View.wavesOver()`; `DelosMercury` ([below](#the-liquid-focus-border)) | `MercuryTests` |
| Breathing row and column | `Breathing.swift`: `FocusRow`, `FocusColumn`, `breathingItem` (applied by `focusLook` and `ChipFocus`), `gapBefore`, `BreathingPair` with `breathingOffset` / `breathingSpace` | `BreathingTests`, `HeaderAirTests` |
| Label slide-away | `Breathing.labelSlide(air:)`, `View.labelSlide(_:distance:duration:axis:)` | `CompactLayoutTests`, `StartFitTests` |
| Anchored row inertia, long-press menu at rest | `AnchorRow.swift`: `RowAnchor`, `View.anchoredRow(_:position:)`, `AnchorRow.menuRest` | `AnchorRowTests` |
| Directional fade-through | `AnyTransition.directionalFadeThrough(travel:distance:)`, `Motion.infoTravel` | `AnchorRowTests` |
| Unified list fades | `View.scrollEdgeFade(_:_:growth:outset:)` | `SettingsListFadeTests` |
| Edge dissolve | `EdgeDissolve.swift` + `EdgeDissolve.metal`: `EdgeFadeMask(dissolve:)`, `scrollEdgeFade(dissolve:)`, `DissolveScope`, `View.edgeDissolveItem(room:whole:)`, `View.edgeDissolvePart()`, `View.edgeDissolve(_:)` | `EdgeDissolveTests`, `EdgeDissolveSceneTests`, `DissolvingGlassTests`, `AppearanceTests` |

A breathing group rests at its design gap (never under 24) and opens the gaps beside its focused element by
`Breathing.target` (its edge at the focus spring's top keeps the air): an element signals its look and whether it is lit
through a preference (it reaches the group through `FocusItem`'s wrappers), each child of the group animates its breath
(140 ms ease-out open, 420 ms ease-in-out close) into a layout value, and the group's `Layout` places the children shifted
by `Breathing.shifts` each frame, measuring nothing new. A gliding ring (the overview's `OverviewRing`, the chips' `ChipGlideHost`) reads its item's layout
bounds outside the item's focus scale and grows them itself, and glides by a carry (`RingGlide`) that runs out on the glide
curve, computed from the time in the draw: a row that scrolls under the ring takes it along, and nothing is written per frame.

Up and Down land on the first item of the new row (docs/ENGINEERING_RULES.md, "A new row starts at its first item"):
`FocusGeometry.next` finds the nearest item that way, takes the row of items whose vertical centres lie within its frame
and returns that row's leftmost item on screen; a restoring group then redirects as before, and inside a 2-D grid
(`FocusModel.keepColumn`) the nearest item stays. On tvOS the system focus engine moves the focus and keeps its own choice.

## Navigation

`Navigator` (DelosUI) is the screen router: an `@Observable` back stack of `Screen` values (`boot`, `createProfile`,
`start`, `profile`, `pair`, `pairAddress`, `pin`, `home`, `stream`, `settings`), each entry with its own `FocusModel`, so
going back returns the focus to where it was, after a stream too; a D-pad press while the focused item is gone brings the focus back first
(`ScreenFocusTests`). `DelosRoot` uses `ScreenMotion`: the incoming screen fades in over
280 ms and settles from scale 1.035 over 560 ms; the old screen fades and scales outward to 1.035 over 240 ms,
matching Android's `screenTransition`. Reduced motion keeps only the asymmetric fades. `PolishMotionTests` checks
the timing contract. The root provides the navigator and the one `HostStore` in the environment.

| Call | Use |
|---|---|
| `push(_:focus:)` | Opens a screen above the current one with the focus on an item |
| `back()` | B, Escape or the Menu button of the Siri Remote: pops the top screen; false at the root, where the system handles it |
| `reset(to:focus:)` | Replaces the stack: the first run is over, or starts again after the last profile was deleted |
| `openHome(hostID:)` | A PC's library above the start screen (from the start screen, or once pairing is done: B returns to the start screen) |
| `openStream(hostID:appID:)` | Pushes the stream of an app |
| `openFromNavigation(_:focus:)` | Settings or Profile from the top navigation or the side menu: they take each other's place, so B returns to the screen below them (Android: their `back` is the library) |

### Screens that stay

Building a screen is what held the display at its transition (DELOS-apple#88), so two of them keep their views while another one is shown
(`KeptScreen`; `Navigator.mounted` names the entries there are views of):

| Screen | Stays | Goes |
|---|---|---|
| The library | Under a page that says so (`Screen.keepsOthers`): Settings, Profile, Devices, App settings, Artwork and what opens from them | Under everything else: a stream, which needs the GPU and the memory, the tutorial's film, the device benchmark, pairing |
| Settings | Under such a page, and once they are closed (`Navigator.resting`): the next opening puts the same entry on the stack | With another profile, on a screen outside `Screen.restsSettings`, when they are opened on a certain row, on iPhone Duo |

Both also go after a memory warning, when iPhone Duo's pose changes, and while the library's pictures or information are on their way; they are
then made again as they come back. The pages between keep no views.

- **Covered** (`EnvironmentValues.screenCovered`, from the change of the screen on): no touch, no focus (`disabled` on tvOS), no commands and hints,
  hidden from VoiceOver; what it tells the shell by preferences is cut. Its environment is held as it was, so another theme, palette or size
  reaches it once, as it comes back. What the library reads of the shell's state it reads from `HomeSight`, which stands still meanwhile, without the menu
  that opened the page; only a change of its own data (a game hidden, a PC's answer) still draws it.
- **Unseen** (`EnvironmentValues.covered`, once it has faded out): its focus border, animated pictures, marquees and bobbing hints stand still (a trailer in Game info's viewer pauses at once), and
  closed Settings go back to how they open: the tab shown last, its first row, the top of the list, without the answer of Check now.
- **Coming back** (`onScreenCovered`, `screenTask`): the library takes the commands, says its hints, gives the focus to the game it left and asks
  the PC again; an overview left open is still there, unless its game has gone. Its covers and the logo follow
  SteamGridDB switched off or on meanwhile, and a cover whose picture never came is asked for again. Settings read the stored values again. The transition is
  `ScreenMotion`'s, as for a screen that is made (`KeptScreenMotion`); the entrance of the covers and the rows belongs to a new screen and does
  not play again.
- On tvOS the system's focus may land on any item first as the screen comes back: for up to a second the model keeps its own
  (`FocusModel.awaitsSystemFocus`) and the item asks for it.

- **In a graph of their own** (`ScreenGraph`, `OwnGraph.swift`): a SwiftUI update goes through the whole graph of its hosting view, also for a
  clock or a border that changes one layer. So each of the two is a hosting view in the shell's, and what moves without end in the shell
  (the charging battery, the strip of badges) has a small one (`OwnGraph`): a tick of the shell costs the same with 12 games as with 64. Not on
  Apple TV, whose focus engine needs one tree, nor on iPhone Duo, whose elements travel between layouts. What such a screen has to know:
  - Its surroundings reach it as values (`Surroundings`), an update later than the shell's own views. Its `onAppear` may therefore run after the one of
    a page opened over it in the same turn: it takes the commands only if it is the screen shown.
  - On iOS the hosting controller is the child of the shell's, without which UIKit presents nothing from it (the file importer).
  - On the Mac every hosting view under the pointer hears its moves, also one that is transparent: items of a screen that is not shown do not listen.
  - What a first-use hint lifts goes out as a preference of its own (`GraphLifts`). A layer effect (`inDissolveLayer`) cannot draw a hosting view.

- **Built ahead** (`SettingsAhead`, `BuiltAhead.swift`): the first opening of Settings finds them built too. Once the library is shown with nothing
  over it, its covers are complete, no artwork is on its way and the player has done nothing for 1.5 s (`PlayerRest`), Settings rest
  (`Navigator.restSettings`) and their parts are made one after the other, 60 ms apart (`AheadPart`: the header, the list with four rows, the
  help), then a row in each step (`PacedRows`). Any press, touch or scroll stops it where it is until he rests again; opened meanwhile, the rest is
  made as in a new screen. Not in the light look, and not again after a memory warning.

- **The tabs of Settings** (`SettingsTabPages`, `SettingsKeptTabs`) stay the same way, each a page with its list and its help: all tabs of the
  side. So a tab change, also to a far tab, draws the two rows that lose and gain the focus, and the turn. They are made while the player rests, one
  row in a step, the help last, the nearest tabs first, already while Settings rest under the library. At a later rest a page that was left goes back
  to its top and its first row's help, and unseen pages take over settings that changed. Nobody sees, touches or hears them, and no move reaches
  their rows (`FocusModel.setUnreachable`).
  - Each page is in a graph of its own (`ScreenGraph`), so the others cost nothing while one scrolls. The tab swipe's finger part (`TabSwipeTouch`) is
    inside it, and what the list needs of the screen's place is asked in global points: named spaces and preferences do not cross into a graph.
  - An unseen page is `asleep`: no change around it reaches it (Settings that open or close would else draw every tab). What it is drawn in
    (`SettingsTabPages.Surroundings`: profile, side, appearance, language, stage, the system's look) is compared instead; with another one it goes.
  - They go for good after a memory warning. They stay when Settings close.
  - They lie far beside the screen, painted: transparent, all their layers would be made in the frame of the flip. A page is moved as a finished
    picture (`TabMotion`): an `offset` would place all of its rows anew in each frame.
  - A tab without a page yet gets one in a frame after the press, its help and rows in the ones after that, as many as fit in 4 ms each.

  None in the light look (so not on Apple TV) and on iPhone Duo, whose elements travel between its layouts. As in screens that stay, the rows of a kept page do not enter one by
  one: they come with the turn's own fade and slide.

`KeptScreenTests` and `SettingsKeptTabsTests` count what is drawn meanwhile. A new screen that relies on `onAppear`, a repeating animation or the shell's state in its body has to be
made ready for this before `Screen.isKept` names it.

### Typing and commands

While a text field is typed in, `isEditingText` is true and `DelosRoot` gives the controller and keyboard commands to
the field instead of the focus; B or Escape stops typing. The Return that ends typing also reaches `MenuInput` as a key
press, so an accept within 0.3 s after it is ignored (`swallowsAccept`). While `commandCapture` is set (the stream
screen, the settings), every command goes there first. A screen takes the commands and says its hints with its own focus as
the owner (`capture(for:_:)`, `setHints(_:from:)`) and lets go of them only if they are still its own
(`releaseCapture(of:)`, `clearHints(of:)`): a screen that is leaving is removed after the one that comes has appeared, and
must not take the next one's commands away. `ShellRouter` (the routing half of `DelosRoot`, testable without a window) gives
each command to the portal, the side menu, an open layer, the capturing screen or the screen's focus, in that order, and
`ShellRouter.modalFocus` (the portal's, the side menu's, a layer's or `Navigator.screenModal`, the sheet or list of values of
the screen, set with `View.screenModal(_:)`) is what keeps every other item, the top navigation included, from taking the
system focus on tvOS. `NavigationGraphTests` lay the real screens out in a window that is never shown and walk their D-pad
graph; `ShellFlowTests` press the real router's commands through them.

The screens of Android's top navigation (`Screen.main`: the library, Settings, Profile and Devices; `showsNavigation`) show
`TopNav` in the middle of the status bar: Settings, Profile and Devices (Android's order) as round buttons in a glass
capsule; Settings, Profile and Devices take each other's place on the stack; the buttons are items of the shown screen's focus, so Up from the library or the first settings
row reaches them. On those screens and on the start screen (`hasSideMenu`), the left menu button opens the side menu
(`SideMenu`, Android's `SideMenuLayer`): its header at the top (`SideMenuHeader`, the same on every side: `SideHeader` has a picture, a name, a line with its live dot, `SideLine`, and a card with up to two readings, `SideStats`: each a value over a small caption, in two equal columns, one under the other where both do not fit; the PC and PlayStation sides show the profile, the connected PC's `SidePCState`, and the profile's whole streaming time and last stream, `PlaytimeStore.total`, read as the menu opens). The panel widens to its readings, and one that comes while the menu is open opens its room. It takes every
command while it is open, and B, the menu button or a tap beside it closes it. The quick settings (theme, background, sounds, haptics) are its first rows on every side, a side's own rows follow under a rule (`SideMenu.Own`), and the hint for A follows the focused row: Change or Select; the rows scroll
(`FocusScroll` with edge fades) where the stage is too short, the menu is one rounded glass box on every device (`SideMenuStyle`, `panel` role, 680 px wide, continuous 40 px corners; owner, 2026-12-30). Its gaps:

| Edge | Gap, stage px |
|---|---|
| Top and bottom | 48 beyond the deeper of the two safe areas, the same on both |
| Left | 48 beyond the deepest of the left, top and bottom safe areas: a camera cutout costs no height |
| Bottom, on a compact stage in a small window | 48 above the hint bar's glyphs, which reach under the box there |
| Right | At least 48 |
| Apple TV | The same on the left, at the top and at the bottom: 48 beyond the deepest of the three title-safe margins |

Beside iPhone Duo's rail it has the content's margin instead. The header stays over the rows while two and a half of them are seen under it, else it scrolls with
them, and the focus on the first row brings it back (`FocusScroll.start`). Its two readings stand one under the other where the box cannot widen to them.
The box materialises from the left edge (`SideBoxMaterialize`: from 90 % scale anchored at the left edge, a tenth of the width to the left and blurred by 24 px,
on the geometry spring of damping ratio 0.8 and stiffness 190, with the 280 ms fade; it goes back the same way over 240 ms ease-in); with reduced motion it only fades. It lies over the root's
scrim (`LayerScrim`: the scrim token, fading in over 420 ms, out over 240 ms),
while the screen behind it blurs by 6 stage pixels (`LayerBackdropBlur`, also behind dialogs; the context menu's scrim only
dims). One plate glides between its rows, as in Settings. The top navigation wraps from the last button to the first; while
the focus moves between two buttons an accent pill glides behind them (`NavPill`: both edges springs, the one in the
direction of travel stiffer) and the focused button's own fill fades in over it.

Touch opens the side menu with a drag in from the left edge, and the panel follows the finger (`SideMenuSwipe`,
`SideMenuDrag`, `ShellRouter.beginSideDrag` / `moveSideDrag` / `endSideDrag`): a drag that starts within 40 pt of the left
edge (`SideMenuEdgeStrip`, only that strip takes the touch) and goes more sideways than up or down past a 10 pt slop takes
the menu; the panel's offset, the scrim's opacity and the screen's blur then show the drag's progress (0 closed, 1 open,
the travel measured against the panel's width) instead of their transitions, damped past fully open to at most 6 % of the
width. On release, 600 pt/s or faster goes
the way the finger moves; otherwise the menu opens past 40 % of the width and springs back below it, on the geometry spring
from the finger's speed; a drag to the left on the open menu (the scrim or the panel) closes it by the same rules, and a
new drag catches a settling panel where it is. While a drag owns the menu, the menu button and B wait for it to settle.
With reduced motion the panel does not follow: the drag only toggles the menu once it has covered 40 % of the width. On
the start screen the profile chip opens the profiles menu, so touch also reaches Profile and Settings through a PC's
library and its top navigation.

### Who captures the commands

`Navigator.captureCommands(owner:_:)` and `releaseCommands(owner:)` replace the plain `commandCapture` variable: the next screen
shows before the old one's `onDisappear`, which cleared the new screen's capture and hint-bar state, so Y and X were dead on
Home and Artwork after a round trip. A screen releases only what is still its own.

### Layers

`Layers` (DelosUI, the layer half of Android's `ShellState`) holds the one layer above the screen: a context menu or a
dialog. An open layer has a `FocusModel` of its own and takes every command (B, a tap on the scrim; the screen's focus
stays where it was, so the element a menu belongs to keeps its focus look and has the focus again when it closes).
`LayerHost` draws it over the screen with Android's scrim: light under a menu, the scrim token under a dialog.

| Layer | Opens | Port of |
|---|---|---|
| Context menu (`ContextMenuLayer`) | The right menu button, X or the menu key on the focused item, a long press on touch (`FocusItem`'s `menu`, built when it opens), or an item's own action (the profile chip, Switch profile) | `ContextMenuLayer`, `ContextMenuPlacement`: the glass card (one Liquid Glass in the card's outline with its caret, `MenuCardShape` and `CaretCardGlass`), 470 to 640 px as wide as its longest row, a header with the subject's tile, status and facts, rows on one gliding plate (red under a destructive row), submenus in the same card (B or the back chip goes up, the button that opened it closes all). `placeContextMenu` places it beside the element or, for `below`, under or above it; it opens from the caret's tip and shrinks back into it |
| Dialog (`DialogLayer`) | `Layers.openDialog(DialogSpec)` | `DialogLayer`: title, note, fields (the shared `TextPill`), the confirm button and Cancel; the focus starts on the first field, A or a tap types, Return in the last field confirms, and the card moves above the system keyboard |

`ShellActions` builds the menus and dialogs of the screens and runs their actions (Android's `DeviceActions`,
`GameActions` and profile functions). The covers beside an open game menu dim as on Android (`HomeScreen.swift`). Not ported: the focus
anchor's growth (the anchor is the element's frame without its focus scale), the hint bar of a compact stage, whose
card keeps 48 px from every edge.

The order of the shell, from below (`DelosRoot` in `StartScreen.swift`, Android's `Shell`): the backdrop, the screen, the top bar
(these blur under a layer's scrim), the scrim, the side menu or layer, the hint bar (crisp and above the layers, as on Android),
the portal, the toasts. The library's filter sheet is a layer of Android's shell, so while it is open the home screen is
raised above the bar and the backdrop and the bar blur like the screen; the Artwork screen's sheet stays under the bar, as
Android's `FilterSheetLayer` is part of its screen.

### Toasts

Messages are Android's console toasts (`Toasts`, `ToastHost`; the pure rules in `ToastLogic`): one card at the top
right, 112 px from the top and 44 from the right, in the color of its kind (`ToastKind`: information, success, warning,
error, Undo; the caller's kind, else Undo for a toast with an action, else read from the icon). A newer toast replaces the shown one, which leaves at once
while the new one enters 120 ms later (`ToastStageLogic`); there is never a queue. A toast stays 4.5 s, one with an
action 10 s; the gold line along its bottom edge drains with the time left. Y or a tap runs the action (Undo after
deleting a profile, the Home button notice's settings page) and squeezes the chip first. Text ends in an ellipsis
after two lines unless the toast asks for more (`Toast.maxLines`). The motion is a function of one clock that runs only while a toast
is shown (`TimelineView`): the spring from the right, the icon's pop, the rising text, the halo, one light sweep; with
reduced motion only the fades remain.

Each new toast posts one `AccessibilityNotification.Announcement`, using the same localized description as its
accessibility label, including Undo when offered. `ToastAnnouncement` assigns high speech priority to errors and low
priority to ordinary messages; animation ticks never repost it. Actual VoiceOver speech/interrupt ordering on physical
devices is not verified. Its text is at most 560 stage px wide and keeps 180 px from each edge of the stage
(`toastTextMaxWidth(stageWidth:)`); the interface scale sizes it with the whole stage. A poor-connection
notice over the stream is announced the same way when it appears or changes.

### Accessibility

An icon of the icon font (`SymbolView`) is hidden from VoiceOver: its glyph is a private-use character. Every focus item
(`FocusItem`) is one button made of its texts, whose activation runs A (a settings row that a first tap only focuses
changes at once) and whose context menu, if any, is the named action Menu; an item that holds a text field
(`holdingField()`) keeps the field reachable instead. An icon-only item labels itself with an existing string; a cover
and an artwork tile read the game's name or the image's title and their badges; a selected avatar, PC, tab or chip
carries the selected trait; headings carry the header trait. A settings or stream menu row reads its name and its value
(a switch On or Off, a slider its number with the unit), a switch has the toggle trait, a choice or slider is adjustable
(swipe up and down step it as left and right do, `accessibilityStepper`; also while it is switched off, when the step is
refused, so the row's item is not replaced as it is switched on and off), and a custom row's reset is a named action.
An open layer (context menu, dialog) is modal and VoiceOver's escape gesture goes back as B does. Nothing of this
changes what is drawn. What VoiceOver actually speaks and focuses is not verified on a device.

### Connecting to a PC: the portal

`ShellActions.connect(_:)` (`ShellDeviceActions.connect` of Android's DeviceFlows.kt) runs `ConnectFlow`, a state machine
(`ConnectFlow.Phase`: starting, waking, waiting, connecting, arriving) behind two protocols so the tests drive it with a
fake clock (`ConnectClock`) and a fake network (`ConnectEnvironment`; `AppConnectEnvironment` is the one on `HostStore`):

| Step | What happens |
|---|---|
| Press | OPEN cue; nothing if a portal is already up |
| PC not online | `HostStore.wake` sends the packet; the portal says "Waking up <PC>" · "Wake-up signal sent · B cancels". A PC without a MAC address (or a packet that did not go) gets "Waiting for <PC>" · "Turn the PC on · B cancels" instead, and is waited for just the same |
| Waiting | The PC is asked again at once and every 3 s (`HostStore.refresh`; discovery finds it too) for at most 120 s. B, a tap or a click cancels without a word (BACK cue). After 120 s: ERROR cue and the toast "<PC> did not wake up"; pressing the PC again is the retry |
| Connecting | "Connecting to <PC>" · "Paired" (not cancellable; never the name of the PC's server, see [Host software](#host-software)) for at least 2.1 s (0.6 s with reduced motion) while the PC's apps load, for at most 5 s |
| Arrival | SELECT cue, the burst (flash and the orb flying at the viewer), the library opens 380 ms later through the usual screen transition, the burst ends 500 ms after that |

`PortalOverlay` is the port of Android's `PortalOverlay`: the screen behind blurs (22 stage px, `PortalBackdropBlur`), a
radial scrim, four rings 0.35 s apart every 2.2 s (main, second, main, third color) around a 220 px orb with the state's
icon, the PC's name in Unbounded 36 and the note in Figtree 24. The geometry and timing are `PortalLook`. While it is up
`DelosRoot` gives it the modal focus and every command: only B passes (on tvOS the Menu button, through a focus sink).
Android has no way to cancel without a B; here a tap or a click on a portal that can be cancelled does it too.

### Links from outside the app

`art://` links and opened `.art` shortcut files (`ShellLink.kt`, the link effect of `Shell.kt`, ShortcutTrampoline and
`ArtFile` of Android) reach the app's `onOpenURL` and wait in `ShellLinkInbox` until a profile exists. `ShellLink` reads
them: `art://host[:port]?pin=…&passphrase=…&name=…` pairs (the authority as written; a one-time code only with both
values, and only a valid one skips the PIN screen), `art://launch?host_uuid=…&host_name=…&app_uuid=…&app_id=…&app_name=…`
starts; its query item `DelosLaunchToken` is the signature of a link DELOS made itself (below). A `.art` file (`[key] value` lines, `#` comments, at most 64 KB, read whole or not at all) becomes the same launch
link; an unreadable one or one naming no valid PC is refused with a toast at once, as ShortcutTrampoline does before it
asks. `ShellActions.openLink` asks first (OPEN cue, the `shell_link_*` dialogs), unless the launch link carries DELOS's own
valid signature: then it starts at once, as a trusted intent does in ShortcutTrampoline. `LaunchAuth` (DelosData, Android's
`LaunchAuth.java`) signs with HMAC-SHA256 over the host uuid, host name, app uuid, app id and app name (each written with its
UTF-16 length, a missing one as `-`), keyed with a random 32-byte secret in the Keychain (this device only); a changed
field, a link from another device or a lost secret simply asks again. Only the Top Shelf's games are signed. After Start, `LaunchLink.target`
validates like `validateHostInput`/`validateAppInput`, the PC is found by its id or name (`scut_pc_not_found`), and the
portal connects to it (waking it if it sleeps); the game is found among its apps by UUID, id or name
(`scut_invalid_app_id`) and starts unless another game runs (`scut_game_running`, the library stays open). A PC that is
not paired shows the stream's result overlay for a game and a toast for a PC alone. Closest equivalents: a PC that does
not wake ends with the portal's "did not wake up" toast instead of the result overlay, and Android's own PC shortcuts
(`ShellLink.OpenPc`) and other apps' intents have no Apple counterpart (no launcher shortcuts or Home Screen quick actions,
owner decision 2026-12-10).

## Video formats

`DelosMedia` turns what the host sends into what VideoToolbox decodes, without FFmpeg:

| Codec | Stream from the host | Format description | Sample data |
|---|---|---|---|
| H.264 | Annex B NAL units | from SPS and PPS | length-prefixed NAL units without parameter sets |
| HEVC | Annex B NAL units | from VPS, SPS and PPS | the same |
| AV1 | low-overhead OBUs | from the sequence header: `av1C` record, bit depth, range and color (BT.709, BT.2020 with PQ or HLG) | the OBUs unchanged |

`AV1.parseSequenceHeader` reads the sequence header (AV1 specification, section 5.5) with `BitReader`.

`VideoSamples` keeps the format description of the running stream (replaced when a key frame brings different
parameter sets; the same ones keep it without building it again) and wraps each frame in a sample buffer marked
"display immediately", since the host paces the stream; a frame before the first key frame fails with `needsKeyFrame`,
the signal to ask the host for one. It reads a frame once, in place (`AnnexB.forEachUnit` finds the units as ranges
of the frame, `AV1.sequenceHeader` the sequence header), and writes it once, into the sample's own block.
`VideoRenderer` is the renderer interface; `DisplayLayerRenderer` shows the samples through
`AVSampleBufferDisplayLayer` (decision L4, the default) and `MetalRenderer` decodes them itself (see
[The Metal renderer](#the-metal-renderer)).

### Stream screenshots

A screenshot made with an iPhone's buttons is the system's. iOS 27.2 mirrored an HDR stream in it top to bottom, so in HDR an
iPhone's drawables are not `framebufferOnly` (`LayerRetagger.framebufferOnly`, DELOS-apple#111).

`VideoRenderer.screenshotBuffer()` retains the current decoded game buffer, not a screenshot of the window. Metal uses
its existing retained frame; the display-layer renderer uses `copyDisplayedPixelBuffer()`. Picture in Picture and the
watchdog forward to the active renderer. No copy or conversion runs in the frame loop.

`ScreenshotImage` converts that buffer off the main actor at its native dimensions. Core Image expands YCbCr without
color management; explicit ST 2084 decoding and BT.2020-to-BT.709 conversion feed an extended Reinhard shoulder with SDR
white at 203 nits and highlight white at 1000 nits, then an opaque sRGB PNG. Every screenshot goes into the DELOS album, as
DELOS for Android keeps them in Pictures/DELOS: the first one asks for full Photos access, which finding the album again needs
(issue #55). The album the first screenshot created is reused, or one named DELOS already in Photos. With add-only or
selected-photos access the picture is saved to the library without the album.

On the Mac (`ScreenshotFolder`) the PNG goes where DELOS for Android writes it (`screenshotValues`, StreamScreenshot.kt:162-167):
`DELOS_<epoch ms>.png` in the DELOS folder of the user's Pictures, made when missing, written atomically so a failed
write leaves no half picture. The sandboxed app reaches the real Pictures folder through its container's link with the
`com.apple.security.assets.pictures.read-write` entitlement (both macOS entitlement files). Limit: Apple TV has no
writable Photos library and no Pictures folder, so it has no camera, as Android hides what a device cannot do.

The camera pill (iPhone, iPad and Mac) sits outside the tile order, just above the tile row with its round right end 6 px past the last
tile's right edge and its bottom edge 52 px above the tiles; it sinks with the dock (`StreamMenuLayout.screenshotButtonBox`,
DELOS for Android `StreamMenuLayout.kt:707`, #162). It pops away on the popover spring whenever it would come within 10 px
of the open card and its caret, the name and hints, the focused tile's ring or the statistics over the menu, and while the
picker is up (`screenshotButtonShows`); Up reaches it only while it shows. Up remembers the originating tile and Down
returns there. `ScreenshotEffect` bends a blurred copy only inside a moving lens band under
the menu gradient; its flash and motes sit above the menu. Reduced motion skips those effects and switches to the check
and “Saved” immediately after the picture is saved (the Photos transaction, the Mac's file). Apple TV has no camera.

**Without the menu** (owner, 2026-12-30): on every stream, a PC's, a PlayStation's and an XBOX's, a controller's **Share** takes the same screenshot, once per press, and
does not reach the host (`GameInput.onShare`). The same effect runs over the video view from the middle of the picture, sharp, its sparks to every side, with the same sound;
"Screenshot saved" is a toast (the pill in the menu keeps "Saved"). The view exists only while it runs, takes no input and ends as the menu opens. With reduced motion there is the sound and the toast
alone. Nothing happens while the menu, the full keyboard or the launch scene has the input, in the Picture in Picture window and in an input-only stream.
Share stays the button it was on a PlayStation pad (its Create is the console's), where the player recorded it for the stream menu, and on an Apple TV;
the touch controls' own Create stays Create.


## Frame pacing

`FramePacer` (DelosMedia) times the frames of Warp, of the display layer and of the presentation before
DELOS-android #173 (the Metal renderer presents Balanced, Smoothest video and Balanced with FPS limit as described in the
next section). Balanced holds a frame up to one frame interval there and Smoothest up to two; frames are
shown at their arrival plus that buffer, never sooner than 0.9 of a frame after the previous one (the slack follows the
host's clock), and a backlog beyond the buffer starts the schedule again instead of carrying delay.
`DisplayLayerRenderer` gives each sample that time on a timebase that follows the host clock; the layer shows it at the
first refresh at or after it. Settings → Stream → Video frame pacing offers Android's modes in Android's order: Phase
lock, Fast V-Sync, Lowest latency, Balanced, Balanced with FPS limit, Smoothest video, Warp Drive and Warp 2; Lowest
latency is the default for PC and console streams, as on Android (owner, 2026-12-05; a saved choice stays). The cap
follows Android's near-refresh rules in both the launch request and core configuration; Warp requests 2x/4x the
selected host FPS and uses immediate
presentation, not interpolation. The renderers pace at the plan's stream rate once the display is known
(`FramePacer.retime(fps:)` at `attached(to:)`), the rate the host is told, so Cap FPS uses the refresh rate the display
really runs on both sides.

Fast V-Sync (Nano Pacer, `fast-vsync`, DELOS-apple #12) is offered as on Android: `NanoPacer` finds a stream that runs
1:1 with the display and gives each frame a target on an even grid, `FrameQueue` shows the newest frame whose target is
before the refresh's latest drawing time, and without a lock it shows the newest frame with the late latch; the display
layer shows each frame at once.

Lowest latency (`latency`, Android `renderNewestFrameNow`) is offered again since the late latch (next section): a
frame is due at its arrival with no pacing hold, the newest frame decoded before the refresh's latest drawing time wins
and the older ones are dropped, and a refresh with no frame waiting at its callback keeps its drawable for the next
frame. It had been replaced by Phase lock after DELOS-apple #9: choosing the newest frame at the callback, two refreshes
before the picture, made a frame that came just after the callback land next to the following one (87 to 121 shown a
second on the owner's iPad Pro M5). In the iPad jitter model it now matches Balanced (next section) frame for frame: at
120 fps on 120 Hz Balanced's 80 % rule never decides. They differ when the stream is slower than the display (60 fps on
120 Hz): Balanced holds a frame that came too soon after the last one for the refresh that keeps the cadence, Lowest
latency shows it at the first refresh it makes.

At the display's own rate one late frame used to leave Lowest latency a refresh behind for good: each callback found the
frame that had come just after the one before and drew it, although the next frame would have made the same refresh. After
60 such refreshes in a row (`FrameQueue.followedLimit`, only when the stream runs at the display's rate) one refresh waits
for the next frame and drops the one behind; when none comes, it draws the one it has. In the replay over eight phases
(`lowestLatencyDoesNotStayAFrameBehind`): 60 fps on 60 Hz with an Apple TV A12's decode times 34.7 to 31.3 ms from arrival to the
glass on average for 0.02 more drops a second, 120 fps on 120 Hz with the iPad's 18.3 to 18.0 ms for 0.03. A limit of 24 gained
0.8 ms at 120 fps and broke the replays' cadence floors. Not measured on a device.

Phase lock (`ArrivalPhase`, `FrameQueue`, `MetalPipeline`) times each frame by the host: the sample carries the core's
`presentationTimeUs` through VideoToolbox, and arrival minus host time over the last 240 frames (two seconds) gives the
99th percentile arrival, which follows the network's jitter and the drift between the host's and the device's clocks.
A frame is due at its host time plus that percentile, so it goes to the earliest refresh its arrival makes 99 times out
of 100 and is held only by the jitter's margin, a few milliseconds. When no frame waits at a callback and the next one
is due before the latest moment it can still be drawn (the link's `targetTimestamp` and the presentation time less the
GPU's 99th percentile, less the encoding's), the refresh keeps its drawable and the decoder's thread draws the frame as
it comes; a frame decoded after the callback reaches the same refresh. The backlog is one frame; one that stays due
behind the shown frame for a second is dropped so the delay does not settle a frame higher, and the frames of a
callback the link skipped are dropped at once. With VRR the link asks for the display's fastest rate. Timed presents
are not used (they assert with display-link drawables), and the display layer, without a link, shows the frames at
once. The StreamPerf launch line names the estimate (`lock=p99/240`) and the per-second line its margin, window and
the refreshes that waited (`lock=`).
See [Decoder equivalents](DECODER_EQUIVALENTS.md) for the verified public API boundary, platform differences and
unverified hardware behavior; no private options are applied to the display layer's internal decoder.

### Android's presentation since #173 and the late latch

Balanced, Smoothest video and Balanced with FPS limit present as DELOS for Android does since DELOS-android #173,
without a jitter buffer: the newest decoded frame wins at each refresh, Balanced shows at most one new frame per 80 % of
a stream frame (and never holds two frames in a row), and the in-order modes show every frame in turn and cut a backlog
that lasted half a second by one frame. `RefreshRelease` (DelosMedia) is that rule set for the display link's refreshes
(Android releases each frame with a render timestamp; here the link asks at each refresh, and a frame decoded before the
refresh is drawn is due for it at once). The presentation before #173 (Balanced's one-frame and Smoothest's two-frame
jitter buffer, `FramePacer` above) stays reachable in debug builds for the A/B (`-ab_pacing legacy`).

When a burst brings a frame that wants the refresh another frame already waits for, Balanced shows the waiting one at the refresh
before it, if that one is still to come and free (a 60 fps stream on a 120 Hz display has one between every two pictures). It drops
the waiting frame only without such a refresh. Nothing is delayed by it (`aBurstLosesNoFrameWhileTheDisplayHasAFreeRefresh`).

Late latch: Android's compositor takes the newest frame just before the refresh, but `CAMetalDisplayLink` calls back
two refreshes before the picture appears. Choosing at the callback made a frame that came a few milliseconds after it
miss its refresh and land next to the following frame: one skipped, one repeated. In Apple's iPad jitter model
(`DeviceJitterReplayTests`) that showed about 110 of 120 frames a second (minimum 84, about 1,600 drops in 167 s), the
look of issue #9; the replay counts a replaced frame as a drop because at 120 fps on 120 Hz each one comes with a
repeated refresh (1,553 dropped, 1,564 repeated), a visible skip and hold. It was the moment of the choice, not the
presentation: each callback has its own drawable for one refresh, nothing overwrites a drawable queued for the same
refresh, and the link asks for exactly the plan's rate. So a Balanced (and Lowest latency) refresh with no frame
waiting at its callback keeps its drawable, as Phase lock does, and draws the next frame decoded before its latest
drawing time (the link's
`targetTimestamp` and the presentation time less the GPU's 99th percentile, less the encoding's; `MetalPipeline`
measures both). In the same model: 119.9 to 120.0 frames a second and 18 to 19 ms from arrival to the glass at the
median, against 119.9 to 120.0 and 25 to 27 ms with the jitter buffer before #173. Smoothest video and Balanced with
FPS limit show 119.7 to 119.9 a second at 24 to 25 ms. The owner made this the default on 2026-12-05 (DELOS-apple #9,
DELOS-android #173); the iPad A/B compares it with `-ab_pacing legacy`.

On the iPad itself (A/B of 2026-12-05, AV1 HDR 3200x2400 at 120 Hz) the late latch first dropped more than the jitter
buffer: Balanced 294 frames in 80 s of steady streaming against 63 in 84 s, Lowest latency 80 in 79 s, while reaching the
glass about 7.5 ms sooner. The drops came in bursts, and each second's drops equalled its repeated refreshes plus its
missing display link callbacks (9 repeats and 7 missing callbacks with 17 drops, 19 and 10 with 24). The decoded frames
came around the callbacks there (25 to 75 refreshes a second drew a frame decoded after their callback). A frame decoded
while the callback that had just parked its refresh still held the drawing lock found it taken and waited for the next
frame or callback: that refresh ended without it (a repeat) and the next one showed two frames' worth (a drop). The
waiting refresh also kept its drawable until then, past the next callback's time, and the link did not call back while
it was held (a missing callback, and a second drop). So every thread that releases the drawing lock now serves the
waiting refresh (the callback right after it parks), a timer ends a waiting refresh at its latest drawing time and gives
its drawable back, and a refresh that ended releases its drawable outside the lock. `DeviceJitterReplayTests` models
this (`StrandedLatch`, `IPadLatchEnvelope`, an assumed 0.2 ms hold): before the fix several drops a second with frames
around the callbacks, now no more than the jitter buffer's and sooner on the glass. Which thread held the lock and why
the link skipped callbacks are inferred from the per-second counters, not observed per frame.

With that fix Lowest latency beat the jitter buffer on the iPad (111 drops in 89 s against 129, 16.4 against 25.3 ms
to the glass). Two Balanced runs still dropped 746 and 628, but only in a phase of 38 to 43 s from the stream's start:
the decoder took 10.7 to 11.9 ms at its 99th percentile (3.6 to 4.7 otherwise) with three to five frames waiting for it,
each second had 14 to 17 drops, and frames took 72 ms to assemble every 6 to 13 s (first packet to complete frame, in the
core's receive path); then all three ended at once and the same run dropped 0 to 0.4 frames a second. The phase did not
depend on the presentation: one run had it with the late latch, the other with a jitter buffer that rested the latch
(drops 15.6 a second in it, 0.4 after it, with more frames waiting in the queue after the phase than in it). Both were
the first stream after a new build was installed; the Lowest latency runs came second and never had it. A rest of
Balanced's late latch while frames came late (0aa82be4) did not help in the phase and added a frame of delay after it,
so it was reverted.

With frame generation the late latch waits only at the refresh the next real picture is expected at: a refresh with a
step of DELOS Tide due (`TidePlan.stepDue`, a frame between the two newest pictures or the newest picture itself, see
[Frame generation](#frame-generation-delos-tide)) draws that step at its callback, as Android shows Tide's frames at
their refreshes. Before, every refresh with no frame waiting kept its drawable for the next picture and then ended
without one, so Lowest latency and Balanced drew no generated frames (owner's iPad, 2026-12-05;
`frameGenerationFillsTheRefreshBetweenTwoPictures`: 0 of 119 with Lowest latency and 6 with Balanced before, over 110
since).

Android's second #173 fix (a held frame made every following one be held too) is part of `RefreshRelease`. It has no
counterpart in the presentation before #173: its 0.9 rule is a continuous minimum after the previous frame's time, not a
hold to a later refresh, so an early frame moves by at most a tenth of a frame and the delay cannot build up
(`LegacyBalancedTests`).

### The Mac's way to the glass

The Mac takes its refreshes and drawables from `CAMetalDisplayLink`, in a window and in full screen, in every frame pacing mode. On
macOS 27 the link hands a drawable out two refreshes before the glass in full screen and four in a window, whatever
`preferredFrameLatency` asks for.

**A shorter way, for trying only.** `-mac_present drawable` (debug builds) with Lowest latency and without DELOS Tide takes the
refreshes from the screen's `CADisplayLink` and each one's drawable from `nextDrawable()`, two drawables in all, with the display's
sync (`MacPresentation`, `DrawableTicker`); selection, late latch and one picture per refresh stay `MetalPipeline`'s. An adaptive
display in full screen follows the presents: the link then called back up to 10 ms apart and locked a 120 fps stream at about 110
refreshes a second (3 to 4 frames a second skipped), so a refresh is asked for as soon as the callback is 0.5 ms overdue. With the
argument, `VideoHostView` attaches again when the window changes its screen.

**It is not the default because the Mac's WindowServer hung during these measurements** (2026-12-26, about 01:58, macOS 27.2): the
system's watchdog ended it, the new one did not come up, and the Mac restarted with a kernel panic ("userspace watchdog timeout").
The cause is not proven. The measurements also ran pictures without the display's sync, the first suspect because other projects
report kernel panics with it; that way was removed. The way with sync is not cleared either, and simulators ran at the
same time. It stays behind the argument until the owner has tried it on his Mac. Save open work before trying it.

Measured on 2026-12-26 with synthetic 1080p frames through `MetalRenderer` (a scratch program in a debug build, Mac mini M6, macOS
27.2, 4K TV at 144 Hz adaptive), decoded to the glass, average / 95th percentile in ms, and frames missed (dropped or never shown)
in 12 s:

| Case | Display link | Drawables |
|---|---|---|
| Full screen, 120 fps (2 runs) | 9.2 / 11.5, missed 1 and 2 | 4.9 / 6.8, missed 4 and 1 |
| Full screen, 120 fps, something over the picture (2 runs) | 17.2 / 21.2, missed 0 | 7.3 / 9.0, missed 0 |
| Full screen, 60 fps | 20.6 / 28.2 (9.7 in other runs), missed 0 | 4.8 / 9.9, missed 0 |
| Full screen, 144 fps | 20.2 / 23.0, missed 8 | 8.1 / 12.3, missed 10 |
| Window, 120 fps (3 runs) | 24.9 / 28.4, missed 64, 31 and 95 | 17.1 / 23.2, missed 9, 2 and 13 |
| Window, 60 fps (3 runs) | 35.1 / 43.7, missed 0 | 15.9 / 21.4, missed 0 |

The rate held through full screen and back, a minimized window and 40 changes between both ways in a row. The log says which way
runs (`Mac presentation: ...`). Not verified: a real stream, a display with a fixed refresh rate, HDR.

One display link at a time: `RefreshTickerSlot` starts the next ticker only after the one before invalidated its link on its own
thread (`RefreshThread`, which now wakes for it instead of noticing up to 0.25 s later). Before, a Tide toggle or a new display
could run two links on one layer for that long, and `nextDrawable()` throws while a link is attached.

### The debug A/B

Debug builds measure a stream as Android and the Linux engine do (`StreamAb`, `AbFrames`, `AbStats.swift`): a sample
every 5 s and a summary when the stream ends, as `[A/B apple] …` lines under the os_log category `DelosAB` and in the
diagnostic log, for PC and PlayStation streams alike. Launch arguments arm it for every stream of the process, or the
same names as query items of an `art://launch` link:

    xcrun devicectl device process launch --device <id> --console io.github.meitoncz.delos.debug -ab_pacing new -ab_frame_pacing balanced -ab_seconds 60

| Switch | Values |
|---|---|
| `ab_pacing` | `new` (the current presentation), `legacy` (the presentation before #173), `off`; without it a run measures the current one |
| `ab_frame_pacing` | a stored mode name (`phase-lock`, `fast-vsync`, `latency`, `balanced`, `cap-fps`, `smoothness`, `warp`, `warp2`) for the measured streams; the stored settings are not changed |
| `ab_seconds` | the stream ends itself after N seconds, as Disconnect does |
| `ab_link` | launch argument only: an `art://launch` link the shell opens at once, without the security prompt, so nobody has to touch the device |
| `ab_silent` | launch argument only, `YES`: the sound is decoded, queued and timed, and played as silence |

The metrics are Android's (`receivedFps`, `decodedFps`, `drawnFps`, `onePercentLowFps`, `decodeMs`, `handOffMs`,
`frameWaitMs`/`P95`, `presentMs`, `toPresentMs`/`P95`, `lossPct`, `rttMs`, `rttVarMs`, `hostMs`, `cpuPct`); a metric
that could not be measured is left out of the line, never written as 0. On Apple: `decodeMs` is Moonlight's decode time,
from the frame's hand-over to the decoder until VideoToolbox returned the picture (the wait for the decoder's thread
included); `frameWaitMs` runs from there until the display link callback that took the picture; `handOffMs` from that
callback until the drawing was committed; `presentMs`/`toPresentMs` end at the drawable's presented time (none in the
simulator; a time under 1 ms after the hand-over is no presentation); `cpuPct` is the process's user and system time
(`getrusage`). The display layer decodes and presents out of sight: its run says it is not measured. The summary adds
the duration, `drops` (lost on the network, dropped before drawing, never presented) and `stalls` (windows that drew
under half the stream's rate). `tools/bench/apple-ab-report.sh` prints the last summaries side by side.

### Stream test

A guided test for testers whose device we do not have (DELOS-apple#103), in every build: Settings → About → Diagnostics →
**Stream test** arms the next PC stream (`StreamTest`, in memory only; the row says Ready, a second activation takes it
back; it needs Keep diagnostic logs). That stream then runs up to five phases of 40 s, each a connection of its own to the
game that keeps running on the PC, and writes what it measured into the diagnostic log. A PlayStation stream is never a
test and leaves it armed.

| Phase (its name in the log) | Streams with |
|---|---|
| `own` | the player's settings |
| `decoding` | asynchronous decoding the other way round |
| `pacing` | Balanced, or Lowest latency when the player uses Balanced |
| `system` | `RendererChoice.layer`: the system decodes and presents |
| `again` | the player's settings once more: what differs from `own` is warm-up, heat or the game |

`StreamTestPlan` leaves out a phase that would run like an earlier one (asynchronous decoding means nothing with the
`layer` renderer or PyroWave; `system` equals `own` when Debug info's renderer row already says display layer).

How it runs: frame pacing, asynchronous decoding and the renderer are fixed when a renderer is made, so `StreamScreen`
gives a tested stream a `SwitchableVideoRenderer`, whose layer stays in the video view while the renderer inside it
changes. The display's refresh rate request and a TV's mode therefore stay those of the first phase. `StreamController`
closes the connection and makes it again between phases through the same code as the background and the return
(`close()`, `resume()`); `prepareAttempt` swaps the renderer once the old connection has stopped. `StreamTestRun` lays the
phase's choices over a copy of the settings; nothing stored changes, and what the player changes in the stream menu is
carried over. The 40 s count from the end of the launch scene. A phase whose connection fails or is lost is logged and
the next one tries, one connection each; a failure of `own` or `again` is shown as any stream's. Leaving, the PC closing
the stream and the background end the test (Picture in Picture does not start during one), and the stream goes on, or
comes back, with the player's own settings. Every other stream has no `StreamTestRun`, no switchable renderer and no
`StreamTestProbe`: its threads only check that there is none.

Every line starts with `[stream test]`:

- `start:` the phases to come; `end:` why the test is over (`finished`, `the player left`, `the app went to the
  background`, `the stream ended`, `the stream failed`); `failed 3/5 pacing:` a phase that did not connect or lost its
  connection, with the reason.
- `phase 2/5 decoding …`, the header: `pacing`, `async`, `choice` (the renderer row's value), `codec`, `hdr` (a 10-bit
  stream), `size`, `fps`, `bitrate` asked for, `device`, `os`, `heat`, `lowpower`, `display` (the mode and its current
  rate), `tvhdr` (the display can show HDR), `renderer` (what really runs), `upscaler`, `tide`.
- `2/5 t=13 …`, one line per statistics window, about a second; `t` is seconds into the phase.
- `dump 2/5 #1 t=12.3 …`, the frames around a stutter (below).
- `summary 2/5 decoding …`: the same fields as `average(worst second)`, events as `total(worst second)`; `windows`
  measured, `stalls` (seconds that drew under half the frame rate), `still` (seconds under a fifth of the bitrate: a menu or a loading
  screen, not to be compared with a phase in which the game moves), `dumps`. The first 4 s are not in it: the arrival of
  the picture draws on the GPU for about 3 s.
- `result 2/5 decoding …`, one line per phase at the end, the main averages side by side.

| Field | Value; a value that was not measured is left out, never 0 |
|---|---|
| `rx`, `mbps` | complete frames received per second, their megabits |
| `loss` | frames lost on the network, percent |
| `rtt` | round trip / its variance, ms |
| `host` | the PC's processing time per frame, ms |
| `dec` | pictures decoded per second |
| `decms` | hand-over to the decoder until the picture came back: average / 95th percentile / longest, ms |
| `wait` | frames waiting for the decoder's thread at a hand-over: average / most |
| `busy` | frames handed to the decoder whose pictures have not come back, the new one included: average / most. With asynchronous decoding the backlog is here, not in `wait`. Frames refused while the decoder waits for a key frame count until the next picture |
| `fail` | frames the decoder refused or dropped |
| `draw` | new pictures handed to the display per second |
| `show` | pictures the display really showed per second: the drawables' presented times with a Metal layer, the system's own count in `system`; left out with the video layer (Apple TV), which reports none |
| `skip` | pictures replaced before they were drawn (`system`: the frames the system dropped) |
| `late` | drawings the GPU finished after their refresh; Metal layer only |
| `rep` | refreshes that showed the previous picture again |
| `fw` | the picture came back until a refresh took it: average / 95th percentile, ms |
| `gap` | the longest time between two complete frames / between two pictures handed to the display, ms |
| `stut` | times between two pictures handed to the display of more than 2.5 frame times |
| `gpu` | GPU time per drawing, ms; none for a picture the video layer shows as decoded |
| `cpu` | the process's CPU time in percent of one core |
| `heat` | `ProcessInfo.thermalState`: 0 nominal, 1 fair, 2 serious, 3 critical |
| `mem` | the app's memory footprint, MB |
| `au` | the sound's underruns / stale frames skipped / frames a full buffer dropped (48 frames are 1 ms) |
| `lead` | the sound queued ahead of the output, ms |

The `system` phase decodes out of sight: it has no `dec`, `decms`, `wait`, `busy`, `fail` or `fw`.

A dump is written when a time between two pictures handed to the display exceeds 2.5 frame times (`gap=` ms) or a decode
takes more than 50 ms (`decode=` ms): the frames handed over from 1 s before to 0.5 s after it, at most 60 and 30, from a
ring of the last 3 s (`StreamTestProbe`). At most three per phase, 5 s apart, none in the first 4 s. `first` is the host's
number of the first frame; then per frame, separated by `;`, whole milliseconds:
`host,rx,hand,dec,show,KiB`. `host` and `rx` are the time since the frame before by the host's stamp and by its arrival,
`hand` complete to handed to the decoder, `dec` from there until its picture came back, `show` from there until it was
handed to the display, then its size. `-` did not happen (`show`: the picture was replaced), `K` a key frame, `*` the
frame that triggered the dump, `!2` two frames lost before this one.

How to read it:

- `result` lines first: `own` against `again` tells how much heat and the game change by themselves; a smaller
  difference between two phases says nothing.
- `draw` under `rx` with `decms` low and `busy` about 1: decoding is not the limit; `skip` and `rep` high at once mean
  pictures and refreshes miss each other (pacing).
- `busy` growing over the seconds, `decms` with it: the decoder is slower than the stream. Both high but steady with `dec`
  at `rx`: the decoder keeps up and holds a standing queue (9 frames at 60 fps are 150 ms).
- In a dump, a gap in `rx` that `host` has too comes from the PC, one only in `rx` from the network, neither but a high
  `dec` or `show` from this device.
- `au` rising while `lead` falls: the sound runs dry; `au`'s second value rising: bursts.

The uploaded report keeps the newest 128 KiB of the log, so the test's lines stay under 90 KiB with every field and all
15 dumps (`aWholeTestFitsTheUploadedReport` writes such a test through the log's rotation, the scrubber and the cut); a
long stream after the test pushes them out. Not verified on a device: the phases on a real stream, the reconnecting on an
Apple TV, what the measuring itself costs there.

## Volume dial

The hardware volume keys show one display-only dial on iPhone and iPad, over the shell and the stream (stream menu
included), as DELOS for Android does (1.4.0, its `docs/gui/STREAM_MENU.md` §1.7): `VolumeDialHost` above the toasts,
centred 864 of the stage's 1080 pixels down, 248 stage pixels. Its body is one Liquid Glass circle (`GlassShape`, `panel`
role, tinted with the prototype's darker glass colour; one glass pass, its rim and light are the glass's own) with the
level ring on it (radius 91, stroke 8, filling from the level before the keys with the 420 ms spring), the output's icon
(speaker, headphones, headphones with a Bluetooth badge, muted) and the percentage. In the PlayStation palette on the
PlayStation tab and in a PlayStation stream, cross-fading 600 ms when the world changes while it shows. No focus, touch or
controller target. `VolumeHider` keeps a 1 px `MPVolumeView` just outside the corner of every foreground key window (re-attached when a window becomes key or a scene comes to the foreground), which makes iOS leave its own volume display out in the shell and in streams; the dial follows the
audio session's `outputVolume` (KVO) and the current route's first output.

How iOS decides (MediaPlayer and UIKit of the iOS 27.2 simulator runtime, disassembled 2026-12-05, and the state read
on the owner's iPad): the view's `MPVolumeSlider` registers with `MPVolumeHUDController` when it enters a window (only
while the system volume can be controlled), counts as on screen unless it or a superview is hidden or has an alpha below
about 1e-7 (no frame or bounds test, so a view outside the window counts), and its window's scene then lists the
slider's audio category in its client setting `audioCategoriesDisablingVolumeHUD`. On the iPad, in the shell, that
list held `Audio/Video` (the playback session's category) and iOS showed no display of its own. A console stream in
play-and-record showed it next to the dial; console streams therefore play back unless they need play-and-record
(`docs/PLAYSTATION.md`).

Motion (`VolumeDialMotion`, Android `VolumeHud.show`/`hide`): a 280 ms fade and a 620 ms 16 px rise, ease-out; 1.5 s after
the last change a 240 ms exit that fades and sinks the same 16 px together, ease-in; each phase starts from the frame
drawn, so a key during the exit brings it back from there; at once with reduced motion. The host draws these frames in a
`TimelineView` that runs only while a phase runs. A SwiftUI transition did not work here: its offset was not animated, so
the exit dropped the dial 16 px in one frame and only then faded it (owner's iPad, 2026-12-05).

Only a volume key shows the dial. A report of the same volume, one during or within 0.5 s after the app's own session
change (`AudioSessionChanges.during`, around every `setCategory`, `setActive` and route override of the stream, the
PlayStation session, the trailers, the intro and the interface sounds' category) or after a route change, interruption
or media services reset, and one with a new session setup (category, mode, options or output) within 2 s after such a
change (iOS may report a new setup's volume late) only becomes the level the next key starts from.
A PlayStation stream setting up its voice-chat session showed the dial by itself (owner's iPad, 2026-12-05). A new
setup on its own does not hold a key back: the interface sounds and a stream set their session without moving the
volume, so iOS reports nothing then and the first key's report is the first with that setup; taking it for the setup's
own volume showed the dial only from the second key (owner's iPad, 2026-12-05). When the app's own changes end
(`AudioSessionChanges.endedNotification`), the session's volume and setup become the next key's baseline at once. The end
is posted on a queue of its own, never on the thread that changed the session: the dial's observer runs on the main
thread, and a change waiting for it while the main thread waited for that change (the audio restarter's activation while
a console stream stopped) hung the Disconnect for good (owner's iPad, 2026-12-12).

Limits: iOS reports the volume, not the key, so Volume Up at full and Volume Down at zero show nothing, a key within 0.5 s
of a session change (2 s when it changed the setup) shows nothing, and the dial shows the percentage of iOS's 16 steps
(Android: 15). Apple TV's volume belongs to the TV or the receiver (the remote's volume button reaches no app) and the
Mac's volume keys belong to the system, which shows its own display; neither shows the dial. Android's DualSense level
matching has no counterpart: no DualSense audio path on Apple.

Limit, a console stream with the microphone: iOS shows its own volume display next to the dial (owner's iPad,
2026-12-05), and no public API keeps it away. The microphone's echo cancelling (`setVoiceProcessingEnabled`, as
Android records with `VOICE_COMMUNICATION`) switches the session to voice chat, which has a volume of its own, and the
volume view's slider stays bound to `Audio/Video`, so the scene hides the display only for that category. Measured on
the iPad with a diagnostic build (session set as the stream sets it, sound playing, the volume view re-created and
re-added after each switch): playback 0.80 → slider `Audio/Video`; play-and-record with voice chat, mixable or not,
1.00 → `Audio/Video`, also with a new view; play-and-record in the default mode 0.80 → `Audio/Video` (the media
volume), but turning voice processing on switched the mode to voice chat again (1.00). Re-creating the view after the
change therefore does not help, and setting the slider's category would need private API. The dial
still follows the voice-chat volume: the microphone's voice processing and engine start are the app's own session
changes (`MicrophoneCapture`), so their volume becomes the next key's baseline.

## The Metal renderer

The second path of decision L4 (issues #9 and #12; it also prepares #11 HDR and #13 PyroWave, which need to draw
themselves). `MetalRenderer` is a `VideoRenderer` that takes the same compressed `CMSampleBuffer`s as the display layer,
so `VideoOutput` and `VideoSamples` are unchanged:

| Part | What it does |
|---|---|
| `VideoDecoder` | A `VTDecompressionSession`: hardware decoding where the device has it (not required, so the simulator falls back to software), `RealTime`, one frame at a time in arrival order (no B-frames). The core's receive thread only hands a frame over: the decoding runs on the decoder's own thread (user-interactive), as Android's `MediaCodec` decodes apart from the thread that queues its input; decoding on the receive thread held it 1.5 to 7 ms a 1080p frame (below, "120 fps"). That thread calls VideoToolbox asynchronously with `checkbox_async_decode` (`kVTDecodeFrame_EnableAsynchronousDecompression`; VideoToolbox returns the frames in decode order, and a session that goes away waits for the frames still in flight first), else it decodes each frame before the next, until three or more frames have waited for it for half a second (`DecoderLoad`): from then on it is asynchronous too (Apple TV A12, 4K HDR at up to 145 fps, DELOS-apple#103: 112 ms in the decoder before, 8 ms asynchronously). At most 30 frames (a quarter second at 120 fps) wait for it; beyond that they are dropped and the stream asks for a key frame, and a flush drops them too. It outputs Metal-compatible, IOSurface-backed two-plane 4:2:0 buffers, 8 or 10 bits, video or full range, and measures the time from submit to output. A new format description (new parameter sets, another resolution) builds a new session; an error or an invalidated session (the app was in the background) makes the renderer refuse non-key frames until the next key frame, which `VideoOutput` turns into an IDR request |
| `FrameQueue` | Holds at most four decoded pictures; overflow discards the oldest. Phase lock makes a picture due at its host time plus the 99th percentile arrival (`ArrivalPhase`) and compares that with the refresh's latest drawing time; one due picture may wait behind the shown one, for a second at most, and a skipped callback's pictures are dropped. Warp at matching rates selects the oldest due picture and preserves one more. Balanced shows the newest due picture (at most one per 80 % of a stream frame) and, with none waiting at the callback, takes the next one decoded before the latest drawing time; Lowest latency does the same without the 80 % rule; Smoothest and Balanced with FPS limit show every due picture in turn and cut a backlog that lasted half a second (`RefreshRelease`, DELOS-android #173; before it Balanced kept one due picture and Smoothest two). Larger backlogs skip stale pictures; an oversampled Warp stream selects the newest due picture. Fake-clock tests cover selection independently of physical presentation |
| `CAMetalDisplayLink` | Supplies a drawable, CPU submission deadline (`targetTimestamp`) and estimated presentation time (`targetPresentationTimestamp`) on its own thread at the refresh plan's rate. GPU work may continue after the CPU deadline. The link owns presentation scheduling: timed-present variants are not used. A stopped ticker finishes its active callback before reattachment can encode with a replacement. Idle refreshes retain the layer's last picture; resize, upscaler changes and the launch arrival can redraw it without counting a new picture |
| `MetalFrameDrawer` | The pixel buffer's planes become textures through a `CVMetalTextureCache` (no copy), `VideoShaders.metal` converts Y'CbCr to RGB and the picture is placed on the drawable on black by the scale mode (`PictureGeometry`: Fit, Fill with the edges cut off through the vertex shader's crop, Stretch). `ColorConversion` reads range and bit depth from the pixel format and the matrix and transfer function from the buffer's attachments; BT.601, BT.709 and BT.2020 matrices, limited and full range, 8 and 10 bits. The transfer function stays as encoded and the layer is tagged with the matching colour space (BT.709, BT.2020, PQ, HLG): tone mapping and linearising for HDR start in the shader, where `VideoUniforms.transfer` is already passed. With the upscaler on, the picture is converted at its own size first and `MetalUpscaler` draws it |
| Arrival | The launch scene's arrival on the live picture (`LaunchArrival`, `arrivalFragment` in `VideoShaders.metal`). `startArrival(duration:)` starts it on the renderer's own clock; at each refresh the pose is computed for that refresh's presentation time from the exit's opening (0…1 over 1.7 s). From 30 % of the opening until its end the picture is converted into an RGB texture of its own size (8-bit, or half floats for 10-bit pictures, so HDR's encoded values pass unchanged), its mip levels are generated, and the pass draws it into the fitted rectangle: zoom (118 % with a blur of 20 source pixels, read from the mip levels, magnified with a cubic B-spline so that their texels show no squares, until 36 %), then a spring that settles to 100 % with a squash, a skew of at most 0.55°, a wave and an RGB split of up to 9 source pixels. At the end, or at `cancelArrival()` when the scene goes away early, the picture is drawn through the plain path again, byte for byte the picture without the arrival. `ArrivalRenderingTests` compares the pass with a CPU reference of the shader (0.012 per channel) and checks the blur, the identity and a 10-bit PQ picture in a half-float target; `ArrivalPipelineTests` drives it with a virtual clock |
| `MetalPipeline` | Serializes encoding and flush against the mutable drawer, and decoder submission against session invalidation; queue/counter updates use a separate short lock. A flush waits for the decoder before it takes the drawing lock, which the main thread and the display link's callback take too as a stream leaves the screen, so a decoder that hangs does not hold the interface. A two-drawing GPU cap applies with the upscaler on or off. Busy refreshes leave pictures in the bounded queue. Actual GPU completion releases the cap; no timeout pretends unfinished work completed. A ticket ledger separates selection, submission, GPU completion and positive drawable presentation feedback |

`checkbox_enable_view_top_center` places a picture that leaves room at the top: `PictureGeometry` puts Fit's viewport at
the top and lets Fill cut off only the bottom (Stretch fills the view either way); the display layer, whose gravity can
only center, gets a frame of the picture's own size at the top; `TouchSurface` measures touches against the same place.

For an observed PQ or HLG picture, `LayerRetagger` uses an `rgba16Float` drawable and enables the Metal layer's
extended dynamic range with the matching BT.2100 transfer tag; returning to SDR restores `bgra8Unorm` and turns EDR
off. The shader keeps the encoded transfer values: applying an EOTF again under a PQ/HLG layer tag would transform
them twice. `HDRRenderingTests` checks this layer configuration and actual offscreen 10-bit BT.2020 PQ/HLG drawing
against the CPU reference in a floating-point texture.

HDR streaming (issue #11) joins the pieces. **Offer**: `HardwareProbe` creates a hardware-required `VTDecompressionSession`
from generated 256 x 256 HEVC Main10 parameter sets and an AV1 Main 10 sequence header (`VTIsHardwareDecodeSupported` is
per codec and proves no profile); `DecoderSupport.device` adds `hevcMain10` / `av1Main10` only when the session exists.
`HDRDisplay` says whether the display shows HDR (iOS: potential EDR headroom above 1 or HDR10 among the HDR modes; Mac:
the screen's potential EDR value; tvOS: HDR10 among the system's HDR modes; HLG or Dolby Vision alone do not count, as
Android requires `HDR_TYPE_HDR10`). Settings → Stream → Video shows Android's "Enable HDR" row right under the codec (`checkbox_enable_hdr`,
also an app override) only with both, as Android hides it without an HDR10 display or a Main10 decoder, and also while it
is stored as on, so it can be switched off; its stored value never changes the request on a device without them. The
PlayStation settings follow the same rule (`ConsoleRows`), and a console is asked for HDR only with
both (`PlayStationStreamTarget.request`). `StreamPlan` then adds HEVC Main10 (HDR implies HEVC) and, with AV1
chosen, AV1 Main 10 to the formats and sends `hdr: true` in the launch request; the H.264 choice stays SDR. **Metadata**: while
the host's HDR mode is on, each key frame reads `LiGetHdrMetadata` (`DelosCommonGetHdrMetadata`, a flat C copy because Swift
cannot import the anonymous nested structs). `HDRMetadata` makes the 24-byte big-endian mastering display colour volume
(primaries green, blue, red as in the SEI, luminance as 32-bit 1/10000 nit) and the 4-byte content light level;
`VideoSamples` puts them in the format description's `MasteringDisplayColorVolume` / `ContentLightLevelInfo` extensions
(the display layer reads them there), and `VideoDecoder` copies them onto the decoded pictures, from which `LayerRetagger`
makes the Metal layer's `CAEDRMetadata` (HDR10 with the PQ one-unit-is-10,000-nits scale; the plain HLG description for
HLG; not on tvOS). **Depth**: the decoder reads the bit depth from the format (`hvcC` / `av1C`), asks VideoToolbox for P010
output for 10-bit streams and for 8-bit output otherwise, and makes a new session when the depth changes. **Display layer**:
`DisplayLayerRenderer.setHDR` sets `wantsExtendedDynamicRangeContent` while the chosen format is 10-bit (not on tvOS).
Verified by tests only: the pieces with fakes and CPU references; not verified: the look of HDR on an iPad or iPhone
display, the host's real metadata, a real HDR stream.

`RendererChoice` picks the renderer. Automatic is the Metal renderer (owner's decision, 2026-11-17: effects on the live
picture such as the arrival, frame pacing with the display link, the way to PyroWave) with its platform's output: a
`CAMetalLayer` on iPhone, iPad and Mac, and on Apple TV the system's video layer (`VideoLayerSink`, below). Where Metal
cannot start, the display layer takes over. The override `DelosRenderer` (the Debug info screen's renderer row, a launch
argument or a `defaults` value; honoured in every build, so a tester can compare) selects `metal` (the Metal renderer
with a `CAMetalLayer` on every device) or `layer` (the display layer alone):

    xcrun devicectl device process launch --device <id> --console io.github.meitoncz.delos.debug -DelosRenderer layer

There is no Settings row.

**Apple TV's output** (owner, 2026-12-21, DELOS-apple#103). A `CAMetalLayer` cannot ask for HDR on tvOS before 26
(`wantsExtendedDynamicRangeContent` is unavailable there, `preferredDynamicRange` is tvOS 26) and a 4K drawable costs an
A12 too much to hold 4K 60 HDR; Moonlight for tvOS hands its video to `AVSampleBufferDisplayLayer`, and Moonlight Pyro
hands it the HDR pictures its Metal decoder made. `MetalRenderer(output: .videoLayer)` keeps the pipeline (pacing, phase
lock, DELOS Tide, DELOS Pearl, Ambient, the arrival) and replaces its output:

- Refreshes come from a `CADisplayLink` on the renderer's thread (`VideoLayerTicker`); the refresh a picture is planned for
  is `targetTimestamp` plus `VideoLayerSink.leadRefreshes` (1, an estimate: the layer's lead time on a device is not
  measured yet).
- A plain picture (no arrival, upscaler, Tide, Ambient or top alignment; VideoToolbox's 4:2:0) goes to the layer as
  decoded, with its colour tags and HDR metadata: no GPU work; the layer scales it by the scale mode.
- A picture an effect draws is drawn into an RGB texture the size of the layer (`bgra8Unorm`, or `bgr10a2Unorm` for 10-bit
  pictures) and packed back to the decoder's two-plane format (`packBiplanar`, VideoLayerShaders.metal; x420 for HDR)
  with the decoded picture's tags, so the layer gets one format throughout. Once an effect drew, every picture is drawn
  until 3 s after the last one that needed it (`effectRelease`), so the layer does not switch kinds at every change.
- Pictures are shown at once, in the order they were drawn; an effect picture whose GPU work ends after a later picture
  was handed over, or after a flush, is dropped. The pool holds at most 6 pictures; past it a drawing is dropped.
- The layer reports no presentation per frame: a drawing counts as shown at its planned refresh, so on Apple TV the
  presented times, the render latency and "late" are estimates.

Verified by tests: the pack against the CPU conversion; the drawing order and the flush; the sticky release; a replay
through the pipeline (an arrival picture drawn and handed over at its GPU's end, a later plain picture handed over as
decoded, each counted as shown once). Not verified: the look of HDR from the video layer on a TV, the layer's lead time,
whether 4K 60 HDR now holds on an A12 (no Apple TV here).

The Release log (`StreamVideoLog`, every build; in the Debug info log a tester exports) has one `video:` line per plan
(with the screen's native size, scale and fastest refresh), one per layer format or colour change, and every 10 s the
counters' difference (`VideoRenderer.cumulativeCounters()`, which closes none of the statistics overlay's windows).

What a stuck-renderer watchdog can sample from either renderer is `VideoRenderer.presentationCounters()`
(`VideoPresentationCounters`: `totalFrames` shown plus dropped, `droppedFrames`, `accumulatedDelaySeconds`). For
`MetalRenderer` the total grows only while the display link runs (the view is in a window and the app is active), so a
watchdog compares it with the frames it submitted over a window of a second or more.

### Upscalers, scale modes and the refresh rate

The upscaler is **DELOS Pearl** (Settings → Display: `checkbox_sgsr`, `list_sgsr_quality`, `seekbar_sgsr_sharpness`,
`list_sgsr_supersampling_level`; DELOS-android #116), ported from DELOS for Android's `Pearl.java`, `PearlFilter.java`,
`NacreNet.java`, `PearlSteps.java` and their use in `DelosOutput.java` (:789-797): our own edge-adaptive upscaler of the FidelityFX Super
Resolution 1 kind, with steps for stream video (a light deblocking of the decoder's block grid, a light smoothing, a
sharpen and a clarity lift behind a noise gate) whose strengths a tiny trained net picks for every part of the picture
(owner, 2026-12-11).
Its Mode row offers Pearl (`pearl`, the default) and Sharpen only (`sharpen`), as on Android. MetalFX Spatial
(`standard`), which DELOS for Apple offered next to Pearl from 2026-12-11 so the two could be compared, was removed on
2026-12-12 once Pearl was final (owner, DELOS-android #116). A stored `pearl` or `sharpen` stays; `standard`, the older
MetalFX modes and unknown values read as Pearl (`UpscalerMode(value:)`, `SettingKey.migrated`). Pearl's compute kernels
run on every Metal GPU the app supports. The input is the decoded picture converted to RGB at the stream's size, its top
row first: 8-bit, or half floats for 10-bit streams, which keep HDR's encoded PQ/HLG values in 0–1.

| Mode (`UpscalerMode`) | Passes |
|---|---|
| DELOS Pearl (`pearl`) | One compute pass (`MetalPearl`, the `pearl` pass of the timer) of the kernels of `PearlShaders.metal`: `pearlDeblock` at the stream's size, `pearlNetFeatures`, `pearlNetContext` and `pearlNetHeads` at half of it, the steps' `pearlCdefStats` and `pearlCdefDirections` (per 4 × 4 cell and 8 × 8 block), `pearlSmooth`, the steps' `pearlChange` (at a quarter), `pearlDetail` with the Sharpness setting and the steps' `pearlCarry` at the stream's size, `pearlUpscale` into the output at the internal size (the steps run only while their inputs are there, [below](#pearl-steps)). Then `presentFragment` samples it into the picture's place (bilinear only) |
| Sharpen only (`sharpen`) | No scaling: `casFragment` (FidelityFX CAS on the five-sample cross) at the stream's size. A picture shown at its own size (no scaling or crop, no arrival, no DELOS Tide) is sharpened straight into its place on the view, as Android's output stage does; otherwise into a texture of the stream's size, then a plain bilinear presentation |

`PearlFilter` and `NacreNet` (DelosMedia) are the CPU references of the kernels and the one place their constants are
explained, ports of Android's `PearlFilter.java` and `NacreNet.java` with the same numbers. `PearlFilterTests` carries
Android's `PearlFilterTest` cases (black stays black, letterbox bars stay black, flat stays flat, the halo bound, the gate's
scale) and checks that the kernels carry the same constants; `NacreNetTests` carries Android's `PearlNetTest`: the CPU
reference against the PyTorch Pearl the net was trained through on Android's golden pictures (`Fixtures/nacre_golden.json`,
within 2e-4), weights files of the wrong shape refused, the Sharpness mapping, the residual's order. `PearlTests` compares
the kernels with the references: each kernel within 5e-6 at odd sizes, the whole chain within 5e-4 in floats (2.5e-3 at the starved end of the bit-rate input).

1. `pearlDeblock` smooths the decoder's 8 px block borders (between columns and rows 8k-1 and 8k, counted from the
   picture's top left), the vertical ones first, then the horizontal ones on that result. A border moves only where its
   BT.709 luma step is below 0.06 and both sides are flatter than 0.012 (a block edge on smooth content); its two pixels
   then move towards each other by (4 (q0 − p0) + (p1 − q1)) / 8, at most 0.03. Every pixel runs the same code on the
   four pixels of its border (Android's shader: a SIMD group always straddles the 8 px grid, so branches would make it run
   every path). It also makes the deblocked picture's local mean for the net: its BT.709 luma's mip level 2 (Android's
   mean pass), each texel the mean of a 4 × 4 block, an `r32Float` texture of floor(w/4) × floor(h/4) (at least 1 × 1; an
   odd last row or column of a level is left out).
2. The net (`NacreNet`), at half the stream's size (rounded up; an odd last column or row pairs with itself), per 2 × 2
   block of the deblocked picture: ten features (the block's four lumas minus their mean × 16, the mean, the largest
   five-pixel luma range × 16, the mean |luma − local mean| × 16, whether the column and the row lie next to an 8 px border,
   the HDR flag) and two inputs that are the same for the whole frame (the stream's bit rate and the upscale's scale,
   below), a 1 × 1 layer to six channels (`pearlNetFeatures`), a depthwise 3 × 3 and a 1 × 1 layer
   (`pearlNetContext`), a depthwise 3 × 3 with its taps two pixels apart and the nine raw heads (`pearlNetHeads`), ReLU
   after each layer, every 3 × 3 repeating the edge. The layers are half floats of four channels per texture, as Android's
   RGBA16F; the heads go to three half-float textures by the pass that reads them: deblock and smoothing (`rg16Float`),
   detail strength, gate scale and clarity (`rgba16Float`), and the residual of the block's four pixels (Android: heads
   0–3, 4 and 5–8).
3. `pearlSmooth` mixes the deblocked picture into the stream picture by the deblock map k = 2 σ(z₀) (0–2; next to the
   grid's borders only: elsewhere the deblocked picture is the stream picture), then mixes a 3 × 3 blur (1 2 1 × 1 2 1)
   of that in by the smoothing map σ(z₁). The maps are the heads read bilinearly at each pixel's centre. It also makes the
   smoothed picture's mip level 2, the clarity's local mean.
4. `pearlDetail` works on each pixel of the smoothed picture: Sharpen only's CAS at strength s = 1.4 σ(z₂) + 0.3 ×
   Sharpness (at most 1.4; peak lobe 0.2 √s, `PearlFilter.sharpen`), then the clarity lift of the result's luma against the
   mean read bilinearly, c × d / (1 + |d| / 0.06) with c = 0.8 σ(z₄) + 0.15 × Sharpness, added to R, G and B alike; both
   faded in by a noise gate: nothing where the five-pixel luma range is below 1/255, full above 6/255, both thresholds
   scaled by 4^tanh(z₃); then the net's residual, 6/255 tanh(z₅₊ᵢ) for pixel i of the 2 × 2 block (top left first, row
   by row), added to R, G and B; clamped to 0–1. Sharpening at the stream's size lifts the stream's own finest detail,
   which a sharpen after the upscale hardly reaches.
5. `pearlUpscale` reads twelve pixels around the 2 × 2 quad of each target position (pixel centres on pixel centres). The
   gradient of a cheap luma (R/2 + G + B/2), weighted bilinearly over the quad, gives the edge's direction, and how
   steadily the quad's neighbours step gives how much of an edge it is; the Lanczos-2-like kernel narrows across the edge
   and lengthens along it, and the result is clamped to the quad's range per channel, so this step never rings. The taps'
   offsets in the kernel's frame are multiples of two vectors (Android's shader); for the app's 8-bit and half-float
   pictures (`pearlUpscaleHalf`) the offsets and the kernel's weights are half precision, the colours, their sum and the
   edge analysis float (Android: colours and weights mediump).

The deblocked, smoothed and detailed pictures have the stream picture's format, `rgba8Unorm` for SDR and `rgba16Float`
for 10-bit (Android: RGBA8 and RGBA16F); the upscale writes the output directly. The kernels compile in Metal's safe math
mode, the arithmetic of Android's highp GLSL and of the reference: fast math moved single pixels by up to 4e-4. The heads'
squeezes (σ, tanh), the divisions and the square roots take the fast variants by name, a few units in the last place
like GLSL's (the IEEE ones cost the upscale and the detail pass over a quarter of their time). The kernels run at any
output size, so Pearl also runs for a stream as large as the picture or larger, as on Android. Ten-bit streams run the same
steps on their PQ or HLG code values; the net gets the HDR flag from the drawing's colour conversion
(`ColorConversion.isHDR`; Android: the DELOS output's HDR state).

The net, **Nacre** since 2026-12-13 (the name is never translated; since the same day Nacre 1.2, trained as Nacre 2), has its weights in `nacre.json`, a DelosMedia resource
that is byte for byte Android's `assets/delos/nacre.json` (written there by `tools/pearl/export_weights.py`;
`NacreNet.parse` refuses another format or shape). A retrained net of the same layout swaps in by replacing it and
`Fixtures/nacre_golden.json` with Android's. A gap against Android: Android
turns the weights into GLSL constants in the net shaders' source when Pearl starts (`NacreNet.glsl` at the
`// PEARL_NET_WEIGHTS` line); the Metal library is compiled with the app, so the weights reach the three net kernels as one
constant buffer (`NacreNet.constants`: each layer's weights row by row, then its biases, in the order l1, dw2, pw2, dw3,
head; layer 1 with its ten feature columns only and no bias) and the channel and head counts as the function constants `CHANNELS` and `HEADS` of their pipelines, which keep the
loops as fixed as Android's constants do. Without the weights Pearl draws nothing (the drawing fails; sixty in a row switch
the upscaler off).

The shipped net is Nacre 1.2 (weights format 3: thirteen inputs, the last three named `q`, `scale` and `out`). Its three
inputs that are constant over a frame fold into layer 1's bias on the CPU once per frame (`NacreNet.l1Bias`: b[c] +
W[c][q] qn + W[c][scale] sn + W[c][out] on), which `MetalPearl` hands `pearlNetFeatures` as bytes (buffer 2, one float per channel; Android: the
features pass's `l1Bias` uniform), so the kernels' per-pixel work is unchanged. The scale input is sn =
clamp((output height / stream height − 1.5) × 2, −1, 3) (0 at 1.5 ×, 1 at 2 ×; 1:1 and downscales as 1 ×), from the size of
Pearl's output; the output-height input on = clamp(2 log₂(output height / 1440), −2, 2) (`NacreNet.on`) from the same
height (Nacre 1.2 was trained to pick about the same crispness on every screen size; Android's docs/PEARL.md "Nacre"). The bit-rate input is qn = clamp((log₂ bpp + 3) / 3, −1.5, 1.5) (0 at 0.125 bits per pixel, 1 at 1), of
the bits per stream pixel `PearlQuality` measures as the net was trained: the sizes of the last 30 frames (I-frames
included; the decode units of one frame add up to that frame), bits over frames × stream pixels, kept within 0.01–0.3 bpp
(`NacreNet.qMinBpp`, `qMaxBpp`; near-clean PC streams run as at 37 Mbps at 1080p60). Before the first frame the configured
rate stands in (hosts send less than it: CBR without filler). `VideoOutput` makes one per stream in `setup` from the
configured bitrate (`configure(bitrateKbps:)`: the PC stream's plan, the PlayStation session's request) and the negotiated
size and frame rate, counts every frame from the core's `submit` and the PlayStation path's `submit(annexB:)` (Android:
`MediaCodecDecoderRenderer.submitDecodeUnit`), and hands it to the renderer (`VideoRenderer.setPearlQuality`); the
drawing thread reads its `qn` (an atomic float) for each upscale. `PearlQualityTests` carries Android's `PearlQualityTest`;
`NacreNetTests` checks the golden pictures each at its bit rate, scale and output height and that the maps move by less than 0.05 per 10 %
bit-rate step; `PearlFilterTests` runs black, flat, halo and letterbox at qn −1.5, 0 and 1.5 (black, white and flat also
at the smallest output, 1440 and 2160); `PearlTests` compares the kernels with the reference at several qn.

The net Pearl runs is the **Neural model** setting (`list_pearl_net`, `PearlNet` in `VideoOptions.swift`, Android's
`PearlNet.java`): Settings → Display and the stream menu's Upscaler page (before Sharpness) list the models this build
ships, today only Nacre 1.2 (owner, 2026-12-13, after comparing it live with its faithful variant and with gq1, which were
then removed, DELOS-android #274). `UpscalerSettings.net` carries it to the renderer; `MetalUpscaler` starts Pearl again
with a new model at its next picture; a stored model this build no longer has reads as the default. A new model is one
more `PearlNet` case with its own weights resource. The row, like the supersampling quality, shows only in DELOS Pearl mode
(owner, 2026-12-14; `StreamSettingsForm.shown`, Android's `rowShownFor`: Settings, an app's settings, the PlayStation
settings and the stream menu leave it out in Sharpen only rather than greying it out). In the stream menu both rows stand
under Mode in one inset group (`InsetGroup`, Android `ui/InsetGroup.kt`, owner's variant D, 2026-12-14): a faint sub-card
that opens and closes on the geometry spring when Mode changes, its rows rising in after it and fading out before it closes,
the card's height following it (`StreamMenuLayout.naturalHeight(rows:insetRows:)`). Its glyph is
Android's local `NEURAL_MODEL` (U+F159, `Symbols.neuralModel`), copied with the fonts by `tools/fonts/sync_symbols.py`.

**Stream QP** (DELOS-android #116, Android's docs/PEARL.md "Stream QP"; the input of Pearl's steps, below): `PearlQuality.qp`
(`StreamQp`) reads every frame's base quantiser and type from the bitstream with `StreamQpParser`, ported 1:1 from
Android's `StreamQp.java` and `StreamQpParser.java` (same fields, limits and constants): H.264 and HEVC from the PPS's
initial QP plus the first slice's `slice_qp_delta`, AV1 from `base_q_idx` (a hidden frame shown later gets its own
through the reference slots), no decoder API. `VideoOutput` feeds it each assembled frame (the core's `submit`, the
PlayStation path's `submit(annexB:)`; here a key frame's unit carries its parameter sets, so its size includes them).
The drawing thread can read `frame` (one atomic value: read or not, QP, intra or inter, near-empty and below-mean, an
11-bit picture counter, the unit's bytes), `qstep(_:)` (2^((QP − 4) / 6) for H.264 and HEVC, AV1's 8-bit quantiser / 8)
and `meanQstep` (geometric mean over the last 30 read pictures). An inter picture is near-empty below 0.006 bits per pixel
or when it is smaller than a fifth of the mean size of the 30 pictures before it (`nearEmptyRatio`, `belowMean(_:)`: a
repeated frame among moving ones; on the steps bench's 30-in-60 streams 90 % of VideoToolbox's repeats, no new picture).
The drawn picture's own record: `VideoOutput` tells `queued(ptsUs:)` the presentation time each picture goes into the
decoder with, and the drawer looks the drawn frame's `sourceTime` up with `drawn(ptsUs:)` (the last 32 pictures; 0:
unknown). Android also records the render timestamp each frame is released with (`released`), as its SurfaceTexture
frames carry no presentation time; VideoToolbox's frames carry theirs, so that step has no Apple counterpart. Damaged or
unknown syntax gives an unread picture, never a trap; the next parameter sets or key frame recover. Every 5 s the receive
thread logs `Stream QP 5.0 s: … pictures, QP min … avg … max …, Qstep avg …, … intra, … near-empty, … unread, drawn …
known … unknown` (tag `Stream`). `StreamQpTests` carries Android's `StreamQpTest` on the same fixtures
(`Fixtures/streamqp`: x264, x265, VideoToolbox and SVT-AV1 encodes checked against FFmpeg's `trace_headers`), the damage
and noise rounds, the below-mean rule, the drawn picture's look-up and the summary.

<a id="pearl-steps"></a>**Pearl's steps around the net** (DELOS-android #116, 2026-12-12; Android's docs/PEARL.md "Steps
around the net" and its bench evidence there), ported 1:1 from Android's `PearlSteps.java` and their GLSL twins:
`PearlSteps` (DelosMedia) is the CPU reference and the one place their constants are explained, the same numbers.
Their strengths follow the stream's mean quantiser step Q (`StreamQp.meanQstep`, never one picture's); with Q unknown the
CDEF, the still blend and the carry are off. σ(Q) = 0.4 Q^0.65 code values.

- **Reuse of a near-empty frame** (`reuseNearEmpty`): without DELOS Tide and without the arrival, a frame below the mean
  (`StreamQp.belowMean` of the drawn frame's record) whose drawing settings did not change (`MetalFrameDrawer`'s
  `UpscaleKey` apart from the frame) and whose decoded picture moved by less than 16 code values in every sample of the
  repeat test's grid since the picture Pearl last drew (`PictureChange`, `reuseMaxChange`) presents Pearl's last picture
  again without any pass. `PictureChange` is Android's grid (64 × 36 cells of 4 × 4 samples), also behind DELOS Tide's
  repeat test (`FramePictureCadence`); a gap kept from the Tide port: it reads the decoded Y'CbCr planes on the CPU
  (Android draws the converted RGB grid on the GPU), here only for a frame below the mean, so the drawer keeps the decoded
  frame Pearl last drew as the reference rather than its grid.
- **CDEF** (`cdefStrength` 4 × √(Q/16), at most 15; `cdefSecondary` 0.25, `cdefDamping` 4, `cdefEdgeLo`/`Hi`
  0.08/0.2): `pearlCdefStats` per 4 × 4 cell of the deblock mix (luma minimum and maximum, the structure tensor's sums
  gx², gy², gx gy), `pearlCdefDirections` per 8 × 8 block (0 where the block with its 4 px apron spans less than 0.08 of
  luma, else 1 + the direction of AV1's eight along the tensor's lines, an `r8Uint` texture), then `pearlSmooth` filters
  each pixel of a flagged block along it (primary taps ±1, ±2 px, weights 4 and 2 of 16; secondary taps 45° either side,
  2 and 1, at a quarter; AV1's `constrain`; kept within the taps' range; 8-bit units), mixed in by smoothstep(0.08, 0.2) of
  the luma range of the pixel and its twelve taps, before the net's 3 × 3 blur of the unfiltered mix. The deblock mix is
  not stored: `pearlCdefStats` and `pearlSmooth` make it from the stream picture, the deblocked one and the net's deblock
  map, the same expression (Android stores it in RGB10_A2); `pearlSmooth`'s tile holds two rings around it for the taps.
- **Still blend** (`stillBlend` 0.5, `stillT` 0.75 σ): `pearlChange` makes the largest change of the deblocked picture's
  4 px means (`pearlDeblock`'s mean of this picture and of the last one, two in turn) over each texel's 3 × 3; `pearlDetail`
  then mixes 0.5 (1 − smoothstep(t, 2t, Δ)) of Pearl's last result in, Δ read bilinearly.
- **Detail carry** (`carryWeight` 0.85 only with DELOS Tide's motion, `carryLimit` 8/255, `carryAgree` σ,
  `carryEnergyLo`/`Hi` 1.1/1.6): `pearlDetail` writes its gate into alpha and, while Tide runs, its result's luma
  (`r16Float`); `pearlCarry` adds clamp(w (H_prev − H), ±8/255) to R, G and B, H the fine band (luma − its 1 2 1 blur)
  of the 3 × 3 at the pixel now and at the pixel moved by its cell's integer vector in Pearl's last result, w = 0.85 ×
  agreement of the blurs × the history's fine-band energy over this one's × the gate. The motion is `MetalTide.pearlMotion`:
  the field Tide's warp samples (the camera's ladder, the best of nine or the median) of its newest pair, scaled to stream
  pixels with Apple's flow orientation (`sign`), nil when that pair has no field or the picture starts over or is a cut;
  Tide's redraw of the same picture carries without motion. Pearl draws a picture before Tide takes it into its ring, so
  the newest pair's motion stands for the motion since Pearl's last picture [INFERENCE: steady motion]; on a fast pair
  Tide estimates the next pair in a command buffer of its own, committed before the drawing's, so the carry then reads
  that pair's own motion.
- **Grain and deband** (`grainAmplitude` 0, `debandK` 0) and the **QP gate scaling** (`qpGateExp` 0): implemented, off.
  Deband (`pearlDetail`) and grain (`pearlGrainMeasure`, `pearlGrainDetect` at half size, added in `pearlUpscale` from a
  64 × 64 `r32Float` tile) are compiled in only while on, as the function constants `DEBAND` and `GRAIN` (Android's
  `PEARL_DEBAND`, `PEARL_GRAIN` defines); the scaling is `pearlDeblock`'s and the gate's `qpScale` uniform.

Pearl keeps its last result, its luma and the deblocked picture's means (two of each, in turn) and forgets them when the
stream's size or format, the HDR state or the Sharpness changes; DELOS for Apple has no net strength to change (Android's
`NacreNet.strength`). `PearlStepsTests` carries Android's `PearlStepsTest`: each step's behaviour and the CPU reference
against Android's PyTorch ground truth (`Fixtures/pearl_steps_golden.json`, Android's `pearl_steps_golden.json`: each step
within 2e-6, deband 1e-5, grain 2e-5, the CDEF codes and the hash exact), and the reuse's grid test. `PearlFilterTests`
checks that the kernels carry the steps' constants, directions and hash. `PearlTests` runs the kernels over three
pictures in a row (a picture; its right half moved 3 px and softened, with that motion in the field; Tide's redraw of it;
mean Qstep 20) against `PearlSteps.frame`: within 1.5e-5 in floats at 122 × 90, 61 × 45 and 40 × 30, SDR and HDR (and
the comparison can fail: the CDEF and the carry changed those pictures); with deband, grain and the QP gate scaling on
within 0.003 code values. `PearlBenchmark` times Pearl with and without the steps: on the Mac (M6), 1080p → 2752 × 1548, random pixels (every block an edge, the CDEF's worst case), every step on with the carry without motion, 1.08 ms before and 2.03 ms with the steps (CDEF cells 0.16, directions 0.03, the smoothing +0.5, change 0.02, the detail pass +0.07, carry 0.21 ms); a cell per thread made the CDEF cells 0.75 ms, a threadgroup's shared lumas 0.16-0.29.

Two passes differ in their arithmetic's order of work, not in their results (both within 1.2e-7 of the reference): a
threadgroup of `pearlDeblock` and `pearlSmooth` works on a 16 × 16 tile (`MetalPearl.tile`, the kernels' `TILE`). The
deblocking smooths the vertical borders of the tile and of two rows above and below it once into threadgroup memory and
the horizontal ones from there (Android's shader runs the vertical step up to four times per pixel); the smoothing mixes
the tile and the ring around it once, reading each pixel's maps once (Android mixes in a pass of its own, stored with two
more bits). Each then writes its tile's 4 × 4 texels of the mean from the values before they are stored, so no pass makes
the means (Android: a small pass each, from the stored picture, whose 8-bit rounding the means here leave out). The other
kernels run in 16 × 16 threadgroups too.

The Sharpness setting (default 0) is extra sharpening (`UpscalerSettings.effectiveSharpness`, Android's
`effectiveSharpness`): with Pearl it adds to the net's maps, 0.3 × setting to the detail strength (capped at 1.4) and 0.15
× setting to the clarity (`NacreNet.sharpnessDetail`, `sharpnessClarity`), and the presentation only resamples
(Android's `supersample_present.frag`); Sharpen only starts from 50 % (`50 + setting / 2`). Each mode keeps its own
Sharpness (owner, 2026-12-14): `seekbar_sgsr_sharpness` always holds the current mode's, the other one waits in
`ui_sharpness_<mode>` (`UpscalerMode.parkedSharpnessKey`), and a change of the mode parks the current value as the old mode's
and brings back the new one's (`UpscalerMode.sharpnessSwap`; a mode never left keeps the current value). Settings writes it
in `StreamSettingsForm.settled`, the PlayStation settings in `PlayStationSettings.choose`, the stream menu's Mode row in
`UpscalerSettings.switchMode` (the parked values come with the stream's `upscalerSettings` and are kept with the menu's
other upscaler values, `UpscalerSave`); an app's Sharpness row stores the parked values with its own
(`GameSettingsOverride.Key.storedKeys`).

`UpscalerDimensions` gives the presentation size (the picture's rectangle, even) and the internal size: a stream that
already has the presentation size (within 2 pixels) is supersampled at 4/3 of it at level 1 ("1.33×") and twice it at
level 2, within 3840 × 3840, 3840 × 2160 pixels and the GPU's texture limit; otherwise the internal size is the
presentation size, which Pearl writes directly (Stretch included). Pearl's pictures and the net's textures are made again
when the stream's size or bit depth changes, its upscaled picture and its output when the internal size or bit depth changes.
A drawing of the same frame again (a resize, the arrival) presents the upscaled picture again unless the Sharpness
changed, which Pearl and Sharpen only apply before the presentation; during the arrival the upscaled picture is what the
arrival poses. Sharpen only at the picture's own size keeps the converted picture instead and sharpens it again; its passes
are all in the drawing's one command buffer.

The sizes the user sees come from the same rule before a frame is drawn: `UpscalerSizes.plan` composes `PictureGeometry`
and `UpscalerDimensions.plan` for a stream on a display, and the drawing reports `UpscalerSizes` in the counters.
`UpscalerSizePlan` (DelosUI) holds the stream, the display's panel in landscape and the scale mode; `UpscalerSizeText`
words it. Settings adds a note to the resolution, upscaler and mode rows
("Upscaler: 1440 × 1080 → 2752 × 2064 on this display.", supersampled, or not enlarged), names each supersampling level
with the size it renders a display-sized stream at ("1.33× · 3226 × 2224"; the bare factor where the size is over the
limit) and says when the stream is not at the display's size. The impact chips of the supersampling row dim while it does
nothing; the mode row's GPU chip is Medium for Pearl and Low for Sharpen only (Android's `SettingsImpact.kt`). The stream
menu's Enabled row carries the same note and its level row the same names; it keeps the level row
while the stream has the picture's size and a level fits
(Android's `isSupersamplingMode`), so a 2× that does not fit can go back to 1.33×. On a 13" iPad Pro (2752 × 2064) the
display's own resolution fits neither level (4/3 is 3668 × 2752), on an 11" iPad Pro (2420 × 1668) only 1.33×.

Names and icons follow Android: the Settings row is "DELOS Pearl" with "Upscaler" under it and the Beta badge, and search
still finds it by "upscaler"; the stream menu's tile is "Upscaler" (or "Supersampling") with the Pearl glyph (U+F158,
`Symbols.delosPearl`), its page "DELOS Pearl" with the glyph before it and "Upscaler" or "Supersampling" under it; DELOS
Tide's tile and page use the Tide glyph the same way. The statistics row is "Pearl".

Measured on an M6 Mac (`PearlBenchmark`: the compute pass as the app encodes it, timed by the GPU's timestamps at its
start and end like the statistics' timer, and each kernel alone in its own encoder; the best of five medians of 30, Sharpness
0, an 8-bit picture). The Mac was shared with simulators, so a figure moves by up to a third between runs; the ranges are
those of three rounds alternating main at 93a5d7c7 and the faster kernels (2026-12-12), the pass as a whole:

| Stream → output | Before (ms) | After (ms) | Kernels alone, before → after (ms) |
|---|---|---|---|
| 1280 × 720 → 1920 × 1080 | 0.68–0.89 | 0.49 | 0.67–0.69 → 0.49–0.50 |
| 1920 × 1080 → 2752 × 1548 | 2.02–2.10 | 1.27–1.40 | 1.49–1.63 → 1.09–1.11 |
| 1920 × 1080 → 3840 × 2160 | 2.71–2.82 | 1.77–1.84 | 2.44–2.48 → 1.43–1.63 |

The kernels alone at 1920 × 1080 → 2752 × 1548, the middle round, before → after: deblock (with its mean) 0.16 → 0.13,
net 0.09 + 0.07 + 0.07 → 0.08 + 0.06 + 0.06, smoothing (with its mean) 0.25 → 0.23, detail 0.23 → 0.17, upscale 0.75 →
0.37 ms. Each step on its own: the upscale's tap offsets as multiples of two vectors 5 %, its weights in half precision
another 14 %, the fast divisions and square roots another 29 % of the upscale and 27 % of the detail pass; the
branch-free deblocking 11–15 %; 16 × 16 threadgroups 10–17 % of the net's context and heads. The pass as a whole costs
more than its kernels alone at 1080p streams (0.2–0.3 ms; none at 720p), the same with an encoder per kernel, likely the
drain between its seven dependent dispatches. Before the net (main at d7046614) the pass took 0.52–0.54, 1.45–1.53 and
2.55–2.79 ms (Android's GLES Pearl on this Mac: 1.39 → 2.92 ms at 2752 × 1548 with the net, 2.79–2.85 ms after Android's
own speed-up). The learned Pearl has not been compared with the device's output yet (before the net, on two of Android's
540p stream-degraded pictures, `cyberpunk-a_110` and `cyberpunk-a_80`, the 1080p output matched the Odin's at 72.3–72.6
dB PSNR at Sharpness 0 and 68.4–68.7 dB at 100). Not measured: an iPhone, an iPad or an Apple TV, whose GPUs have far less
headroom than the Mac's.

What else was tried to keep the GPU time down, each against the kernels above on the same pictures (2026-12-11 and
2026-12-12; for Android to weigh too):
- The net as one kernel: a 16 × 16 threadgroup tile computing the first layer for the tile and the 3 half-size pixels
  around it (the two depthwise 3 × 3s' reach) and the second for 2 around it in threadgroup memory, then the heads; also
  with the deblocked lumas and mean texels under the tile read once into threadgroup memory. Results within 5e-6 of the
  reference, as the three kernels, but slower: 0.32–0.45 ms against 0.23–0.27 ms at 1920 × 1080, the halo computes the first layer 1.9 times
  over and 12–21 KB of threadgroup memory leave a GPU core one or two threadgroups. The context and heads layers as one tile
  kernel (9.6 KB): no gain beyond the runs' noise. Dropped.
- The smoothing inside the detail pass: the clarity's mean is a 4 × 4 box mean of the smoothed picture read bilinearly, so
  a detail tile needs the smoothed picture 4–6 pixels around it (2.25 times the smoothing for a 16 × 16 tile) or a pass in
  between. Kept as two passes, the mean folded into the smoothing (above).
- The net's maps read through the texture unit's linear filter, as Android reads them: under a tenth faster on the
  smoothing and detail kernels, but up to 3e-3 from the reference in the output. Dropped.
- The deblocking and the smoothing per pixel, as Android's shaders run them: the tiled kernels above take about a third
  (deblocking) and two thirds (smoothing) less.
- 16 × 16 threadgroups for the detail and upscale kernels: no gain (they take them with the others).
- The net's channels as four-wide vectors (Android's shaders): no gain, an Apple GPU works on one value per thread at a
  time. Dropped.
- The net's maps under a smoothing tile read once into threadgroup memory (bilinear reads from there, exact): no gain.
  Dropped.
- The upscale's colours and sum in half precision too, as on Android: no faster than the weights alone, and 4–5 dB
  further from the reference for 8-bit pictures (60.3–60.7 dB against 64.3–65.4 dB). Dropped.
- The gate's power and smoothstep with the fast variants: no gain. Dropped.
- The means as a pass of their own (Android's way): folded into the tiles they cost the deblocking and the smoothing under
  0.015 ms at 1080p, less than a dispatch. Kept folded.
- Committing Pearl's command buffer apart or earlier (Android's flushes): encoding Pearl takes the CPU 0.01 ms, so the
  GPU would start at most that much earlier. Not done.

The load: at most two drawings of GPU work in flight, including with the upscaler off. Refresh callbacks blocked by
that cap are counted as GPU-busy callbacks, not discarded pictures; queued pictures remain subject to the queue's
normal bounds. GPU time comes from command-buffer timestamps.

The frame budget (Android `FrameBudget.java`, docs/FRAME_GENERATION.md "Frame budget note" in DELOS for Android; owner,
2026-12-12): nothing is shown during the stream. While the upscaler or DELOS Tide runs, one-second windows
(`FrameBudgetMeter`) count the frames due (each decoded picture and each refresh Tide fills, plus Tide's steps whose refresh
had passed, `TidePlan.late`) and the frames missed (a drawing whose GPU work ended after its refresh, `gpuFinishedLate`, and
those passed Tide steps). A refresh blocked by the in-flight cap is not a miss here: its picture stays queued and is shown on
the next refresh. The earlier `OverloadDetector` counted those blocked callbacks (more than 20 %) and the GPU time (above
90 % of the frame period) and showed a "too heavy" toast on an iPad that kept every frame; it was removed. The windows go
into `FrameBudgetTally` per combination (`FrameBudget.combination`: requested refresh rate = frame rate × Tide multiplier,
upscaler mode or off, supersampling level where the mode scales, Tide multiplier; the stream menu's live changes start
another). When the stream screen ends, every combination measured for at least 30 s gets a verdict (more than 5 % missed
is a miss) and `FrameBudgetStore` (UserDefaults, `frameBudget.<combination>`, shared by all profiles and hosts) keeps a
miss with whether supersampling ran, or removes it when the budget was kept. The Settings help of the DELOS Pearl,
supersampling and DELOS Tide rows then ends with `help_note_frame_budget_supersampling` or `help_note_frame_budget` for
exactly that combination (`StreamSettingsForm.details`). Nothing is switched off. Sixty failed drawings in a row switch the
upscaler off for the stream (`upscalerStatus` = unavailable) and the picture is drawn directly. The display layer draws no
shader: a requested upscaler is unavailable there. `VideoRenderer.setUpscaler`, `upscalerSettings`, `upscalerStatus`
(off, starting, stopping, on with the mode, unavailable), `isSupersampling` and `setScaleMode` are what the stream menu's
Upscaler page uses.

The GPU fit (Android `GpuFit.java`, docs/FRAME_GENERATION.md "GPU fit" in DELOS for Android; owner, 2026-12-13, under full
load and three levels 2026-12-14): when the settings shown rest at sizes nothing was measured for (`GpuFitAsk`: 600 ms after the
player chose them, 4 s after the screen opened, and never while a finger scrolls the list), `GpuFitRunner`
runs `GpuBenchmark` in the background: Pearl flat out for 3 s (warm-up), then Pearl's picture from the stream to its
internal size with every step on, Tide's first frame of a pair (new picture, motion estimation and frame) and a further
step at the panel's size, each back to back for 1 s, and one copy to the panel for 0.5 s. At most two command buffers are
in flight (a `DispatchSemaphore` signalled by each completion handler), nothing waits after a pass, and a pass's cost is
the wall time from the first commit to the last completion over the passes (at least 8): a GPU that is drained after every
pass clocks down between them (iPad Pro 13" M5: Tide's first frame read 9.1 to 14.5 ms at one size, and Pearl plus Tide
at 1920 × 1200, 60 fps was refused though it ran fine). `GpuBenchmark.runAll` measures several sizes in one go; with more
than one it measures Pearl at the first size again at the end and, when the warm chip is more than 5 % slower, scales
every cost by that (the heat); when the start was more than 5 % slower than the warm chip, the start was disturbed and the first size is measured again, the second result kept. `GpuFitStore` (UserDefaults, `gpuFit.cost.<sizes>`, kept until `GpuFit.revision` changes,
not on app updates) keeps the costs, the heat (a later single size is slowed by it) and whether the device benchmark ran
or was skipped; `GpuFit` decides by load, the work's share of a game frame: up to 0.8 it fits (green), up to 1.0 it is on
the edge (yellow, allowed), above it is too slow (red) (Pearl: the presentation plus one picture; Tide: the presentation on
every refresh, Pearl's picture when it runs, the first frame and every further step), and Tide has no room when a game
frame spans fewer than two refreshes. `GpuVerdict.pearlFits` and `tideFits` mean "may run": not red, or red with Ignore
benchmark limits on (`checkbox_ignore_gpu_fit`, off; Tide without room never runs). `StreamSettingsForm.isEnabled` greys
out Pearl's switch and neural model (the Mode row stays open for Sharpen only) and the Tide row while their feature is off
(one that is on stays open so it can be turned off). `gpuFit` gives the result (`GpuFitNote`: fits, on the edge, too slow
or testing, with its sentence), shown as a `ToneDot` (steady yellow `warn` for the edge, pulsing yellow `busy` while
testing) before the value of Pearl's switch, its supersampling and the Tide row and as `GpuFitHelp` (a `StatusPill` and the sentence in the tone colour) between the help panel's
icon disc and title, or at the top of the compact help dock, in Settings, the PlayStation settings and a game's settings.
No benchmark runs during a stream (owner, 2026-12-14: its full load slowed a stream's Pearl and Tide): `StreamScreen` holds
`GpuFitRunner.gate` (`GpuBenchmarkGate`) while it is shown; every `GpuFitRunner` benchmark waits until no stream holds it,
then 4 s more, and a running one asks the gate before every pass (`GpuBenchmark.Stop`), stops there when a stream started
and runs again after it. Greyed-out rows are faded to 45 % and desaturated (`Greyed`), their dot keeps its colour. `GpuFitRunner.prewarm` measures
the current profile's, the PS5's and (once it has settings) the PS4's sizes 4 s after start, one at a time (not on Apple
TV). The device benchmark (`DeviceBenchmark`, `DeviceBenchmarkScreen`, Android `DeviceBenchmarkScreen.kt`, prototype variant A)
measures those sizes and the resolution classes of the profile's aspect ratio from HD up to the panel (at least Full HD, at
most 4K), then the same sizes in HDR on an HDR display, in one `runAll`, and replaces every earlier cost. Each result cell shows SDR above HDR, each with its tag; the own row reads "Your setting · HDR" under its size when the profile streams HDR. It shows after the
first run's tutorial (whose end page then says so and starts it), at once at a start when this revision has not run or been
skipped (the app opens on it, over the start screen), and from Settings → Display → Run the device benchmark again; B skips
and stops it. Its ring moves only when a whole size is measured (`DeviceBenchmark.span`, time-weighted: warm-up 3 s, 3.5 s a
size, heat check 1 s), each move on the step spring (`Motion.stepStiffness` 25, `stepDamping` .65, `StepSpring`), run to its
end within 0.0001 of the ring and rested 400 ms before the next (`RingSteps`); a finished run fills the ring before the
result shows. The result is two slides under glass page dots (prototype `f.html`, variant F2): the table with Continue and Run
again (L1 / R1 move the frame rate there only), then "Your device" with OK; the dots stay while the slides glide between
them like the tutorial's pages, both ways (`AnyTransition.pageSlide`, PageSlide.swift, Android's `pageSlide`: the new page
fades in 520 ms after 120 ms and glides a sixth of its width in on `Motion.easeOut` over 720 ms, the old one fades out in
260 ms and glides an eighth the other way on `Motion.easeIn` over 420 ms; reduced motion only fades); B on the second slide returns to the first, Run
again starts on the first; the pills carry no button glyph, the hint bar names A and B. The second slide is the same page as
Settings → About → Device details (`about_device`, no value: a full name does not fit beside the title; `DeviceDetailsScreen`, OK and B back to the
row): `DeviceDetails.read()` gives the device's name (a Mac's device-tree `product-name`, else the model identifier's sold name
from `DeviceDetails.knownModels`, else the kind and the identifier), the system and its version, the chip
(`machdep.cpu.brand_string`, else the Metal GPU's name without "GPU") with its cores, the Metal GPU's name, the Metal version
and GPU family ("Metal 4 · Apple9"), the display (`StreamDevice.current`: pixels, highest refresh rate, HDR) and the memory as
sold (the smallest sold size at least what the system reports); a fact without a value leaves its row out. Unlike Android's TV, Apple TV offers
Pearl and Tide, so it gets the page too (shown still, as with reduced motion: no motes, no breath). The stream menu reads the same verdict (`StreamController.gpuVerdict`) and does not turn on a Pearl or Tide that does
not fit; the switches' help ends with the result. `StreamScreen.begin` starts the stream without what is greyed out
(`GpuFitStore.apply`). PyroWave streams run the same Metal passes and get the same verdict. With the upscaler on in
Sharpen only and a Pearl that does not fit, the Mode row (Settings, PlayStation settings, a game's settings, the stream menu)
is locked until the upscaler is off, and its help shows Pearl's result in either mode. A Pearl or Tide that is on but stops fitting
(measured too slow, or Tide without room) is turned off: `StreamSettingsForm.turnOffWhatDoesNotFit` whenever a settings
screen's verdict changes, and `StreamController.turnOffWhatDoesNotFit` after each upscaler or Tide change in the stream menu.
The result sentences name the stream as `help_gpu_stream_size` ("1080p, 60 fps"). Older upscaler modes are already read as DELOS Pearl
(`SettingKey.migrated`).

The scale mode (`list_video_scale_mode`) places the picture in both renderers: the display layer's `videoGravity`
(`resizeAspect`, `resizeAspectFill`, `resize`) and the Metal drawer's `PictureGeometry`.

### Ambient mode

Ambient mode (DELOS-android #174, built for the iPad first by the owner's decision; the approved prototype is
`build/ambient-proto/ambient.html` of DELOS for Android, local) fills the bars of a fitted picture with a soft background
made from the same frame. Settings: `checkbox_ambient_mode` (off), `list_ambient_style` (`blur`, `glow`),
`seekbar_ambient_opacity` (5–100 %, 60), `seekbar_ambient_blur` (20–100 px of a 1920-pixel-wide screen, 40) and
`checkbox_ambient_remove_letterbox` (Remove letterboxing, off; see below), in
Settings → Appearance (its own section after Backgrounds, with a live preview in the help) and in the stream menu's
More → Visuals, which changes them live; they are profile values. A console keeps its own in its settings, as its scale
mode: the PlayStation settings end with an Appearance tab (the PC tab's name and icon) holding only the same Ambient mode
section, with the preview.

`MetalAmbient` runs after the picture is drawn, only in Fit and only where there are bars (`AmbientBars`; none in Fill,
Stretch or a matching aspect ratio). Each bar is filled by `ambientCompositeFragment` with a load pass, so nothing is drawn
over the picture; with Tide the fill goes into the real picture and the generated frames keep it.

| Style | Passes (`AmbientShaders.metal`) |
|---|---|
| Blur | The frame covers the screen plus the prototype's margin (twice the blur plus 40 px), converted at 1/12 of the screen's size; a two-pass Gaussian (`ambientBlurFragment`, standard deviation = the blur value); drawn with `saturate(1.15)` and the opacity |
| Glow | Per new frame, the whole picture at four pixels per slice, and `ambientBandFragment` averages the 2.5 % bands along the two edges that face bars into 64 slices (top and bottom) or 36 (left and right). The averages are copied into a shared buffer and read when the GPU has finished, one frame late, never waiting. `AmbientGlow` smooths them with the prototype's time constants (samples 300 ms, attack 150 ms, decay 700 ms, flare 120 / 600 ms, colour 250 ms). It is stronger than the prototype after the owner's iPad test (2026-12-04): a slice glows above `0.10 + 0.35 ×` the edge's mean luminance (prototype 0.45), so dark stretches stay black; its contrast becomes `min(1, 1.3 × c^1.2)` (prototype `c^1.7`), weighed `0.7 + 0.3 ×` saturation (prototype 0.6 + 0.4); the light keeps the edge's own hue and saturation at full value (prototype `1.9 S + 0.12`; a `2.4 S + 0.2` boost was too saturated on the iPad, 2026-12-04). `ambientGlowFragment` draws each slice's lobe at 1/4 of the screen's size (±8 slices around a pixel): reach `(bar + margin) × (0.45 + 1.22 p^0.6) × (1 + 0.25 noise + 0.35 flare)` (prototype 0.3 + 1.25 p^0.8), half-width `slice × (1.8 + 1.4 p)` (prototype 1.6 + 1.2 p), intensity `min(1, 2.6 × slice / half-width × p^0.6 × (1 + 0.3 flare))` (prototype 3 × … × p^0.7; 2026-12-04 the shader read each slice's flare from the wrong place, the colour of another slice, so the lights were longer and brighter than these formulas: the flare is read right now and the reach and intensity raised so the outer edge above a lit patch is at least as bright as the build the owner approved, 0.71 → 0.75; the owner found that too large, so reach 0.5 + 1.35 → 0.45 + 1.22 and intensity 2.8 → 2.6, halfway back: outer edge 0.75 → 0.68, bar middle 0.89 → 0.85), falloff stops 0 → 1, 0.25 → 0.75, 0.6 → 0.35, 1 → 0 (prototype 0.22 → 0.7, 0.55 → 0.22), so a lit slice reaches the outer edge of an iPad's bars. Each edge lights only its own half of the screen, so a long reach never spills into the opposite bar. The sum goes through an exposure curve on its brightest channel, `1 − e^(−1.6 m)`, which lifts faint light and rolls off overlapping light while keeping its hue (the prototype clips each channel). Then a blur of 0.35 × the blur value (prototype 0.45) and the opacity |

**Remove letterboxing** (DELOS-android #289, built for the iPad first by the owner's decision of 2026-12-13; Android and
DELOS for Linux port it 1:1) cuts off black bars a game draws inside its own picture (a film-like cutscene's letterbox, a
4:3 game's pillarbox) and fills their place like the bars around the picture. The picture keeps its size and place: the
fill is drawn over the cut part. At most every 100 ms (`LetterboxDetector.sampleInterval`), from a new frame only,
`ambientLetterboxFragment` reads the decoded luma plane (the range taken off, as Tide does) into an L × 2 `r32Float`
texture: for each row and each column the brightest of 32 samples spread across it. The profiles are copied into a shared
buffer and read when the GPU has finished, never waiting. `LetterboxDetector` (pure Swift):

| Rule | Value |
|---|---|
| A bar's rows | every sample at most `blackLuma` 0.0625 (16/255 above black: compression noise) |
| Both bars of an axis | within `symmetry` 1 % of each other; both cut by the thinner one |
| A real edge | a sample of at least `edgeLuma` 0.15 within `edgeDepth` 2 % past each bar (a dark scene's soft edge is no bar) |
| Tells nothing | black all through (a fade), bars over `maximumBar` 30 %; bars under `minimumBar` 1 % are none |
| New or thicker cut | the same measure (within `tolerance` 0.4 %) for `settleSamples` 10 samples in a row (a second); samples that tell nothing neither count nor break the run |
| Hysteresis | a cut part that stays at most `contentLuma` 0.125 stays cut (noise, fades, dark scenes); brighter is picture, and the cut gives way after `releaseSamples` 3 samples |

`LetterboxTrim` eases the cut to each new value over 560 ms (the interface's `Motion.RING`) on CSS `ease`
(`CubicBezier.ease`, now in DelosCore) from wherever it is, so the bars shrink away as the fill grows in and the picture
grows back the same way; with reduced motion it jumps. While it moves, `MetalPipeline` draws the last picture again on
every refresh without a new frame (`ambientMoving`), so a paused game finishes the movement. `MetalAmbient.trimmed`
rounds the kept part inward to whole pixels. A cut on the other axis than the screen's bars (a pillarbox on an iPad) leaves
bars on all four sides: `AmbientBars.rectangles` fills all of them and Glow lights the pair with the larger area. Blur
and Glow sample the kept part only. Tests: `LetterboxDetectorTests` (bars, pillarbox, dark scenes, fades, hysteresis, the
easing), `AmbientRenderingTests.removeLetterboxingFillsTheBarsTheGameDrawsInsideItsPicture` (on the GPU). Not verified:
an iPad stream of a letterboxed cutscene, and its cost in the `amb` pass.

Glow's time moves with new frames only, so a redraw of the same frame (a slider while the game is paused:
`MetalPipeline` redraws on an Ambient change) looks the same. HDR pictures keep their encoded values in half-float
textures, as the arrival does. The display layer renderer and Picture in Picture's window draw no fill. GPU time is the
`amb` pass of the `StreamPerf` line. Tests: `AmbientGlowTests` (the smoothing, black gaps, merging),
`AmbientRenderingTests` (the fill on the GPU), `AmbientModeTests` (settings and the menu). Not verified: the look and cost
on an iPad.

`DisplayRefreshPlanner` is `StreamDisplayPlanner.java` line by line, with its tests' vectors. The view describes the display
(`StreamDisplay`): an iPhone or iPad panel as its highest rate and the whole fractions of it down to 24 Hz (the rates its
display link can ask for; Low Power Mode or a serious thermal state hold ProMotion at 60 Hz, Android's battery saver
ceiling); the Mac as its `CGDisplayMode`s of the screen's own pixel size; Apple TV as a television. The plan's
`surfaceFrameRate` (Android's `Surface.setFrameRate`) becomes the `preferredFrameRateRange` of both the view's display link
and the renderer's `CAMetalDisplayLink`: the highest refresh rate the stream divides, the stream's own rate where the
refresh rate may be reduced (Cap FPS, Smoothest, Balanced with `checkbox_reduce_refresh_rate`) or with VRR. Its
`displayRefreshRate` is the refresh rate the stream is told (Cap FPS and the host use it). A mode switch exists on the Mac
(`CGConfigureDisplayWithDisplayMode` for this app only, given back when the stream ends) when the plan asks for one, which
for a refresh-rate-only change needs `checkbox_enforce_display_mode`, as on Android; Apple TV gets display criteria with
the stream's frame rate and dynamic range (`AVDisplayManager.preferredDisplayCriteria`, which tvOS applies when Match
Content is on; `UIWindow.avDisplayManager` is an AVKit category, so `DelosUI` links AVKit on tvOS explicitly and
`tools/test.sh` checks it: without it the first stream start crashed with an unrecognized selector, #96). `list_vrr` Auto
follows the display's report: a Mac screen whose refresh interval has a range (adaptive sync); iPhone and iPad report none
(iOS has no Adaptive-Sync presentation), so there VRR is only On by hand. With VRR the plan reports the peak rate and asks
the display link for the stream's own rate; the statistics mark it.

The statistics include Android's 1 % low (`FrameTimes`: actual drawable presentation feedback for Metal, handover time
for the display layer), Render latency (decoded picture to the drawable's
`presentedTime`, average / nearest-rank 95th percentile / maximum per window, `StageWindow`; the display layer reports no
presented time), the upscaler's time (the "Pearl" row: the drawing's command-buffer GPU time while the upscaler draws, as
Android shows its output stage's), the Sharpen pass and its conversion (`GPUPassTimer`'s samples, taken in every build while
Sharpen only draws; a GPU without a timestamp counter shows neither, only the upscaler's time) and the GPU busy refresh
callbacks.

Metal's shown-frame count, frame-time samples and watchdog progress use positive drawable presentation feedback,
not selection or submission. Encoding failures, GPU errors and skipped drawables do not count as shown. Offscreen
tests model presentation at an explicit refresh and report no physical display latency; simulator drawables do not
fabricate presentation timestamps. Flush rejects stale feedback while outstanding GPU work remains accounted for.

`StreamPerf` separates selected pictures, submitted drawings, actual new pictures shown, encoding failures,
callback-to-submission time, CPU submission deadline misses (`over`), GPU failures and completion after estimated
presentation (`late`), and drawable presentation offset/loss. Counter samples measure elapsed fragment stage time of
render passes and the whole of DELOS Pearl's compute pass (`pearl`); `GPUPassTimer` converts them with the CPU's
nanoseconds from `sampleTimestamps`. The residual time is `rest`; it cannot be attributed to one pass or the compositor. Persisted
windows are aggregates, not correlated per-frame traces. The modeled jitter tests cannot establish sustained
120 FPS or decoded-to-display latency on physical iPad/iPhone hardware.

### Frame generation (DELOS Tide)

DELOS Tide is ported from DELOS for Android's `Tide.java` and `TideCamera.java` (Android's `docs/FRAME_GENERATION.md`
is the specification; Android commits 8aa1a3e4f, 5864b455b, 953599e17, 8421190bf, d5063460a, c287dc0ed, ad2ca072a,
602bae593). It interpolates between the two newest game pictures; there is no mode setting and no extrapolation (Android
extrapolates only on a driver without motion estimation, and Apple always has its own). With the multiplier's steps per
game frame (`TideDecisions.steps`, spread evenly over the refreshes of the game's interval), the refresh a new picture
takes shows the first frame between it and the picture before (the anchor), the following steps show the next times
and the picture itself comes as the last step: each picture is shown (1 − 1/steps) of a game frame interval later
(17 ms at 30 fps with 2×, 25 ms with 4×), a scheduling property, not a measured input latency.
The refreshes a game frame spans are its interval over the refresh period rounded down unless within a quarter of the
next whole count (`TideDecisions.refreshes`, Android 2026-12-13): 60 fps on 90 Hz (1.5) is 1 and generates nothing. The
motion runs at half the size the picture is shown at when that is smaller than the stream (`MetalTide.shown`; a 1080p
stream on a 1280 × 800 screen measures a 640 × 360 luma), as Android runs Tide at the display's size.

| Part | What it does |
|---|---|
| `FramePictureCadence` | Android's repeat test on the decoded planes (64 × 36 cells of `PictureChange`, Android's class of the grid, `TideDecisions.refinement`/`repeated`); only new game pictures enter the queue. It also sums the cells' mean difference (Android DIFF's G), which marks a cut |
| `TidePlan` | Android's plan (`onRealFrame`, `hasStep`, `nextOffset`, `generate`): the smoothed game interval (`TideDecisions.smoothInterval`, an interval more than a quarter off is left out, two agreeing ones are a new rate), refreshes, steps, the anchor's time, and per refresh the step it shows; a step whose refresh passed is skipped. Apple: `anchorDelay` moves the anchor (then step 0) and every step by up to `maximumAnchorDelay` refreshes, so the picture's own step lands at the latest on the next picture's refresh; none when every refresh shows a step (60 fps at 2×, 30 fps at 4× on 120 Hz) |
| `TideAnchorPacer` | Apple: how many refreshes the anchor waits (0 to 2), from the 90th percentile of the last 16 pictures' work time (the picture's refresh to the end of its anchor's GPU work); a shorter wait needs 2 ms more room |
| `MetalTide` | The two newest pictures in a ring at the output's size (after colour conversion, the upscaler and Ambient mode, so generated frames keep them), and per pair: the block field, the pre-shift's second estimate and per-block choice, the 3 × 3 vector median, the best of nine, the camera's ladder on a fast pair and the still mask; per time τ the dense field (best of nine per luma texel by a 3 × 3 window cost on unblurred luma); then the frame (`tideInterpFragment`: the pair's field read where the newer picture's content comes from, both pictures moved there and blended τ : 1 − τ, the sample nearer its own picture where the two disagree by 16 to 48 of 255, both unmoved where the still mask says the content stands still) |
| `MetalTideCamera` | On a pair whose previous pair's field was fast (mean length 20 luma px or 15 % at the search's edge, read a pair late), a 32 × 32 luma px block search over ±72 × ±56 luma px; `TideCamera.fitCamera` fits a robust homography to its 480 vectors on the CPU when the search's command buffer completes, and each block keeps the camera's motion, the search's local vector or its own (the ladder), whose command buffer waits for the fit on the GPU |
| `TideShaders.metal` | Android's GLES passes as compute kernels with the same arithmetic and constants |

**Technical limits** (the rest is Android's): Android's block vectors come from the Adreno driver's motion estimation
(`GL_QCOM_motion_estimation`); Apple has no API that estimates motion, so `TideMotion`'s pyramidal Lucas-Kanade flow
gives one vector per 8 × 8 luma px block, the Odin driver's block and grid (120 × 67 for 1920 × 1080), and the
pre-shift's second estimate is the same flow on the older luma moved by the shift. Its orientation is known, so there
is no `orient()` pass. The pictures are at the output's size with the scale mode's viewport and crop, so the frame maps
luma uv through them and blends the bars unmoved. A fast pair's camera search runs in a command buffer of its own; its
completion handler fits the camera into the ladder's uniforms and signals a shared event, and the drawing's command
buffer waits for that event on the GPU before the ladder. Android reads the search back on its GL thread; the same wait
on Apple's drawing thread held the display link's callbacks back (the drawing's encoding took 5-18 ms on fast pairs on
the iPad, 2026-12-13), so nothing on the drawing thread waits for the GPU. The fit is the same pair's, as on Android.
A new picture enters Tide when its refresh takes it from the queue, and its anchor is drawn in the same command buffer,
so Android's "prepare the anchor when the picture arrives" (8421190bf) needs no separate step, as long as that work ends
before the drawable's presentation, two refreshes after the display link's callback (`preferredFrameLatency` takes only
1 or 2). Apple's GPU does not always run that fast: on the iPad Pro 13" (M5) at 120 Hz with a 30 fps PlayStation game,
Tide 2× and Pearl at supersampling 2, every stream's first 13-20 s after a pause had Pearl's pass at 3.5 ms, and then
it stayed at 12-15 ms (3.9×, the same jump for every pass, thermal state nominal, Low Power Mode off): the GPU's clock at
its floor once the load looked light (diagnostic logs of 2026-12-12 and 2026-12-13; macOS does the same, and no API
keeps the clock up; `GpuClockKeeper` below). The picture's work then took about 24 ms against 16.7, every anchor appeared a refresh late while
the picture's own step was on time, and the frames were shown for 1, 3, 1, 3 refreshes (`late=30` a second, `tick=90`).
So when `TideAnchorPacer` says the work will not end in time, the refresh that takes a picture only prepares the pair
(the picture into the ring, its luma, the pair's motion; nothing is presented, `prep` in the throughput line), the
anchor is shown as step 0 one or two refreshes later and every step follows by as much: the frames stay evenly spaced
and the picture is shown that much later, only while the GPU is that slow. The refresh before the picture's own step
leaves a new picture in the queue, and the refresh of that step shows it before it takes the new picture (two command
buffers, the step's first), so no picture loses its own step. A plan that shows a step at every refresh (60 fps at 2× or
30 fps at 4× on 120 Hz) never waits: the refresh that takes the next picture would have to draw the last step too, so a
picture a refresh early cut that step and one a refresh late left a refresh with nothing new; on the iPad Pro (M5) at
60 fps that waiting state also ran every GPU pass at about half speed (Pearl 3.7 → 8-9 ms) and so never ended: shown
57-82 of 120 against 98-115 without it (AV1 and PyroWave, diagnostic logs of 2026-12-13). `PyroWaveTideBenchmark`
(below) reproduces the gaps on the Mac by forcing the wait: 87 % of the refreshes showed something new instead of 100 %.
Android's hold of a late
picture for the game's grid (f9c284cda) applies only to its HDR presentation without a planned time; every Apple drawing
targets its refresh, Android's scheduled path, where no picture is held. Android's Sharpen only fix (e95a43ae5) has no
Apple counterpart: the upscaler request is part of every drawing, so a change applies at once. Not ported: the log's
vector statistics and Android's repeat-and-update handling of a changed repeat (Apple's queue takes new pictures only,
31a5e1e9).

`GpuClockKeeper` gets the clock back. Tide and the upscaler miss refreshes at the lowered clock, a step whose refresh has passed is
left out, the load falls with it and the clock stays down. Once more than a tenth of 60 drawings end late, the time in which no
drawing is on the GPU is filled with one small threadgroup's arithmetic in pieces of 0.8 ms; the system counts that as a busy GPU. It
ends with the heavy drawings, 50 ms after the last drawing (the background allows no GPU work), in Low Power Mode and from the thermal
state serious on. Pictures shown a second at 1920 × 1200, 60 fps, Tide 2×, 150 Mbit/s, from 30 s after the start (iPad Pro M5,
2027-01-02):

| | Without | With |
|---|---|---|
| Tide | 73–79 | 120 |
| Tide and Pearl | 30–70 | 99–108 |

Filling from the stream's start gave the same 104–110 with Pearl. Its cost in battery is not measured.

The statistics' game rate is Tide's new pictures (`VideoPresentationCounters.pictures`, Android `Tide.pictures`); the
generated count includes the anchors (`countAnchorPresented`). Render latency and the A/B figures time a picture when it
is shown itself (Android #191). Tests: `FrameGenerationTests` (Android's `TideDecisionsTest`, the plan, the repeat test,
the counters), `TideMotionTests` (a moving square drawn halfway at τ = 0.5, textured pans and a still HUD, the viewport
mapping, a fast turn through the camera search), `TideCameraTests` (the fit), `MetalReplayTests`
(`frameGenerationFillsTheRefreshBetweenTwoPictures`). `TideBenchHarness` runs the Tide bench's cases on this Mac's GPU when
`DELOS_TIDE_BENCH` names the cases' folder: on the 59 Returnal 30 → 60 cases at the skipped frame's true time (Apple M6,
2026-12-10) gain over holding 0.627, PSNR 33.32 dB, still pixels damaged 4.72 %, against the Odin's own output 0.640,
33.56 dB, 4.56 %; a step took 0.12 ms of GPU time at 1920 × 1080 there. Not verified: Tide's look in a game on an iPad
or iPhone, and the waiting anchor on a device (the pacer only measures drawings for the display; the Mac's GPU, 5 minutes
of the bench's 30-in-60 at 120 Hz, never dropped its clock).

### What was measured without a stream

The replay harness (`MetalReplayTests`) feeds the fixtures' H.264, HEVC and AV1 frames at 120 fps with seeded, jittered
arrival times into `MetalPipeline`: VideoToolbox decodes every frame and Metal draws every refresh's picture (into an
offscreen texture); only the clock and the display's refreshes are virtual, so the result does not depend on the load
of the machine. It shows that the pipeline gives the same frames at the same refreshes as the queue alone, that every
frame is decoded and accounted for as shown or dropped, and that a picture appears.

The display layer's own presentation cannot be observed without a display (a headless layer takes every frame and
reports zero lateness), so the comparison uses `DisplayLayerModel`, the layer as `AVSampleBufferDisplayLayer` documents
it: each frame gets the `FramePacer` time, the layer shows it at the first refresh at or after it, and of several frames
whose times have passed it shows the newest. It is a model, not a measurement of the layer. Over eight phases of the
stream's clock against a 120 Hz display (1200 frames each, 9600 refreshes), 120 fps:

| Jitter, mode | Metal queue: dropped / judder | Layer model: dropped / judder | Delay past its time, Metal / model |
|---|---|---|---|
| ±1 ms, Balanced | 0 / 1 | 288 / 288 | 4.6 / 4.0 ms |
| ±3 ms, Balanced | 0 / 4 | 550 / 552 | 5.9 / 3.9 ms |
| ±4 ms, Balanced | 0 / 5 | 610 / 612 | 6.4 / 3.9 ms |
| ±3 ms, Smoothest | 0 / 4 | 550 / 552 | 2.2 / 3.9 ms |
| ±3 ms, Phase lock (without host times: due at arrival) | 0 / 4 | 1116 / 1115 | 15.1 / 12.2 ms |
| bursts every 40 frames, Balanced | 248 / 233 | 599 / 367 | 9.5 / 3.9 ms |

Judder is an interval a refresh or more away from the cadence the stream and the display allow. The layer showing
frames at once (Phase lock on the display layer) drops a frame whenever the next one is due in the same refresh, which
jitter makes frequent; the Metal queue keeps them. In the other modes the model drops frames in some phases of the two clocks (a frame whose
time falls on a refresh's edge goes to either side), and because the host's and the display's clocks drift, every
phase comes round: a possible cause of the uneven 120 fps of issue #9, to be tested with a stream, since the layer's real
behaviour is not known. The queue keeps those frames and shows them one refresh apart; the price is up to one refresh of
delay at the unlucky phases (about 2 ms on average in Balanced).

`SyntheticStreamTests` encodes full-size H.264 and HEVC streams with the Mac's hardware encoder (VideoToolbox has no AV1
encoder) and runs them through `VideoDecoder` and `MetalFrameDrawer`. On the development Mac (the M-series chip of
`Mac18,5`, 2026-11-17) the decoder returned 1,500 to 1,600 pictures a second at 1080p and 370 to 390 at 4K when fed as
fast as it takes them, and the GPU drew a picture in 0.07 ms median at 1080p and 0.6 to 0.7 ms at 4K (p95 under 4 ms).
Those are throughput figures of the Mac, far above 120; per-picture times in a burst include waiting behind earlier
pictures and the first 4K pictures include the session's warm-up, so they are not the latency of a live stream. The
iPad's decoder and GPU were not measured.

`PyroWaveTideBenchmark` (`DELOS_PYROWAVE_TIDE_BENCH=1`) streams a 1920 × 1200 10-bit HDR PyroWave picture at 60 fps
(the tests' reference encoder, about 940 KB a frame, a texture moving 8 px a frame, ±2 ms arrival jitter) through
`PyroWaveStream`'s GPU decoder into `MetalPipeline` with Lowest latency, DELOS Tide 2× and Pearl at supersampling 2, on
the wall clock, with refreshes at 120 Hz drawing into drawables of its own (2752 × 2064 half float, the iPad Pro 13"
panel), so the drawings run asynchronously and the anchor pacer runs as on a device. On the Mac M6 (2026-12-13): 99.5 to
100 % of the refreshes showed a new frame (with Ambient mode and Remove letterboxing too); a picture's drawing took
4.6-4.8 ms of GPU time (Pearl's pass 1.6, Ambient's 0.27, conversion 0.15), a step 0.3 ms, a PyroWave decode 0.8-1.0 ms,
and a drawing waited 0.3 ms in the queue. Forcing the anchor to wait a refresh, as the iPad's pacer did, left 87 % of the
refreshes with something new (164 drawings a second for 60 pictures, 15 two-refresh gaps a second) before
`maximumAnchorDelay` allowed no wait at 60 fps at 2×, and none after.

`MetalFrameDrawer` is tested against a CPU reference of the conversion with buffers in each range and depth, `FrameQueue`
with a fake clock (order, tolerance, backlog, capacity, flush, lateness, peak, a stall that catches up, a stream
faster or slower than the display), `VideoDecoder` with the three fixtures, `RendererChoice` and the layer's size in pixels.

### 120 fps: the receive thread and the throughput line

The owner's iPad Pro 13" (M5) never reached 120 fps, at 1080p and at 1440 × 1080 (issue #15, 2026-11-18). The core
submits each frame on its receive thread (direct submit), the thread that also takes every packet from the socket. The
Metal renderer decoded the frame on that thread before returning (`checkbox_async_decode` is off by default, as on
Android, and with it on VideoToolbox may still decode inside the call), and `AnnexB` scanned every byte of the frame in
a Swift loop. Android's `MediaCodec` never holds the receive thread for a decode. Now `VideoDecoder` decodes on a thread
of its own and the scan finds the `01` bytes with `memchr`.

`StreamThroughputBenchmark` measures it (a harness, `DELOS_STREAM_BENCH=1 swift test --filter StreamThroughputBenchmark`):
the Mac's encoder makes 360 frames of noise at 120 fps, and they go in real time, as the core's decode units, through
`VideoOutput` into `MetalPipeline`, whose refreshes a second thread calls at 120 Hz, drawing into a 2752 × 2064 target
(the iPad Pro 13" panel). Debug build on an M6 Mac (2026-11-18), the steady seconds, receive thread time per frame p50 /
p99 in ms:

| Stream (measured bitrate) | Before, sync | Before, async | After, sync | After, async | Decode p50 | Shown |
|---|---|---|---|---|---|---|
| HEVC 1920 × 1080 (97 Mbps) | 1.55–3.68 / 4.3 | 0.75 / 3.6 | 0.09 / 0.22 | 0.08 / 0.21 | 1.4–1.6 ms | 120 fps |
| H.264 1920 × 1080 (362 Mbps) | 6.9 / 10.2 | 2.2 / 8.5 | 0.05 / 0.08 | 0.05 / 0.34 | 4.7–5.2 ms | 120 fps |
| HEVC 1440 × 1080 (73 Mbps) | 1.46 / 2.1 | 1.84 / 2.5 | 0.04 / 0.13 | 0.02 / 0.15 | 0.8–1.3 ms | 120 fps |

The scan alone took 0.35 to 2.3 ms a frame before and 0.01 to 0.05 ms after. The GPU drew a frame in 0.16 to 0.31 ms
(p99 under 6 ms), the refreshes ran at 120.0 Hz and no drawing was late. The Mac showed 120 fps in every case before
too: its decoder fits in a frame. On a device the receive thread also takes every packet (a 1080p frame at 40 Mbps is
about 30 of them), so whether the old 1.5 to 7 ms a frame capped the iPad is for its log to tell. The core's own work
per packet (`RtpvAddPacket` through the depacketizer, a C harness with a synthetic Sunshine stream and its parity) was
0.8 µs at -O0 with `LC_DEBUG` (the FEC check of debug builds included) and 0.1 µs at -O2: under 2 % of the receive
thread at 200 KB frames, so the debug build's core was never a cap. The FEC check still made every frame wait for a parity
packet, so debug builds leave it out and compile the core at -O2 ([BUILDING.md](BUILDING.md#the-c-core-in-debug-builds)).

Debug builds log the path once a second under the os_log category `StreamPerf` (subsystem `io.github.meitoncz.delos`)
and in the diagnostic log (`StreamPerf`, DelosMedia), plus a `StreamPerf launch` line (the launch's mode, the configured
fps, the refresh rate told to the host, the pacing, the bitrate) and a `StreamPerf display` line (the display's rates, the
refresh plan, the display link's rate). What the fields separate: `in` below `req` with `gap` above 0 is the network (or
`fecfail`); `in` below `req` with no gap and `host` below `req` is the PC encoding fewer frames; `submit` near 8 ms is
the receive thread; `decq` growing or `dect` near 8 ms is the decoder; `skip` and `repeat` with `in` at 120 are frames
arriving in bunches (Wi-Fi); `tickhz` below 120 is the display (`lpm=1`, `thermal`, Limit Frame Rate); `late` is the
GPU; `prep` counts the pictures whose Tide anchor waited. `InputPerf` (`InputTimes`, DelosInput) is the input's line once a
second while a controller moves: from the system's time stamp of a reading (`lastEventTimestamp`) until it is in the core's send
queue, median, 95th percentile and longest; `unknown` counts readings without a usable time stamp. In a debug build the core's FEC check recovers one synthetic
packet per frame, so FEC recoveries are not shown.

## Stream output

`VideoOutput` and `AudioOutput` (DelosMedia) are the sinks the stream session hands the core. `VideoOutput` runs on the
core's receive thread (direct submit): it copies each decode unit's buffers, which are valid only during the call, into
one Annex B or OBU frame in storage it keeps from frame to frame, wraps it with `VideoSamples` and gives it to the
renderer; a frame that cannot be shown answers `needIDRFrame`, so the core asks the host for a key frame. `AudioOutput`
decodes the Opus packets on the core's audio thread into an `AudioRing` and plays them through an `AVAudioEngine`
source node in the playback audio session; the ring keeps at most 60 ms and skips the oldest samples beyond that, so a
network burst does not add lasting delay. The core calls each sink from one thread at a time, so their decoding state
has no lock.

Sound on this device (Settings → Audio, `checkbox_sound_on_device`, on by default, per game; DelosStreamActivity.java:1099-1102,
AndroidAudioRenderer.java:158-166): a PC stream's sound leaves a USB DualSense for the device's speaker or headphones, as
a console stream's does (`ps_sound_on_device`). `LiveStream` then sets up the session with `PlayStationAudioSession`
(play-and-record with the speaker override only while a DualSense is the output, otherwise playback) before the core sets
up `AudioOutput`, which keeps silence while the route is still the controller (`AudioOutputGate`). Off, `AudioOutput` keeps
its own playback session and the sound stays on the controller. Nothing goes to the PC: the launch request carries only
"Sound on the PC" (`localAudioPlayMode`). The row shows on iPhone and iPad only (`StreamDevice.dualSenseAudio`, Android
hides it without a USB host, SettingsCapabilities.kt:130); limit: Apple TV and the Mac have no output override, so their
sound follows the system's output there.
`VideoStatistics` has a separate mutex for scalar frame/byte/host-time counters read by the statistics sampler. The
audio ring has no lock, so the audio render thread never waits for the decoder: one writer and one reader share
preallocated storage, each moving its own atomic position (acquire/release), and the reader skips what is older than
60 ms; a full ring (nothing reads) drops what does not fit. The 60 ms include the block the output is about to take, so the
room for jitter is 60 ms less the output's block: `AudioJitterReplayTests` replay 5.1 packets with a 30 to 60 ms stall every
4 s and hear nothing after the ring has filled with the 5 ms blocks the session asks for. An output that takes 11 ms or more at
once hears gaps and drops at the stalls, and one that takes over 60 ms at once hears them in every block. An output can also miss
cycles: an Apple TV 4K (2nd generation) with 5.1 over HDMI rendered only about 77 % of its 5 ms cycles during a 4K stream, so the
ring threw the rest away, 2.5 s in every 11 s, heard as crackling (DELOS-apple#104). So an Apple TV asks for 10 ms (`AudioIOBuffer`;
HDMI adds about 80 ms by itself), every device goes on to 10 and 20 ms while less than 95 % of the sound is asked for two seconds in
a row (`AudioIOWatch`, `The output misses cycles`), and the ring keeps as much more as the block is longer.

A console's stream says what the ring may hold (`AudioOutput.keepSound(ms:atMost:)`): the maximum of its chosen buffer, one frame more and the block,
never less than a PC's 60 ms. Its jitter buffer hands everything on at once, so the burst after a stall waits in the ring. An XBOX on Wi-Fi held its
data back for 74 to 82 ms about every other second (owner, 2026-12-30): the 60 ms cut every burst, so each next stall was heard again. An XBOX's maximum
is therefore at least 120 ms (`XboxPrefs.audioBuffer`), and the `sound: frames of` line of the log names the buffer and the ring.

Below those 60 ms a stall would still leave the sound late, because playback and network run at the same speed. `AudioCatchUp`
(DELOS for Android's rules and numbers) sits in front of the ring: when even the lowest backlog of 2 s is 10 ms or more above what
the stream keeps (the output's block and 5 ms; a console stream its chosen start depth), it shortens packets by 2 to 5 ms with a
crossfade between similar places, at most every 80 ms, until the backlog is back (80 ms in about 5 s; `Caught up … ms` in the
`Audio` log). A stream without a backlog is never touched. If the sound then runs dry, the next wait is 8 times as long, and
after the third time the stream keeps its backlog. The system renderer (surround) has its own clock and does not use it.

The other direction, a device's clock a little faster than the PC's, left the ring empty again and again: gaps of a fraction of a
millisecond, 15 to 26 ms in 11 s on the owner's iPhone. `AudioCatchUp.refill` makes a packet 2 to 5 ms longer with the same crossfade
when next to nothing waits, at most one every 80 ms.

`AudioStalls` covers a network that pauses regularly. An iPhone or iPad that looks for AirDrop or Handoff devices leaves the Wi-Fi
channel about once a second for 90 to 130 ms. After three pauses of 40 to 200 ms within 10 s as much sound waits as the longest
lasted, 10 ms more and at most 150 ms; 30 s without a pause give it back. Six within 10 s show the notice `stream_wifi_pauses`.

Surround (Settings → Audio, `list_audio_config`: stereo, 5.1, 7.1 and Auto, as `PreferenceConfiguration` of DELOS for
Android reads it, anything unknown is stereo) is asked of the host by `StreamPlan` in both the launch request
(`surroundAudioInfo`) and the core's configuration. Auto (`"auto"`, Android `SurroundAuto.decide`) is resolved when the
stream starts from `AudioOutputRoute.current`: 7.1 when the route plays eight channels
(`maximumOutputNumberOfChannels`) or the system spatializes 7.1 there, 5.1 for six channels or spatialized 5.1, otherwise
stereo. The stream is spatialized where a port of the route has `isSpatialAudioEnabled` (AirPods, Beats, the built-in
speakers of recent iPhones and iPads) and its path (below) hands the spatializer every channel. On the Mac the route is the
default output device's channels (Core Audio, `MacAudioDevice`); it never reads as spatial there, because no public macOS
API tells whether the device spatializes (technical limit). The
Auto choice names what the current output gives ("Auto (7.1 · spatial audio)", "Auto (stereo)"):
`AudioOutputRouteMonitor` follows the session's route change, spatial playback capabilities and media services reset
notifications (on the Mac the default output device's changes), and Settings and the per-game settings read it while they are open. The host's Opus multistream (four
streams for 5.1, five for 7.1) decodes in Windows' order, which the formats name with the WAVE 5.1 and 7.1 layouts.

A surround stream takes the path its route needs (`AudioRendererPath.choose`), chosen at the start and again whenever
the route or its spatial audio changes (a route that wants another path reads as stopped to the restarter, which moves
the stream; the log says `Audio renderer now: ...`). Stereo (every PlayStation stream) always keeps the engine. On iOS,
iPadOS and tvOS a surround stream plays every channel through the engine on an output with that many channels (HDMI,
AirPlay receivers), goes through the engine's spatial mixer on built-in speakers that spatialize, to the system renderer
on spatial headphones, and is mixed down by the engine elsewhere (wired headphones, spatial audio off). The Mac keeps the
system renderer for every surround stream.

The engine: on iOS and
tvOS the audio session is asked for up to that many output channels (`setPreferredOutputNumberOfChannels`; HDMI and
AirPlay receivers give more than two only when asked), and when the route's output does not name its speakers itself,
the main mixer feeds it in a format whose labels are the route's (`AVAudioSessionChannelDescription.channelLabel`), so
each channel reaches the speaker of its name whatever order the route has. On fewer speakers the mixer mixes the layout
down, as Android's audio framework does with a 5.1 `AudioTrack`. The route is applied
again whenever the engine restarts after a route change.

The spatial mixer (`AudioRendererPath.spatialMixer`, `AudioOutput.connectSource`) is Apple's AUSpatialMixer as
`AVAudioEnvironmentNode` between the source node and the main mixer (Apple sample "Generating spatial audio from a
multichannel audio stream"): the stream is an ambience bed (`AVAudio3DMixingSourceMode.ambienceBed`) whose channels are
far-field sources placed by its WAVE layout, rendered with the automatic algorithm for the automatic output type (the
built-in speakers' virtual surround) to two channels at the stream's rate. It keeps the engine's latency (the 60 ms ring
and the 5 ms I/O buffer). Checked on this Mac with a 7.1 tone per channel captured from BlackHole: each channel lands
on its side, and a steady tone through it has no dropouts.

The system renderer (`SystemAudioRenderer`) plays spatial headphones and the Mac: an `AVSampleBufferAudioRenderer` on
an `AVSampleBufferRenderSynchronizer`, fed interleaved float
with the WAVE layout, and on iOS, iPadOS and tvOS the session marked `setSupportsMultichannelContent(true)` for the
stream. macOS has no such session flag; since macOS 12 the renderer spatializes multichannel content by default
(`allowedAudioSpatializationFormats`, Apple WWDC21 "Immerse your app in Spatial Audio"), with the user's choice on
AirPods. Technical limit
(Apple): the system's own spatial audio (head tracking and the Control Center choice: Off, Fixed, Head Tracked) takes
only multichannel content handed to this renderer (or `AVPlayer`); an engine's output reaches it already mixed down to
the route's two channels, and the spatial mixer's head tracking would need the head-pose entitlement and
`AVGameBypassSystemSpatialAudio`, which removes that Control Center choice for every stream. So on AirPods the
renderer keeps the system's spatial audio, where most of the delay is Bluetooth's own. Android's spatializer takes the
same decision there
from its `AudioTrack`. Each decoded block is enqueued at once as one sample buffer; `AudioTimeline` places it on the
synchronizer's clock. That clock is the audible time (it follows the output device: on the Mac it stays at zero for
about 115 ms after `setRate` while the device starts), and the renderer drops a block that reaches it later than the
route's output latency before its time, heard as crackling. So blocks are kept a lead ahead of the clock: the session's
`outputLatency` plus `ioBufferDuration` (on the Mac the output device's latency, safety offset, buffer and stream latency) (AirPods over Bluetooth about 150-250 ms, the built-in speaker about 10 ms) plus a
40 ms margin for network jitter, recomputed on every reset. The clock never runs before sound
(`delaysRateChangeUntilHasSufficientMediaData` is off and `start()` only arms it): the first block after a start or
reset is placed one lead ahead and starts the clock at zero, so a stream whose first sound comes late still gets the
whole lead. Blocks then follow one another; a block that would reach the renderer inside the output latency (an
underrun) moves to the clock plus the lead, and a block more than the lead plus 60 ms ahead is dropped (a burst adds no
lasting delay). More than two underruns within one second raise the lead by 20 ms, up to 400 ms (`System renderer lead
raised to ...`). The renderer's own flush and output change notifications reset the clock so the lead fits the new
output. The engine has a line of its own every ten seconds while it renders, `Engine audio 10 s: ...` (`EngineAudioHealth`): the
channels, the packets that arrived, the ring's underruns, stale and full drops, what it holds, the sound of one render
callback (`block-ms`) and the session's I/O buffer. The Mac has no session: the engine asks its output device for blocks of the
same length (`MacAudioDevice.setBlock`, 5 ms; the device's own were 512 frames, 10.7 ms, on the owner's Mac), and `AudioIOWatch`
makes them longer there too when the output misses cycles. The restarter's probe watches the clock instead of render callbacks; a failed or stalled renderer, or a media
services reset, builds a new one, and after three rebuilds in a stream the engine plays it instead. The statistics
overlay shows the audio layout with "spatial" when the system spatializes it (Android `StatsMetric.AUDIO`), and an
audio delay: the sound queued ahead of the output (the engine's ring plus the I/O buffer, or the system renderer's
average lead over its audible clock: how long after the video the sound is heard), so the system renderer's added
delay can be compared with the engine's. The log has the route, `isSpatialAudioEnabled`, the output latency and the
lead (`System renderer started: ...`), and every five seconds while playing `System audio 5 s: ...` with the blocks,
underruns, stale and full drops, the lead, the average lead and the output latency. Not verified on a device: whether
the renderer needs more than the session's output latency on AirPods (the adaptive raise covers it; the owner heard no
crackling there), and the extra gain other apps needed after the spatializer.

Why the built-in speakers left the system renderer (owner's iPad Pro, 2026-12-13, 7.1 with spatial audio on the
speakers: constant crackling, though the log showed no underrun or drop). Technical limit (Apple): the renderer takes
each block well before its time and cuts a block that reaches it later; how early is its own business. On the speakers
the route reports 16 ms, DELOS kept blocks about 104 ms ahead, and it still crackled; 250 ms ahead was clean. Nothing
tells DELOS how early is enough: on the device the renderer copies every block the moment it is enqueued (so the block's
release says nothing), its clock runs on when it starves (checked on this Mac), and
`hasSufficientMediaDataForReliablePlaybackStart` turns true only after a fixed 505 ms queued (this Mac and the iOS 27
simulator alike), a start-up reserve for AirPlay, not the minimum; syncing the picture to that clock would add the same
to the input lag. So the built-in speakers take the spatial mixer in the engine, which has no hidden pipeline.

`WatchdogVideoRenderer` decorates the renderer without changing its files. Actual cumulative presentation counters
come through `VideoPresentationProgress` (the existing display-layer metrics adapter or a conforming Metal renderer).
Five seconds of arriving frames without displayed progress schedules a video-thread flush and a false enqueue result,
so VideoOutput returns `needIDRFrame`. Silence, absent telemetry, counter reset and clock rewind do not invent stalls.
It shares the existing one-second stream statistics actor and its metrics reading, with no second timer or query.
Its policy is tested with a fake clock; recovery on physical devices is not verified.

## The stream screen

`StreamScreen` (DelosUI) shows one stream: `Screen.stream(hostID:appID:)`. `StreamController` runs it in phases:
connecting (the loader), streaming, leaving, failed (the result overlay) and ended (the screen goes back). The steps
that talk to the PC and the core are behind the `StreamSteps` protocol, so the tests drive the controller with a fake;
`LiveStream` is the real one.

| Step | What happens |
|---|---|
| Display | `VideoSurface` (a thin `UIView` host of the renderer's layer: the `AVSampleBufferDisplayLayer` or the `CAMetalLayer`, full screen, black; the picture placed by the scale mode) reports the screen's pixel size and the refresh rate the renderer's plan expects (`DisplayRefreshPlanner`) once it is in a window; the stream starts then. While it is shown, a display link asks for the plan's frame rate (ProMotion screens otherwise slow down to 60 Hz; Apple TV also gets display criteria), and the animated background is not drawn behind the video |
| Launch | `HostStore.refresh` asks the PC again over its pinned connection: offline and "not paired" end here. The app is found in the loaded app list (else it is loaded). `StreamPlan` with the current profile's `StreamSettings` and the formats VideoToolbox decodes in hardware (`DecoderSupport`: H.264 always, HEVC and AV1 8-bit where supported, the Main10 profiles where `HardwareProbe` finds a hardware session), of which the chosen codec offers some. The app is resumed when the PC runs it, else it is launched; while another app runs the launch ends with a result, since a launch never quits an app (`LaunchChoice`). Only [Remote Input](#remote-input) starts beside the running one |
| Connect | `StreamSession.start` with `VideoOutput(DisplayLayerRenderer)` and `AudioOutput`, the server information of the launch's session URL. Each `stageStarting` event tells a line of the stage (Android's `stream_loader_lines_*`) and adds 8 % to the progress, up to 92 % (the launch scene starts at 30 % and does the same, below) |
| Stream | `connectionStarted`: the video shows, `GameInput` starts; rumble events go to the controllers. A termination shows the result overlay (`StreamText.termination`, Android's `describeStreamFailure`); a graceful end goes back (without Android's toast "The PC ended the stream" yet) |
| Leave | Disconnect stops the session (the app keeps running on the PC); Quit app then asks the PC to quit it (`QuitRequest`: `cancel` up to 12 times, 1.5 s apart, for 20 s, since the PC refuses while it still tears the stream down), and the library says how it went in a toast ("Successfully quit …", "The PC did not quit …"). Leaving the screen any other way disconnects. From the stream menu the exit scene plays first (below). As on Android the player does not wait for the stop: it goes on behind the library, however long it takes |
| The next stream | It contacts the PC only once every earlier stop and quit is over (`StreamStops`), or a late quit would end the game just launched. A wait of more than 1 s is told in the loader ("Waiting for the last stream to close"), which can be cancelled; after 30 s the stream does not start and the result says why, with Try again (Android waits without a word or an end) |

### The way to the PC and the packet size

A video packet of 1392 bytes is up to 1488 bytes on the wire, which a home network carries (1500, or 1492 where the router announces its PPPoE line's) and a tunnel does not: a PC that lets no packet be split
sends no picture then (DELOS-apple#117, WireGuard with 1420). The streaming core takes every private address for a local one, but a PC behind a VPN has one
too. `HostRoute.location(of:)` (DelosHost) therefore asks at every start, a reconnect's too, which interface the packets leave through:

- **remote, 1024 bytes:** a point-to-point interface, one with an MTU under 1492, a VPN's or ZeroTier's by its name, the mobile network, or an address
  behind NAT64. A PC on the home network stays local while a VPN is on for other addresses only.
- **local, 1392 bytes:** the PC is in the interface's own subnet, whatever its address.
- **else** the core decides from the address, as before.

It is the decision of DELOS for Android (`NvConnection.java`, `detectServerConnectionType`), which asks the system for a VPN; the look at the interface is the
idea of Moonlight Qt (`NvComputer::getActiveAddressReachability`), in code of our own. There is no setting. The log says `HostRoute: to the PC through utun4,
MTU 1420: remote`, without an address. A tunnel that a router or the PC's network makes cannot be seen from here: such a PC with a private address stays
"local". `HostRouteTests` holds the decision. Not verified: a stream through a real VPN (WireGuard, Tailscale, ZeroTier, IKEv2) on any device, and on the
mobile network.

### Cancelling the loader

B, Escape and the persistent Cancel pill of the launch scene (`LaunchCancelPill`, 64 px, at least 44 points, under the information)
cancel the loader at any moment: while the PC is asked and the core connects, and while the scene still opens over the running
picture (`LoaderCancel`: connecting, opening, cancelled, gone; one cancel per attempt, `StreamController.cancelLoader`). It ends only this
client's attempt and goes back to the library: the game is never quit on the PC (`LoaderCancel.plan`), no result overlay shows.
While the scene opens, `GameInput` is paused and touches are not the trackpad's or the menu swipe's; the scene reports its end
(`loaderEnded`) and the stream is the player's.

### The launch scene

While a stream connects and opens, `LaunchLoader` lies over the screen (`LaunchOverlay` and `LoaderScene` of Android, the
specification is docs/LAUNCH_TRANSITION.md of that repository). `LaunchTimeline` is its choreography, a value the tests step;
`LaunchDirector` runs it on the system clock. What Android's numbers say, and what is here:

| Part | Here |
|---|---|
| Scene | One of six launch tunnels ([below](#the-launch-tunnels)); its travel is integrated on the CPU (`LaunchTravel`, `LaunchTunnelRun`), so a stage's step of progress bends the speed instead of making the tunnel leap. Reduced motion and the light look: a still scene in the side's colours (`LaunchCalm`), no clock, no tunnel drawn. Android's ring-and-cover scene for old Androids is not ported: every supported OS here has Metal |
| Information | 100 px from the bottom, 1000 px wide: the game's SteamGridDB logo (440 × 124) or its title in Unbounded 58, "1920 × 1080 · Auto · 60 FPS" in Figtree 17 (the profile's choice: the codec is the setting, not the negotiated one), the connection line in Figtree 23, a 360 × 3 bar from the second to the main accent and its percentage |
| Progress | 0 → 30 % over 0.7 s when the scene appears, then each stage adds 8 % up to 92 % over 0.6 s |
| Lines | `LaunchStageQueue` (a port, with Android's contract tests): each line is told at least 1.2 s, in order; once the game runs the lines still queued are dropped |
| Reveal | Once `connectionStarted` arrives the tunnel flies on until the stream really runs (`LaunchFlow`, a port with its tests): three pictures in a row, or one and 100 ms of quiet from a PC whose desktop stands still; a console that starts its video again right after its first pictures needs 250 ms without a gap in the size asked for, one second in another. At most 1.5 s (4 s) after the first picture any fresh one opens it. `StreamScreen.watchStart` asks every 8 ms and counts what the display confirmed (`VideoPresentationCounters.shown`); a simulator confirms nothing, so there what was handed over counts. A stream without any picture is ended by `StreamController` 10 s after the connection (`noFrameMs`), a parked console session's 10 s after it streams again; a covered window on the Mac and the Picture in Picture window are not judged. Then the exit, in one go: 1.7 s (0.5 s with reduced motion) in which the information fades during the first 34 % and the bar fills up in 24 %, the flight and the zoom only ever grow, and the real picture opens out of the black far end from 36 % to the end; the input is live meanwhile |
| Sound | The game is silent behind the scene and rises with the opening, from 36 % on (from its start without a tunnel), evenly to the ear and full at the end (`LaunchSound`, a port with its tests). `LaunchDirector` holds the gain, `AudioOutput` puts it on the decoded samples of both its paths (`LaunchFade`). Every end of the scene gives the full sound, at the latest 25 s after the connection or a parked session's return; a stream that ends behind its scene stays silent. The log has a line for each start: `Start: connected after 4210 ms, opened +64, full sound +1764` |
| Arrival | When the exit begins, `LaunchDirector` calls the renderer's `startArrival(duration:)` with the exit's 1.7 s (`LaunchTimeline.arrivalSeconds(since:)`), and the Metal renderer draws the live picture through the arrival pass on its own clock ([The Metal renderer](#the-metal-renderer)): from 30 % of the exit, under the still opaque tunnel, the picture waits at 118 % and blurred, and it springs in to 100 % from 36 %, where the hole begins to open, to the end, swinging at every size of the hole. `DELOS_ARRIVAL_SHOTS=<folder>` with `swift test --filter TunnelRendererTests/arrival` draws it over a detailed picture. The pass needs no preparation, so the exit has no readiness wait at 60 %. Where no tunnel hides the picture (the light look, a tunnel that was not ready) the pass runs from the start of the exit, and a tunnel that comes later stays away (`LaunchTunnelRun.standsIn`). A scene that goes away early (`stop()`) cancels it. Reduced motion has no arrival: the picture is shown as it is under the plain fades. The display layer, the fallback where Metal cannot start, draws no effects and shows the picture as it is too, the behaviour for a GPU pass that is unavailable |

#### The launch tunnels

The owner's six (2026-12-28; the look of 2026-12-29: prototype `build/tunely-1` of DELOS for Android, its `docs/gui/START_AND_HOME.md` 6.1): the
classic one; divided gates of light; a honeycomb; a roller coaster; an equalizer; a neon spiral. A point of the wall passes at the same speed in
all of them (`TunnelRecipe.pace`), through one timeline, one light, one vignette, a black far end and 11 000 particles that belong to a place in
the tunnel: they fly with it and have a small motion of their own, are hidden by what stands in front and take the light around them.

- **Which one** (`LaunchTunnel.swift · LaunchTunnels`, a port of `LaunchTunnel.kt`): drawn at random for every start, on every side alike, never
  the same twice in a row, also not after a restart (`launch_tunnel.last` and `.next` in the user defaults). There is no setting. `LaunchDirector`
  takes it once, where the start begins; Android's hand-over between two windows is not needed, one scene shows the whole start here.
- **Drawing** (`TunnelRenderer`, `Tunnels.metal`; OpenGL ES 3 on Android): on a queue of its own into a `CAMetalLayer`. The scene at
  `LaunchLook.renderScale` 0.6 of the resolution (at least 480 wide) into a picture and a depth, the picture's small levels, then the picture and
  the particles over it at the full resolution. The frames are premultiplied and the particles only add light, so the video shows through the opening;
  the few that are glints cover what lies under them.
- **The scenes' maths** is Android's GLSL (`TunnelScenes.android.kt`) number for number; GLSL's globals are the members of two structs, and a
  function constant picks the scene. A change of a scene's speed or bends must be made in the particles' `Dust::place()` too, and on Android.
  The random numbers are whole numbers of 32 bits (`random`, `TunnelHash`), which every GPU works out alike.
- **Colours** are given by role (`TunnelColours`): a PC's come from the player's palette, PlayStation has blues of its own and
  gold as its glint, a rare flash or one thin line. The tunnels are dark in
  the light theme too, and so is what stands over them (`delosPassageColors`, Android's `PlatformSide.passageColors`).
- **Behind the information** the tunnel steps back and the text never changes: every line keeps 4.5:1 over the brightest pixel behind it, particles
  included. The scene is darkened there as a whole, its white down to the ceiling that the dimmest line (the second text) needs, less .026 of white
  for the particles, which keep .8 % of their light (`TunnelText`). The place is the measured block and has no edge to see: whole under the lines,
  eased out over .30 of the screen's height to the sides, .26 down and .085 up, where the tunnel's heart is (`textShade` in Tunnels.metal). It
  follows a change of the block softly and goes with the text as the exit begins. Measured by `theInformationIsLegibleOverTheBrightestMoment` on
  four shapes, every side and palette: 4.85:1 (coaster) to 5.44:1 (spiral).
- **Ready ahead:** making a pipeline never happens in a frame of the window. The next tunnel is made ready two seconds after the shell is up or back
  (`DelosRoot.tunnelAhead`). A start that comes earlier shows the still scene until its tunnel is there; one later than 120 ms fades in over it.
  Everything goes 5 s after the last use, so nothing of it stays during a stream.
- **Looking at one:** `-DelosDemo YES -DelosScreen tunnel -DelosTunnel <name>` holds it at one moment or flies a whole start (`TunnelPreview`).
  With `swift test --filter TunnelRendererTests`, `DELOS_TUNNEL_SHOTS=<folder> DELOS_TUNNEL_FRAMES=<frames.json>` draws the prototype's reference
  pictures and `DELOS_TUNNEL_BENCH=1` measures the GPU's time per frame on the Mac.
- **Measuring a device** (debug builds, the device unlocked; `TunnelBenchmark`): every tunnel flies for ten seconds (`-DelosTunnelSeconds <n>`) over
  the whole window at full speed. A line for each tells the time between shown frames and the GPU's time (average, 95th percentile, worst; how many)
  and the heat; the last line is `done`, then the app stands on its start screen and Ctrl-C ends the command. A simulator does not tell when a frame
  is shown.

      xcrun devicectl device process launch --console --terminate-existing --device <id> io.github.meitoncz.delos.debug -- -DelosDemo YES -DelosMuteMedia YES -DelosScreen tunnelbenchmark

GPU time per frame at full speed, tunnel and particles, on the build Mac (Apple M6, 2026-12-29, Classic 2026-12-30; average, ms). Android
draws fewer particles where a device cannot keep up (`TunnelBudget`); nothing here has shown that need.

| Tunnel | 1920 × 1080 | 2868 × 1320 | 2752 × 2064 | 3840 × 2160 |
|---|---|---|---|---|
| Classic | 0.53 | 0.94 | 1.80 | 2.01 |
| Gates | 0.67 | 1.05 | 1.72 | 2.77 |
| Honeycomb | 0.36 | 0.60 | 0.93 | 1.92 |
| Roller coaster | 0.63 | 0.93 | 1.61 | 2.77 |
| Equalizer | 0.74 | 1.17 | 2.02 | 3.31 |
| Spiral | 0.35 | 0.58 | 0.93 | 1.41 |

Classic took 1.43, 2.49, 3.79 and 5.33 ms until its 24 streaks and 12 clouds were worked out once a frame (`ClassicTunnel`) instead of at every pixel,
as Android's shader does, and left out where they are too far away to be seen. The picture is the same: over 24 moments (three sides, flight and opening) no
channel moved by more than 2 of 255, at most 0.023 % of them moved at all.

On devices (2026-12-30; GPU average / 95th percentile in ms). The iPad was measured at 120 frames per second, all six held it, with Classic
as it was before that change. On the iPhone Classic took 14.65 / 14.83 before it and missed 120. The iPhone was asked for
120 with `-DelosTunnelRate 120`; without it a `TimelineView` runs at 60 there and the GPU slows its clock, so those times say nothing about the reserve.

| Tunnel | iPad17,3 (M5), 3200 × 2400 | iPhone15,3 (A16), 2796 × 1290 | iPhone's frames |
|---|---|---|---|
| Classic | 6.05 / 6.40 | 5.45 / 6.26 | 120 |
| Gates | 5.36 / 6.83 | 5.74 / 6.48 | 120 |
| Honeycomb | 6.67 / 7.69 | 6.38 / 7.46 | 120 |
| Roller coaster | 6.78 / 7.73 | 6.82 / 7.40 | 120 |
| Equalizer | 6.87 / 7.87 | 6.83 / 7.44 | 120 |
| Spiral | 5.14 / 6.03 | 6.65 / 8.03 | 120 |

The library's own part of the launch is the screen transition (Android's 0.3 s fade of the overlay over the library).
The parameters line names the profile's codec choice (Auto until the PC picks one) while the stream connects and, once
it runs, the codec and size the PC set up (`NegotiatedVideo`, `LaunchText.parameters`, Android's `StreamLoader.parameters`,
issue #53). Not ported: the game's cover or background in the scene (Android shows neither with the tunnel); the cover
growing out of its tile (Android has no such thing).

The exit scene (`StreamExit`, `StreamExitScene`, `StreamExitMotion`) plays when Disconnect or Quit app is chosen in the stream
menu: OPEN cue, the picture blurs up to 50 px over 0.45 s and zooms to 112 % over 2.4 s while the DELOS background comes in
over it (0.7 s), and the portal opens over it ("Disconnecting", or "Quitting <game>", the PC's name below, a home or power
icon); from 1.15 s the scene fades into the flat background color over 0.33 s, and the library returns at 1.5 s
(`StreamController.leavingHold`; B while connecting and a lost stream have no scene). With Quit app the portal stays, with its
text and pulses, until the PC has quit the game, at most 25 s more (`quitWait`, Android's `Shell.kt`), and only then fades
(`leavingOver`). With reduced motion: no blur and no zoom,
the background in 0.25 s, the flat fade from 0.35 s over 0.2 s, the library at 0.7 s. Not ported: the burst that Android finishes in the
library.

The result overlay is Android's `StreamResultLayer`: a sad face, the title, one sentence, Try again (focused first) and
Back to library, and the technical text behind Details. B is Back to library; the hint bar shows over it with Select and
Back to library (Back on a cramped bar). A launch the PC refused shows Android's `conn_*` message (resume foreign 470,
app minimized 525, quit foreign 599, denied 403). Try again first asks the PC (`StreamRetry`, Android's `retryStream`): it
must answer as a paired PC within 4 s and list the game within 5 s. Otherwise the result closes with the ERROR cue and
"<PC> cannot be reached" or "<game> is not available on <PC>"; a game the PC now lists under another id starts under it.
Console retries create a fresh console session directly, without looking for a PC record. A result dismissed or left
while the PC check runs cannot start another stream or show a retry-failure toast. Each launch attempt samples the
renderer’s cumulative frame count before connecting; only a frame beyond that baseline releases the first-frame wait.
A console stream that goes to the background is parked for the system's background time (`BackgroundGrace`, see
PLAYSTATION.md "Platform limits"); ending it when that time runs out, or at once without it, is client-initiated and shows
no host-closed toast.
A PC that streams but does not take an input from this device (Apollo's and Vibepollo's permissions of a paired device,
`Permission` in the serverinfo) drops it without an answer. The first time the player uses such an input, a warning toast says so and where
to change it (`conn_input_denied_*`, 6.5 s): once per stream and kind (`HostInput`: controller or DELOS Geranos `0x0100`, touch `0x0200`, pen
`0x0400`, mouse `0x0800`, keyboard `0x1000`). `StreamSession` counts what the player sends (`InputPermissionWatch`; a connected controller, a
released key or button and a cancelled touch are no use) and reports `StreamEvent.inputDenied`. The permission comes from the serverinfo
`LiveStream` asks for after the launch, over the pinned connection, never from the stored PC; until it is there, and for a host that names
none, there is no toast. Consoles never report it, and "Hide connection warnings" hides it.
On a bent iPhone Duo it is spread over both sides of the fold (`StreamDuo.halves`): the face, the title and the sentence on the left or upper half,
the actions and Details on the other, the buttons one under the other where a language's labels have no room side by side.

During the stream the screen stays on (`isIdleTimerDisabled`), the status bar is hidden and the system gestures
are deferred. The home indicator hides itself except in a stream played by touch (`StreamEdgeGestures`): the system defers
nothing at the bottom edge while it hides, and the swipe that opens the stream menu went to the Home Screen instead. `Navigator.commandCapture` gives the stream screen every controller and keyboard command first: while the
stream runs nothing reaches the screens behind it, the stream menu and the result overlay use the screen's focus, B
closes the menu, and B while connecting leaves.

### Remote Input

The hosts' Remote Input makes the device a controller of the PC: the player sits at the PC's own screen and nothing is streamed
(`docs/gui/START_AND_HOME.md` of DELOS for Android, "Remote Input"). `HostApp.isInputOnly` knows both entries, Apollo's and Vibepollo's, by
their UUID in either case, never by the name. The host sends one black picture and never another, so such a stream
(`StreamController.inputOnly`) differs from every other:

- **Start:** DELOS quits no app on the PC for it (`LaunchChoice`). While another app runs, the library's menu offers what it offers for a
  game: Quit and start, or Resume the running one.
- **Loader:** it ends when the connection runs, without waiting for a picture, with the calm opening of reduced motion
  (`LaunchDirector(inputOnly:)`), and names no stream settings.
- **No picture work:** `NoPictureSink` takes the black picture and drops it. No decoder runs, no key frame is asked for, the frame watchdog
  does not end the stream and Apple TV asks the TV for no other mode (`VideoSurface.switchesDisplay`). HDR, the chosen codec, the
  statistics, DELOS Pearl, DELOS Tide, Ambient mode, the virtual display and Picture in Picture are off for this stream
  (`StreamSettings.withoutPicture`), which changes no stored setting. A lost connection shows the normal result.
- **Fingers** are a trackpad whatever the profile's touchscreen mode is, and More has no Mouse mode row.
- **Message:** `InputOnlyMessage` stands in place of the picture: the name, that the PC's own screen is the one to watch, and how the input in
  hand opens the stream menu (the first stream's hint, which does not show again beside it). It stands between the on-screen controls, 24
  stage px clear (`InputOnlyFit`, design system L19), and goes while they leave no room or while the stream menu is open. It takes no touch
  and no focus. On iPhone Duo it stands where the picture would (`StreamDuo.message(touch:)`). In the book without touch controls both halves have
  a part of it (`StreamDuo.messageHalves(touch:)`): left what this is, right what the fingers do and how the stream menu opens. With the
  controls it is whole on the left half. The open menu has the right half alone, so the left one keeps its message
  (`StreamDuo.messageStaysBesideMenu`); in the clamshell the lower half has the menu's tiles or the controls.
- **Stream menu:** Resume, Keyboard, Touch (iPhone and iPad), More and Disconnect. Quit app would ask the host to end the app that runs on
  the PC, whoever started it; Disconnect ends this device's input only. More has no Zoom and no Visuals, there is no Screenshot button, and
  the menu's tour waits for a stream with all tiles. An open page fades the name and the hints out where it covers them, on every stage.

`-DelosScreen remoteinput` opens it on the demo PC. `InputOnlyTests`, `NoPictureSinkTests` and `InputOnlyAppTests` cover it.

### Stream statistics

The stream menu's Overlay tile opens the Statistics page (Android `MenuPage.OVERLAY`, owner 2026-12-19): Enabled, Mode (Full /
Compact) and Size (80–120 % in steps of 5, `StatsSize`, the setting `seekbar_stats_size` per game over the profile, on a console in
the PlayStation settings); Mode and Size are greyed out while the overlay is off, and Enabled turns it back on in the mode the page
last showed (`StreamController.statisticsRows`). Size applies live, kept like the upscaler (`MenuAutoSave`), and draws the overlay
on its own stage zoomed by it (`Stage.zoomed(by:)`); the menu's boxes for it (`statsMenuBox`) scale by the same factor. The tile's
pill says Off, On or Compact (`StatisticsOverlay`). `StreamStatsOverlay` is DELOS for Android's overlay of #162
(`StatsOverlay.kt`), ported 1:1:

- **Full** is the C panel in the profile's corner (`ui_stats_position`), 46 px plus the safe area from the edges: 660 stage
  px wide, a 72 % plate (`DelosColors.overVideoPlate`) of panel Liquid Glass with an accent wash, the header (title, the
  total latency and the drawn FPS), the trace of the last 42 real presentation intervals around the target, and the readings in groups
  (Frame cadence, Latency · client path, Link, Format & output).
- **Compact** is the F notch hanging from the top edge, a fixed 64 px of frosted glass with labels 16, readings 22 and the
  four pinned readings (Drawn, or "FPS 60 / 120" with DELOS Tide; Ping; Total latency; Frame loss) 24 px. Every other
  reading runs in one endless row to the left at 55 stage px a second (`StatsRow`, `statsRow`), moved at most 30 times a
  second on the display's frames (`StatsRow.frameRate`, a display link, `StatsRowClock`; Android `STATS_ROW_FRAME_NS`), faded
  over 64 px at both ends,
  with its group tags; a swipe moves it either way and it runs on 5 s later (`StatsTicker`, Android `StatsTicker`); with
  reduced motion it stays still and only a swipe moves it. Only the row takes touches.
- **Light over the stream** (owner, 2026-12-13: the glass stays, its cost goes). The readings change once a second; Full
  draws only then and while it moves. A move of Compact's row changes only its transform: the clock is a display link
  outside the view tree (`StatsRowClock`) read by one small view (`StatsShifted`, a geometry group under the `StatsShift`
  effect), so the readings are neither built nor laid out again. A `TimelineView` anywhere in the row built the whole row
  again at every tick: `StatsOverlayCostBench` on the Mac (debug build, 1280 × 720) measured about 920 ms of the main
  thread a second for the running row (25-30 ms a tick, 17 G instructions a second) before and about 50 ms (0.12 G) with
  the display link; Full about 15 ms, the still notch about 10. The GPU's share of the glass over the moving picture was
  not measured (the machine's other work hid it).
- Full's readings have fixed right-aligned JetBrains Mono slots (`StatsMetric.slots`), Compact's their own width (8 px after
  the label, 32 px between readings), which each keeps at the widest it has been, right-aligned in it (`StatsSlot`,
  `StatsTicker.slot`, Android `StatsTicker.slot`): a value that changes length never moves the readings after it, and one
  that grows before the part of the row in view (or a pinned one) moves the row on by as much in the same frame
  (`StatsShift` takes the offset once the row is measured), so nothing in view jumps. One that was not measured shows "—", never 0,
  and one the stream cannot have is left out (`statsApplicable`). The drawn FPS, the 1 % low, the round trip and the loss take the status colours (`StatisticsHealth`).

While DELOS Geranos shows on an iPhone or iPad, the **Compact statistics** stand at the very top over the full width, exactly as without touch controls,
and the controls make room (owner, 2026-12-29; design system L19, `docs/gui/GERANOS.md` of DELOS for Android; `GeranosLayout.withRoom`). Each step goes
only as far as needed, and the next one follows only where it does not do: the controls at the top edge go straight down, 24 stage px under the
statistics (like a gamepad the shoulders with them); RT and RB close up; the air shrinks to 12; the whole layout gets smaller (at the usual sizes of
both only on an iPhone SE and a mini, by about 2 %). What the thumbs hold stays. The room comes from the statistics alone (`StatsPlace.compactRoom`,
`StreamScreen.compactRoom`), never from where the controls are, also in every pose of iPhone Duo. The controls move when the statistics come,
change their size or go (they return once the statistics have gone), gliding over `Motion.fade`, at once with reduced motion. A finger finds them at the
new place from the first frame, a held control stays held (`GeranosTouch.move(to:)`), and a resting finger keeps its button until its own 2 mm. The
running row can be swiped, as without touch controls.

The **Full statistics** move no control. They keep 24 stage px to every one that shows, the sticks at rest and the open drawer included
(`StatsPlace.of`; iPhone Duo has `StreamDuoStrip` for it). Where their corner is not free they take the nearest free place in its half of the screen, else
the compact form with the running row as its second line, on that side in the topmost free row that holds three or four pinned readings; there the sign
stays where it fits, then the gaps shrink, the labels get short and readings leave (at least one stays). A change of place is a fade-through
(`StatsSpot.beside`), so they cross no control; with reduced motion it is at once. A finger on them belongs to DELOS Geranos.

The text and the player's size stay. What stays over the open stream menu, which covers the controls, has its own place there. `StatsPlaceTests` checks every layout, size and corner on the iPhones and iPads.

`StatsMotion` is Android's `StatsPresence` and `StatsRoll` on one clock: the overlay appears once the launch scene has
handed over to the picture and goes with the overlay (Compact grows out of its centre on the popover spring, its readings
fade in `rollStep` later; Full fades). While the menu is open Full in the top-left corner rolls up to its header (the
readings sink band by band, then the box springs up `rollBounce` past its end; `Motion.rollStep`, `rollBounce`,
`springPeak`), and Compact at the top stays only where it touches neither the tallest card nor the dock's head
(`compactStatsClearOfMenu`); everything else hides. The overlay is drawn over the menu in the same view tree, so nothing
hands over between windows. Reduced motion makes every step instant. The choice is kept in the profile's
`StreamSettings.statisticsOverlay` like Android keeps it in the profile's preferences, so the next streams of the profile
start with it (it is not an app setting); a profile starts with the overlay off.

`VideoOutput` records reassembled frames, payload bytes, frame numbers, HDR, the host's processing latency and each unit's
complete time in `VideoStatistics`, with no allocation or formatting per frame. `MetalPipeline` always keeps `AbFrames`, the
per-frame figures of the A/B measurement, which the overlay reads too. `StreamStatisticsSource` samples on its actor and
drains that window once for both; `StreamController.startStatistics` runs the one-second clock and publishes the result on
the main actor. Leaving, failure, termination and background suspension cancel sampling before the core stops.

| Reading | Source and meaning |
|---|---|
| Received, Decoded, Drawn | Complete frames from the network, pictures VideoToolbox returned, pictures shown per second |
| 1 % low, trace, Judder | Real presented times (`addPresentedHandler`, `presentedTime`) of the pictures the display link drew: the 1 % low of those, their last 42 intervals, and the frame opportunities missed per second (an interval of n frame times missed n − 1) |
| Jitter σ, Receive rate | The standard deviation of the spacing of complete video units, and their bytes per second (video alone) |
| Total latency | Measured as Moonlight measures it, the same on every platform and codec: half the network round trip, the host's processing when it reports it, and the client's time from the frame complete (the core's `enqueueTimeUs`, when its last packet arrived; a console frame when it was assembled) until DELOS handed the finished picture to the display: the drawing's command buffer with the drawable's present committed (Metal), or the frame enqueued to the display layer. No scan-out or compositor wait is added; DELOS Tide's generated frames are no samples; the average per picture over the window (`ClientTime`, `StreamStatistics.totalLatencyMilliseconds`, Android `StreamStats.totalLatencyMs`) |
| Host processing | The host's reported processing latency, average |
| Decode, Frame queue, Frame wait, Hand-off, Render + sync | Moonlight's decode (hand-over to the decoder until the picture came back); the picture came back until the refresh's callback took it; the same for the A/B's frame wait; that callback until the drawing was committed; that callback until the display presented it |
| Upscaler, Sharpen, Colour conversion, Frame generation | The upscaler's GPU time per frame; Sharpen only's pass and its colour conversion; DELOS Tide's generated drawings' GPU time |
| Ping, Ping variation, Frame loss | The core's `estimatedRoundTrip` and variance (a console's measured round trip); gaps in decode-unit frame numbers over the expected frames |
| Target bitrate, FEC repairs, Keyframe waits | The bitrate asked for, or the console's own target; a console's FEC-repaired frames per second and how often its picture waited for a keyframe |
| Display, VRR, Game / shown, Encryption | The display link's refresh rate, variable refresh rate, Tide's game and shown frame rates, what the connection encrypts |

The display layer (`AVSampleBufferDisplayLayer`) reports no presented times and no decoding, so its present, decode and
cadence readings show "—". The PyroWave reading is PyroWave's own GPU decode time and shows only in a PyroWave stream. Current common-c RTP
video loss counters are not populated; its packet totals are sampled but are not used to manufacture a packet-loss
percentage. `StatsOverlayTests` covers the slots, pages, formats, motions and the menu geometry;
`StreamStatisticsWindowsTests` the receive rate, jitter, presentation stages, trace and judder.


### The stream menu

More shows category rows opening subpages, matching Android's `StreamMenuLayout.kt:112-125` order and `:31-37` parents.
PC order is Display (Zoom, Screen brightness), Visuals (Ambient mode, style, opacity, blur, Remove letterboxing), Controller (Rumble feel, controller rumble intensity, Gyro smoothing),
Input (Mouse mode, Touch sensitivity, On-screen controls, opacity, system keyboard, Send keys),
PC (Send clipboard, Get clipboard, Commands, Task manager). PlayStation order is Console (Create, Microphone),
Display (Video scale mode, Zoom), Visuals (Ambient mode, style, opacity, blur, Remove letterboxing), Controller (Rumble feel, controller rumble intensity, Gyro aiming, left/right,
up/down, Gyro smoothing), Input (Touch sensitivity). Existing platform and session visibility
conditions remain: empty categories are omitted. Category rows reuse ordinary action icons and chevrons; as in
`StreamMenuRoot.kt:607-615`, their help is the first visible child's help. Categories use the existing morphing popover.
Back restores focus to the category on More. Send keys and Mouse mode return to Input, Commands to PC, and
Rumble feel to Controller; Back from a category then returns to More.

Everything drawn over the video (the menu with its popovers and tour, the statistics, toasts, the stream's hints, the volume dial, the full
keyboard, the on-screen controls) is in the dark variant of the player's palette in both themes ([Readable colours](#readable-colours)).

The menu is Android's "Console tiles" (`docs/gui/STREAM_MENU.md` of DELOS for Android), one for one where the platform has
the action. `StreamMenu` (`StreamDock.swift`) is the dock: 150 px glass tiles with a 42 px radius, 40 px apart, the tiles'
top 452 stage px above the bottom edge, one 186 px ring that glides (560 ms) and breathes (2.6 s), a dark ramp over the
stream, which is blurred by 50 px, the game's name (Unbounded 36) and the A / B hints above the row's left end on a soft oval shade
in the ramp's colour (`HeadShade`: the ramp has only begun there; on a lower stage it starts higher, `gradientRise`, so the labels stand on the same
dark part of it), and under
the tiles the complete help of the focused tile (the caption, three lines, a new text slides up out of a blur). Its tiles
rise 90 px from .8 one after the other (100 ms + 42 ms each, 620 ms, the spring) and leave the last first (46 px, .92,
240 ms); one clock drives them all, and reduced motion keeps the fades only. The row wraps: Right on the last tile goes to
the first and Left on the first to the last (a held direction never reaches the menu, so it never wraps onto Quit by
repeat). A row that does not fit a narrow stage keeps the tile size and scrolls with the focus.
Reopening during the exit restarts the entrance with Resume focused. The animation timeline pauses after each entrance.
Disconnect and Quit first finish the dock exit, with input still paused, then start leaving. Exit timing uses the tiles
of the current PC or console variant. Popover titles use the same text-scale factor as their rows.

The tiles are Resume, Keyboard (every device: the Delos full keyboard, `FullKeyboard*.swift`, below), Overlay (statistics), Brightness (iPhone and iPad: the screen's brightness for the
length of the stream, given back when it ends or the app leaves the screen), More, Disconnect and Quit app. Brightness and
More open a popover (`StreamPopover.swift`): a frosted card above the tile that opened it with the shared caret (`CardCaret`, 60 x 24) in one
outline, a header with a back circle and the title, 72 px rows on one gliding plate (a slider takes left and right, a held
key steps it faster), and under the rows the help of the focused row. The dock sinks 160 px and dims while it is open, the
card grows from .86 around the caret's tip, and another tile's page morphs the card (x, width, caret and height follow
their targets with a spring). More holds Send keys (Android's fourteen built-in combinations as pills), Commands (the PC's
server commands, asked from the host in the background when the stream starts) and Task manager (Ctrl + Shift + Esc). B
goes from a page to the row or tile that opened it and then resumes; a tap outside the dock closes the popover first and then
the menu (`StreamController.tapOutside`), never quits and never sends a click to the game; the popover has a focus of its own and the dock's tile that opened it keeps its look. The model is
`StreamMenuModel.swift` (tiles, pages, popover geometry), the state `StreamMenuState.swift` and `StreamController`.

Frame generation shows Off or the selected multiplier in its tile. Its multiplier row stays enabled whenever the
renderer supports frame generation; choosing a multiplier while Off does not turn it on. PC changes last only for the
current stream; console changes are saved in console settings (`StreamMenu.kt`).

The console More page shares the PC page’s Zoom, On-screen controls, Opacity, Touch sensitivity and Rumble rows where
the device supports them, followed by Create, Microphone where available, Gyro aim, its horizontal and vertical
sensitivities only while aim is on, and Gyro smoothing (`StreamMenuRoot.kt`, `pageFocusKeys`). Gyro smoothing has the
same visibility and source-enabled state as Settings.

The stream menu buttons open the menu or close it once its opening grace has passed. Escape holds remain open-only.
Buttons held when control returns from the menu stay swallowed until released, including Resume’s A and Back’s B; an
unrelated stick update cannot send them to the game.

The DELOS full keyboard (`FullKeyboard.kt` of Android) is a bar docked to the bottom with Android's 80 keys in six rows
(`FullKeyboardKeys`), a gliding gold ring for the controller, a popup over a pressed character key, a controller-specific
hint strip, the shade to .38 and the profile's opacity. It always has its designed size (`KeyboardMetrics`, `KeyboardFit`; owner, 2026-12-30): a size left in an
old profile is not read.
`FullKeyboardState` holds what it shows and does: each finger or the pointer holds its own key, a modifier held
300 ms stays latched (sticky modifiers on), and Caps Lock is tracked. A presses the focused key or toggles a modifier's
latch; B, X and L1/R1 send Backspace, Space and the cursor arrows (350 / 100 ms repeat); Y toggles Shift. Start closes on
release unless it is part of the Select + Start stream-menu shortcut. The D-pad (as a hat) and the left stick move
the focus with the same repeat. While it is up, `GameInput.padCapture` gives it every
controller reading instead of the PC (which gets a neutral controller, so what was held comes up), the stream menu's
shortcut still opens the menu, `mouseSuspended` frees the pointer for the keys, and on Apple TV the Siri
Remote's surface and click drive it (`SiriRemoteKeyboard`, Back closes it). Its keys reach the PC through
`GameInput.sendVirtualKey`, with the modifiers its own keys and the hardware keyboard hold down; hiding it releases every
key and latch.

A controller's Home button on a PC stream is Guide by a short press and Task View (Win+Tab) held for 300 ms (`HomeGesture`, owner 2026-12-30,
DELOS-android#341; until then Guide from the press, DELOS-android#320). It is decided at the release, which sends a 100 ms Guide pulse, or by the hold,
after which no Guide follows. A button that goes down, or a trigger or stick that goes past half its way, while Home is down and undecided makes it Guide
until its release, sent before that input, so Steam's Guide chords stay (`GuideTapHold`); what was held before Home does not count. Recorded for the
stream menu, Home is Guide from the press. On a console it is the console's own button from the press. It never opens the menu. A press while the menu, the
full keyboard or the loader has the input is none, and one that is undecided when they take it, or when the app loses the focus, comes to nothing.
The Home button's system gestures (the games overlay) are off while the
stream runs, so the press reaches the app, unless the system keeps the button: on iOS, iPadOS and macOS 27 the per-app
Home action of Settings → General → Game Controller must defer to the app first. `HomeButtonHint` (DelosInput) reads
it through `GCControllerHomeButtonSettingsManager` when a controller with a Home button connects (on the interface or
during a stream) and, when the system keeps the button, `HomeButtonNotice` (DelosUI, started with the shell) shows an
information toast once per launch: until DELOS is allowed in Apple's "Home Button Overrides" (named as the system names it in each
language), Home can be neither Guide on the PC nor the PS button; its action opens that settings page. The ways to the stream menu
are not in it, for Select + Start opens the menu in any case. A change of the settings to an action that lets Home reach the app takes the toast back. Older systems and tvOS,
which has no such setting, never show it. The Siri Remote's Back button opens the menu when no game controller is
connected; SwiftUI reports it only as the exit command, without its duration, so its hold cannot be Guide.

**L4 and R4** of Razer's Kishi V3 Pro XL, which GameController calls bumpers, are paddles 4 and 2 for the PC and the stream menu's recording, as is the bumper of any
pad that has no paddle of its own there; its rear M1 and M2 are paddles 1 and 3 (`GameInput.paddles`).

**Select + Start** pressed together always open the menu, on every stream and every controller (owner, 2026-12-28), and the player's own button
or combination of Settings → Controls → **Extra stream menu button** does beside it (`MenuShortcuts`, one for every controller and the keyboard as
Android's `ButtonShortcuts` takes every key event: held together in any order, the menu opens when the last is let go; only the button that
completes a combination is kept from the PC, so every button the game saw go down also goes up; a press that completes both opens it once).
Nothing recorded, Not set and Select + Start itself, the default stored by earlier versions, mean none of one's own. "Record buttons" opens a
layer (`ButtonCaptureLayer`,
`MenuButtonCapture`) that takes every controller button and keyboard key until the ones held together are let go; ten
seconds without a press, or a tap anywhere, end it unchanged. What is down as it begins, the A or Return that opened it, counts only once
it was let go and pressed again. The D-pad, the arrow keys and a touchpad's click cannot be
recorded; a key is stored as `key:` and its HID usage and named like Android's key code ("Ctrl left", "F5"). A quick
double Start, held the second time for more than 750 ms, opens it too (`StartButtonHold`).

**Back** is the platform's button on Android (owner, 2026-12-28): a PC's Guide by a tap and Task View by a hold, a console's own button, for the
Back *key* of a handheld or a controller. Apple's GameController reports no such key: `GCInputNames.h` (SDK 27.2) names Home, Menu, Options and
Share, `GCInputBackLeftButton` and `GCInputBackRightButton` are grips on the rear, and Options is the pad's Select (View, Create). So:

- Options is always Select, the game's left menu button (owner, 2026-12-30: "Back as Guide and Task View", which took it for Guide and Task View, is gone; Home does
  that). A profile or a backup that still has `checkbox_back_game_bar` is read without it.
- A PC may show its games a PlayStation controller for a pad that is none (one with motion, or whoever plays on for a PlayStation pad that left), where
  Select would arrive as Create, which PC games ignore. There Select is the touchpad's press, from its press to its release, and Select + L1 with nothing
  else is Create until Select is let go (`ButtonCombos.selectIsTouchpad`, owner 2026-12-30, as in DELOS for Android). The PC asks motion of a player it
  made such a controller for: from that request until the player's number leaves the mask it counts for every pad of the player and for DELOS Geranos
  (`GameInput.touchpadPlayers`). A Nintendo pad announced without motion is the exception: Sunshine since v2026.906 makes a Switch controller for it, whose
  motion it asks for but which has no touchpad, so its Select stays Select. PlayStation pads themselves and consoles are unchanged. The PC does not say which
  controller it made, which leaves two limits where its gamepad type is fixed instead of automatic: fixed to Switch, Select does nothing for any other pad and
  for DELOS Geranos (Select + L1 is its minus); fixed to a PlayStation controller, a Nintendo pad's Select is Create.
- On a PlayStation there is no Back that could be the PS button; Home is (above), and Select stays the console's.
- What still opens the menu for a player without a controller: the Siri Remote's Back and the swipe up. iOS has no Back gesture.

A swipe up opens it on the touch screen (`StreamMenuSwipe`, unless the profile turned it off; the first stream's hint then names a controller's buttons): beside DELOS Geranos it
starts in [its free middle](#delos-geranos-the-touch-controls), without it in the band
from 82 % of the window's height down to the bottom edge itself, and the menu opens once it has gone up 12 % of the height and more up than sideways. A touch that
starts in the band reaches the PC in the chosen touchscreen mode until it is recognized as that swipe (`MenuSwipe`, issue
#159 of DELOS for Android): then the menu opens and the touch is cancelled at the PC; a second finger leaves the gesture
to the game. `defersSystemGestures` keeps the home indicator's own swipe from firing on the first touch, which only works while
the indicator does not hide itself (`StreamEdgeGestures`: it stays, dimmed by the system, in a stream played by touch, and
hides with a controller, a keyboard or a pointer). Difference to Android, which keeps a strip of at least 24 dp at the edge out
of the band because its system takes that swipe: until 1.7.3 the strip was here too (34 points on iPhone Duo's outer display),
so a swipe "from the bottom edge", as the hint says, did nothing or left the stream. A hardware keyboard opens it with Control + Shift + M (Control + Option + Shift + M still works) or by
holding Escape for a second (`MenuKeyShortcut`, [the Mac app](#the-mac-app)).
While it is open, `GameInput` sends nothing and releases every held button, key and mouse button at the PC.
SwiftUI's `scenePhase` tells the shell and the stream when the app leaves. SwiftUI only updates it while its own hosting controller is
the window's root, which on iPhone and iPad is `OrientationLockedContainer`, so there it stayed `active` for good and no stream
closed (1.7.0 to 1.7.2). The scene's delegate, `LandscapeScene`, keeps the phase from the callbacks it gets, and `FedScenePhase` puts it
into the environment of the scene's views; Apple TV and the Mac have no container and keep the system's. Inactive (Control
Center, a notification, a look at the app switcher) only releases the held keys: the stream goes on. A fold or unfold of
iPhone Duo changes no phase. The Notification Center pulled over the whole screen is the background for the system,
so on iPhone and iPad a running PC stream stays for a short absence (`StreamController.shortAbsence`, 5 s, within a background task;
Apple-only: Android's shade does not stop the activity); a stream that still connects, a stream test and Apple TV do not wait.
When the app goes to the background for longer, iOS suspends it and the connection would break; the stream is
closed instead (as Disconnect: the game keeps running on the PC), the loader shows, and on return the same game
is resumed with a new connection (`StreamController.enteredBackground` / `returnedToForeground`), unless Picture in
Picture keeps it ([below](#picture-in-picture)). While a stop runs, `StreamStops` holds a background task, so the system lets it
finish (about 30 s at most) before it suspends the app.
Each attempt (the first, the return from the background, Try again) has an identity: what an ended attempt reports or
returns afterwards (a launch that fails late, a connect that completes late, queued events) is ignored. A new attempt
launches only once the previous one has stopped (`StreamStops`), since the core runs one connection at a time; leaving uses the steps
of the attempt that ran.

### Picture in Picture

Settings → Appearance → Enable Picture-in-Picture observer mode (`checkbox_enable_pip`, Android's
`StreamWindowController` PiP) on iPhone and iPad: when the app leaves during a stream, the stream keeps playing in the
system's Picture in Picture window and nothing reaches the PC. The row is shown only where
`AVPictureInPictureController.isPictureInPictureSupported()` (`DeviceHardware.pictureInPicture`); the Mac (a window behind
the others keeps streaming) and Apple TV have no automatic start (`canStartPictureInPictureAutomaticallyFromInline` is
iOS only), so they do not show it.

| Part | What it does |
|---|---|
| `PictureInPictureVideo` (DelosMedia) | Made by `StreamScreen` only with the setting on: the stream's renderer plus the `AVSampleBufferDisplayLayer` AVKit shows (a sample buffer display layer is its only custom content source). With the Metal renderer the layer lies under the Metal layer in `VideoHostView` and shows every picture VideoToolbox decoded for Metal (`MetalRenderer.observeDecoded`, `DisplayLayerRenderer.show(decoded:)`: no second decode), so the system has a playing layer to take when the app leaves. From the window's start until it starts to stop, the compressed frames go to the layer instead, which decodes them with the system's decoder (Metal and VideoToolbox's hardware do not work in the background); then they go back to Metal. `PictureInPictureRoute` refuses frames until the new target's key frame, which `VideoOutput` turns into an IDR request, and the layer keeps its last picture meanwhile (`flushKeepingPicture`). With the display layer renderer its own layer is the content and nothing is rerouted. The presentation counters are the current target's |
| `StreamPictureInPicture` (DelosUI, iOS) | `AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer:playbackDelegate:))`: a live source (no seeking, never paused, an infinite time range, linear playback). `canStartPictureInPictureAutomaticallyFromInline` follows `StreamController.pictureInPictureMayStart` (the stream runs) on the device's own screen only (Android turns PiP off on an external display); turned off, a window that shows the stream closes. Back in the app, a window still up is closed. It reports `PictureInPictureEvent`: starting, failed, stopped (restored from its restore button or not) |
| `StreamController.pictureInPicture(_:)` | Starting: the observer mode. The menu, the full keyboard and the system keyboard close, `GameInput` is paused (every held button, key and mouse button comes up at the PC, rumble stops), the on-screen controls and the touches are released, the brightness is the system's. `enteredBackground` then keeps the connection; while the window may still come it waits `pictureInPictureGrace` (2 s) before it closes the stream as usual. Closed from its own button while the app is away, or failed, the stream is closed as without it (the return connects again). Restored, or back in the app: the input (unless the menu or the launch scene has it) and the chosen brightness come back, on the same connection |

The audio session is already `.playback`; `UIBackgroundModes` `audio` (Config/Info.plist) keeps the app, its audio and
its connection running while the window shows the stream. Without the window the stream is closed when the app leaves,
nothing plays, and the system suspends the app as before. Tests: `PictureInPictureRouteTests`,
`PictureInPictureVideoTests` (the routing with real H.264 frames), `StreamPictureInPictureTests` (when it may start, the
input off, the grace, the restore and the close). Not verified on a device: the automatic start with the layer under the
Metal layer, the system's decoding in the background, the restore animation and the background audio.

### Live bitrate and clipboard

Both are Vibepollo's and Apollo's paired HTTPS commands, as DELOS for Android sends them; neither goes through the
streaming core. `HostClient.setRuntimeBitrate` asks `/bitrate?bitrate=<kbps>` (1 to 1000 Mbps) and returns the bitrate the
host applied, which can be lower. `StreamBitrate` (`StreamController.bitrate`) runs one change at a time while the stream
runs and keeps what it came to: accepted, limited by the host, or failed with Android's reasons (not connected; 404:
unsupported; 403: denied; another host error: rejected, with the host's message cut to 60 characters; anything else:
unconfirmed) and the texts of the Bitrate page's Apply row (`statusText`, `failureText`). An answer that arrives after the
stream ended is dropped.
Each reconnect clears the previous runtime bitrate result and uses the new launch’s applied bitrate. Replies from a
previous attempt cannot overwrite the current session’s bitrate or its Apply status.

`HostClient.clipboard` reads `/actions/clipboard?type=text` (at most 16 MiB) and `sendClipboard` posts plain UTF-8 text to
it; an answer with a body means the host does not support it (Sunshine). `ClipboardSync` (`StreamSteps.clipboard`, made
once the launch knows the PC) follows `StreamClipboardSync` of DELOS for Android: with Smart Clipboard Sync this device's
clipboard is sent once the stream runs and the PC's is fetched on Disconnect (not on Quit); Send clipboard sends also
what DELOS already marked, Get clipboard fetches. A clip DELOS put on the clipboard or already read carries its own
pasteboard type (`io.github.meitoncz.delos.streaming`) and is not sent again unasked; the mark is read without the
clip's content, which on iOS asks the player before an app reads it. The PC's clip is marked concealed
(`org.nspasteboard.ConcealedType`, the convention clipboard histories honour) while Hide clipboard content is on:
Apple has no equivalent of Android's sensitive flag. Results are toasts over the stream when Clipboard Sync Toast is on,
with Android's texts and its exception messages appended (the host's address instead of the full request URL, whose
client id is no help). tvOS has no system clipboard; its closest equivalent is a clipboard in memory for the app's run.

### Input during a stream

`GameInput` (DelosInput) sends to a `StreamInputSink` (the running `StreamSession`).

| Device | Mapping |
|---|---|
| Game controller (`GCExtendedGamepad`) | Lowest free controller number (`ControllerSlots`, up to 16, the active mask); with Multiple controllers off every controller is player 1 (mask 1) and their states are fused (`GamepadMapping.fuse`). An arrival event with the type (`PadArrival`, Android's `PadArrival.kt`: Xbox, PlayStation, Switch by the gamepad's class or product category, else generic; a controller that is not PlayStation but sends motion is announced as generic so the PC emulates one with sensors, with a toast and Select + L1 as its touchpad click. By default only a PlayStation controller sends its own motion, so the PC keeps every other controller as an Xbox one; *Gyroscope on other gamepads*, `checkbox_gamepad_motion_other_pads`, off by default, lets the others send theirs too), the buttons it has and the capabilities this app delivers (analog triggers, rumble and trigger rumble from the haptic localities, the light, the battery, the touchpad, the motion sensors in use). The gamepad's profile-level change handler sends the full state: `GamepadMapping` (Menu = Start, Options = Back, Home = Guide once held for 500 ms (a tap opens the stream menu), paddles, touchpad button, Share; the sticks through the profile's dead zone (`applyDeadzone`, Android's `handleDeadZone`, −20…20 %), −1…1 → ±32767, y up; triggers under 13 % released, 0…1 → 0…255; A/B and X/Y swapped with Flip face buttons). A controller without Select or Home gets them from Start + L1, Start + Select or Start + R1 (`ButtonCombos`). The buttons' system gestures are off while the stream runs |
| Mouse emulation | Start held for 750 ms toggles it (Settings → Controls, on by default; a toast says so): the PC's controller gets a neutral state, A and B click left and right, the D-pad scrolls a notch, the sticks move the pointer and scroll every 50 ms (Analog stick for scrolling: right, left or none), X held moves a fixed step that each Y doubles (`MouseEmulation`, Android's `mouseEmulationRunnable`) |
| Motion | The host's `motionEventState` request (capped at 200 Hz, as Android's sensors) turns on the controller's `GCMotion` (`sensorsActive` when it needs it; a controller that is not PlayStation only with *Gyroscope on other gamepads*, `PadArrival.ownMotion`) or, for player 1 with the motion fallback when the controller has none or the fallback is forced, this device's accelerometer and gyroscope (Core Motion; iPhone and iPad only, the Mac and Apple TV have none). Readings go through the rate, the duplicate check and the gyro smoothing (`GyroSmoother`, Android's One Euro filter, live from the stream menu) to `LiSendControllerMotionEvent` on SDL's axes (`MotionAxes`: the controller's z up out of its face is SDL's y; the device as a gamepad held screen up, with Android's display-rotation correction); a `MotionSend` line per second is logged while sensors are on. A controller that leaves gets a still gyro reading |
| Battery, light, touchpad | The battery (`GCDeviceBattery`) is sent at the arrival and every 120 s when it changed (`BatteryReport`, Android's `sendControllerBatteryPacket`), when Battery report is on. The host's LED colour goes to `GCController.light` of every controller of that number. A PlayStation touchpad's two fingers go to `LiSendControllerTouchEvent` (down, move, up; SDL's mapping to 0…1); with Touchpad as mouse, or when the host refuses controller touches, the first finger moves the PC's mouse (1920 × 943 touchpad points, one pixel each) |
| Rumble | `ControllerHaptics`: a CoreHaptics engine of the controller per motor (low frequency → left handle, high → right handle, trigger motors → triggers) playing an endless continuous event whose intensity follows the PC's amplitude, as Moonlight for iOS does; every controller of the number rumbles. A Joy-Con pair (a left and a right half on one number, or the system's combined "Joy-Con (L/R)") gives each half the stronger of the low and high values (`JoyConRumble`, Android's JoyConRumble.java), so both hands feel a game that drives mostly one motor; the halves are told by their product category or name, as GameController exposes no USB ids. Not verified with real Joy-Cons. A failed engine is stopped before it is let go and a new one takes the held level (a few failures before the feel reports a problem; choosing a feel clears it, as Android's new `RumblePlayback`); each engine logs its start, stop, system stops and resets and a summary of the levels it accepted every 10 s. Known limitation: some controllers list haptic localities to iOS and their engines start and accept every level, yet nothing vibrates; the Razer Kishi V3 Pro XL does this through GameController on an iPad Pro (2026-12-13). The app cannot tell, so the engine log (`haptic engine for … (localities: …)`) is where to look. A Razer Kishi V3 Pro / Pro XL (its name says Kishi V3 Pro, `RazerHaptics.isKishi`) rumbles through its own haptics HID interface instead, as on Android: on a Mac through IOKit (`KishiHIDHaptics`, non-exclusive, sandbox entitlement `com.apple.security.device.usb`), on an iPad through DELOS's own driver (`KishiDriverHaptics`, [Kishi haptics driver](#kishi-haptics-driver)). The low and high motors are two translated motors (`KishiChannel`) whose amplitudes become `RazerHapticsStream` frames (`RazerHaptics`, 1:1 from Android), so the rumble feel, the controller strength and a console's haptics apply; trigger rumble is ignored and a pulsed feel plays steady. A pad that stops answering frames is logged after 10 unanswered frames and keeps getting frames, because it comes back by itself: the XL stopped answering everything, buttons and sticks too, after a few changes of its own vibration strength (Razer button with L1/R1) and woke when a stick moved (iPad, 2026-12-13). Its next echo is logged and the rumble plays again; only a pad still silent through 10 s of rumble shows `razer_haptics_dead_toast`, once until it answers. |
| Hardware keyboard (`GCKeyboard`) | Per-key handlers; HID usage → Windows virtual-key code (`KeyboardMapping`, Moonlight's table) with the `0x8000` prefix; the modifiers from the held Shift, Control, Alt (Option) and Command keys; with Right Alt as Meta the right Option key is the Windows key. Control + Alt + Shift with Z releases or grabs the keyboard and mouse (250 ms later; released, the pointer is free and keys stay with the system), with Q disconnects, with C shows or hides the local pointer (`ClientKeyCombos`, Android's `handleSpecialKeys`: the letter never reaches the PC, the action runs once every modifier is up; Command may stand for Control, since Control + Option is VoiceOver's). When the window loses the keyboard (another app or window, the iOS app switcher) every key down at the PC is released there, the last pressed first |
| Mouse (`GCMouse`) | Relative motion (divided by 1.25, as Moonlight), left, right and middle buttons, the back and forward buttons as X1 and X2 only with Mouse navigation buttons on (Android's `mouseNavButtons`), scroll in 1/120 notches (20 per unit) |
| Touch | Android's default trackpad mode (`TouchTrackpad`): one finger moves the pointer by its motion in screen pixels, a tap shorter than 230 ms and 30 pixels clicks left, a two-finger tap clicks right, two fingers moving scroll (3 wheel units per pixel). Pointer touches are ignored while a mouse is connected |
| Pointer lock (iPad) | While the stream runs and neither its menu, the loader nor the result overlay is shown (`StreamContent.capturesPointer`), `PointerLock` (DelosInput) asks for the lock: `StreamPointerLock.prefersLocked`, which the app's root view controller (`OrientationLockedContainer`, the only one iPadOS asks) returns as `prefersPointerLocked`, with `setNeedsUpdateOfPrefersPointerLocked()` on every window's root. The system then hides the pointer and `GCMouse` keeps giving the trackpad's and mouse's relative motion to the PC. Where iPadOS refuses the lock (the scene's `pointerLockState` is not locked: Slide Over, a Stage Manager window that is not full screen), a `UIPointerInteraction` on the video gives the pointer the hidden style instead. It lets go when the menu, the loader or the result overlay shows, the stream ends, the scene deactivates or goes to the background, or the video leaves the screen |

The gamepad and keyboard handlers sit next to `MenuInput`'s (which sets the per-element and the keyboard-wide
handlers), so both work; `commandCapture` decides who uses the commands.

### DELOS Geranos, the touch controls

The one touch gamepad (Beta), on iPhone and iPad, ported one for one from DELOS for Android, whose
`docs/gui/GERANOS.md` is the specification (layouts, touch rules, the camera's owed turn, settings, the stream menu's page).

| File | Android | What |
|---|---|---|
| `GeranosLayout.swift` | `GeranosLayout.kt` | The three layouts in millimetres along the thumb's arc |
| `GeranosTouch.swift` | `GeranosTouch.kt` | One owner of every finger, the sticks, the camera (`OwedTurn`); no drawing |
| `GeranosPresence.swift` | `GeranosPresence.kt` | Whether the controls are over the stream: the switch, the gamepads, the stream menu |
| `GeranosPrefs.swift` | `GeranosPrefs.kt` | The rows of Settings → Controls → DELOS Geranos and when each shows |
| `GeranosControls.swift` | `GeranosControls.kt` | The overlay: `CADisplayLink` frames while something moves, sending (with three repeats 25 ms apart), `GeranosCanvas` in the style of `OscStyle` |

`StreamController.touches` gives it every finger that the menu's swipe did not take. Its size comes from the panel's millimetres per point (`PanelSize`).

**In the thumbs' reach** (owner, 2026-12-30; rule L20 of DELOS for Android). 100 % is what suits the window (`GeranosLayout.base`): the same size on every iPhone (short
side up to 100 mm), 1.6 times that on a 13 inch iPad (199 mm), in between by the short side without a jump. It follows the window, so an iPad's split screen and each
display of iPhone Duo have their own. The slider goes from 80 to 130 % on every device.

L3 and R3 of Clean and All buttons stand in a short row right above the topmost button of the fan's outer half circle, with its air (3.4 mm at 100 %), and belong to the
right hand's group: the statistics never move them alone. Clean's drawer button has the middle of that row, in one place whether the drawer is open or closed. A swipe that
starts on it turns the camera, so it opens the drawer when the finger lifts or rests. Without the height for the row under the top row and one line of the Compact
statistics, L3 and R3 of All buttons go beside that button, and only then to the top edge; Clean's three go there at once.

**The stream menu's swipe up** begins only in the free middle of the bottom edge (`GeranosLayout.beginsMenuSwipe`): in a strip 12 mm high, right of the stick with its reach
and left of the right hand's leftmost visible button; like a gamepad between the D-pad and the right stick. A visible button always keeps its touch. A first finger that lands
there never reaches the controls; every other one does and never opens the menu. Every screen and layout has such a place: where it would be under 10 mm wide, it goes on
around the D-pad up to the fan's lowest button, and like a gamepad above L3 and R3.

On a PlayStation stream the touchpad's button is the console's whole touchpad, as wide as the button. The finger reaches the console with the touch and moves
there with it (`GameInput.touchpadContact`): a tap under 250 ms clicks as it lifts, a finger that rests holds the click, one that has moved more than 2 mm
never clicks. The finger leaves the pad after its click. One finger at a time.

**Vibration** (owner, 2026-12-29), the last rows, the same in Settings, in an app's settings and in the stream menu, only on a device with a haptic motor (an
iPad has none): **Vibrate on touch** is the tick of a button alone, **Game vibration** the game's rumble on this device while no gamepad is there. While it is
on, **Rumble feel** and **Device rumble strength** follow it: the settings of the vibration section themselves, one stored value in two places
(`GeranosPrefs.places`). With Gamepad rumble off they rest. `DeviceRumble` decides what this device plays for player 1: without a gamepad only what the touch
controls let through. The open stream menu mutes it; once the menu closes, a rumble the game still holds goes on with the switch, the feel and the strength as
they are then. It ends when nobody asks for it any more, also when player 1's last gamepad goes. A tick does not end
the game's rumble: the two are players of their own in the system.

**With and without a gamepad.** Only without a gamepad (`checkbox_geranos_only_without_controller`, on unless changed) keeps the controls over the stream while no
gamepad is connected, all through a stream; off, they are there whenever DELOS Geranos is on.

| What happens | What the controls do |
|---|---|
| A gamepad comes | They let everything go, then shrink away |
| The last gamepad goes | They grow in after 2 s (`GeranosPresence.settle`); one that is back by then changes nothing |
| The stream menu's switch, with a gamepad there | It shows them until the next time one comes or goes. Hiding them again leaves the stored switch on |
| The rule is changed in the stream menu | It counts at once |

The way in and out takes about 200 ms, with reduced motion none; on the way out they take no finger and no room. The controls are player 1: a gamepad takes him
over, and he stays when it goes and the controls follow (`GameInput.onScreenFollows`), so the PC neither loses nor doubles him. Not verified on a device: how a
game takes the change, and how long a Bluetooth drop lasts.

Differences from Android:

- iOS reports the same safe area on both sides of a landscape iPhone, so the free band goes only to the side the interface
  orientation puts the camera cutout on (`GeranosCanvas.cutout`).
- An iPad has no Taptic Engine: Vibrate on touch is hidden there.
- Settings → Controls → DELOS Geranos → Preview on-screen controls shows it without a stream.
- It has no key grid beside it, so nothing of the old gamepad's opacity and floating sticks goes elsewhere.

The free on-screen gamepad, its editor and its stored layouts are gone (owner, 2026-12-29). `GeranosMigration` runs at every start, before the profiles are read, over
every profile, every game's own settings and each console's settings. Only the old keys say that something is left to do:

| Stored for the old gamepad | Becomes |
|---|---|
| On or off, in a profile, for one game or on a console | DELOS Geranos on or off, unless that is stored already |
| Opacity and vibration the player had changed (a game's own always count) | DELOS Geranos' opacity, and vibration on touch and of the game, unless stored already or DELOS Geranos was on |
| Hide with a gamepad, turned off (a game's own always counts) | **Only without a gamepad** off, under the same conditions |
| Only L3 and R3, Guide button, free sticks and their opacity, moved buttons | Deleted |

The same run carries the size over: `seekbar_geranos_size`, percent of one size for every screen, becomes `seekbar_geranos_scale`, percent of what suits the
window. A size the player had set stays as large in the hand on this device's screen (`PanelSize.shortSide`), to the slider's nearest step and within its
range; 100 stays 100.

Verified by `GeranosTests`, `GeranosReachTests`, `GeranosPresenceTests` (Android's tests ported) and `GeranosStreamTests`. How the camera feels in real games is not
verified.

### Frame rate

`CADisableMinimumFrameDurationOnPhone` is in `Config/Info.plist` (no `INFOPLIST_KEY_*` setting exists for it), so a
ProMotion iPhone reports and can show 120 Hz; the stream asks the host for the profile's frame rate (60 fps by default,
as DELOS for Android) with the refresh rate the display is expected to run (`DisplayRefreshPlanner.Plan.displayRefreshRate`)
as the client refresh rate.

### On an external display

Fully External Display Mode (`checkbox_enable_fullexdisplay`, per profile; the external-display mode of DELOS for
Android) sends a stream to a monitor or TV: on iPhone and iPad the scene the system offers with the role
`windowExternalDisplayNonInteractive` (USB-C, HDMI adapter, AirPlay screen), on the Mac another `NSScreen` than the
built-in one (else the one with the menu bar). `ExternalDisplayPlan` (DelosData) is that decision as a pure function;
`ExternalDisplays` (DelosUI) carries it out when the stream screen begins and ends and when a screen comes or goes:

- iPhone and iPad: the app's own window moves into the external scene (`UIWindow.windowScene`, so the interface keeps its
  whole state) before the video surface is laid out, so the stream takes that screen's size and refresh rate. The
  device's screen gets a black window whose touches go to `StreamController.touches` like the video surface's (the touch
  mode, the on-screen controls, the swipe up that opens the menu); the menu itself is on the monitor or TV and works with
  a controller. Afterwards the window comes back and the external scene keeps none, so the system mirrors again.
- Mac: the app's window moves to the other screen in full screen and back to its frame afterwards.
- The screen goes away during the stream: the stream is left, as Android finishes it.

There is no companion screen: Android's dual-screen pages, Main screen and idle dimming are not ported. Nor is Android's
Second display setting (Automatic, External display, Part of the device): an Apple device has no second panel built in,
so every second screen is an external display and the setting would change nothing.

## The Mac app

The `DELOS` target is one multiplatform target: `SUPPORTED_PLATFORMS` of `Config/Shared.xcconfig` lists `macosx`, and
what differs is set per SDK there (`[sdk=macosx*]`: the deployment target 15.0, the run path of the frameworks, the
entitlements, the hardened runtime, no UIKit scene or launch screen keys). It is native SwiftUI, not Catalyst; the
Mac parts are behind `#if os(macOS)` in `App/` and in the package.

| Part | On the Mac |
|---|---|
| Window | One `Window` scene (a second window would be a second interface over the one streaming core), hidden title bar, opens at 1920 × 1080 points (the system keeps it on the screen), resizes to any shape from 960 × 540 (the Stage adapts; the traffic lights lie over its corner, and 960 × 540 keeps the first status bar button below them) and goes full screen. Closing it ends the app |
| Quitting | `MacAppDelegate` answers Command-Q, the menu's Quit and the window's close with `.terminateLater`, has `StreamShutdown` leave every registered stream (Disconnect: the game keeps running on the PC; `StreamController.leave` joins a leaving that is already running), waits for streams that still stop behind the library (`StreamStops`) and quits when they are closed or after 5 s |
| Video | `VideoSurface`'s AppKit host (`NSViewRepresentable`) holds the renderer's layer on black, placed by the scale mode. The renderer's drawable and the screen size it reports are the panel's own pixel density, not a HiDPI backing store denser than the panel (`PanelScale`, owner 2026-12-14): the backing scale capped at the native mode's pixel width over the screen's width in points, never below 1 pixel a point. A 4K TV in "looks like 3200 × 1800" has a 6400 × 3600 backing store; the stream, DELOS Pearl, DELOS Tide and the presentation draw at 3840 × 2160 (scale 1.2), and a Retina panel in a native 2x mode keeps 2x. It reports that size and the planned refresh rate, a display link (`NSView.displayLink`) asks the screen for the plan's frame rate, as on iPhone and iPad, and a display mode switch the plan asks for is made for this app only |
| Display and Settings | `StreamDevice.current` reads `NSScreen.main` the same way (`PanelScale.pixels`), so the resolution choices, the stream plan and the device benchmark see the size the stream is drawn at. The audio session code is iOS-only (`AVAudioSession` does not exist on the Mac) |
| Wheel scrolling | A mouse wheel's notches (not a trackpad's precise scrolling or its momentum, which stay the system's) move the scroll view under the pointer smoothly, in every scroll view of the window (`WheelScroll.swift`, `smoothWheelScrolling` at the root): each notch adds `Motion.wheelLine` (40) points to a target the content follows on a spring (`Motion.wheelStiffness` 56, `wheelDamping` 12, mass 1; the DELOS website's inertial wheel), so fast notches add up and run further. The scroll view is the one whose own frame holds the pointer (hit testing alone misses or over-reaches rows whose clip is off), nested ones first, and never one of a screen that stays unseen (`KeptScreen`: its opacity is 0, which AppKit does not count as hidden); a plain wheel over a sideways row at least half the window wide scrolls it sideways, and Game info's rows keep their focus room outside their scroll views, so they take the wheel only over their items and anywhere else the page scrolls. A spin stays on the scroll view it began on while its notches follow within `Motion.wheelBoostReset`, so a row the page brings under the pointer does not take it. Anything else that moves the content meanwhile takes over; off with reduced motion |
| Keyboard and mouse | `GameInput` (`GCKeyboard`, `GCMouse`) as on iPad; `GCMouse` gives relative motion without the system pointer. The Mac has no touch input |
| Pointer lock | While the stream runs and neither its menu, the loader nor the result overlay is shown, `PointerLock` (DelosInput) asks the AppKit backend to warp the pointer to the middle of the video, detach it from the mouse (`CGAssociateMouseAndMouseCursorPosition`) and hide it. It lets go when the menu, the loader or the result overlay shows, the stream ends, the app is no longer the active app, the window is no longer key, or the window closes |
| Stream menu | A tap of a controller's Home or the recorded buttons as everywhere; with a keyboard Control + Shift + M, Option allowed, never with Command (the M is kept from the PC and the pause lets go of the modifiers) or Escape held for one second (a quick Escape goes to the PC; the pause lets go of the held one). Both free the pointer by opening the menu |
| Key sound | A local `NSEvent` monitor drops key-down events that the interface does not use, so AppKit does not beep for each key the game keyboard reads; Command shortcuts and keys typed into a text field pass |
| Activity | During a stream a process activity keeps the display awake and App Nap off (the Mac's `isIdleTimerDisabled`); a Mac does not suspend a window that other windows cover, so the iOS rule to close the stream in the background is off |
| Status bar | The battery from IOKit power sources once a minute (`BatteryStatus(powerSource:)`; none on a Mac without one); the back button and the profile and settings entries of the profile menu are shown for the mouse |
| Discord status | `DiscordPresenceFollower` (DelosUI) follows the root's route and the profile's Discord status row (`ui_discord_presence`, Settings → Appearance → Interface, on by default, Mac only) and hands `DiscordPresence` (DelosData) the state: the library, or the stream on screen with its game's name, the first Steam app id of its metadata and the time the stream appeared; off clears it. As DELOS for Linux (`discord/DiscordPresence.kt`, `DiscordIpc.kt`), a background thread connects to the local Discord app's `discord-ipc-0` to `-9` socket (retried every 15 s while Discord does not run), sends `SET_ACTIVITY` for the application "DELOS" when the state changes and every 60 s, and clears it when the app quits (`applicationWillTerminate`). In the App Sandbox `TMPDIR` is the container, so the user's temp folder (`/var/folders/…/T`, where Discord makes its socket) is taken from `_CS_DARWIN_USER_DIR`; the entitlement `com.apple.security.temporary-exception.sbpl` allows `network-outbound` to exactly those socket paths (checked with a sandboxed probe: refused without it). iPhone, iPad and Apple TV have none: Discord takes no Rich Presence from mobile apps |
| Language | Settings → About → Language chooses System default or a supported language for this app. The change takes effect after quitting and reopening it. |
| Updates | A copy from GitHub's disk image checks for a newer DELOS for Mac, offers it on the start and home screens and installs it with Sparkle ("In-app update (Mac)" below); a copy from the Mac App Store or TestFlight (it has `Contents/_MASReceipt`) does not |

### Signing and sandbox

The app is sandboxed (`Config/DELOS-macOS.entitlements`: App Sandbox, network client and network server, for the stream's
and Wake-on-LAN's sockets, HTTP to the PC and Bonjour; Downloads read-write, for a saved problem report; Pictures read-write, for stream screenshots; USB, for the Kishi haptics; the mach-lookup exception of Sparkle's installer below; and the Discord status's socket exception above) and built with the hardened runtime. A build without a team is
signed ad hoc; the data protection keychain needs an application identifier from a provisioning profile there (error
-34018), so on the Mac `KeychainStorage` keeps its items in the login keychain. `tools/mac.sh` signs with
`Config/DELOS-macOS-adhoc.entitlements`, the same plus `disable-library-validation`: the hardened runtime only loads
libraries of the same team, and an ad-hoc signature has none, so the app could not load its own `OpenSSL.framework`
and debug dylib. A build signed with a team does not need it and uses the plain file. The release's disk image is Developer ID
signed and notarized by `tools/release-mac.sh`.

### In-app update (Mac)

DELOS for Mac is released as a notarized disk image on GitHub (DELOS-STREAM/DELOS-apple, tag `v<version>`, assets
`DELOS-<version>-mac.dmg` and `appcast.xml`), and it updates itself as DELOS for Android and DELOS for Linux do (Android's
`com.limelight.update` package and its docs/UPDATES.md): DELOS decides when to ask and shows the offer on its own card;
[Sparkle 2](https://sparkle-project.org) (SwiftPM, exact 2.11.0, linked by the app target on macOS only) reads the appcast,
compares the versions, downloads, checks the update and installs it, and DELOS starts again. iPhone, iPad and Apple TV update
through the App Store and TestFlight (App Review guideline 2.5.2): all of it is `#if os(macOS)`, and a Mac copy from the Mac App
Store or TestFlight (it has `Contents/_MASReceipt`) does not use it either.

| Part | Where | Android |
|---|---|---|
| Engine | `SparkleUpdates` (App/macOS): an `SPUUpdater` with its own `SPUUserDriver`, so Sparkle shows no window of its own; every step goes to `MacUpdates` (DelosUI). Sparkle's schedule is off (`SUEnableAutomaticChecks` NO, `automaticallyChecksForUpdates` false), no system profile is sent. A build without `SUPublicEDKey` (`DELOS_SPARKLE_PUBLIC_KEY` in Config/Shared.xcconfig) never starts Sparkle | `UpdateChecker.kt`, `UpdateHttp.kt`, `PackageApkInstaller.kt` |
| Feed | `https://github.com/DELOS-STREAM/DELOS-apple/releases/latest/download/appcast.xml` (`MacUpdates.releaseFeed`, through `feedURLString(for:)`): GitHub's latest release, never a draft or pre-release. A debug build asks nothing unless `update_debug_server` (a defaults key or the launch argument `-update_debug_server <appcast URL>`) names a test appcast | `UpdatePolicy` |
| Versions | Sparkle compares the appcast's `sparkle:version` with `CFBundleVersion` (Android's versionCode, `MAJOR * 10000 + MINOR * 100 + PATCH`, Config/Version.xcconfig); the card names `sparkle:shortVersionString` | `SemVer.kt` |
| Integrity | Sparkle accepts only an update signed with the EdDSA key whose public half is `SUPublicEDKey`, and with the same Developer ID team as the running app; HTTPS only | `Checksums` (SHA-256 from the release) and Android's signature check |
| Sandbox | `SUEnableInstallerLauncherService` YES: Sparkle's Installer.xpc (inside Sparkle.framework) installs outside the sandbox; the app reaches it through the mach-lookup exception `$(PRODUCT_BUNDLE_IDENTIFIER)-spks` and `-spki` (both entitlement files). The app downloads itself (network client), so the Downloader service stays off | — |
| Cadence | `MacUpdates.runChecks`, run by `MacUpdateHost` while the scene is active and no stream is on screen: `checkForUpdatesInBackground` at once, then every 15 minutes, never more often across trips to the background, and never while a Sparkle session is open (an offer waiting for its answer). "Later" answers Sparkle "dismiss" and hides that version for 3 days; a background offer of a hidden version is dismissed without showing; a newer one shows at once; Check now (`checkForUpdates`) shows it even after Later | `Shell.kt:411-441`, `UpdateSchedule.kt` |
| The card | `UpdateOfferCard`: the problem card's glass card, scrim, pop and pill buttons; the accent download icon, "DELOS x.y.z is available", DELOS for Linux's sentences (it also installs and starts again), the first three lines of the release notes (`ReleaseNotes`, Markdown or HTML from the appcast) or the download's bar and percent. On the start and home screens, over every platform's settings after Check now; never with the problem card, a layer, the side menu or the portal. It has the commands while it shows (`ShellRouter.updateCard`): A runs the focused button, B is Later (Cancel while downloading) | `UpdateOfferCard.kt`, `UpdateCardTexts.kt` (desktop) |
| States | Offer (Update, Later) → Downloading (Cancel: back to the offer; Update then asks Sparkle again and installs at once) → Installing (Sparkle checks and unpacks; the install starts only while the card shows, so never during a stream; Sparkle quits DELOS, which leaves no stream behind, `MacAppDelegate`, installs and starts it again) or Failed (Try again, Later): download, signature (`SUSignatureError`, `SUValidationError`: the checksum sentence), install | `UpdateController.kt` |
| Settings | About → Updates: Check for updates (device-wide, on by default; off sends nothing) and Check now, whose value is the answer (`UpdateSetting`) | `NativeSettings.kt:523-537`, `UpdateStatusText.kt` |

A release: `sh tools/release-mac.sh <version> [notes.md]` builds, signs, notarizes and staples the disk image, then Sparkle's
`generate_appcast` (the tools of the same Sparkle version, checked against GitHub's digest) writes `appcast.xml` with the image
signed by the key in the login keychain and the notes embedded; both go to the release. The key is made once (`sh
tools/release-mac.sh keys`, docs/BUILDING.md "Mac update key").

## Apple TV

One code base; the differences are in `FocusItem`, the root's commands, the stage and the storage.

| Part | On tvOS |
|---|---|
| Focus | The system focus engine moves the focus (D-pad, Siri Remote swipes, controllers). `FocusItem` is `.focusable()` with `@FocusState` kept in step with its `FocusModel`, and registers its frame, action and menu in the model as elsewhere, so a context menu is placed beside its item. Select is the item's action. `tvFocusSection()` (full-width focus sections) lets Up and Down reach the top navigation, the profile chip, the tabs and the name field from an item beside them: the engine only moves to views that overlap along the other axis. A scroll view that holds items carries `leavesFocusToItems()` (ScrollOwner.swift), never `.focusable(false)`: on tvOS a scroll view that is not focusable shuts its items off from the engine, so no direction enters it from outside, while the focus a screen sets itself still lands there and moves between its items work. Home's games were lost that way once the top navigation had the focus, until Settings and back set it again (DELOS-apple#105); Settings' rows, the artwork grid, a scrolling row of circles and a dialog's field had the same. Checked by `tools/tv-focus.sh` |
| Layers | A layer or the side menu is `modalFocus`: every other item becomes unfocusable, and the root asks the engine to look again (`resetFocus` in a focus scope, items marking their model's focused item `prefersDefaultFocus`) 150 ms after the owner changes, because the engine otherwise keeps its focus on the item that went away until the next press. Not when that item has the system focus by then (`FocusModel.needsSystemFocus`): asked anyway, the engine moved it to the list's first row. The element a layer belongs to keeps its focus look |
| Another tab's row | The focus goes to a row that is not on screen yet. tvOS meanwhile moves its own focus to a tab, which is no press of the player's: the model waits for the system's focus to reach the row, at most a second (`FocusModel.awaitsSystemFocus`), the row asks the engine to look again (`resetFocus`) when its two requests were refused, and the tab row goes back to its anchor (#107) |
| Commands | Menu is back (`onExitCommand`; at the first screen the system's Home), Play/Pause or a long press of select is the context menu, a controller's X too. `MenuInput(only: tvCommands)` brings the buttons the system has no event for: the left menu button (side menu), X, Y (toast action), L1 and R1. The system reports a controller's X as Play/Pause as well, and SwiftUI's Play/Pause command does not say which device sent it (a technical limit: DELOS for Android maps only a TV remote's keys, `ShellActivity.android.kt:283`), so `MenuInput.playPause` drops a Play/Pause while a controller's X is down or within 300 ms of its press or release, and an X within 300 ms after a Play/Pause it let through; with a controller connected it decides 50 ms after the Play/Pause, when the controller's own report of the same press has arrived. One press of X is one `.options` (issue #54). Left and right reach a screen that captures them (`onMoveCommand`: a Settings row's value). Settings tabs are focus items on tvOS (no L1 and R1 on the remote). The profile menu has Profile and Settings rows, as on touch, because the remote has no left menu button |
| Text fields | The `TextField` itself takes the focus and select opens the system keyboard; a `FocusItem` around it would take the select. `Navigator.textEditing` does nothing on tvOS: the keyboard is a screen of its own that ends itself, Menu closes it |
| Stream | Menu and Play/Pause reach the app only through a focused view, so the loader and the running stream hold the focus on an invisible item. Play/Pause opens the stream menu; so does Menu when no game controller is connected (a controller's Menu is Start for the PC); either closes it. A controller's X that the system also reports as Play/Pause goes to the PC only (`MenuInput.playPause`). `GameInput` is unchanged |
| Sharing | No browser, share sheet or pasteboard: a sent log or report goes to the phone as a QR code (`ReportCodeScreen`, `Screen.reportCode`) on the page the SteamGridDB key uses too (`QrPage`, PhoneKeyScreen.swift; its sizes from `PhoneKeyLayout.plan`), as on an Android TV ([DIAGNOSTICS.md](DIAGNOSTICS.md#on-an-apple-tv)) |
| Held direction | The focus engine repeats a held direction by itself: first after 0.5 s, then every 110 to 220 ms, 125 on average (Apple TV simulator, tvOS 27, Siri Remote, 2026-12-24). A technical limit: no public API sets that pace, so the 150 ms of the other devices do not hold there. Refusing a step that comes too soon (`shouldUpdateFocus(in:)` of a controller around the root, tried) makes the engine try again when it likes, 150 to 400 ms after the last step. `HoldWatch` knows that a direction is down (the window's arrow presses, `ArrowPresses`, and a controller's stick) and sets `HoldPace.holding` after 400 ms, so Home shows the bars and looks nothing up as elsewhere. A slider steps once for a press, when it is let go: SwiftUI reports a direction nobody takes (`onMoveCommand`) only then |
| Safe area | `Stage.safe` is at least the title-safe area, 60 points above and below and 90 at the sides (the system's own is 60 and 80). 1080p and 4K Apple TVs both give 1920 × 1080 points; the stage is larger by that area than Android's TV's ([The stage](#the-stage)) |
| Text | `Stage.minimumText` is the floor of `tpx`: 24 stage pixels at the Automatic interface scale (`Stage.tvMinimumText`, 16.4 points), so the captions of the handheld design (14 to 23 px) are raised to it. It shrinks with the stage: the layouts were made with it. Android's TV has no floor. A deviation from Android that the owner may veto |
| Look and motion | The full look of the iPad (owner, 2026-12-16: Apple TV hardware does not need Android TV's reductions): the edge dissolve and its Settings row, Home's title and info row sliding with the focus, the library row's glide, the device benchmark's motes and breath, and a first profile with the default appearance (DELOS background, hero blur, animations on). Android's TV reductions exist for slow TV boxes (Android docs/gui/PERFORMANCE.md) and are not ported |
| Status bar | No touch back button; a wired connection shows no Wi-Fi icon |
| Storage (decision L7) | Hosts, profiles, per-profile settings, default PC, playtimes and played games are in `UserDefaults` on every platform, which is the one store tvOS keeps (Apple allows 500 KB; a heavy use of 6 profiles, 4 PCs and 80 apps each measures about 217 KB, `StorageMirrorTests`). The planned file store with a mirror was never built, so nothing needs mirroring. Files are caches: the images and, on tvOS, the artwork matches (`Caches/artwork-matches`). The client identity is in the Keychain |
| Info.plist | `NSLocalNetworkUsageDescription` and `NSBonjourServices` apply; `UIStatusBarHidden` is an iOS-only setting (`[sdk=iphone*]`), `UIRequiresFullScreen~ipad` an iPad-only key |

The focus model's `unregister` leaves the focus where it was when a whole screen goes away, so going back returns to the item that was focused.

### Top Shelf

The Apple TV home screen's Top Shelf shows the games last started, one section per PC (the home screen row of
`TvChannelHelper` on Android TV, its rules in `TvRecentGames.kt`). Each start of a PC game from the library or a link
(`ShellActions.play`, where Android's stream activity calls `ShortcutHelper.reportGameLaunched`; PlayStation streams have
no game list) goes to `RecentGamesRecorder`: the PC's section is made or renamed, the game's earlier entry goes and a new
one is added last with its title, its weight (whole seconds since 1 500 000 000 s of the Unix epoch, so the latest start is
first; on equal weight the entry added later leads, as Android's re-inserted program), its 16:9 card and its signed
`art://launch` link (`LaunchLink.signed`, Android's `createAppShortcutIntent`). A section keeps the 10 newest games
(`RecentGames.maxPrograms`, Android's `MAX_PROGRAMS`). When `HostStore.loadApps` gets a game list that differs from the one
it kept (`HostStore.appsChanged`, Android's app list poll), entries of games the PC no longer lists go; an empty list is not
taken as final, because Android believes one only after three in a row and `loadApps` keeps no such count.

The card (`TopShelfCard`, Android's `TvProgramArt.kt`) is a 960 × 540 JPEG drawn with Core Graphics off the main actor
from the first source that decodes: a host utility's built-in wide art (`BundledArtwork`), the SteamGridDB wide cover, each
whole on a blurred, 40 % darkened fill of its own colors (the 920 × 430 covers are wider than 16:9 and often carry the name at
an edge); else the library's placeholder colors with the PC's box art at the right (48 px inset, 16 px corners, at most 40 %
of the width) and the name at the bottom left (Unbounded SemiBold 52 px, at most three lines); else the colors with the name
(64 px). Sources are fetched in that order, each only when the one before is missing.

`RecentGames` and `RecentGamesStore` (module `DelosShelf`) keep the list as one JSON file with the cards beside it in the
App Group container (`group.<app bundle id>`, Info.plist key `DelosAppGroup`, `Library/Caches/RecentGames`, written off the
main actor in order, unused cards deleted on save). A card's file name carries the start's weight
(`<PC>-<app>-<weight>.jpg`), so each start's card has its own address, as Android's card address carries `?v=`. Then
`TVTopShelfContentProvider.topShelfContentDidChange()` asks tvOS to reload. Removing a PC removes its section and its
cards (Android's `computerRemoved`). The extension (`TopShelf/ContentProvider.swift`, target `DELOSTopShelf`, embedded only
in the tvOS build) reads the list and returns `TVTopShelfSectionedContent`: sections titled with the PC's name, the most
recent PC first, 16:9 items (`.hdtv`, Android's `ASPECT_RATIO_16_9`) whose select and Play open the signed link, which starts
the game without the security prompt. With no game started the static Top Shelf image of the brand assets shows. iPhone,
iPad and the Mac record nothing.

Limits: the App Group needs a signing team with the group registered for both bundle ids; a build without the
entitlement (`CODE_SIGNING_ALLOWED=NO`) records nothing and shows the static image. tvOS may empty the caches, which
empties the Top Shelf until the next game starts. Android's per-channel order chosen by the user has no Top Shelf
counterpart. Checked in the tvOS 27.2 simulator with a list and cards written into the group container: the PCs' sections
with their wide cards show above DELOS, and selecting a game opens the app with its link. Not verified on a real Apple TV,
nor with a game started from a real PC.

Not verified: a real Apple TV (focus, the Siri Remote's touch surface and long press, the Siri Remote's key hints and their switch to a gamepad and back, the system keyboard, the Menu button of controllers, wired network, HDR and streaming). The simulator reports its remote as an extended gamepad, so Menu opening the stream menu without a controller is covered by unit tests only.

## Sounds and haptics

`Feedback` plays move, select, back, open and error as preloaded media cues through `AVAudioPlayer`.
Preparation and audio-session calls run on a dedicated serial queue, never on the main actor. iOS and tvOS use
the playback category with mixing outside a stream; an existing playback category and the stream's
moviePlayback mode are preserved. UI cues never deactivate the shared session.
The media volume controls sound; the ring/silent switch does not select the playback policy.
Interface sounds and haptics have independent toggles. On a controller every cue that buzzes has one of five feels (`CueHaptic`,
Android's `CueHaptic` in `CueHaptics.kt`; owner, 2026-12-13), one vocabulary every output renders as well as it can and
always the same on both grips, and differing in length, rhythm, pitch and envelope at once (owner, 2026-12-13: a bit
stronger, and clearly different): a tick for moves, steps and menus opening or closing (very short, sharp and high), a
click for selections and everything else that buzzes (a firm two-stage thunk with a deep body), a soft click for going
back (a long, gentle, low swell), a double for an error (two strong buzzes 200 ms apart, start to start) and a swipe for
a tab switch (a longer sweep ramping up). A cue's haptics go through `CueHaptics`: to every connected external
controller that can vibrate (`GCController.haptics` with a handles or whole-controller locality, not attached to the
device; `ControllerCueRumbler`, one haptics-only engine per controller playing `CueTaps`: a tick one full transient at
the highest sharpness; a click a full transient over a 70 ms dull continuous body that fades; a soft click a 0.18 s dull
continuous swell, the weakest; a double a sharp transient over a 50 ms continuous buzz, twice; a swipe a 0.14 s continuous
tap ramping up while its sharpness rises; at most one shaped continuous tap per feel, because control curves act on
everything playing) and to a wired Razer Kishi V3 Pro (XL) DELOS can vibrate (on a Mac always, on an iPad while DELOS's
driver runs for it, even clipped to the iPad, which has no motor; `KishiCueRumbler` plays each feel as Kishi clicks
through `KishiCues`, Android's `kishiClicks`, each click one or more 30 ms frames back to back (`RazerHaptics.clickFrames`)
and the silent frame after the last (`RazerHapticsStream.playOnce`): on a V3 Pro XL a tick two full keyframes in two bands
at about 187 and 303 Hz (about 15 ms); a click two frames, a full 131 Hz attack fading over a full 59 Hz body that rings
into the second frame and fades; a soft click three frames at 47 Hz swelling up to code 48 and back; an error's buzz one
full frame of 76 and 131 Hz, twice; a swipe two frames rising from 76 to 303 Hz while the strength ramps up; on a V3 Pro
as many frames of rumble at the heavy frequency (`RazerHaptics.clickLevels`); its GameController motors do nothing and
are skipped), and the Interface haptics row shows with it; and to the iPhone's own Taptic Engine ([below](#haptics-of-the-iphone))
only when no such controller is connected. Undo, toasts, a controller coming or going and the end of a
stream never buzz. Limit, as against Android's f6cb0ddf6: a wired DualSense gets interface haptics only where the
system offers it as a controller with haptics; Android's burst on its voice coils through the controller's USB audio
interface has no counterpart here, because an iOS app has one audio output route (`AVAudioSession`), so playing on the
controller's audio interface would move all of the app's sound, the stream's included, to the controller (details in
[PLAYSTATION.md](PLAYSTATION.md), "USB voice-coil routing constraints on iPad"). Not verified on a real controller.

Moving focus plays move except after an explicit focus-silence request. Activations use their item's cue, and
an explicit action cue replaces that default instead of playing twice. Artwork filters already route chip
activation through this path; reset is select, opening is open, and closing is back. The connect flow uses open,
error on wake timeout, select on arrival and back on cancellation.
`FeedbackTests`, `CueHapticsTests`, `PolishFeedbackTests` and `ConnectFlowTests` cover suppression, de-duplication,
haptics routing and flow cues.
Physical-device media volume, silent-switch behavior, first-cue latency and mixing with a real stream are not verified.

### Haptics of the iPhone

The iPhone's vibration follows each cue's sound: one tap where the sound has one, two where it has two, brighter or duller with it.

- **Patterns** (`CuePatterns`): data, measured from the sound files: a transient tap at each onset, its strength from the sound's
  envelope (at most 0.65 of full), its sharpness from the brightness. A cue has one or more variants (`CueVariant`); the first is the app's.
  A swell adds one soft continuous body under the taps. Its control curve scales everything that plays, so `CueTaps.pattern` raises the
  taps over it by what the curve takes, and the body lasts from the pattern's start past its last tap. A sound that changes its onsets needs new times:
  `CuePatternTests` compares them with the files.
- **One cue at a time** (`CueVoice`): a new cue ends what is left of the last. A move within 50 ms of another cue is that press's own
  focus change and is not felt. A step (`move`, `step`) of a held direction (`ShellRouter` reports the repeats), or within 120 ms of the
  same step, plays at 0.55 of its strength.
- **Player** (`PhoneCuePlayer` over `TapticCueEngine`, a haptics-only `CHHapticEngine`): the engine runs and each pattern has its player before the
  first cue. Everything runs on a queue of its own; the main thread only hands the cue over. After a reset the engine and its
  players are made again at once; after a stop it starts with the next cue or when the app becomes active. Without a cue for 30 s it rests.
- **With the sound**: the pattern starts when the sound leaves the speaker (the output latency plus one buffer, `CueSoundPlaying.latency`). Over 60 ms
  (a wireless headphone), or without the sound, it starts at once.
- **Who gets it**: the Interface haptics switch and the controller rule above. Undo, toasts, a controller coming or going and the end of a
  stream have patterns that are off. An iPad, an Apple TV and a Mac have no Taptic Engine and play nothing.
- **Trial** (`HapticsTrial`, [DIAGNOSTICS.md](DIAGNOSTICS.md#interface-haptics-trial)): a debug build's `CueTuning` changes the strength, the sharpness
  and the variants of the whole app.

`PhoneCueTests` covers the held step, the replaced tail, the switch, the missing engine, resets and the trial. Not verified on an iPhone: the feel, the
match with the sound, the first cue's latency and the ring switch.

## Glass

Where DELOS for Android blurs the background behind a surface (`Modifier.glass`), the Apple app uses Liquid Glass
(`GlassShape`, iOS, iPadOS and tvOS 26 and later); before 26 the surface token is a plain fill. The glass follows the element's
size (rule G1 "Glass by size" in DELOS for Android's `docs/DESIGN_SYSTEM.md`, owner 2026-12-19, the same on every platform; its
element table lists every component's class):

| Role | Elements | Glass |
|---|---|---|
| `control` | Small and pressable: icon circles, chips, small pills, the back button, small round buttons, tabs, key caps, text fields | Clear (the background shows through, with the system's lensing and highlights), the surface token at 65 % of its alpha over it, interactive on iPhone and iPad (it reacts to touch) |
| `badge` | Small and only read: badges, status and info pills, the pills over cover art, the PIN boxes, page dots | Clear as `control`, not interactive |
| `panel` | Large, with text: hint bubbles, the help panel and docks, cards, dialogs, context menus and popovers, the side menu, sheets, the stream's panels and statistics, the PIN pad's body | Regular (blurs what is behind it and adapts its shade to it, as the system's menus), only a light tint (the surface token at 10 %), not interactive: the blur makes its text read over a bright game background as over a dark one; a heavy tint only turns it into a plate |
| `bar` | Large, the app's own bars (`ChromeGlass`): the top navigation, the volume dial's body | As `panel`, interactive on iPhone and iPad |
| over the video (`glassOverMedia`) | Anything shown over the stream | Large: regular with the scrim token at 10 %. Small: clear tinted with the scrim token at 85 %, the picture showing through |

The tint is a plain translucent fill over the glass, never the glass's own tint (`Glass.tint` turned the glass into a solid grey
plate). Reduce Transparency and Increase Contrast are the system's: Liquid Glass turns frosted and opaque by itself. A focus glow
is drawn over the glass and outside every surface, never under one: glass lenses a glow under it into coloured rings (the
tutorial's input cards, `TutorialCardGlows`).

The circles and the profile chip are `control` glass tinted with the token at its whole alpha (`GlassShape(share: 1)`), so they keep
Android's fill color on the glass material. The share changes only the tint's strength, never the glass.

A card with a caret (the context menus, the stream menu's popover, the popovers of the settings rows) is ONE Liquid Glass in
its outline with the caret (`CaretCardGlass`, shapes conforming to `CaretCard`; owner, 2026-12-19: a caret of another material
read as a piece stuck onto the card). The glass in the rounded body with a material caret (November: glass in this outline held a
menu's first opening 300-480 ms on a fresh iPad simulator) is gone: on iOS 27.2 the first popover opens as fast either way.
Liquid Glass ignores a clip, so it is never a larger glass cut to an outline.

Over the game overview the top bar's glass is a plain fill of its token (`glassFlat`, the prototype's `.sb-nav`): the page
is masked out under the bar, so the glass would only blur the still backdrop while the content moves past unseen.

Not glass: primary buttons (solid main color, as on Android), focus rings, progress bars, cover art and toasts (an
opaque navy card, as on Android, so it reads over any frame of a stream).

**The rule: every semi-transparent surface is glass.** A panel, pill, chip, badge or band over cover art, card, dialog,
menu, info box, sheet or popover whose fill lets the background through gets real blur: `GlassShape` with the fill as its
tint (`share: 1` where the fill's own alpha must stay, as the dark navy pills over cover art, `RGBA.overArt`). A flat
translucent fill stays only where glass is not wanted:

- scrims and veils that dim a whole screen, picture or tile;
- focus plates, rings, glows and knob halos;
- tracks of switches, sliders and progress bars;
- tints inside a surface that is already glass (or opaque): the chips and pills of a sheet, a popover, a menu card or a
  details card are a flat tint, never a blur inside a blur (`OverviewTag(onCard:)`);
- the base under cover art and images, which the picture covers;
- the material fallback before 26.

The on-screen controls over the stream stay a flat tint: they are drawn in one `Canvas` that redraws with every touch over
the live picture, and a glass pass per control there would cost frames while playing.

Many glass surfaces side by side (the letter keys of the settings search, the stream menu's tiles) share one
`GlassEffectContainer` (`GlassGroup`), so they sample the background once; glass is never animated by its blur, only by opacity,
scale and offset.

**Large glass never lies on large glass.** The content of a panel is marked with `onGlassPanel()` (the side menu, the console choice): a
focus plate or a card in it is its tint alone, as on Android, whose overlays give their controls no backdrop to blur (`Shell.kt:1031`,
`RowGlide.kt:322-325`). Regular glass over regular glass lifts the panel's colour past white: in the light theme the side menu's focused row
was bright yellow, magenta or cyan by palette. Small clear glass on a panel is fine. Glass in a row whose ends always fade has no backdrop
either and turns grey (the compact settings search's keys): it is its tint too (`glassFlat`).

### What the glass costs

An interface test on an Apple TV 4K (2nd generation, A12, 4K output) drew the stream menu at 22.5 fps, and at 54.3 with glass and blur off
(DELOS-apple#93). Its main thread was busy 85 % of the time at 47 % CPU: it mostly waited for a render server that was behind. At rest no
glass view is evaluated again; the glass is drawn anew because the picture behind it moves, and each `glassEffect` captures and filters
that picture on its own.

- **One group, bare glass.** `GlassGroup` draws its glass over everything else in the container, scales no content with it and leaves out an
  opacity inside it. So it holds only the glass: tints, icons and texts lie over it, shadows under it, and tiles fade through a mask on the
  group (`DockPlates`, which follows the tiles' focus and press through a preference). The search's keys report their places
  (`groupedGlass`, `glassGroupHost`). iPhone and iPad keep a glass per element (`GlassDetail.grouped`): theirs reacts to the touch on it.
- **No `shadow` around glass, none over a moving picture.** The render server blurs such a shadow again at every frame. `StillShadow` is a
  picture made once and shared by all tiles; `stillShadow(key:…)` does the same for a text whose color changes. A text that changes with
  the focus (the dock's caption) keeps the plain shadow: drawing a texture anew waits on the main thread.
- **Fill an outline, do not clip to it**: a gradient cut by `clipShape` to a card with a caret is a pass of its own at every frame.

GPU time per rendered frame in the Apple TV simulator (4K, an M6 Mac shared with other work; only the relation says something):

| Screen at rest, the picture moving | Glass passes | Before | Now | Plates |
|---|---|---|---|---|
| Stream menu | 9 → 1 | 5.9 ms | 2.6 ms | 2.2 ms |
| Stream menu with a page open | 10 → 2 | 6.0 ms | 3.4 ms | 2.5 ms |

The settings search went from 57 glass passes to 6.

**Plates on Apple TV.** Every Apple TV (until 2026-12-24 only those up to the A12) draws every glass surface as a
plate without blur: `GlassPlate`, the surface's tint and the light of the glass's edge ([The light look](#the-light-look)). A large plate is
at least 84 % opaque so its text reads over a sharp picture, and over the stream's video plates are near the scrim's dark, as the glass is
there. iPhone, iPad and the Mac draw Liquid Glass. What this gives on an A12 itself has not been measured yet: the interface
test's `look` line says `glass=plate` there.

`tools/ui/check_glass.py` (run by `tools/test.sh`) flags every line of `DelosUI` that fills a shape or a background with a
translucent color (`.opacity(…)`, an `opacity:` or `alpha:` component, a material, the `surface`, `surface2`, `surface3` and
`scrim` tokens) without glass. The exceptions above are listed in `tools/ui/glass_allowlist.txt`, each with its reason; an
entry that no longer matches a line fails the check too.

Focus rings are Android's `drawFocusRing`: the ring (5 px; 4 px on the profile chip) lies a gap of its own width outside the
element and the gap is filled with the background color; the glow is a box-shadow with a spread (a cover's `0 30 80 -18`,
the chip's `14 / 40 / -12`; `focusLook(glowSpread:gap:)`), drawn as a blurred, shrunk copy of the element's shape and
never under the element itself (its glass would show it through). The circles of
a row (`CircleRow`) share one ring that glides to the focused one over 560 ms (`GlideRing`, `glideRingHost`).

### The liquid focus border

Every focus border of the shell is a `FocusBorder` (Android `ui/Mercury.kt`, DESIGN_SYSTEM.md "Mercury, the liquid focus border"): a thin film of
the accent on the band's own line, with drops that run round it, stretch and flow into each other. All its numbers are in `Mercury`.

- **Motion** (`MercuryMotion`): the drops run one way only. With each change of the focus they rush like a flywheel that gets a push: they gather speed
  softly, are fastest about 0.15 s later, as the border lands, and coast down for long. They run 1.15 rounds ahead, a round being the outline but at most
  830 px, that of a Home circle: round a wide row they run as far and as fast as round the circle. A border that appears starts its drops on the
  side the focus came from; one that glides on, and the cover that flies into Game info and back, take them along (`FocusWaveHub`).
- **Size:** the share of a whole drop is `FocusLook.drops` or the call's `drops`; without one it is the largest that leaves 12 of the 24 px of
  focus air (`Mercury.fitting`). Rows, menus, keys, chips, options, fields and the segmented switch have lower ones (`Mercury.row` and the others).
- **Still, the plain band:** with reduced motion, in Low Power Mode, on Apple TV (`FocusWaves.move`) and over a stream, where nobody provides
  `focusWaves`. Under another level (the side menu, a layer, the launch, a card, a hint, a row's popover, a sheet) a border stands as it is and
  goes on afterwards: `wavesStill(under:)` on what is covered, `wavesOver()` on a popover or a sheet inside the screen.
- **Drawing:** one mesh and one draw in a `CAMetalLayer` of its own on a display link at the effects' rate (`MercuryRenderer`), outside SwiftUI as
  the backgrounds are. The link exists only while the border shows; it rests once a border whose level is covered is drawn, and wakes with
  what the border is given. The cover's flight holds other borders only while it is drawn itself. While the border changes its size
  it is drawn with the interface's own frame (`presentsWithTransaction`), so picture and frame never part.
- **In a dissolve layer** a platform view shows a placeholder, and the layer would be drawn anew with each frame of the drops. There the border only
  says where it lies (`LiftedBorders`), and the item's dissolve draws it over its layer (`LiftsBorders`): at a scroll view's edge it fades and does
  not blur. Home's covers do the same for the live cover and its mirror.
- **Glow:** a border that casts a shadow is drawn in two parts: what casts it lies still under the film (`FocusBorder.Part.under`), so the
  shadow is not made anew with every frame.
- **Cost:** one frame of a cover's border takes 0.02 ms of the processor on an M-series Mac, a wide row's 0.04 ms; unoptimized it was 1 and
  2.4 ms, so `DelosMercury` is optimized in Debug builds too.

**Long rows of circles.** A row stands still in the middle while it fits with the focused ring of its first and last circle on the screen
(`CircleRowLayout.endRoom`). Else it scrolls (`LogoScroll`): the focused circle glides to the start, its ring at the logo's left edge, the last one stops
at the clock's right edge, and 84 px over and under the row are left for the glow (`glowRoom`). The row reaches over its column's margins to the edges of
the screen (`rowReach`). On iPhone Duo the start screen has all circles in one row in every pose; Devices, pairing and the found consoles have as many rows
as fit over what follows, and one row that scrolls where they do not (`circlesInOneRow`). There the gap grows until the circle at the cut edge shows and is
clearly cut (`peekGap`, Android's `CircleRowFit.kt`), so the row tells that it goes on. On a low iPhone (17e) the circles of Devices and of pairing get smaller, down to
half, before the title or a label is cut or the page scrolls (`CircleColumn`, L12); the places keep their width. Their labels take a second line there as on every larger screen (`wholeLabel`), and one without spaces (Japanese) breaks
between its characters (`LabelWrap`). A finger that drags such a row turns no page of the start screen
(`ScrollingRows`). `LongRowTests` checks one to eight PCs on every shape: nothing of a focused circle crosses an edge, the pill or the notice.

## Readable colours

Text reads in every palette, both themes, with Material You's hues and in both PlayStation themes (WCAG AA, 4.5:1; Android
`docs/DESIGN_SYSTEM.md`, "Readable colours", C1 to C4). `ReadableColorsTests` checks all of them.

| What | Where |
|---|---|
| `text2`, `text3` and the accents as text (`accentText`, `accent2Text`, `accent3Text`) are lifted in their own hue only where they do not read on the theme's surfaces. `accent`, `accent2`, `accent3` are for fills, rings and lines, never for a text or an icon | `DelosColors.makeLegible`, `Legibility.lifted` |
| `onAccent`, `onAccent3`: the design's ink where it reads on the fill, else white or the dark ink. `onAccent2`: a mark on the second accent or the gradient to it, 3:1 | `Legibility.inkOn`, `markOn` |
| Over the video always the dark variant of the player's palette (a console's stream: the dark PlayStation theme), with the system's dark glass; a new overlay takes it with one modifier | `View.overVideoColors()`, `\.delosOverVideoColors`, set by the root |
| The app's own screens follow the theme, also over a stream's end: the loader, the exit scene, the result (`onScrim`). One exception: a console stream's loader and exit are dark in both themes | `StreamScreen.swift`, `PlayStationPassage` |
| A state on the app's own surfaces (online, a check's result, a slider's ranges) is a color of the theme, never a constant. Only PlayStation's light theme has its own; over the video the fixed `StatusColors` stay | `DelosColors.status` (`StatusInks`) |
| Home's info row and Game info's header in the light theme: the greys and the accent text move towards the text colour as far as the game background under them needs, without a dark shadow | `Legibility.header`, `textShadow(themed:)` |
| Network, battery and clock on Home, which stand on the game picture itself: the picture is measured under them. Under a contrast of 2.8 the theme's ink gives way to a very dark one (light theme: a very light one) in the picture's hue, at 4.5:1 or better, never black; it comes back from 3.6 on. Game info scrolled more than half way to its darkened picture is judged by that one (`HomeArt.heroDeep`). They glide in 0.6 s, at once with reduced motion and on Apple TV | `HeroInk`, `Legibility.givesWay`, `otherInk`, `HeroLuma` |
| The tags on the game picture (Home's info row, Game info's header): measured against what the pill shows, which is the picture under its fades and shades, then the clear glass or, in a flat layer, the tint alone, then the tag's color. Words under 4.5:1 get lighter in their own hue (light theme: darker); where that cannot read they take the opposite ink of their hue, and the rim turns to the same ink at 32 %. Words glide in 0.6 s, the rim in 0.3 s, at once with reduced motion; plates on Apple TV stay as they are | `TagInk`, `TagGround`, `Legibility.readable`, `GlassShare.shown`, `GlassShare.clear` (measured on the system's glass) |

### The theme and the system's mode

The theme is Auto, Light or Dark (Android `docs/DESIGN_SYSTEM.md`, C4; owner, 2026-12-27) on iPhone, iPad, Apple TV and the Mac: each of them has
a dark / light mode the player can change. Auto is the default (owner, 2026-12-28); a saved profile that holds Light or Dark keeps it. `AutoThemeTests` and `AppearanceTests` check it.

| What | Where |
|---|---|
| Stored: `dark` as before Auto, and `followSystem` beside it. Under Auto `dark` keeps the last fixed theme, which a version without Auto shows | `Appearance.theme` |
| Which theme shows is decided in one place; nothing else reads `Appearance.dark` or the system's mode | `Appearance.showsDark`, read by `DelosColors(_:)` |
| The system's mode is read above the window: the traits of the app's `UIWindowScene` (`registerForTraitChanges`), on the Mac `NSApplication.effectiveAppearance`. An external display's scene is left out | `SystemTheme` |
| DELOS's own light or dark scheme is set on the window. Not with `preferredColorScheme`: on iOS 27 it overrides the traits of the whole scene, which then keep DELOS's theme and never report a change of the system | `View.windowTheme(_:streaming:)` |
| A change in sight cross-fades every color token in 600 ms, whether the player, the profile or the system made it; the DELOS background fades in with it. At once in the light look and between the PC and the PlayStation side | `ThemeFade`, `AmbientRenderer.fadeIn` |
| The background's Metal layer is drawn within the interface's commit while the theme changes (`presentsWithTransaction`): a drawable shown by itself comes a frame before the rest, a bright flash | `AmbientRenderer.draw` |
| A change out of sight is there with the first frame, without the fade. When DELOS leaves, the system takes its picture in both modes and shows the one of its mode on the way back; nothing may use the GPU there, so the theme that was not in sight is a cover of its background color, which fades out after three frames. Never over a stream | `Returning` |

### The PlayStation side's theme

The PlayStation side is blue in the player's dark or light theme (owner, 2026-12-27; Android `docs/DESIGN_SYSTEM.md`, "Platform sides"). The
dark one and the PC side are as they were: what the light one added is nothing in any other theme. `PlayStationLightTests` checks it, the
contrast of its states and the veil against the approved prototype's picture (`ps-veil-prototype.txt`, the same file as Android's).

| What | Where |
|---|---|
| The two palettes: blue, gold as the second colour, white with a trace of blue (light: a dark blue) as the third. They are palette colours only: no component asks for the side or adds a line, ring or edge of gold. `gradientEnd` is the far end of every gradient that begins in the main colour: the second colour, but a light blue here, since blue and gold would mix to grey. Every screen of a console takes the side's colors from the root, which fades them with the theme | `DelosColors.playStation(dark:)`, `View.playStationColors()` |
| The background: dark, the navy with lines of light and dust; light, the "Veil": the same places and motion with light mixed in instead of added, each line the white edge of a sheet that falls away under it, dust over it. On both the first line is blue and the second gold, on the dark one over a wide soft gold light, and a part of the dust is gold (Android `PsBackground.kt`, `PsVeil.kt`, `PsDust.kt`). Reduced motion holds the light one still and without dust (the dark one is still with its dust). Drawn by Metal in a layer of its own ([Motion outside SwiftUI](#motion-outside-swiftui)) | `PlayStationBackground`, `PlayStationNavy`, `PlayStationVeil`, `PlayStationDust`, each with its `.metal` file |
| A change of the theme: the old picture fades out over the new one in the 600 ms of the colors. Each side's colors fade on their own, so changing the side is at once and its backgrounds cross-fade in 700 ms | `PlayStationBackground`, `ThemeFade` |
| A console's stream: the loader's tunnel of light opens into the video, so it and the exit are dark in both themes. The side is dark under them for as long and cross-fades there and back; a stream that could not start says so in the player's theme | `DelosRoot.playStationDark`, `PlayStationPassage` |
| A control that is off has a 2 px edge (switch, tick box, dot) and a slider's track is darker: both would be white on a white row | `DelosColors.offEdge`, `track` |
| Small glass (circles, pills) stands on a soft shadow, `0 10 26 -18`, which gives way to the focus ring; a picture made once per size. The light look has a stronger edge of the pill in its place | `RestShadow`, `DelosColors.pillLine` |

## The light look

The interface has two looks (owner, 2026-12-24; the rule, the same for every platform, is in
[PERFORMANCE.md of DELOS for Android](https://github.com/DELOS-STREAM/DELOS-android/blob/main/docs/gui/PERFORMANCE.md#the-light-look)): the
**full look** of every device, and the **light look** of every Apple TV, for now, as of every Android TV (owner, 2026-12-24). Layout, texts, input, focus motion, entrances and
behaviour are the same; an effect that only decorates is off there or has a cheap form. `LightLook.on` decides it once, in
one place; `-DelosLook light` or `full` forces either look in a debug build.

| Part | Full look | Light look |
|---|---|---|
| Glass, materials | Liquid Glass | Plates (`GlassPlate`), the compact statistics too |
| Blur of the video behind the stream menu, of the screen under a dialog, the side menu or the portal, and of what enters or leaves | yes | none (`softBlur`): the scrims and the plates carry the texts; the portal's scrim is 94 % |
| Focus borders | liquid ([Mercury](#the-liquid-focus-border)) | the still band (`FocusWaves.move`) |
| Focus glows, drop shadows | blurred | none (`softShadow`, `GlowDisc`, `PlateGlow`): ring, scale and plate show the focus |
| A change of the theme or the palette | cross-fades in 600 ms | at once (`ThemeFade.runs`) |
| Shadows under texts | blurred | sharp (`textShadow`), none under a dark text of the light theme |
| The DELOS background, the PlayStation one | moves | the chosen background as one still picture, drawn once and only recoloured for another game or palette ([Backgrounds](#the-still-background)); the PlayStation one, dark or light, without its dust |
| Home's description and right column (tablet layout) | fade through with the focus | wait until the row has glided (`SettledDetails`, 260 ms), take the game in the same views, a frame each, and fade in; the rings are filled at once |
| The bars while a direction is held | breathe | stand still |
| The game background | tilts, an animated one plays | still, its first frame |
| Pulses, bobs, breathing glows | run | still or away (`LightLook.loops`); the Play pill's sweep runs, as on a TV on Android |
| Connecting to a PC | ripples over the whole screen | one arc orbiting in the orb, as `TvLoader` on Android |
| A stream's start | the tunnel | the still scene of reduced motion |
| Lists' ends | dissolve | fade (`EdgeDissolve.sigma`) |
| Animated covers | play | play, and hold their frame through fast focus steps |
| Still passes over the whole screen (the game background's fade, game info's backdrop) | drawn as layers | one texture each (`bakedInLightLook`) |

At rest the library, settings and menus then draw no frame but the clock's, animated artwork, and a text or badges that scroll to be read. An
effect uses the helpers of `LightLook.swift`, or asks `LightLook` itself. What each part gives on an A12 has not been measured; of the
old look only glass and blur together, the edges' blur with the glass, and the animated covers were
([What the glass costs](#what-the-glass-costs), [Edge dissolve](#edge-dissolve)).

**The check** `python3 tools/effects/check_effects.py` (run by `tools/test.sh`) finds every call that costs time on each frame (blur, glass and
materials, shadow, shader, offscreen layer, mask, clock, endless animation) and compares it with the ledger `tools/effects/effects.txt`, where
each has its decision (`off`, `light`, `bounded`, `absent`) and the reason. An effect that is new or undecided fails it. It cannot see
large gradients, big pictures and work done on every focus step: those are for the review.

A dark surface with a colour of its own (the prototypes' navy: the overview's cards, the notifications, the stream menu's pills, the volume
dial) takes it through `DelosColors.inPalette(_:)`, which turns it to the chosen palette and leaves it as it is in the DELOS palette;
the overview's cards take the surface colour in the light theme instead, and the dial's ring has the palette's accent. Context menus
and popovers have the palette's surface colour already.

`PlainCovers` is something else: the plainer covers every Apple TV and the Mac have.

## Backgrounds

`Backdrop(kind:)` draws every background of DELOS for Android (`BackgroundKind`), ported from `AnimatedBackground` in
`shell/ui/Backdrop.kt` and the AGSL sources in `shell/ui/BackgroundShaders.kt`. As there, the theme color lies at the
bottom; over it a picture with the base gradient (`hsl(base, 40, 8)` → `hsl(base, 38, 5)` dark, `hsl(base, 45, 96)` →
`hsl(base, 38, 90)` light) and the background, blended with "screen" in the dark theme. Everything is drawn on the
prototype's 960 × 540 canvas, scaled uniformly and extended along the longer axis (`BackgroundParams.canvas(for:)`).
The clock runs at 0.96 per second, 0.15 of that with the system's Reduce Motion (the profile's Animations setting
leaves the background's pace alone, as on Android). `BackgroundParams` is Android's `BgParams`
(hues, saturations, `s()`) with `lights()`, the three colors of the shader backgrounds.

| Kind | Android | Apple |
|---|---|---|
| Aurora, Tide, Silk | `drawAurora`, `drawTide`, `drawSilk` on the Compose canvas | The shapes' values from `CanvasBackgrounds`, drawn by `AmbientCanvas.metal` ([Motion outside SwiftUI](#motion-outside-swiftui)): same shapes, colors and alphas; plus-lighter (Android: Plus) in the dark theme |
| Contour | AGSL `CONTOUR` and the radial glow in `drawContour` | `Contour.metal`: the lines and the radial glow in `delosAmbientContour` ([Motion outside SwiftUI](#motion-outside-swiftui)) |
| Nebula, Plasma, Lava, Caustics, Bokeh, Orbit | AGSL with the shared `PRELUDE` (`hash`, `noise`, `fbm`, `tri`, `pick`, `emit`) | `Backgrounds.metal`, `[[stitchable]]` functions drawn by `delosAmbientLights`; glow 0.62 dark / 0.5 light, plus-lighter dark / normal light |
| Still | the base gradient | the base gradient |

The Metal ports differ from the AGSL text only where Metal must: GLSL's `mod()` is written out (`x - y * floor(x / y)`,
Metal's `fmod` keeps the sign of `x`), `atan` is `atan2`, and Orbit's
`pow(d, 2.0)` of a negative `d` is `d * d`. Tide always samples its waves at the right edge too: Android stops at the
last multiple of 12 pixels, which is the edge only at 16:9, and on a wider screen the waves would slope down to the
corner. The fallback of Android below version 13 (Aurora in place of a shader) is not needed. Material You has no
counterpart. In debug builds `-DelosBackground <kind>`, `-DelosTheme light` and `-DelosPalette <name>` pick the
background, the theme and the palette ([BUILDING.md](BUILDING.md)).

### Motion outside SwiftUI

Every tick of a SwiftUI `TimelineView` is a transaction: SwiftUI re-evaluates the graph, every glass container on the screen
included, and renders effects such as `colorEffect` on the main thread inside the window's commit. On a Mac mini on a 4K TV
at 144 Hz that cost about 10 ms a tick, more than a refresh, so every tick was late and the covers' glide dropped frames;
the main thread was idle 0–3 % of the time in the library (DELOS-apple#102). The motion that runs while nothing else moves
therefore runs outside SwiftUI, looking exactly as before:

| Motion | Drawn by | How it stays identical |
|---|---|---|
| Contour and the shader backgrounds | The backdrop's pass ([One pass](#one-pass)), from `AmbientMetalBackground` | The fragment functions `delosAmbientContour` and `delosAmbientLights` call the same `[[stitchable]]` functions (linked into the pipeline) with the same uniforms and composite as the SwiftUI layers did (base gradient at its opacity, then the glow and the lines or the lights plus-lighter dark / source-over light); the pass blends the result with "screen" in the dark theme as before. Measured against the SwiftUI path at a fixed clock: 0.03 % of the pixels differ by more than 2 levels (the glow's gradient rounding) |
| Aurora, Tide and Silk | The same | `delosAmbientAurora`, `delosAmbientTide` and `delosAmbientSilk` (AmbientCanvas.metal) draw the shapes `CanvasBackgrounds` works out, waves and ribbons sampled as its paths are. `CanvasBackgroundMetalTests` renders both at one instant: under 0.04 % of the values differ by more than 4 levels, 9 at most (the edges' antialiasing) |
| The PlayStation side's background | `PlayStationBackground`: its own `CAMetalLayer` and display link for each theme, 30 pictures a second | `PlayStationProgram` draws the navy or the veil as one full-screen function, then the large lights and the dust as quads. The dust's population is made once for a size off the main thread and kept in Metal buffers (`PlayStationDust`); a compute pass places every mote and decides which ones show, and a part that does not show has no area. The clock's phases are reduced in double precision before they become floats. `PlayStationPictureTests` compares it with the CPU's picture at one instant, on two screens in both themes: under 0.8 levels of 255 apart on average, 0.007 % of the values by more than 16 (the small points' antialiasing). For an iPhone 14 Pro Max's screen a picture takes 0.1 ms of the main thread on an M6, 4.0 ms as a `Canvas`, and 0.7 ms of the GPU dark, 1.1 ms light |
| The game background, its tilt, cross-fades and frames | The same pass, from `HeroScene` | The tilt is the matrix SwiftUI's `HeroTiltEffect` had (`HeroTilt.transform`), worked out for every picture in phase with the shared clock. `BackdropPassTests` |
| The online pulse (start screen's PC) | `PulseOutline`: a shape layer with keyframes of the same SwiftUI shape at 160 phases per 2.4 s, in phase with the shared clock | Same shapes, easing and opacity |

The backdrop is drawn at the screen's full pixel size, less only where its GPU time passes a quarter of a frame (`AmbientResolution`,
down to half), half a frame while a picture with details shows (an unblurred game background, a placeholder). Nebula and Bokeh are always drawn at half the width and height and scaled up linearly (`AmbientMetalBackground.canvasShare`,
Android `SMALL_CANVAS`): their shaders cost about three times the others', and at half the size nobody can tell them apart
(`CanvasBackgroundMetalTests.halfTheSizeLooksTheSame`).

The background never waits for the GPU: `CAMetalLayer.nextDrawable()` holds the main thread while all three drawables are on their
way, so a tick with two drawings under way is left out (`AmbientQueue`).

A copy drawn inside a layer effect (the edge dissolve's mirror, the hint's lifted copy; a layer effect cannot
draw a platform view and shows SwiftUI's yellow placeholder instead) keeps its `TimelineView`. The welcome's shockwave is a layer effect
over the whole backdrop, so it asks for `ShellBackdrop(inEffect: true)`, which draws it in SwiftUI (`BackdropInEffect`), without a game background
(1.7.2 did not: its welcome was the placeholder). With Contour and the shaders, the tilt and the pulse moved, the main thread in the
library at rest went from 0 % to 76 % idle on that Mac. Aurora followed after a tester's Apple TV 4K (2nd generation) was 77 % busy
in the library at rest (DELOS-apple#93); in the Apple TV simulator that went from 11 % to 2 %.

### One pass

The whole backdrop is one picture (`BackdropPicture`) that `AmbientRenderer` draws in one render pass into one opaque `CAMetalLayer`. Until
2027-01 it was five layers: the theme color, the game background as a tilted layer in a group with an opacity, its fade, the animated
background blended with "screen", and the vignette. The render server drew the groups, the tilt and the blend offscreen over the whole screen at
every frame, and each glass surface read the result again. On an iPhone 14 Pro Max the library scrolled with 536 to 578 ms of
hitches a second, with the game background and the blur of the list's edges off with 30.

| Order | What | How it is blended |
|---|---|---|
| 1 | The theme color | The pass is cleared to it |
| 2 | The game background: a quad with `HeroTilt.transform` in the vertex function; `delosHero` lays up to four games over each other (`HeroScene.most`), the one shown and those that fade out, as one group at the App background opacity | source-over |
| 3 | `HeroFade`, with iPhone Duo's stops there (`delosHeroFade`) | source-over |
| 4 | The animated background: its own fragment function, or for one that is drawn smaller (Nebula, Bokeh, Aurora in the light look) a texture of it, drawn 30 times a second under a game background | "screen" dark, source-over light |
| 5 | The vignette (`delosVignette`) | source-over |

- Each picture of the link is shown at the link's `targetTimestamp`, not as soon as the GPU is done with it: on a 120 Hz display 60 pictures a second
  then came 8, 16 or 24 ms apart.
- Without a game background Nebula and Bokeh are drawn with everything else at half the width and height.
- Colors are blended gamma encoded, as Core Animation does (`bgra8Unorm`), and the target stays opaque.
- `HeroArt` and `HeroLive` are SwiftUI views that draw nothing: they decide what shows (the render, the dwell, the hold, the release) and tell the
  `HeroScene`. It holds the fades, added up like SwiftUI's own (`BackdropFade`). The cross-fade to another game starts once that game's texture
  is there; the last game stays until then.
- `HeroTextures` uploads each picture once, off the main thread, and keeps the last ones (48 MB, none after a memory warning). A frame of an
  animated game background is uploaded when it changes. A placeholder is drawn once for its hues, icon and size (`HeroPlaceholder`), by
  Core Graphics off the main thread and at most 1920 pixels wide.
- The link runs at the effects' rate while the tilt, a fade or an animation moves, at 30 while only the animated background does under a game
  background, and stands still when nothing moves: with the light look the backdrop draws nothing at rest.
- The game overview's zoom and drift are a transform of the one layer (`BackdropDepth`); `delosVignette` is told of them, so the vignette stays in place.

`BackdropPassTests` composites the same pictures with the old SwiftUI layers and compares, in both themes, at three phases of the tilt, in a
cross-fade, unblurred, with a placeholder, an animated background and the Duo's fade: under half a level of 255 apart on average, 4 at most.

### The effects' frame rate

Owner, 2026-12-25 (Android `ui/EffectPace.kt`): what the player moves (rows, focus, menus, screens, drags) and every transition that belongs
to it runs at the display's own rate, 120 Hz on ProMotion. What loops for decoration draws at most about 60 times a second, always in whole
steps of the display's frames (`AmbientSchedule.period`): 60 of 60, 120 and 240 Hz, 48 of 144. Android draws 72 of 144; the Mac keeps 48,
because it missed frames at 144 Hz (DELOS-apple#102). A display of 60 Hz, Apple TV's too, draws as before. Each driver has its own limit:

| Driver | Limit | Effects |
|---|---|---|
| Core Animation, in the render server | `preferredFrameRateRange = .effect()` on the animation and on its group | The online pulse (`PulseOutline`), the Game info hint's bob (`LayerBob`) |
| `CADisplayLink` | the same range on the link | The backdrop (`AmbientRenderer`, 30 when only the animated background moves, under a game background), the PlayStation background in either theme (30), the liquid focus border (`MercuryRenderer`), animated covers, the welcome film |
| `TimelineView` | `.ambient()` | The battery, spinners, the stream menu's breathing ring, badges that do not fit |
| `TimelineView` with a clock of its own | `.animation(minimumInterval: AmbientSchedule.interval)` | The tutorial's breathing card, glyph and ghost finger, the running device benchmark, the Ambient mode preview, the portal's rings and the launch tunnel; these two go to the display's rate for their burst and opening |
| A SwiftUI animation that repeats for ever | `.atEffectPace()` | The highlight round Play, the held bars' breathing, the PC's dot in the side menu, the dot of a running check |

- `atEffectPace()` asks the same animation only for the times of whole steps; between them SwiftUI gets an unchanged value.
- A Core Animation rate is a wish: while something else moves at 120 Hz, the render server may draw the effect in those frames too.
- Not limited: the light that crosses a focused cover, the change from one game background to the next, texts that scroll because they do not
  fit, toasts, the screenshot's wave, the tutorial's sparks. They belong to a movement or run once. On Android, limiting the first two made
  the library's steps worse.
- Do not put more effects on common frames for the interface's sake: on Android that cost frames while the row moved.

### The still background

In the light look a background is one picture (`AmbientMetalBackground.still`), at one place of its clock. Drawn anew for every game it
cost an Android TV's GPU up to 670 ms (Bokeh), so the pattern is drawn once and only takes the game's colours (owner, 2026-12-24;
Android `Backdrop.kt · TvPatternBackground`): `AmbientPattern` draws the kind's own fragment function into a texture with its three
lights in pure red, green and blue, and `delosAmbientRecolour` maps those to the game's or the palette's lights over the base
gradient. The backgrounds only mix their lights, so the picture is the same (`CanvasBackgroundMetalTests` compares both). Tide's waves
are shades of one light each; Silk's ribbons run into a second shade, a second texture. What has edges is as sharp as the screen, soft
clouds alone are smaller (Nebula and Lava half, Plasma a quarter). Aurora, and Tide and Silk in the light theme, do not come apart into
three lights: they are drawn again, 420 ms after the focus came to rest on a game (`RestedBackground`), Aurora at a quarter of the size.

### The game background

Behind the library the backdrop shows the focused game's background (Android's `HeroArt`, still path): its
SteamGridDB hero, else its cover, else the PC's box art, else its placeholder art (`PlaceholderArt`, hues from Java's
`String.hashCode` of the name, as Android's `appArt`). `HeroRender` composes it over the hero area (`HeroGeometry`:
the stage plus 90 px per side; a wide hero fitted to the width over a blurred, darkened extension, any other image
cropped), saturates it by 1.15, blurs it by Settings → Appearance → App background blur (three box blurs, vImage) at
420 px wide (1600 unblurred) and fades it diagonally; `HomeArt` keeps the renders and decoded images in memory, each
render with how bright it is where (`HeroLuma`, by which the texts over it are judged), until the system runs out of it. It
shows at the App background opacity, fades into the theme color at the bottom and the left, cross-fades in 900 ms
and tilts on Android's 25 s orbit (`HeroMotion`, 15°, overscan 1.02; still with reduced motion). Over it the animated
background's base gradient fades to 12 % and repaints at 30 Hz. With Match the app's colors the animated background
takes the game's three colors (`GameColors.dominant`, Android's `dominantHues` with a port of material-color-utilities'
CAM16/HCT; from the cover, the game background's while the cover's are unknown), smoothed per frame
(`BackdropTints`). An animated hero plays over its still render (`HeroLive`, see [Animated artwork](#animated-artwork)).
The vignette (`Vignette`, Android `Backdrop.kt:286 · drawVignette`) lies over every background: transparent to 55 % of a
120 % × 90 % ellipse centred at 50 % / 40 %, the theme's scrim at its edge. Not ported: Android's Material You path.

## Settings

`Appearance` (DelosData) holds Settings → Appearance with the defaults of DELOS for Android. `AppearanceStore` keeps one
per profile in `UserDefaults`; reading is lenient, so an unknown option falls back to its default without losing the
other settings.

`StreamSettings` (DelosData) holds Settings → Stream and the Audio tab's "Play audio on PC", and `StreamSettingsStore`
keeps one per profile the same way (key `stream.<profile id>`), lenient and clamped:

| Field | Android key | Default | Values |
|---|---|---|---|
| `resolution` | `list_resolution` | nil: Android's unset default (`StreamResolution.forDisplay` → `AspectRatios.defaultResolution`, owner 2026-12-13): on an iPad, Apple TV or Mac (`DeviceHardware.largeScreen`, idiom not phone; Android: TV or 600 dp) the display's shape at 1080 lines (1920 × 1080 on 16:9, 1440 × 1080 on an iPad's 4:3, the display itself when it has fewer lines), on an iPhone the Device native size closest to 1280 × 720 (1564 × 720 on a Pro Max) | the four steps of the chosen aspect ratio and the display's own, portrait too on a squarish display (`StreamChoices.resolutions`) |
| `fps` | `list_fps` | 60 | 30, 60, 90, 120 up to the display's highest rate (`maximumFramesPerSecond`, at least 60, 2 Hz to spare), and that rate when it is none of them (`StreamChoices.frameRates`) |
| `bitrateKbps` | `seekbar_bitrate_kbps` | nil: `StreamPlan.defaultBitrateKbps` of the resolution and frame rate, so it follows them until the slider moves | 1 to 1000 Mbps in steps of 1 Mbps |
| `codec` | `video_format` (same stored values) | Automatic | Automatic (H.264, HEVC), AV1, HEVC, H.264, each only when the device decodes it (`VideoCodec.choices`); `formats(decodable:)` is what the stream offers, Android's decoder choice |
| `playAudioOnHost` | `checkbox_host_audio` | off | |

The first row of the Video section is the aspect ratio (`list_aspect_ratio`, `AspectRatios`, a port of Android's
`AspectRatios.kt`): Device native (the default, labelled with the screen's ratio, "Device native (4:3)"), 16:9, 16:10, 21:9,
32:9, 4:3 and 3:2. It only filters the resolution list; the stream uses the chosen resolution. Each ratio offers four steps
(HD, Full HD, 2K, 4K in its shape: wide shapes keep the class's height, tall ones its width); Device native offers them in
the screen's shape plus the screen itself (13" iPad Pro: 1280 × 960, 1920 × 1440, 2560 × 1920, Native (2752 × 2064)). Every
size has even sides, each rounded down (`StreamResolution.even`, Android's `AspectRatios.even`): the screen's own (iPhone 15 Pro:
2556 × 1178), a typed Custom resolution, one stored by an earlier version and, last, what the launch asks for
(`StreamSettings.resolution(displayWidth:displayHeight:large:)`), because a PC's encoder often does not start at an odd size and 4:2:0
PyroWave refuses one. PC render scale is a percentage the PC applies itself, rounding to even sides. Sizes
above 4K plus a quarter (`AspectRatios.pixelLimit`) are left out. Every resolution is labelled by its numbers
(`AspectRatios.name`); one that equals the display's own resolution keeps its Native name and stays only in Device native or
a ratio of the same shape. A new ratio keeps the resolution when it is among its steps, else takes the step of the same
width, else the nearest height (`AspectRatios.closest`). Camera cutout (`list_display_cutout`, `CameraCutout`, a port of
Android's `CameraCutout.kt`, DELOS-android #166) sits under Picture fit in Display → Picture, per-app and PlayStation
settings, and shows only on an iPhone: the notch or the Dynamic Island is its cutout (`StreamDevice.cutoutFree`: the
landscape panel without the safe area at both sides, each side rounded down to a multiple of 8; the home indicator's bottom
inset is no cutout, nor are an iPad's or Apple TV's insets). Whole screen (the default) lays the picture over the whole
panel. Beside the cutout keeps the video surface inside the side safe area (`StreamController.besideCutout`; the black
under it fills the bands) and makes the screen's own size the panel without the band (`StreamChoices.screen`): Native,
Device native's shape, Automatic and the upscaler's target follow it (iPhone 15 Pro: 2556 × 1179 → 2200 × 1176).
Switching it moves a resolution of the native list to the new list's of nearest height and keeps any other. A PlayStation
stream keeps its fixed sizes and only places the picture. A stored value the device does not offer is replaced when Settings opens
(`StreamChoices.normalized`, Android's `normalize`, checked against every ratio's sizes so the filter alone never drops one):
the closest size the ratio offers, 60 fps, Automatic. Android has no "Automatic" resolution: here it is the first choice and reads
"Automatic · 1564 × 720" (`videoformat_auto` and the display's resolution, joined by `settings_screen_dot_join`).
Optimize game settings (GeForce Experience's `sops`) is no setting: DELOS for Android always sends it off, and so does
`StreamPlan`.

`SettingsScreen` (DelosUI) is Android's settings screen: on a stage that is not compact the title at (150, 124), the
tabs between their L1 and R1 badges at y 206, centred, the rows from y 312 and the 520 px description panel 56 px to
their right. A compact stage (`SettingsLayout`) drops the title, puts the tabs at y 128 (only the selected one keeps its
label, as on every stage under 1760 px wide), the list at y 202 with 48 px margins and the help as a dock under it
(`HelpDockLayout`: a quarter of the stage, room for three tall rows above it, and the glass of the panel). The list's edges
fade only while rows lie beyond them, growing with the first pixels scrolled (`scrollEdgeFade`, 14/90 px, 24/40 px compact),
and the focused row is kept 72 px from the top and 110 px from the bottom, scrolling only when it leaves them on a critically
damped spring that settles in 600 to 950 ms (`SettingsScrollMotion`, Android's `MarginBringIntoView`). The tabs
are a `TabRow` placed by `TabRowLayout` (centred on the stage, or flush right beside the compact search circle) on a
`SelectionPillHost`: the accent pill's two edges are two springs, the one in the direction of travel stiffer, so it stretches
between tabs. Rows are Android's: icon, name, value, the cost chips (GPU, latency, network) of the stream rows that have them
(`SettingImpact`, and their legend in the panel), a switch whose knob springs over 420 ms, a slider that fills in 160 ms and
whose knob grows by 18 % inside a halo, one plate behind the focused row whose glow is clipped outside it (`PlateGlow`: blur
50, offset 20, spread -24), and an entrance staggered per tab. On iPhone, iPad and Apple TV a tab's list is made over a few
frames (`PacedRows`: the rows through the focused one in the frame it appears in, in each frame after it as many as it makes in 4 ms, at least
one, until the screen is full, the rest once the turn is over), unless it was kept (`SettingsTabPages`), so a tab switch never makes and lays out a whole list in one frame (the Controls tab took 140 to 155 ms on an iPad Pro); its rows keep
their entrance times however late they are made (`entranceScope(anchored:)`), and a row (`SettingsListRow`) is drawn again
only when it changes, not at every drawing of the screen. Y, or the Search button (a glass circle on a compact stage),
opens the search (`SettingsSearchView`): a letter picker and a field share one query, and every row of every tab that
contains all its words is listed (kana, Hangul initials and pinyin initials for Japanese, Korean and Chinese). What a step costs
is under [Settings: what a step draws](#settings-what-a-step-draws). The Devices tab
has Manage devices, Pair a new PC and Startup (the default PC and Skip the start screen, `SettingsModel.swift`). About has the
Version row, Diagnostics (Keep diagnostic logs) and, on the Mac only, the update rows ("In-app update (Mac)"; the App Store and
TestFlight update the others). Centered screens (Create, Profile) are a `CenterColumn`: on a compact
stage it keeps clear of the status and hint bars, its gaps shrink with `Stage.compactScale`, and what is too tall scrolls
with the focus kept in view and its edges fading; the avatar grid takes as many columns as fit. `StreamSettingsForm` makes the rows (`SettingRow`: Android's key, tab, section, icon, label, value, help)
from the settings and the device (`StreamDevice`: the screen's native pixels and highest rate, `DecoderSupport`) and
applies every change, so the view only draws; the help is `SettingsHelp.details` (the chosen value and its line, a
blank line, `help_<key>`). Where Android's help names something not ported (Warp modes for the frame rate, the stream
menu's bitrate), the summary of the catalog or no value line is used instead.

#### Settings: what a step draws

An Apple TV 4K (2nd generation) held the main thread for up to 233 ms at a step of a settings list and for 1.4 s as the search opened
(DELOS-apple#93). Every step drew the whole interface, every row and the list of every setting; the search made all its results at once,
each twice, and folded and measured every text on the main thread, again at every letter. The rules since then:

- **The screen does not read the focus.** What shows the focused row reads it in a view of its own: `FocusedRow` around the help (as on
  Android, docs/gui/PERFORMANCE.md there), the plate of `SettingsRows`, `FocusBreathingTop`, `onFocusChange` for what only acts. A `FocusItem` asks for its
  own flag on every platform. The hint bar follows the focus, so the root holds it in `OwnReads` and reads `Navigator.chrome` (what is open on
  the screen), never `screenHints`. A step draws the row that loses the focus, the row that gains it and the help.
- **Rows are made once per change.** `SettingsRowSource` is everything they are made from, as one value; `SettingsRowCache` keeps each tab's
  rows while it is the same. A list that is still growing (`PacedRows`) draws its rows alone: nothing around them, so no text in them is worked out again.
- **How a narrow list stands is worked out before its rows are drawn** (`RowStack`, DELOS-apple#88). With the help beside a compact list
  every value row stacks (the value in a pill under its name) while any of them does not fit on one line. `View.rowStack` decides it once
  for a tab from all its rows, the advanced ones too, the width `SettingsFit.rowWidth` gives them and the widths of their texts
  (`RowWidths`; `DrawnText` measures each text once for a size and a weight, in whole pixels as SwiftUI does), and keeps the answer until
  the rows, the stage or the language change. A list that grows never changes its arrangement. Before, each row drew hidden copies of its
  name and its value, wrote three widths into its state, and the whole list was built again once one row had to stack. What a row's name
  or value is drawn with has to be counted in `RowWidths` too: `RowStackTests` compares both for every row of every side.
- **A finger's scroll is nobody's news** (`SettingsRowFrames`). UIKit scrolls the list by itself; what hears of it at every frame costs the frame.
  - A row registers its frame in the list's content (`FocusSpace`, as an anchored row's items do), once for each layout. Where it is on the screen is
    worked out when a step of the focus, a menu or a popover asks (`FocusModel.frameNow`): from the scroll view's own offset (`ScrollGlide.asks`).
  - A popover follows its row through one reader that exists while it is open (`FollowedRow`).
  - Every 30 points the list looks which rows are in or beside a faded edge (`DissolveSight`); only their dissolve reads its place. The others are idle.
    A row's layer reaches only as far as the row draws (`SettingsRowsRoom.layer`): its plate, ring and glow are the list's.
  - Only the focused row tells where it is for the plate (`SettingsRowTarget`, `EnvironmentValues.itemFocused`): an anchor changes at every frame of a
    scroll, and so did everything that gathered those of all rows.
  - Where iPhone Duo's focused row opens (`DuoRows`), the rows' layout moves the scroll and still hears of each frame.
  - A glide moves the platform scroll view (`ScrollGlide.native`), which takes a third off the main thread's work in a held scroll. Not on tvOS: the
    system's focus engine scrolls that view too, and the list could come to rest with the focused row out of view.
- **The stacks around the list do not ask it** (`SettingsListRoom`): a stack asks a scroll view for its size at several widths, and every row was laid
  out at each of them, again for every row that a growing list got.
- **A label that fits is a text alone** (`MarqueeLabel`, `ViewThatFits`): the track of a scrolling label (a clock, a mask, an effect layer, three
  geometry readers) exists only where the text overflows. Two of them in every row were worked out again at every frame of a scroll.
- **What glides is not drawn by Core Graphics**: on an Apple TV with plates the focus plate on its way and the help panel in a tab's turn draw
  the plates' gradient edge (`GlassDetail.edge`) as a stroke under a gradient mask (`GlidingGlass`, `EnvironmentValues.gliding`); a gradient
  stroke is drawn on the main thread again at every size and place. At rest they are the plain plate.
- **A row's `FocusItem` is drawn twice in a step on tvOS** (the model's focus, then the system's), its content once (`SettingsRowContent`).
- **The settings stay under the search, and the search under the settings** (`SettingsWithSearch`, the only view that follows it): opening and
  closing shows the one and hides the other, in one frame, and the list stands where it was. What is unseen takes no touch and no focus and
  rests (`EnvironmentValues.covered`), a frame later than it is hidden, for a change of the surroundings is looked at by every element. While
  the search is open the settings' focus is `parked`. On iPhone Duo only one of the two lists is there, or both would travel with a pose.
- **The search is made ahead, a little in each frame** (`SettingsSearchBuild`): once the settings have rested for 0.7 s, two keys, then
  Space, Delete and Clear, then a result at a time, never while the focus or a finger moves. Opened before it is ready, it shows as soon as
  everything in view is there, whole, and the presses that came meanwhile follow (a Mac makes the rest at once). 0.7 s after it closed it goes
  back to its start, without a query. Another window size drops the unseen views.
- **The root does not read the search either**: the top bar (`ScreenChrome.settingsSearch`), the side menu's edge and `ModalFocus` read it in views
  of their own.
- **A layer draws nothing under it.** What the root does under an open menu (the blur, the still focus border, the progress pill) reads it in
  `ShellLevelBlur` and its neighbours. Only tvOS tells the items whose focus is modal, for its focus engine; elsewhere an item asks
  (`Layers.modalFocus`) as the pointer gets to it. The covers beside a game's menu dim in `CoverDim`, those in view alone. Before, a menu over 64
  games drew every cover twice as it opened and as it closed (iPhone simulator, debug build: 115 to 135 ms each, now 42 to 53 and 25).
- **Game info draws no cover either.** The open overview lives in `HomeSight`; the covers in view (`CoverDescent`), the info block (`InfoLift`) and the
  artwork that may play read it there, and the root reads only the parts of `ScreenChrome` it needs. The page's sections come one in a frame after
  the landing (`OverviewPart`; iPhone Duo and the Mac: at once). In the same simulator the longest turn of the opening went from 102 ms to 32 to 38,
  of the landing from 125 to 20, of the closing from 98 to about 40.
- **A row's popover draws only itself** (`RowPopupHost`): the settings read whether one is open in views of their own. Longest turn in the same
  simulator: opening 257 ms before, now 25 to 31; closing 72 to 81, now 20 to 24.
- **The library comes in with one cover** (`RowSpots.enter()`): the focused one is built with the screen, the eight on each side one in a frame, the
  nearest first, each before its turn in the entrance (the row's `entranceScope` is anchored). iPhone Duo and the Mac build them at once.
- **The side menu stands in a view of its own**, and whether the shell covers the artwork is an object (`ShellArtCover`) that the players of
  artwork read: neither the root nor the library is drawn as it opens, closes or follows a finger.
- **The stream menu's entrance draws no tile** (`DockClock`): only the modifiers that move and fade the dock's parts read the time. With the time
  passed down, all eleven tiles were drawn at every frame of the entrance and the exit (iPhone simulator, debug build: about 17 ms a frame, now 7).
- **The upscaler rests behind the stream menu** (`VideoRenderer.setBlurred`): the menu blurs the picture, which hides what DELOS Pearl adds, while
  Pearl, the blur and the glass together were more than the GPU had. On an iPhone 15 Pro Max that was hot from a game the stream fell from 60 to
  19 to 43 pictures a second with the menu open, a drawing took 30 to 46 ms; now none is lost and a drawing takes 1 ms. Pages that change the
  picture show it sharp, with Pearl. To measure it without a PC: `-DelosScreen stream -ab_pacing new -DelosDemoCommands "w8 streammenu w20"`.
- **The stream menu waits unseen behind the stream** (`StreamMenuKeeper`): made five seconds after the picture stands, a part every 60 ms, then a page's
  card and rows once, and kept after it closes. It is a hidden view in a graph of its own (`OwnGraph(asleep:)`), which is not drawn, samples no glass
  and takes nothing from the stream screen: no body runs, and the main thread of the preview is idle. Not on Apple TV, iPhone Duo or in the light look,
  nor after a memory warning. A step of its focus draws two tiles (`DockCell`), an open page none (`DockDims`), and a page's card comes first, its rows
  one in a frame behind their fade (`PopoverPace`). The ring's glows breathe between still pictures (`DockRingGlow`): a blur of another radius at every
  step took more than half of the main thread all the time the menu was open.
- **The side menu and a context menu are made once while the library rests** (`LayersAhead`, iPhone and iPad), out of sight and in parts, and let go: what
  only a first opening loads made it three to seven times as long as the next one.
- **The search's index is made off the main thread** (`SettingsSearchIndex`): every row's texts folded once, the widest result measured,
  before its views and again after a change. A letter then only looks for bytes.
- **Only the results around the view exist** (`RowWindow`): those in view and three more on each side, up to six that just left, and three
  around the focused one, since a held arrow runs ahead of the scroll and the controller reaches only rows that are there. `WindowedColumn`
  puts each where it would stand among all of them.

`SettingsFocusCostTests` counts what is drawn (`BodyCount`, debug builds); in a simulator the demo command `bodies` logs it. In the Apple TV
simulator, two interface tests one after the other, the longest frame went from 585 ms to 166 as the search opened, from 160 to 104 as it
closed and from 93 to 60 in a held scroll. The device's own numbers are still to be measured.
After an A12 still measured 28 fps in a held scroll (1.7.2, 10702.3), the labels, the plate's edge and the header under the search took the main
thread's work in the simulator's held scroll from 50 % to 40 %, in the tabs from 42 % to 34 % and as the search closes from 53 % to 37 %.
With both kept, opening the search draws 4 views instead of some 100 to 190 and its longest turn of the main thread fell from about 145 ms to 28,
closing from about 105 to 32, the first opening from some 450 to 60 (iPhone simulator, debug build, a loaded Mac).

Every row does something on Apple. Rows Android has with no meaning here are removed, not hidden: auto orientation and
its resolution swap (the app is landscape only), the trackpad's
drag-and-drop haptics and threshold, Force QWERTY (HID usages do not depend on the layout), LFR and Ultra low latency
(MediaCodec options; VideoToolbox's `RealTime` is always on), and the on-screen virtual keys with their layout files
(not ported yet; the Send keys page's custom keys stay). The others have their Apple equivalent:
`seekbar_metered_bitrate_kbps` applies when `NWPathMonitor` calls the path expensive or constrained at launch
(`StreamPlan.bitrateKbps(_:at:metered:)`, a quarter of the bitrate unless chosen), `checkbox_prevent_packet_loss`
sends `LiSendEmptyPayload` every 20 ms from 1 s after the connection (`StreamSession.keepWiFiAwake()`),
`checkbox_enable_commit_text` sends what the system keyboard types as UTF-8 text, and off presses each character's key
on the US layout (`TypedKeys`, text only for a character without one), and a fractional `custom_refresh_rate` is its own
choice next to the whole rates (`StreamSettings.customFrameRateChosen`) that launches at the exact rate.

### One settings screen for every platform

`SettingsScreen` shows the settings of a PC, a PlayStation and an XBOX with the same tabs, sections and pages (`SettingsSections`, `ControlsPages`). Each side
shows the rows it has: `SettingScopes` says of every row on which side it is and whether its value is global or the side's own. A new row needs an entry there.
A console's side has no Covers, and only an XBOX has an Account. What a console's own rows show and do is in `ConsoleSettings` and `ConsoleRows`; the rows a PC
has too are made by `StreamSettingsForm` over the console's settings, and only what changed is written back. Debug info has its row in a Debug build only.

A section's heading (`SettingsHeading`, every settings list) is its icon and name in the middle between two fading rules; the section with the focus lights
up in the platform's color. A new section needs an icon in `SettingsSections.icon`: what it is about, never its tab's or one of its rows'.

With two or more platforms every row says whose value it holds (`SettingsScopes`): a badge behind its name (`ScopeBadge`, `BadgedName`; under the name where
there is no room) and a sentence in its help. The globe is one value for every platform, a platform's mark its own. An entry of Controls has the badges of the
rows behind it. One app's settings have none.

### Rows every platform shares

Camera cutout, Ignore benchmark limits, the statistics' size and corner, Several gamepads and the system keyboard have one value for a PC, a PlayStation
and an XBOX: the profile's. `PlayStationSettings`, which reads every console's settings, takes them from the profile and writes them there (`ConsoleStorage`).
Everything else of a console stays in its own suite, the gamepad's rumble strength too.

Each suite is carried over once, when it is opened (`ui_shared_settings` says that it was). A value of its own that differs from any profile's stays in the
suite and is read first, so an update changes nobody's stream; the first change of that row, on any side, is the one value from then on. The statistics' corner
counts as top left there, where a console's panel always was. The rumble strength, which was the playing profile's for every stream, is copied into the suite
when all profiles have the same; otherwise the console goes on with the playing profile's until the row is set for it. What the suite held before is kept
next to it, in `<suite>.before-shared`. A PS5's suite is opened at the start of DELOS, before a console can be paired: with a PS5 paired by then an empty suite stands for the defaults it was streamed with, and
without one a new console starts with the profile's values. A new profile is a copy, which is no change of a row.

### Subpages of Controls

Controls is a list of entries, each opening its own page (owner, 2026-12-31; prototype `build/ovladani-1` of DELOS for Android, variant A). `ControlsPages`
(`SettingsPages.swift`) is the one table: the sections, an app's rows and keys, the console's settings and the search follow it. A row the device does not
have is simply not met, and a page without rows is not listed.

| Page | Rows | Under Advanced |
|---|---|---|
| Gamepad | Stick dead zone, swap A/B and X/Y | Automatic detection, battery state |
| Rumble | Gamepad rumble, rumble feel, its strength, **Device rumble**, its strength, interface haptics | |
| Gyroscope | External gamepad gyroscope, **Device gyroscope**, gyro smoothing | Gyroscope on other gamepads |
| DELOS Geranos | The switch and, while it is on, **Only without a gamepad**, its rows and the preview | The game's dead zone; rumble feel and device strength once more |
| Mouse and trackpad | Touchscreen: mode, **screen trackpad speed**, custom touch sensitivity, **touch sensitivity**, multi-touch gestures, remember zoom and pan. Mouse and trackpad: remote desktop mouse, **trackpad speed**. Gamepad as mouse: the switch, the scrolling stick, the pad's touchpad | Sensitivity on the whole screen, recenter at the edge, local cursor, Back and Forward buttons, swap axes |
| Keyboard | On-screen keyboard, Physical keyboard, Send keys, Clipboard | Swipe and voice typing, hide the built-in keys, clipboard messages, hide the clipboard's content |
| Stream menu | Extra button, swipe up | |

A console's pages are Gamepad (dead zone, swapped buttons; PlayStation: the touchscreen as a touchpad), Rumble (gamepad rumble, feel, strength, Device rumble) and Gyroscope
(gyro aiming and its two axes, Device gyroscope, smoothing).

| Event | What happens |
|---|---|
| A or a tap on an entry | The page comes in from the right (`TabTurn` with a `depth`), the focus on its first row; the hint bar says Open |
| B on a page | Back to the entries, the focus on the page's entry; B there leaves the screen |
| L1 / R1, a tab, a swipe | The next tab; Controls opens at its entries again |
| Advanced | Its rows open under it in an `InsetGroup`, the focus stays on the switch |
| A search result | Its page at the row, Advanced open when the row is one of its rows; the result names the way ("Controls · Gyroscope · Advanced") |
| Back from a screen a row opened | Its page again |

An entry's second line says its one or two main values (`SettingsPageText.line`), and its help repeats them. In an app's settings it carries the CUSTOM badge with the number
of the app's own values behind it (`SettingRow.inside`). The title is the page's name under the tab's (`SettingsTitle`, `EyebrowTitle`); the tabs glide to the room it leaves.
iPhone Duo's title has one line and shows the page's name alone.

**Merged rows.** The rows in bold replace two each. A speed has one value for every direction, kept under the key of the horizontal one. `list_device_vibration`
(with the rumble, `RumbleConfiguration.device`) and `list_device_motion` are `off`, `fallback` (where the gamepad cannot) or `always` (`DeviceUse`). `ControlsMigration`
carries over what an older version stored, at every start, in every profile, app and console (`StoredSettings`, shared with `GeranosMigration`):

| Stored before | Becomes |
|---|---|
| A horizontal and a vertical speed | The horizontal one; a vertical one alone is dropped |
| `checkbox_vibrate_fallback` off / on | `off` / `fallback` |
| `checkbox_enable_device_rumble` on, whatever the fallback | `always` (the device vibrated without the fallback as well) |
| `checkbox_gamepad_motion_fallback` off / on | `off` / `fallback` |
| `checkbox_force_device_motion` on | `always` with the fallback on, else `off` (it did nothing alone) |
| An app's override of one switch of a pair | The app's own choice, from that switch and the profile's other one |

A choice that is already stored wins, and the old keys are deleted, so a second run changes nothing.

| Input | Rows |
|---|---|
| Up, down | Move between the rows; a held Up stops at the first row, a new press goes on to the top navigation |
| Left, right | Change the focused row's value and never leave the row: the previous or next choice (wrapping), a slider's step, faster while held (`sliderAcceleration` of Android) |
| A | The next choice, a slider's next step, a switch flips (Android's `activate`) |
| L1, R1 | The previous or next tab (the tabs are never focused, as on Android) |
| Tap | The first tap focuses the row, so the panel shows its help; a tap on the focused row changes it (`RowTouch.of`): a switch flips, a choice opens its options and a slider its popover (below); a row that opens something (a screen, a dialog, the system Settings) opens on the first tap. A switch and the arrows of a choice take their own taps (the row is focused too, the value changes at once). An unavailable row plays the error cue. A tab is tapped to select it |

**Appearance** (`AppearanceForm`, the native rows of Android's `nativeSettings`): the Appearance tab has Theme (Auto,
Light, Dark; [The theme and the system's mode](#the-theme-and-the-systems-mode)), Color palette (all eight; the value shows a dot of the palette's main hue, `hsl(accent, 90, 60)`, and the panel
the main, secondary and accent colors as 120 × 72 swatches), Clock (System, 12-hour, 24-hour), DELOS background (all
eleven; in the light look its help says that it stands still), Interface scale (Automatic, or 80 to 120 % in steps of 5;
the arrows hold at both ends) and Animations (Full, Reduced); Interface sounds sits in the Audio tab under Interface and Interface haptics on the Rumble page of Controls (Interface haptics, and its side
menu switch, only where something can vibrate: the device's own motor or a connected controller with rumble motors,
`DeviceHardware.interfaceHaptics`; an Apple TV with only the Siri Remote has neither). The Stream menu
page of Controls (`StreamSettingsForm.streamMenuRows`, kept in the profile's `StreamSettings`) has Extra stream menu button
("Not set" or the recorded buttons such as "L3 + R3", beside Select + Start, which always open the menu; its list clears them or records new
ones, and a step records)
and Swipe up to open the menu (on by default). Both are the profile's on every stream: a console stream plays with its
PlayStation settings but takes these two from the profile (`StreamScreen.streamSettings(profile:console:)`, as Android's
`StreamMenu` reads them from the profile). An appearance change goes
into `DelosRoot`'s appearance through a binding, so the colors, the backdrop behind Settings, the clock, the interface
scale, the sounds and the haptics change at once, and `SettingsScreen` stores it for the profile. The help is
`NativeSettingsHelp.details` (a value with its own line shows that line alone, else the row's description); the
background row shows only the chosen background's line, because Android's description names its Android version, and the
clock's System has no line of its own, because Android's names Android's setting. Reduced animations set the
`reducedMotion` environment value (`LocalReducedMotion`; also on with the system's Reduce Motion), which the focus
springs, the tabs, the switches and the screen transition (a plain fade) follow.

Not in the Appearance tab: Material You (no counterpart). Match the app's colors, App background, its blur (0 to 40 px)
and opacity (0 to 100 %) are there; blur and opacity are unavailable without the background (`SettingRow.enabled`:
dimmed, unchanged, the panel says so).

**Covers** (`CoversForm`): the SteamGridDB API key (a dialog with a hidden field; the user's own key, kept in the
Keychain, service `io.github.meitoncz.delos.sgdb`, for every profile; empty turns SteamGridDB off), Download
automatically, Download missing artwork and Download all artwork again for the library open below Settings. Android's
Choose artwork row waits for the Artwork screen.

**About → MISC → Language** (`AppLanguageSetting`) on iPhone and iPad shows the resource bundle's preferred
localization, named by Foundation in the current locale (including region/script distinctions such as pt-BR and
zh-Hans). It reads the app's effective language, not the region's language or a profile setting. A or a tap opens the
app's system Settings page through SwiftUI `openURL` and `UIApplication.openSettingsURLString`; left/right does not
change the language. iOS owns the language choice and its application to system-provided UI. No in-app language
override or new preference is stored.

The About tab currently contains only this action. `SettingsTab.availableCases` omits it on platforms without this
per-app route, including tvOS; the tab and L1/R1 wrapping use the same available list. Apple TV's language remains in
[General → Apple TV Languages](https://support.apple.com/guide/tv/change-language-or-region-atvbc08190a2/tvos), where it
controls all supported apps. `LanguageSettingsTests` checks the Android label/section/icon, the effective language
value and system-settings action, region-specific names and omission on unsupported platforms. Opening Settings and
changing the app's language on physical devices are not verified.

`SettingsSession` remembers the selected tab for this process only; it is neither a profile preference nor restored
after relaunch. A debug launch tab overrides that session choice. `SettingsRows` draws one `SettingsFocusPlate` behind the list's
rows (iPhone Duo's focused row opens and has a plate of its own, see [iPhone Duo](#iphone-duo)), resolving row anchors in the scrolling content's coordinate space so scrolling carries the plate with the row.
`SettingsPlateGeometry` grows the target around its center by 1.02; focus changes glide over 520 ms with Android's
Glide curve, while reduced motion snaps. Rows using the shared plate do not draw independent plates. A press of the
focused row squeezes the plate with it (`RowGlideMotion.pressedScale` of Android): the row's anchor is taken at rest
(`SettingsRowTarget` undoes the item's `pressLook`, otherwise the squeezed row would move the target and the plate would
glide after it, 520 ms behind the 120 ms squeeze), and the plate scales itself from 1.02 to the row's 0.96 on the
press's own spring (`SettingsPlateGeometry.pressScale(pressed:)`), so plate, ring and row press as one on touch, pointer,
keys and controllers alike.

Overflowing single-line texts use `MarqueeLabel` (any one-line view: `MarqueeContent`) wherever Android uses
`MarqueeText`: rows and values scroll while focused, the context menu's title and facts, the stream dock's and
popover's titles and the streaming-time block standing above the badges that does not fit even in its short form
scroll always. A 700 ms initial pause, 56 stage pixels per second, a 56 px repeat gap and 900 ms between laps
(`SettingsReadingMotion`, from Android's `MarqueeText`); the right end of an overflowing text fades over 36 px, the
left over 28 px only while the text is moved away from its start. A text that stops scrolling or changes stands at
its start again. Fitting, unfocused and reduced-motion labels have no active marquee clock. `AutoScrollingHelp`
restarts on the selected help's identity or viewport size, waits 3 s, travels at 20 stage pixels per second (1–120 s
per leg), pauses 2.5 s
at the bottom and returns. Where it stands is no view state: no frame of the travel draws the help. Reduced motion leaves help still and touch-scrollable. The reading task is cancelled
when selection, size, motion preference or view lifetime changes. `PolishMotionTests` covers the motion arithmetic,
plate target, session memory, and localized announcement text/priority.


About also has Based on (an info row, `SettingValue.info`) and Replay the welcome (the welcome film and the tutorial again above Settings;
Done returns to Settings); Covers' Choose artwork row only says where the game menu's Artwork screen is.

## Profiles and the first run

`ProfileStore` (DelosData) keeps the profiles of DELOS for Android (`shell/data/Profiles.kt`): an id (a lower-case
UUID), a name (trimmed, at most 20 characters, never blank) and the index of the avatar. The list and the current id are
one Codable value in `UserDefaults`; reading is lenient, so an unreadable profile is skipped and the others are kept. A
new profile starts with a copy of the current one's appearance, stream settings and startup (its default PC) and
becomes the current one. Deleting a profile (`delete`) removes it at once, and the first remaining profile takes over;
its settings are kept for 10 s, so `undoDelete` brings it back at its place (the current one again, unless another was
chosen since); then, or at the next start when DELOS ended meanwhile, they are removed. Each profile's settings are
stored under its id (`AppearanceStore`, `StreamSettingsStore`, `StartupStore`), and `DelosRoot` applies the current
profile's appearance.

Without a profile DELOS is on its first run: `DelosRoot` starts on the boot screen, "Get started" opens the
create-profile page, and creating the profile goes on to the tutorial, then to pairing above the start screen. The start screen greets the
current profile and shows its chip at the top; the chip opens the profiles menu (the profiles, the current one
checked, and New profile; switching says "Playing as …"). The profile screen has Change avatar, Rename (the profile
name dialog), Switch profile (the profiles menu), Add profile and Delete profile (at once; the toast's Undo brings it
back, Y or a tap).

The sixteen avatars (`Avatar.all` in DelosUI) are DELOS for Android's, in its order, because a profile stores the index.
Their 384 px WebP illustrations are decoded by ImageIO off the main thread and kept in memory; `avatars.json` gives each
its badge gradient. A missing image keeps the avatar's font icon.

Not ported yet: the welcome toast, Skip to home (it needs paired PCs), the name dialog of the create-profile page (the
name is typed into its field) and the sideways scrolling avatar rows of a stage 1500 to 1800 px wide.

### The tutorial

`TutorialScreen` is Android's `TutorialScreen.kt` and `TutorialParts.kt` (issue #35): after the first profile, and from About's
Replay the welcome (then with the welcome film first), "How do you play?" picks Controller or Touch (Apple TV: Controller only), then
each chapter's card and its lessons, one per page, each showing a real element on a lit stage and waiting for the real input, and the
end. `Tutorial.pages` (TutorialModel) chooses the lessons. Someone with profiles who never saw it gets it at the next plain start
(`TutorialStore`, kept per device); a start that opens a stream link skips it for that session. Y skips a lesson ("How do you play?":
the whole tutorial); B goes one page back. "How do you play?" stays inside its content area (Android's `TutorialInputFit`, owner rule
2026-12-13, DELOS for Android `docs/DESIGN_SYSTEM.md`, "Content area"): centred 48 stage pixels clear of the top edge and of the hint bar;
on a short stage (an iPhone on its side) only the cards and their icons shrink, by one factor, while text and gaps keep their size, and
the whole block scales only when a card's title would come within 24 pixels of its icon (`TutorialInputFit`, text measured with Core
Text). A compact stage keeps its stacked cards.

The commands come through the navigator's capture; Guide (Home) and the stream menu's own buttons, which the shell's commands do not
carry, come from `TutorialButtons` (DelosInput), which reads the gamepads as `MenuButtonCapture` does and asks the system to leave
Home to the app. The Back lesson, the Options lesson and Touch's Hold lesson open the shell's real context menu layer; the stream
lessons show the stream menu's real tiles (`DockTile`). 

iPhone Duo has three lessons of its own before the others (`LessonId.open`, `book`, `clamshell`): open it, bend it like a book, stand it on a table.
`TutorialFlow.meet` notes the display in use until the lessons begin; where the inner one is open already the first is left out, and the set does not
change after that. Their kicker counts them alone. A lesson is done by the pose of the layout (`Duo.holds`), never by an angle: a pose taken on the page
once the page has come to rest in it, one the device has already after 2.6 s, and on a page the player came back to only once it is taken anew
(`TutorialFlow.pose`). `PoseLessonPlace` puts the words and the lit stage on the two halves of the display, one over the other where there is one half;
it is one arrangement of the same views, so the drawing goes on while the page changes with the device.

The drawing is `DuoPoseMark`, which the welcome film has too: one rounded outline of eight points for every pose, so one turns into the next, with a few
shapes on its faces. `DuoPoseMarkLoop` plays the movement in the render server from sampled paths (`DuoMarkSamples`); every path of a movement has the
same curves, and where the front leaf stands on its edge the two drawings around that moment follow each other without a frame between. A
`DuoMarkClock` in the lesson's state keeps the time, and when the lesson is done the movement goes on to the pose with the speed it had.

Differences from Android, each from a limit of the platform:

| Android | Apple | Why |
|---|---|---|
| The stream menu buttons (Select + Start), or a tap of Back where the device has one | Select + Start (`tutorial_stream_chord_body`), which every player has | Apple's controllers report no Back button; Guide is the PC's on every device |
| Touch: swipe up or the phone's Back gesture | Swipe up from the bottom edge (`tutorial_stream_touch_apple_body`) | iOS has no Back gesture |
| PlayStation buttons lesson (Select and Back stand in for the touchpad, Create and PS) | Left out | A PlayStation stream here sends Select as Create and has no tap-and-hold stand-ins |
| A TV remote's colour keys | The Siri Remote skips the lessons for buttons it lacks (side menu, R1) | The Siri Remote has no colour keys or channel keys |

## Artwork

`ArtworkStore` (DelosData) is Android's `ArtworkStore` and `BoxArtCache`: `SteamGridDB` (API v2, still images only,
never NSFW or humor; the name as one path segment) matches each app by name and downloads the best-rated cover, wide
cover, hero and logo. Images live in `DiskCache` (Caches/artwork, 2 GB, at most 2 GB per file as Android's
`MAX_FILE_BYTES`, least recently used dropped first; file names are SHA-256 of the key). Every SteamGridDB file goes to a
temporary file as it arrives (`FileDownload`: the announced length, then the bytes written, are checked against the limit)
and is moved into the cache, so a large animated background is never held in memory; stored images are mapped from their
files. The match and each kind's chosen image URL are small JSON files
under Application Support/artwork, so an image the cache dropped is downloaded again without a new search. The PC's
box art is cached the same way. With the key set and Download automatically on, the library downloads the artwork of
games never looked up when it loads; a cover waits for the lookup (up to 20 s) before falling back to the box art.

### Choosing artwork by hand

The game menu's Artwork opens `ArtworkScreen` (Android's `ArtworkScreen.kt`): a tab per kind (cover, wide cover,
background, logo; L1 and R1; an anchored `TabRow` placed by `ArtworkLayout.placeTabs`: flush with the content's right edge
where it fits, else scrolling between the game chip's least width and that edge with L1 and R1 standing outside the scroll, as
the settings header's row) over a toolbar with the matched SteamGridDB game and "Search for another name" (X), the grid
of every still image SteamGridDB has for the matched game, best rated first (`ArtworkStore.choices`), behind the first
choice (the PC's box art, or the game's name for a logo), and a strip about the focused image (style, size, file type,
score, author, date: what the reply contained). A or a tap downloads and uses the image (`apply`); the image in use has the
accent border and the "In use" badge. A kind chosen by hand is recorded in the match (`picked`) and every later refresh
leaves it alone; matching the game by hand (`setGame`: the search menu lists at most eight games) is recorded too (`manual`),
so the name is not searched again, and its images start over. A thumbnail is downloaded when its tile scrolls into view and
kept in the same cache; a thumbnail that is SteamGridDB's takedown placeholder (shrunk to 48 × 48, at least 90 % of it
opaque black: `TakedownPlaceholder`, Android's `Thumbnails.looksRemoved`) takes its choice out of the grid, unless it is
the image in use. The filter sheet (type, style, size, sort) narrows and sorts the choices; animated choices play in
their tiles ([Animated artwork](#animated-artwork)). The first lookup and each list of choices are tried again after
500, 1200 and 2500 ms while they fail for a passing reason (429, 5xx, a network failure: `SteamGridDBRetry`, Android's
`SgdbRetry`); the loader stays up meanwhile, and "not reachable" shows only once the fourth attempt has failed. Not
ported: the companion screen.

### Animated artwork

An image ImageIO reads as more than one frame (animated WebP, GIF, APNG) on a canvas of at most 100 million pixels plays
(`AnimatedImageInfo`, DelosData); the stored file is the downloaded one, so the still readers decode its first frame and
`ArtworkStore.animation(hostID:appID:kind:)` maps the same file for playing. `AnimatedArtLayer` (DelosUI) draws the
animation over the still view, cropped or fitted the same way and fading in once its first frame is decoded; the still is
hidden once it has faded in (a transparent animation never shows the first frame through it) and back as soon as it stops.
`AnimatedFrameDecoder` decodes one frame at a time off the main actor, no larger than `AnimatedPlayback.decodeSize` gives
for the view's pixels (an Artwork tile at most 520 px across, a game background frame at most 1050), in play order, and
`AnimationPlayer` holds the shown frame and at most two decoded after it (`AnimationPlayer.lookahead`; Android's platform
player keeps one, but its decoder thread hands frames over without waiting for a busy main thread). `FrameClock` times
the frames: each lasts the delay its file gives (ImageIO's unclamped delay; a GIF delay of 10 ms or less is 100 ms, any
other is kept, 0 included), measured from when it was due, at most one frame changes per display frame
(`TimelineView(.animation)`), and a frame that came late keeps its whole time. A layer exists only while it plays, so a
paused one costs no memory and starts from its first frame again; it restarts too when the app comes back to the
foreground.

What plays (`AnimatedPlayback.shouldPlay`): in the library, the covers on screen (`onScrollVisibilityChange`) and the
focused game's logo, while no dialog, filter sheet, side menu or portal covers the screen (a context menu does not:
the covers beside it keep playing) and motion is not reduced (the profile's Animations or the system's Reduce Motion); on
the Artwork screen, the animated choices on screen while no sheet or layer is open, each fetching its thumbnail, else the
full file of a WebP, PNG or GIF, once (`ArtworkStore.animation(of:)`, the download's progress in
`animationProgress`). The game background (`HeroArt`) starts after the game has stayed focused for 500 ms, renders every
frame like the still one (`HeroFrameRender`: `HeroRender.frame` over the still first frame's extension), and loops through
`LoopedAnimation`: a pass of 1.5 s or more plays once and the next pass, decoded 500 ms before, fades in over its last
700 ms (a third of the loop at most, `HeroLoopTimeline`); a shorter one repeats by itself. When it stops while the game
background stays (a portal opens, motion is reduced) it holds its frame for 1 s before the still returns. The render of
a frame (`Bitmap`) is CoreGraphics' and Accelerate's work only, about 3 ms in a debug build on an M6 Mac besides the
frame's decoding: a loop over the pixels in Swift costs about 100 ms a frame unoptimized, which played the background at
4 frames a second on the iPad.

The game overview plays by the library's rule too, with the library's own animations released while it is open (the
covers are hidden then): the header's cover and the logo once the cover's flight has landed (nothing decodes during the
motion), the similar games' covers on screen, none under the full-screen viewer. Its game background is the root's (the
dashboard's, with the profile's blur, playing when animated) under a deeper blur rendered once that fades in as the page
scrolls. The deep render adds 24 px to the configured blur, unchanged; its source never follows carousel focus.
The text's dim gradient uses 70 % of its former opacity. Media images load where displayed rather than being prefetched
for the page background; the full-screen viewer retains its own blurred still.
The flying cover takes the frame the card's or the header's animation shows as it starts (`AnimatedFrames`, the
last frame per artwork key), so it neither restarts nor falls back to the first frame. Playing layers retain that key;
the cached frame is released only after the last layer stops, not when another view of the same artwork goes away.

The overview's motion (`OverviewMotion`) is a family of springs, interruptible from their position and velocity: the
cover flies out with response 0.42 s and damping 0.72 (it passes the header slot by about 3.8 % and settles once) and
back with 0.36 s and 0.80. `OverviewMotion.flightFrame` turns the overshoot past either end into growth around that
end's centre only, so neither the slot's nor the card's edge shows; the corner radius, the shadow and the crossfades
use the clamped progress. The page, the header's parts (`Rise`, 36 ms apart from 195 ms, the cue from 375 ms), the
dashboard's info row and the other covers (34 ms apart) land with `OverviewMotion.settle` (0.45 s, 0.78); the dashboard's
parts come back together with the closing flight's spring, and the header's parts leave with a 180 ms ease-in. An
opacity a spring drives is clamped to 0…1, so it never overshoots. The title crossfade takes the first 40 % and the
last 50 % of the flight (585 ms opening, 480 ms closing), the hero fades in over 675 ms and out over 480 ms. Each
rating ring runs its own linear clock over 1.3 s, 90 ms apart, read in the drawing only (the arc is an animatable
`Shape`, the scale a `GeometryEffect`, the number an animatable text); `OverviewMotion.ratingFill(ms:)` is the step
response of a 0.7 s, 0.6 spring up to its peak (about 438 ms), then the peak's overshoot decays without a second
bounce, softly capped by 1 + 0.06·tanh(over / 0.06) (about 5.5 %); the number never shows more than 100 and the ring
grows from 92 % with the fill. The tags pop from 90 % (0.4 s, 0.7) 36 ms apart after their row starts, the age rating
180 ms after the first ring. Reduced motion has no springs: 280 ms fades, the header's parts from their stagger start.
During the flight nothing is laid out below the fold: the sections are composed once it lands
(`OverviewSession.belowFold`), the flying cover's shadow keeps one radius (an animated radius re-blurs it every frame),
and the pictures are in memory before it starts. Debug builds log the frame times of each opening and closing under
the os_log category `OverviewMotion` (`OverviewFrameLog`: frames, mean, 95th percentile, longest, frames over 1.5 times
the display's frame). The storyline opens by its height (`StoryReveal`), its clipped bottom fading over 90 px while
text continues below it. Browsing screenshots or videos does not replace the hero or force a deeper page backdrop.

`AnimatedArtBenchmark` (DelosUITests, `DELOS_ART_BENCH=1` or `DELOS_ART_BENCH=<file>:<file>`) plays animated files through
these players in real time at 120 Hz for 2 s, with the main thread idle and busy, and prints the frames presented
against the file's timing and what a frame costs to decode and render. On a device, debug builds log each playing
animation once a second under the os_log category `ArtFPS` (subsystem `io.github.meitoncz.delos`, `ArtFPS` in DelosUI):
the frames shown a second against the file's rate, the display frames that waited for a decode, and the time from asking
for a frame to having it on the main actor.

### Small pictures

A picture drawn at less than half its size skips most of its pixels and looks jagged: SwiftUI's `Image` reads the four nearest ones, `.medium` draws the same
and `.high` helps only in part (measured on Apple TV, iPhone and iPad, 2026-12-28). Every picture that may be drawn so small is therefore a `SmallPicture`, not
an `Image(...).resizable()`: covers, avatars, artwork tiles, media thumbnails, logos and the previews in Settings. It draws the picture halved as often as it stays
as large as it is drawn (`SmallPictures.target`, Android's `data/SmallPictures.kt`), made once off the main thread and kept as long as the picture (at most
three sizes); from half its size on it draws the picture itself. Give it the `box` where the place is known, at its largest (a cover's focused size): a halved picture
made before is then there from the first frame. On a 4K Apple TV the box counts the TV's own pixels, for pictures are drawn in all of them though the interface is
laid out at 1x. `SmallPicturesTests` holds the numbers and a fine pattern that must become even grey.

A cover under 140 stage pixels has no title (`CoverTitle.shown`): the placeholder leaves it out, a built-in entry takes its `cover-untitled.jpg`. The name
stands beside such a cover or is read by VoiceOver.

### Bundled artwork

DELOS's own entries (`BundledArtwork.kind(_:)`: Remote Input and Remote Monitor by UUID, Desktop, Steam Big Picture and the others
by name) show the fixed images in `Sources/DelosUI/Artwork/<entry>/{cover,cover-untitled,wide,hero}.jpg` (Android's, see
[THIRD_PARTY.md](THIRD_PARTY.md#bundled-artwork)) instead of SteamGridDB's or the PC's: `HomeArt.image(hostID:app:kind:)` decodes
them like any other image and the library's cover, game background and header colors use them. Their logo is the rendered name.
`downloadArtwork` leaves them out, they have no metadata and no Artwork entry in their menu. A stale navigation entry that
still reaches the Artwork screen with one of them shows Android's `BuiltInArtworkScreen`: the name, the bundled wide cover,
"Built-in artwork" and Back (A and B both go back). The grid's no-game message of an app whose artwork does not come from
SteamGridDB is "Choose what <app> looks like" (`ArtworkNoGame`), as on Android.

### Hiding games

Hide app / Show app in the game menu keep the app ids per profile and per PC (`HiddenGames`, UserDefaults,
Android's `ui_hidden_<pc>`); a hidden app leaves the library. The side menu has "Show hidden apps" with the count while an
app of the open, loaded library is hidden or the switch is on, never on the start screen (no library); the switch is not kept. A shown hidden app has an eye-slash pill in
the cover's corner and "Hidden" in its menu header. A library whose games are all hidden shows the empty message.

## Game metadata

`MetadataStore` is an actor in DelosData; `GameMetadataModel` (DelosUI) is the library's view of it (below). `lookup(title:force:builtIn:)`
returns a `GameMetadataState`; `state(for:)` reads its cached state without fetching. `search`, `select` and `reset`
support later manual matching. Lookup by normalized literal host title coalesces concurrent work; manual operations
queue behind it. Cancellation cancels a shared lookup. At most two title resolutions run concurrently. Known built-in
titles are skipped; the future UI must pass `builtIn: true` for renamed built-in applications identified by their UUID.

Models and matching port Android's `GameMetadata.kt` and `MetadataPolicy.kt`: accent/article/edition normalization,
Roman numerals, then literal title, parenthesized year, Steam ID, PC, newest year and a clearly dominant rating count.
Ambiguity remains unmatched. A unique PC/Steam subtitle extension is the final fallback, not general fuzzy matching.
Records are fresh for seven days, successful unmatched results for six hours, provider failures back off independently
for thirty minutes. A failed provider preserves evidence only for the same IGDB identity. Selecting another game
persists the new manual identity before fetching its evidence and never reuses the old game's HDR or completion time.
An IGDB error is `updateFailed`, PCGW/HLTB failures are `partial`; Steam-only failures retain Android's silent genre
fallback. There are no immediate HTTP retries: metadata follows the Android store's persisted provider backoff, not
SteamGridDB's unrelated short retry loop. Force refresh bypasses the metadata retry window.

Schema-6 JSON records use the existing atomic `DiskCache` API under Application Support/game-metadata (32 MB total,
1 MB per record), with hashed title keys and no raw host titles in filenames. Missing optional fields are defaulted;
malformed identities or other schema versions are ignored. As with other file caches, tvOS may purge them.
`HTTPMetadataProviders` uses the configured metadata Worker for IGDB, PCGamingWiki and Steam tags; HLTB is direct.
Every request is paced (IGDB 260 ms, PCGW 1050 ms, Steam 650 ms, HLTB 500 ms), using monotonic reservations that remain
spaced under actor reentrancy. An empty or invalid `DelosMetadataURL` prevents *all* provider requests, including HLTB.
Provider credentials remain on the Worker; existing artwork Keychain storage is unchanged. Errors contain no
configured URLs, query strings or response bodies.

### In the library

`GameMetadataModel` (`@MainActor @Observable`, DelosUI) holds a state per literal title key. `ensure(_:)` reads the
stored state, then asks the store to look the game up once per session (a refresh is due by the store's own policy);
the focused game is asked for, covers that were never focused never cost a request. DELOS's own entries (Desktop,
Remote Input and Remote Monitor by name or UUID, Steam Big Picture) have no metadata. `MetadataStore.available` is
false without a configured Worker: then nothing is looked up and the model offers nothing, so the info row, the game
menu and Settings look exactly as they did before metadata existed.

The info row is `InfoRow(facts:tags:)` as Android's `InfoBar`: the streaming-time block, then the badges, scrolling
back and forth in the room the block leaves (with an edge fade; still with reduced motion) when they do not fit. The
facts come first: the running chip, the HDR chip (`GameMetadata.hdrBadge`: gradient HDR, SDR, or "HDR/SDR unverified"
only after a lookup that finished without a PCGamingWiki failure), `HLTB <time>` (`CompletionLength`: minutes below an
hour, half hours to 100 hours, whole hours beyond; the plural is chosen by the hours rounded up). After a divider come
one pill of up to two genres and one of up to two themes (`GameTags`, port of `GameTags.kt` and `SteamTags.kt`: Steam's
user tags first, IGDB's ranking fills and decides alone for a game without Steam tags). The genre pill is tinted with
the game's main color and the theme pill with its second one, fainter, when "Match the app's colors" is on; otherwise
with the palette's accent colors. A game without data shows no placeholder chips.

The game menu's Metadata entry (only when a Worker is configured) opens Android's three entries in a menu of its own:
Search IGDB / change match (a list of six matches per page with Previous and More, a dialog for another name),
Refresh and Reset. Each reports in a toast; a refresh that finds no IGDB match says so instead of reporting success.
Settings → About gets Android's Game data section (IGDB, PCGamingWiki, Steam, HowLongToBeat: each opens its website,
as Android's rows do); the tab shows on tvOS and the Mac too once a Worker is configured. Android has no provider
switches and no refresh row in Settings, so none exist here.

PCGW reads only the Video template, preserves nested wiki syntax while locating its fields, and does not equate
modded/retrofit, console-only or broken HDR with native PC HDR. HLTB discovers the current website search path,
initializes its authorization, limits search to two pages and detail checks to five, verifies Steam aliases where
available, and reports only `comp_all` seconds with a positive sample count. A missing value is not a fabricated
Main Story time. Parsing, pacing, matching, provider backoff and persistence have offline fixture tests; live provider
access and physical-device integration are not verified.

### The overview's screenshots and videos

The overview's Screenshots and videos carousel lists the videos first, then the screenshots. Steam's media come first
(`GameDetails.steam`, the Worker's `steam` from the store's appdetails): Steam's movies that AVPlayer can play (an HLS
master playlist, else an MP4; DASH and WebM only are skipped), in the Worker's order (highlights first), then Steam's
screenshots. Only Steam's movies are videos: a game without one shows no video, only its screenshots (no YouTube
anywhere, as on Android). IGDB's screenshots show only when Steam has no screenshot. Steam's URLs are taken
only from its own servers (`SteamMedia`: `*.steamstatic.com`, `*.steampowered.com`, always over HTTPS). A screenshot
shows its 600 × 338 thumbnail in the carousel and its 1920 × 1080 picture in the viewer. Steam's own movie poster is
293 × 165, too small to fill a thumbnail without stretching: a movie shows its poster only when the file states at least
600 px, else Steam's first screenshot (its two sizes), else no picture. `OverviewViewer` opens on a
snapshot of that list (`OverviewSession.viewerMedia`), so its indices never shift while it is open. Screenshots and
videos fill the whole stage (a screenshot fitted by its aspect, the player letterboxing the video); the thumbnail zooms
from the item's carousel rectangle. The viewer covers the whole screen: the top bar fades out while it is open.
Steam trailers try their own HLS still before a poster, seeded synchronously from the carousel's decoded-image key.
The viewer also seeds screenshots from decoded memory, preserving the incoming neighbor through a swipe handoff.
Failed still extraction is remembered by movie ID until restart; renewed stream URLs do not repeat a failed download.
The two backdrop renders read the same scroll value, written with the page's scroll geometry.

Videos play in the app, never in a browser or the Steam app. Once the viewer has settled on a video (the
opening zoom done, no browse running, not closing), its player is made exactly on the video rectangle; it goes when the
viewer browses away or starts closing, and the video pauses when the app goes to the background.

A Steam movie plays in AVPlayer (`OverviewNativePlayer`, `OverviewNativePlayback`): an `AVPlayerLayer` view in the
viewer's view tree (letterboxed on black, no input of its own), autoplaying with sound at the app's volume in the
`playback` audio category (as a video, also with the silent switch on). The playback reports to `OverviewVideo` (states
1 playing, 3 buffering, 2 paused, 0 ended) every 250 ms and on each change of the player's or the item's status: the time, the length, the
share loaded from the item's loaded ranges, mute and volume; DELOS's commands call the player directly (play, pause, an
exact seek, mute, volume; at the end, play starts over). Until the layer shows its first frame (`isReadyForDisplay`) the
viewer shows the movie's picture blurred 16 px, which then fades out over 280 ms. An item that fails or is not ready
within 15 s is the video's error. When the viewer leaves the movie the player pauses, drops its item and its observers.
This works on every Apple platform, Apple TV included.
Browse snapshots share the asynchronous `OverviewVideo.snapshot` path. AVPlayer's video output keeps its native pixel
format; a single buffer is copied when browsing, and Core Image renders it outside the main actor.

The trailer's quality is `TrailerQuality`'s, on every platform (owner, 2026-12-04; Android `TrailerQuality.kt`,
`docs/gui/GAME_INFO.md` §9.4 item 5 there): the trailer always starts at the best variant of Steam's HLS master
playlist, whatever the screen's size: the variants are ordered by pixels, then by bandwidth (Steam lists 1920 × 1080 at
5.8 Mbit/s, 1280 × 720, 854 × 480 and 640 × 360). It never picks a variant by the screen's size and never ramps up from
a bandwidth estimate. Only a stall steps down, exactly one variant, at the position the trailer is at: running dry while
playing (AVPlayer waiting `toMinimizeStalls`, not after a seek or a step), or the part loaded ahead falling below 5 s
after it once held that much, unless the rest of the trailer is loaded. A further stall steps one more; the lowest
variant stays, and it never steps back up. The diagnostic log notes each step (tag `OverviewNativePlayer`). A
progressive MP4 has nothing to step down to. The master playlist is read first (`TrailerVariants`, 15 s, HTTPS only);
its ladder is `HLSVariants` (Android desktop `HlsVariants.kt`: bandwidth, resolution and the variant's sound rendition,
the default one, else the autoselected one, else the first; URIs resolved against the master's).

A gap of the platform: AVPlayer cannot be pinned to one variant of a master playlist (`preferredPeakBitRate` and
`preferredMaximumResolution` are only ceilings under which it still switches by its own estimate). So the player never
gets Steam's master playlist: each quality is a master playlist of its own listing only that variant and its sound
(`HLSVariants.Choice.master`, absolute HTTPS URIs), given to an `AVURLAsset` under the `delos-trailer` scheme and
answered by `TrailerMasterLoader` (an `AVAssetResourceLoaderDelegate` that serves only that one request); the media
playlists and segments load from Steam directly. A step replaces the player's item with the next quality's, seeks it
to the position exactly and resumes; the last frame of the old variant covers the picture until the new one shows its
own.

The overlay is the dock (`OverviewDock`, `GameOverviewDock.swift`): one glass panel 64 px from the sides, radius 46, over
the bottom of the stage. Its glass is the system's `.ultraThinMaterial` (a real backdrop blur of whatever is under it,
the player's view and the video included) with a 0.20 tint of `#0A1020`, a top highlight and a hairline. A video
that plays gets the timeline (elapsed, the track with the buffered share and the played
share, the remaining time) over one row: the game, the count and the title on the left ("3 / 11 · Launch Trailer"),
the transport (previous 76, back `seekStep` 92, play 124, forward `seekStep` 92, next 76 px) and the sound (mute, a volume slider
backed by the player's volume) on the right. Left and right take equal widths, so the transport is centred on the
screen. A screenshot (or a video that cannot play) gets previous, a page indicator (one dot per item, videos as rings,
the current one a gold bar; a tap on a dot opens it) and next. Close is a glass button top right.

Moving between a video and a screenshot morphs the dock as Android's does (`OverviewDock.kt:239-389`), on the viewer's
one spring (`OverviewViewerMotion`: Android's `ViewerSpring`, response 0.6 s, damping 0.8): the glass takes the other
variant's size (248 px tall on a video, 150 px and 128 px narrower on a screenshot), the count and title, previous and
next glide to their new places, the page dots fade in or out between the two heights of the lower row, and the timeline,
the transport and the sound fade in place, 49 px lower and squashed to 0.6 of their height from their top edge while
hidden. The count and title switch at once. With reduced motion the parts take their places at once and only fade
(Compose's `tween(200)`, FastOutSlowIn). A focused stop that the screenshot lacks hands the focus to the nearer end of
the transport: the timeline and back to previous, play, forward and the sound to next (Android `dockSurviving`).

Every glyph is drawn by `InkSymbol` from its outline (Core Text), placed so the middle of its ink bounds is the middle
of its button; the play triangle uses its area centroid instead, which puts it a little right of its box, as the eye
expects. `GameOverviewTests.dockGlyphsAreCentred` renders each glyph and checks that within 1 px.

The overlay hides after 3 s without input while a video plays or a screenshot shows (`OverviewViewerControls`); it
stays while the video is paused, ended or loading and while a slider is dragged; any input brings it back, and the hint
bar and the pointer hide with it. It rises 18 px in 420 ms and fades out in 240 ms; close drops in 92 ms later. Each
press of a seek shows variant B's arc flash on its side with the running total of `OverviewViewerControls.seekStep` for 900 ms. With reduced
motion the parts and the flash only fade.

| Input | Screenshot, or a video that cannot play | A video that plays |
|---|---|---|
| D-pad | walks previous and next (Up: close) | the timeline first: Left / Right seek `seekStep`; Down: play, then Left / Right along the transport and the sound; Up: close |
| L1 / R1 (`[` `]`) | previous / next item | previous / next item |
| A (Return, Space) | presses the focused button | on the timeline play / pause; else presses the focused button |
| Y (F, M) | nothing | mute / sound on |
| B (Esc) | close | close |

On the volume slider Left and Right change the volume by 10. A press while the overlay is hidden shows it with the focus
back on its first stop, and acts; Down from close goes to that stop too. One gold ring serves close and the dock for the
controller and the keyboard (Android `DockRing`): it sits on the focused stop at once, without gliding, also while the
dock morphs (Android `OverviewViewer.kt:208-215`, the owner's decision of 2026-11-21); on the timeline it hugs the bar's
24 px middle and on the volume the slider's 36 px middle.

Touch: a tap shows or hides the overlay, a double tap in the left or right third seeks `seekStep`, a sideways swipe browses,
a swipe down closes, the sliders drag; the tap layer takes them. Pointer: moving shows the overlay, a click on the
picture shows or hides it as a tap does (Play is the dock's button), hovering the timeline shows the
time under the pointer.
The hint bar: L1 R1 Browse and Back on a screenshot; Seek, Play or Pause, Mute or Sound on, L1, R1 and Back on a video
that plays.
The swipe offset is observed only by the media track, not the dock. `ViewerSlide` owns the release threshold and
end-of-list rubber band of a finger swipe; a commit ignores further browsing until its spring lands and checks the
captured index and closing state. A pointer pages instead (`WheelPages.swift · WheelPaging`, run by `ViewerWheelDriver`, a
port of Android's `ui/WheelPages.kt`): one trackpad swipe or tilt-wheel notch moves exactly one item, the item follows
the swipe a little, momentum moves nothing and the first and last items stop hard (`ViewerSlide.wheelFollow/wheelTarget`).
The iPad drives it from the scroll-only pan (`ViewerWheelGesture`), the Mac from AppKit's scroll phases
(`ViewerWheelMonitor`). A cover's swipe up to game info is touch only; with a pointer its Game info label opens it.
Not verified on an iPad with a trackpad or mouse, or a Mac trackpad or wheel.
Viewer hint observation lives in a child of the library, so playback and dock focus do not invalidate the library body.

A video that cannot play shows its picture dimmed with a warning, "This video can't be played" and "Steam couldn't load
this video"; its controls hide.

## PCs and stream plans

`HostStore` (DelosData) is the app's list of PCs: discovery and typed addresses add them (`ask`), `refresh` asks a
known PC again (over HTTPS to its pinned certificate once paired; no answer marks it offline), `pair` runs the PIN
pairing with a four-digit PIN the app shows, and `loadApps` reads a paired PC's apps. Only paired PCs are stored
(`UserDefaults`, JSON; a record that no longer decodes is skipped, the others are kept); they start offline until
refreshed. `StreamPlan` makes the launch request and the stream configuration of one stream with one random remote
input key (the IV is the key id, big-endian), the profile's `StreamSettings` on the display it is shown on, the default
bitrate of DELOS for Android (`getDefaultBitrate`), the speaker layout of `list_audio_config`, the resolution scale factor
of `seekbar_resolution_scale_factor` (20 to 200 %), full-range video with `checkbox_full_range`, and a virtual display
with `checkbox_use_virtual_display` only when the caller says the PC has one ready (`virtualDisplayReady`, as
`GameLauncher` of DELOS for Android checks `vDisplaySupported` and `vDisplayDriverReady`). `rename` gives a PC a name of its own on this
device (`HostRecord.customName`; blank returns to the PC's `serverName`), `wake` sends Wake-on-LAN to its known
addresses, `quitApp` quits the app that runs on it.

A request to a PC can take long (pairing waits for the user), and the record can change meanwhile. So an answer goes
onto the record as it is when the answer arrives (a rename made meanwhile stays), and an answer to a request made
before the PC was paired or unpaired is dropped: a refresh still on its way never brings back a removed pin. `unpair`
removes the pin locally before it asks the PC to unpair.

The screens (DelosUI, as DELOS for Android's `DeviceScreens.kt`, `PairScreens.kt` and `HomeScreen.kt`):

- The start screen shows every paired PC (online, asleep and wakeable when its MAC address is known, offline; the
  default PC marked with the check badge and "Default", and focused first) and "Pair a new PC"; showing it starts
  discovery and asks the paired PCs again. A opens the PC's library. A PC's context menu (below it) makes it the
  default or not, wakes an asleep PC and renames it (the Rename PC dialog).
- Pairing lists every known PC (found ones first, online before offline, then paired ones), "Enter address" (a system
  text field; `HostAddress.parse`, default port 47989) and "Search again" (discovery restarts). Choosing an unpaired PC
  opens the PIN screen, which runs `HostStore.pair` while it shows; leaving it cancels the task, and `HostClient.pair`
  then asks the PC to unpair (from a task of its own), as after any failure. Pairing results map to Android's messages
  (`PairFailure`); a paired PC opens its library. A PC that is not paired has a context menu (below it): "Pair with a PIN"
  (the same as A) and "Pair with a one-time code", which opens a dialog (`ShellActions.pairWithCode`) for the PIN
  (four digits) and the passphrase (at least four characters) made in the PC's web UI; what is wrong is said in a toast
  (`OneTimeCode.Entry`). A valid code opens `Screen.pairCode`, the same `PinScreen` without PIN digits, which sends both to
  `HostStore.pair(passphrase:)` (`otpauth`, a salted SHA-256, never the passphrase itself). A refused proof then says
  "The code or passphrase was wrong" (`PairFailure.codeWrong`); a PC that refuses the first step says the generic failure,
  as Android does. Leaving the screen cancels as with a PIN. The Devices screen lists paired PCs only, so, as in Android,
  the menu entry lives on the pairing screen.
- The library loads the apps when it shows and lays them out as Android's home (`HomeLayout`, `HomeStandard`): the
  focused game's SteamGridDB logo or its name in a gradient into the game background's color, the info row with the
  streaming-time block (`PlaytimeStore`, `PlaytimeTexts`: total and last streamed, per profile) and a Running on chip,
  and the row of covers (300 × 450, the first three covers wide, the focused one at the row's start; SteamGridDB covers,
  the PC's box art or placeholder art; Running and Last played badges). The running game comes first, then the games
  started from DELOS from the most recent (`PlayedGames`). A opens the stream. A game's context menu has a header
  (the tile in the main color, Running or App, another game that runs) and Start, or Resume and Quit for the running
  game, or Quit … and start and Resume … when another one runs (the stream quits it first). A PC that is not (or no
  longer) paired shows "No PC paired yet" (`HomeContent.noPC`), an offline one its title and the note on how to wake it.
  The info row has the Virtual display chip on Desktop when the PC can make a virtual display of its own
  (`HostRecord.virtualDisplay`, from `VirtualDisplayCapable`). A start checks the PC first (`GameStart`): with no paired
  address the ERROR cue and "<PC> cannot be reached" stop it; a virtual display the settings want but the PC cannot make
  (`checkbox_use_virtual_display`, its driver not ready) is said in a warning and the main display is streamed. Quit on
  such a PC says "DELOS is still connecting to <PC>" (`home_quit_starting`).

### Host software

DELOS does not name the PC's server software. Sunshine, Apollo and Vibepollo answer `/serverinfo` with the same `appversion`
and `GfeVersion`, and none sends its name. The `PyroWave…` fields tell a current Vibepollo, and `Permission` an Apollo or a
Vibepollo, but an older Vibepollo without PyroWave looks like Apollo. So the texts say "PC" or "the server on your PC", and
name Vibepollo, Apollo or Sunshine only where it is what a feature needs or what to install: until 1.7.3 the connecting portal
said "Vibepollo · paired" for every PC (a player with Apollo). GeForce Experience is known by its `state`
(`ServerInfo.isNvidiaServer`). The same rule as DELOS for Android.

### Devices

`DevicesScreen` (`DevicesScreen` of Android's DeviceScreens.kt, the third top-navigation item) lists the paired PCs in
circles, by name, each with its status line (`DevicesLogic.status`: Connected while its library is open, Online, Asleep
when it is offline but its MAC address is known, Offline; the default PC adds "Default") and the check badge on the
connected one; the last circle opens the pairing screen (the PCs found, an address, the PIN). A, a tap, X or a long press
opens the PC's menu (`ShellActions.devicesMenu`, rows from `DevicesLogic.actions`): Connect (Open its apps for the
connected PC), Start DELOS with this PC or not (Android's Devices menu has no such row; its start screen's has),
Rename, Wake the PC (an offline PC that can be woken), Unpair (an online PC) and Remove from DELOS (red). Choosing Remove
or Unpair is the confirmation. `HostStore.unpairOnPC` asks the PC to forget this client and keeps the pairing when it
cannot (offline, not paired, no answer, still paired: `UnpairResult`, one toast sentence each); `HostStore.remove`
forgets the PC and its pairing here only. A PC that is removed or unpaired leaves the list, stops being the default PC
and its library is dropped from the stack (`Navigator.dropLibrary`). Connect, a press on a PC of the start screen, the
pairing screen's list and the end of pairing all go through the portal (next section); the Wake row only sends the packet.

Streaming time: `StreamController` drives a `PlaytimeTracker` (`DelosData`, Android's `PlaytimeTracker`) that adds to
`PlaytimeStore` per profile, PC and app. It counts from the moment the core is connected until the connection ends
(Disconnect, Quit app, leaving the screen, a dropped or terminated connection, a failure, the app going to the
background, which closes the stream); the loader, a cancelled or failed launch and the time away are not counted, a
return from the background or Try again counts the new connection. It writes the elapsed slice every 30 s and at the
end (a kill loses at most 30 s); every end is idempotent, so nothing is counted twice. There is no minimum: any slice
over zero is added, and the library shows under one minute as one minute. The library re-reads the time when it is
shown again after the stream.

Not ported: the companion screen (see [On an external display](#on-an-external-display)).

## App settings

The game menu's App settings opens `GameSettingsScreen` (Android's `GameSettingsScreen.kt`, docs/PER_APP_SETTINGS.md): every
row of Settings' Stream, Display, Audio and Controls tabs, with Settings' sections, order, hardware rules and dependencies,
less the app-wide rows (`GameSettingsModel.appWide`, Android's `APP_WIDE`: interface sounds and haptics, the stream menu
buttons and swipe, Use external display (it describes the device, not a game), the link test rows, Import
custom keys, the custom keys help and DELOS for Apple's own Preview on-screen controls). The
per-game keys are `GameSettingsOverride.Key` (`stream`, `display`,
`audio`, `controls`), stored per profile, PC and app (`GameSettingsStore`, UserDefaults, only what the app overrides). Android
keys with no setting here are left out: `pref_low_latency_frame_balance`,
`checkbox_ultra_low_latency`, `checkbox_auto_orientation`, `checkbox_auto_invert_video_resolution`, `checkbox_enable_audiofx`,
`checkbox_usb_driver`, `checkbox_usb_bind_all`, `checkbox_dualsense_usb`,
`checkbox_enable_joyconfix`, `checkbox_trackpad_drag_drop_vibration`, `seekbar_trackpad_drag_drop_threshold`,
`checkbox_force_qwerty` and `checkbox_ignore_synth_events`. Rumble feel is one row stored as one key (`list_rumble_feel`,
the preset's name; `RumbleConfiguration` keeps the preset as one value where Android stores its twelve `RUMBLE_FEEL_KEYS`);
the statistics overlay is Android's two switches over `StatisticsOverlay` (compact applies only while shown). Text rows
(custom resolution, refresh rate, manual bitrate) open Settings' dialog and write the app's value.

A setting the app does not override follows the profile, also when the profile changes later; one it overrides stays custom
even when it equals the profile's value. The row shows the CUSTOM badge and "Profile: <value>"; X, the row's menu or the
round button on touch resets it, Reset all resets every row, each with an Undo toast that puts back only what the reset
removed. A new profile copies the overrides with its other settings; removing a profile or a PC forgets them. A stream takes
its settings from `ShellActions.streamSettings(hostID:appID:)` (the profile's with the app's laid over them), the one place a
start reads every per-game key; the rumble settings reloaded during a stream merge the app's too. A cover with custom
settings has a tune pill beside the hidden one. The banner (`GameBanner`, 290 px, 220 compact) is the app's hero, cover or
box art blurred like the app's background over the placeholder art, under a scrim and fading into the page; the list
starts at x 132 and ends 38 px before the panel (`GameSettingsLayout`), with Settings' section headings; the panel is the
global settings' glass panel with the impact legend; the four tabs (`TabRow`, L1/R1) carry the count of custom settings as
a badge and the panel's summary names all four counts (`settings_game_summary`). On a compact stage (issue #51,
`GameSettingsScreen.kt:231-352`) the banner is 220 px and one header row at y 124 holds the name (at least 240 px), the
collapsed tabs (centred while the name leaves room, else flush before the circle) and Reset all as a glass circle with the
custom count as its accent badge; the list spans the width between the compact margins and the panel is the help dock
under it (`HelpDockLayout`): the row's name, then where its value comes from, the help, the impact legend and the autosave
note in one scrolling body. A row the profile sets then keeps only the bitrate's recommendation as its note.

The stream menu saves where the value comes from (`MenuSaveRule`, DelosData; Android's MenuAutoSave.kt:16-32): a key the
app already has its own value for is written as the app's override, any other key to the profile, so Settings shows it.
It covers the touchscreen mode, the statistics overlay, touch sensitivity, the
local cursor, the upscaler, frame generation and gyro smoothing (the last three debounced by `MenuAutoSave`), rumble feel
and rumble intensity (`StreamScreen` wires them to `ShellActions.keepStreamSettings`). A PlayStation stream keeps writing
its PlayStation settings.

## Shell text keyboard

The DELOS text keyboard edits local shell fields, not keys on a streaming host. `DelosRoot` owns `TextEntry`; `TextPill`
opens it from dialogs (including profile names, pairing PINs and artwork keys) and Settings Search. It keeps the field
binding, selection, original frame and Done action; `FieldTarget` edits in UTF-16 without splitting surrogate pairs.
`TextInputState.swift` owns focus, timed holds, press rollover, accents, Shift, editing, PIN limits and secret reveal.
`TextLayouts.swift` provides English, Czech, German, Spanish, French, Brazilian Portuguese and Ukrainian, plus a symbol
page and a numeric PIN grid. Ukrainian also has a Latin layer and starts secret fields on it. L2 selects a secondary
legend; holding a letter for 400 ms opens its variants. `TextKeyboardLayer.swift` draws the flying field, keys, accent
strip, language tag and standard shell hints. Android sources: `keyboard/TextLayouts.kt:18–155`,
`TextInputState.kt:169–246,309–430,476–610`, `TextEntry.kt:38–120`, and `Shell.kt:1383–1402`.

| Input | Shell field behavior |
|---|---|
| iPhone and iPad | A gamepad opens the DELOS keyboard when the app language has a layout. Touch, pointer and hardware keyboard use the native field. Unsupported layouts, including Japanese, Korean and Chinese, stay native. |
| Apple TV | A gamepad can open the DELOS keyboard; keep the system text entry for the Siri Remote, including dictation and iPhone input. |
| Mac | Controller activation opens the DELOS keyboard (English fallback if there is no layout). A mouse uses native text entry; there is no system on-screen keyboard. |

**Always use the system keyboard** selects native entry where a system on-screen keyboard exists. On the DELOS layer,
A types, B deletes (or closes an empty field), X inserts Space, Y toggles Shift, L1/R1 move the cursor, L2 selects
the secondary legend, and Start runs Done. While the layer owns the field, on platforms with the overlay key handler,
hardware typing edits the same binding, Return finishes and Escape closes.

`TextKeyboardMetrics` uses Android's stage units (`TextKeyboardLayer.kt:103–134`, `FullKeyboardInput.kt:396–411`,
`ui/Controls.kt:776`): 122 px per key-weight unit plus 6 px gaps, 24 px side allowances, 22 px top padding, an 84 px
field and a 40 px gap above the keys. The field is at least 760 px when the stage has room. Wide key height is 3.65%
of stage width; compact fit budgets 78% of stage height including the field and the hint bar. Both clamp keys to
44–68 px; key legends use 38% of key height. The hint region is 92 px × bar zoom plus the bottom safe inset.
The globe/language tag is leading from 1900 stage px onward and omitted for PINs; the shared hints are trailing
(`TextKeyboardLayer.kt:370–388`).

The field flies on the geometry spring (mass 1, stiffness 190, damping ratio 0.8; Android `ui/Motion.kt:224–225`).
Its label starts at 420 ms, the count at 540 ms; both fade over 280 ms (label ease-out, count `Ease`). On close,
the label/count fade inward over 200/120 ms, the return flight waits 120 ms, then the field is handed back under
a 140 ms fade. If the source disappears there is no return flight. The plate fades in over 336 ms and out over
240 ms (`Ease`). The rows rise 18 px on ease-out over 420 ms, starting at 120 ms with 46 ms between rows; they
leave together over 240 ms on `Motion.In`. The dialog remains composed and eases aside over 240 ms to 0.96 scale
and a downward offset of its height / 25; it returns on ease-out over 560 ms (280 ms with reduced motion).
Reduced motion skips field flight, scale and vertical travel. Sources: `TextKeyboardLayer.kt:136–145,184–229,416–450`,
`ui/DialogLayer.kt:109–120`, `ui/Motion.kt:29–32,48,54,68,132,160–165,195,211,224–225`,
`ui/MotionKit.kt:268–279`.

`TextLayoutsTests` and `TextEntryTests` cover the seven layouts, navigation, timed accents, editing, PINs, routing
and stage fit; `FullKeyboardInputTests` and `FullKeyboardStateTests` cover the separate in-stream button map.
Simulator review covered landscape iPhone (Czech accents and PIN), iPad and Apple TV. Physical gamepads, the Siri
Remote, a hardware keyboard, reduced-motion rendering, and an active portrait display remain unverified.

## Input kind and the hints

`ControllerGlyphs.shared` (DelosInput) is the one glyph source: the **input kind** (`InputKind`: controller, keyboard,
pointer, touch) and, for a controller, the glyph family (`PadFamily`). The hint bar, the dialogs' and menus' hints (all
`ShellHints`), the toast's action and the back arrow read it, so one change redraws them all. Rules (Android ports the same):

- **What sets the kind.** The last deliberate input wins (`InputKindState`): a touch begins (`touchesBegan` of a
  window-level recognizer that fails at once, `InputKindProbe`; a direct touch is touch, an indirect pointer touch is
  pointer), the pointer moves over the window (a hover recognizer; the Pencil's hover, with a height, is not the pointer) or
  the mouse moves, clicks or scrolls (Mac: `NSEvent` monitor), a key `MenuInput` maps is pressed (keyboard), a controller
  button `MenuInput` maps is pressed or the left stick passes half of its travel (controller). A controller or keyboard
  connecting, disconnecting or becoming the system's current one is no input: the system posts those on its own (a pad that
  wakes up, the app becoming active), and a touch before one of them stays a touch. Stick noise, the motion sensors and the
  DualSense's touchpad are no input either.
- **No input yet, or the controller left.** `InputKind.resolve`: a connected gamepad means controller, else the last
  non-controller kind, else the platform default (iPhone and iPad touch, Mac pointer, Apple TV controller). The Siri Remote
  is not a gamepad (no `extendedGamepad`). A controller that is gone cannot be the answer, so unplugging it brings back the
  touch or keyboard hints at once.
- **Hints by kind** (`ShellHints.adapt`; the screens only write controller hints): controller: unchanged; touch: only the
  primary action (south: Select, Start, Connect, Change), drawn with the hand-tap symbol; pointer: the primary action with
  the click and the right menu button (the context menu) with the secondary click (the shared font's trackpad caps on the
  iPad, its mouse caps on the Mac), the other actions have a control on the screen; keyboard: every action with its key
  from the key map below, drawn with the shared font's Mac key caps (`KeyCap`), X and the right menu button (both O)
  once. A tappable hint (the library's Filter) stays a pill for touch and pointer and becomes its key (F) for the
  keyboard. The toast's action shows its Y button only for a controller; a finger or a pointer presses the chip.
- **TV remote hints** (Apple TV; a port of Android's `RemoteGlyphs.kt`, issue #62). While the Siri Remote is the controller
  in use (`ControllerGlyphs.remote`) the hints draw its own keys (`RemoteCap`: a white disc; Select is a ring with four
  arrow tips, Back an arrow pointing left, Play/Pause its symbol) and drop the hints for keys it lacks (`ShellHints.adapt`
  with `RemoteKeys.shows`). `RemoteKeys.forRole` maps the pad roles as Android does: south Select, east Back, the right menu
  button Play/Pause; X (blue key or Menu), Y (yellow), the left menu button (red) and L1 / R1 (Channel) have no Siri Remote
  key, so those hints are left out (a gap: the Siri Remote has no colour keys, Channel or Android's Menu key; the long press
  on its touch surface opens the context menu, and the Settings tabs take the focus instead of L1 / R1). The remote is the
  default on Apple TV; a gamepad connecting is the choice, a press of the Siri Remote (its micro gamepad,
  `physicalInputProfile`) turns the hints back to the remote, a press of the gamepad again (`TvGlyphChoice`). The
  simulator reports its remote as a gamepad; `-DelosDemoInput remote` shows the remote's keys there.
- **Key map** (`MenuInput.keyCommand`, the keys are positions, HID usages, the same on every layout): the arrows move, and
  W A S D too while no text field is typed in (Android's shell keys); on the Mac the keys come from the window's AppKit key
  events (`AppKitKeys`, from `MacAppDelegate`'s key monitor), elsewhere from `GCKeyboard`;
  Return, Enter and Space are A (start, select, change; in the library filter Space toggles a chip and Return on a chip
  applies the choices, `MenuInput.fromReturn`, `Navigator.commandFromReturn`); Esc is B (back, close); Tab is the left menu button (the side
  menu, and Tab or Esc closes it); O and the PC keyboard's menu key are the right menu button and X (the context menu,
  Options; a custom app setting's reset; the Artwork screen's search by name); F is Y (the library's filter, the Settings
  search, the Artwork filter, a toast's Undo); [ and ] are L1 and R1 (the tabs of Settings, app settings and Artwork);
  M mutes the video the overview's viewer plays (`MenuCommand.mute`, no pad button);
  the arrows left and right adjust a value. Keys with Command, Control or Option are the system's (Command-Tab) and do
  nothing; while a text field is typed in only the arrows, Return, Space and Esc reach the shell. `MenuKeyOwnerView` takes
  Tab from UIKit too (the iPad's keyboard focus would move between groups); the Mac app swallows plain keys anyway.
- **Pointer** (#16, Magic Keyboard's trackpad, a mouse; not over a stream, where it is the PC's mouse). Hover focuses: a
  `FocusItem` moves the focus to itself when the pointer moves over it (`onContinuousHover` in global points; content
  scrolling under a pointer at rest does not take the focus, `PointerHover.moved`), so the focus ring glides as for a
  controller; leaving drops nothing, an item behind an open layer or the side menu is not hovered, and the move cue plays
  at most every 90 ms (`PointerHover.cueGap`). A click is A with the press (no first click that only focuses). A right
  click or a two-finger click (iPad: a window tap recognizer with `buttonMaskRequired = .secondary` that takes only the
  pointer's touches, `ItemTouch.takesSecondaryClick`: UIKit checks the mask on indirect input only, so a finger's tap
  matched it, noted the pointer and opened the context menu; Mac: the event monitor's `rightMouseDown` and Control-click)
  goes to `ShellRouter.secondaryClick`: the item under the pointer of whoever has the pointer (`pointerFocus`: the side
  menu, a layer, a sheet, else the screen) takes the focus and, when it has a context menu, gets Options at once; with a
  layer open a secondary click beside its items is Options too (it closes a context menu). The system pointer is never
  hidden or restyled over the items: it stays drawn above them and their ring.
- **Pointer and scroll: one owner.** The pointer's moves of the focus (hover, click, right click: `FocusModel.point(to:)`)
  set `FocusModel.pointerMoved`, and no scroll that follows the focus runs for them: `FocusItem`'s reveal in a
  `FocusScroll` (side menu, context menus, artwork grid, stream menu, filter strips), the library row
  (`LibraryScroll.Step.stay`), the settings lists (`SettingsListScroll`), the search results, the filter sheet and the
  row popovers. The item stays where it is under the pointer; every other move (arrows, A, a screen's own) is followed as
  before. The player's own scroll (a finger, the trackpad's two fingers, a wheel, with their momentum; the scroll views
  take every scroll type, `allowedScrollTypesMask = .all` in `KeyboardScrollOffView`) stops a running glide
  (`ScrollGlide.isPlayers`), and a settings list judges the next focus from where the player left it.
- **Press and hover** (`Interaction.swift`; `Motion.press`, `pressHold`, `pressScale`, `pressGlow`, `hoverTint`,
  `hoverScale`). One press for every interactive element and every activation (A, Return, a tap, a click):
  `pressLook` squeezes the element to 0.96 in 120 ms on the prototype's spring, holds 130 ms and springs back in 420 ms,
  while a glow, where the element has one, pulses its blur to 1.6 times (`focusGlow`, read from
  `EnvironmentValues.pressed`). `FocusItem` puts it around every item, and an element's own focus look drops its focus
  lift meanwhile (`focusScale(focused:pressed:focus:)`, or `focusLift` for an element that draws its own focus: the top
  navigation's buttons, the settings rows, the stream menu's back circle), so a pressed element stands at 0.96 of its size at rest, below
  every focus scale; a tap or a click runs the item's action once the
  squeeze has landed (120 ms), so the press is seen before the action changes the screen (A runs at once). A finger's
  press (`TouchPress`, iPhone and iPad) squeezes the item from its touch down for as long as it rests, a long press
  too, and lets go when the finger lifts, the touch is cancelled or a drag takes it over (past 10 points: the row's
  scroll, a cover's swipe); a first tap that only focuses the item does not squeeze it. An element
  that is no `FocusItem` (a tappable hint pill, the back arrow, the Settings tabs, the reset pill of a game's row, the
  steppers' arrows, a slider's hold buttons and Enter, the context menu's back chip, the launch scene's Cancel) is a
  button of `pressButton()` (`PressButtonStyle`): the same press from the moment it is held, shown at least 250 ms, and
  no system hover effect, whose highlight would take the pointer into it. Hover has two tiers, both leaving the system
  pointer as it is: (1) a `FocusItem` takes the focus where it is and shows its focus look, the gold ring where it has
  one; (2) every other interactive element (the buttons above, an actionable toast) gets the light `hoverLook`: it
  brightens by 0.08 and lifts to 1.03 in 140 ms, back in 110 ms. The PC pill beside the brand is a label, not an
  element: it neither presses nor hovers. Nothing of this on tvOS but the press (no pointer).
- **Marks of a controller.** Face buttons and shoulders by position (`GlyphRole`), per family (A/B/X/Y, cross/circle/square/
  triangle, Nintendo letters with B south; shoulders LB/RB/LT/RT, L1/R1/L2/R2, L/R/ZL/ZR). The left menu button is View
  (Xbox, generic), Create (DualSense; Share on DualShock) or the minus sign (Switch); the right one Menu, Options or the plus
  sign. For PlayStation pads the system's own symbol of the connected pad is drawn when it names one
  (`GCControllerElement.sfSymbolsName` of `buttonOptions` and `buttonMenu`, without its enclosing circle, since the glyph
  sits on a disc); otherwise the symbol font's icon (interim icons until `.agent/tasks/codex-icons.md` is done). Nothing is
  drawn by hand.
- **`inputKindVisibility(_:gap:)`** (`InputKindVisibility.swift`) is the one modifier for chrome that depends on the kind
  (`InputKindRule.withoutController` / `.withController`): it fades with a small scale and slide (`Motion.out(rowIn)`,
  reduced motion a plain fade), takes its width and `gap` only while shown so the neighbors glide, takes no touches and is
  hidden from accessibility while hidden. The back arrow of the top bar (and the submenu's back chip) uses it: shown for
  touch, pointer and keyboard, hidden while a controller is the input (B and its hint do the job). Android's system back
  makes the top-bar arrow unnecessary there; the Android lead ports the same rule for its own back pills.
- **Hint bar position** (`HintBarLayout`): its middle is the midpoint between the lowest content edge and the stage's
  bottom edge. On the library that is the row's bottom with the focus ring (`HomeLayout.coverTop + coverHeight +
  ringReach`), on the other screens the same line at the design distance (87 px above the bottom on a 1080 px stage, since
  the row is bottom anchored), and never lower than the glyphs clear the bottom safe edge.
### The library filter

`LibraryFilters` (DelosUI, `@Observable`, UserDefaults) keeps each PC's `MetadataFilters` (sets of genres, themes, HDR support
and durations; a filter kept with one value per row is read as those values), the one Android keeps for all. A game matches
a row with any of its values and the filter when it matches every row. `LibraryFilter.apply` lets the games through that `MetadataFilters.matches` accepts;
DELOS's own entries pass only while nothing is filtered. The home screen (`HomeScreen`) asks `GameMetadataModel.ensureLibrary`
for the whole library when it opens (the cached records first, then the due ones three at a time) so the chips are
complete, shows the library through the filter and, while the service is configured and the library has games, offers the
filter: Y (`MenuCommand.toastAction`, which a toast with its own action keeps) or, without a controller, a tap on the hint bar's Filter, which
is a 52 px glass pill with the filter symbol before its label, so it reads as a button (`Hint.tappable`, `Hint.icon`,
`HintBar.onTap`, faded in and out by the input kind), and presses the screen's Y. `LibraryFilterSheet` is Android's `FilterModal`: a glass panel (1240 stage
pixels, the compact stage's margin of 48) with a title and the live count, a section per criterion with one row of chips
that scrolls sideways (the genre and theme chips with their icon and the number of games), and Reset (X) and "Show N apps"
(Y, the live count of what the choices let through) under them; the sections scroll when they do not fit and the focused
one is brought into view. A chip toggles its value in `LibraryFilterDraft`; the library changes only when the choices are
confirmed, B drops them and Reset clears them; down from the last row goes to the pill. The focus starts on the first
selected genre, one focus ring glides over all chips, the screen behind the sheet blurs
under the layers' scrim. The sheet is the screen's own (like the Artwork screen's): `HomeScreen` captures the commands
while it is open (`navigator.commandCapture`), tells the hint bar through `ScreenHints.filterLabel` and `sheetOpen`, and
puts the library's focus back on the cover it had if the filter did not remove it. A filter that leaves nothing shows
`FilteredLibraryEmpty` (Android's `FilteredLibraryEmpty`: what happened, Y changes it, a button resets it). The library
note on the hint bar counts "27 of 55 apps on <PC>" while a filter is on.

### Home on a compact stage

A compact stage (narrower than 1500 stage pixels, or squarish) lays the home out top-down (`HomeCompact.layout`, port of
`HomeCompactLayout.kt`, tested on the same six handheld stages): the status bar, the title box (64 to 160 high, centred
between the bar and the info row), the info row, the covers and the hint bar, with gaps of at least 16, 16, 24 and 28 that
share what is left over. The cover scale is the smallest of what the height leaves after the comfortable gaps, 40 % of the
stage's height and the width rule that shows a third of a second cover; it is never under 0.45 (0.30 where the gaps and the
floor do not fit together). `CoverGeometry` carries the scale to the covers, their gap (never under what a focused cover's
growth and ring need), corner, start and end padding; the row fades over 72 stage pixels at its right end. On a stage under
863 pixels the streaming-time block stands above the badges (`InfoRow(above:)`). `HomeMetrics` picks this or the standard
`HomeLayout` for the stage shown.

## The library row

The row of covers keeps its distance from the stage's bottom edge: its top is 430 stage pixels on a 1080 px high stage
(Android's `HomeStandard.ROW_TOP`) and moves down by the extra height on a taller one, so on an iPad (1920 × 1440) the
covers end 110 px above the bottom as on 16:9. The room above the row grows (the title is centred in it). Android's
tall shape keeps the row at 430 from the top instead; the owner wants the bottom anchoring everywhere (issue in
DELOS-STREAM/DELOS-android).

The game background's hero is fitted to the width at the top and fades into a blurred extension; on a stage taller than
16:9 that band would fill only a third of the screen, so it is scaled up to a share of the hero area that grows from half at 16:9 to two thirds at 4:3 and beyond
(`HeroGeometry.minBandShare`; its sides cropped equally). On 16:9 a SteamGridDB hero already fills more than half, so
nothing changes there.

The row moves by one scroll target per focus step (`LibraryScroll`), glided by `ScrollGlide`: a critically damped spring
(`GlideSpring`, Android's `ListScrollDriver`) stepped on a display link that asks for up to 120 frames a second, which sets
the `ScrollPosition` without an animation every frame. Every step retargets it and the speed carries over: a single press
eases in and out, a held arrow or a quick series of presses is one steady glide. SwiftUI's own animated scroll could not
do this: each new target started from rest after a frame without movement, so a held arrow hopped one cover in 50 ms and
stood still, and a fast tapper's presses alternated between a glide and a hop (the old `ScrollPace`). The library's row
(`AnchorRow`, owner 2026-12-15), the rows that follow the focus (`FocusScroll`: chips, pills, menus, the dock, avatars,
centred on the focused item) and the settings lists all use the lists' pace (`SettingsScrollMotion`: 600 to 950 ms by
distance, braking a fast retarget close by), on Apple TV too (Android's TV keeps a 200 ms step for its slow boxes). A touch
that drags the scroll view stops the glide. The wrap round the row is a timed run of the same glide (`GlideRun`), and the focus moves only when the
row has arrived, as on Android: quick presses never leave the focus on a cover off the screen (#97). One press goes round once
(`LibraryWrap.step`, Android `RowWrap.kt`): while the row is on its way Left and Right do nothing, a direction still held then runs on
from the other end, and a run that reaches an end stops there until a new press, where `HoldPace.end` lets the game's title and background
catch up at once though the button is still down. On Apple TV the focus engine makes the steps inside the row by itself, so there a press
back on the way still ends the trip, and the row follows the focus. The filter sheet's sections keep their SwiftUI animations. A focus step redraws only the two items whose focus changed (`FocusModel.isFocused`, one observable flag per
item; a view that reads `focused` itself is redrawn at every step), the covers are a view of their own that compares by what it shows
(`LibraryCovers`, `View.steady()`: `equatable()` alone was redrawn all the same in some runs of the app on iOS), so the library's redraws at each step do not rebuild them, only the focused
cover hears of a run of fast steps (`CoverInRun`; read by each cover, the run's start and end drew them all), and the root reads the game background in
`ShellBackdrop`, so a new focused game's background redraws the backdrop alone.

Home stays under Settings and the other pages ([Screens that stay](#screens-that-stay)) and is made again after a stream. Only the covers within
`CoverBuild.near` places of the focused one are built with the screen. The row builds the others (`RowSpots`): what a scroll shows at once, in every frame
of it one more in its direction, as far ahead as there are covers in view, and all that are left one by one, the nearest first, while the row and the
player's hands rest. Each keeps its place from the start, and a step to a cover that is not there yet waits for it (`FocusModel.nextRow`).

A finger's scroll is heard of in every frame, unlike the focus's own glides. Then only the covers that lie in a faded strip, their focus look counted,
are told where the row is (`ScrollSpot`); the others hear that they come into view or leave it. The row's fade, which changes with every frame
near its ends, reaches them the same way (`SpotFade`) and not by the environment, at whose every change all of them would be drawn.

While a direction is held (`HoldPace.holding`) nothing is looked up, decoded, blurred or laid out for the games passed: `HomeFollow`
keeps the info block and the game background at the game the hold left, and quiet rounded bars stand in the places of the logo, the info
row, the description and the ratings (`HeldBlocks.swift`, `HeldInfo`; Android `ui/HeldBlocks.kt`): the text color at 14 %, breathing to
55 % of that, still with reduced motion and in the light look. The game the hold stops on enters as after a single press. A single press
never shows the bars; quick presses closer than 200 ms keep the block's game until they pause for 120 ms (owner, 2026-12-21).

On a stage with a tablet's room (`HomeLayout.tablet`) the covers give up some of their growth where that lets the whole right column in
(`detailsNeed`: the ratings and three rows of facts); where the column is still too low, the facts card leaves out the rows that do not
fit whole, down to one, then goes.

### Edge fades

Every scrolling row and list fades where content is cut off, as Android's `fadeEdges(stage, scroll, …)` and `fadeMask`
(`EdgeFade.swift`): an edge fades only while content is hidden beyond it, and the fade grows with how much is hidden
(`EdgeFadeMath.strength`: hidden ÷ fade length, full once that much is hidden), so the first and the last item's ring and
glow are never dimmed at rest. `FadeEdge` is one edge at full strength in stage pixels (clear up to `clear`, opaque from
`solid`); the strength scales both. The mask reaches `bleed` beyond the edges along the axis (opaque while nothing is
hidden there, clear at full strength: a scroll view that does not clip shows a ring or glow there at rest and cuts
scrolled-away items) and `outset` beyond the sides across it (a chip's ring, a cover's glow), so it never clips the text
or the ring of what is shown. `scrollEdgeFade` reads the scroll view's geometry; `EdgeFadeMask` takes the hidden amounts
directly and animates them (the marquee, the info row's badges). The lengths are Android's: the library row 120 px at the
left and 260 px with a 20 px clear strip at the right (72 px on a compact stage), chip and pill rows 24 px (`FadeEdges.row`),
tab rows 40, menus 34, the filter sheet's sections 20/40, the centered column 48, the side menu 16/40 inside its 56 px
glow room, the stream menu's rows 26/64 and its dock 80, the circle rows 40 and the avatars 52 with a 40 px bleed, the
artwork grid 30/70, the marquee 28/36 and the badges 40. Artwork's toolbar and filter strip do not scroll and have none.

### Edge dissolve

An edge that fades also blurs what fades (Android `EdgeDissolve.kt`, owner 2026-12-15): σ grows pixel by pixel from 0 where
the fade starts to the Edge blur strength where it is clear (Settings → Appearance → Interface → Edge blur, per profile, also
on the PlayStation settings' Appearance tab: Off, Soft 8 px, Strong 16 px). Only the faded strips of the element's own pixels
blur; the background behind stays sharp. The shader `delosEdgeDissolve` is Android's `EdgeDissolve.SHADER` in Metal, run
twice through SwiftUI's `layerEffect` (across, then along the fade): one tap per device pixel out to 3σ, at most 16 a side (then spread evenly over the reach).
It is the same on every OS version; the system's scroll edge effect (iOS 26, soft or hard only) is not used.

Inside elements yes, whole-screen scroll no: rows, lists, menus, dialogs, the context menu, help panels, the story box, the
stats ticker and the benchmark pager dissolve; the centred content column (`CenterColumn`, the start screen's scroll), the game
overview's page and pictures fading into the page (the per-game banner) keep the plain fade (`dissolve: false`).

A layer effect cannot draw a scroll view (AppKit and UIKit draw it) nor a long scroll content (more than a GPU texture), so
`scrollEdgeFade` hands its content an object that stays the same (`EnvironmentValues.scrollDissolve`, `SpotFade`), and each item dissolves itself
where it lies in a strip by the fade it reads there (`DissolvingItem`; a growing fade changes at every frame, and as a value in the surroundings it
drew every item again): every `FocusItem`, with 60 px of layer for its ring and glow (`EdgeDissolve.focusRoom`; a settings row only while its
list says that it is near one, `DissolveSight`), and content that is
not focusable by `edgeDissolveItem` (section headings, help text, the PIN step, benchmark rows); a `FocusScroll` dissolves its
short content as one (the artwork grid, which may be long, per tile), and a `TabRow` its tabs with the selected tab's pill (touch
tabs are plain buttons, no `FocusItem`). Whatever is visible in a dissolving scroll view and is no dissolve item only fades, never
blurs.

**Glass never goes into a layer of the dissolve.** Liquid Glass in a layer sees no backdrop and turns into a grey plate, also far from the
edges: the start screen's circles did, all of them, with six consoles or PCs on an iPhone (2026-12-28). A row whose items have glass says
`FocusScroll(dissolves: .parts)`: each item marks what lies on its glass (icon, text, picture) with `edgeDissolvePart()`, which blurs at the
edge, while the glass, its shadow and its glow stay live and only fade with the mask. So do the rows of circles (`CircleRow`, `LogoRow`), the
stream menu's dock and the search's scrolling keys. Check a row of glass with so many items that it scrolls, not only with the two it has in
a demo (`-DelosPSHosts 6`, `-DelosDemoPCs 6`). `DissolvingGlassTests` counts the glass drawn in a layer (`GlassProbe`).

**Home's covers dissolve without an effect.** Two passes of the blur for every cover in a strip, at every frame of a scroll, were
work of the app's own on the GPU that has to end within the frame: with Strong an iPhone 14 Pro Max missed 120 ms of every second of a fling, with
Edge blur off 3. And a cover that came to a strip or left it was an update of SwiftUI. Now a picture stands for every cover without the focus,
anywhere in the row, and Core Animation moves it:

- While the player has rested for a second, `DissolveStudio` takes one picture of each cover as it looks without the focus (`DissolveLook`,
  `DissolveCamera`; the covers nearest to those in view first) and makes its strong blurs, which are small. The weak ones, as large as the cover, are
  made for the covers within two places of an end of the row, never in a fast scroll (`RowSpots.fast`). σ grows by a quarter from one blur to the
  next (`DissolveLevels`). All of it off the main thread, at utility priority.
- In a strip a cover is a row of bands that stand still in the viewport (`DissolveSlices`), each with the picture of its σ, clipped to a
  rectangle; between the strips it is the sharp picture. Every frame of a scroll only moves layers (`ScrollSpot.move`).
- While the row moves, SwiftUI hears nothing of it and the shader never runs. What came into view is told once the row has stood for 200 ms
  (`ScrollSpot.seen`, `RowSpots.stand`).
- The cover itself shows with the focus, with a context menu open, while its artwork loads and until its picture is taken. Resting in a strip it has the
  shader's mirror; moving through one it only fades.
- Art that plays goes onto the picture: the cover's own player hands its frames over (`ScrollSpot.sink`), `ArtPainter` gives them the cover's tone and
  shape off the main thread, and in a strip dissolves them, 10 times a second at most (`DissolveArt.metal`). While the row moves the player stands.
- A badge and corner marks are glass, which needs the real picture under it: they lie over the picture in a graph of their own (`GlassLid`). While the
  row moves, and in a strip, the same signs stand on the picture as flat plates.
- A movement begins and ends on layers alone (`ScrollSpot.stir`, `settle`): no cover is drawn for it. An open menu and the overview are told to the
  covers in view by their spots (`RowSpots.tell`).
- All blurs together stay under 128 MB: the weak ones away from the ends go first. A memory warning drops them all. A cover without its blurs passes the
  strips as its sharp picture. With the library itself, as a stream starts, all pictures go.

`DissolveSlicesTests` lets Core Animation composite the bands and compares them with the shader in the strips, both strengths at 2x and 3x: under 0.3 levels
of 255 apart on average, 99.9 % of the values by less than 6. `HomeFlingTests` flings over 64 covers, every third animated: from the first
frame on and where the row rests no cover is drawn and the shader does not run, and in flight no blur is made.

Every pass of `delosEdgeDissolve` is built by `EdgeDissolve.shader`, so no call disagrees with the Metal function's
arguments. An item outside the strips gets no layer, and a layer
is drawn again only when its content changes (a scroll, an animation), not at rest. Off, Low Power Mode and reduced motion
(the profile's Animations or the system's Reduce Motion) draw the plain fade (`EdgeDissolve.sigma`). Apple TV dissolves and
offers the Edge blur row as the iPad does: Android's TV keeps the plain fade because its boxes are slow, an Apple TV is not
(owner, 2026-12-16). The exception is Apple TV (`LightLook.on`): its edges only fade and
the row is away. With the blur and the glass off its library row went from 28 to 50 fps (interface test, DELOS-apple#93; the
two were not measured apart). Its animated covers also hold
their frame through a run of fast focus steps (`AnimatedPlayback.held`).

## Strings

User-visible text comes from DELOS for Android's string resources, so both apps say the same thing in the same ten
languages. `tools/l10n/keys.txt` lists the names the Apple app uses; `tools/l10n/import_android.py <Android checkout>`
copies them with every translation into `DelosUI/Resources/Localizable.xcstrings` (placeholders converted to Apple's
format, plurals as plural variations, item i of a string array as `<array>_<i>`); a listed name Android no longer has
keeps its current catalog entry. Swift reads them with `L("name")`; `tools/l10n/check_usage.py` (part of
`tools/test.sh`) fails when a looked-up name is missing (a literal in the name argument of `L`, `LPlural` or of a helper
that passes its parameter on to them, both sides of a conditional; an interpolated name must match some entry), when a
catalog entry is listed in neither `keys.txt` nor `apple_only.json` (the next import would drop it), when an entry of
either catalog lacks a language, or when a text names DELOS for Android's platform (Android, Snapdragon, SGSR,
MediaCodec, Vulkan): such a text gets a platform-neutral sibling on the Android side, which the Apple app lists instead.
`App/Shared/InfoPlist.xcstrings` gives the app bundle the same ten languages (without it iOS shows the package's strings
in English only) and holds the Info.plist's system texts (the local network prompt, the Mac's copyright line), written
there since Android has no such texts.

## The streaming core

### C sources

The C code comes from submodules: `ThirdParty/delos-common-c` (the DELOS core, shared with DELOS for Android,
with its own submodules `enet` and `nanors`) and `ThirdParty/opus` (libopus at a release tag). SwiftPM builds only
files inside the package directory, so each C target directory holds a relative symlink to its submodule:

| Target | Symlink | Built files | Settings |
|---|---|---|---|
| `CDelosCommon` | `Sources/CDelosCommon/core` → `ThirdParty/delos-common-c` | `src/*.c`, the Unix files of `enet`, `nanors/rs.c` and `oblas_*`, as in the core's `CMakeLists.txt`; plus `DelosLog.c` | `HAS_SOCKLEN_T`, `__APPLE_USE_RFC_3542`; `NDEBUG`, or `LC_DEBUG` when `DELOS_CORE_CHECKS=1` is in the environment; `LC_INPUT_DIAGNOSTICS` in debug; `-O2`; OpenSSL from `OpenSSL-Package` |
| `COpus` | `Sources/COpus/opus` → `ThirdParty/opus` | the lists of `opus_sources.mk`, `celt_sources.mk` and `silk_sources.mk` for a floating-point build | `config/config.h` replaces the generated configuration; NEON intrinsics are presumed on arm64 (`neon/` compiles the NEON files on arm64 only, because SwiftPM cannot select files by architecture) |
| `CDataChannel`, `CJuice`, `CSrtp`, `CUsrsctp` | `Sources/<target>/…` → `ThirdParty/libdatachannel` and its `deps` | the lists of their `CMakeLists.txt`, without WebSocket | only for an XBOX stream ([XBOX.md](XBOX.md)); `Sources/CSrtp/config/config.h` replaces the generated configuration; `CUsrsctp` is built without Clang modules, because its `struct inpcb` stands beside the system's |
| `CDelosXbox` | none: `Sources/CDelosXbox/core` holds DELOS for Android's `xbox-transport` files byte for byte (`tools/xbox/check_core.py`) | `xs_*.c`, `xs_transport_ldc.cpp` | `-O2` |

`include/` of each target has the umbrella header of its Clang module. The C written for DELOS beside `CDelosXbox` is `DelosLog.c`:
the core logs through a variadic callback, which Swift cannot define, so it formats the message and hands a plain
string to Swift. Apple's toolchain warns about 64-to-32-bit conversions in the third-party code; the targets switch
that warning off instead of changing the submodules.

### Swift wrapper

`StreamConfiguration` and `ServerInformation` map to the core's `STREAM_CONFIGURATION` and `SERVER_INFORMATION`; the
bit sets `VideoFormats`, `ServerCodecModes` and `EncryptionFlags` carry the core's constants, and the PyroWave fields
are carried for parity with Android but unused. `StreamSession` (an actor) runs one connection: `start` runs the
blocking `LiStartConnection` on its own thread and throws `StreamError` with the failing stage, `stop` runs
`LiStopConnection`, and `events` is an `AsyncStream` of stage progress, connection status, termination, rumble, LEDs,
motion and trigger requests. Video decode units and audio packets go to `Sendable` sinks (`VideoDecodeUnitSink`,
`AudioSampleSink`); a `DecodeUnit` is non-copyable and borrowed, so the core's memory cannot outlive the call. Input
(`sendController`, mouse, keyboard, text, scroll, touch) and the RTP packet counters are `nonisolated` and call the
core directly. `estimatedRoundTrip` is isolated to the session and answers only while the stream runs: the core's
round-trip read locks a mutex that `LiStopConnection` destroys, and `stop` leaves the running state before it starts
the core's teardown.

`stop` returns once the core is released, so the next session can start at once. During `start` it interrupts the
attempt and waits for it to unwind; a second `stop` waits for the first. `LiStartConnection` clears the core's
interrupted flag before its first stage, so an interruption that comes before that is kept in the session's
`CoreContext`: the start thread does not call the core at all when it is already interrupted, and the first stage
report interrupts the core again.

The core keeps its connection in global state and its callbacks get no context pointer. So one global `CoreContext`
(`CoreBridge`, behind a `Mutex`) connects the callbacks to the session that holds the core; a second session cannot
start while one is active. The callbacks run on the core's threads.

`OpusMultistreamDecoder` (DelosMedia) decodes the host's multistream packets to interleaved float samples and conceals
lost packets.

## The host layer (DelosHost)

`DelosHost` speaks the GameStream HTTP protocol of Sunshine, Apollo, Vibepollo and GeForce Experience. It holds no
state: `DelosData` stores `HostRecord` values, and the screens call `HostClient`.

| Part | Type | What it does |
|---|---|---|
| Discovery | `HostDiscovery` | `NWBrowser` for `_nvstream._tcp`; each service is resolved by a short TCP connection to it; events as an `AsyncStream` |
| Typed address | `HostAddress.parse` | IPv4, IPv6 with or without brackets, host names, optional port; the contract table of DELOS for Android (`PcSetupTest`) |
| Requests | `HostClient` | `serverinfo`, `applist`, `appasset`, `launch`, `resume`, `cancel`, `unpair`, pairing; XML read with `XMLParser` |
| Transport | `HTTPTransport` | One HTTP/1.1 GET per Network.framework connection; HTTPS with the pin and the client certificate |
| Pairing | `HostClient.pair` | The PIN handshake of `PairingManager`: AES-128-ECB (CommonCrypto), SHA-256 from server generation 7 and SHA-1 before (CryptoKit), RSA signatures (`SecKey`) |
| Identity | `ClientIdentity`, `ClientIdentityStore` | RSA 2048 key and a self-signed X.509 certificate made on the device, kept in the Keychain |
| Stored host | `HostRecord` | What is known about a host, and the rule for updating it from an answer |
| Wake-on-LAN | `WakeOnLan` | The magic packet to every known address and the broadcast address |

Network.framework instead of URLSession: the pin is a TLS verify block that replaces the system's evaluation
completely, the client certificate is a TLS option, and plain HTTP to a PC by address or name needs no App Transport
Security exception.

### Security rules

These are the findings S-02, S-06 and S-07 of the security review of DELOS for Android, built in from the start.

- **Exclusive pin (S-07).** Pairing pins the certificate the host sent. HTTPS to that host accepts this certificate,
  byte for byte, and nothing else: no system trust store, no host name check. HTTPS is used only with a pin.
- **Unverified answers (S-06).** For a paired host, `serverinfo` goes over HTTPS. If the host shows another
  certificate or no longer knows the client (401), the answer is fetched over plain HTTP and marked `plainHTTP`.
  `HostRecord.updated(with:)` then changes only reachability (online, the address that answered,
  `lastReplyVerified = false`); name, addresses, MAC, ports and the pin stay. Before pairing nothing can be verified,
  so plain answers fill the record; the pin is only ever set by `paired(with:)`. An answer with another `uniqueid`
  is rejected.
- **Every address is asked (`parallelPollPc` of DELOS for Android).** `HostStore.refresh` asks a PC at once on the local network, at
  the typed address, over the internet and where it answered last. The first of them in this order wins; an answer waits 500 ms for
  one from a better address (Android waits for its time-out, in a poll of its own). An answer of another PC does not count, one that
  did not prove itself only when no address gives a proven one.
- **Host ids (S-02).** A `uniqueid` must be 1 to 64 ASCII letters, digits or hyphens; otherwise the answer is rejected.

### Client identity

`ClientIdentity.generate()` makes an RSA 2048 key (`SecKeyCreateRandomKey`) and a self-signed X.509 v3 certificate
(common name `NVIDIA GameStream Client`, SHA-256 with RSA, valid 20 years, no extensions, as Moonlight makes it). The
certificate is encoded by a small DER writer in the module; no third-party code is used. TLS needs a `SecIdentity`,
which the Security framework only gives for keys in a keychain or from PKCS #12, so the key and certificate are packed
into a PKCS #12 container in memory (PBES2 with AES-256-CBC, HMAC-SHA256 MAC, random throwaway password) and imported
with `kSecImportToMemoryOnly`.

`ClientIdentityStore` keeps the key (PKCS #1), the certificate and the 16-digit client id as one property-list item:
a generic password of the data protection keychain, service `io.github.meitoncz.delos.client-identity`, accessible
after first unlock, this device only (not in backups, not synchronized). An item that cannot be decoded is replaced
by a new identity; a keychain that cannot be read is an error, never "no identity".

### Launch

`launch` and `resume` build the query of `NvHTTP.launchApp` of DELOS for Android, including the quirks for GeForce
Experience. The value of `LiGetLaunchUrlQueryParameters()` from the streaming core is passed in by the caller.

### Info.plist

`NSLocalNetworkUsageDescription` comes from `INFOPLIST_KEY_NSLocalNetworkUsageDescription` in `Config/Shared.xcconfig`.
`NSBonjourServices` is an array, which `INFOPLIST_KEY_*` settings cannot express, and `CADisableMinimumFrameDurationOnPhone`
has no such setting; both are in `Config/Info.plist`, which Xcode merges with the generated keys (`INFOPLIST_FILE` next to
`GENERATE_INFOPLIST_FILE = YES`). So are the `art` URL scheme (`CFBundleURLTypes`) and the `.art` shortcut file
(`CFBundleDocumentTypes` with the imported type `io.github.meitoncz.delos.art`, opened in place), and `DelosAppGroup`, the
Top Shelf's App Group (`DELOS_APP_GROUP`). The Top Shelf extension has its own `Config/TopShelf-Info.plist` (extension point
`com.apple.tv-top-shelf`) and `Config/TopShelf.xcconfig`; both targets take their version from `Config/Version.xcconfig`.

## The interface test

**Full test** there (`InterfaceTest.startFull`), is what a tester is asked for: it runs this test and, when it finished, arms
the [stream test](#stream-test) for the next PC stream, so one report holds both. Ended early, it arms nothing. The two tests' lines
together can be longer than what else fits a report (128 KiB), so `ReportUploader.fit` leaves their lines out last.

Testers report that the interface is slow on their Apple TV (DELOS-apple#93) and DELOS has none to measure on, so every build, Release
too, can measure itself: Settings → About → Diagnostics → **Interface test**. It walks through the real screens for about three minutes with
the user's own library and settings and writes what every step cost into the diagnostic log; the tester then sends the log with Report a
problem. Any press ends it. It needs **Keep diagnostic logs** on (a toast says so).

| Part (`DelosUI`) | Role |
|---|---|
| `InterfaceTestPlan` | The steps, the presses it has (`InterfaceTestPress`) and where each is allowed (`InterfaceTestGuard`) |
| `InterfaceTest` | Drives the shell, holds everything back that would leave a trace, puts it all back; on `ShellActions.interfaceTest` |
| `InterfaceTestMeter`, `InterfaceTestGlass` | The measuring; both exist only while a test runs |
| `InterfaceTestSignals` | What the app tells the test: images decoded, a list built, Game info landed. Without a test each call is one read of a flag |
| `InterfaceTestFigures`, `InterfaceTestLog` | The arithmetic and the lines |
| `StreamMenuPreview` | The real stream menu over a synthetic moving picture (screen `streamMenuPreview`), with a controller that is never started |

**Entry point.** `await actions.interfaceTest.run() -> InterfaceTest.Outcome` (`.finished`, `.stopped(reason)`, `.refused(reason)`) returns once
the screens are back as they were, so a test of everything can run it and then go on to a stream; `start()` is the row's, with the toasts.

### What it can and cannot do

The commands go through `ShellRouter.route`, as a remote's do. On Apple TV the focus is then moved by the model, not by the system's focus
engine: the engine's own search for the next item is not in the figures.

- **It cannot activate.** `InterfaceTestPress` has no accept, no side menu and no mute, so no game, stream, choice, text or dialog button can
  be reached. `InterfaceTestGuard` is asked before every press about what is open: Left and Right are refused on settings rows, popovers and
  a stream menu's page (they change values), R1 and Y are Settings' only, and nothing at all is pressed over the problem or update card, the
  side menu, a text field, a toast with an action or a screen that is not in the plan. A refused press ends its step with a line.
- **Nothing is sent to a PC.** `HostStore.holdsRequests`: no refresh, game list, box art or discovery while it runs; the libraries kept on
  disk are walked. The library opens without the portal, which would ask the PC. Missing SteamGridDB covers and game information load as
  when browsing.
- **Nothing is written.** First-use hints do not come up or count (`FirstUseHintHost.held`, `StreamFirstUseHints.held`), the problem card
  waits, Settings neither starts its GPU measurement nor turns off a DELOS Pearl or DELOS Tide that does not fit. The settings tab, the
  focused game and an open Game info are remembered and given back.
- **Any press ends it** (`Layers.userPress`): controllers, keys, the remote's buttons, taps and clicks ask it before anything else gets
  them; on Apple TV, where the focus engine takes the directions, the window listens for presses and swipes too (`InterfaceTestPresses`).
  The press does nothing more, nor does what follows within 0.5 s. So does leaving the app or opening a link. However it ends,
  `Navigator.restore` puts the same screens back with their focus, in Settings or on Debug info the test's row, and every override is off.
- The screen saver waits, as during a stream; the background GPU benchmark waits for the end.

### The steps

A step runs in one to three rounds. The first round is `cold` (views, images and shaders are made), the later ones together `warm`.

| `step=` | What happens |
|---|---|
| `start.move`, `.home_open`, `.home_close` | The start screen with the profile and the PCs; the library opens and closes |
| `home_rest.rest` | The library untouched for 10 s: only the ambient motion |
| `row_slow.move`, `row_fast.move` | The library's row, a step every 400 ms and every 100 ms, both ways |
| `library.scroll` | The row held to its end and back (at most 30 games; the library is one row, it has no grid) |
| `navigation.move` | Up into the top navigation and down again |
| `game_info.open`, `.move`, `.close` | Game info of the first game that has it, down its page and back up |
| `context_menu.open`, `.move`, `.close` | The focused game's menu |
| `settings.open`, `.close` | Settings from the library |
| `tabs.next` | Every tab in turn |
| `list.scroll` | The longest tab's list held down and up (at most 30 rows) |
| `row_popup.open`, `.close` | The first row with a list of values or a slider |
| `search.open`, `.move`, `.close` | Settings' search |
| `stream_menu.open`, `.move`, `.page_open`, `.page_move`, `.page_close`, `.close` | The stream menu over the moving picture and its Statistics page |

A step that cannot run says why: `step=game_info skipped: no game with Game info near the start of the library`. Before every round the
step's screen is brought back if the round before left another, and what an opening opened is looked for before Back closes it.

**The second round** takes the four steps that missed the most time and repeats each once as it is (`off=nothing`) and once with one costly
thing off, through overrides in memory (`InterfaceTest.off`), each to a look the app has anyway:

| `off=` | What is off |
|---|---|
| `ambient` | The animated background stands still (`AmbientMetalBackground.paused`) |
| `glass` | Every glass surface is its flat plate (`glassFlat`), nothing under a layer or the stream menu blurs, the lists' edges fade without blur (`edgeBlur` 0) |
| `artwork` | Covers, logos and game backgrounds are still, the game background does not tilt (`ShellArtCover`, reduced motion's hero) |
| `scale` | The interface is drawn at 1x (`displayScale`); iPhone and iPad only: Apple TV draws at 1x already (`TVInterfaceScale`), the Mac's scale is the system's |

In the light look `ambient` and `glass` are not compared: neither is there to be switched off.

At the end the GPU benchmark measures DELOS Pearl and DELOS Tide at the profile's stream size once (`GpuBenchmark.run`); the result goes
into the log only, `GpuFitStore` keeps what it had.

### Reading the log

`grep "\[interface test\]"` finds all of it. A run stays under 25 KB with its times and tags (`InterfaceTestLog.limit`), so it fits into the
128 KiB of a report beside a stream test's lines. First come `start` (version, build, model, system, chip), `output` (the screen's mode, the
window, `drawn_at` the interface's scale, the interface's frame rate, Low Power Mode, heat), `look` (the profile's appearance, `glass=liquid` or
`plate` before system 26 and on Apple TV, `light_look`, `plain_covers`, the video renderer choice) and `library` (its size), then a line for every part of a step:

    step=settings.open | cold s=1.2 fps=26.7 low1=2.3 max=440ms hitch=9/671ms(553.6ms/s) app=4/310ms first=447ms end=1355ms busy=76% block=265ms cpu=89% mem=147MB bg_gpu=0.07ms long=2 at=462ms screen=home>settings main=401ms list(46rows) | warm s=2.4 ...

| Field | Meaning |
|---|---|
| `s` | Seconds measured |
| `fps`, `low1`, `max` | Average rate, the rate of the slowest 1 % of the frames, the longest frame. The interface aims at 60 (48 on a 144 Hz display) |
| `hitch=n/ms(ms/s)` | Frames that missed at least one refresh, the time they were late together, and that per second measured. Per second is what steps are compared by; Apple calls under 5 ms/s good and over 10 bad |
| `app=n/ms` | The same counted by the app's own display link: what the main thread missed. Only where the system tells what the screen showed; without it `hitch` itself is the display link's |
| `first` | From the command to the first frame with its change (the median of the part's commands), one refresh more or less. Missing: no frame came before the part was over |
| `end` | From the last command to the end of its animation: Game info's own signal; for a menu, screen or tab the motion's designed length after its first frame, or later when the focused item still moved; for a move the focused item standing still |
| `busy`, `block` | The main run loop's share of the time at work, and its longest single turn |
| `cpu`, `mem`, `heat` | The process's CPU time (100 % is one core), its memory, and the thermal state when it is not nominal |
| `bg_gpu`, `bg_scale` | The median GPU time of a frame of the animated background, DELOS's only Metal pass in the interface (in `stream_menu`, the moving picture), and, when under 1, its share of the resolution (`AmbientResolution`) |
| `long=n` | Frames over 100 ms. Of the longest (`max`): `at` when it came, `screen` (`from>to` while it changed), `main` the main thread's work in it, and what went on: `images(3,90ms)` decoded or rendered, `list(46rows)` built, `main_busy`, or `main_free` when the main thread waited |

Then `compare` lines (a step as it is, then each with `off=` and its `change:`; a hitch change below zero is what the effect costs), `gpu`
(`now=` and `kept=`: ms of DELOS Pearl, DELOS Tide's first and further steps and the presentation) and three `verdict` lines: the whole
run (`smooth`, `noticeable`, `bad`), the three worst parts, and the average cost of each effect. The last line is `end finished` or
`end stopped: <why>`; a stopped run keeps what it had measured.

**Where the time went.** `app` near `hitch` with a high `busy`: the app's own work on the main thread (building views, `list`, `images`).
`hitch` well above `app`: the app was in time and the GPU or the system's render server was not (blending, blur, Liquid Glass at 4K); the
`glass` and `ambient` comparisons then say which. Cold bad and warm good: work that is done once and could be done earlier. Each comparison
is one round, so compare a change with how far the `off=nothing` round is from the same step's first-round line: a smaller one is noise.

**What cannot be seen.** No public API gives the render server's time or its share of the GPU. What it misses is seen from outside: the test
puts a transparent 2 x 2 pixel Metal layer into the window and asks when each of its frames was on the screen
(`MTLDrawable.presentedTime`); it is composited with everything else. That keeps the render server at 60 frames a second also where nothing
moves, a cost of its own (one empty pass a frame). An animation Core Animation plays by itself goes on while the main thread hangs, but such a
hang counts as a hitch. A simulator has no presentation times, and its figures say nothing about a device.

Verified: `InterfaceTestPlanTests`, `InterfaceTestFiguresTests`, `InterfaceTestLogTests` (the presses, the arithmetic, the size, the report's
scrubber keeps every line) and `InterfaceTestWalkTests` (the whole walk through the real shell, a press in the middle, no library); a full
run and the remote's presses in the tvOS 27.2 simulator (`-DelosDemo YES -DelosScreen debuginfo -DelosDemoCommands "w6 interface-test"`). Not
verified: any device, and with it the presentation times and the figures themselves.

## Verification

- `swift test` in `Packages/DelosKit`: colors against an independent HSL implementation, focus geometry and model,
  stage scaling, controller stick and key mapping, the profile store (create, rename, avatar, switch, delete, lenient
  reading, the first run), the navigator's back stack, the avatar set (every WebP decodes through ImageIO, the badge
  colors), the plural of "Signed in on this …", the background lights and saturations against the Kotlin formulas,
  and that every background shader is in the Metal library; the stream configuration and server information against the C
  structures, the audio, video format and codec bits against the protocol values, the C callbacks against events and
  sinks, input without a stream, a start against a closed local port (fails in the RTSP handshake with
  `ECONNREFUSED` after the core's 10-second retry), `stop()` and task cancellation during that retry (the start ends
  within a second; `stop()` returns with the core released), a task cancelled before the start (ends at once), no
  round-trip read without a running stream, an invalid configuration, Opus encode → decode of stereo sweeps (2.5 ms
  delay, both channels above 15 dB SNR), packet loss concealment, 5.1 layout, 5.1 and 7.1 encode → decode with one tone
  per channel (each above 10 dB against its own input, below 0 dB against its neighbour's), invalid layouts and packets.
  Offline `AVAudioEngine` rendering of the stream's 5.1 format: mixed down on stereo, and on a six-channel output in
  HDMI's order every channel on the speaker of its label.
- `xcodebuild -scheme DelosCore` and `-scheme DelosMedia` for `generic/platform=iOS`, `tvOS`, `macOS` and the iOS and
  tvOS simulators.
- `swift test`, host layer (`Tests/DelosHostTests`), against a fake host on the loopback interface (Network.framework
  listeners, HTTPS with a generated identity that requires a client certificate): `serverinfo` and `applist` parsing
  with the documents of DELOS for Android's tests (Sunshine, Apollo, GeForce Experience in UTF-16), the full pairing
  against an independent implementation of the host side (correct PIN, wrong PIN, forged signature, another client
  pairing, refusals at every step, SHA-1 hosts, Apollo passphrase), pin accepted and rejected, the HTTP fallback,
  invalid host ids, the `HostRecord` update rule, the typed-address table, the Wake-on-LAN packet and its delivery to
  a loopback UDP port, Bonjour discovery of a service published on the Mac (private service type), time-outs and
  cancellation. The same tests pass in the iOS simulator (`xcodebuild test -scheme DelosKit-Package`).
- The generated certificate and PKCS #12 container were checked once with OpenSSL (`x509 -text`, `verify`,
  `pkcs12 -info`, `rsa -check`).
- The built app's `Info.plist` contains `NSLocalNetworkUsageDescription` and `NSBonjourServices` (`plutil -p`).
- A throwaway build of the app in an iOS 27.2 simulator (2026-11-16): `KeychainStorage` stored, reloaded and deleted
  the identity (package tests cannot reach the keychain: they lack the entitlement, error -34018); `HostDiscovery`
  found a real Sunshine PC on the network, and its `serverinfo` was read over plain HTTP. Nothing was paired or
  launched.
- `sh tools/sim.sh iphone|ipad|tv`: the start screen in the simulators. The boot, create-profile, start and profile
  screens were looked at in the iPhone, iPad and Apple TV simulators (in Czech).
- DelosMediaTests decode the first frame of an H.264, an HEVC and an 8-bit and a 10-bit AV1 stream with VideoToolbox on
  the Mac (AV1 is skipped where the Mac has no hardware AV1 decoder; the M6 used on 2026-11-16 has one).
- The start screen in Czech in the iPhone simulator (`-AppleLanguages (cs)`).
- Every background in the iPhone simulator (dark theme; Contour, Nebula and Aurora also light), compared with the
  Android code; Nebula, Lava and Orbit also against a NumPy reimplementation of their AGSL at the same clock.
- `python3 -m unittest discover -s tools/l10n`: placeholder and escape conversion, string arrays, the usage check.
- The Metal renderer without a display (`swift test`, `MetalReplayTests`, `MetalRenderingTests`, `FrameQueueTests`,
  `ColorConversionTests`, `RendererStatisticsTests`): the replay of the H.264, HEVC and AV1 fixtures at 120 fps with
  jitter through VideoToolbox and Metal on the Mac (AV1 where the Mac has hardware AV1), the queue against a virtual
  clock, the shader against the CPU conversion, and the comparison with the modelled display layer above.
- A throwaway harness in a fresh iPad Pro 13-inch (M5) simulator (iOS 27.2, 2026-11-17), removed with the simulator
  afterwards: the H.264 fixture's two pictures at 60 fps with `Task.sleep` jitter into `MetalRenderer` hosted by
  `VideoSurface`. The test pattern appeared aspect-fit on black (screenshot looked at), so the `CAMetalLayer`,
  `CAMetalDisplayLink` and the drawing work in a real window; the counters came back as designed (decoded = submitted,
  no late refreshes). The simulator's link ran at about 40 refreshes a second, below the stream's 60 fps, so its
  dropped frames and delay say nothing about a device.
- The stream screen without a PC (`swift test`): `StreamController` with a fake `StreamSteps` (stage lines and progress,
  the running stream, a launch failure, a failed stage, Try again, a lost connection and a graceful end, Disconnect,
  Quit app and a refused quit, leaving while connecting, who gets the controller commands), the failure texts against
  Android's rules, the PC's launch answers (470, 525, 599), the controller button flags, stick and trigger scaling,
  controller numbers, Home as Guide, the recorded buttons and their recording, the keyboard table, the trackpad and
  the swipe up, the decoder formats.
- Settings without a screen (`swift test`): `StreamSettings` read leniently and clamped, stored per profile, copied to
  a new profile and removed with it; the bitrate default following the resolution and frame rate; the resolution, frame
  rate and codec lists for several displays and decoders, the formats each codec offers, the replacement of values a
  device lacks; the stream plan with stored settings (display default, chosen resolution, bitrate, codec, audio on the
  PC, `sops` off); the rows' order, labels and help, stepping and wrapping, picking, the slider's grid and speed-up; the
  appearance rows (their tabs, every theme, palette, background and animation option with Android's labels, the palette
  dot, stepping, picking and storing per profile); the
  navigation between Settings and Profile, which screens have the navigation and the side menu, which commands repeat.
- A throwaway debug harness in the iPhone 18 Pro Max simulator (iOS 27.2, 2026-11-16), removed afterwards: the loader
  with a fake stage, the result overlay of a timed-out RTSP handshake, the stream menu, and the two H.264 test-pattern
  frames of `frames.h264` through `VideoSamples` into `DisplayLayerRenderer` and `VideoSurface` (the pattern shows,
  aspect fit on black). The built app's `Info.plist` contains `CADisableMinimumFrameDurationOnPhone` (`plutil -p`).
- The Mac app (macOS 27.2, arm64, 2026-11-16): `sh tools/mac.sh` builds it ad-hoc signed with the hardened runtime
  (`codesign -dvv`: `flags=0x10002(adhoc,runtime)`); without the library-validation exception the app aborts at launch
  loading `OpenSSL.framework` (the crash report says "different Team IDs"), with it the app starts. The first-run, start
  and Settings screens were looked at in the 1920 × 1080 window (a Czech system, and English with `-AppleLanguages`).
  Throwaway probes with the same entitlements and signing (a sandboxed ad-hoc command-line tool with an Info.plist):
  `NWBrowser` for `_nvstream._tcp` found the real PC, and generic-password items of the login keychain were added,
  read and deleted, while the data protection keychain fails there with -34018. `PointerLockTests`,
  `MenuKeyShortcutTests`, `KeyboardMenuTests`, `StreamShutdownTests` and `MacBatteryTests` (`swift test`): the lock
  rules, the parking point, the chord and the Escape hold with a recording sink, the termination hook with a leaver
  that never ends, the IOKit power source description.

- Readable colours and the smallest text (2026-12-24): before and after in an iPhone 18 Pro Max and an iPad Pro 11-inch simulator, and with
  `-DelosStage` in both windows of iPhone Duo: the stream menu over a white picture in German and Ukrainian, the statistics, Home, Game info,
  Settings, App settings, Artwork, the start screen and the side menu in the light theme.
- The Auto theme (2026-12-28): the system's mode switched while DELOS was in sight and while it was away, recorded and read frame by frame in an
  iPhone 18 Pro Max, an iPad Pro 11-inch and an Apple TV 4K simulator (iOS and tvOS 27.2); no frame showed the wrong theme.

### Not verified

- The Auto theme on a device, on systems before iOS and tvOS 27, with a real change of the Mac's mode, and coming back to a stream in Picture in
  Picture after a change; the frame rate of the cross-fade was not measured.
- Readable colours over a real stream and on Apple TV and the Mac: only the unit tests and the simulators above.
- The library filter and the compact home on a device, a controller and tvOS: the screens were looked at on an iPhone
  simulator with a debug-only fake PC (never committed) in `-DelosStage` windows, driven by launch arguments; Y, X, B and
  the focus in the sheet are covered by unit tests of the logic only. The metadata the chips are built from was a fake: the
  real service's genre and theme lists were not seen.
- Hiding games, the Artwork screen and App settings on a controller, the Siri Remote and a real PC (the simulator
  screens were looked at with a debug-only fake); SteamGridDB's real answers (style, score, author and date fields), choosing
  an image against the live service, and a stream that takes the app's overrides.
- Moving the focus with a real game controller on iPhone and iPad (the simulator has no controller); the logic is
  covered by the unit tests only.
- 120 fps on the iPad Pro M5 with the decoder on its own thread (issue #15), the `StreamPerf` lines of a real stream,
  the iPad's decode time and the receive thread's load with a real socket; the decoder's backlog limit (30 frames) on a
  real network.
- The Metal renderer on a real display (`-DelosRenderer metal`): `CAMetalDisplayLink` callbacks, the GPU end times against
  the refresh times (`lateRefreshes`), whether it makes the 120 fps stream on the iPad Pro M5 steadier than the
  display layer (issue #9: the replay is a model of the layer), the delay of the extra frame in Balanced, how the colours
  compare with the display layer's (the Metal layer is tagged BT.709; the chroma is sampled with bilinear filtering,
  without the chroma siting the display layer applies), the decode time and GPU cost of the Metal path at 4K 120 fps,
  `preferredFrameLatency` 2, the Metal renderer on the Apple TV and the Mac, the decoder's recovery after the app
  returns from the background.
- GPU cost of the backgrounds (the shaders and the canvas ones) on a device.
- How the sounds and haptics feel on a device.
- Remote Input against a real Apollo or Vibepollo host: that the stream stays, that it starts beside a running app and leaves it running, and
  the feel of controller, keyboard and trackpad while looking at the PC's own screen.
- A real stream: launch, resume and quit against a PC, start, video and audio with real data, input, rumble on a
  controller, the 120 Hz display path, latency and termination. The owner runs streams. Also untried: a mouse or trackpad
  on an iPad (the pointer lock, its refusal in Slide Over and Stage Manager, and `GCMouse`'s motion while locked), the
  keyboard, the swipe up, Home as Guide and the recorded buttons on a device, and the Details of the result overlay opened.
- libopus on x86_64 (Intel Macs and simulators) was only compiled; the tests ran on arm64, where the NEON paths are
  used.
- Pairing, the app list, box art, launch and quit against a real Sunshine, Apollo or Vibepollo host: the protocol is
  tested against the fake host only. The owner pairs the first real PC.
- The Wake-on-LAN broadcast (a BSD socket, as Network.framework cannot broadcast); on iOS it needs the multicast
  networking entitlement, which the app does not have yet, so only the unicast packets go out there.
- The Local Network permission prompt and Bonjour discovery on a device.
- Typing a profile name: the simulators were not driven by a keyboard, a controller or the Siri Remote, so the text
  field, B while typing and the tvOS keyboard were not tried.
- The Mac app against a real PC: a stream (video, audio, input, the 120 Hz display path), the feel of the locked
  pointer (speed, scrolling direction, the trackpad as `GCMouse`), the keyboard shortcut and Escape hold on a physical
  keyboard, controllers on the Mac, Command-Q and closing the window during a stream, full screen, a second display,
  and Wake-on-LAN and pairing from the sandbox. The window, the screens, the start of the sandboxed ad-hoc signed
  app and its discovery and keychain calls were tried (above), nothing that needs a PC or a keyboard. The battery
  was read only as far as the parsing of a power source description goes: the test Mac has no internal battery.

## Popovers of settings rows

A tap on the focused choice or slider row opens a popover (`RowPopover`, Android's `RowPicker`, issue #92): the stream menu's glass
card (`PopoverGlass`, with a real blur of what is behind it) with the shared caret (`CardCaret`, the same for the context menus, the
stream menu's popover and these; 60 x 24 stage px, exact numbers in Android's MENUS_AND_SETTINGS.md 3.1.1; the glass in the body only, see "Glass").
`RowPopoverLayout` (pure, tested) places it as Android does: vertically centered on the row and clamped inside the stage (24 px at
the sides and the bottom, 104 under the top), the caret on the card's left edge pointing left into the row, its tip 360 px from the
row's right edge (further left as far as the card needs to end 24 px before the stage's edge, at most to 120 px inside the row's left
end), the card to its right; only without room there it flips (caret on the right edge, tip 120 px inside the row's right edge, card to
the left), and when neither side has room it is narrowed. The options card is 560 px wide (the current value checked, a long list
scrolls); the slider card 1040 x 300 with 96 px ◀ ▶ buttons (a hold repeats after 380 ms every 55 ms, faster the longer it is held), a
96 px track and an 88 px field with the number (52) and unit (32) that opens the system keyboard (`SliderSpec.parse`: digits and one
separator, Mbit/s for the bitrate, rounded to the grid and clamped; text that is no number is dropped with the error cue). The
controller keeps its behavior: left and right step the row; in the open popover up, down and A work the options, left and right the
slider, B closes it. Not verified on a device: the look, the keyboard lifting the card, a hold on the buttons.

## Game rumble

`StreamSettings.rumble` stores `RumbleConfiguration` per profile. `StreamSettingsStore.didSave` notifies the active
stream; `StreamController.rumbleConfiguration` updates `GameInput` and its physical outputs immediately.
The Controls rows offer Original, Soft, Kick-start and Pulsing, rumble on/off, device fallback, forced device
vibration and 1–200% device strength. Interface haptics are independent.

`RumbleChannel` preserves eight-bit motor truncation, weighted single-motor mixing, immediate zero cancellation,
100 ms kick settling and fractional smoothing. `ControllerHaptics` uses CoreHaptics looping patterns for continuous
output and 20 ms on / 20 ms off pulses. Steady output and silence require no polling task; only kick/smoothing
transitions schedule a settling task. Disconnect and stream stop release motors and adaptive triggers. A pause (the
stream menu, picture in picture) only silences them (`ControllerHaptics.muted`): the host sends each level and each
trigger's effect once, so what the game holds then goes on after it.
Only player zero may use device vibration. Device fallback does not duplicate a supported controller's rumble
unless forced device vibration is enabled.

`AdaptiveTriggerEffect` decodes positional feedback (0x21), weapon (0x25), positional vibration (0x26), legacy
feedback/weapon (0x01/0x02), and off (0x00/0x05). The packet field reference is
[dualsensectl](https://github.com/nowrep/dualsensectl/blob/main/main.c).
GameController does not expose raw HID effects for bow, galloping or machine modes. Those requests stop the
affected trigger, set `adaptiveTriggerUnsupported`, and emit a diagnostic. CoreHaptics failures expose
`RumbleProblem.failed`; a failed pulse pattern retries plain amplitude.

Verification: `RumbleProfilesTests` covers shaping, mixing, timed settling, cancellation, device routing and packet
validation. `RumbleSettingsTests` covers persisted settings, legacy decoding and disabled dependencies.
Real controller motors, Taptic playback, adaptive-trigger feel and effects on media playback are not verified.

### Kishi haptics driver

iPadOS gives an app no way to write to a USB HID interface, so the iPad reaches the Razer Kishi V3 Pro / Pro XL's haptics
interface ("Razer HD Haptics Specifications") through DELOS's own DriverKit driver. The frames and device rules are the
same as on Android and the Mac ([Input during a stream](#input-during-a-stream), Rumble).

- **Target** `DELOSKishiDriver` (`Driver/`, `Config/KishiDriver.xcconfig`, `Config/KishiDriver-Info.plist`,
  `Config/KishiDriver.entitlements`): a DriverKit extension embedded only in the iPhone and iPad app
  (`DELOS.app/SystemExtensions`, bundle id `<app id>.kishidriver`). It runs on an iPad with an M-series chip, after the
  user turned it on in Settings → DELOS → Drivers, while a Kishi is plugged in; an iPhone runs no drivers.
- **Version**: a driver's `CFBundleVersion` is read as a kext version (first field at most four digits), so it is the
  marketing version (1.7.0), never the app's build number: 10700.x made driverkitd refuse the bundle ("Could not insert
  bundle", [Apple DTS](https://developer.apple.com/forums/thread/780345)).
- **Matching**: `IOUSBHostInterface` personalities for 1532:0728 interface 2 (the XL on an Apple host) and 1532:0724 /
  0729 interface 4, configuration 1, probe score 10000, so the driver takes that interface from Apple's generic HID driver;
  the gamepad interfaces stay with Apple's HID driver and GameController.
- **Driver** (`KishiDriver`): Start claims the interface and registers the service; the app's first connection opens the
  interrupt pipes. It writes only what passes `isStreamFrame` (the 64-byte report 2 with a 30 ms frame exactly as
  `RazerHaptics.report` builds it, one or two bands per channel, the length byte counting the frame's bytes; its
  connection info says "two bands"), queued with `AsyncIO` on the interrupt-out pipe: an interrupt pipe takes no timeout,
  so a blocking write to a pad that stops taking frames would never return. A rumbling frame that comes while the last
  one is still being written is dropped (`kIOReturnBusy`; the next one comes 30 ms later), a silent frame waits for that
  write, and a write pending for more than 100 ms (Android's write timeout) is aborted. A write that ends with an error
  (the abort, or the pad's STALL) halts the endpoint, which then refuses every write with `kUSBHostReturnPipeStalled`
  (0xe0005000); the next frame clears the halt first (`ClearStall` with CLEAR_FEATURE ENDPOINT_HALT) and logs it, so the
  rumble comes back without a replug (on an iPad the XL's endpoint stayed halted after the pad paused, 2026-12-13). The
  interrupt-in pipe's echoes count the answers. When an app connection closes while its own rumble plays, the driver
  sends the silent frame; it writes nothing else on its own.
- **Connection** (`KishiUserClient`, app side `KishiDriverLink` through the `CDelosIOKit` shim): methods info, send and
  counters. The app needs `com.apple.developer.driverkit.communicates-with-drivers`.
- **App**: `KishiDriverHaptics` opens the connection when a Kishi's rumble asks for it (the driver starts with the plug,
  which can come after GameController announces the pad; a failed open is tried again at most once a second) and closes
  it when the Kishi disconnects. `KishiDriverOutput` runs the `RazerHapticsStream` with a 30 ms dispatch timer; its log
  lines for a pad that stops answering and answers again carry the driver's counters and what the sends returned.
  `KishiDriverHint` asks for the notice (`kishi_driver_hint`, a toast whose action opens DELOS's page in Settings) once
  per launch when a Kishi connects and the driver is not running 3 seconds later (`KishiDriverNotice`, iPad only).
  Debug info → Controllers shows the driver's state, what it found on the pad, its counters, and a one-second test.

Verification: `RazerHapticsTests` covers the Kishi names, `KishiDriverHintTests` the notice. On an iPad Pro 13" (M5,
iPadOS 27.2.1) with a Kishi V3 Pro XL (2026-12-13): the driver loads, takes the haptics interface and passes frames, the
pad echoes each one and vibrates, also right after it is plugged in.

### Kishi Sensa HD haptics

A game's DualSense haptics play on a Razer Kishi V3 Pro XL as their waveform, not as two rumble levels
([DELOS-android#284](https://github.com/DELOS-STREAM/DELOS-android/issues/284)): from a PS5, and from a Vibepollo PC that
sends them. Built on Apple first by the owner's decision, as pure logic (`SensaAnalyser`, `RazerHaptics`) that ports 1:1
to Android. The Kishi V3 Pro keeps two-level rumble until its own actuators are measured (`RazerHaptics.hasSensa`).

**Route.** `PSStream` reports every haptics unit as it came (`psStreamHapticsWaveform`: signed 16-bit stereo PCM, 6 kHz,
90 frames per 15 ms) next to the levels `PSHaptics` reduces it to (`psStreamHapticsRumble`); the stream events
`hapticsWaveform` and `hapticsRumble` carry them to `GameInput`. A pad whose `ControllerHaptics.playsWaveform` (a Kishi V3
Pro XL whose haptics are open, rumble on) gets the units and skips the levels; every other pad plays the levels as before.
Classic motor commands stay plain rumble. The Mac (`KishiHIDHaptics`) and the iPad (`KishiDriverHaptics` →
`KishiDriverOutput`) hand the units to their `RazerHapticsStream` (`playWaveform`), which owns a `SensaAnalyser` and
asks it for each 30 ms frame on its tick, under its lock. On a console stream with a Kishi V3 Pro XL connected, the Rumble
feel row is left out of the PlayStation settings (`ConsoleRows.sensa`) and of the stream menu,
since the presets do not shape the waveform; the controller rumble strength stays, and so does the pad's own strength
(Razer button with L1/R1). PC streams keep the presets: their rumble is two levels on every pad.

**PC (Vibepollo).** The core (`delos-common-c`, `ControllerHaptics.h`, the pin Android uses) takes Vibepollo's control
message 0x5601: a game's DualSense actuator PCM, 48 kHz signed 16-bit stereo, up to 240 frames every 5 ms. `CoreBridge`
sets the `controllerHaptics` callback (which adds `ML_FF_HAPTICS_PCM` to the connection) and emits each message as
`hapticsWaveform` at 48 kHz; `SensaAnalyser.feed(_:sampleRate:)` low-passes it at 2.4 kHz (two second-order filters) and
keeps every 8th sample, then plays it as a console's units. A Kishi V3 Pro XL's arrival advertises
`ControllerCapabilities.hapticsPCM` (`LI_CCAP_HAPTICS_PCM`, Android advertises it for a DualSense on USB): Vibepollo then
passes the PCM instead of reducing it to rumble, but only for a controller it emulates as a DualSense (its gamepad
setting, or a pad with motion that DELOS reports as of unknown type, `PadArrival.reportedType`) and only for a game that
writes DualSense haptics. Everything else keeps the PC's two rumble levels, which still play whenever the waveform's
frame is silent.

**What the frame fields do** (measured on the XL with a microphone, Mac, 2026-12-13):

| Field | Meaning |
|---|---|
| Four amplitude/frequency pairs per channel | four keyframes 7.5 ms apart within the 30 ms frame: an envelope and a pitch, not four simultaneous tones |
| Frequency index (7 bits) | linear: Hz = 29.49 + 2.912 × index (0 = 29.5 Hz, 127 = 399.3 Hz), both channels, 0.33 Hz rms over 118 points |
| Amplitude (6 bits) | follows the code from about 4 to 32; above about 40 only 1–4 dB more; below 4 nothing measurable |
| Channels | first = left grip, second = right grip, both wideband (no crosstalk felt) |
| More bands | a band followed by a 1 bit carries another band of four pairs, closed by a 0 bit: two bands of one channel play **at the same time** (303 + 59 Hz together, each within about 1–3 dB of its level alone, in either order, both channels; every frame echoed) |

**Analyser, per channel and 30 ms frame** (`SensaAnalyser`):

| Step | What |
|---|---|
| Envelope | RMS of each 7.5 ms quarter (45 samples at 6 kHz) of the full-band signal; full level = RMS 9 000 |
| Frequency | the last 60 ms, low-passed at 450 Hz and kept at 1.5 kHz (every 4th sample), through 32 Goertzel filters from 35 to 400 Hz on a Hann window, refined between neighbours; another frequency replaces the current one only when 1.5 × as strong; a frame whose energy is mostly above 400 Hz plays at the channel's strongest high point (about 300 Hz) |
| Onset | a quarter 3 × louder than the last 120 ms and than the quarter before (and at least 3 % of full level) plays twice as strong at the channel's strongest low point (left 50 Hz, right 100 Hz): a 7.5 ms kick |
| Strength and gate | × the controller rumble strength (Settings, 0–100 %); under 1 % of full level is silence |
| Response correction | × the per-frequency gain of `SensaResponse` (below) |
| Curve | level^0.6 (faint effects are felt), then 0 < level ≤ 0.85 → codes 4–40 and the top 15 % → 40–63 (`RazerHaptics.amplitudeCode`) |
| Late units | quarters without samples hold the last level, × 0.7 each, for at most 60 ms; more than 45 ms of waiting units is dropped, oldest first |
| Deep body (second band) | a level from the content below 90 Hz (4th-order low-pass, × 1.4), at least half the detail's level, falling by at most × 0.8 per quarter; at the low content's own pitch (35–95 Hz Goertzel bank) when it holds at least 10 % of the frame's energy, else at the channel's strongest point within 40–90 Hz (left 50 Hz, right 65 Hz); it fades and ends with the held detail when units stop. The owner found v1's detail right and missed the deep vibrations: the body adds them under the detail without replacing it |

**Response table** (`SensaResponse.microphone`, dB relative to each channel's strongest point, interpolated in dB over log
frequency, held beyond the ends). A smoothed first guess from the microphone sweep: sound overstates the high end, so only
half of each difference is corrected (weight 0.5) and at most × 2. A table measured by feel (the owner comparing pairs
of frequencies) replaces it whole with weight 1; the analyser takes it as data.

| Hz | 35 | 50 | 65 | 80 | 100 | 130 | 170 | 220 | 300 | 400 |
|---|---|---|---|---|---|---|---|---|---|---|
| Left dB | −10 | −1.5 | −4.5 | −2 | −5 | −3.5 | −14 | −21 | −9.5 | −20 |
| Right dB | −10 | −5 | −3 | −4 | −1 | −4 | −16 | −12 | −1.5 | −16.5 |

35 Hz was at the room's noise and is a guess.

**Device rules** stay those of `RazerHapticsStream`: only stream frames (duration 30, per channel the detail band and the
body band, no transients), one frame every 30 ms while the waveform's frame or the levels vibrate, the silent frame when
both stop, nothing while idle (silent units send nothing), and the echo watchdog. A waveform plays instead of the levels
while its frame vibrates; level frames and the silent frame keep one band. The iPad's driver accepts exactly one or two
bands per channel.

Verification: `SensaAnalyserTests` (sines at known Hz give their index, the envelope per keyframe, pulses, onsets,
silence and faint noise gated, the fade after the last unit, strength scaling, every frame passing the driver's
`isStreamFrame` rules, the stream starting and stopping with one silent frame). On the Mac with the XL and a microphone
at the pad (2026-12-13): synthetic units through the analyser played at 59.7, 131.1, 300.0 and 200.9 Hz for 60, 130, 300
and 200 Hz input, a 50 → 350 Hz sweep followed, a 4 Hz pulsed tone kept its envelope, 50 % strength was 4.5 dB quieter,
and all 220 frames were echoed. With the body as a second band (same day): the detail kept 131, 200 and 300 Hz while the
body played under it at 50 Hz (left) and 63 Hz (right), a 300 + 50 Hz mix played both, 271 of 271 frames were echoed.
The owner played v1 on the iPad in PS5 games (detail right, deep vibrations missing). Not verified yet: the body's feel
in a game, and two-band frames through the iPad's driver.

## Pairing and profile chip

`PairStateWait` bounds publication waits with a monotonic clock and cancellation: 5 seconds for an added host,
8 seconds for the trusted paired state. A state that is already published returns immediately. Missing manual
address insertion uses `devices_address_not_added`. The start screen reselects default, online, first paired PC,
or Pair when discovery changes that initial candidate.

The profile chip sits at the start screen's bottom left on every layout. Long names truncate; the avatar and chevron
retain their sizes. Avatar grid fallbacks pass `big: false` for the 76-stage-pixel glyph; artwork and circle
dimensions are unchanged.

The profile cue sites already use the shared layer OPEN cue for menus and name dialogs, ERROR for a rejected
blank name, and Feedback activation de-duplication. No second cue is added at those sites.
`SmallParityTests` covers immediate/delayed/absent/cancelled state waits.
Pairing against a physical host and controller focus on physical devices are not verified.
