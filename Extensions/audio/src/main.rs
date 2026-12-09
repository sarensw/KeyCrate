// KeyCrate extension: volume up and down, as one slider over both keys, and mute.
// Protocol: .claude/skills/keycrate-extension/SKILL.md in the KeyCrate repo.
use serde_json::{json, Value};
use std::collections::HashMap;
use std::io::{self, BufRead, Write};

/// One line per message, flushed: KeyCrate reads lines, and a buffered one arrives late.
fn send(message: Value) {
    let mut out = io::stdout().lock();
    let _ = writeln!(out, "{message}");
    let _ = out.flush();
}

/// Every key from the volume (0 to 1). With a volume up and a volume down key on the deck, the two form one slider:
/// down fills up to 50 %, up from there to 100 %. A title of "" means none.
fn show(keys: &HashMap<String, String>, volume: f64, muted: bool) {
    let slider = keys.values().any(|a| a == "up") && keys.values().any(|a| a == "down");
    let percent = format!("{}%", (volume * 100.0).round());
    for (key, action) in keys {
        send(match action.as_str() {
            "up" if slider => json!({"key": key, "title": percent, "level": (volume * 2.0 - 1.0).max(0.0)}),
            "down" if slider => json!({"key": key, "title": "", "level": (volume * 2.0).min(1.0)}),
            "up" | "down" => json!({"key": key, "title": percent, "level": volume}),
            _ => json!({"key": key, "title": if muted { "Muted" } else { "" },
                        "symbol": if muted { "speaker.slash.fill" } else { "speaker.fill" }}),
        });
    }
}

fn main() {
    let mut keys: HashMap<String, String> = HashMap::new(); // key → "up", "down" or "mute"
    let read = json!({"id": "audio", "request": "audio"});
    let mut asked = false; // one question at a time: the keys of a burst of appears share the answer
    for line in io::stdin().lock().lines().map_while(Result::ok) { // ends at EOF
        let Ok(event) = serde_json::from_str::<Value>(&line) else { continue };
        let key = event["key"].as_str().unwrap_or_default().to_string();
        match event["event"].as_str().unwrap_or_default() {
            "appear" => {
                keys.insert(key, event["action"].as_str().unwrap_or_default().to_string());
                if !std::mem::replace(&mut asked, true) {
                    send(read.clone());
                }
            }
            "tick" if !asked => { // the keyboard's own volume keys work meanwhile too
                asked = true;
                send(read.clone());
            }
            // KeyCrate steps like the volume keys (16 steps, up turns the sound back on) and answers the new volume.
            "press" => send(match event["action"].as_str() {
                Some("up") => json!({"id": "audio", "request": "audio", "step": 1}),
                Some("down") => json!({"id": "audio", "request": "audio", "step": -1}),
                _ => json!({"id": "audio", "request": "audio", "muted": "toggle"}),
            }),
            "response" => {
                asked = false;
                if let (Some(volume), Some(muted)) = (event["volume"].as_f64(), event["muted"].as_bool()) {
                    show(&keys, volume, muted);
                }
            }
            _ => {}
        }
    }
}
