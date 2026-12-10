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
| `extension` | `<extension id>/<action id>`, plus `settings` | opening apps and links, volume and the keyboard layout too: see the table below and Extensions |
| `shell` | zsh command (login shell) | e.g. `shortcuts run "My Shortcut"` |
| `goToFolder` | — | Finder's Go to Folder (⇧⌘G). Closes the deck, even while you hold Shift. Needs Accessibility access, which macOS asks for once |
| `level`, `back`, `nextLevel`, `previousLevel` | a level's id for `level` | more keys behind one key |

The bundled extensions' actions, for example `"b": {"action": "extension", "target": "app.keycrate.apps/open", "settings": {"app": "/Applications/Safari.app"}}`:

| target | settings | notes |
|---|---|---|
| `app.keycrate.apps/open` | `app`: an app, file or folder | the key shows its icon |
| `app.keycrate.links/open` | `url`: `https://…`, `raycast://…` | |
| `app.keycrate.audio/up`, `…/down` | — | hold Shift to tap again or hold the key. The two keys form one slider |
| `app.keycrate.audio/mute` | — | toggles |
| `app.keycrate.keyboard-layout/switch` | `layout`: an input source ID, e.g. `com.apple.keylayout.German` | none = the next enabled layout |
| `app.keycrate.emoji/emoji` | `emoji`: one emoji | typed into the app in front, see Levels |
| `app.keycrate.emoji/type` | `text`: any text | typed into the app in front |
| `app.keycrate.system-stats/cpu`, `…/memory`, `…/storage` | `volume` for storage: a path | press for Activity Monitor or Disk Utility |

Configs from before these were extensions still work: KeyCrate reads `open`, `volumeUp`, `volumeDown`, `mute`, `input` and `text` as these actions, and writes them that way when it saves.

The hotkey is `"hotkey": "cmd+space"` (JSON only for now). Pick a shortcut no other app uses: macOS lets several apps register the same one, and both react. With Raycast also on ⌘Space, for example, your typing goes nowhere after the deck closes until you click.

## Look

The plate under the keys follows their shape: split halves stay split, empty corners stay empty, and a key taken out of the middle leaves a hole.

In `config.json`:

- `"look"`: `"tile"` (default; like a Stream Deck), `"keycap"` (like Mac keys) or `"glass"` (Liquid Glass). While Reduce transparency is on (System Settings → Accessibility → Display), macOS draws Glass solid.
- `"appearance"`: `"system"` (default), `"dark"` or `"light"`.
- `"decks"`: per keyboard, a different `look` or `appearance`, and `hidden` keys taken off the deck, for example `{"dygma-raise": {"appearance": "light", "hidden": ["fn", "☰"]}}`.

Settings opens on the deck of the keyboard you type on, like a keyboard configurator: the deck as big as the window allows with its levels above it, under it a panel that keeps its height, so the deck never moves, and on the right an inspector. A rail on the left switches to Extensions and to Settings (General and Keyboards).

- **The deck menu** (top left): every deck, and New Deck…, Copy Deck, Export… and, for your own decks, Move Deck to Trash (you can get it back from the Trash).
- **Keys** (top middle): pick Main or a level above the deck. Click a key, then an action in the panel's list (it has a search field), or drag an action onto any key. Remove Action under the list takes it off again. Next to the list: what the key's action needs, and the key's look. Drag a key onto another to move its action there; if that one has an action too, they trade places. ⌘-click several keys to give them one look or color together.
- **Layout** (top middle): hide keys you don't use, or, on your own decks, move, resize, add and remove keys.
- **The inspector** (the button top right): the level's name, shortcut and what its empty keys do; the deck's look, appearance, key labels and where on the screen it shows up; and which keyboards show this deck.

When you change a look, appearance or the key size, a real deck shows it at the bottom of the screen for a few seconds, as 9 × 4 of your own keys. Show on Screen shows it again.

Per key, next to its action:

