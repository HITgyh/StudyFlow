#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
version=1.0
name="StudyFlow-$version-macOS-arm64"
(cd dist && shasum -a 256 -c "$name.zip.sha256")
work=$(mktemp -d "$PWD/.build/dmg.XXXXXXXX")
src="$work/source"
mkdir "$src" "$work/mount"
ditto -x -k "dist/$name.zip" "$src"
app="$src/StudyFlow.app"
codesign --verify --deep --strict "$app"
[[ $(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist") == "$version" ]]
lipo "$app/Contents/MacOS/StudyFlow" -verify_arch arm64
ln -s /Applications "$src/Applications"
image="$work/$name.dmg"
hdiutil create -quiet -fs HFS+ -format UDZO -volname "StudyFlow $version" -srcfolder "$src" "$image"
hdiutil verify -quiet "$image"
hdiutil attach -readonly -nobrowse -mountpoint "$work/mount" "$image"
trap 'hdiutil detach "$work/mount"' EXIT
[[ $(readlink "$work/mount/Applications") == /Applications ]]
ditto "$work/mount/StudyFlow.app" "$work/installed/StudyFlow.app"
codesign --verify --deep --strict "$work/installed/StudyFlow.app"
cmp "$app/Contents/MacOS/StudyFlow" "$work/installed/StudyFlow.app/Contents/MacOS/StudyFlow"
hdiutil detach "$work/mount"
trap - EXIT
mkdir -p installers
mv "$image" installers/
(cd installers && shasum -a 256 "$name.dmg" > "$name.dmg.sha256" && shasum -a 256 -c "$name.dmg.sha256")
