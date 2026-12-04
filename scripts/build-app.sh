#!/bin/bash
# Buduje MacZilla.app. Działa z samym Command Line Tools (bez zaakceptowanej licencji Xcode).
#
# Użycie:
#   ./scripts/build-app.sh                 # nowa wersja patch (x.y.z), np. 1.0.0 -> 1.0.1
#   ./scripts/build-app.sh minor           # nowa wersja minor (1.1.0)
#   ./scripts/build-app.sh major           # nowa wersja major (2.0.0)
#   ./scripts/build-app.sh 1.2.3           # konkretna wersja
#   ./scripts/build-app.sh --no-bump       # ta sama wersja x.y.z, nowy numer builda
#   ./scripts/build-app.sh release         # build release (pierwszy argument konfiguracji)
#
# Każdy build zapisuje:
#   build/MacZilla.app              build (stała nazwa pliku)
#   bin/MacZilla.app                ta sama aplikacja (skrót)
#   build/build-info.json           wersja, numer builda, commit, data
#   VERSION                         źródło prawdy numeru x.y.z
# Wersja jest w Info.plist i w „O programie MacZilla”; nazwa pliku
# aplikacji nie zawiera wersji.
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Library/Developer/CommandLineTools}"
PLUGIN=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/usr/lib/swift/host/plugins/libSwiftUIMacros.dylib
FLAGS=()
[ -f "$PLUGIN" ] && FLAGS=(-Xswiftc -load-plugin-library -Xswiftc "$PLUGIN")

CONFIG="debug"
BUMP="patch"
for arg in "$@"; do
  case "$arg" in
    debug|release) CONFIG="$arg" ;;
    major|minor|patch) BUMP="$arg" ;;
    --no-bump) BUMP="none" ;;
    [0-9]*.[0-9]*.[0-9]*) BUMP="$arg" ;;
    *) echo "Nieznany argument: $arg" >&2; exit 1 ;;
  esac
done

VERSION_FILE="VERSION"
[ -f "$VERSION_FILE" ] || echo "1.0.0" > "$VERSION_FILE"
CURRENT="$(tr -d '[:space:]' < "$VERSION_FILE")"
if ! [[ "$CURRENT" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  echo "Zły numer wersji w $VERSION_FILE: $CURRENT" >&2
  exit 1
fi

NEXT="$CURRENT"
case "$BUMP" in
  major|minor|patch)
    IFS=. read -r MAJOR MINOR PATCH <<< "$CURRENT"
    case "$BUMP" in
      major) NEXT="$((MAJOR + 1)).0.0" ;;
      minor) NEXT="$MAJOR.$((MINOR + 1)).0" ;;
      patch) NEXT="$MAJOR.$MINOR.$((PATCH + 1))" ;;
    esac
    ;;
  none) ;;
  *)
    if ! [[ "$BUMP" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
      echo "Nieznany argument wersji: $BUMP" >&2
      exit 1
    fi
    NEXT="$BUMP"
    ;;
esac

swift build -c "$CONFIG" "${FLAGS[@]}"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/MacZilla"

APP="build/MacZilla.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/MacZilla"
cp Resources/Info.plist "$APP/Contents/Info.plist"
for L in Resources/*.lproj; do cp -R "$L" "$APP/Contents/Resources/"; done

ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s icon.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) icon.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$(dirname "$ICONSET")"

# Numer builda rośnie przy każdym przebiegu; źródłem wersji x.y.z jest plik VERSION.
mkdir -p build
BUILD_NUMBER="$(cat build/.build-number 2>/dev/null || echo 0)"
BUILD_NUMBER="$((BUILD_NUMBER + 1))"
echo "$BUILD_NUMBER" > build/.build-number

plutil -replace CFBundleShortVersionString -string "$NEXT" "$APP/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$APP/Contents/Info.plist"

codesign --force --sign - "$APP" >/dev/null 2>&1 || true

APP_BIN=bin/MacZilla.app
rm -rf "$APP_BIN"
ditto "$APP" "$APP_BIN"

cat > build/build-info.json <<EOF
{
  "version": "$NEXT",
  "build": "$BUILD_NUMBER",
  "previousVersion": "$CURRENT",
  "config": "$CONFIG",
  "commit": "$(git rev-parse --short HEAD 2>/dev/null || echo unknown)",
  "builtAt": "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
EOF
echo "$NEXT" > "$VERSION_FILE"

echo "OK: $APP"
echo "OK: $APP_BIN"
echo "Nowa wersja: $NEXT (build $BUILD_NUMBER)"