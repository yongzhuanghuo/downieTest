#!/usr/bin/env bash
# 给 Downie.app 做 Developer ID 签名 + 公证（可选，发布正式包时用）。
#
# 用法：
#   DEVELOPER_ID_APPLICATION="Developer ID Application: Your Name (TEAMID)" \
#   tools/sign-and-notarize-macos.sh <Downie.app> [Downie4.dmg]
#
# 公证凭据（二选一）：
#   1. APPLE_ID / APPLE_TEAM_ID / APP_SPECIFIC_PASSWORD
#   2. NOTARY_PROFILE（xcrun notarytool store-credentials 保存的 profile）
#
# 发布流程：
#   1. 先只传 app：只做 Developer ID 签名（不单独公证 app，避免大包两次公证）
#   2. 组装 DMG 后传 app + DMG，并设置 DMG_ONLY=1：签名 DMG，整体公证并 staple DMG
set -euo pipefail

APP_PATH="${1:-}"
DMG_PATH="${2:-}"
IDENTITY="${DEVELOPER_ID_APPLICATION:-}"

if [[ -z "$APP_PATH" || ! -d "$APP_PATH" ]]; then
  echo "usage: $0 <Downie.app> [Downie4.dmg]" >&2
  exit 2
fi
if [[ -z "$IDENTITY" ]]; then
  echo "error: DEVELOPER_ID_APPLICATION is required" >&2
  exit 2
fi

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ENTITLEMENTS="$ROOT_DIR/macos/Runner/Release.entitlements"
HELPER_ENTITLEMENTS="$ROOT_DIR/macos/Runner/EmbeddedHelper.entitlements"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

run_timeout() {
  local seconds="$1"
  shift
  /usr/bin/perl -e 'alarm shift; exec @ARGV' "$seconds" "$@"
}

stamp() {
  date -u '+%H:%M:%S'
}

sign() {
  run_timeout 300 /usr/bin/codesign --force --options runtime --timestamp --sign "$IDENTITY" "$1"
}

has_notary_creds() {
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    return 0
  fi
  [[ -n "${APPLE_ID:-}" && -n "${APPLE_TEAM_ID:-}" && -n "${APP_SPECIFIC_PASSWORD:-}" ]]
}

# 提交并等待公证，要求最终状态必须是 Accepted。
notarize() {
  local artifact="$1"
  local output="$TMP_DIR/notary-result.log"
  echo "[$(stamp)] Submitting for notarization: $artifact"
  if [[ -n "${NOTARY_PROFILE:-}" ]]; then
    run_timeout 4200 xcrun notarytool submit "$artifact" \
      --keychain-profile "$NOTARY_PROFILE" --wait --timeout 60m \
      --output-format normal 2>&1 | tee "$output"
  else
    run_timeout 4200 xcrun notarytool submit "$artifact" \
      --apple-id "$APPLE_ID" \
      --team-id "$APPLE_TEAM_ID" \
      --password "$APP_SPECIFIC_PASSWORD" \
      --wait --timeout 60m --output-format normal 2>&1 | tee "$output"
  fi
  if ! grep -Eiq 'status:[[:space:]]*Accepted' "$output"; then
    echo "[$(stamp)] error: notarization was not accepted: $artifact" >&2
    exit 1
  fi
  echo "[$(stamp)] Notarization accepted: $artifact"
}

