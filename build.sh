#!/bin/sh
# Builds build/KeyCrate.app with xcodebuild from project.yml, which also builds the bundled extensions (Rust, to WebAssembly).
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

if [ "$1" = run ]; then
  while pkill -x KeyCrate; do sleep 0.2; done # `open` fails (-600) while the old one is still quitting
  open "$app"
fi
