#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../.."
source Tests/toolchain.sh
swiftc "${flags[@]}" -O -whole-module-optimization "${core[@]}" Tests/Integration/Bench.swift -o .build/Bench
for size in 1000 10000 50000 backups; do
    echo "$size"
    /usr/bin/time -l .build/Bench "$size"
done
