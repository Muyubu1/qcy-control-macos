#!/bin/zsh
set -euo pipefail

cd "$(dirname "$0")"

APP="QCY Kontrol.app"
EXEC="QCYKontrol"
MODE="native"
TARGET_ARCH="$(uname -m)"

usage() {
  echo "Usage: ./build.sh [--universal | --arch <x86_64|arm64>]"
  echo "  (default)       Build for the current machine architecture ($(uname -m))"
  echo "  -u, --universal Build Universal Binary (x86_64 + arm64)"
  echo "  --arch <arch>   Build for a specific architecture (x86_64 or arm64)"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    -u|--universal)
      MODE="universal"
      shift
      ;;
    --arch)
      if [[ -z "${2:-}" || ( "$2" != "x86_64" && "$2" != "arm64" ) ]]; then
        echo "Error: --arch requires 'x86_64' or 'arm64'" >&2
        exit 1
      fi
      MODE="single"
      TARGET_ARCH="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

trap 'rm -f "$EXEC-intel" "$EXEC-arm"' EXIT

build_arch() {
  local arch="$1"
  local out="$2"
  echo "Building for $arch..."
  swiftc -O -parse-as-library \
    -target "${arch}-apple-macos13" \
    Sources/*.swift \
    -framework IOBluetooth \
    -o "$out"
}

# Validate model profiles before building
MODELS_DIR="../models"
if [[ -d "$MODELS_DIR" ]]; then
  if command -v python3 >/dev/null 2>&1 && [[ -f "../tools/validate_models.py" ]]; then
    python3 ../tools/validate_models.py "$MODELS_DIR"
  fi
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Models"

if [[ "$MODE" == "universal" ]]; then
  build_arch x86_64 "$EXEC-intel"
  build_arch arm64 "$EXEC-arm"

  lipo -create \
    "$EXEC-intel" \
    "$EXEC-arm" \
    -output "$APP/Contents/MacOS/$EXEC"
else
  build_arch "$TARGET_ARCH" "$APP/Contents/MacOS/$EXEC"
fi

# Bundle model definitions (*.json except schema.json)
if [[ -d "$MODELS_DIR" ]]; then
  for model_file in "$MODELS_DIR"/*.json(N); do
    [[ "${model_file:t}" == "schema.json" ]] && continue
    cp "$model_file" "$APP/Contents/Resources/Models/"
  done
fi

# Copy localizations (*.lproj)
if [[ -d "Localizations" ]]; then
  for lproj in Localizations/*.lproj(N); do
    for strings_file in "$lproj"/*.strings(N); do
      plutil -lint -s "$strings_file"
    done
    cp -R "$lproj" "$APP/Contents/Resources/"
  done
fi

# Create Info.plist
cat > "$APP/Contents/Info.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleIdentifier</key><string>io.github.muyubu1.qcycontrol</string>
<key>CFBundleName</key><string>QCY Kontrol</string>
<key>CFBundleExecutable</key><string>QCYKontrol</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>LSUIElement</key><true/>
<key>NSBluetoothAlwaysUsageDescription</key><string>Bluetooth is required to change your QCY earbuds settings.</string>
</dict></plist>
PL

# Sign app
codesign --force --deep -s - "$APP"

# Verify architectures
echo "Architectures:"
lipo -archs "$APP/Contents/MacOS/$EXEC"

echo "OK: $PWD/$APP"
