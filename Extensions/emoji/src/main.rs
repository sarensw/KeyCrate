// KeyCrate extension: keys that type an emoji (Type emoji), or a text (Type text), into the app in front.
// Protocol: .claude/skills/keycrate-extension/SKILL.md in the KeyCrate repo.
use serde_json::{json, Value};
use std::io::{self, BufRead, Write};

/// One line per message, flushed: KeyCrate reads lines, and a buffered one arrives late.
fn send(message: Value) {
    let mut out = io::stdout().lock();
    let _ = writeln!(out, "{message}");
    let _ = out.flush();
}

/// An emoji, or a sign like @ or ä, fills the key: KeyCrate draws a symbol that isn't an SF Symbol's name as it is.
/// Text with letters, digits or spaces shows as the key's title.
fn face(key: &Value, text: &str) -> Value {
    if text.chars().any(|c| c.is_whitespace() || c.is_ascii_alphanumeric()) {
        json!({"key": key, "symbol": "text.cursor", "title": text})
    } else {
        json!({"key": key, "symbol": text, "title": ""})
    }
}

fn main() {
    for line in io::stdin().lock().lines().map_while(Result::ok) { // ends at EOF
        let Ok(event) = serde_json::from_str::<Value>(&line) else { continue };
        let key = &event["key"];
        let setting = if event["action"] == "emoji" { "emoji" } else { "text" };
        let text = event["settings"][setting].as_str().unwrap_or_default();
        if text.is_empty() {
            continue; // nothing to type yet: the key keeps the action's own symbol and name
        }
        match event["event"].as_str() {
            Some("appear") => send(face(key, text)),
            Some("press") => send(json!({"key": key, "type": text})), // KeyCrate types it, after a press only
            _ => {}
        }
    }
}
