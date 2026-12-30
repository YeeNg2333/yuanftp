#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

export SDKROOT="${SDKROOT:-$(xcrun --show-sdk-path)}"
SDK_VERSION="${SDK_VERSION:-$(xcrun --show-sdk-version)}"

echo "==> Building YuanFTP (arm64 release, SDK ${SDK_VERSION})..."
swift build -c release --arch arm64

BIN_SRC="$(swift build -c release --arch arm64 --show-bin-path)/YuanFTP"
if [ ! -f "$BIN_SRC" ]; then
    BIN_SRC="$ROOT_DIR/.build/arm64-apple-macosx/release/YuanFTP"
fi

APP_DIR="$ROOT_DIR/dist/YuanFTP.app"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"
FRAMEWORKS="$CONTENTS/Frameworks"
RESOURCES="$CONTENTS/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS" "$FRAMEWORKS" "$RESOURCES"

cp "$BIN_SRC" "$MACOS/YuanFTP"
chmod +x "$MACOS/YuanFTP"

echo "==> Generating AppIcon.icns..."
ICONSET_DIR="$ROOT_DIR/build/YuanFTP.iconset"
mkdir -p "$ROOT_DIR/build"
swift "$ROOT_DIR/scripts/generate_icon.swift" "$ICONSET_DIR"
iconutil -c icns "$ICONSET_DIR" -o "$RESOURCES/AppIcon.icns"

echo "==> Bundling and relinking Homebrew dylibs transitively..."
shopt -s nullglob

added=1
while [ "$added" -eq 1 ]; do
    added=0
    for target in "$MACOS/YuanFTP" "$FRAMEWORKS"/*.dylib; do
        while IFS= read -r dep; do
            case "$dep" in
                /opt/homebrew/*)
                    base="$(basename "$dep")"
                    if [ ! -f "$FRAMEWORKS/$base" ]; then
                        echo "    Bundling $base (from $dep)"
                        cp -L "$dep" "$FRAMEWORKS/$base"
                        chmod 755 "$FRAMEWORKS/$base"
                        install_name_tool -id "@executable_path/../Frameworks/$base" "$FRAMEWORKS/$base"
                        added=1
                    fi
                    ;;
            esac
        done < <(otool -L "$target" | tail -n +2 | awk '{print $1}')
    done
done

for target in "$MACOS/YuanFTP" "$FRAMEWORKS"/*.dylib; do
    while IFS= read -r dep; do
        case "$dep" in
            /opt/homebrew/*)
                base="$(basename "$dep")"
                install_name_tool -change "$dep" "@executable_path/../Frameworks/$base" "$target"
                ;;
        esac
    done < <(otool -L "$target" | tail -n +2 | awk '{print $1}')
done

echo "==> Normalizing dylib minimum macOS version to 14.0..."
for dylib in "$FRAMEWORKS"/*.dylib; do
    vtool -set-build-version macos 14.0 14.0 -replace -output "${dylib}.tmp" "$dylib"
    mv "${dylib}.tmp" "$dylib"
    chmod 755 "$dylib"
done

echo "==> Setting main executable SDK version to ${SDK_VERSION} (preserving minos 14.0)..."
vtool -set-build-version macos 14.0 "${SDK_VERSION}" -replace -output "${MACOS}/YuanFTP.tmp" "$MACOS/YuanFTP"
mv "${MACOS}/YuanFTP.tmp" "$MACOS/YuanFTP"
chmod 755 "$MACOS/YuanFTP"

echo "==> Removing machine-local Developer rpaths..."
while IFS= read -r rpath; do
    case "$rpath" in
        /Library/Developer/*)
            install_name_tool -delete_rpath "$rpath" "$MACOS/YuanFTP"
            ;;
    esac
done < <(otool -l "$MACOS/YuanFTP" | awk '/cmd LC_RPATH/{f=1; next} f && /path /{print $2; f=0}')

cp "$ROOT_DIR/LICENSE" "$RESOURCES/LICENSE"
cp "$ROOT_DIR/PRIVACY.md" "$RESOURCES/PRIVACY.md"
cp "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$RESOURCES/THIRD_PARTY_NOTICES.md"

echo "==> Writing Info.plist from upstream scripts/package_app.sh..."
awk '/^cat > "\$CONTENTS\/Info\.plist"/{flag=1; next} /^PLIST$/{flag=0} flag' \
    "$ROOT_DIR/scripts/package_app.sh" > "$CONTENTS/Info.plist"
if [ ! -s "$CONTENTS/Info.plist" ]; then
    echo "ERROR: Failed to extract Info.plist from scripts/package_app.sh" >&2
    exit 1
fi

if [ -n "${APP_VERSION:-}" ]; then
    APP_BUILD_NUMBER="${APP_BUILD_NUMBER:-${APP_VERSION//./}}"
    echo "==> Overriding version to ${APP_VERSION} (${APP_BUILD_NUMBER})..."
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${APP_VERSION}" "$CONTENTS/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${APP_BUILD_NUMBER}" "$CONTENTS/Info.plist"
fi

echo "==> Ad-hoc signing Frameworks and YuanFTP.app..."
for dylib in "$FRAMEWORKS"/*.dylib; do
    codesign --force --sign - "$dylib"
done
codesign --force --deep --sign - "$APP_DIR"

echo "==> Verifying app portability and signature..."
for bin in "$MACOS/YuanFTP" "$FRAMEWORKS"/*.dylib; do
    echo "[$bin]"
    vtool -show-build "$bin" | grep -E "platform|minos|sdk"
    if otool -L "$bin" | grep -qi "/opt/homebrew"; then
        echo "ERROR: Found /opt/homebrew reference in $bin" >&2
        exit 1
    fi
done

MAIN_BUILD_INFO="$(vtool -show-build "$MACOS/YuanFTP")"
if ! grep -q "minos 14.0" <<< "$MAIN_BUILD_INFO" || ! grep -q "sdk ${SDK_VERSION}" <<< "$MAIN_BUILD_INFO"; then
    echo "ERROR: Expected minos 14.0 and sdk ${SDK_VERSION} on $MACOS/YuanFTP" >&2
    echo "$MAIN_BUILD_INFO" >&2
    exit 1
fi

codesign --verify --deep --strict "$APP_DIR"

echo "==> Building DMG using upstream scripts/package_dmg.sh..."
"$ROOT_DIR/scripts/package_dmg.sh" --skip-build
