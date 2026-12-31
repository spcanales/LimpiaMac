#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

: "${SIGN_IDENTITY:?Indica la identidad Developer ID Application completa}"
: "${NOTARY_PROFILE:?Indica el perfil de notarytool en el llavero}"
[[ "$SIGN_IDENTITY" == "Developer ID Application: "* ]] || exit 2
version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
name="LimpiaMac-$version-universal.dmg"
app="$PWD/dist/LimpiaMac.app"
if [[ -e "dist/$name" || -e "dist/$name.sha256" ]]; then
    echo "Ya existe un paquete de esta version en dist." >&2
    exit 1
fi

./scripts/build_app.sh --universal
work="$(mktemp -d "$PWD/.build/distribution.XXXXXX")"
echo "Directorio de trabajo: $work"

notarize() {
    local upload="$1" target="$2" result="$1.json"
    xcrun notarytool submit "$upload" --keychain-profile "$NOTARY_PROFILE" \
        --wait --timeout 30m --output-format json | tee "$result"
    [[ "$(plutil -extract status raw "$result")" == Accepted ]] || return 1
    xcrun stapler staple "$target"
    xcrun stapler validate "$target"
}

codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$app"
codesign --verify --strict --all-architectures --verbose=2 "$app"
ditto -c -k --keepParent "$app" "$work/LimpiaMac.zip"
notarize "$work/LimpiaMac.zip" "$app"
spctl --assess --type execute --verbose=2 "$app"

mkdir "$work/root"
ditto "$app" "$work/root/LimpiaMac.app"
ln -s /Applications "$work/root/Applications"
dmg="$work/$name"
hdiutil create -srcfolder "$work/root" -volname "LimpiaMac $version" -fs HFS+ -format UDZO "$dmg"
codesign --sign "$SIGN_IDENTITY" --timestamp --identifier cl.limpiamac.desktop.dmg "$dmg"
notarize "$dmg" "$dmg"
codesign --verify --strict --verbose=2 "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"
hdiutil verify "$dmg"

mkdir "$work/mount"
hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$work/mount" "$dmg"
trap 'hdiutil detach "$work/mount"' EXIT
test "$(readlink "$work/mount/Applications")" = /Applications
mounted="$work/mount/LimpiaMac.app"
diff -rq "$app" "$mounted"
codesign --verify --strict --all-architectures "$mounted"
xcrun stapler validate "$mounted"
spctl --assess --type execute --verbose=2 "$mounted"
hdiutil detach "$work/mount"
trap - EXIT

# Stapling changes the image, so compute its checksum only after verification.
(cd "$work" && shasum -a 256 "$name" > "$name.sha256")
mv "$dmg" "$dmg.sha256" dist/
(cd dist && shasum -a 256 -c "$name.sha256")
