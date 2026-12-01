#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")" && pwd)"
compiler="${PLEB:-$root/pleb}"
signing_identity="${TABULA_SIGN_IDENTITY:--}"
app="${1:-$root/build/Tabula.app}"
case "$app" in /*) ;; *) app="$PWD/$app";; esac

mkdir -p "$root/build/modules" "$(dirname "$app")"
stage="$(mktemp -d "$(dirname "$app")/.tabula-build.XXXXXX")"
trap 'rm -rf "$stage"' EXIT
bundle="$stage/Tabula.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"

cd "$root"
"$compiler" build main.pleb -o "$bundle/Contents/MacOS/tabula-core"
swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
    -module-cache-path "$root/build/modules" \
    -o "$bundle/Contents/MacOS/Tabula" macos/*.swift
cp macos/Info.plist "$bundle/Contents/Info.plist"
cp config/i3.config "$bundle/Contents/Resources/i3.config"
codesign --force --sign "$signing_identity" "$bundle/Contents/MacOS/tabula-core"
codesign --force --sign "$signing_identity" "$bundle"
codesign --verify --deep --strict "$bundle"

if [ -e "$app" ]; then
    if [ ! -f "$app/Contents/Info.plist" ] || \
        [ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Contents/Info.plist")" != org.tabula.window-manager ]; then
        printf 'Refusing to replace a non-Tabula bundle at %s\n' "$app" >&2
        exit 1
    fi
    mv "$app" "$stage/previous.app"
fi
if ! mv "$bundle" "$app"; then
    if [ -e "$stage/previous.app" ]; then mv "$stage/previous.app" "$app"; fi
    exit 1
fi
printf '%s\n' "$app"
