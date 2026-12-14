# bar-kit glossary

bar-kit is the shared Swift package behind the person's three menu bar apps (usage-bar, archon-bar, memory-bar) and the shape of the data they publish to the Factory's status page. These are its words.

- **Bar**: one of the three menu bar apps. Each is its own project and depends on bar-kit.
- **Source**: the name a Bar publishes under: `usage-bar`, `archon-bar` or `memory-bar`.
- **Bar Snapshot**: one JSON document, schema `bar-snapshot/1`, holding everything a Bar shows: its Label and its Sections. The Bar formats every figure; no renderer formats a number.
- **Label**: the text in the menu bar, with an optional Color.
- **Popup**: the window that opens when the person clicks a Bar's Label.
- **Section**: one block of the Popup, of one kind from a fixed list: `figures`, `meters`, `list`, `groups`, `links`, `notice`. A new kind is added to both renderers together.
- **Color**: one of the words green, yellow, orange, red, gray, mapped to a real color once in SwiftUI and once in CSS.
- **Ticking time**: a figure whose text changes with the clock, such as "resets in 3h12m" or "4m" of working time. The Snapshot carries the instant it counts from or to; each renderer redraws its text every 15 seconds with the one shared wording.
- **Action**: a button, link or reply (a button that first asks for one line of text) that the Snapshot names on an item. The Bar that wrote the Snapshot performs it; the status page offers only links.
- **Footer button**: a button the Bar app itself adds under the Popup, such as Refresh and Quit. It is not part of the Snapshot.
- **Snapshot file**: `~/.local/state/bars/<source>.json`, which the running Bar replaces whole after each refresh. The status page only reads it.
- **Wanted marker**: `~/.local/state/bars/<source>.wanted`, which the status page touches while one of its pages is open.
- **Looking**: the Bar's Popup is open, or its Wanted marker is under a minute old. A Bar refreshes every 15 seconds while someone is Looking and every 60 seconds otherwise (the person, 2026-12-13).
- **Example snapshot**: a Snapshot file kept in bar-kit, one per Source, that both the SwiftUI renderer and the status page's HTML renderer test against.
- **Host app**: a possible single app that shows all three Bars' Labels from one process. The person decides on it after bar-kit measures a test version.
- **Bar Settings**: the shared settings format (`bar-config/1`) every Bar reads and safely changes its settings through: a `<source>-config get` document of fields, and a `set` that checks new values against each field and refuses a bad one in one plain sentence naming its field. The status page draws its settings window from the get document and never writes a Bar's settings file itself.
- **Settings field**: one setting in a Bar Settings document, of one kind — toggle, choice, choices, number, text or entries — with its current value and its kind's limits, drawn under its group heading when it has one.
