#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"
app="$HOME/Applications/Devin Outpost.app"
stage="$(mktemp -d)"
trap 'rm -rf -- "$stage"' EXIT
bundle="$stage/Devin Outpost.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp Info.plist "$bundle/Contents/Info.plist"
/usr/bin/install -m 755 'Devin Login.command' "$bundle/Contents/Resources/Devin Login.command"
/usr/bin/swiftc -target "$(/usr/bin/uname -m)-apple-macos13.0" \
    -parse-as-library -swift-version 6 -O DevinOutpost.swift -o "$bundle/Contents/MacOS/DevinOutpost"
/usr/bin/plutil -lint "$bundle/Contents/Info.plist"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify --strict "$bundle"
mkdir -p "$HOME/Applications" "$HOME/.local/bin"
/usr/bin/ditto "$bundle" "$app"
/usr/bin/install -m 755 devin-outpost "$HOME/.local/bin/devin-outpost"
printf 'Installed %s\n' "$app"
printf 'Installed %s\n' "$HOME/.local/bin/devin-outpost"
