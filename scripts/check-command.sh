#!/bin/sh
# Checks the keycrate command line against build/KeyCrate.app: starts a second KeyCrate with its own home,
# changes keys through the command, checks the answers and the saved config, then quits it.
set -e
cd "$(dirname "$0")/.."
B=build/KeyCrate.app/Contents/MacOS/KeyCrate
H=$(mktemp -d)
mkdir -p "$H/.config/keycrate"
echo '{"keys": {}, "levels": [{"id": "level-2", "name": "Two"}]}' > "$H/.config/keycrate/config.json"
CFFIXED_USER_HOME=$H "$B" >/dev/null 2>&1 &
APP=$!
trap 'kill $APP; wait $APP 2>/dev/null || true; rm -rf "$H"' EXIT
kc() { CFFIXED_USER_HOME=$H "$B" "$@"; }       # the command for the test home only, never your own KeyCrate
until kc keys >/dev/null 2>&1; do :; done     # until it listens
fail() { echo "FAIL: $1"; exit 1; }
[ "$(kc set g open /System/Applications/Calculator.app)" = "G: app.keycrate.apps/open (Open app or file, Apps) --app /System/Applications/Calculator.app" ] || fail "set"
[ "$(kc set o system-stats/cpu --title CPU)" = "O: app.keycrate.system-stats/cpu (CPU usage, System Stats), titled CPU" ] || fail "extension"
[ "$(kc set q emoji "🎉" --level level-2)" = "Q: app.keycrate.emoji/emoji (Type emoji, Emoji & Text) --emoji 🎉" ] || fail "level"
[ "$(kc set q text "Hi there" --level level-2)" = "Q: app.keycrate.emoji/type (Type text, Emoji & Text) --text \"Hi there\"" ] || fail "text"
[ "$(kc set h goToFolder)" = "H: goToFolder" ] || fail "go to folder"
kc set z bogus 2>/dev/null && fail "an unknown action must fail"
kc set o system-stats/cpu --colour red 2>/dev/null && fail "an unknown option must fail"
[ "$(kc clear g)" = "G: free" ] || fail "clear"
grep -q '"target" : "app.keycrate.system-stats/cpu"' "$H/.config/keycrate/config.json" || fail "saved"
echo '{"name": "Three", "keys": [{"label": "Q", "code": 12, "x": 0, "y": 0}, {"label": "W", "code": 13, "x": 1, "y": 0}, {"label": "E", "code": 14, "x": 2, "y": 0}]}' > "$H/three.json"
(cd "$H" && CFFIXED_USER_HOME=$H "$OLDPWD/$B" import three.json) | grep -q "^Added deck three: Three, keys Q W E" || fail "import (a relative path)"
kc show three | grep -q "shows Three$" || fail "show"
kc decks | grep -q "^three	Three, yours (shown on the keyboard you type on)$" || fail "decks"
kc set o text hi --color 2>/dev/null && fail "an option without a value must fail"
# A hand edit made while KeyCrate runs survives the next command.
sed -i '' 's/"keys" : {/"keys" : { "v" : { "action" : "mute" },/' "$H/.config/keycrate/config.json"
kc set w volumeUp >/dev/null && grep -q '"v" : {' "$H/.config/keycrate/config.json" || fail "a hand edit was saved over"
# A config.json that doesn't parse: commands fail and leave it alone.
echo '{' > "$H/.config/keycrate/config.json"
kc set w mute 2>/dev/null && fail "a broken config must fail"
[ "$(cat "$H/.config/keycrate/config.json")" = "{" ] || fail "a broken config was overwritten"
echo "command line: ok"
