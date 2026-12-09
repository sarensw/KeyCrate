// KeyCrate extension: live CPU, memory and free disk space on a key.
// Protocol (.claude/skills/keycrate-extension/SKILL.md): one JSON object per line on stdin, one per line on stdout.
use serde_json::{json, Value};
use std::collections::{BTreeSet, HashMap};
use std::io::{self, BufRead, Write};

/// What a key on the deck shows: "cpu", "memory" or "storage", and for storage the volume (none = the startup disk).
struct Key {
    action: String,
    volume: String,
}

/// One line per message, flushed: KeyCrate reads lines, and a buffered one arrives late.
fn send(message: Value) {
    let mut out = io::stdout().lock();
    let _ = writeln!(out, "{message}");
    let _ = out.flush();
}

/// "182 GB", "8.5 GB", "1.8 TB": short enough for a key, in decimal units like Finder's.
fn bytes(count: f64, decimal: &str) -> String {
    let gb = count / 1e9;
    let (value, unit) = if gb < 1000.0 { (gb, "GB") } else { (gb / 1000.0, "TB") };
    let text = if value < 10.0 { format!("{value:.1}") } else { format!("{value:.0}") };
    format!("{} {unit}", text.replace('.', decimal))
}

fn main() {
    // "8.5" or "8,5", as the user writes numbers.
    let decimal = std::env::var("KEYCRATE_DECIMAL").unwrap_or_else(|_| ".".to_string());
    let mut keys: HashMap<String, Key> = HashMap::new();
    for line in io::stdin().lock().lines().map_while(Result::ok) { // ends at EOF: the deck closed
        let Ok(event) = serde_json::from_str::<Value>(&line) else { continue };
        let key = event["key"].as_str().unwrap_or_default().to_string();
        let action = event["action"].as_str().unwrap_or_default().to_string();
        match event["event"].as_str().unwrap_or_default() {
            "appear" => {
                let volume = event["settings"]["volume"].as_str().filter(|v| !v.is_empty()).unwrap_or("/");
                keys.insert(key, Key { action, volume: volume.to_string() });
            }
            "tick" => {
                // One request per volume on the deck; every answer also has CPU and memory. The id says which volume.
                let mut volumes: BTreeSet<&str> = keys.values().filter(|k| k.action == "storage").map(|k| k.volume.as_str()).collect();
                if volumes.is_empty() {
                    volumes.insert("/");
                }
                for volume in volumes {
                    send(json!({"id": volume, "request": "system", "volume": volume}));
                }
            }
            "response" => {
                let volume = event["id"].as_str().unwrap_or("/");
                for (key, k) in &keys {
                    match k.action.as_str() {
                        "cpu" | "memory" => {
                            if let Some(share) = event[k.action.as_str()].as_f64() {
                                send(json!({"key": key, "title": format!("{}%", (share * 100.0).round()), "level": share}));
                            }
                        }
                        "storage" if k.volume == volume => {
                            let disk = &event["disk"];
                            match (disk["free"].as_f64(), disk["total"].as_f64()) {
                                (Some(free), Some(total)) if total > 0.0 => {
                                    send(json!({"key": key, "title": bytes(free, &decimal), "level": 1.0 - free / total}))
                                }
                                _ => send(json!({"key": key, "title": "—", "level": 0})), // not connected
                            }
                        }
                        _ => {}
                    }
                }
            }
            "press" => {
                let app = if action == "storage" { "Disk Utility" } else { "Activity Monitor" };
                send(json!({"key": key, "open": format!("/System/Applications/Utilities/{app}.app")}));
            }
            _ => {}
        }
    }
}
