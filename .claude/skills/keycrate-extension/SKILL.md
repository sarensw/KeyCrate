---
name: keycrate-extension
description: Build or change a KeyCrate extension, a small native Swift program that puts live info or an action on a key of the KeyCrate deck (e.g. "make a KeyCrate key that shows my battery", "a key that toggles my Hue lights"). Use whenever someone wants a new KeyCrate key or extension, or to fix one.
---

# Build a KeyCrate extension

A KeyCrate extension is a folder with two things: a `manifest.json` and one compiled executable. KeyCrate starts the executable when the deck opens, if a key uses it, and closes its stdin when the deck closes. While the deck is closed, an extension costs nothing.

They talk in **JSON lines**: one JSON object per line on stdin, and one per line on stdout.

## 1. Folder

`~/.config/keycrate/extensions/<name>/` contains:

- `manifest.json`
- `<executable>`, built from `main.swift`
- `Info.plist`, which gives the sandbox an identity
- `sandbox.entitlements`

## 2. manifest.json

```json
{
  "id": "com.example.battery",
  "name": "Battery",
  "version": "1.0.0",
  "author": "Your Name",
  "description": "Battery level on a key.",
  "executable": "battery",
  "actions": [
    { "id": "level", "name": "Battery level", "symbol": "battery.75percent",
      "settings": [ { "key": "warnBelow", "title": "Warn below (%)" } ] }
  ]
}
```

- `id`: reverse-DNS and globally unique.
- `symbol`: an SF Symbol name, shown until the extension sends its own.
- Every press closes the deck. For more presses the user holds Shift: the deck stays until they let go. That's their choice, not the extension's.
- `settings`: text fields that KeyCrate shows in Settings. The values arrive with every event; an empty one is left out.
- A setting with `"type": "volume"` is a menu of the mounted volumes instead. Its value is the volume's path, like `/Volumes/Backup`, and it's left out for the startup disk.

## 3. Protocol

KeyCrate sends these on stdin:

```json
{"event": "appear", "key": "o", "action": "level", "settings": {"warnBelow": "20"}}
{"event": "press",  "key": "o", "action": "level", "settings": {"warnBelow": "20"}}
```

- `appear`: one per key that shows one of your actions, when the deck opens. `key` is the key's legend (lowercased) and identifies the key in your replies.
- `press`: the user pressed that key.
- EOF on stdin: the deck closed. Finish what is queued, then exit. KeyCrate kills you after 2 seconds.

You send these on stdout:

```json
{"key": "o", "title": "76%", "symbol": "battery.75percent", "level": 0.76}
{"key": "o", "open": "/System/Applications/Utilities/Activity Monitor.app"}
```

- `title`: the short text under the icon.
- `symbol`: an SF Symbol.
- `level` (0–1): fills the key from the bottom like a meter.
- `open`: KeyCrate opens that app, file or URL for you. This also works from the sandbox.
- Omitted fields keep their last value. Send updates as often as they change; once a second is plenty.

## 4. main.swift template

```swift
import Foundation

var keys: [String: String] = [:]  // deck key → action id

/// Never use print(): stdout is a pipe, so it buffers and updates arrive late.
func send(_ message: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
    FileHandle.standardOutput.write(data + Data([0x0A]))
}

func update() {
    for (key, _) in keys {
        send(["key": key, "title": "Hello"])
    }
}

func handle(_ line: String) {
    guard let event = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
          let key = event["key"] as? String, let action = event["action"] as? String else { return }
    switch event["event"] as? String {
    case "appear": keys[key] = action; update()
    case "press": send(["key": key, "open": "https://example.com"])
    default: break
    }
}

DispatchQueue.global().async {
    while let line = readLine() { DispatchQueue.main.async { handle(line) } }
    DispatchQueue.main.async { exit(0) } // after queued events, e.g. a press
}
let timer = Timer(timeInterval: 1, repeats: true) { _ in update() }
RunLoop.main.add(timer, forMode: .common)
RunLoop.main.run()
```

There is a complete example in the KeyCrate repo at `Extensions/system-stats/main.swift`: live CPU and memory, with a press that opens Activity Monitor.

## 5. Sandbox files

`Info.plist`:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.example.battery</string>
</dict></plist>
```

`sandbox.entitlements`: start with only the sandbox, and add what the extension really needs. For example, add `com.apple.security.network.client` for web APIs.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>com.apple.security.app-sandbox</key><true/>
</dict></plist>
```

## 6. Build, sign, test

```sh
cd ~/.config/keycrate/extensions/battery
swiftc -O -target "$(uname -m)-apple-macos26.4" main.swift -o battery -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker Info.plist
codesign --force --sign - --entitlements sandbox.entitlements --identifier com.example.battery battery
# act like KeyCrate: appear, wait, press, then EOF
(printf '%s\n' '{"event":"appear","key":"o","action":"level","settings":{}}'; sleep 2; \
 printf '%s\n' '{"event":"press","key":"o","action":"level","settings":{}}') | ./battery
```

Check three things:
- JSON lines come back within a second.
- The press produces its reply.
- The process exits on its own after EOF.

## 7. Use it

Open the KeyCrate deck (⌘Space), press ⌘, to open Settings, click a key, and pick your action under the extension's name. You can also edit `~/.config/keycrate/config.json` directly:

```json
"o": { "action": "extension", "target": "com.example.battery/level", "settings": { "warnBelow": "20" } }
```

## Rules

- Start fast: the first message should arrive well under a second after `appear`.
- No windows and no UI. The key is the UI. Use `open` to hand off to an app or a URL.
- Write to stdout only through `send` (unbuffered). stderr is for debugging.
- Keep the sandbox and add entitlements only as needed. The marketplace will review them.
- Never send secrets or the user's data in `title`.
