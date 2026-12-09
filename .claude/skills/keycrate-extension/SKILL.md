---
name: keycrate-extension
description: Build or change a KeyCrate extension, a small WebAssembly program that puts live info or an action on a key of the KeyCrate deck (e.g. "make a KeyCrate key that shows my battery", "a key that toggles my Hue lights", "a key with the weather"). Use whenever someone wants a new KeyCrate key or extension, or to fix one.
---

# Build a KeyCrate extension

KeyCrate is a Mac menu bar app: a hotkey shows a deck shaped like the keyboard, and each key runs an action. An extension adds actions with live content: a title, an SF Symbol and a meter on the key, and something that happens when it's pressed.

An extension is a **WebAssembly program for WASI 0.1** (`wasm32-wasip1`), so any language that compiles to that works: Rust (recommended: small and fast), Go, TinyGo, C, Zig. KeyCrate runs it inside its own process while the deck is open. It reads events as JSON lines on stdin and writes JSON lines on stdout. It has no network and no files of its own: it asks KeyCrate, which allows only what the manifest declares.

## 1. Folder

```
com.example.weather/
├── manifest.json
├── plugin.wasm                 built from the source, see 7 and 8
└── Cargo.toml, Cargo.lock, src/main.rs   (or go.mod, main.go)
```

Installed extensions live in `~/.config/keycrate/extensions/<id>/`; there, only manifest.json and plugin.wasm are needed.

## 2. manifest.json

```json
{
  "id": "com.example.weather",
  "name": "Weather",
  "version": "1.0.0",
  "author": "Your Name",
  "description": "The temperature where you are. Press for the forecast.",
  "network": ["api.open-meteo.com"],
  "actions": [
    { "id": "now", "name": "Temperature", "symbol": "thermometer.medium",
      "settings": [ { "key": "place", "title": "Latitude, longitude" } ] }
  ]
}
```

- `id`: reverse-DNS, lowercase, globally unique. In the marketplace, the folder is named like it.
- `version`: raise it with every change, so KeyCrate offers the update.
- `network`: every host the extension talks to, and nothing more. KeyCrate refuses all others, and the user agrees to the list before installing. Entries are host names (`api.example.com`), a domain with its subdomains (`*.example.com`), or `local` for the user's own network: private IPv4 addresses and `.local` names, such as a Hue Bridge. Internet hosts need `https://`; `local` may use plain `http://`. Leave `network` out if it needs none.
- `actions`: what the user can put on a key. `symbol` is an SF Symbol, shown until the extension sends its own.
- `settings`: text fields that KeyCrate shows for the key in Settings; their values arrive with every event. `"type": "volume"` shows a menu of the mounted volumes instead; its value is a path, empty for the startup disk.

## 3. Events in (stdin)

```json
{"event": "appear", "key": "o", "action": "now", "settings": {"place": "52.52,13.41"}}
{"event": "tick"}
{"event": "press", "key": "o", "action": "now", "settings": {"place": "52.52,13.41"}}
{"event": "response", "id": "1", "status": 200, "body": "{…}", "headers": {"content-type": "application/json"}}
```

- `appear`: one per key that shows one of your actions, when the deck opens. `key` is the key's legend in lowercase; it names the key in your replies.
- `tick`: once a second while the deck is open, the first one 0.4 s after it opens. Live keys update on it; you need no timer.
- `press`: the user pressed that key. The deck usually closes on a press; what you still do (a request, then another) may finish.
- `response`: the answer to one of your requests, with its `id`. See 5.
- **EOF on stdin**: the deck is gone and nothing you asked for is still open. Return from `main`. After 2 more seconds KeyCrate stops you.

## 4. Lines out (stdout)

```json
{"key": "o", "title": "21°", "symbol": "sun.max.fill", "level": 0.4}
{"key": "o", "open": "https://open-meteo.com"}
```

- `title`: short text under the icon (a key is small: about 10 characters).
- `symbol`: any SF Symbol name.
- `level` (0 to 1): fills the key from the bottom like a meter.
- `open`: KeyCrate opens that app, file or URL.
- Omitted fields keep their last value. Send a line when something changes; once a second at most.
- Write each line in one go and flush it. Write nothing else to stdout; stderr is for your debugging.

## 5. Requests to KeyCrate

A line with `"request"` asks KeyCrate for something. The answer arrives on stdin as a `response` event with the same `id` (a string you choose), so other events can come in between.

