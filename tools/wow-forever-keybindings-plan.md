# WoW Forever Keybindings Playground: Plan

Target: `tools/wow-forever-keybindings.html`, a single self-contained page (HTML + CSS + JS in one file, no build step, opened directly from disk) for trying out action bar layouts and keybindings for WoW Forever. All classes are supported by the data model; all nine classes are populated.

## Spell data source: Wowhead (decided)

Checked on 2026-11-26:

- **Lookup by ID.** `https://nether.wowhead.com/forever/tooltip/spell/<id>` returns JSON with `name`, `icon` and the tooltip HTML, and sends `access-control-allow-origin: *`, so the page can call it directly, even when opened from disk. An unknown ID returns HTTP 404 with `{"error": ...}`.
- **Icons.** `https://wow.zamimg.com/images/wow/icons/large/<icon>.jpg`, loaded as plain images, with a placeholder (spell initials) when the image fails or the machine is offline.
- **Rank.** The tooltip JSON has no rank field and the tooltip checked (spell 17, Power Word: Shield) shows no rank text. Rank is therefore an optional field: taken from the tooltip when a `Rank N` text is present, otherwise typed by hand, otherwise left blank.
- **Spell lists per class.** The Wowhead database pages (`/forever/spells/...`, `/forever/spell=<id>`) answer 403 to scripted requests, so the list of priest spell IDs cannot be scraped from here. That block is left alone. The ID list comes from elsewhere; see "Priest data".

## Priest data (done)

The priest list embedded in the page has 236 entries (56 spells with all their ranks). Sources: a user-supplied ID list, cross-checked with the Wowhead links of Method's WoW Forever priest spell page (235 IDs). Every embedded ID was resolved on the Wowhead tooltip endpoint (name, "Requires Priest"), and ranks were assigned by required level.

- From the supplied list: 201 IDs confirmed, plus Priest Racial Ability (459695), which Method does not list.
- Wrong or absent in the supplied list, recovered from the Method page and verified: Penance (402174, 1240720, 1240721, 1316995), Prayer of Mending (401859, 1240826, 1240827), Shadow Word: Death (1309595, 1309633, 1309635, 1309636), Divine Grace (7 ranks, 1277370 to 1277378), Confounding Flash (1277455), Contingency Plan (1277462, 1277634, 1277638 to 1277640), the lower ranks of Dark Sacrifice (1277324 to 1277328) and Chastise (1277331 to 1277335), Renew rank 10 (25315), Prayer of Healing rank 5 (25316).
- Dropped: Binding Heal (32546) and Elune's Grace ranks 2 to 5 do not exist in the Forever database; the Penance sub-effects (402289, 1316993, 1316994) are not action bar spells.
- Passive talents (for example Divine Aegis) are not listed: they cannot be placed on a bar.

## Other classes (done 2026-11-27)

Source: Method's per-class pages, `https://www.method.gg/wow-forever/all-class-spells/<class>`, which give ID, name, icon, level learned, rank and a talent flag for every entry. All 1,315 IDs were resolved on the Wowhead tooltip endpoint: every name and class requirement matched (the warlock and paladin mounts carry no class requirement).

| Class | Entries | Spells |
| --- | --- | --- |
| Druid | 208 | 57 |
| Hunter | 144 | 59 |
| Mage | 195 | 59 |
| Paladin | 163 | 51 |
| Rogue | 124 | 55 |
| Shaman | 179 | 55 |
| Warlock | 174 | 56 |
| Warrior | 117 | 42 |

- Level and rank come from the Method page; a spell with a single entry has no rank. Icons come from Wowhead.
- The talent tree of each spell was assigned by hand from the classic spellbook; spells that do not exist in classic are grouped under "New in Forever". Neither source states the tree.
- Dropped as passive: Omen of Clarity, Poised and Feline Grace (druid), Poised, Detect Traps and Safe Fall (rogue), Tactical Mastery (warrior), Reincarnation (shaman), Vindication (paladin, ID 67, empty tooltip).
- Rogue poisons: the 20 poison spells (Instant, Deadly, Crippling, Mind-numbing, Wound) are listed with Poisons in a group of their own. Each strength is a separate spell with the numeral in its name, so they carry no rank and all show even with "Show all spell ranks" off. Blinding Powder is dropped as a reagent recipe.
- Dropped as duplicate: the second Summon Warhorse (1279399), identical to 13819.

## Open questions

1. **Talent tree of each spell.** Assigned by hand for the eight classes below; a spell may sit in the wrong group.
2. **Default bar shapes.** Assumed 12 slots in 1 row for every bar, with the game's default keys (1 to 0, -, =) on Action Bar 1.

## Status

Built: `tools/wow-forever-keybindings.html`, all features below, with spell data for all nine classes.

## Layout

