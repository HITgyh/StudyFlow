#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
mkdir -p .build/screens
source Tests/toolchain.sh
app=.build/StudyFlowUITests.app
mkdir -p "$app/Contents/MacOS"
cp -R .build/StudyFlow.app/Contents/Resources "$app/Contents/"
cp .build/StudyFlow.app/Contents/Info.plist "$app/Contents/"
plutil -replace CFBundleIdentifier -string local.studyflow.InterfaceTests "$app/Contents/Info.plist"
swiftc "${flags[@]}" -whole-module-optimization -Onone -D INTERFACE_TESTS Sources/StudyFlow/*.swift Sources/StudyFlow/UI/*.swift Tests/Interface/InterfaceTests.swift -o "$app/Contents/MacOS/StudyFlow"
codesign --force --sign - "$app"
