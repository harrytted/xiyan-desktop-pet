#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/xiyan-checks.XXXXXX")"
trap 'rm -rf "$work"' EXIT

architecture="$(uname -m)"
cache="$root/.build/native/$architecture"
mkdir -p "$cache"
cache="$(cd "$cache" && pwd -P)"
sources=()
for source in "$root"/Sources/XiyanDesktopPet/*.swift; do
  if [[ "$(basename "$source")" != XiyanDesktopPetApp.swift ]]; then sources+=("$source"); fi
done
xcrun --sdk macosx swiftc -target "$architecture-apple-macosx13.0" -module-cache-path "$cache" \
  -swift-version 5 "${sources[@]}" "$root/Tests/main.swift" -o "$work/theme-checks"
"$work/theme-checks" "$work"
