#!/bin/bash
# Run without arguments for the whole feature tour, or select images by basename.
set -euo pipefail
cd "$(dirname "$0")/../.."

for name in "$@"; do
    if [[ ! "$name" =~ ^[a-z0-9-]+$ ]] || ! grep -Fq "docs/images/$name.png" README.md; then
        echo "Unknown README image '$name'." >&2
        exit 1
    fi
done

mkdir -p .build
work=$(mktemp -d "$PWD/.build/tour.XXXXXX")
trap 'rm -rf "$work"' EXIT
xcodebuild -quiet -project Shooot.xcodeproj -scheme Shooot -configuration Debug \
    -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath .build/TourDerivedData \
    CODE_SIGNING_ALLOWED=NO build
app="$PWD/.build/TourDerivedData/Build/Products/Debug/Shooot Debug.app/Contents"

# Use the compiled icon and version without inheriting the app's identity.
if [[ $# == 0 || " $* " == *" icon "* ]]; then
    iconutil -c iconset "$app/Resources/AppIcon.icns" -o "$work/AppIcon.iconset"
    cp "$work/AppIcon.iconset/icon_128x128@2x.png" "$work/icon.png"
fi
if [[ "$*" != icon ]]; then
    plist="$work/Info.plist"
    plutil -create xml1 "$plist"
    for key in CFBundleShortVersionString CFBundleVersion; do
        plutil -insert "$key" -string "$(plutil -extract "$key" raw "$app/Info.plist")" "$plist"
    done

    # Same-file extensions can stage private view state without shipping demo code
    # or invoking Shooot's real menu bar, hotkeys or screen capture.
    for file in Shooot/*.swift docs/screenshots/*.swift; do
        if [[ "$file" != Shooot/ShoootApp.swift ]]; then
            cat "$file"
            echo
        fi
    done > "$work/Render.swift"
    xcrun swiftc -parse-as-library -target "$(uname -m)-apple-macos26.0" \
        -Xlinker -sectcreate -Xlinker __TEXT -Xlinker __info_plist -Xlinker "$plist" \
        "$work/Render.swift" -o "$work/Render"
    "$work/Render" "$work" "$@" -AppleLanguages '(en)' -AppleLocale en_US
fi

# Check the entire requested set before touching the checked-in images.
if [[ $# == 0 ]]; then
    grep -Eo 'docs/images/[a-z0-9-]+\.png' README.md | sort -u > "$work/expected"
else
    printf 'docs/images/%s.png\n' "$@" | sort -u > "$work/expected"
fi
diff -u "$work/expected" <(cd "$work" && printf 'docs/images/%s\n' *.png | sort)
mkdir -p docs/images
cp "$work"/*.png docs/images/
