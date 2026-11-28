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

1. `$KC keys` shows what each key of the deck does, or `free`. Keys are named by their legend, in the user's keyboard language. Add `--level emoji` for a level.
2. For an extension, `$KC extensions` lists the installed ones with their actions and settings.
   - If it isn't installed, `$KC search <words>`, then `$KC install <id>`.
   - Installing waits until the user clicks Install in KeyCrate, so tell them a dialog is waiting.
   - If they decline, don't install it any other way.
3. `$KC set <key> <action> [target] [options]`. Report what the command printed. Then tell the user to press the hotkey, then the key.

| Action | Target | Example |
|---|---|---|
| `open` | app, file or URL | `$KC set f open /System/Library/CoreServices/Finder.app` |
| `volumeUp`, `volumeDown`, `mute` | none | `$KC set u volumeUp` |
| `input` | an input source id, or nothing for the next one | `$KC set s input` |
| `shell` | a zsh command | `$KC set k shell 'shortcuts run "Focus"'` |
| `text` | text or an emoji to type | `$KC set q text 🎉 --level emoji` |
| `level`, `back` | a level id, or none | `$KC set d level emoji` |
| `<extension>/<action>` | its settings as options | `$KC set h smart-lights/toggle --room "Living room"` |

Options:
- `--title <text>`
- `--color "#RRGGBB"`
- `--symbol <SF Symbol name>`
- `--level <id>`: sets the key on that level instead of the main deck.

`$KC clear <key>` frees a key. `$KC help` lists everything.

## Rules

- Ask before replacing a key that already does something.
- Never edit `~/.config/keycrate` directly.
- Never put passwords, tokens or other secrets into titles or shell commands.
- Esc and the modifier keys can't have actions.
