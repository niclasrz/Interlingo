#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export MACOSX_DEPLOYMENT_TARGET=26.0
app=dist/Interlingo.app
entitlements=macos/Interlingo.entitlements
swift_flags=(-Xswiftc -strict-concurrency=complete -Xswiftc -file-prefix-map -Xswiftc "$PWD=.")
case "${1:-}" in
    '') ;;
    --app-store)
        app=dist/app-store/Interlingo.app
        entitlements=macos/Interlingo-AppStore.entitlements
        swift_flags+=(-Xswiftc -DAPP_STORE)
        ;;
    *) echo "Usage: $0 [--app-store]" >&2; exit 2 ;;
esac
scripts/native.sh
swift build -c release --arch arm64 "${swift_flags[@]}"
bin="$(swift build -c release --arch arm64 --show-bin-path)"
mkdir -p "$(dirname "$app")" .local/Interlingo.iconset
staging=$(mktemp -d "$(dirname "$app")/.build.XXXXXX")
trap 'rm -rf "$staging"' EXIT
bundle="$staging/Interlingo.app"
res="$bundle/Contents/Resources"
mkdir -p "$bundle/Contents/MacOS" "$res"
catalog=macos/Interlingo/Resources/Assets.xcassets
cp "$bin/Interlingo" "$bundle/Contents/MacOS/"
cp macos/Info.plist "$bundle/Contents/"
if [[ "${1:-}" == --app-store ]]; then
    plutil -insert LSApplicationCategoryType -string public.app-category.productivity "$bundle/Contents/Info.plist"
fi
cp macos/PrivacyInfo.xcprivacy "$res/"
cp models/manifests/small.json "$res/"
cat LICENSE THIRD_PARTY_NOTICES.md docs/licenses/*.txt > "$res/THIRD_PARTY_NOTICES.txt"
# Compile the primary AppIcon for macOS and provide a full-resolution ICNS
# fallback for consumers that don't read the asset catalog.
xcrun actool --compile "$res" --app-icon AppIcon --platform macosx \
    --minimum-deployment-target "$MACOSX_DEPLOYMENT_TARGET" \
    --output-partial-info-plist .local/AppIcon-Info.plist "$catalog"
for size in 16 32 128 256 512; do
    for factor in 1 2; do
        suffix=""
        if [[ $factor == 2 ]]; then suffix=@2x; fi
        cp "$catalog/AppIcon.appiconset/icon-$size@${factor}x.png" \
            ".local/Interlingo.iconset/icon_${size}x${size}${suffix}.png"
    done
done
iconutil -c icns .local/Interlingo.iconset -o "$res/AppIcon.icns"
identity="${SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identity=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ && !found {print $2;found=1}')
fi
signing_time=--timestamp
if [[ -z "$identity" || "$identity" == - ]]; then
    identity=-
    signing_time=--timestamp=none
fi
codesign --force --options runtime "$signing_time" --entitlements "$entitlements" --sign "$identity" "$bundle"
codesign --verify --strict --deep --verbose=2 "$bundle"
file "$bundle/Contents/MacOS/Interlingo"
otool -L "$bundle/Contents/MacOS/Interlingo" > .local/dependencies.txt
if tail -n +2 .local/dependencies.txt | grep -vE '^[[:space:]]+(/System/|/usr/lib/)'; then
    echo 'Unbundled runtime dependency found' >&2;exit 1
fi
if [[ -e "$app" ]]; then mv "$app" "$staging/previous.app"; fi
if ! mv "$bundle" "$app"; then
    if [[ -e "$staging/previous.app" ]]; then mv "$staging/previous.app" "$app"; fi
    exit 1
fi
