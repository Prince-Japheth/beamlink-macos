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

SDK_VER="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || echo 26.0)"
if xcrun --find vtool >/dev/null 2>&1; then
  echo "Stamping LC_BUILD_VERSION minos=14.0 sdk=${SDK_VER} for native Liquid Glass..."
  xcrun vtool -set-build-version macos 14.0 "$SDK_VER" -replace \
    -output "$MACOS_DIR/BeamLinkApp" "$MACOS_DIR/BeamLinkApp"
fi

WEBRTC_FW="$ROOT/.build/artifacts/webrtc/WebRTC/WebRTC.xcframework/macos-x86_64_arm64/WebRTC.framework"
if [ -d "$WEBRTC_FW" ]; then
  cp -R "$WEBRTC_FW" "$CONTENTS_DIR/Frameworks/WebRTC.framework"
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/BeamLinkApp" 2>/dev/null || true
fi

if [ -f "$ROOT/Config/supabase.local.json" ]; then
  cp "$ROOT/Config/supabase.local.json" "$RESOURCES_DIR/supabase.local.json"
fi

if [ -f "$ROOT/Resources/AppIcon.png" ]; then
  cp "$ROOT/Resources/AppIcon.png" "$RESOURCES_DIR/AppIcon.png"
fi

ACTIVE_ICON_PNG="$ROOT/Resources/AppIcon.png"
SEASON_NAME="$(python3 - << 'PY'
import datetime

def easter(year):
    a = year % 19
    b = year // 100
    c = year % 100
    d = b // 4
    e = b % 4
    f = (b + 8) // 25
    g = (b - f + 1) // 3
    h = (19 * a + b - d - g + 15) % 30
    i = c // 4
    k = c % 4
    l = (32 + 2 * e + 2 * i - h - k) % 7
    m = (a + 11 * h + 22 * l) // 451
    n = h + l - 7 * m + 114
    return datetime.date(year, n // 31, n % 31 + 1)

def advent(year):
    christmas = datetime.date(year, 12, 25)
    # Python weekday(): Mon=0..Sun=6; days since Sunday = (weekday+1)%7, or 7 if Sunday
    days_since_sunday = (christmas.weekday() + 1) % 7
    if days_since_sunday == 0:
        days_since_sunday = 7
    return christmas - datetime.timedelta(days=days_since_sunday + 21)

today = datetime.date.today()
y, m, d = today.year, today.month, today.day
if (m == 12 and d >= 15) or (m == 1 and d <= 5):
    print("christmas")
elif today >= advent(y):
    print("advent")
elif m == 1 and d <= 12:
    print("epiphany")
else:
    diff = (today - easter(y)).days
    if -46 <= diff <= -8:
        print("lent")
    elif -7 <= diff <= -1:
        print("holyweek")
    elif 0 <= diff <= 48:
        print("easter")
    elif 49 <= diff <= 55:
        print("pentecost")
    else:
        print("")
PY
)"
if [ -n "$SEASON_NAME" ] && [ -f "$ROOT/Resources/Seasons/${SEASON_NAME}.png" ]; then
  ACTIVE_ICON_PNG="$ROOT/Resources/Seasons/${SEASON_NAME}.png"
fi