**http**, only to hosts in `network`, text bodies, 4 MB at most:

```json
{"id": "1", "request": "http", "method": "PUT", "url": "http://192.168.1.20/api/abc/lights/1/state",
 "headers": {"Content-Type": "application/json"}, "body": "{\"on\":true}", "timeout": 3}
```

Answer: `{"event": "response", "id": "1", "status": 200, "body": "…", "headers": {…}}`, or `{"event": "response", "id": "1", "error": "…"}` when there was no response (timeout, host not allowed, no network). `method` defaults to GET, `timeout` to 10 seconds, which is also the most.

**system**, no permission needed:

```json
{"id": "s", "request": "system", "volume": "/Volumes/Backup"}
```

Answer: `{"event": "response", "id": "s", "cpu": 0.12, "memory": 0.62, "disk": {"free": 182000000000, "total": 994000000000}}`. `cpu` is the share of CPU time in use since your previous system request (missing in the first quarter second), `memory` the share of memory in use, `disk` the free and total bytes of `volume` (default `/`), or `null` when nothing is mounted there.

## 6. What else the extension has

- **/data**: a folder of its own that stays between deck openings. Use normal file APIs: `/data/state.json`. It is the only folder it can see.
- **Environment**: `LANG` is the user's locale (`de_DE.UTF-8`), `KEYCRATE_DECIMAL` their decimal separator (`.` or `,`).
- **Clocks and random numbers** work as usual. There are no threads, no sockets and no other files.
- **Limits**: 256 MB of memory. One that doesn't end after EOF is stopped.

## 7. Rust template

`cargo new weather`, add `serde_json = "1"` under `[dependencies]` in Cargo.toml, then src/main.rs:

```rust
use serde_json::{json, Value};
use std::collections::{HashMap, VecDeque};
use std::io::{self, Lines, StdinLock, Write};

/// One line per message, flushed: KeyCrate reads lines, and a buffered one arrives late.
fn send(message: Value) {
    let mut out = io::stdout().lock();
    let _ = writeln!(out, "{message}");
    let _ = out.flush();
}

/// Events from stdin. While we wait for answers to our requests, other events wait in a queue.
struct Events { stdin: Lines<StdinLock<'static>>, waiting: VecDeque<Value>, next_id: u64 }

impl Events {
    fn next(&mut self) -> Option<Value> { self.waiting.pop_front().or_else(|| self.read()) }

    fn read(&mut self) -> Option<Value> {
        loop {
            let line = self.stdin.next()?.ok()?; // EOF: the deck is gone, we're done
            if let Ok(event) = serde_json::from_str(&line) { return Some(event); }
        }
    }

    /// Sends HTTP requests together; returns each response body as JSON, in order, or None without a response.
    fn http(&mut self, requests: Vec<Value>) -> Vec<Option<Value>> {
        let mut ids = Vec::new();
        for mut request in requests {
            self.next_id += 1;
            request["id"] = json!(self.next_id.to_string());
            request["request"] = json!("http");
            ids.push(self.next_id.to_string());
            send(request);
        }
        let mut answers: HashMap<String, Value> = HashMap::new();
        while answers.len() < ids.len() {
            let Some(event) = self.read() else { break };
            match event["id"].as_str() {
                Some(id) if event["event"] == "response" && ids.iter().any(|i| i == id) => { answers.insert(id.to_string(), event); }
                _ => self.waiting.push_back(event),
            }
        }
        ids.iter().map(|id| answers.get(id).and_then(|a| serde_json::from_str(a["body"].as_str()?).ok())).collect()
    }
}

fn main() {
    let mut events = Events { stdin: io::stdin().lines(), waiting: VecDeque::new(), next_id: 0 };
    let mut keys: HashMap<String, String> = HashMap::new(); // deck key → its "place" setting
    let mut ticks = 0;
    while let Some(event) = events.next() {
        let key = event["key"].as_str().unwrap_or_default().to_string();
        match event["event"].as_str().unwrap_or_default() {
            "appear" => {
                let place = event["settings"]["place"].as_str().filter(|p| !p.is_empty()).unwrap_or("52.52,13.41");
                keys.insert(key, place.to_string());
            }
            "tick" => {
                ticks += 1;
                if ticks % 60 != 1 { continue } // weather changes slowly: on the first tick, then once a minute
                for (key, place) in &keys {
                    let (lat, lon) = place.split_once(',').unwrap_or(("52.52", "13.41"));
                    let url = format!("https://api.open-meteo.com/v1/forecast?latitude={}&longitude={}&current=temperature_2m", lat.trim(), lon.trim());
                    let answer = events.http(vec![json!({"url": url, "timeout": 5})]).remove(0);
                    match answer.and_then(|body| body["current"]["temperature_2m"].as_f64()) {
                        Some(celsius) => send(json!({"key": key, "title": format!("{celsius:.0}°"), "symbol": "thermometer.medium"})),
                        None => send(json!({"key": key, "title": "—"})),
                    }
                }
            }
            "press" => send(json!({"key": key, "open": "https://open-meteo.com"})),
            _ => {}
        }
    }
}
```

