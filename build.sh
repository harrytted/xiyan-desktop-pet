#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/xiyan-build.XXXXXX")"
trap 'rm -rf "$work"' EXIT
mode="${1:---zip}"
case "$mode" in
  --zip|--dmg|--app-only) ;;
  *) printf 'Usage: %s [--zip|--dmg|--app-only]\n' "$0" >&2; exit 2 ;;
esac

name="$(/usr/bin/plutil -extract CFBundleDisplayName raw -o - "$root/Info.plist")"
app="$work/$name.app"
dest="$root/dist"
resources="$app/Contents/Resources"
cache="$root/.build/native"
version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$root/Info.plist")"
releaseApp="$dest/$version/$name.app"
archive="XiyanDesktopPet-macOS-$version"
mkdir -p "$app/Contents/MacOS" "$resources" "$dest/$version" "$cache"
cache="$(cd "$cache" && pwd -P)"
cp "$root/Info.plist" "$app/Contents/Info.plist"

sdk="$(xcrun --sdk macosx --show-sdk-path)"
pids=()
for architecture in x86_64 arm64; do
  xcrun --sdk macosx swiftc -sdk "$sdk" -target "$architecture-apple-macosx13.0" \
    -module-cache-path "$cache/$architecture" -swift-version 5 -parse-as-library -O -whole-module-optimization \
    "$root"/Sources/XiyanDesktopPet/*.swift -o "$work/XiyanDesktopPet-$architecture" &
  pids+=("$!")
done
for pid in "${pids[@]}"; do wait "$pid"; done
xcrun lipo -create "$work/XiyanDesktopPet-x86_64" "$work/XiyanDesktopPet-arm64" -output "$app/Contents/MacOS/XiyanDesktopPet"

xcrun --sdk macosx swiftc -module-cache-path "$cache/x86_64" "$root/scripts/make_icon.swift" -o "$work/make-icon"
"$work/make-icon" "$work/XiyanDesktopPet.iconset"
iconutil -c icns "$work/XiyanDesktopPet.iconset" -o "$resources/XiyanDesktopPet.icns"

codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict "$app"

case "$mode" in
  --zip)
    ditto -c -k --sequesterRsrc --keepParent "$app" "$work/$archive.zip"
    mv -f "$work/$archive.zip" "$dest/$archive.zip"
    printf '%s\n' "$dest/$archive.zip"
    ;;
  --dmg)
    mkdir "$work/image"
    ditto "$app" "$work/image/$name.app"
    ln -s /Applications "$work/image/Applications"
    hdiutil create -fs HFS+ -format UDZO -volname "$name" -srcfolder "$work/image" "$work/$archive.dmg"
    mv -f "$work/$archive.dmg" "$dest/$archive.dmg"
    printf '%s\n' "$dest/$archive.dmg"
    ;;
esac

rm -rf -- "$releaseApp"
ditto "$app" "$releaseApp"
codesign --verify --strict "$releaseApp"
printf '%s\n' "$releaseApp"
