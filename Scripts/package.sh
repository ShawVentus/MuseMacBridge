#!/bin/bash
# Local preview, ad hoc signature only. Does not install, launch or publish.
set -eu
cd "$(dirname "$0")/.."
export COPYFILE_DISABLE=1
name=MuseMacBridge
mkdir -p .build
stage=$(mktemp -d "$PWD/.build/stage.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/$name.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" .build/AppIcon.iconset
cache="$PWD/.build/$(uname -m)-apple-macosx/debug/ModuleCache"
mkdir -p "$cache"
if [[ ! -e .build/AppIcon.icns || Scripts/Icon.swift -nt .build/AppIcon.icns ]]; then
  swift -module-cache-path "$cache" Scripts/Icon.swift .build/AppIcon.iconset
  iconutil -c icns .build/AppIcon.iconset -o .build/AppIcon.icns
fi
cp .build/AppIcon.icns "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -module-cache-path "$cache" -module-name "$name" -parse-as-library -whole-module-optimization -Osize -file-prefix-map "$PWD"=. -debug-prefix-map "$PWD"=. Sources/MuseMacBridge/*.swift -o "$app/Contents/MacOS/$name"
strip -S -x "$app/Contents/MacOS/$name"
codesign --force --options runtime --timestamp=none -s - "$app"
codesign --verify --strict --deep "$app"
plutil -lint "$app/Contents/Info.plist"
ln -sfn /Applications "$stage/Applications"
cp Resources/Start.txt "$stage/先读我.txt"
cp LICENSE "$stage/LICENSE.txt"
mkdir -p release
hdiutil create -volname "MuseMacBridge 0.1.2" -srcfolder "$stage" -ov -format UDZO "release/$name-0.1.2-$(uname -m).dmg"
