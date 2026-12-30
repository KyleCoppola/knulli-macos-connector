#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
# Compile the actual model with no GUI entry point and a mock-only transport.
mkdir -p .build
OUT="$(mktemp -d "$PWD/.build/model.XXXXXXXX")"
swiftc -swift-version 6 -parse-as-library -emit-library -static -emit-module -module-name KnulliCore \
  -emit-module-path "$OUT/KnulliCore.swiftmodule" -o "$OUT/libKnulliCore.a" Sources/KnulliCore/*.swift
swiftc -swift-version 6 -parse-as-library -I "$OUT" -L "$OUT" -lKnulliCore \
  Sources/KnulliConnector/AppModel.swift Tests/AppModelTests/*.swift -o "$OUT/ModelTests"
"$OUT/ModelTests"