sign_app() {
  local bin_dir="$APP_PATH/Contents/Frameworks/App.framework/Versions/A/Resources/flutter_assets/assets/bin/macos"
  if [[ ! -d "$bin_dir" ]]; then
    # 兼容旧版 Flutter 资源布局。
    bin_dir="$APP_PATH/Contents/Resources/flutter_assets/assets/bin/macos"
  fi
  if [[ ! -d "$bin_dir" ]]; then
    echo "error: embedded binaries directory not found: $bin_dir" >&2
    exit 1
  fi

  echo "[$(stamp)] Signing embedded binaries ($bin_dir)..."
  while IFS= read -r file; do
    [[ -f "$file" ]] || continue
    if file "$file" | grep -q 'Mach-O'; then
      run_timeout 300 /usr/bin/codesign --force --options runtime --timestamp \
        --entitlements "$HELPER_ENTITLEMENTS" \
        --sign "$IDENTITY" "$file"
    fi
  done < <(find "$bin_dir" -maxdepth 1 -type f | sort)

  echo "[$(stamp)] Signing nested dylibs..."
  while IFS= read -r lib; do
    [[ -f "$lib" ]] || continue
    sign "$lib"
  done < <(find "$APP_PATH/Contents" -type f \( -name '*.dylib' -o -name '*.so' \) | sort -r)

  echo "[$(stamp)] Signing nested bundles..."
  while IFS= read -r bundle; do
    [[ -d "$bundle" ]] || continue
    sign "$bundle"
  done < <(
    find "$APP_PATH/Contents" -type d \
      \( -name '*.framework' -o -name '*.appex' -o -name '*.xpc' -o -name '*.app' \) \
      -print | awk '{ print length($0) "\t" $0 }' | sort -nr | cut -f2-
  )

  echo "[$(stamp)] Signing app..."
  run_timeout 300 /usr/bin/codesign --force --options runtime --timestamp \
    --entitlements "$ENTITLEMENTS" \
    --sign "$IDENTITY" "$APP_PATH"

  echo "[$(stamp)] Verifying app signature..."
  run_timeout 120 /usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_PATH"
}

notarize_app() {
  if ! has_notary_creds; then
    echo "warning: no notary credentials; app signed but not notarized" >&2
    return 0
  fi
  local zip="$TMP_DIR/Downie4-app.zip"
  echo "[$(stamp)] Zipping app for notarization..."
  run_timeout 600 /usr/bin/ditto -c -k --keepParent --sequesterRsrc "$APP_PATH" "$zip"
  notarize "$zip"
  echo "[$(stamp)] Stapling app..."
  run_timeout 180 xcrun stapler staple "$APP_PATH"
  run_timeout 120 xcrun stapler validate "$APP_PATH"
  echo "[$(stamp)] Assessing app with spctl..."
  run_timeout 120 /usr/bin/spctl --assess --type execute --verbose=4 "$APP_PATH" \
    || echo "warning: spctl assess did not pass (notarization ticket already stapled)" >&2
}

if [[ "${DMG_ONLY:-0}" == "1" ]]; then
  echo "[$(stamp)] DMG_ONLY=1: verifying existing app signature..."
  run_timeout 120 /usr/bin/codesign --verify --deep --strict --verbose=2 "$APP_PATH"
else
  sign_app
  if [[ "${NOTARIZE_APP:-0}" == "1" ]]; then
    notarize_app
  fi
fi

if [[ -n "$DMG_PATH" ]]; then
  if [[ ! -f "$DMG_PATH" ]]; then
    echo "error: DMG not found: $DMG_PATH" >&2
    exit 1
  fi
  echo "[$(stamp)] Signing DMG..."
  run_timeout 300 /usr/bin/codesign --force --timestamp --sign "$IDENTITY" "$DMG_PATH"
  run_timeout 120 hdiutil verify "$DMG_PATH"

  if has_notary_creds; then
    notarize "$DMG_PATH"
    echo "[$(stamp)] Stapling DMG..."
    run_timeout 180 xcrun stapler staple "$DMG_PATH"
    run_timeout 120 xcrun stapler validate "$DMG_PATH"
    run_timeout 120 /usr/bin/spctl --assess --type open --context context:primary-signature --verbose=4 "$DMG_PATH" || true
    echo "[$(stamp)] Notarized and stapled: $DMG_PATH"
  else
    echo "warning: no notary credentials; DMG signed but not notarized" >&2
  fi
fi

echo "Done."
