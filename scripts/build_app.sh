#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"
export CLANG_MODULE_CACHE_PATH="$PROJECT_DIR/.build/ModuleCache"
export SWIFTPM_MODULECACHE_OVERRIDE="$PROJECT_DIR/.build/ModuleCache"

SCRATCH_PATH="$PROJECT_DIR/.build"
SWIFT_OPTIONS=(--disable-sandbox --scratch-path "$SCRATCH_PATH"
  --cache-path "$PROJECT_DIR/.build/cache" --config-path "$PROJECT_DIR/.build/config"
  --security-path "$PROJECT_DIR/.build/security")
unset LIMPIAMAC_RUST
VARIANT_NAME=""
APP_DIR="$PROJECT_DIR/dist/LimpiaMac.app"
case "${1:-}" in
  --universal) SWIFT_OPTIONS+=(--arch arm64 --arch x86_64) ;;
  --rust|--optimized)
    source scripts/engine.sh
    engine_options "${1#--}"
    if [[ "$1" == "--rust" ]]; then
      VARIANT_NAME="LimpiaMac Rust"
    else
      VARIANT_NAME="LimpiaMac Swift Optimizado"
    fi
    APP_DIR="$PROJECT_DIR/dist/$VARIANT_NAME.app"
    ;;
  "") ;;
  *) printf 'Uso: %s [--universal|--rust|--optimized]\n' "$0" >&2; exit 2 ;;
esac
swift build -c release "${SWIFT_OPTIONS[@]}"
BIN_DIR="$(swift build -c release --show-bin-path "${SWIFT_OPTIONS[@]}")"
STAGING="$(mktemp -d "$PROJECT_DIR/.build/package.XXXXXX")"
STAGED_APP="$STAGING/LimpiaMac.app"
PREVIOUS_APP="$STAGING/Previous.app"

cleanup() {
  if [[ -e "$PREVIOUS_APP" && ! -e "$APP_DIR" ]]; then
    if ! mv "$PREVIOUS_APP" "$APP_DIR"; then
      printf '\nNo se pudo restaurar la app anterior. Se conserva en: %s\n' "$PREVIOUS_APP" >&2
      return
    fi
  fi
  rm -rf -- "$STAGING"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Finder must never see an incomplete bundle without its final icon and signature.
mkdir -p "$STAGED_APP/Contents/MacOS" "$STAGED_APP/Contents/Resources" "$STAGED_APP/Contents/Frameworks"
cp "$BIN_DIR/LimpiaMac" "$STAGED_APP/Contents/MacOS/LimpiaMac"
ditto "$BIN_DIR/Sparkle.framework" "$STAGED_APP/Contents/Frameworks/Sparkle.framework"
cp "$SCRATCH_PATH"/artifacts/*/Sparkle/LICENSE "$STAGED_APP/Contents/Resources/Sparkle-LICENSE.txt"
if [[ "${1:-}" == "--universal" ]]; then
  ARCHS="$(lipo -archs "$STAGED_APP/Contents/MacOS/LimpiaMac")"
  if [[ " $ARCHS " != *" arm64 "* || " $ARCHS " != *" x86_64 "* ]]; then
    printf 'Falta una arquitectura en el ejecutable universal: %s\n' "$ARCHS" >&2
    exit 1
  fi
fi
cp Resources/Info.plist "$STAGED_APP/Contents/Info.plist"
if [[ -n "${VARIANT_NAME:-}" ]]; then
  plutil -replace CFBundleIdentifier -string "cl.limpiamac.desktop.${1#--}" "$STAGED_APP/Contents/Info.plist"
  plutil -replace CFBundleName -string "$VARIANT_NAME" "$STAGED_APP/Contents/Info.plist"
  plutil -replace CFBundleDisplayName -string "$VARIANT_NAME" "$STAGED_APP/Contents/Info.plist"
fi
if [[ "${1:-}" == "--rust" ]]; then
  plutil -replace LSMinimumSystemVersion -string "26.0" "$STAGED_APP/Contents/Info.plist"
  nm "$STAGED_APP/Contents/MacOS/LimpiaMac" | grep ' T _lm_walk$' >/dev/null
fi
swift scripts/make_icon.swift "$STAGING/AppIcon.iconset"
iconutil -c icns "$STAGING/AppIcon.iconset" -o "$STAGED_APP/Contents/Resources/AppIcon.icns"

plutil -lint "$STAGED_APP/Contents/Info.plist"
ICON_NAME="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$STAGED_APP/Contents/Info.plist")"
test "$ICON_NAME" = "AppIcon.icns"
iconutil -c iconset "$STAGED_APP/Contents/Resources/$ICON_NAME" -o "$STAGING/Verified.iconset"
for size in 16 32 128 256 512; do
  test -s "$STAGING/Verified.iconset/icon_${size}x${size}.png"
  test -s "$STAGING/Verified.iconset/icon_${size}x${size}@2x.png"
done
codesign --force --sign - "$STAGED_APP"
codesign --verify --deep --strict "$STAGED_APP"

mkdir -p "$(dirname "$APP_DIR")"
if [[ -L "$APP_DIR" || ( -e "$APP_DIR" && ! -d "$APP_DIR" ) ]]; then
  printf 'La ruta de destino no es un bundle normal: %s\n' "$APP_DIR" >&2
  exit 1
fi
if [[ -e "$APP_DIR/Contents/MacOS/LimpiaMac" ]] && /usr/sbin/lsof -t "$APP_DIR/Contents/MacOS/LimpiaMac" >/dev/null 2>&1; then
  printf 'Cierra la copia de LimpiaMac en dist antes de reconstruirla.\n' >&2
  exit 1
fi
if [[ -e "$APP_DIR" ]]; then mv "$APP_DIR" "$PREVIOUS_APP"; fi
mv "$STAGED_APP" "$APP_DIR"
touch "$APP_DIR"

# Refresh only this app's registration; leave Finder and global icon caches alone.
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
  if ! "$LSREGISTER" -f "$APP_DIR"; then
    printf 'Aviso: no se pudo actualizar el registro local de la app.\n' >&2
  fi
fi
printf '\nAplicacion lista: %s\n' "$APP_DIR"
