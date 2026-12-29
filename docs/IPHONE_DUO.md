# A new screen for iPhone Duo

How to give a screen its layout on iPhone Duo, from the first decision to the last picture. How it must look is in the rules D1 to D18 of DELOS for
Android's [design system](https://github.com/DELOS-STREAM/DELOS-android/blob/main/docs/DESIGN_SYSTEM.md#iphone-duo); this guide names them and repeats
none. How the shell does it is in [ARCHITECTURE.md](ARCHITECTURE.md#iphone-duo). The worked example is the Game Pass library
(`Xbox/Cloud/XboxCloudScreen.swift`); the PC library (`HomeDuo.swift`) is the example of a row that crosses the fold. All paths are in
`Packages/DelosKit/Sources/DelosUI`.

## 1. Decide what stands where

`DuoWindow.pose` names the pose, and `Duo` says where things stand in it. A screen asks for places, never for the orientation or the hinge (D9):

| Place | What it is |
|---|---|
| `Duo.main` | The whole interface |
| `Duo.column` | Where a screen stands: `main` while closed, upright or in the tent, the leading half unfolded, the half above the fold in the clamshell |
| `Duo.side` | The other half, up to the rail; nil while closed, upright and in the tent |
| `Duo.rail` | The rail; nil upright, in the tent and in the clamshell, where the ordinary bars are |
| `Duo.fold` | The active fold; nil while the display is flat |

Write down for each pose what the screen shows there. The library's decisions:

| Pose | The Game Pass library | Why |
|---|---|---|
| Closed | One page: the player in two rows, the games played last, the tabs, three covers a row | The page is too narrow for the player in one row |
| Open | One page over `main` with five covers a row | No active fold parts it |
| Book | Tabs and covers on `column`; the player and the games played last on `side` | D6, D14 |
| Clamshell | The same two parts, the covers above the fold | D7, D14 |
| Tall | One page with four covers a row, the ordinary bars | D5 |
| Tent | One page without the player: the games played last, the tabs and the tops of the covers | The height has no room for more (D8) |

## 2. Make the layout a pure function

1. Work the layout out in a struct from the `Stage` alone: its size and `Stage.contentArea(_:_:reach:)`, which has the insets of iPhone Duo in it (D11).
   `XboxCloudLayout` does, and has no case for a pose: a narrow stage gets three covers on every device.
2. Give it a parameter for what stands on the other half (`bare`), not for the pose.
3. Test it for each pose without a simulator: `Duo(DemoDuo.window("book")!)` is the pose, `duo.stage(in: duo.column)` its stage.
   `XboxCloudTests.iPhoneDuoShowsCoversInEveryPose` is such a test.

## 3. Place the screen

`DelosRoot` places every screen in `column`, and `DuoSide` puts a panel on `side`. There are two ways to use that:

- **A screen with a panel** needs a view in `DuoSide.panel` and nothing else. Without one the half shows DELOS's mark.
- **A screen with the whole window**, such as a library, is named in the `whole` argument of `duoColumn` in `DelosRoot`, gets `Color.clear` in
  `DuoSide.panel` and parts itself at an active fold:

```swift
import SwiftUI

/// Has the whole window: one page, parted in two by an active fold.
struct ExampleDuoScreen: View {
    @Environment(\.duo) private var duo
    @Environment(\.stage) private var stage

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let duo, duo.fold != nil, let side = duo.side {
                ExamplePart(text: "Covers").environment(\.stage, columnStage(duo)).duoPlaced(duo.column, in: duo)
                ExamplePart(text: "Player").environment(\.stage, duo.stage(in: side)).duoPlaced(side, in: duo)
            } else {
                ExamplePart(text: "Player and covers")
            }
        }
        .duoRailActions([DuoRailAction(id: "search", icon: Symbols.search, label: L("shell_hint_search")) {}])
    }

    /// The bars over the column are the screen's own.
    private func columnStage(_ duo: Duo) -> Stage {
        var column = duo.stage(in: duo.column)
        column.barReach = stage.barReach
        return column
    }
}

struct ExamplePart: View {
    let text: String
    @Environment(\.stage) private var stage

    var body: some View {
        Text(text).frame(maxWidth: .infinity, maxHeight: .infinity).contentAreaPadding()
    }
}
```

These names are internal to `DelosUI`, so a screen lives in that module. The two branches are different views: what must survive a bend (the filter, the
scroll, the focus) belongs in a model outside of them.

| For | Use |
|---|---|
| A sheet, dialog or toast (D12) | `duoLayer()`, which places it in `Duo.layer` |
| A viewer over everything | `DuoWholeWindow` |
| Centered content in `main`, clear of the rail | `duoClearOfRail()` |
| The screen's own buttons (D4) | `duoRailActions(_:)`. The rail hides them while a controller is used; the page then shows its own |
| The content's side margin beside the rail | `Duo.margin` |
| Elements that travel between two layouts | `duoTravels(_:part:)` and `duoTravel(_:)` ([ARCHITECTURE.md](ARCHITECTURE.md#iphone-duo)) |

## 4. Lead the focus over the hinge

A page that steers its focus itself decides only inside its own half. At the edge to the other half, and at the rail, it returns no target, and the geometry
of `FocusModel` finds the neighbor (`XboxCloudModel.step(from:_:)`). An item keeps the focus through a bend if it has the same id in both layouts.

## 5. Look at every pose

`simctl` folds no device. The launch argument `-DelosDuoPose closed|open|book|clamshell|tall|tent` lays a debug build out in that window on an iPad
simulator, and the commands `duo-closed` to `duo-tall` change the pose while it runs ([BUILDING.md](BUILDING.md)):

```sh
sh tools/sim-walkthrough.sh ipad xboxcloud /tmp/book.png -DelosDuoPose book -DelosTheme dark -DelosDemoInput controller
```

The script builds and installs first and turns the picture upright. The window of iPhone Duo is at its top left, as large as `DemoDuo.window(_:)` says.
Take six poses in the light and the dark theme, with a controller and with touch, and the screen's layers in the book and the clamshell. Check each picture
against D4, D6, D8, D11 and D14.

## 6. Known mistakes

| Mistake | What to do |
|---|---|
| Tabs wider than a half | Measure them and give way in steps. In `CloudTabs` the shoulder badges go first, then the words of the switch beside them, then the tabs scroll. No tab is cut |
| `ViewThatFits` with a focusable button in its variants | The variants share one focus id. Measure the labels and choose one layout for one set of buttons (`CloudStartCard.buttons`) |
| A picture in the background sized by the page's stage | Closed, the background is as wide as the open display (`Duo.backdrop`), so the picture ends in the middle of the screen. Size it by the stage of the background it is drawn in (`XboxCloudBackdrop.size`) |
| Pictures of an old build | `simctl launch` starts what is installed. Build and install before every series |
| A focus target named across the hinge | It is wrong in the next pose. Return none (section 4) |
