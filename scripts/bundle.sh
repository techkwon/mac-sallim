#!/bin/zsh
# swift build 결과물을 LSUIElement .app 번들로 묶는다 (Xcode 불필요).
set -euo pipefail
cd "$(dirname "$0")/.."
CONFIG="${1:-release}"
# Documents 폴더 안의 .build 에서는 SwiftPM 빌드 DB(sqlite)가 "disk I/O error"를 내는 일이 있어
# 빌드 중간 산출물은 캐시 폴더에 둔다.
SCRATCH="${MACSALLIM_SCRATCH:-$HOME/Library/Caches/macsallim-build}"
swift build -c "$CONFIG" --scratch-path "$SCRATCH"
BIN_DIR="$(swift build -c "$CONFIG" --scratch-path "$SCRATCH" --show-bin-path)"
APP="build/MacSallim.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/MacSallim" "$APP/Contents/MacOS/MacSallim"
cp "$BIN_DIR/MacSallimGuard" "$APP/Contents/MacOS/MacSallimGuard"
cp scripts/lid-helper.sh "$APP/Contents/Resources/lid-helper.sh"
# 앱 아이콘(경고 창에도 이 그림이 나온다). 다시 그리려면: swift scripts/make-icon.swift
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>com.techkwon.macsallim</string>
    <key>CFBundleName</key><string>MacSallim</string>
    <key>CFBundleDisplayName</key><string>맥살림</string>
    <key>CFBundleExecutable</key><string>MacSallim</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSLocationWhenInUseUsageDescription</key><string>우선 Wi-Fi 자동 전환을 켰을 때, 주변 Wi-Fi 이름을 확인하는 데만 씁니다. 위치는 저장하거나 보내지 않습니다.</string>
    <key>NSLocationUsageDescription</key><string>우선 Wi-Fi 자동 전환을 켰을 때, 주변 Wi-Fi 이름을 확인하는 데만 씁니다. 위치는 저장하거나 보내지 않습니다.</string>
</dict>
</plist>
PLIST
# 로그인 키체인에 "MacSallim Local Signing" 인증서가 있으면 그것으로 서명한다(scripts/make-signing-cert.sh).
# 같은 인증서로 서명하면 다시 빌드해도 macOS 가 같은 앱으로 보아 위치 권한 같은 허용을 다시 묻지 않는다.
# 없으면 임시 서명(ad-hoc)으로 만든다.
SIGN_ID="MacSallim Local Signing"
if ! security find-identity -p codesigning 2>/dev/null | grep -q "\"$SIGN_ID\""; then SIGN_ID="-"; fi
codesign --force --sign "$SIGN_ID" "$APP/Contents/MacOS/MacSallimGuard" >/dev/null 2>&1 || echo "경고: 감시 프로그램 서명 실패"
codesign --force --sign "$SIGN_ID" "$APP" >/dev/null 2>&1 || echo "경고: 앱 서명 실패"
if [ "$SIGN_ID" = "-" ]; then echo "서명: 임시 서명(ad-hoc)"; else echo "서명: $SIGN_ID"; fi
echo "$APP"