if [ -f "$ACTIVE_ICON_PNG" ] && xcrun --find actool >/dev/null 2>&1; then
  echo "Compiling Assets.car + AppIcon.icns from ${ACTIVE_ICON_PNG}..."
  TMP_ICON_WORK="$(mktemp -d)"
  trap 'rm -rf "$TMP_ICON_WORK"' EXIT
  TMP_ASSETS="$TMP_ICON_WORK/Assets.xcassets"
  TMP_APPICON="$TMP_ASSETS/AppIcon.appiconset"
  TMP_PLIST="$TMP_ICON_WORK/partial.plist"
  mkdir -p "$TMP_APPICON"

  sips -z 16 16     "$ACTIVE_ICON_PNG" --out "$TMP_APPICON/icon_16x16.png" >/dev/null
  sips -z 32 32     "$ACTIVE_ICON_PNG" --out "$TMP_APPICON/icon_16x16@2x.png" >/dev/null
  sips -z 32 32     "$ACTIVE_ICON_PNG" --out "$TMP_APPICON/icon_32x32.png" >/dev/null
  sips -z 64 64     "$ACTIVE_ICON_PNG" --out "$TMP_APPICON/icon_32x32@2x.png" >/dev/null
  sips -z 128 128   "$ACTIVE_ICON_PNG" --out "$TMP_APPICON/icon_128x128.png" >/dev/null
  sips -z 256 256   "$ACTIVE_ICON_PNG" --out "$TMP_APPICON/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "$ACTIVE_ICON_PNG" --out "$TMP_APPICON/icon_256x256.png" >/dev/null
  sips -z 512 512   "$ACTIVE_ICON_PNG" --out "$TMP_APPICON/icon_256x256@2x.png" >/dev/null
  sips -z 512 512   "$ACTIVE_ICON_PNG" --out "$TMP_APPICON/icon_512x512.png" >/dev/null
  sips -z 1024 1024 "$ACTIVE_ICON_PNG" --out "$TMP_APPICON/icon_512x512@2x.png" >/dev/null

  cat > "$TMP_ASSETS/Contents.json" << 'JSON'
{
  "info": {
    "author": "xcode",
    "version": 1
  }
}
JSON

  cat > "$TMP_APPICON/Contents.json" << 'JSON'
{
  "images": [
    { "filename": "icon_16x16.png",      "idiom": "mac", "scale": "1x", "size": "16x16" },
    { "filename": "icon_16x16@2x.png",   "idiom": "mac", "scale": "2x", "size": "16x16" },
    { "filename": "icon_32x32.png",      "idiom": "mac", "scale": "1x", "size": "32x32" },
    { "filename": "icon_32x32@2x.png",   "idiom": "mac", "scale": "2x", "size": "32x32" },
    { "filename": "icon_128x128.png",    "idiom": "mac", "scale": "1x", "size": "128x128" },
    { "filename": "icon_128x128@2x.png", "idiom": "mac", "scale": "2x", "size": "128x128" },
    { "filename": "icon_256x256.png",    "idiom": "mac", "scale": "1x", "size": "256x256" },
    { "filename": "icon_256x256@2x.png", "idiom": "mac", "scale": "2x", "size": "256x256" },
    { "filename": "icon_512x512.png",    "idiom": "mac", "scale": "1x", "size": "512x512" },
    { "filename": "icon_512x512@2x.png", "idiom": "mac", "scale": "2x", "size": "512x512" }
  ],
  "info": {
    "author": "xcode",
    "version": 1
  }
}
JSON

  xcrun actool "$TMP_ASSETS" \
    --compile "$RESOURCES_DIR" \
    --platform macosx \
    --minimum-deployment-target 14.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$TMP_PLIST" >/dev/null
  rm -rf "$TMP_ICON_WORK"
  trap - EXIT
elif [ -f "$ROOT/Resources/AppIcon.icns" ]; then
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
  <key>CFBundleIconName</key>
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
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>com.beamlink.macos</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>beamlink</string>
      </array>
    </dict>
  </array>
  <key>NSScreenCaptureUsageDescription</key>
  <string>BeamLink uses Screen Recording to share your Mac screen and system audio with your paired Android device.</string>
  <key>NSCameraUsageDescription</key>
  <string>BeamLink uses your Mac camera when you stream it to your paired Android device.</string>
  <key>NSMicrophoneUsageDescription</key>
  <string>BeamLink may access audio devices while streaming screen share audio or your microphone.</string>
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

plutil -replace DTPlatformName -string "macosx" "$CONTENTS_DIR/Info.plist"
plutil -replace DTPlatformVersion -string "$SDK_VER" "$CONTENTS_DIR/Info.plist"
plutil -replace DTSDKName -string "macosx${SDK_VER}" "$CONTENTS_DIR/Info.plist"

