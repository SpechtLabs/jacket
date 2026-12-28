#!/usr/bin/env bash
# Builds jacket.app for Apple silicon and Intel and puts it into a disk image.
#
#   scripts/package.sh [version]        writes dist/jacket-<version>.dmg
#
# Without a Developer ID the app is signed for this Mac only ("ad hoc"), and
# macOS asks other people to allow it in System Settings. For a disk image that
# opens without a question, set:
#
#   SIGN_IDENTITY    "Developer ID Application: …", from the keychain
#   NOTARY_KEY_PATH  App Store Connect API key, a .p8 file
#   NOTARY_KEY_ID, NOTARY_ISSUER_ID
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

version="${1:-0.0.0}"
version="${version#v}"
product="${JACKET_PRODUCT:-jacket}"
identity="${SIGN_IDENTITY:--}"
app="dist/stage/jacket.app"
dmg="dist/jacket-$version.dmg"

step() { printf '==> %s\n' "$*"; }

step "Building $product $version"
options=(--configuration release --product "$product" --arch arm64 --arch x86_64)
swift build "${options[@]}"
binary="$(swift build "${options[@]}" --show-bin-path)/$product"

step "Assembling jacket.app"
rm -rf dist/stage "$dmg"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/jacket"
cp Support/Info.plist "$app/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "${version%%-*}" "$app/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$(git rev-list --count HEAD)" "$app/Contents/Info.plist"
plutil -lint -s "$app/Contents/Info.plist"
if [ -f Support/AppIcon.icns ]; then cp Support/AppIcon.icns "$app/Contents/Resources/"; fi
cp LICENSE NOTICE "$app/Contents/Resources/"

step "Signing as $identity"
sign=(codesign --force --options runtime --sign "$identity")
if [ "$identity" != "-" ]; then sign+=(--timestamp); fi
if [ -f Support/jacket.entitlements ]; then
  "${sign[@]}" --entitlements Support/jacket.entitlements "$app"
else
  "${sign[@]}" "$app"
fi
codesign --verify --strict --verbose=1 "$app"

step "Making $dmg"
ln -s /Applications dist/stage/Applications
hdiutil create -quiet -volname "jacket $version" -srcfolder dist/stage -fs APFS -format ULFO "$dmg"
if [ "$identity" != "-" ]; then codesign --sign "$identity" --timestamp "$dmg"; fi

if [ -n "${NOTARY_KEY_PATH:-}" ]; then
  step "Notarizing"
  xcrun notarytool submit "$dmg" --wait --timeout 30m \
    --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER_ID"
  xcrun stapler staple "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose "$dmg"
fi

step "Checking the disk image"
mount="$(mktemp -d)"
hdiutil attach -quiet -nobrowse -readonly -mountpoint "$mount" "$dmg"
trap 'hdiutil detach -quiet "$mount"; rmdir "$mount"' EXIT
codesign --verify --strict "$mount/jacket.app"
[ "$(plutil -extract CFBundleShortVersionString raw "$mount/jacket.app/Contents/Info.plist")" = "${version%%-*}" ]
[ "$(readlink "$mount/Applications")" = /Applications ]
archs="$(lipo -archs "$mount/jacket.app/Contents/MacOS/jacket")"
[[ "$archs" == *arm64* && "$archs" == *x86_64* ]]

(cd dist && shasum -a 256 "jacket-$version.dmg" | tee "jacket-$version.dmg.sha256")
