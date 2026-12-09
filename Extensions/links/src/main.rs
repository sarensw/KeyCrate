// KeyCrate extension: a key that opens a web page or any other link.
// Protocol: .claude/skills/keycrate-extension/SKILL.md in the KeyCrate repo.
use serde_json::{json, Value};
use std::io::{self, BufRead, Write};

/// One line per message, flushed: KeyCrate reads lines, and a buffered one arrives late.
fn send(message: Value) {
    let mut out = io::stdout().lock();
    let _ = writeln!(out, "{message}");
    let _ = out.flush();
}

/// "github.com" for https://user@github.com:443/sarensw?tab=1: what a key has room for.
fn host(url: &str) -> &str {
    let rest = url.split_once("://").map_or(url, |(_, rest)| rest);
    let authority = rest.split(|c| matches!(c, '/' | '?' | '#')).next().unwrap_or_default();
    let host = authority.rsplit_once('@').map_or(authority, |(_, host)| host);
    let host = if host.starts_with('[') { host } else { host.split(':').next().unwrap_or_default() }; // IPv6 keeps its colons
    if host.is_empty() { url } else { host }
}

fn main() {
    for line in io::stdin().lock().lines().map_while(Result::ok) { // ends at EOF
        let Ok(event) = serde_json::from_str::<Value>(&line) else { continue };
        let key = &event["key"];
        let url = event["settings"]["url"].as_str().unwrap_or_default().trim();
        if url.is_empty() {
            continue; // no link yet: the key keeps the action's own symbol and name
        }
        match event["event"].as_str() {
            Some("appear") => send(json!({"key": key, "title": host(url)})),
            Some("press") => send(json!({"key": key, "open": url})),
            _ => {}
        }
    }
}
