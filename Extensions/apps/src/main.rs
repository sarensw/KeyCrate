// KeyCrate extension: a key that opens an app, a file or a folder, and shows its icon.
// Protocol: .claude/skills/keycrate-extension/SKILL.md in the KeyCrate repo.
use serde_json::{json, Value};
use std::io::{self, BufRead, Write};

/// One line per message, flushed: KeyCrate reads lines, and a buffered one arrives late.
fn send(message: Value) {
    let mut out = io::stdout().lock();
    let _ = writeln!(out, "{message}");
    let _ = out.flush();
}

/// "Safari.app" for /Applications/Safari.app, "Downloads" for ~/Downloads/.
fn file(path: &str) -> &str {
    path.trim_end_matches('/').rsplit('/').next().unwrap_or(path)
}

/// "Safari" for /Applications/Safari.app: the title, like Finder shows it without the extension.
fn name(path: &str) -> &str {
    match file(path).rsplit_once('.') {
        Some((stem, _)) if !stem.is_empty() => stem,
        _ => file(path),
    }
}

/// For keys set to show a symbol instead of the icon. Without access to files, a name without an extension is a folder.
fn symbol(path: &str) -> &'static str {
    const KNOWN: [(&str, &str); 17] = [
        ("Calendar", "calendar"), ("Safari", "safari"), ("Notes", "note.text"), ("Terminal", "terminal"), ("Finder", "folder"),
        ("Mail", "envelope"), ("Music", "music.note"), ("Messages", "message"), ("App Store", "bag"), ("Photos", "photo"),
        ("System Settings", "gearshape"), ("Reminders", "checklist"), ("Maps", "map"), ("Xcode", "hammer"), ("Preview", "eye"),
        ("Calculator", "plusminus"), ("Weather", "cloud.sun"),
    ];
    match KNOWN.iter().find(|(app, _)| *app == name(path)) {
        Some((_, symbol)) => symbol,
        None if file(path).ends_with(".app") => "app",
        None if file(path).contains('.') => "doc",
        None => "folder",
    }
}

fn main() {
    for line in io::stdin().lock().lines().map_while(Result::ok) { // ends at EOF
        let Ok(event) = serde_json::from_str::<Value>(&line) else { continue };
        let key = &event["key"];
        let path = event["settings"]["app"].as_str().unwrap_or_default();
        if path.is_empty() {
            continue; // nothing chosen yet: the key keeps the action's own symbol and name
        }
        match event["event"].as_str() {
            // KeyCrate draws the icon of the file at `icon`: this module can't see the user's files.
            Some("appear") => send(json!({"key": key, "icon": path, "title": name(path), "symbol": symbol(path)})),
            Some("press") => send(json!({"key": key, "open": path})),
            _ => {}
        }
    }
}
