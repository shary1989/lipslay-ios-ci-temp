#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Lipslay Customer iOS — Local Mac Testing, 24-Screen Screenshot & XCUITest Tool
# Usage:
#   ./ios-customer/scripts/mac_test_system.sh            # Interactive menu
#   ./ios-customer/scripts/mac_test_system.sh --quick    # Build & launch on Simulator
#   ./ios-customer/scripts/mac_test_system.sh --tour     # Capture 24 Light/Dark PNGs
#   ./ios-customer/scripts/mac_test_system.sh --full     # 24 PNGs + full XCUITests + HTML gallery
#   ./ios-customer/scripts/mac_test_system.sh --device   # Build & install on plugged-in iPhone
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
SCHEME="LipslayCustomer"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT_DIR="${HOME}/Desktop/LipslayCustomer-Mac-Test-${STAMP}"

ensure_tools() {
  echo "==> Checking Xcode & XcodeGen..."
  if ! command -v xcodebuild >/dev/null 2>&1; then
    echo "ERROR: Xcode command line tools not found. Install Xcode from the Mac App Store first."
    exit 1
  fi
  xcodebuild -version
  if ! command -v xcodegen >/dev/null 2>&1; then
    echo "XcodeGen not found. Installing via Homebrew..."
    if command -v brew >/dev/null 2>&1; then
      brew install xcodegen
    else
      echo "ERROR: Homebrew not installed. Install xcodegen manually: https://github.com/yonaskolb/XcodeGen"
      exit 1
    fi
  fi
}

pick_simulator() {
  SIM_INFO=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
d = json.load(sys.stdin).get("devices", {})
preferred, fallback = [], []
for runtime, devs in sorted(d.items(), reverse=True):
    if "iOS" not in runtime:
        continue
    for x in devs:
        name = x.get("name", "")
        if not x.get("isAvailable") or "iPhone" not in name:
            continue
        if "Pro" in name and "Max" not in name and "SE" not in name:
            preferred.append((x["udid"], name, runtime))
        else:
            fallback.append((x["udid"], name, runtime))
chosen = (preferred or fallback)[0]
print(f"{chosen[0]}|{chosen[1]}|{chosen[2]}")
')
  SIM_UDID="$(echo "$SIM_INFO" | cut -d'|' -f1)"
  SIM_NAME="$(echo "$SIM_INFO" | cut -d'|' -f2)"
  echo "==> Selected Simulator: ${SIM_NAME} (${SIM_UDID})"
}

build_simulator_app() {
  cd "$APP_DIR"
  echo "==> Generating Xcode project via XcodeGen..."
  xcodegen generate
  mkdir -p build/sim
  echo "==> Booting ${SIM_NAME}..."
  xcrun simctl boot "$SIM_UDID" 2>/dev/null || true
  xcrun simctl bootstatus "$SIM_UDID" -b
  echo "==> Compiling ${SCHEME} (Debug, Simulator)..."
  xcodebuild build \
    -quiet \
    -project "${SCHEME}.xcodeproj" \
    -scheme "${SCHEME}" \
    -configuration Debug \
    -destination "id=${SIM_UDID}" \
    -derivedDataPath build/sim \
    CODE_SIGNING_ALLOWED=NO

  SIM_APP="build/sim/Build/Products/Debug-iphonesimulator/${SCHEME}.app"
  SIM_BUNDLE="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$SIM_APP/Info.plist")"
  xcrun simctl install "$SIM_UDID" "$SIM_APP"
  for perm in contacts photos photos-add location location-always microphone camera; do
    xcrun simctl privacy "$SIM_UDID" grant "$perm" "$SIM_BUNDLE" 2>/dev/null || true
  done
  xcrun simctl status_bar "$SIM_UDID" override \
    --time "9:41" --batteryState charged --batteryLevel 100 \
    --cellularMode active --cellularBars 4 --wifiBars 3 2>/dev/null || true
}

