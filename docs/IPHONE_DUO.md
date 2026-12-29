# How to build a screen for iPhone Duo — a step-by-step guide

A developer who has never built a Duo screen can follow this from the first line to the last check. iPhone Duo has a layout of its own, built from the window it reports; every other device has none (`Environment(\.duo)` is nil) and is laid out as before. The look rules are D1–D18 in `docs/DESIGN_SYSTEM.md`; this guide refers to them by number and never repeats them. The worked example is a library screen; the named public examples are **Home** and the **PC library**.

## 1. Decide per pose what goes where

The pose comes from the window alone (`DuoWindow.pose`, `Duo.swift:59-66`): a narrow window is `closed` (portrait) or `tent` (landscape); an active fold is `book` (fold upright) or `clamshell` (fold across); otherwise `open` (landscape) or `tall` (portrait). Everything below is placed by `Duo`'s init (`Duo.swift:237`) from the window, the active fold and the hinge's status — never from orientation or the hinge's angle (D9).

| Pose | What goes where | Why | Rule |
|---|---|---|---|
| **closed** | The closed display's 466 × 669 points at the trailing edge (`Duo.mainSize`, `Duo.swift:212`), the rail there too; one centred column (the welcome film). | The closed picture stands unchanged on the trailing half until the hinge is open; the window's size alone must not move it. | D1 |
| **open** | Unfolded over the whole display: the column glides to the leading half, the panel (`side`) fades in between the fold and the rail, the library has the whole of `main`; the rail never moves. | The dashboard over the whole display; the panel never repeats the column. | D2, D4 |
| **book** | Like `open`: words left, picture and cards right, one row of covers under both, the fold running between things. | No half stays empty; both halves are used. | D2, D14 |
| **clamshell** | The column above the fold, the panel below it; no rail — a stream's picture above and Geranos below, the controls keep their every-screen layout. | Bending the upright device moves nothing; no half stays empty. | D7, D14 |
| **tall** | Upright on the inner display: the whole window is `main` and `column`, no rail, DELOS's ordinary top bar and hint bar. | The bars are on top, as on every other device. | D5 |
| **tent** | The outer display on its side: DELOS's ordinary landscape, the whole window is `main` and `column`, no rail. | The same as upright; the bars are on top. | D5 |

Distances on every pose of the inner display: 64 stage px under the header's visible end, 56 above the hint glyphs, at least 24 between two elements (a focused ring included); the focused ring ends at the content's side (D11). One scale in every pose — the interface scale does not count, its row is hidden (D10). All the room, full DELOS, no small text, not cramped; a block of lower priority leaves before anything shrinks (D8, L12, L18).

## 2. The layout as a pure function of the content area

A screen's layout is computed from its content area, never from the device's orientation or the hinge's angle (D9). The content area is one value: `Stage.contentArea(_:reach:)` (`ContentArea.swift:133`) returns a `ContentArea` (`ContentArea.swift:101`) — `top`, `bottom` and the `height` left for content. On a Duo it takes the room from the Duo's own insets instead of the bars: `if let duo { return ContentArea(top: (header == .edge ? ScreenInsets.gapTop : duo.top) + reach, bottom: safe.bottom + duo.bottom + reach, stageHeight: height) }` (`ContentArea.swift:134-136`), where `duo.top`/`duo.bottom` are the `DuoInsets` (`Duo.swift:297`). `Duo.stage(in:)` (`Duo.swift:282`) turns a rectangle of the window into that `Stage`: `main` and `side` beside the rail get a Duo screen's insets, elsewhere an ordinary compact stage with DELOS's bars.

A library screen turns its stage into a layout struct in one pure initializer. `XboxCloudLayout.init(_:hasRecent:columns:searching:keyboard:bare:)` (`XboxCloudLayout.swift:61`) reads `stage.contentArea(.statusBar, .hintBar)`, sets `top` to the area's top (`:67`) and `bottom` to the content area's end (`:69`), and from the stage's width and height chooses the number of cover columns (`columnRange = 3...6`, `:8`), the cover size and the gaps; `bare` puts the strip and the box on the screen's other half. Home does the same in `HomeDuoLayout` (`HomeDuo.swift:47`): its `Shape` is `.column`, `.open` or `.tall`, with the words, the boxes (`HomeDuoBoxes`, `:706`) and one row of covers placed from the content area; upright the words stand above the fold and the covers under it, flat and bent alike, so bending moves nothing.

