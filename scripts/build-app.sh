#!/bin/bash
# Build a standalone Universal Binary (Apple Silicon + Intel) macOS app bundle and DMG
# for Work Recorder — no Hammerspoon or Xcode CLT required for end users.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:-1.1.0}"
APP_NAME="Work Recorder"
BIN_NAME="WorkRecorder"
BUNDLE_ID="com.nick353.work-recorder"
DIST_DIR="$ROOT/dist"
BUILD_DIR="$DIST_DIR/build"
APP_BUNDLE="$DIST_DIR/${APP_NAME}.app"
DMG_NAME="Work-Recorder-${VERSION}-universal.dmg"
DMG_PATH="$DIST_DIR/$DMG_NAME"

mkdir -p "$BUILD_DIR"
rm -rf "$APP_BUNDLE" "$DMG_PATH"

echo "==> Compiling WorkRecorder Universal Binary (arm64 + x86_64)..."
swiftc -O -parse-as-library \
  -target arm64-apple-macosx13.0 \
  "$ROOT/macos/WorkRecorderApp.swift" \
  -framework AppKit -framework Foundation -framework ServiceManagement \
  -o "$BUILD_DIR/${BIN_NAME}-arm64"

swiftc -O -parse-as-library \
  -target x86_64-apple-macosx13.0 \
  "$ROOT/macos/WorkRecorderApp.swift" \
  -framework AppKit -framework Foundation -framework ServiceManagement \
  -o "$BUILD_DIR/${BIN_NAME}-x86_64"

echo "==> Compiling VideoShrinker Universal Binary (AVFoundation zero-dependency)..."
swiftc -O -parse-as-library \
  -target arm64-apple-macosx13.0 \
  "$ROOT/native/VideoShrinker.swift" \
  -framework AVFoundation -framework CoreMedia -framework CoreGraphics -framework ImageIO -framework UniformTypeIdentifiers -framework Foundation \
  -o "$BUILD_DIR/video-shrinker-arm64"

swiftc -O -parse-as-library \
  -target x86_64-apple-macosx13.0 \
  "$ROOT/native/VideoShrinker.swift" \
  -framework AVFoundation -framework CoreMedia -framework CoreGraphics -framework ImageIO -framework UniformTypeIdentifiers -framework Foundation \
  -o "$BUILD_DIR/video-shrinker-x86_64"

echo "==> Compiling AudioCapture Universal Binary (macOS 15 ScreenCaptureKit)..."
swiftc -O -parse-as-library \
  -target arm64-apple-macosx15.0 \
  "$ROOT/native/AudioCapture.swift" \
  -framework ScreenCaptureKit -framework AVFoundation -framework CoreMedia \
  -o "$BUILD_DIR/audio-capture-arm64"

swiftc -O -parse-as-library \
  -target x86_64-apple-macosx15.0 \
  "$ROOT/native/AudioCapture.swift" \
  -framework ScreenCaptureKit -framework AVFoundation -framework CoreMedia \
  -o "$BUILD_DIR/audio-capture-x86_64"

mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources/scripts" "$APP_BUNDLE/Contents/Resources/bin" "$APP_BUNDLE/Contents/Resources/mcp"
lipo -create \
  "$BUILD_DIR/${BIN_NAME}-arm64" \
  "$BUILD_DIR/${BIN_NAME}-x86_64" \
  -output "$APP_BUNDLE/Contents/MacOS/${BIN_NAME}"
chmod +x "$APP_BUNDLE/Contents/MacOS/${BIN_NAME}"

lipo -create \
  "$BUILD_DIR/video-shrinker-arm64" \
  "$BUILD_DIR/video-shrinker-x86_64" \
  -output "$APP_BUNDLE/Contents/Resources/bin/video-shrinker"
chmod +x "$APP_BUNDLE/Contents/Resources/bin/video-shrinker"

lipo -create \
  "$BUILD_DIR/audio-capture-arm64" \
  "$BUILD_DIR/audio-capture-x86_64" \
  -output "$APP_BUNDLE/Contents/Resources/bin/audio-capture"
chmod +x "$APP_BUNDLE/Contents/Resources/bin/audio-capture"

echo "==> Bundling recording, compression, and MCP server scripts..."
for s in rec-run.sh ingest.sh audio-run.sh ingest-audio.sh; do
  cp "$ROOT/scripts/$s" "$APP_BUNDLE/Contents/Resources/scripts/$s"
  chmod +x "$APP_BUNDLE/Contents/Resources/scripts/$s"
done
cp "$ROOT/mcp/work_recorder_mcp.py" "$APP_BUNDLE/Contents/Resources/mcp/work_recorder_mcp.py"
chmod +x "$APP_BUNDLE/Contents/Resources/mcp/work_recorder_mcp.py"
cp "$ROOT/config.example.json" "$APP_BUNDLE/Contents/Resources/config.example.json"

