#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source Tests/toolchain.sh
out=.build
opt=-Onone
if [[ ${1:-} == --release ]]; then
    out=$(mktemp -d "$PWD/.build/release.XXXXXXXX")
    opt=-O
fi
swiftc "${flags[@]}" "${core[@]}" Tests/StudyFlowTests/*.swift -o .build/CoreTests
.build/CoreTests
swiftc "${flags[@]}" -whole-module-optimization "$opt" "${core[@]}" Sources/StudyFlow/App.swift Sources/StudyFlow/UI/*.swift -o "$out/StudyFlow"
app="$out/StudyFlow.app"
mkdir -p "$app/Contents/MacOS"
mkdir -p "$app/Contents/Resources"
cp Resources/AppIcon.icns Assets.xcassets/{BrandLogo.imageset,MenuBarIcon.imageset}/*.png "$app/Contents/Resources/"
cp "$out/StudyFlow" "$app/Contents/MacOS/StudyFlow"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>StudyFlow</string>
    <key>CFBundleIdentifier</key><string>local.studyflow.StudyFlow</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleName</key><string>StudyFlow</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ $opt == -O ]]; then
    plutil -lint "$app/Contents/Info.plist" StudyFlow.xcodeproj/project.pbxproj
    lipo "$app/Contents/MacOS/StudyFlow" -verify_arch arm64
    version=$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")
    zip="StudyFlow-$version-macOS-arm64.zip"
    ditto -c -k --keepParent "$app" "$out/$zip"
    ditto -x -k "$out/$zip" "$out/unpacked"
    codesign --verify --deep --strict "$out/unpacked/StudyFlow.app"
    cmp "$app/Contents/MacOS/StudyFlow" "$out/unpacked/StudyFlow.app/Contents/MacOS/StudyFlow"
    mkdir -p dist
    mv "$out/$zip" dist/
    (cd dist && shasum -a 256 "$zip" > "$zip.sha256" && shasum -a 256 -c "$zip.sha256")
fi
