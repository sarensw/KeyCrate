#!/bin/sh
# Builds build/KeyCrate.app with xcodebuild from project.yml, which also builds the bundled extensions.
# `./build.sh run` also (re)launches it.
set -e
cd "$(dirname "$0")"
# Without the team's certificate, sign to run locally. macOS then asks for Accessibility access again after every build.
team=$(sed -n 's/^DEVELOPMENT_TEAM = //p' Config/Release.xcconfig)
security find-identity -v -p codesigning | grep -q "Developer ID Application: .*($team)" || adhoc="CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM="
xcodegen generate --quiet
# shellcheck disable=SC2086 # two settings, or none
xcodebuild -project KeyCrate.xcodeproj -scheme KeyCrate -configuration Release -destination generic/platform=macOS \
  -derivedDataPath build/DerivedData -quiet $adhoc build
app=build/KeyCrate.app
rm -rf "$app"
mv build/DerivedData/Build/Products/Release/KeyCrate.app "$app" # moved: macOS keeps a list of every copy
echo "built: $app"

# `./build.sh registry [base-url]`: packs the bundled extensions into build/registry: index.json plus one
# zip each, the static layout a marketplace serves. CI will do the same with Developer ID signing + notarization.
if [ "$1" = registry ]; then
  out=build/registry
  rm -rf "$out" && mkdir -p "$out"
  for dir in "$app"/Contents/Resources/Extensions/*/; do
    dir=${dir%/}
    ditto -c -k --keepParent "$dir" "$out/$(plutil -extract id raw "$dir/manifest.json")-$(plutil -extract version raw "$dir/manifest.json").zip"
  done
  python3 -I - "$out" "${2:-file://$PWD/$out}" "$app/Contents/Resources/Extensions" <<'PY'
import hashlib, json, os, plistlib, subprocess, sys
out, base, src = sys.argv[1:4]
entries = []
for folder in sorted(os.listdir(src)):
    m = json.load(open(os.path.join(src, folder, "manifest.json")))
    package = f"{m['id']}-{m['version']}.zip"
    signed = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", os.path.join(src, folder, m["executable"])], capture_output=True).stdout
    needs = sorted(k for k in (plistlib.loads(signed) if signed else {}) if k != "com.apple.security.app-sandbox")
    entries.append({k: m[k] for k in ("id", "name", "version", "author", "description") if k in m} | {
        "symbol": (m.get("actions") or [{}])[0].get("symbol"),
        "entitlements": needs,
        "download": f"{base}/{package}",
        "sha256": hashlib.sha256(open(os.path.join(out, package), "rb").read()).hexdigest()})
json.dump({"extensions": entries}, open(os.path.join(out, "index.json"), "w"), indent=2)
PY
  echo "registry: $out/index.json"
fi

if [ "$1" = run ]; then
  while pkill -x KeyCrate; do sleep 0.2; done # `open` fails (-600) while the old one is still quitting
  open "$app"
fi