- `"color"`: the key's background, like `"#C8352E"`. Without one, its action picks it: green for volume, orange for mute, and so on.
- `"icon"`: `"app"` (default for apps: the app's own icon over the whole key, or whole in the middle of a wider key), `"favicon"` (for a key that opens a web page: KeyCrate downloads the site's icon to `~/.config/keycrate/favicons`), `"symbol"` or `"image"` (with `"image"` and `"favicon"`, the picture's file path).
- `"symbol"`: any SF Symbol name, instead of the default.
- `"look"`: this key's own look.
- `"showLetter"` and `"showTitle"`: `false` hides them.

## Your own decks

New Deck… in the deck menu starts from a blank grid or from a copy of any deck. A deck that ships with KeyCrate has Copy Deck in that menu and on Layout.

- **Keys sit where they sit on your keyboard:** a 3 × 3 grid is Q W E, A S D, Z X C, and a fourth row starts at 1. Keys past the rows take the next free one from 1–0, Q–P, A–L, Z–/.
- **Editing:** on Layout, drag a key to move it, or its corner to resize it, in ¼ keys, the steps of the numbers next to it. Add Key and Remove Key are on the left.
- **The list of actions:** on Keys. Drag an action onto a key, or between the keys of your own deck to make a new key with it.
- **Exact numbers:** X, Y, width and height, in keys. Half steps make the MacBook's small arrows, and a second part makes an L-shaped Enter.
- **Key to press:** click it, then press the key that should press this one.
- **Removing keys:** leaves gaps and holes, and the plate follows any shape: a cross, a C, a strip, an L in the corner of the screen.

**Sharing:** Export… in the deck menu saves its layout as a file. In New Deck…, Import a File… reads one back, or reads a keyboard from [keyboard-layout-editor.com](http://www.keyboard-layout-editor.com) (its Download JSON). Legends find their keys (Esc, Tab, Shift, letters, digits); any other legend takes the next free key.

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
            "keys": {"q": {"action": "extension", "target": "app.keycrate.emoji/emoji", "settings": {"emoji": "😂"}}, "d": {"action": "back"}}}],
"keys": {"d": {"action": "level", "target": "level-2"}}
```

- Emoji keys type their emoji or text into the app in front. That needs Accessibility access, which macOS asks for once; until then, the text goes to the clipboard. Hold Shift to type several in a row.
- `"fallThrough": true` lets keys without an action on the level do what they do on the main level.
- `nextLevel` and `previousLevel` go through Main and every level in order, and round again. Put them on Main: they work on every level, unless a level uses that key for something else.

## The command line and AI assistants

KeyCrate's own binary is a command line. The running app does the work, so the config has a single writer:

```sh
KC=/Applications/KeyCrate.app/Contents/MacOS/KeyCrate
$KC keys                                       # what each key of your deck does
$KC set o system-stats/cpu --title CPU         # an extension action
$KC set f apps/open --app /System/Library/CoreServices/Finder.app   # or short: open <path>
$KC set q text 🎉 --level level-2
$KC clear g
$KC search hue && $KC install app.keycrate.hue  # installing waits for your OK in KeyCrate
$KC guide                                      # how to build an extension, for your AI assistant
$KC check path/to/extension --press toggle     # runs an extension like the deck does and says what's wrong
```

Settings → General → AI assistants adds the KeyCrate skill to Claude Code (`~/.claude/skills/keycrate`). Then you can ask it to "put CPU on O". It changes keys with this command, and it installs an extension only after you click Install in KeyCrate.

## Extensions

An extension is a small WebAssembly program (WASI 0.1, so Rust, Go, C, Zig…) with a `manifest.json`:
- KeyCrate runs it inside its own process with [WasmKit](https://github.com/swiftwasm/WasmKit) while the deck is open, and talks to it in JSON lines over stdin/stdout. It also runs for a moment whenever KeyCrate readies the deck (at launch, after a change), and KeyCrate keeps what its keys show, so they're drawn from the deck's first frame.
- It puts content on keys (title, SF Symbol, an app's icon, meter), and asks KeyCrate for the rest: CPU, memory and disk numbers, the volume, the keyboard layout, HTTP to the hosts its manifest lists, opening an app or URL. Opening something and changing the volume or layout work only after a press of its key. It sees no files but its own `/data` folder.
- **Bundled:** everything on a key is an extension, KeyCrate's own too, each a short Rust program in `Extensions/`: Apps (an app, file or folder, with its icon), Links, Audio (volume up and down as one slider, and mute), Keyboard Layout, Emoji & Text (types an emoji, or a text), and System Stats (CPU, memory and free space on the startup disk or a volume you pick; pressed, they open Activity Monitor or Disk Utility).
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
