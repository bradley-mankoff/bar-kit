# bar-kit

bar-kit is the shared Swift package behind the three menu bar apps — usage-bar, archon-bar and memory-bar, called Bars in this repository. Each Bar describes everything it shows as one Bar Snapshot value, bar-kit draws that value in the menu bar, and the Factory's status page draws the same Snapshot file, so the menu and the page can never drift apart.

This README is for a Bar's Manager adopting bar-kit. It covers the dependency, handing Snapshots to the renderer, the Snapshot file and the refresh schedule, and calling the shared install script.

## Depend on bar-kit by release tag

bar-kit is public under the MIT licence, and a Bar depends on a numbered release tag rather than a branch, so a Bar builds the same bar-kit code every time. In the Bar's `Package.swift`, add bar-kit to the package dependencies and link both library products into the app target:

```swift
.package(url: "https://github.com/bradley-mankoff/bar-kit", from: "0.1.0"),
```

```swift
.target(
    name: "MemoryBar",
    dependencies: [
        .product(name: "BarSnapshot", package: "bar-kit"),
        .product(name: "BarKitUI", package: "bar-kit"),
    ]
)
```

`BarSnapshot` is Foundation only, so a Bar's `<source>-snapshot` command links that product alone and starts without SwiftUI. `BarKitUI` is the SwiftUI renderer, and it builds with only Apple's Command Line Tools installed, so installing a Bar never needs Xcode.

## Hand Snapshots to the renderer

The Bar builds one `Snapshot` value after each refresh — the same value it publishes to the status page — and hands each new value to the BarKitUI renderer's model object. The renderer draws the value's Label in the menu bar and its Sections in the Popup. The Bar formats every figure itself and the renderer never formats a number; the one exception is a Ticking time, whose text each renderer rebuilds from the instant the Snapshot carries. A Snapshot must never contain a password, token or account key, because the status page reads the same file.

The renderer also tells the Bar when its Popup opens and closes, and it calls the one action handler the Bar passes in when a person presses a button, follows a link or sends a reply from the Popup. Refresh and Quit stay the Bar's own footer buttons: the Bar passes them to `BarPopupView`, which draws them under the Popup.

A `groups` Section's items open in place to their children, as archon-bar's Runs open to their nodes. A group item may carry the mark `struck` — the `GroupItem` initializer's `struck:` parameter, which defaults to false, and an optional `struck` Boolean in the Snapshot JSON. A renderer draws a struck item's title greyed, in the secondary text color, with the strikethrough line drawn in the primary text color so the line stands out against the greyed title, and draws its detail, its subtitle, its times, its Actions and its children exactly as for any other item. The mark applies to that item alone, not its children. A missing `struck` field means not struck, and not struck is never written, so a Snapshot with no struck items stays byte for byte the same and older Snapshots read and draw exactly as before. A group item may also carry one short `detail` text — the `GroupItem` initializer's `detail:` parameter, which defaults to none, and an optional `detail` string in the Snapshot JSON. A renderer draws the detail on the item's title line, right after the title, in the subtitle's caption size and secondary color, limited to one line and cut at its end with "…" when the row runs short of room; the title keeps its full width first, and the item's times stay at the right edge. An item may carry both a detail and a subtitle; the subtitle keeps its own line under the title. A missing `detail` field means no detail, and no detail is never written, so a Snapshot with no details stays byte for byte the same and older Snapshots read and draw exactly as before.

## The interface a Bar adopts

A Bar's Manager wires these calls into the Bar's app, its `<source>-snapshot` command and, when the Bar has settings, its `<source>-config` command:

- `BarSnapshotModel.setSnapshot` — the Bar hands the model each new Snapshot it builds after a refresh (and may pass the first Snapshot to the model when it creates it, so the menu bar is never blank at launch). The model runs on the main actor, so a Bar creates it and hands Snapshots in from the main thread, as SwiftUI does.
- `BarLabelView` — the Bar puts this view in its `MenuBarExtra` label closure, so the menu bar shows the model's Label and redraws only when that Label's text or color changes.
- `BarPopupView(model:footer:)` — the Bar shows this view as its `MenuBarExtra` contents with the model, passing its own Refresh and Quit buttons in as the footer, because those buttons are not part of the Snapshot.
- `BarActionHandler` — the one handler the Bar passes to `BarSnapshotModel` as `actionHandler:`, for the button and reply Actions its Snapshot carries. It is an asynchronous, Sendable function, `@Sendable (BarActionRequest) async -> String?`: it receives the item id, the action id and, for a reply, the typed line, and it returns nil when the Action succeeded or the one plain sentence the Popup shows when it failed. bar-kit starts it in a task when the person presses a button or sends a reply and returns at once, so a slow Action never freezes the Popup or the Label, and it publishes the handler's result when the handler finishes: a failure becomes the Popup's sentence unless a sentence from an Action pressed later is already on screen, and a success clears no sentence, so a sentence stays until it is dismissed or the next press. A Bar runs slow work off the main thread inside its handler: a handler that calls a slow command awaits that command there instead of blocking on it, and bar-kit adds no timeout, because only the Bar knows how long its own command may take.
- `RefreshSchedule.run` — the Bar builds a `RefreshSchedule` for its Source, feeding it its Popup-open and displays-asleep readings, and awaits `run(refresh:)` with the closure that performs one refresh.
- `SnapshotFile.write` — after each refresh the Bar calls `write` on a `SnapshotFile` with the new Snapshot, which replaces `~/.local/state/bars/<source>.json` whole so the status page never reads half a document.
- `SnapshotFile.write(encoded:forSource:)` — when the Bar's own encoded Snapshot document carries fields of its own that a renderer does not know, such as usage-bar's `piProviders` on a meters section, the Bar calls this writer instead, passing its encoded bytes and its Source. bar-kit checks that the bytes decode as a whole `bar-snapshot/1` Snapshot for that Source, then replaces the Snapshot file with exactly those bytes, extra fields kept. Bytes that do not decode, a wrong schema, or a document for a different Source are refused in one plain sentence and leave the existing Snapshot file unchanged.
- `SettingsConfigCommand` — the Bar's `<source>-config` command calls `SettingsConfigCommand.run` with its own functions to read its settings file into a document and to turn a checked new document back into file bytes, and prints the outcome it returns.
- `SettingsFileWatcher` — the running Bar starts a watcher on its settings file and applies its new settings when the watcher calls it, instead of waiting for its next launch.

