// KeyCrate extension: a key that switches the keyboard layout and shows the one you type with.
// Protocol: .claude/skills/keycrate-extension/SKILL.md in the KeyCrate repo.
use serde_json::{json, Value};
use std::collections::BTreeSet;
use std::io::{self, BufRead, Write};

/// One line per message, flushed: KeyCrate reads lines, and a buffered one arrives late.
fn send(message: Value) {
    let mut out = io::stdout().lock();
    let _ = writeln!(out, "{message}");
    let _ = out.flush();
}

fn main() {
    let mut keys = BTreeSet::new();
    let read = json!({"id": "layout", "request": "input"});
    let mut asked = false; // one question at a time: the keys of a burst of appears share the answer
    for line in io::stdin().lock().lines().map_while(Result::ok) { // ends at EOF
        let Ok(event) = serde_json::from_str::<Value>(&line) else { continue };
        match event["event"].as_str().unwrap_or_default() {
            "appear" => {
                keys.insert(event["key"].as_str().unwrap_or_default().to_string());
                if !std::mem::replace(&mut asked, true) {
                    send(read.clone());
                }
            }
            "tick" if !asked => { // ⌃Space or the menu bar may switch it meanwhile
                asked = true;
                send(read.clone());
            }
            "press" => {
                // The layout the key is set to, or the next one: KeyCrate answers with the layout in use after it.
                let layout = event["settings"]["layout"].as_str().filter(|l| !l.is_empty()).unwrap_or("next");
                send(json!({"id": "layout", "request": "input", "select": layout}));
            }
            "response" => {
                asked = false;
                if let Some(name) = event["name"].as_str() {
                    for key in &keys {
                        send(json!({"key": key, "title": name}));
                    }
                }
            }
            _ => {}
        }
    }
}
