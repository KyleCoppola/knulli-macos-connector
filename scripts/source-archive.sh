#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
exec python3 -I scripts/release-audit.py archive
