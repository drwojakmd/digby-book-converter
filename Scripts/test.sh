#!/bin/bash
# Builds and runs every test. The build folder lives outside iCloud, which would otherwise corrupt it.
set -euo pipefail
cd "$(dirname "$0")/.."
SCRATCH="${DIGBY_BUILD:-${TMPDIR:-/tmp}/digby-book-build}"
swift build --arch arm64 --scratch-path "$SCRATCH" --product digby-book-tests >/dev/null
"$SCRATCH/debug/digby-book-tests" 2>/dev/null
