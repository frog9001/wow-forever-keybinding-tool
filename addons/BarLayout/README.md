# BarLayout

A World of Warcraft Forever addon (interface 16001) that moves action bars and keybindings between the game and the keybindings tool, `tools/wow-forever-keybindings.html`, as a block of text.

## Use

| Command | What it does |
| --- | --- |
| `/barlayout` or `/bl` | Open the window |
| `/barlayout undo` | Put back the layout from before the last Apply |

**From the tool to the game.** In the tool press **Game**, then **Copy**. In the game open the window, paste (Ctrl+V) and press **Apply**. The addon puts the spells, macros and items on the eight action bars and sets the keys of the bar slots and of every other keybinding (movement, chat, targeting, interface panels, camera and so on).

**From the game to the tool.** Press **Export** in the window, copy the text (Ctrl+A, Ctrl+C), press **Game** in the tool, paste it in place of the text shown and press **Import**.

## What Apply changes

- The layout must be for your class; otherwise nothing changes.
- Every slot the tool shows on a bar is made to match: slots that are empty in the tool are emptied in the game, and their keys unbound. Slots beyond the bar's length in the tool are left alone.
- A key given to a slot or action is taken from whatever used it before.
- Every keybinding the tool lists is set, and one that is unbound in the tool is unbound in the game. A command this client does not have is skipped and named in the chat.
- A macro is looked up by name. If it exists it is used as it is; if not, it is created as a general macro with the tool's icon and body.
- An item is looked up by name, so it must be in your bags or otherwise known to the client.
- A spell you have not learned (for example a higher rank) cannot be placed. Every slot that could not be filled is listed in the chat.
- Bindings are saved to the binding set in use (account or character).
- Nothing is done in combat.
- The layout from before is kept, also across sessions, until the next Apply: **Undo** restores it.

## What Export writes

The bar slots, and every binding command the client lists, each with its key, its category and its name as shown in the game's Key Bindings window. A command the tool does not know yet is learned on import and shown in a group named after its category.

## What Export leaves out

- A slot holding something other than a spell, a macro or an item (a pet ability, a mount from the collection, a flyout) is written as empty. Applying that text back would empty the slot.
- Only the first key of each slot and action; the game allows two.
- Icons of macros and items: the game gives numbers the tool cannot use. The tool keeps the icon of a macro or item it already has under the same name.
- The length and rows of each bar: the tool keeps its own.

## Limits

- **Not tried on a live client.** The addon was tested only against a simulated game API. It assumes the eight action bars use the usual slot numbers and binding commands (`ACTIONBUTTON`, `MULTIACTIONBAR1BUTTON` to `MULTIACTIONBAR7BUTTON`), and that placing actions and setting bindings is allowed out of combat.
- Action Bar 1 is written on its first page. For classes whose main bar changes with stance, form or stealth, the other pages are not touched.
- The tool's "Clear Target" action has no binding command and is not transferred.
- The tool's built-in list of keybindings and their default keys comes from the classic client. Export from the game once to get the real list and keys of Forever.

## Text format

One record per line, fields separated by spaces. Text fields are percent-encoded; `_` is an empty field.

```
WFKB1 <class>
bar <bar> <slots> <rows>
slot <bar> <slot> <key> <s|m|i|_> <id> <name> <rank>
act <COMMAND> <key> <category> <name>
macro <name> <icon> <body>
```

`category` and `name` are written by the addon only. A bar with a `bar` line is complete: its slots without a `slot` line are emptied and unbound. Without a `bar` line only the listed slots change.
