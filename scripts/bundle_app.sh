#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="BeamLink"
APP_DIR="$ROOT/dist/${APP_NAME}.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

cd "$ROOT"
echo "Building ${APP_NAME} (release)..."
swift build -c release

echo "Assembling ${APP_DIR}..."
rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR" "$CONTENTS_DIR/Frameworks"

cp "$ROOT/.build/release/BeamLinkApp" "$MACOS_DIR/BeamLinkApp"
chmod +x "$MACOS_DIR/BeamLinkApp"

WEBRTC_FW="$ROOT/.build/artifacts/webrtc/WebRTC/WebRTC.xcframework/macos-x86_64_arm64/WebRTC.framework"
if [ -d "$WEBRTC_FW" ]; then
  cp -R "$WEBRTC_FW" "$CONTENTS_DIR/Frameworks/WebRTC.framework"
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/BeamLinkApp" 2>/dev/null || true
fi

if [ -f "$ROOT/Config/supabase.local.json" ]; then
  cp "$ROOT/Config/supabase.local.json" "$RESOURCES_DIR/supabase.local.json"
fi

if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

if [ -d "$ROOT/Resources/Icons" ]; then
  cp -R "$ROOT/Resources/Icons" "$RESOURCES_DIR/Icons"
fi

if [ -d "$ROOT/Resources/Seasons" ]; then
  cp -R "$ROOT/Resources/Seasons" "$RESOURCES_DIR/Seasons"
fi

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>BeamLinkApp</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.beamlink.macos</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>BeamLink</string>
  <key>CFBundleDisplayName</key>
  <string>BeamLink</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSScreenCaptureUsageDescription</key>
  <string>BeamLink uses Screen Recording to share your Mac screen and system audio with your paired Android device.</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>BeamLink may access audio devices while streaming screen share audio.</string>
  <key>NSServices</key>
  <array>
    <dict>
      <key>NSMenuItem</key>
      <dict>
        <key>default</key>
        <string>Send File via BeamLink</string>
      </dict>
      <key>NSMessage</key>
      <string>sendFilesViaBeamLink</string>
      <key>NSPortName</key>
      <string>BeamLink</string>
      <key>NSIconName</key>
      <string>NSActionTemplate</string>
      <key>NSRequiredContext</key>
      <dict>
        <key>NSTextContent</key>
        <string>FilePath</string>
      </dict>
      <key>NSSendTypes</key>
      <array>
        <string>NSFilenamesPboardType</string>
        <string>public.file-url</string>
        <string>public.plain-text</string>
      </array>
      <key>NSSendFileTypes</key>
      <array>
        <string>public.item</string>
      </array>
    </dict>
    <dict>
      <key>NSMenuItem</key>
      <dict>
        <key>default</key>
        <string>Send Text via BeamLink</string>
      </dict>
      <key>NSMessage</key>
      <string>sendTextViaBeamLink</string>
      <key>NSPortName</key>
      <string>BeamLink</string>
      <key>NSIconName</key>
      <string>NSActionTemplate</string>
      <key>NSSendTypes</key>
      <array>
        <string>public.utf8-plain-text</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
EOF

SIGN_ID="$(security find-identity -p codesigning 2>/dev/null | grep 'BeamLink Local Dev' | head -n 1 | awk '{print $2}')"
if [ -n "$SIGN_ID" ]; then
  echo "Signing ${APP_DIR} with BeamLink Local Dev (${SIGN_ID})..."
  codesign --force --deep --sign "$SIGN_ID" "$APP_DIR"
else
  echo "Ad-hoc signing ${APP_DIR}..."
  codesign --force --deep --sign - "$APP_DIR"
fi
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DIR" 2>/dev/null || true
/System/Library/CoreServices/pbs -update 2>/dev/null || true
echo "Done: ${APP_DIR}"