run_screenshot_tour() {
  mkdir -p "$OUT_DIR"
  SCREENS=(
    "01_customer_chats_light|chats|light|4"
    "02_customer_chats_dark|chats|dark|3"
    "03_customer_lipslay_ai|ai|light|3"
    "04_customer_reels_feed|reels|dark|5"
    "05_customer_live_pk_stage|live_stage|dark|3"
    "06_customer_calls_and_me_hub|calls_me|light|4"
    "07_customer_home_discovery|home|light|5"
    "08_customer_agencies_directory|agencies|light|5"
    "09_customer_shop_and_b2b|shop|light|5"
    "10_customer_hamsafar_matrimony|hamsafar|light|5"
    "11_customer_jobs_hub|jobs|light|4"
    "12_customer_wallet_and_watch_earn|wallet|light|4"
    "13_customer_rewards_power_pass|rewards|light|4"
    "14_customer_complaints_center|complaints|light|3"
    "15_customer_chat_vault_pin|vault_pin|dark|3"
    "16_customer_poll_composer|poll_create|light|3"
    "17_customer_webrtc_video_call|webrtc_call|dark|3"
    "18_customer_call_history_sheet|call_history|light|3"
    "19_customer_call_link_creator|call_link|light|3"
    "20_customer_contacts_circle|contacts_circle|light|3"
    "21_customer_add_contact_paste|add_contact|light|3"
    "22_customer_my_qr_code|my_qr|dark|3"
    "23_customer_e2ee_safety_number|e2ee_safety|light|3"
    "24_customer_reels_analytics|reels_analytics|light|3"
  )

  PASS_COUNT=0
  FAIL_COUNT=0
  ROWS_HTML=""
  for entry in "${SCREENS[@]}"; do
    FILE_STEM="$(echo "$entry" | cut -d'|' -f1)"
    SCREEN_KEY="$(echo "$entry" | cut -d'|' -f2)"
    APPEARANCE="$(echo "$entry" | cut -d'|' -f3)"
    WAIT_SEC="$(echo "$entry" | cut -d'|' -f4)"

    xcrun simctl terminate "$SIM_UDID" "$SIM_BUNDLE" 2>/dev/null || true
    sleep 0.6
    xcrun simctl ui "$SIM_UDID" appearance "$APPEARANCE" || true
    LAUNCH_OUT="$(xcrun simctl launch "$SIM_UDID" "$SIM_BUNDLE" -uiTourScreen "$SCREEN_KEY")"
    APP_PID="$(echo "$LAUNCH_OUT" | awk -F': ' '{print $2}' | tr -d '[:space:]')"
    sleep "$WAIT_SEC"

    OUT_PNG="${OUT_DIR}/${FILE_STEM}.png"
    xcrun simctl io "$SIM_UDID" screenshot --display=internal "$OUT_PNG" 2>/dev/null || \
      xcrun simctl io "$SIM_UDID" screenshot "$OUT_PNG"
    sips -Z 1280 "$OUT_PNG" >/dev/null 2>&1 || true

    if kill -0 "$APP_PID" 2>/dev/null; then
      STATUS="PASS"
      BADGE_COLOR="#10B981"
      PASS_COUNT=$((PASS_COUNT + 1))
    else
      STATUS="CRASHED"
      BADGE_COLOR="#EF4444"
      FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
    echo "[${STATUS}] ${FILE_STEM} (${SCREEN_KEY}, ${APPEARANCE})"
    ROWS_HTML="${ROWS_HTML}<div class='card'><img src='${FILE_STEM}.png'/><div class='meta'><strong>${FILE_STEM}</strong><span style='background:${BADGE_COLOR}'>${STATUS}</span></div></div>"
  done

  cat > "${OUT_DIR}/report.html" <<HTML
<!doctype html>
<html>
<head>
<meta charset="utf-8"/>
<title>LipslayCustomer Mac Test Report (${STAMP})</title>
<style>
  body { font-family: -apple-system, sans-serif; background: #0f172a; color: #f8fafc; margin: 24px; }
  .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(220px, 1fr)); gap: 16px; }
  .card { background: #1e293b; border-radius: 14px; overflow: hidden; border: 1px solid #334155; }
  .card img { width: 100%; display: block; }
  .meta { padding: 10px; font-size: 12px; display: flex; justify-content: space-between; align-items: center; gap: 6px; }
  .meta span { color: #fff; font-weight: 700; padding: 2px 8px; border-radius: 999px; font-size: 10px; }
</style>
</head>
<body>
  <h1>Lipslay Customer iOS — ${SIM_NAME} (${PASS_COUNT} PASS / ${FAIL_COUNT} FAIL)</h1>
  <div class="grid">${ROWS_HTML}</div>
</body>
</html>
HTML
  echo "==> Saved 24 screenshots + HTML report to: ${OUT_DIR}/report.html"
  open "${OUT_DIR}/report.html" 2>/dev/null || open "$OUT_DIR" 2>/dev/null || true
}

run_xcuitests() {
  mkdir -p "${OUT_DIR}/click_audit"
  cd "$APP_DIR"
  echo "==> Running full LipslayCustomerUITests interactive click audit..."
  xcodebuild test \
    -project "${SCHEME}.xcodeproj" \
    -scheme "${SCHEME}" \
    -configuration Debug \
    -destination "id=${SIM_UDID}" \
    -derivedDataPath build/sim \
    -only-testing:LipslayCustomerUITests/CustomerExplorerUITests \
    CODE_SIGNING_ALLOWED=NO 2>&1 | tee "${OUT_DIR}/uitest.log"
  echo "==> Saved XCUITest log to: ${OUT_DIR}/uitest.log"
}

run_physical_device() {
  cd "$APP_DIR"
  xcodegen generate
  echo "==> Connected iOS Devices:"
  xcrun devicectl list devices 2>/dev/null || xcrun xctrace list devices
  echo "Opening LipslayCustomer.xcodeproj in Xcode — pick your iPhone at top & press Cmd+R (Run)."
  open "${SCHEME}.xcodeproj"
}

MODE="${1:-}"
if [ -z "$MODE" ]; then
  echo "=========================================="
  echo " Lipslay Customer iOS — Mac Test System"
  echo "=========================================="
  echo "1) Quick Run (Build + Launch on Simulator)"
  echo "2) 24-Screen Screenshot Tour + HTML Gallery"
  echo "3) Full Suite (24 Screenshots + XCUITests)"
  echo "4) Open for Physical iPhone Install (Xcode)"
  read -r -p "Choose [1-4]: " CHOICE
  case "$CHOICE" in
    1) MODE="--quick" ;;
    2) MODE="--tour" ;;
    3) MODE="--full" ;;
    4) MODE="--device" ;;
    *) echo "Invalid option."; exit 1 ;;
  esac
fi

ensure_tools
case "$MODE" in
  --quick)
    pick_simulator
    build_simulator_app
    open -a Simulator
    xcrun simctl launch "$SIM_UDID" "$SIM_BUNDLE"
    echo "==> Launched ${SCHEME} on ${SIM_NAME}!"
    ;;
  --tour)
    pick_simulator
    build_simulator_app
    run_screenshot_tour
    ;;
  --full)
    pick_simulator
    build_simulator_app
    run_screenshot_tour
    run_xcuitests
    ;;
  --device)
    run_physical_device
    ;;
  *)
    echo "Unknown flag: $MODE (use --quick | --tour | --full | --device)"
    exit 1
    ;;
esac
