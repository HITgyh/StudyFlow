#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
exe=.build/StudyFlowUITests.app/Contents/MacOS/StudyFlow
root=$(mktemp -d /private/tmp/StudyFlow-Restart.XXXXXXXX)
"$exe" --seed "$root"
"$exe" --resume "$root"
"$exe"
