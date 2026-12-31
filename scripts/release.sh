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
tools=(.build/artifacts/*/Sparkle/bin)
account="$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
if [[ "$("${tools[0]}/generate_keys" --account "$account" -p)" != "$(plutil -extract SUPublicEDKey raw "$app/Contents/Info.plist")" ]]; then
    echo "La clave de Sparkle del llavero no coincide con la de la app." >&2
    exit 1
fi

notarize() {
    local upload="$1" target="$2" result="$1.json"
    xcrun notarytool submit "$upload" --keychain-profile "$NOTARY_PROFILE" \
        --wait --timeout 30m --output-format json | tee "$result"
    [[ "$(plutil -extract status raw "$result")" == Accepted ]] || return 1
    xcrun stapler staple "$target"
    xcrun stapler validate "$target"
}

# Sign nested helpers first. Re-signing a helper invalidates its enclosing bundle.
framework="$app/Contents/Frameworks/Sparkle.framework"
helpers="$framework/Versions/B"
sign=(codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY")
"${sign[@]}" --preserve-metadata=entitlements "$helpers/XPCServices/Downloader.xpc"
for part in "$helpers/XPCServices/Installer.xpc" "$helpers/Autoupdate" "$helpers/Updater.app" "$framework" "$app"; do
    "${sign[@]}" "$part"
done
codesign --verify --deep --strict --all-architectures --verbose=2 "$app"
ditto -c -k --keepParent "$app" "$work/LimpiaMac.zip"
notarize "$work/LimpiaMac.zip" "$app"
spctl --assess --type execute --verbose=2 "$app"

mkdir "$work/root"
ditto "$app" "$work/root/LimpiaMac.app"
ln -s /Applications "$work/root/Applications"
mkdir "$work/feed"
dmg="$work/feed/$name"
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
diff --no-dereference -rq "$app" "$mounted"
codesign --verify --deep --strict --all-architectures "$mounted"
xcrun stapler validate "$mounted"
spctl --assess --type execute --verbose=2 "$mounted"
hdiutil detach "$work/mount"
trap - EXIT

# Sign only the final stapled image. Never include old versions or the notary ZIP.
url="https://github.com/spcanales/LimpiaMac/releases/download/v$version/"
"${tools[0]}/generate_appcast" --account "$account" --download-url-prefix "$url" \
    --maximum-deltas 0 -o "$work/feed/appcast.xml" "$work/feed"
feed="$work/feed/appcast.xml"
"${tools[0]}/sign_update" --account "$account" --verify "$feed"
test "$(xmllint --xpath 'string(//enclosure/@url)' "$feed")" = "$url$name"
test "$(xmllint --xpath 'string(//enclosure/@length)' "$feed")" = "$(stat -f %z "$dmg")"
signature="$(xmllint --xpath 'string(//enclosure/@*[local-name()="edSignature"])' "$feed")"
"${tools[0]}/sign_update" --account "$account" --verify "$dmg" "$signature"
(cd "$work/feed" && shasum -a 256 "$name" > "$name.sha256")
mv "$dmg" "$dmg.sha256" "$work/feed/appcast.xml" dist/
(cd dist && shasum -a 256 -c "$name.sha256")
