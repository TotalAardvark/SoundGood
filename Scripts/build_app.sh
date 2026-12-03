#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/build"
OBJ_DIR="$BUILD_DIR/obj"
APP_DIR="$BUILD_DIR/SoundGood.app"
SDK_PATH="$(xcrun --show-sdk-path)"
TARGET="arm64-apple-macosx14.0"

rm -rf "$OBJ_DIR" "$APP_DIR"
mkdir -p "$OBJ_DIR" "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

echo "0. Compiling CRNNoise C library..."
mkdir -p "$OBJ_DIR/crnnoise"
(
  cd "$OBJ_DIR/crnnoise"
  clang -O3 -target "$TARGET" -isysroot "$SDK_PATH" \
    -I "$ROOT_DIR/Sources/CRNNoise/include" \
    -I "$ROOT_DIR/Sources/CRNNoise/src" \
    -c "$ROOT_DIR/Sources/CRNNoise/src/celt_lpc.c" \
       "$ROOT_DIR/Sources/CRNNoise/src/denoise.c" \
       "$ROOT_DIR/Sources/CRNNoise/src/kiss_fft.c" \
       "$ROOT_DIR/Sources/CRNNoise/src/pitch.c" \
       "$ROOT_DIR/Sources/CRNNoise/src/rnn.c" \
       "$ROOT_DIR/Sources/CRNNoise/src/rnn_data.c"
  libtool -static -o "$OBJ_DIR/libCRNNoise.a" *.o
)

echo "1. Compiling SoundGoodCore..."
swiftc -O -whole-module-optimization -parse-as-library \
  -target "$TARGET" -sdk "$SDK_PATH" \
  -I "$ROOT_DIR/Sources/CRNNoise/include" \
  -module-name SoundGoodCore \
  -emit-module -emit-module-path "$OBJ_DIR/SoundGoodCore.swiftmodule" \
  -emit-object -o "$OBJ_DIR/SoundGoodCore.o" \
  $(find "$ROOT_DIR/Sources/SoundGoodCore" -name '*.swift')

echo "2. Compiling SoundGood app..."
swiftc -O -whole-module-optimization -parse-as-library \
  -target "$TARGET" -sdk "$SDK_PATH" \
  -I "$OBJ_DIR" \
  -I "$ROOT_DIR/Sources/CRNNoise/include" \
  -module-name SoundGood \
  "$OBJ_DIR/SoundGoodCore.o" \
  "$OBJ_DIR/libCRNNoise.a" \
  $(find "$ROOT_DIR/Sources/SoundGood" -name '*.swift') \
  -framework AppKit -framework AVFoundation -framework AVKit -framework AudioToolbox -framework Accelerate -framework SwiftUI \
  -o "$APP_DIR/Contents/MacOS/SoundGood"

echo "3. Copying Resources..."
if [ -f "$ROOT_DIR/Resources/AppIcon.icns" ]; then
  cp "$ROOT_DIR/Resources/AppIcon.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
fi

cat > "$APP_DIR/Contents/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>SoundGood</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.soundgood.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>SoundGood</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

echo "4. Codesigning bundle..."
codesign --force --deep --sign - "$APP_DIR"

echo "Built $APP_DIR successfully!"
touch "$APP_DIR"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$APP_DIR" || true