- **Left panel (spellbook).** Class selector (priest first), text filter, and the list of abilities: icon, name, rank. A second section in the same panel lists the macros, a third the items. Every row is draggable.
- **Right side.** Two panels, one above the other. **Action bars**: the 8 bars, each with its name and slot / row settings on the left and its grid of slots on the right; the slot size is chosen automatically (22 to 56 px) so that the bars fit the panel, which takes at most about two thirds of the height. **Keybindings**: every keybinding in groups that fold with a click on their title (movement, targeting and interface start open, the others closed); this panel scrolls.
- **Common actions.** Movement, targeting and interface actions are game keybindings that do not sit on a bar. Each is a chip showing its key and name, pre-set with the game's default key, and is bound, unbound and tried exactly like a slot. A key is unique across slots and common actions: binding it somewhere moves it.
- **Every other keybinding.** Below the interface keys, the rest of the game's keybindings in groups that open on click: more movement, chat, action bars (pages, pet bar, stance bar), more targeting, more interface, camera, ping system (ping, attack, warning, on my way, assist; no default key assumed), miscellaneous. The built-in list and its default keys are the classic client's, not verified on Forever; a command the tool lacks is learned from the `BarLayout` export and shown in a group named after its category in the game. A saved layout that predates an action gets its default key unless the layout already uses that key.
- **Top bar.** Mode switch (try / bind keys / play), save, save as, load, game, reset. **Game** opens the layout of the current class as text for the `BarLayout` addon (`addons/BarLayout`), which applies it in the game and exports the game's layout back; the text format is described in the addon's README.

## Data model

```
state = {
  class: "priest",
  spells: { priest: [{ id, name, rank, icon }], ... },   // built-in, per class
  customSpells: { priest: [...] },                       // added by spell ID
  macros: [{ id, name, icon, body }],
  items: [{ id, name, icon }],
  bars: [{ slots: 12, rows: 1, buttons: [{ action, binding }] }]   // x8
}
```

- `action` is `{ type: "spell" | "macro" | "item", id }` or empty.
- Built-in spells live in one per-class constant, so adding a class is a data-only change.
- Bars and bindings are stored per class, so switching class switches the whole layout.

## Features

