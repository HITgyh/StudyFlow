#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source Tests/toolchain.sh
swiftc "${flags[@]}" "${core[@]}" Tests/Integration/External.swift -o .build/ExternalCheck
if [[ ${1:-} == --manual ]]; then
    exec .build/ExternalCheck "$(mktemp -d /private/tmp/StudyFlow-Doubao.XXXXXXXX)"
fi
python3 Tests/Integration/producer.py
