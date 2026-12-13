#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "${1:-}" != --existing ]]; then scripts/build.sh; fi
codesign --verify --deep --strict dist/Interlingo.app
modern=false
if diskutil image create from -help >/dev/null 2>&1; then modern=true; fi
stage=$(mktemp -d "$PWD/.local/dmg.XXXXXX")
mountpoint=$(mktemp -d "$PWD/.local/check.XXXXXX")
cleanup() {
    if mount | grep -Fq " on $mountpoint "; then diskutil eject "$mountpoint"; fi
    rmdir "$mountpoint" 2>/dev/null || true
    if [[ "$stage" == "$PWD"/.local/dmg.* ]]; then rm -rf "$stage"; fi
}
trap cleanup EXIT
ditto dist/Interlingo.app "$stage/Interlingo.app"
cp "$stage/Interlingo.app/Contents/Resources/AppIcon.icns" "$stage/.VolumeIcon.icns"
xcrun SetFile -a C "$stage"
ln -s /Applications "$stage/Applications"
cp docs/Install.txt "$stage/Read Me.txt"
image="$stage.dmg"
if [[ "$modern" == true ]]; then
    diskutil image create from --format UDZO --volumeName Interlingo "$stage" "$image"
else
    hdiutil create -volname Interlingo -srcfolder "$stage" -format UDZO -fs HFS+ -ov "$image"
fi
identity="${SIGN_IDENTITY:-}"
if [[ -z "$identity" ]]; then
    identity=$(security find-identity -v -p codesigning | awk '/Developer ID Application/ && !found {print $2;found=1}')
fi
if [[ -n "$identity" && "$identity" != - ]]; then
    codesign --force --sign "$identity" --timestamp "$image"
    codesign --verify --verbose=2 "$image"
fi
hdiutil verify "$image"
if [[ "$modern" == true ]]; then
    diskutil image attach --readOnly --nobrowse --mountPoint "$mountpoint" "$image"
else
    hdiutil attach "$image" -readonly -nobrowse -mountpoint "$mountpoint"
fi
codesign --verify --deep --strict --verbose=2 "$mountpoint/Interlingo.app"
cmp "$mountpoint/Interlingo.app/Contents/MacOS/Interlingo" dist/Interlingo.app/Contents/MacOS/Interlingo
cmp "$mountpoint/Interlingo.app/Contents/Resources/Assets.car" dist/Interlingo.app/Contents/Resources/Assets.car
cmp "$mountpoint/.VolumeIcon.icns" "$mountpoint/Interlingo.app/Contents/Resources/AppIcon.icns"
test "$(xcrun GetFileInfo -aC "$mountpoint")" = 1
test -L "$mountpoint/Applications"
diskutil eject "$mountpoint"
version=$(plutil -extract CFBundleShortVersionString raw dist/Interlingo.app/Contents/Info.plist)
name="Interlingo-$version-arm64.dmg"
mv "$image" "dist/$name"
(cd dist && shasum -a 256 "$name" > SHA256SUMS)
