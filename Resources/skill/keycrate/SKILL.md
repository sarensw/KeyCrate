---
name: keycrate
description: Set up keys on the KeyCrate deck, and find, install and assign KeyCrate extensions. Use when the user asks to put something on a KeyCrate key ("put CPU on O", "a key for my living room lights on H", "make F open Finder", "an emoji on Q"), asks what their KeyCrate keys do, or wants to find or install a KeyCrate extension.
---

# KeyCrate

KeyCrate is a Mac menu bar app. A hotkey (⌘Space unless the user changed it) shows a deck shaped like their keyboard, and one key press runs that key's action. Change keys only through the `keycrate` command: it asks the running app, which keeps the config consistent and asks the user before installing anything.

## The command

The command is the app's own binary:

```sh
KC=/Applications/KeyCrate.app/Contents/MacOS/KeyCrate
```

If it isn't there, find the app with `mdfind "kMDItemCFBundleIdentifier == 'app.KeyCrate'"`. If the command says KeyCrate isn't running, run `open -a KeyCrate` and try again.

## Steps

1. `$KC keys` shows what each key of the deck does, or `free`. Keys are named by their legend, in the user's keyboard language. Add `--level level-2` for a level; a key that opens one shows its id (`D: level level-2`).
2. For an extension, `$KC extensions` lists the installed ones with their actions and settings.
   - If it isn't installed, `$KC search <words>`, then `$KC install <id>`.
   - Installing waits until the user clicks Install in KeyCrate, so tell them a dialog is waiting.
   - If they decline, don't install it any other way.
3. `$KC set <key> <action> [target] [options]`. Report what the command printed. Then tell the user to press the hotkey, then the key.

| Action | Target | Example |
|---|---|---|
| `apps/open` | `--app`: an app, file or folder | `$KC set f apps/open --app /System/Library/CoreServices/Finder.app` |
| `links/open` | `--url`: a web page or an app's link | `$KC set h links/open --url https://github.com` |
| `audio/up`, `audio/down`, `audio/mute` | none | `$KC set u audio/up` |
| `keyboard-layout/switch` | `--layout`: an input source id, or nothing for the next one | `$KC set s keyboard-layout/switch` |
| `goToFolder` | none; Finder's Go to Folder, to type a path | `$KC set g goToFolder` |
| `shell` | a zsh command | `$KC set k shell 'shortcuts run "Focus"'` |
| `emoji/type` | `--text`: an emoji or any text to type | `$KC set q emoji/type --text 🎉 --level level-2` |
| `level`, `back` | a level id, or none | `$KC set d level level-2` |
| `nextLevel`, `previousLevel` | none; on Main they work on every level | `$KC set n nextLevel` |
| `<extension>/<action>` | its settings as options | `$KC set h app.keycrate.hue/toggle --room "Living room"` |

Apps, links, audio, the keyboard layout and emoji are extensions bundled with KeyCrate. The short forms `open <path or URL>`, `volumeUp`, `volumeDown`, `mute`, `input [<id>]` and `text <emoji or text>` work too.

Options:
- `--title <text>`
- `--color "#RRGGBB"`
- `--symbol <SF Symbol name>`
- `--level <id>`: sets the key on that level instead of the main deck.

`$KC clear <key>` frees a key. `$KC help` lists everything.

## A deck of its own

For a deck shaped differently from the keyboard (a 3 × 3 grid for an app, a strip, a cross):

1. Write a layout file to a temporary folder, with each key's place and size in key units (1 = a letter key). Each key is pressed with the key whose label and code it has: use the letters and digits under the user's fingers, like Q W E / A S D / Z X C.
   ```json
   {"name": "Photoshop", "keys": [
     {"label": "Q", "code": 12, "x": 0, "y": 0}, {"label": "W", "code": 13, "x": 1, "y": 0},
     {"label": "A", "code": 0, "x": 0, "y": 1, "width": 2}
   ]}
   ```
   Codes: Q 12, W 13, E 14, R 15, T 17, A 0, S 1, D 2, F 3, G 5, Z 6, X 7, C 8, V 9, B 11, 1 18, 2 19, 3 20, 4 21, 5 23.
   A keyboard-layout-editor.com "Download JSON" file works too.
2. `$KC import <file>` adds the deck and prints its id.
3. Ask the user before `$KC show <id>`. It makes the keyboard they type on show the new deck.
4. Then give its keys actions with `$KC set`. `$KC decks` lists every deck.

## Rules

- Ask before replacing a key that already does something.
- Never edit `~/.config/keycrate` directly.
- Never put passwords, tokens or other secrets into titles or shell commands.
- Esc and the modifier keys can't have actions.
