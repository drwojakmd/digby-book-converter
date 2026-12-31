#!/bin/bash
# Builds the demo library with the real tool, then saves pictures of every screen, light and dark.
#   Scripts/demo/render.sh <new work folder> <digby-book> <DigbyBookApp>
# The work folder must not exist yet. This script never deletes anything.
set -euo pipefail
cd "$(dirname "$0")"; W="$1"; CLI="$2"; APP="$3"
[ ! -e "$W" ] || { echo "$W already exists. Give the name of a new folder."; exit 2; }
mkdir -p "$W/src" "$W/shelf"; swiftc -o "$W/make_demo" make_demo.swift; "$W/make_demo" "$W/src"
for f in "$W/src/"*.md; do [ "$(basename "$f")" = "The Case for Less.md" ] || cp "$f" "$W/shelf/"; done
"$CLI" convert "$W/shelf" --library "$W/lib" >/dev/null
"$CLI" marks "$W/src/Walden (my copy).pdf" --clean "$W/src/Walden.pdf" --library "$W/lib"
DIGBY_BOOK_LIBRARY="$W/lib" DIGBY_BOOK_RENDER="$W/out" DIGBY_BOOK_QUERY="life" DIGBY_BOOK_DRAFT="$W/src/The Case for Less.md" DIGBY_BOOK_FILES="${DIGBY_BOOK_FILES:-$W/src/Walden (my copy).pdf:$W/src/Walden.pdf}" "$APP"
