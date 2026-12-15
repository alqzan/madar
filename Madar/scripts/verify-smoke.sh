#!/bin/bash
# Smoke-test the real app: Debug build, install on an approved simulator, launch on an isolated synthetic
# store, wait for its first ready screen, check for a crash, and save a screenshot.
# Usage: bash scripts/verify-smoke.sh [KEY=VALUE ...]   e.g. MADAR_UI_HABIT_FIXTURE=showcase
# SIMULATOR may be the iPhone (default) or the approved iPad; SKIP_BUILD=1 reuses the last Debug build.
# SMOKE_SETTLE waits that many seconds after the ready screen before the screenshot (default 0).
# SMOKE_TIMEOUT sets the maximum number of seconds to wait for a ready screen (default 45).
set -euo pipefail
cd "$(dirname "$0")/.."
SIM="${SIMULATOR:-75357395-546A-4BF5-AB25-5C9BCF59609B}"
case "$SIM" in
  75357395-546A-4BF5-AB25-5C9BCF59609B|E2227D87-39BF-4E51-ABB5-409971A5F28C) ;;
  *) echo "verify-smoke: only the two approved simulators are allowed" >&2; exit 2 ;;
esac
BUNDLE=com.alqzan.madar2
OUT=Artifacts/verify; mkdir -p "$OUT"
STAMP=$(date +%Y%m%d-%H%M%S)
SESSION_ID="${MADAR_SESSION_ID:-${CODEX_SESSION_ID:-${CODEX_THREAD_ID:-}}}"
if [[ -n "$SESSION_ID" && "${MADAR_SESSION_LEASE:-}" != "$SESSION_ID" ]]; then
  exec python3 scripts/session-cleanup.py hold --session "$SESSION_ID" -- \
    env MADAR_SESSION_LEASE="$SESSION_ID" bash "$PWD/scripts/verify-smoke.sh" "$@"
fi
DERIVED=DerivedData
if [[ -n "$SESSION_ID" ]]; then
  DERIVED=$(python3 scripts/session-cleanup.py xcode-path --session "$SESSION_ID")
  if [[ "${SKIP_BUILD:-0}" == "1" && ! -d "$DERIVED/Build/Products/Debug-iphonesimulator/Madar.app" ]]; then
    echo "verify-smoke: no build exists in this session; run without SKIP_BUILD" >&2
    exit 1
  fi
fi
READY_TIMEOUT=${SMOKE_TIMEOUT-${SMOKE_WAIT-45}}
if [[ ! "$READY_TIMEOUT" =~ ^[1-9][0-9]*$ ]]; then
  echo "verify-smoke: SMOKE_TIMEOUT must be a positive integer" >&2
  exit 2
fi
if [ "${SKIP_BUILD:-0}" != "1" ]; then
  BUILD_LOG="$OUT/build-$STAMP.log"
  BUILD=(xcodebuild -project Madar.xcodeproj -scheme Madar -destination "platform=iOS Simulator,id=$SIM" \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES)
  if [[ -n "$SESSION_ID" ]]; then
    BUILD_LOG="$DERIVED/build-$STAMP.log"
    BUILD=(python3 scripts/session-cleanup.py run --session "$SESSION_ID" -- "${BUILD[@]}" build)
  else
    BUILD+=( -derivedDataPath "$DERIVED" build )
  fi
  "${BUILD[@]}" > "$BUILD_LOG" 2>&1 \
    || { echo "verify-smoke: BUILD FAILED, see $BUILD_LOG" >&2; grep -m10 "error:" "$BUILD_LOG" >&2 || true; exit 1; }
fi
xcrun simctl bootstatus "$SIM" -b > /dev/null
xcrun simctl install "$SIM" "$DERIVED/Build/Products/Debug-iphonesimulator/Madar.app"
APP_DATA=$(xcrun simctl get_app_container "$SIM" "$BUNDLE" data)
TOKEN=$(/usr/bin/uuidgen)
MARKER="$APP_DATA/tmp/madar-smoke-ready-$TOKEN"
(set -C; : > "$MARKER")
trap 'rm -f -- "$MARKER"' EXIT
CRASHES=~/Library/Logs/DiagnosticReports
before=$(ls "$CRASHES" 2>/dev/null | grep -c "^Madar" || true)
xcrun simctl terminate "$SIM" "$BUNDLE" > /dev/null 2>&1 || true
for pair in "$@"; do export "SIMCTL_CHILD_${pair%%=*}=${pair#*=}"; done
export SIMCTL_CHILD_MADAR_UI_STORE_ID="$TOKEN"
export SIMCTL_CHILD_MADAR_SMOKE_READY_TOKEN="$TOKEN"
SECONDS=0
pid=$(xcrun simctl launch "$SIM" "$BUNDLE" | awk '{print $NF}')
if [[ ! "$pid" =~ ^[1-9][0-9]*$ ]]; then
  echo "verify-smoke: FAILED — Simulator did not return an app PID" >&2
  exit 1
fi
while [[ ! -s "$MARKER" && $SECONDS -lt $READY_TIMEOUT ]] && kill -0 "$pid" 2>/dev/null; do
  sleep 1
done
ready_after=$SECONDS
screen=$(cat "$MARKER" 2>/dev/null || true)
# SMOKE_SETTLE (seconds, default 0): wait after the ready screen so a room's data and the launch backup settle before the screenshot.
sleep "${SMOKE_SETTLE:-0}"
SHOT="$OUT/smoke-$STAMP.png"
screenshot_result="Screenshot: $SHOT"
screenshot_ok=true
if ! xcrun simctl io "$SIM" screenshot "$SHOT" > /dev/null 2>&1 || [[ ! -s "$SHOT" ]]; then
  screenshot_ok=false
  screenshot_result="Screenshot capture failed"
fi
after=$(ls "$CRASHES" 2>/dev/null | grep -c "^Madar" || true)
if ! kill -0 "$pid" 2>/dev/null || [ "$after" -gt "$before" ]; then
  echo "verify-smoke: FAILED — app not running or a new crash report appeared (pid $pid). $screenshot_result" >&2
  ls -t "$CRASHES" 2>/dev/null | grep "^Madar" | head -1 >&2 || true
  exit 1
fi
if [[ -z "$screen" ]]; then
  echo "verify-smoke: FAILED — no ready screen after ${ready_after}s (pid $pid). $screenshot_result" >&2
  exit 1
fi
if [[ "$screenshot_ok" == false ]]; then
  echo "verify-smoke: FAILED — $screen appeared in ${ready_after}s. $screenshot_result" >&2
  exit 1
fi
echo "verify-smoke: PASSED — $screen appeared in ${ready_after}s (isolated store $SIMCTL_CHILD_MADAR_UI_STORE_ID). $screenshot_result"