Build with `rustup target add wasm32-wasip1` once, then `cargo build --release --target wasm32-wasip1`, and copy `target/wasm32-wasip1/release/weather.wasm` to `plugin.wasm`. For a small module (about 150 KB) add to Cargo.toml:

```toml
[profile.release]
opt-level = "s"
lto = true
strip = true
```

A complete real one is Philips Hue in the marketplace (`extensions/app.keycrate.hue` in github.com/sarensw/keycrate-marketplace): pairing, a key saved in /data, several requests at once.

## 8. Go template

Go needs no extra packages. Build with `GOOS=wasip1 GOARCH=wasm go build -o plugin.wasm .` (Go 1.21 or later). Its modules are bigger and start slower than Rust's: about 3 MB and 90 ms.

```go
package main

import (
	"bufio"
	"encoding/json"
	"fmt"
	"os"
)

type event struct {
	Event    string            `json:"event"`
	Key      string            `json:"key"`
	Action   string            `json:"action"`
	Settings map[string]string `json:"settings"`
	ID       string            `json:"id"`
	CPU      *float64          `json:"cpu"`
}

// One line per message, written in one go.
func send(message map[string]any) {
	line, _ := json.Marshal(message)
	os.Stdout.Write(append(line, '\n'))
}

func main() {
	keys := map[string]bool{}
	in := bufio.NewScanner(os.Stdin)
	for in.Scan() { // ends at EOF: the deck is gone
		var e event
		if json.Unmarshal(in.Bytes(), &e) != nil {
			continue
		}
		switch e.Event {
		case "appear":
			keys[e.Key] = true
		case "tick":
			send(map[string]any{"id": "cpu", "request": "system"})
		case "response":
			if e.CPU != nil {
				for key := range keys {
					send(map[string]any{"key": key, "title": fmt.Sprintf("%.0f%%", *e.CPU*100), "level": *e.CPU})
				}
			}
		case "press":
			send(map[string]any{"key": e.Key, "open": "/System/Applications/Utilities/Activity Monitor.app"})
		}
	}
}
```

To wait for a response in the middle of handling an event, do as the Rust template does: keep reading lines, and queue the events that aren't your response.

## 9. Test

`keycrate` is KeyCrate's own binary: `KC=/Applications/KeyCrate.app/Contents/MacOS/KeyCrate`.

```sh
$KC check path/to/com.example.weather                       # appear, two ticks, EOF; prints every line both ways
$KC check path/to/com.example.weather --press now --place "48.14,11.58"   # also a press, and a setting
```

It runs the extension the way the deck does, with real requests, and ends with `OK` or a list of problems. Fix them and run it again. A press really happens (lights switch), but `open` is only printed.

## 10. Use it

Copy manifest.json and plugin.wasm to `~/.config/keycrate/extensions/<id>/`. KeyCrate picks it up right away. Open the deck (⌘Space), press ⌘, for Settings, click a key, and choose the action under the extension's name. Or with the command: `$KC set o com.example.weather/now --place "48.14,11.58"`.

## 11. Publish

Open a pull request to github.com/sarensw/keycrate-marketplace that adds `extensions/<id>/` with manifest.json and the source (Cargo.toml and Cargo.lock, or go.mod), without plugin.wasm: the marketplace builds that from the source. After review and merge, it shows up in every KeyCrate under Settings → Extensions → Browse.

## Rules

- First reply within a second of `appear` or the first `tick`.
- No UI of its own. The key is the UI; `open` hands off to an app or a web page.
- List every host in `network`, and send the user's settings or data only to the service they are for.
- Never show secrets in `title`. Keep tokens, the user's or a service's, in `/data`.
- Ask a service only as often as it allows: count ticks to space requests out.