echo "==> Generating app icon..."
ICONSET="$BUILD_DIR/AppIcon.iconset"
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
python3 - "$ICONSET" <<'PY'
import os, sys
iconset = sys.argv[1]
try:
    from PIL import Image, ImageDraw
    def render(size, out):
        im = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        d = ImageDraw.Draw(im)
        pad = int(size * 0.08)
        rad = int(size * 0.22)
        d.rounded_rectangle([pad, pad, size - pad, size - pad], radius=rad, fill=(14, 15, 20, 255), outline=(48, 52, 66, 255), width=max(1, size // 64))
        cx = size // 2
        cy1 = int(size * 0.35)
        cy2 = int(size * 0.67)
        r = int(size * 0.12)
        w = max(2, int(size * 0.04))
        # Top red record dot + ring
        d.ellipse([cx - r - w, cy1 - r - w, cx + r + w, cy1 + r + w], outline=(80, 84, 96, 255), width=w)
        d.ellipse([cx - int(r * 0.72), cy1 - int(r * 0.72), cx + int(r * 0.72), cy1 + int(r * 0.72)], fill=(245, 59, 54, 255))
        # Bottom blue waveform + ring
        d.ellipse([cx - r - w, cy2 - r - w, cx + r + w, cy2 + r + w], outline=(80, 84, 96, 255), width=w)
        bw = max(2, int(size * 0.032))
        for dx, bh in [(-int(r*0.5), int(r*0.45)), (0, int(r*0.85)), (int(r*0.5), int(r*0.55))]:
            d.rounded_rectangle([cx + dx - bw//2, cy2 - bh//2, cx + dx + bw//2, cy2 + bh//2], radius=max(1, bw//2), fill=(61, 171, 255, 255))
        im.save(out)
    for sz in (16, 32, 128, 256, 512):
        render(sz, os.path.join(iconset, f"icon_{sz}x{sz}.png"))
        render(sz * 2, os.path.join(iconset, f"icon_{sz}x{sz}@2x.png"))
except Exception as e:
    print("Icon fallback:", e)
PY

if [ -f "$ICONSET/icon_512x512@2x.png" ] && command -v iconutil >/dev/null 2>&1; then
  iconutil -c icns "$ICONSET" -o "$APP_BUNDLE/Contents/Resources/AppIcon.icns" || true
fi

cat > "$APP_BUNDLE/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleExecutable</key>
  <string>${BIN_NAME}</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>${APP_NAME}</string>
  <key>CFBundleDisplayName</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${VERSION}</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSMicrophoneUsageDescription</key>
  <string>Work Recorder uses your microphone to capture your voice during meetings and optional screen recordings.</string>
  <key>NSScreenCaptureUsageDescription</key>
  <string>Work Recorder captures your screen and system audio locally with zero cloud uploads.</string>
</dict>
</plist>
EOF

if [ -n "${DEVELOPER_ID_IDENTITY:-}" ]; then
  echo "==> Signing with Developer ID (Hardened Runtime)..."
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_IDENTITY" "$APP_BUNDLE/Contents/Resources/bin/video-shrinker"
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_IDENTITY" "$APP_BUNDLE/Contents/Resources/bin/audio-capture"
  codesign --force --deep --options runtime --timestamp --sign "$DEVELOPER_ID_IDENTITY" "$APP_BUNDLE"
else
  echo "==> Ad-hoc code signing (set DEVELOPER_ID_IDENTITY to sign & notarize)..."
  codesign --force --deep --sign - "$APP_BUNDLE"
fi

if [ "${SKIP_DMG:-0}" != "1" ]; then
  echo "==> Creating DMG..."
  STAGE="$BUILD_DIR/dmg-stage"
  rm -rf "$STAGE"
  mkdir -p "$STAGE"
  cp -R "$APP_BUNDLE" "$STAGE/"
  ln -s /Applications "$STAGE/Applications"
  hdiutil create -volname "$APP_NAME" -srcfolder "$STAGE" -ov -format UDZO "$DMG_PATH" >/dev/null
  if [ -n "${DEVELOPER_ID_IDENTITY:-}" ]; then
    codesign --force --timestamp --sign "$DEVELOPER_ID_IDENTITY" "$DMG_PATH"
    if [ -n "${NOTARY_PROFILE:-}" ]; then
      echo "==> Submitting DMG for Apple notarization (profile: $NOTARY_PROFILE)..."
      xcrun notarytool submit "$DMG_PATH" --keychain-profile "$NOTARY_PROFILE" --wait
      xcrun stapler staple "$DMG_PATH"
    fi
  fi
  shasum -a 256 "$DMG_PATH" > "$DMG_PATH.sha256"
  echo "==> Built: $DMG_PATH"
  cat "$DMG_PATH.sha256"
fi

echo "==> App bundle ready: $APP_BUNDLE"
lipo -info "$APP_BUNDLE/Contents/MacOS/${BIN_NAME}"
lipo -info "$APP_BUNDLE/Contents/Resources/bin/video-shrinker"
lipo -info "$APP_BUNDLE/Contents/Resources/bin/audio-capture"