# Build & embed macOS Control Center WidgetKit extension (macOS 26+)
CONTROLS_SRC="$ROOT/Sources/BeamLinkControls/BeamLinkControls.swift"
if [ -f "$CONTROLS_SRC" ] && [ -d "$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)" ]; then
  echo "Building BeamLinkControls.appex (Control Center extension)..."
  APPEX_DIR="$CONTENTS_DIR/PlugIns/BeamLinkControls.appex"
  APPEX_MACOS="$APPEX_DIR/Contents/MacOS"
  mkdir -p "$APPEX_MACOS"

  SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
  ARCH="$(uname -m)"
  if [ "$ARCH" = "x86_64" ]; then
    EXT_TARGET="x86_64-apple-macosx26.0"
  else
    EXT_TARGET="arm64-apple-macosx26.0"
  fi

  if xcrun swiftc \
      -O \
      -parse-as-library \
      -application-extension \
      -sdk "$SDK_PATH" \
      -target "$EXT_TARGET" \
      -module-name BeamLinkControls \
      -Xlinker -e -Xlinker _NSExtensionMain \
      -framework AppIntents \
      -framework AppKit \
      -framework Foundation \
      -framework SwiftUI \
      -framework WidgetKit \
      "$CONTROLS_SRC" \
      -o "$APPEX_MACOS/BeamLinkControls"; then
    cat > "$APPEX_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>BeamLink</string>
  <key>CFBundleExecutable</key>
  <string>BeamLinkControls</string>
  <key>CFBundleIdentifier</key>
  <string>com.beamlink.macos.controls</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>BeamLinkControls</string>
  <key>CFBundlePackageType</key>
  <string>XPC!</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>26.0</string>
  <key>DTPlatformName</key>
  <string>macosx</string>
  <key>DTPlatformVersion</key>
  <string>${SDK_VER}</string>
  <key>DTSDKName</key>
  <string>macosx${SDK_VER}</string>
  <key>NSExtension</key>
  <dict>
    <key>NSExtensionPointIdentifier</key>
    <string>com.apple.widgetkit-extension</string>
  </dict>
</dict>
</plist>
EOF
  else
    echo "Warning: BeamLinkControls.appex compile failed; continuing without Control Center extension."
    rm -rf "$APPEX_DIR"
  fi
fi

