#!/bin/sh
# Builds build/KeyCrate.app with its bundled extensions. `./build.sh run` also (re)launches it.
set -e
cd "$(dirname "$0")"
swift build -c release
app=build/KeyCrate.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/KeyCrate "$app/Contents/MacOS/"
# Info.plist is XcodeGen's (project.yml), with Xcode's build-setting placeholders; fill them in here.
# ponytail: until build.sh moves to xcodebuild and Xcode does this itself.
sed -e 's/$(EXECUTABLE_NAME)/KeyCrate/; s/$(PRODUCT_BUNDLE_IDENTIFIER)/app.KeyCrate/; s/$(PRODUCT_NAME)/KeyCrate/; s/$(DEVELOPMENT_LANGUAGE)/en/' \
  Info.plist > "$app/Contents/Info.plist"
cp -R Resources/ "$app/Contents/Resources/"

# Each extension: one Swift file, compiled and signed into the App Sandbox (see .claude/skills/keycrate-extension/SKILL.md).
for src in Extensions/*/; do
  id=$(plutil -extract id raw "$src/manifest.json")
  exe=$(plutil -extract executable raw "$src/manifest.json")
  dest="$app/Contents/Resources/Extensions/$(basename "$src")"
  mkdir -p "$dest"
  cp "$src/manifest.json" "$dest/"
  swiftc -O "$src/main.swift" -o "$dest/$exe" -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$src/Info.plist"
  codesign --force --sign - --entitlements "$src/sandbox.entitlements" --identifier "$id" "$dest/$exe"
done

codesign --force --sign - "$app"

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
  pkill -x KeyCrate || true
  open "$app"
fi
