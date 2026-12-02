#!/bin/bash
set -euo pipefail

if [[ $# -gt 1 || ( $# -eq 1 && ${1-} != --dmg ) ]]; then
    printf 'Usage: %s [--dmg]\n' "$0" >&2
    exit 2
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
build="$root/build"
mkdir -p "$build"
scratch="$(mktemp -d "$build/.staging.XXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT

bundle_name=斯安威斯坦.app
bundle="$scratch/$bundle_name"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp "$root/Info.plist" "$bundle/Contents/Info.plist"
cp "$root/Resources/AppIcon.icns" "$bundle/Contents/Resources/AppIcon.icns"
/usr/bin/plutil -lint "$bundle/Contents/Info.plist"

for architecture in arm64 x86_64; do
    /usr/bin/xcrun swiftc -swift-version 5 -target "$architecture-apple-macos13.0" \
        -O -whole-module-optimization -warnings-as-errors \
        "$root"/Sources/*.swift -o "$scratch/Sandevistan-$architecture"
done
/usr/bin/lipo -create "$scratch/Sandevistan-arm64" "$scratch/Sandevistan-x86_64" \
    -output "$bundle/Contents/MacOS/Sandevistan"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify --strict --all-architectures "$bundle"

if [[ ${1-} == --dmg ]]; then
    version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$bundle/Contents/Info.plist")"
    image_name="codex-sandevistan-cursor-trail-v$version.dmg"
    mkdir "$scratch/volume"
    /usr/bin/ditto "$bundle" "$scratch/volume/$bundle_name"
    ln -s /Applications "$scratch/volume/Applications"
    /usr/bin/hdiutil create -volname "codex斯安威斯坦鼠标拖尾" -fs HFS+ -format UDZO \
        -srcfolder "$scratch/volume" "$scratch/$image_name"
    /usr/bin/hdiutil verify "$scratch/$image_name"
fi

destination="$build/$bundle_name"
if [[ -e "$destination" ]]; then
    mv -- "$destination" "$scratch/previous.app"
fi
if ! mv -- "$bundle" "$destination"; then
    if [[ -e "$scratch/previous.app" ]]; then
        mv -- "$scratch/previous.app" "$destination"
    fi
    exit 1
fi
printf '%s\n' "$destination"

if [[ ${1-} == --dmg ]]; then
    mv -f -- "$scratch/$image_name" "$build/$image_name"
    printf '%s\n' "$build/$image_name"
fi
