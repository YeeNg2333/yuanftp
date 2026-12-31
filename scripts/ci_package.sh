#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

export SDKROOT="${SDKROOT:-$(xcrun --show-sdk-path)}"
SDK_VERSION="${SDK_VERSION:-$(xcrun --show-sdk-version)}"

echo "==> Building YuanFTP (arm64 release, SDK ${SDK_VERSION})..."
swift build -c release --arch arm64 -Xswiftc -Xfrontend -Xswiftc -solver-expression-time-threshold=30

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
plutil -lint "$CONTENTS/Info.plist"

if [ -n "${APP_VERSION:-}" ]; then
    BASE_VERSION="${APP_VERSION%%-*}"
    APP_BUILD_NUMBER="${APP_BUILD_NUMBER:-${BASE_VERSION//./}}"
    echo "==> Overriding version to ${APP_VERSION} (${APP_BUILD_NUMBER})..."
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${APP_VERSION}" "$CONTENTS/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion ${APP_BUILD_NUMBER}" "$CONTENTS/Info.plist"
    plutil -lint "$CONTENTS/Info.plist"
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

VERSION="$(defaults read "$APP_DIR/Contents/Info.plist" CFBundleShortVersionString)"
DMG_NAME="YuanFTP-${VERSION}-arm64.dmg"
DMG_PATH="$ROOT_DIR/dist/${DMG_NAME}"
SHA_PATH="${DMG_PATH}.sha256"
STAGING_DIR="$ROOT_DIR/build/dmg_staging"
MOUNT_DIR=""

cleanup() {
    if [ -n "$MOUNT_DIR" ] && [ -d "$MOUNT_DIR" ]; then
        hdiutil detach "$MOUNT_DIR" -quiet 2>/dev/null || hdiutil detach "$MOUNT_DIR" -force -quiet 2>/dev/null || true
        rmdir "$MOUNT_DIR" 2>/dev/null || true
    fi
    rm -rf "$STAGING_DIR"
}
trap cleanup EXIT

echo "==> Preparing DMG staging directory..."
rm -rf "$STAGING_DIR" "$DMG_PATH" "$SHA_PATH"
rm -f "$ROOT_DIR"/dist/YuanFTP-*-arm64.dmg "$ROOT_DIR"/dist/YuanFTP-*-arm64.dmg.sha256
mkdir -p "$STAGING_DIR" "$ROOT_DIR/dist"

ditto "$APP_DIR" "$STAGING_DIR/YuanFTP.app"
ln -s /Applications "$STAGING_DIR/Applications"

cat > "$STAGING_DIR/安装说明.txt" <<EOF
YuanFTP v${VERSION} (Apple Silicon) 安装说明
========================================

一、系统要求
- Apple Silicon Mac（M1 / M2 / M3 / M4 系列芯片）
- macOS 14.0（Sonoma）及更高版本
- 内置全部运行库（libssh2 / OpenSSL），无需安装 Homebrew 或任何依赖

二、安装方法
1. 将本窗口中的 YuanFTP.app 拖入 Applications（应用程序）文件夹。
2. 在「应用程序」或启动台中打开 YuanFTP。

三、首次打开提示说明（无付费 Apple Developer ID 公证）
本软件采用本地签名，通过微信 / QQ / 网盘 / 浏览器下载后，macOS 可能会附加隔离属性并弹出安全提示：

方式一（图形界面）：
- 右键点击「应用程序」中的 YuanFTP.app，选择「打开」，再点确认；
- 若提示无法验证开发者，请打开「系统设置 → 隐私与安全性」，拉到下方点击「仍要打开」。

方式二（如 macOS 15+ 提示“已损坏，无法打开”）：
- 打开「终端」，执行下面一行命令后再双击打开即可：
  xattr -cr /Applications/YuanFTP.app

四、许可与主页
- 本软件采用 MITNC-1.0 协议授权，仅限非商业正常使用，严禁二次开发与商用。
- 个人主页：https://www.qianyujinyuan.top/

----------------------------------------
YuanFTP v${VERSION} (Apple Silicon) Installation Guide
----------------------------------------
Requirements: Apple Silicon Mac (M1/M2/M3/M4), macOS 14.0+. No external dependencies required.
Install: Drag YuanFTP.app into the Applications folder.
First launch: Because this build is ad-hoc signed without Apple notarization, macOS may block it.
- Right-click YuanFTP.app -> Open (or System Settings -> Privacy & Security -> Open Anyway).
- If macOS reports the app is "damaged", run in Terminal:
  xattr -cr /Applications/YuanFTP.app
License: MITNC-1.0 (Non-commercial use only; no derivative works or commercial use).
Homepage: https://www.qianyujinyuan.top/
EOF

echo "==> Building compressed DMG: $DMG_PATH"
hdiutil create \
    -volname "YuanFTP ${VERSION}" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDZO \
    -imagekey zlib-level=9 \
    "$DMG_PATH"

echo "==> Generating SHA-256 checksum..."
(
    cd "$ROOT_DIR/dist"
    shasum -a 256 "$DMG_NAME" > "${DMG_NAME}.sha256"
)

echo "==> Verifying DMG integrity..."
hdiutil verify "$DMG_PATH"

MOUNT_DIR="$(mktemp -d)"
hdiutil attach "$DMG_PATH" -readonly -nobrowse -mountpoint "$MOUNT_DIR" -quiet

MOUNTED_APP="$MOUNT_DIR/YuanFTP.app"
echo "==> Verifying mounted app signature and portability..."
codesign --verify --deep --strict "$MOUNTED_APP"

for bin in \
    "$MOUNTED_APP/Contents/MacOS/YuanFTP" \
    "$MOUNTED_APP/Contents/Frameworks/"*.dylib; do
    echo "--- $(basename "$bin") ---"
    vtool -show-build "$bin" | grep -E "platform|minos|sdk"
    if otool -L "$bin" | grep -qi "/opt/homebrew"; then
        echo "ERROR: Found /opt/homebrew reference in $bin" >&2
        exit 1
    fi
done

echo "==> DMG ready:"
ls -lh "$DMG_PATH" "$SHA_PATH"
cat "$SHA_PATH"
echo "SUCCESS: $DMG_PATH verified and ready to share."
