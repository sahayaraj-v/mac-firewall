#!/usr/bin/env bash
set -euo pipefail

# Builds MacFirewall.app (Universal Binary: arm64 + x86_64) and packages it into a compressed DMG.
# Must be executed on macOS with Xcode Command Line Tools installed.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PROJECT="$ROOT_DIR/MacFirewall.xcodeproj"

CONFIGURATION="LocalDev"
SCHEME="MacFirewall (Local Dev)"
OUTPUT_DMG="$ROOT_DIR/dist/MacFirewall.dmg"
BUILD_DIR="$ROOT_DIR/build/dmg-build"
UNIVERSAL="1"
RUN_TESTS="0"

usage() {
  cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --configuration <LocalDev|Debug|Release>  Build configuration (default: LocalDev)
  --scheme <name>                           Xcode scheme (default: auto-selected from configuration)
  --output <path>                           Output DMG path (default: dist/MacFirewall.dmg)
  --test                                    Run unit tests before packaging DMG
  --native-arch-only                        Build only for the current Mac architecture instead of universal
  -h, --help                                Show this help message
EOF
}

SCHEME_EXPLICIT="0"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --configuration)
      CONFIGURATION="$2"
      shift 2
      ;;
    --scheme)
      SCHEME="$2"
      SCHEME_EXPLICIT="1"
      shift 2
      ;;
    --output)
      OUTPUT_DMG="$2"
      shift 2
      ;;
    --test)
      RUN_TESTS="1"
      shift
      ;;
    --native-arch-only)
      UNIVERSAL="0"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage
      exit 1
      ;;
  esac
done

if [[ "$SCHEME_EXPLICIT" == "0" ]]; then
  if [[ "$CONFIGURATION" == "LocalDev" ]]; then
    SCHEME="MacFirewall (Local Dev)"
  else
    SCHEME="MacFirewall"
  fi
fi

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: Building a macOS .app and .dmg requires macOS with Xcode (xcodebuild & hdiutil)." >&2
  echo "Run this script on a Mac, or use the GitHub Actions workflow (.github/workflows/build-dmg.yml)." >&2
  exit 1
fi

command -v xcodebuild >/dev/null 2>&1 || { echo "Error: xcodebuild not found. Install Xcode first." >&2; exit 1; }
command -v hdiutil >/dev/null 2>&1 || { echo "Error: hdiutil not found." >&2; exit 1; }

DERIVED_DATA="$BUILD_DIR/DerivedData"
STAGING_DIR="$BUILD_DIR/staging"
mkdir -p "$(dirname "$OUTPUT_DMG")" "$BUILD_DIR"
rm -rf "$STAGING_DIR"

echo "==> Project:       $PROJECT"
echo "==> Scheme:        $SCHEME"
echo "==> Configuration: $CONFIGURATION"
echo "==> Output DMG:    $OUTPUT_DMG"

if [[ "$RUN_TESTS" == "1" ]]; then
  echo "==> Running unit tests..."
  xcodebuild test \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -derivedDataPath "$DERIVED_DATA" \
    ONLY_ACTIVE_ARCH=YES
fi

echo "==> Building MacFirewall.app..."
BUILD_ARGS=(
  -project "$PROJECT"
  -scheme "$SCHEME"
  -configuration "$CONFIGURATION"
  -derivedDataPath "$DERIVED_DATA"
)

if [[ "$UNIVERSAL" == "1" ]]; then
  BUILD_ARGS+=(ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO)
fi

xcodebuild "${BUILD_ARGS[@]}" build

APP_PATH="$DERIVED_DATA/Build/Products/$CONFIGURATION/MacFirewall.app"
if [[ ! -d "$APP_PATH" ]]; then
  echo "Error: Expected app bundle not found at $APP_PATH" >&2
  exit 1
fi

echo "==> Staging DMG contents..."
mkdir -p "$STAGING_DIR"
ditto "$APP_PATH" "$STAGING_DIR/MacFirewall.app"
ln -s /Applications "$STAGING_DIR/Applications"

echo "==> Creating compressed DMG..."
rm -f "$OUTPUT_DMG" "${OUTPUT_DMG}.sha256"
hdiutil create \
  -volname "MacFirewall" \
  -srcfolder "$STAGING_DIR" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$OUTPUT_DMG"

echo "==> Verifying DMG..."
hdiutil verify "$OUTPUT_DMG"

(
  cd "$(dirname "$OUTPUT_DMG")"
  shasum -a 256 "$(basename "$OUTPUT_DMG")" > "$(basename "$OUTPUT_DMG").sha256"
)

echo "==> Done!"
echo "    DMG:    $OUTPUT_DMG"
echo "    SHA256: $(cat "${OUTPUT_DMG}.sha256")"
