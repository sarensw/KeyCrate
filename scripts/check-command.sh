#!/bin/sh
# Checks the keycrate command line against build/KeyCrate.app: starts a second KeyCrate with its own home,
# changes keys through the command, checks the answers and the saved config, then quits it.
set -e
cd "$(dirname "$0")/.."
B=build/KeyCrate.app/Contents/MacOS/KeyCrate
H=$(mktemp -d)
mkdir -p "$H/.config/keycrate"
echo '{"keys": {}}' > "$H/.config/keycrate/config.json"
CFFIXED_USER_HOME=$H "$B" >/dev/null 2>&1 &
APP=$!
trap 'kill $APP; wait $APP 2>/dev/null; rm -rf "$H"' EXIT
until "$B" keys >/dev/null 2>&1; do :; done   # until it listens
fail() { echo "FAIL: $1"; exit 1; }
[ "$("$B" set g open /System/Applications/Calculator.app)" = "G: open /System/Applications/Calculator.app" ] || fail "set"
[ "$("$B" set o system-stats/cpu --title CPU)" = "O: app.keycrate.system-stats/cpu (CPU usage, System Stats), titled CPU" ] || fail "extension"
[ "$("$B" set q text "🎉" --level emoji)" = "Q: text 🎉" ] || fail "level"
"$B" set z bogus 2>/dev/null && fail "an unknown action must fail"
"$B" set o system-stats/cpu --colour red 2>/dev/null && fail "an unknown option must fail"
[ "$("$B" clear g)" = "G: free" ] || fail "clear"
grep -q '"target" : "app.keycrate.system-stats/cpu"' "$H/.config/keycrate/config.json" || fail "saved"
echo "command line: ok"
