#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

echo "==> Building YuanFTP (arm64 release)..."
export SDKROOT="${SDKROOT:-$(xcrun --show-sdk-path)}"
SDK_VERSION="${SDK_VERSION:-$(xcrun --show-sdk-version)}"
APP_VERSION="${APP_VERSION:-1.2.5}"
APP_BUILD_NUMBER="${APP_BUILD_NUMBER:-${APP_VERSION//./}}"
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

# Repeatedly discover and copy any /opt/homebrew/* dylib referenced by the executable or bundled dylibs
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

# Rewrite all /opt/homebrew/* references in the executable and bundled dylibs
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

echo "==> Writing Info.plist..."
cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>YuanFTP</string>
    <key>CFBundleDisplayName</key>
    <string>YuanFTP</string>
    <key>CFBundleExecutable</key>
    <string>YuanFTP</string>
    <key>CFBundleIdentifier</key>
    <string>com.yuanftp.macos</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD_NUMBER}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.productivity</string>
    <key>NSHumanReadableCopyright</key>
    <string>Copyright © 2026 qianyujinyuan (https://www.qianyujinyuan.top/). All Rights Reserved.</string>
</dict>
</plist>
PLIST

echo "==> Ad-hoc signing Frameworks and YuanFTP.app..."
for dylib in "$FRAMEWORKS"/*.dylib; do
    codesign --force --sign - "$dylib"
done
codesign --force --deep --sign - "$APP_DIR"

echo "==> Verification:"
file "$MACOS/YuanFTP"
otool -L "$MACOS/YuanFTP"
echo "--- Frameworks ---"
otool -L "$FRAMEWORKS"/*.dylib
echo "--- Build Versions & Portability ---"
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
du -sh "$APP_DIR"
echo "SUCCESS: $APP_DIR is ready."