# Build & embed macOS Share Extension (shows BeamLink in AirDrop / Share menu)
SHARE_SRC="$ROOT/Sources/BeamLinkShare/ShareViewController.swift"
if [ -f "$SHARE_SRC" ] && [ -d "$(xcrun --sdk macosx --show-sdk-path 2>/dev/null || true)" ]; then
  echo "Building BeamLinkShare.appex (Share Menu extension)..."
  SHARE_DIR="$CONTENTS_DIR/PlugIns/BeamLinkShare.appex"
  SHARE_MACOS="$SHARE_DIR/Contents/MacOS"
  mkdir -p "$SHARE_MACOS"

  SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
  ARCH="$(uname -m)"
  if [ "$ARCH" = "x86_64" ]; then
    SHARE_TARGET="x86_64-apple-macosx14.0"
  else
    SHARE_TARGET="arm64-apple-macosx14.0"
  fi

  if xcrun swiftc \
      -O \
      -application-extension \
      -sdk "$SDK_PATH" \
      -target "$SHARE_TARGET" \
      -module-name BeamLinkShare \
      -Xlinker -e -Xlinker _NSExtensionMain \
      -framework AppKit \
      -framework Foundation \
      -framework UniformTypeIdentifiers \
      "$SHARE_SRC" \
      -o "$SHARE_MACOS/BeamLinkShare"; then
    SHARE_RES_DIR="$SHARE_DIR/Contents/Resources"
    mkdir -p "$SHARE_RES_DIR"
    SHARE_ICON_SRC="$ROOT/Resources/ShareIcon.png"
    if [ -f "$SHARE_ICON_SRC" ] && command -v iconutil >/dev/null 2>&1; then
      TMP_SHARE_ICONSET="$(mktemp -d)/ShareIcon.iconset"
      mkdir -p "$TMP_SHARE_ICONSET"
      sips -z 16 16     "$SHARE_ICON_SRC" --out "$TMP_SHARE_ICONSET/icon_16x16.png" >/dev/null
      sips -z 32 32     "$SHARE_ICON_SRC" --out "$TMP_SHARE_ICONSET/icon_16x16@2x.png" >/dev/null
      sips -z 32 32     "$SHARE_ICON_SRC" --out "$TMP_SHARE_ICONSET/icon_32x32.png" >/dev/null
      sips -z 64 64     "$SHARE_ICON_SRC" --out "$TMP_SHARE_ICONSET/icon_32x32@2x.png" >/dev/null
      sips -z 128 128   "$SHARE_ICON_SRC" --out "$TMP_SHARE_ICONSET/icon_128x128.png" >/dev/null
      sips -z 256 256   "$SHARE_ICON_SRC" --out "$TMP_SHARE_ICONSET/icon_128x128@2x.png" >/dev/null
      sips -z 256 256   "$SHARE_ICON_SRC" --out "$TMP_SHARE_ICONSET/icon_256x256.png" >/dev/null
      sips -z 512 512   "$SHARE_ICON_SRC" --out "$TMP_SHARE_ICONSET/icon_256x256@2x.png" >/dev/null
      sips -z 512 512   "$SHARE_ICON_SRC" --out "$TMP_SHARE_ICONSET/icon_512x512.png" >/dev/null
      sips -z 1024 1024 "$SHARE_ICON_SRC" --out "$TMP_SHARE_ICONSET/icon_512x512@2x.png" >/dev/null
      iconutil -c icns "$TMP_SHARE_ICONSET" -o "$SHARE_RES_DIR/ShareIcon.icns"
      rm -rf "$(dirname "$TMP_SHARE_ICONSET")"
    fi
    if [ -f "$ROOT/Resources/ShareIconTemplate.png" ]; then
      cp "$ROOT/Resources/ShareIconTemplate.png" "$SHARE_RES_DIR/ShareIconTemplate.png"
    fi
    if [ -f "$ROOT/Resources/ShareIconTemplate@2x.png" ]; then
      cp "$ROOT/Resources/ShareIconTemplate@2x.png" "$SHARE_RES_DIR/ShareIconTemplate@2x.png"
    fi
    cat > "$SHARE_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>BeamLink</string>
  <key>CFBundleExecutable</key>
  <string>BeamLinkShare</string>
  <key>CFBundleIconFile</key>
  <string>ShareIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.beamlink.macos.share</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>BeamLink</string>
  <key>CFBundlePackageType</key>
  <string>XPC!</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSExtension</key>
  <dict>
    <key>NSExtensionAttributes</key>
    <dict>
      <key>NSExtensionServiceToolbarIconFile</key>
      <string>ShareIconTemplate</string>
      <key>NSExtensionActivationRule</key>
      <dict>
        <key>NSExtensionActivationSupportsFileWithMaxCount</key>
        <integer>50</integer>
        <key>NSExtensionActivationSupportsImageWithMaxCount</key>
        <integer>50</integer>
        <key>NSExtensionActivationSupportsMovieWithMaxCount</key>
        <integer>50</integer>
        <key>NSExtensionActivationSupportsText</key>
        <true/>
        <key>NSExtensionActivationSupportsWebURLWithMaxCount</key>
        <integer>10</integer>
      </dict>
    </dict>
    <key>NSExtensionPointIdentifier</key>
    <string>com.apple.share-services</string>
    <key>NSExtensionPrincipalClass</key>
    <string>ShareViewController</string>
  </dict>
</dict>
</plist>
EOF
  else
    echo "Warning: BeamLinkShare.appex compile failed; continuing without Share extension."
    rm -rf "$SHARE_DIR"
  fi
fi