1. **Spell list.** Rendered from built-in plus custom spells of the selected class, sorted by name then rank, filtered by the search box.
2. **Add by spell ID.** A form takes one ID, or a pasted list of IDs, and resolves each against the Wowhead tooltip endpoint (name and icon; rank when present). Requests run one at a time. If the lookup fails (offline, unknown ID), the form falls back to manual entry of name, rank and icon. Rank stays editable afterwards. Custom spells can be removed.
3. **Fake macros.** Create, edit and delete a macro with a name, an icon (picked from the icons already known to the page, or the placeholder) and a free-text body. Macros do nothing; they exist to occupy slots. **Fake items** work the same way without a body: a name and an icon standing in for a potion, trinket or bandage.
4. **Bar configuration.** Per bar: slot count (1 to 12) and row count (1 to the slot count). Columns are derived as `ceil(slots / rows)` and laid out with CSS grid. Reducing the slot count keeps the hidden buttons' content, so growing the bar again restores them.
5. **Drag and drop.** HTML5 drag and drop from the list to a slot. Dropping on a filled slot replaces it; dragging slot to slot swaps; dragging a slot out of the bars, or right-clicking it, clears it.
6. **Keybinding per slot.** In bind mode (the game's quick keybind gesture), hovering a slot and pressing a key, a mouse button (middle, 4, 5) or rolling the wheel, with any Ctrl / Shift / Alt, binds it. Escape on a hovered slot unbinds it. The binding is shown in the slot corner in short form (for example `s-2`, `c-F`, `M4`, `MWU`).
   - Bindings are stored by physical key with the game's names (`ALT-CTRL-SHIFT-KEY`). The label shown follows the keyboard layout: taken from the browser where available, otherwise learned the first time the key is pressed.
   - A binding already used elsewhere is moved to the new slot (as the game does), with a short notice naming the slot that lost it.
7. **Try mode.** Pressing a bound key flashes its slot and appends the action name to a small log, so a layout can be tested by hand. Unbound keys are shown as such in the log.
8. **Play mode.** A falling-notes game to practise the bindings, shown over the whole work area. The bound abilities of the visible bar slots fall from the top in random lanes, as icon and name, with the rank as a gold badge on the icon and again under the name so that two ranks of a spell are told apart; each is answered with its key (keyboard, mouse button or wheel, as in try mode) when it reaches the line.
   - **Judging.** By time, not by position: within 9% of the fall time of the line is a hit (the band drawn around the line), within 40% of that is perfect. 100 points for a perfect, 50 for a good, multiplied by 1 to 4 as the streak grows by tens. A key pressed too early, or one no falling ability answers to, breaks the streak and names what that key is bound to. An ability that passes the band is a miss and its key is shown.
   - **Pace.** No speed setting. A round starts at level 1 (6 s from the top to the line, a new ability every half fall) and goes up one level every 1,000 points; each level is 10% faster, down to one ability every 1.5 s (a 3 s fall), reached at level 8: that is the game's global cooldown, and the game takes no commands faster than that. An ability keeps the speed of the level it appeared in. An ability missed in the round comes back more often.
   - **Failing.** Accuracy is hits over hits, misses and wrong or early presses. Once 10 of them are counted, the round ends as soon as accuracy is under 66%. Esc or Stop ends it by choice.
   - **Rating.** A run that reaches 10,000 points is rated at that moment, once: hits over the abilities come down so far (hits plus misses; wrong and early presses do not count here). The round goes on, and what follows does not change the rating. The rating gives a tier: SS at 100%, S from 95%, A from 90%, B from 80%, C from 70%, D below. Tier and rating are shown in the round, in the end panel and in the statistics.
   - **What falls.** An ability on several slots is one entry answered by any of its keys. Optional: the bound game keybindings too (jump, target nearest enemy…), and the key printed under each ability as a learning aid. Bindings on Esc (it stops the round) and on Ctrl+T/W/N and the like outside the captured fullscreen are left out, and listed before the round.
   - **Scores and statistics.** Every round with at least one judged press is recorded per class (time, score, level, hits, perfects, misses, wrong presses, longest streak, rating if reached; the last 100). The end panel shows the round, the abilities missed with their keys, and the statistics of the class: rounds played, best and average score, highest level, how many were rated and the best rating, and the five best rounds (score, tier, rating, level, hits, longest streak). The end-of-round accuracy is left out of the statistics: a failed round always ends just under 66%. Options and rounds are kept in `localStorage` under a key of their own, not in the layout file.
   - The round pauses while the window is out of focus or a dialog is open, and ends when the class or the layout changes under it.
9. **Persistence.** `localStorage` autosave, plus JSON save, save as and load to move a layout between browsers. Reads and writes are wrapped so the page still works when storage is unavailable.

## Known limits

- A page in a normal tab never receives Ctrl+T, Ctrl+W, Ctrl+N and a few other browser shortcuts. Two ways around it:
  - **Modifier toggles**: the Ctrl / Alt / Shift buttons in the top bar count as held modifiers while on, in both modes, so a combination taken by the browser or the OS (for example Alt+` on GNOME) is bound and tried by pressing only the key.
  - **Fullscreen: capture Ctrl+T/W/N** (button shown only where supported): fullscreen plus the Keyboard Lock API, which hands those shortcuts to the page. Chromium-based browsers only; holding Esc leaves fullscreen.
  - **Manual binding**: in bind mode, double-clicking a slot opens a dialog to compose the binding (modifiers plus key name) without pressing it. Such a binding is shown on the slot but can only be tried where the browser delivers the key.
- Everything else (Ctrl+F, Ctrl+S, Ctrl+P, F1, Tab…) is swallowed by the page while it has focus. Reload, zoom and developer-tools shortcuts are left alone unless they are bound.
- OS and window-manager shortcuts (Alt+Tab, Alt+F4, Super…) are out of reach in every case.
- The page models bindings as labels on slots; it does not read or write the game's `bindings-cache.wtf`.

## Build order

1. Page skeleton, state, persistence, class selector.
2. Bars: rendering, slot and row configuration.
3. Spell list with a handful of placeholder entries; drag and drop, replace, swap, clear.
4. Binding capture, duplicate handling, try mode with log.
5. Macros.
6. Add by spell ID with manual fallback.
7. Real priest data, resolved through Wowhead and embedded (see "Priest data"); then the other classes.
8. Save / load, polish.

## Verification

Opened in a browser from disk, checked by hand and with a scripted run (headless browser):

- every priest entry shows icon, name and rank; the filter narrows the list;
- a spell added by ID appears in the list and survives a reload; the manual fallback works offline;
- a macro can be created, dragged to a slot, edited and deleted (its slots empty out);
- each of the 8 bars accepts slot and row changes and re-flows correctly (for example 12x1, 6x2, 4x3, 7 slots in 2 rows);
- drop, replace, swap and clear behave as described;
- bindings with modifiers, mouse buttons and wheel are captured and displayed; rebinding a used key moves it;
- in try mode a bound key flashes the right slot;
- save, reset, load returns the same layout;
- play mode: with nothing bound on the bars it says so; a round starts with Start or Enter; a key pressed on the line scores, the same key pressed early or a wrong key breaks the streak and is named; a wheel binding is taken wherever the pointer is; key repeat is ignored; the level goes up at 1,000 points; accuracy under 66% after ten judged presses ends the round, records it and shows the statistics; Esc stops the round, then leaves the mode.
