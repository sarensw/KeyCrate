# KeyCrate

An early prototype for macOS 26.4 and later. Licensed under the GPL-3.0 ([LICENSE](LICENSE)). Contributions: see [CONTRIBUTING.md](CONTRIBUTING.md).

A keyboard-shaped "virtual Stream Deck". Press the hotkey and the keyboard you're typing on appears on screen. Press a key to run whatever action you assigned to it. The deck closes after each key. To press several in a row, such as volume up three times, hold Shift: the deck stays until you let go. That also opens several apps in one go: they open in the background, and the last one comes to the front when you let go.

```sh
./build.sh run   # builds build/KeyCrate.app and (re)launches it (menu bar only, no Dock icon)
swift test       # checks the layout/config data, keyboard detection, the slider math and the extension host
```

Building needs Xcode 26, XcodeGen (`brew install xcodegen`) and Rust for the bundled extensions ([rustup.rs](https://rustup.rs), then `rustup target add wasm32-wasip1`).

Only typing text and Go to Folder need a permission, Accessibility access. The hotkey uses Carbon `RegisterEventHotKey`, volume uses CoreAudio, layout switching uses Text Input Sources, and keyboard detection uses the keyboard type of the last key event.

## Settings (⌘, or the gear in the deck, or menu bar → Settings…)

- Click a key on the preview to give it an action.
- **Your keyboards:** switch on the keyboards you own. The deck shows the one you're typing on, told apart by ANSI / ISO / JIS. If that's ambiguous, it shows the default keyboard.
- **Key size:** while you drag the slider, a real 9 × 4 deck shows your keys at that size. A deck always shrinks to fit the screen, and so do the keys in this preview.
- **Show only assigned keys:** drops the empty keys. The plate closes up around the rest, so the deck takes the shape of what you use.
- **Silent mode:** for keys you know by heart. The hotkey shows one empty key in the middle of the screen instead of the keyboard. The key you press appears there for half a second while its action runs, and your typing is back in your app at once. Hold Shift to keep it open for more presses. If something goes wrong, such as a config error, the full keyboard shows instead, with the message.

Everything is saved to `~/.config/keycrate/config.json`, which is also fine to edit by hand. It is re-read on every open, and missing fields fall back to defaults. Keys are named by their legend, case-insensitive, so one binding works on every keyboard that has that legend.

| action | target | notes |
|---|---|---|
| `open` | app/file/folder path, or a URL (`raycast://…`, `https://…`) | closes the deck |
| `goToFolder` | — | Finder's Go to Folder (⇧⌘G). Closes the deck, even while you hold Shift. Needs Accessibility access, which macOS asks for once |
| `volumeUp` / `volumeDown` | — | hold Shift to tap again or hold the key. The two keys form one slider |
| `mute` | — | toggles |
| `input` | input source ID, e.g. `com.apple.keylayout.German` | empty = next enabled layout |
| `shell` | zsh command (login shell) | e.g. `shortcuts run "My Shortcut"` |
| `extension` | `<extension id>/<action id>`, plus optional `settings` | see Extensions |

The hotkey is `"hotkey": "cmd+space"` (JSON only for now). Pick a shortcut no other app uses: macOS lets several apps register the same one, and both react. With Raycast also on ⌘Space, for example, your typing goes nowhere after the deck closes until you click.

## Look

The plate under the keys follows their shape: split halves stay split, empty corners stay empty, and a key taken out of the middle leaves a hole.

In `config.json`:

- `"look"`: `"tile"` (default; like a Stream Deck), `"keycap"` (like Mac keys) or `"glass"` (Liquid Glass). While Reduce transparency is on (System Settings → Accessibility → Display), macOS draws Glass solid.
- `"appearance"`: `"system"` (default), `"dark"` or `"light"`.
- `"decks"`: per keyboard, a different `look` or `appearance`, and `hidden` keys taken off the deck, for example `{"dygma-raise": {"appearance": "light", "hidden": ["fn", "☰"]}}`.

In Settings, each deck's page has three tabs:

- **Keys:** the deck as wide as the page. Click a key to give it an action and a look, in the editor below the deck. Drag a key onto another to move its action there; if that one has an action too, they trade places. ⌘-click several keys to give them one look or color together.
- **Layout:** hide keys you don't use, or, on your own decks, move, resize, add and remove keys.
- **General:** the deck's look, appearance, key labels, and where on the screen it shows up.

When you change a look, appearance or the key size, a real deck shows it at the bottom of the screen for a few seconds, as 9 × 4 of your own keys. Show on Screen shows it again.

Per key, next to its action:

- `"color"`: the key's background, like `"#C8352E"`. Without one, the action kind picks it: green for volume, orange for mute, and so on.
- `"icon"`: `"app"` (default for apps: the app's own icon over the whole key, or whole in the middle of a wider key), `"symbol"` or `"image"` (with `"image"`, a file path).
- `"symbol"`: any SF Symbol name, instead of the default.
- `"look"`: this key's own look.
- `"showLetter"` and `"showTitle"`: `false` hides them.

## Your own decks

Settings → New Deck… starts from a blank grid or from a copy of any deck. A deck that ships with KeyCrate has Copy Deck on its Layout tab.

- **Keys sit where they sit on your keyboard:** a 3 × 3 grid is Q W E, A S D, Z X C, and a fourth row starts at 1. Keys past the rows take the next free one from 1–0, Q–P, A–L, Z–/.
- **Editing:** on the Layout tab, drag a key to move it, or its corner to resize it. Snap to the grid, to ¼ key, or not at all.
- **The palette:** above the deck on the Keys tab. Drag an action onto a key, or between the keys of your own deck to make a new key with it.
- **Exact numbers:** X, Y, width and height, in keys. Half steps make the MacBook's small arrows, and a second part makes an L-shaped Enter.
- **Key to press:** click it, then press the key that should press this one.
- **Removing keys:** leaves gaps and holes, and the plate follows any shape: a cross, a C, a strip, an L in the corner of the screen.

**Sharing:** Export… on a deck's Layout tab saves its layout as a file. In New Deck…, Import a File… reads one back, or reads a keyboard from [keyboard-layout-editor.com](http://www.keyboard-layout-editor.com) (its Download JSON). Legends find their keys (Esc, Tab, Shift, letters, digits); any other legend takes the next free key.

Your decks are files in `~/.config/keycrate/layouts`, with each key's place and size in key units:

```json
{"name": "Hole in the middle", "keys": [
  {"label": "Q", "code": 12, "x": 0, "y": 0}, {"label": "W", "code": 13, "x": 1, "y": 0, "width": 2}
]}
```

## Levels

More keys behind one key, like a Stream Deck folder or a Bazecor layer. A level key opens a level, and Back returns to the main level. A level can also have its own shortcut that opens the deck right on it, like `"hotkey": "ctrl+cmd+space"`.

The config KeyCrate starts with has a second level, set up as emojis: the 20 most used ones on letter keys every keyboard has, with D to go back. On the main level, D opens it. It's a level like any other: rename it, change its keys, add more levels, or remove it.

```json
"levels": [{"id": "level-2", "name": "Emoji", "symbol": "😀", "hotkey": "ctrl+cmd+space", "fallThrough": false,
            "keys": {"q": {"action": "text", "target": "😂"}, "d": {"action": "back"}}}],
"keys": {"d": {"action": "level", "target": "level-2"}}
```

- `text` types its text or emoji into the app in front. That needs Accessibility access, which macOS asks for once; until then, the text goes to the clipboard. Hold Shift to type several in a row.
- `"fallThrough": true` lets keys without an action on the level do what they do on the main level.
- `nextLevel` and `previousLevel` go through Main and every level in order, and round again. Put them on Main: they work on every level, unless a level uses that key for something else.

## The command line and AI assistants

KeyCrate's own binary is a command line. The running app does the work, so the config has a single writer:

```sh
KC=/Applications/KeyCrate.app/Contents/MacOS/KeyCrate
$KC keys                                       # what each key of your deck does
$KC set o system-stats/cpu --title CPU         # an extension action
$KC set f open /System/Library/CoreServices/Finder.app
$KC set q text 🎉 --level level-2
$KC clear g
$KC search hue && $KC install app.keycrate.hue  # installing waits for your OK in KeyCrate
$KC guide                                      # how to build an extension, for your AI assistant
$KC check path/to/extension --press toggle     # runs an extension like the deck does and says what's wrong
```

Settings → General → AI assistants adds the KeyCrate skill to Claude Code (`~/.claude/skills/keycrate`). Then you can ask it to "put CPU on O". It changes keys with this command, and it installs an extension only after you click Install in KeyCrate.

## Extensions

An extension is a small WebAssembly program (WASI 0.1, so Rust, Go, C, Zig…) with a `manifest.json`:
- KeyCrate runs it inside its own process with [WasmKit](https://github.com/swiftwasm/WasmKit), only while the deck is open, and talks to it in JSON lines over stdin/stdout. A closed deck means no extension runs.
- It puts live content on keys (title, SF Symbol, meter), and asks KeyCrate for the rest: CPU, memory and disk numbers, HTTP to the hosts its manifest lists, opening an app or URL. It sees no files but its own `/data` folder.
- **Bundled:** `Extensions/system-stats` (Rust), which shows CPU on O and memory on L and opens Activity Monitor when pressed. Its Free space action shows what's left on the startup disk or a volume you pick, and opens Disk Utility.
- **Marketplace:** [keycrate-marketplace](https://github.com/sarensw/keycrate-marketplace) builds extensions from reviewed source, like Philips Hue. Settings → Extensions → Browse installs them, after you agree to what they connect to.
- **Your own:** they go in `~/.config/keycrate/extensions/<id>/`.
- **Building one:** the protocol, templates and test steps are in [`.claude/skills/keycrate-extension/SKILL.md`](.claude/skills/keycrate-extension/SKILL.md), also printed by `keycrate guide`. Claude Code picks it up in this repo, so you can ask it to "make a KeyCrate key that shows my battery". Other assistants can read the same file.
- **Plans for publishing and selling:** see [docs/marketplace.md](docs/marketplace.md).

## Keyboards: `layouts/<name>.json`

Bundled: `macbook-pro-de`, `macbook-pro-us`, `dygma-raise` (positions and factory keymap from Dygma's Bazecor). Files in `~/.config/keycrate/layouts/` override or add to these.

A layout has `name`, `type` (`ansi`/`iso`/`jis`), `author` (credited in Settings) and rows of keys. Each key has:
- `label`: the legend
- `code`: the macOS virtual key code
- `width`, in key units
- `gap`: empty space before the key, for split boards

`{"stack": [..]}` holds half-height keys, and a key without `code` is decorative. To find a key's code, press it in the deck: unassigned keys show their code.
