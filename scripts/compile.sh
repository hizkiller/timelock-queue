#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")"/.. && pwd)"
SOLC_BIN="${SOLC_BIN:-solc}"
OUT="${OUT:-$ROOT/build}"
mkdir -p "$OUT"
"$SOLC_BIN" --version
"$SOLC_BIN" --optimize --optimize-runs 200 --bin --abi \
  "$ROOT/contracts/TimelockQueue.sol" \
  -o "$OUT" --overwrite
printf 'compiled TimelockQueue into %s\n' "$OUT"
