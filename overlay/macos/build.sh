#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC_DIR="${ROOT_DIR}/overlay/macos/Sources"
APP_BUNDLE="${1:?Usage: build.sh <output-AmbientOverlay.app-path>}"
MACOS_DIR="${APP_BUNDLE}/Contents/MacOS"
RES_DIR="${APP_BUNDLE}/Contents/Resources"
OUT_BIN="${MACOS_DIR}/agy-ambient-overlay"
PLIST_PATH="${APP_BUNDLE}/Contents/Info.plist"

rm -rf "${APP_BUNDLE}"
mkdir -p "${MACOS_DIR}" "${RES_DIR}"

cat > "${PLIST_PATH}" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>Ambient Studio Overlay</string>
  <key>CFBundleExecutable</key>
  <string>agy-ambient-overlay</string>
  <key>CFBundleIdentifier</key>
  <string>com.agy-ambient.overlay</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Ambient Studio Overlay</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>2.4.0</string>
  <key>CFBundleVersion</key>
  <string>7</string>
  <key>LSMinimumSystemVersion</key>
  <string>13.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
</dict>
</plist>
EOF

echo "[agy-ambient] Compiling native macOS Swift overlay -> ${APP_BUNDLE}"
swiftc -O \
  -parse-as-library \
  -framework AppKit \
  -framework CoreGraphics \
  -framework QuartzCore \
  -framework ApplicationServices \
  "${SRC_DIR}/Config.swift" \
  "${SRC_DIR}/AccessibilityTracker.swift" \
  "${SRC_DIR}/WindowTracker.swift" \
  "${SRC_DIR}/ParticleEngine.swift" \
  "${SRC_DIR}/AppMain.swift" \
  -o "${OUT_BIN}"

chmod 0755 "${OUT_BIN}"

# Ad-hoc sign and verify strictly (surface any signing error immediately)
codesign --force --deep --sign - --identifier "com.agy-ambient.overlay" "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

echo "[agy-ambient] Build & signature verified: $(ls -lh "${OUT_BIN}" | awk '{print $5, $9}')"