Test the layout on every shape the content area can take — the six poses — and on each one's width. A screen that does not fit switches to another layout variant instead of squeezing (L4); text never shrinks for room (L18); pictures get smaller or lines fewer, never a gap or a text (D11).

## 3. The window: which modifier for what

`DelosRoot` is the only place that turns a pose into a layout; it gives a screen its column, the library the whole of `main`. A screen places itself with the modifiers in `Duo.swift`:

- **A whole window** (the library, a stream): `duoArea(duo, nil)` (`Duo.swift:344`) puts the view at `Duo.main` with its stage. A stream has the whole window at once, without the hold (D13).
- **A split** (a screen that is not the library): an active fold puts the column on one half and the panel on the other, so neither stays empty (D14). The library screen's dashboard does this (`XboxCloudScreen.swift:99`): `split` is `duo?.fold != nil && duo?.side != nil` (`:108`); the column is placed with `duoPlaced(duo.column, in: duo)` under a stage of `duo.stage(in: duo.column)` (`:112`, `:135`), and the panel — the player and the games played last (`CloudDuoPanel`, `:589`) — with `duoPlaced(side, in: duo)` under `duo.stage(in: side)` (`:136`). A simpler screen uses `duoColumn(duo, whole: false)` (`Duo.swift:341`), which stands it in `Duo.column` with its stage; `whole: true` gives it the whole of `main`. The shell routes each screen's panel in `DuoSide` (`DuoSide.swift:5`): the library has the whole display and places its own boxes, so its side is `Color.clear` (`:25`).
- **A layer** (a dialog, sheet, menu): `DuoLayer` keeps the same views on every device and in every pose, so a dialog keeps its fields when the device opens; it keeps the closed display's place beside the rail while the device unfolds and the scrim covers the whole window (D12). The library screen's dashboard ends its body with `.duoLayer()` (`XboxCloudScreen.swift:217`).
- **The rail**: `DuoRail` (`DuoRail.swift:38`) is the clock, network, battery, Back, the navigation and the side menu at the trailing edge; it never moves (D4). A screen adds its own buttons with `.duoRailActions(_:)` (`Duo.swift:347`), under the navigation. The library screen's rail carries the search and the filter where the hint bar names them elsewhere — its rail modifier is `content.duoRailActions(actions)` with a search and a filter `DuoRailAction` (`XboxCloudScreen.swift:860-870`).

One minimal example that compiles by its types:

```swift
import SwiftUI
import DelosUI

/// A library screen on iPhone Duo (a worked example; the named public ones are Home and the PC library).
/// An active fold splits it: the column on one half, the panel on the other, so neither stays empty (D14).
struct LibraryDuoScreen: View {
    @Environment(\.duo) private var duo            // Duo.swift:326 — nil on every other device
    @Environment(\.stage) private var screenStage

    /// An active fold has the content on one half and the panel on the other.
    private var split: Bool { duo?.fold != nil && duo?.side != nil }

    private var stage: Stage {
        guard split, let duo else { return screenStage }
        var stage = duo.stage(in: duo.column)       // Duo.swift:282 — the column's stage
        stage.barReach = screenStage.barReach
        return stage
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if split, let duo {
                column
                    .environment(\.stage, stage)
                    .frame(width: duo.column.width, height: duo.column.height, alignment: .topLeading)
                    .clipped()
                    .duoPlaced(duo.column, in: duo)                 // Duo.swift:332
                if let side = duo.side {
                    panel
                        .environment(\.stage, duo.stage(in: side))
                        .duoPlaced(side, in: duo)
                }
            } else {
                column                                               // the whole window: no rail, the bars on top (D5)
            }
        }
        // The screen's own buttons stand in the rail, under the navigation (Duo.swift:347).
        .duoRailActions([
            DuoRailAction(id: "search", icon: Symbols.search, label: L("shell_hint_search")) { /* … */ },
            DuoRailAction(id: "filter", icon: Symbols.filter, label: L("shell_hint_filter")) { /* … */ },
        ])
    }

    @ViewBuilder private var column: some View { /* the screen's column: words, covers */ }
    @ViewBuilder private var panel: some View { /* the screen's panel: more of the content */ }
}
```

