#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

BUILD_PATH="${BUILD_PATH:-$ROOT/.build}"

# Prefer full Xcode so actool can compile Icon Composer (.icon) assets.
if [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
fi

echo "Building Zinc (release)..."
swift build -c release --build-path "$BUILD_PATH"

BIN=""
for candidate in \
  "$BUILD_PATH/release/Zinc" \
  "$BUILD_PATH/arm64-apple-macosx/release/Zinc" \
  "$BUILD_PATH/x86_64-apple-macosx/release/Zinc"; do
  if [[ -f "$candidate" ]]; then
    BIN="$candidate"
    break
  fi
done

if [[ -z "$BIN" ]]; then
  echo "error: could not find Zinc binary under $BUILD_PATH" >&2
  exit 1
fi

APP="$ROOT/Zinc.app"
CONTENTS="$APP/Contents"
MACOS="$CONTENTS/MacOS"
RESOURCES="$CONTENTS/Resources"

rm -rf "$APP"
mkdir -p "$MACOS" "$RESOURCES"

cp "$BIN" "$MACOS/Zinc"
cp "$ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$ROOT/Resources/MenubarIcon.svg" "$RESOURCES/MenubarIcon.svg"

# Stamp marketing version from VERSION (single source); build number from CI.
VERSION_FILE="$ROOT/VERSION"
if [[ ! -f "$VERSION_FILE" ]]; then
  echo "error: missing $VERSION_FILE" >&2
  exit 1
fi
MARKETING_VERSION="$(tr -d '[:space:]' < "$VERSION_FILE")"
if [[ -z "$MARKETING_VERSION" ]]; then
  echo "error: $VERSION_FILE is empty" >&2
  exit 1
fi
BUILD_NUMBER="${BUILD_NUMBER:-1}"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $MARKETING_VERSION" "$CONTENTS/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$CONTENTS/Info.plist"
echo "Version: $MARKETING_VERSION ($BUILD_NUMBER)"

ICON_SOURCE="$ROOT/Resources/zincIcon.icon"
ICON_OUT=""
if [[ -d "$ICON_SOURCE" ]]; then
  echo "Compiling app icon..."
  ICON_OUT="$(mktemp -d)"
  xcrun actool "$ICON_SOURCE" \
    --compile "$ICON_OUT" \
    --platform macosx \
    --minimum-deployment-target 14.0 \
    --app-icon zincIcon \
    --output-partial-info-plist "$ICON_OUT/partial.plist" \
    --errors --warnings \
    --output-format human-readable-text
  cp "$ICON_OUT/Assets.car" "$RESOURCES/Assets.car"
  cp "$ICON_OUT/zincIcon.icns" "$RESOURCES/zincIcon.icns"
else
  echo "warning: missing $ICON_SOURCE — app icon not bundled" >&2
fi

# Prefer a real Apple Development identity so Accessibility TCC grants stick.
# Ad-hoc (-s -) changes CDHash every rebuild and macOS ignores the toggle.
IDENTITY="${CODE_SIGN_IDENTITY:-}"
if [[ -z "$IDENTITY" ]]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"\(Apple Development:[^"]*\)".*/\1/p' \
    | head -n 1 || true)"
fi
if [[ -z "$IDENTITY" ]]; then
  IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
    | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' \
    | head -n 1 || true)"
fi

ENTITLEMENTS_SRC="$ROOT/Resources/Zinc.entitlements"
if [[ ! -f "$ENTITLEMENTS_SRC" ]]; then
  echo "error: missing entitlements file at $ENTITLEMENTS_SRC" >&2
  exit 1
fi

ENTITLEMENTS=""
cleanup() {
  [[ -n "${ICON_OUT:-}" ]] && rm -rf "$ICON_OUT"
  [[ -n "${ENTITLEMENTS:-}" ]] && rm -f "$ENTITLEMENTS"
}
trap cleanup EXIT

# codesign does not expand Xcode build settings. For local builds without a
# provisioning profile, drop restricted iCloud entitlements — otherwise launchd
# kills the app (POSIX 163 / "application cannot be opened").
ENTITLEMENTS="$(mktemp -t zinc-entitlements).plist"
cp "$ENTITLEMENTS_SRC" "$ENTITLEMENTS"

TEAM_ID="$(security find-certificate -a -c "Apple Development" -p 2>/dev/null \
  | openssl x509 -noout -subject 2>/dev/null \
  | sed -n 's/.*OU = \([A-Z0-9]*\).*/\1/p' \
  | head -n 1 || true)"
TEAM_ID="${TEAM_ID:-WXNQKK9Q8F}"
sed -i '' "s/\$(TeamIdentifierPrefix)/${TEAM_ID}./g" "$ENTITLEMENTS"

if [[ -z "${PROVISIONING_PROFILE_PATH:-}" ]]; then
  echo "Local build: signing without iCloud entitlements (set PROVISIONING_PROFILE_PATH to keep them)"
  /usr/libexec/PlistBuddy -c 'Delete :com.apple.developer.icloud-container-identifiers' "$ENTITLEMENTS" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c 'Delete :com.apple.developer.icloud-services' "$ENTITLEMENTS" 2>/dev/null || true
  /usr/libexec/PlistBuddy -c 'Delete :com.apple.developer.ubiquity-kvstore-identifier' "$ENTITLEMENTS" 2>/dev/null || true
else
  cp "$PROVISIONING_PROFILE_PATH" "$CONTENTS/embedded.provisionprofile"
fi

ADHOC_SIGN=0
if [[ -n "$IDENTITY" ]]; then
  echo "Signing with: $IDENTITY"
  codesign -s "$IDENTITY" --force --deep --options runtime --entitlements "$ENTITLEMENTS" "$APP"
else
  ADHOC_SIGN=1
  cat >&2 <<'EOF'
!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
!!  AD-HOC SIGNING FALLBACK
!!  No Apple Development / Developer ID identity found.
!!  Signing Zinc.app with codesign -s - (ad-hoc).
!!
!!  Accessibility TCC is tied to the app's CDHash. Ad-hoc signing
!!  rotates the CDHash on EVERY rebuild, so macOS will ignore a
!!  previously enabled Accessibility toggle.
!!
!!  After EACH rebuild you must:
!!    1. Quit Zinc
!!    2. System Settings → Privacy & Security → Accessibility
!!    3. Remove Zinc if listed, then re-add / enable it
!!    4. open Zinc.app  (never run the raw .build binary)
!!
!!  Prefer an Apple Development certificate so the grant sticks.
!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!!
EOF
  codesign -s - --force --deep --identifier "com.zurmely.zinc" --entitlements "$ENTITLEMENTS" "$APP"
fi

if [[ -x "$ROOT/scripts/verify-release.sh" ]]; then
  "$ROOT/scripts/verify-release.sh" "$APP"
  if [[ "${VERIFY_BROWSER_CAPTURE:-}" == "1" ]]; then
    "$ROOT/scripts/verify-release.sh" --browser "$APP"
  fi
fi

codesign -dv "$APP" 2>&1 | sed -n '1,12p' || true
echo "=== Entitlements embedded ==="
codesign -d --entitlements - "$APP" 2>/dev/null || true

echo "Built $APP (SPM build path: $BUILD_PATH)"
echo "Run: open $APP"
if [[ "$ADHOC_SIGN" -eq 1 ]]; then
  echo "NOTE: ad-hoc build — re-grant Accessibility after this rebuild before testing double-Shift." >&2
fi