## Save the Snapshot file and follow the schedule

After each refresh, the Bar saves its Snapshot whole to `~/.local/state/bars/<source>.json`, written beside the file and then renamed over it, so a reader never sees half a document. The name has to be the Bar's Source: `usage-bar`, `archon-bar` or `memory-bar`. A Bar whose encoded document carries its own extra fields saves it through `SnapshotFile.write(encoded:forSource:)` instead of `SnapshotFile.write(_:)`, so the extra fields reach the file exactly as the Bar wrote them.

A Bar refreshes every 15 seconds while someone is Looking and every 60 seconds otherwise. Looking means the Bar's Popup is open, or the status page has touched `~/.local/state/bars/<source>.wanted` in the last minute while one of its pages is open. The Bar refreshes at once when Looking starts, and not at all while the displays sleep. The Label follows the same schedule as the Snapshot: the Bar does not refresh its Label more often, because each menu bar redraw costs about 35 to 40 milliseconds of CPU per display.

## Install through the shared script

bar-kit carries one POSIX shell install script, `scripts/install-bar.sh`, which does the careful install each Bar used to carry alone: it builds in release, replaces the binary only when the build changed, writes the app's Info.plist with `LSUIElement` so the app has no Dock icon, signs the app ad hoc, writes the login job with the login shell's PATH, then stops the old job, waits for launchd to let it go, and starts the new one.

A Bar keeps a short install.sh of its own that resolves bar-kit and runs the shared script from the bar-kit checkout SwiftPM resolved, passing its app name, its login job label (which is also its bundle identifier), the older installs to remove, and any command names to copy into `~/.local/bin`:

```sh
#!/bin/sh
set -eu
here=$(cd "$(dirname "$0")" && pwd)
swift package resolve --package-path "$here"
bar_kit=$here/.build/checkouts/bar-kit
exec "$bar_kit/scripts/install-bar.sh" MemoryBar com.bradley-mankoff.memorybar "$here" \
  --remove-old com.bradley-mankoff.oldmemorybar OldMemoryBar.app \
  --command memory-bar-snapshot
```

The app name has to be the Bar's executable product name, because the script installs the built product with that name. Each `--remove-old` names an older install by its login job label and its app; the script stops that job and deletes its plist and app only after the build has succeeded, so a Mac that cannot build keeps the app it has. Each `--command` names a built product, such as `<source>-snapshot`, to copy into `~/.local/bin`. Running the Bar's install.sh again when nothing changed changes nothing and does not restart the running app.

## Bar Settings

Bar Settings is the shared settings format, schema `bar-config/1`, that every Bar reads and safely changes its settings through. A Bar's `<source>-config get` prints a document of fields, and a `set` checks each new value against its field and refuses a bad one in one plain sentence naming its field; the status page draws its settings window from the get document and never writes a Bar's settings file itself.

A `text` field may carry a `pattern` its value must match, and an optional `patternText`: a plain phrase saying what the value must be, such as `must be an https address`. `patternText` is part of the get document, so the settings window may show it as a hint before the person types. When a value fails the pattern, the refusal speaks the field's own wording — for example, `The setting "links" has an entry where "url" must be an https address.` when a link card's address fails its pattern — and a field with a pattern but no `patternText` is refused as `The setting "<field>" is not in the expected form.` No refusal sentence ever quotes the regular expression.

## Example snapshots

The `Examples` folder holds one Snapshot file per Source — `usage-bar.json`, `archon-bar.json` and `memory-bar.json` — holding no real account data. A Bar's Manager can read the matching file to see the shape its own Snapshot needs, and both renderers test against these files. The folder also holds the files the settings and Ticking time wording contracts test against — `usage-bar-settings.json` and `usage-bar-settings-set-cases.json` for Bar Settings, and `ticking-time.json` for the one shared Ticking time wording — and `popup-demo.mp4`, the video of the Popup drawing the three Example snapshots, which `scripts/make-demo-video.sh` regenerates. The words the project uses — Bar, Source, Label, Popup, Section, Ticking time, Looking — are defined in `GLOSSARY.md`.
