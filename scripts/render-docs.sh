#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
out="$(mktemp -d "$PWD/.build/doc-views.XXXXXXXX")"
swiftc -swift-version 6 -parse-as-library -emit-library -static -emit-module -module-name KnulliCore \
  -emit-module-path "$out/KnulliCore.swiftmodule" -o "$out/libKnulliCore.a" Sources/KnulliCore/*.swift
# Exclude the application's entry point. No license acceptance, polling or device connection.
views=(Sources/KnulliConnector/*.swift)
swiftc -swift-version 6 -D DEBUG -parse-as-library -I "$out" -L "$out" -lKnulliCore \
  ${views:#*/KnulliConnectorApp.swift} scripts/render-docs.swift -o "$out/RenderDocs"
TZ=UTC "$out/RenderDocs" "$out" -AppleLanguages '(en)' -AppleLocale en_US
echo "$out"