Every name above exists with that signature: `Duo.fold` and `Duo.side` are `CGRect?` (`Duo.swift:232`, `:228`), `Duo.stage(in:)` (`:282`), `duoPlaced(_:in:alignment:)` (`:332`), `duoRailActions(_:)` (`:347`), `DuoRailAction(id:icon:label:run:)` (`:387`, `run` is `@MainActor () -> Void`); `Symbols.search`, `Symbols.filter` and `L("shell_hint_search")`, `L("shell_hint_filter")` are what the library screen's own rail uses. The rail's sizes are in `DuoRailLayout` (`DuoRail.swift:7`): a button is 84 stage px, Back 108, the navigation 72 × 82, the rail 147 wide (`Duo.railWidth`, `Duo.swift:202`).

## 4. Focus and touch across the hinge

The focus stays on its item through every change of the pose; an item drawn anew leaves and registers again, and `FocusModel.unregister` waits for it while `DuoDevice.settling` (`Duo.swift:132`) lasts. A variant of `ViewThatFits` keeps its state while another is shown and comes back with the frame it had, which no geometry change reports: `FocusItem` registers that frame again as it appears. Nothing stands in the active fold — a dialog, menu, popover or tile stands whole on one half, keyboards split into two halves (D6, `Duo.fold`). On a bent device a context menu unfolds beside, over or under the element, clear of its focus ring, and where no side has the room, on the other side of the fold (`DuoMenuPlacement`).

## 5. Pictures: how to run each pose

Debug builds take launch arguments (`docs/BUILDING.md`):

- `-DelosDuoPose closed|tent|open|book|clamshell|tall` lays DELOS out in that window of iPhone Duo on a larger simulator (an iPad), which cannot fold (`DemoDuo.swift`).
- `-DelosTheme auto|light|dark` picks the theme.
- `-DelosStage <width>x<height>` lays the interface out in a window of that size, centred.
- `-DelosBackground <kind>`, `-DelosPalette <name>`, `-DelosScreen create|profile|benchmark` for the backdrop, palette and screen.

The pictures in `DELOS-android/build/apple-duo-library/` are the six poses (`closed`, `open`, `book`, `clamshell`, `tall`, `tent`) of an info screen and the library, each light and dark, plus a sheet. Look at each pose for: nothing in the active fold (D6), no half left empty (D14), the rail in its place and never moved (D4), the focused ring ending at the content's side (D11), and no text under 11 points (L18).

## 6. Checklist

1. The layout comes from the window, the active fold and the hinge's status — never orientation or angle (D9).
2. Every pose tested: closed, open, book, clamshell, tall, tent.
3. The closed picture stands unchanged on the trailing half until the hinge is open (D1).
4. The rail never moves; the screen's buttons go in with `duoRailActions` (D4).
5. Nothing stands in the active fold; keyboards split (D6).
6. No half stays empty in book and clamshell (D14).
7. Distances: 64 under the header, 56 above the hints, ≥ 24 between elements, ring included (D11).
8. One scale; the interface scale row is hidden (D10).
9. No text under 11 points; pictures shrink before a gap or a text (L18, D11).
10. A dialog or sheet keeps the closed display's place beside the rail; the scrim covers the whole window (D12).

## 7. Mistakes made before (one line each)

- Tabs too wide for a half: a tab row sized for the whole display overflows the column; size tabs to the column's width.
- `ViewThatFits` drawing a button twice: a variant that is shown also draws the other's button; keep one button per state.
- A background sized by the page on a closed Duo: the closed display's background must keep its own approved size, not the page's.
- Pictures of a stale build: regenerate the pose pictures after every layout change.
- Hinge focus: the focus must stay on its item through a pose change, not jump to the first item.

## Not verified

- `DuoPoseMark.swift` and `DuoPoseMarkTests` (D16) were not read; the pose drawing is described from the design-system rule only.
- The `DuoLayer` modifier's body was not read in full (only its declaration and the cloud screen's `.duoLayer()` use); its exact behaviour beyond D12 is assumed from the rule.
- `HomeDuoInfo`, `HomeDuoCard`, `HomeDuoArt` and the rest of `HomeDuo.swift` beyond `HomeDuoLayout` were not read line by line.
- Line numbers were checked with `grep -n` this session; a later edit could shift them by a line or two.
- The exact `simctl` command line and the picture-capture script were not run (no simulator, no build, per the task).