DRIVER_DIR="$CONTENTS_DIR/Resources/BeamLinkMic.driver"
if [ -f "$ROOT/Sources/BeamLinkMicDriver/BeamLinkMicDriver.c" ]; then
  echo "Building BeamLinkMic.driver (universal CoreAudio HAL virtual mic)..."
  mkdir -p "$DRIVER_DIR/Contents/MacOS"
  cp "$ROOT/Sources/BeamLinkMicDriver/Info.plist" "$DRIVER_DIR/Contents/Info.plist"
  clang -arch arm64 -arch x86_64 -bundle -O2 -Wall \
    -framework CoreFoundation -framework CoreAudio \
    -o "$DRIVER_DIR/Contents/MacOS/BeamLinkMic" \
    "$ROOT/Sources/BeamLinkMicDriver/BeamLinkMicDriver.c"
fi

CONTROLS_ENT="$ROOT/Sources/BeamLinkControls/BeamLinkControls.entitlements"
SHARE_ENT="$ROOT/Sources/BeamLinkShare/BeamLinkShare.entitlements"
SIGN_ID="$(security find-identity -p codesigning 2>/dev/null | grep 'BeamLink Local Dev' | head -n 1 | awk '{print $2}')"
if [ -n "$SIGN_ID" ]; then
  if [ -d "$DRIVER_DIR" ]; then
    echo "Signing BeamLinkMic.driver with BeamLink Local Dev (${SIGN_ID})..."
    codesign --force --sign "$SIGN_ID" "$DRIVER_DIR"
  fi
  if [ -d "$CONTENTS_DIR/PlugIns/BeamLinkControls.appex" ]; then
    echo "Signing BeamLinkControls.appex (sandboxed) with BeamLink Local Dev (${SIGN_ID})..."
    codesign --force --sign "$SIGN_ID" --entitlements "$CONTROLS_ENT" "$CONTENTS_DIR/PlugIns/BeamLinkControls.appex"
  fi
  if [ -d "$CONTENTS_DIR/PlugIns/BeamLinkShare.appex" ]; then
    echo "Signing BeamLinkShare.appex (sandboxed) with BeamLink Local Dev (${SIGN_ID})..."
    codesign --force --sign "$SIGN_ID" --entitlements "$SHARE_ENT" "$CONTENTS_DIR/PlugIns/BeamLinkShare.appex"
  fi
  # Sign outer app WITHOUT --deep so the sandboxed appex entitlements stay intact!
  echo "Signing ${APP_DIR} with BeamLink Local Dev (${SIGN_ID})..."
  if [ -d "$CONTENTS_DIR/Frameworks/WebRTC.framework" ]; then
    codesign --force --sign "$SIGN_ID" "$CONTENTS_DIR/Frameworks/WebRTC.framework"
  fi
  codesign --force --sign "$SIGN_ID" "$APP_DIR"
else
  if [ -d "$DRIVER_DIR" ]; then
    codesign --force --sign - "$DRIVER_DIR"
  fi
  if [ -d "$CONTENTS_DIR/PlugIns/BeamLinkControls.appex" ]; then
    codesign --force --sign - --entitlements "$CONTROLS_ENT" "$CONTENTS_DIR/PlugIns/BeamLinkControls.appex"
  fi
  if [ -d "$CONTENTS_DIR/PlugIns/BeamLinkShare.appex" ]; then
    codesign --force --sign - --entitlements "$SHARE_ENT" "$CONTENTS_DIR/PlugIns/BeamLinkShare.appex"
  fi
  if [ -d "$CONTENTS_DIR/Frameworks/WebRTC.framework" ]; then
    codesign --force --sign - "$CONTENTS_DIR/Frameworks/WebRTC.framework"
  fi
  echo "Ad-hoc signing ${APP_DIR}..."
  codesign --force --sign - "$APP_DIR"
fi
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DIR" 2>/dev/null || true
/System/Library/CoreServices/pbs -update 2>/dev/null || true
echo "Done: ${APP_DIR}"

