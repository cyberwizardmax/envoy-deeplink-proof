#!/usr/bin/env bash
# Runs INSIDE the emulator job (invoked by emulator-runner's `script:` step).
# Each test launches a deep link and captures logcat + a screenshot.
# ADB is available and $ANDROID_HOME/bin is on PATH.

set +e
WORK="$(cd "$(dirname "$0")" && pwd)"
cd "$WORK"
APK="${APK:-$WORK/envoy.apk}"
mkdir -p probe-results
adb wait-for-device
BOOT=0
until [ "$(adb shell getprop sys.boot_completed | tr -d '\r')" = "1" ]; do
  sleep 3; BOOT=$((BOOT+1)); [ $BOOT -gt 60 ] && break
done
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0

echo "=== install Envoy APK ===" | tee probe-results/install.log
adb install -r -t "$APK" >> probe-results/install.log 2>&1
adb shell pm list packages | grep foundationdevices >> probe-results/install.log
adb shell dumpsys package com.foundationdevices.envoy | grep -E 'versionName|versionCode' >> probe-results/install.log

# helper: clear log, launch, capture
probe () {
  local name="$1" ; local uri="$2"
  echo "############################################################"
  echo "### $name"
  echo "### URI: $uri"
  adb logcat -c
  adb shell am start -a android.intent.action.VIEW -d "$uri" >> probe-results/"$name".log 2>&1
  sleep 7
  adb logcat -d > probe-results/"$name".logcat 2>&1
  adb exec-out screencap -p > probe-results/"$name".png 2>/dev/null
  echo "--- launch result ---"; grep -E 'Starting|Error|Exception' probe-results/"$name".log | head -5
  echo "--- param consumption (setupBle / route / validation) ---"
  grep -iE 'setupBle|requestedDeviceId|colorWay|deviceName|prime_repair|Invalid Prime Serial|onboard|bleId' probe-results/"$name".logcat | head -20
  echo "--- current focused activity ---"
  adb shell dumpsys activity activities 2>/dev/null | grep -iE 'mResumedActivity|ResumedActivity' | head -3
}

echo "=== BASELINE 1: valid MAC via envoy:// scheme ==="
probe "01_valid_mac" "envoy://pair?p=AA:BB:CC:DD:EE:FF"

echo "=== TEST: parameter injection via %26 in the p value ==="
probe "02_inject_o1_n" "envoy://pair?p=AA:BB:CC:DD:EE:FF%26o=1%26n=ATTACKER-DEVICE"

echo "=== TEST: colorWay injection (c) ==="
probe "03_inject_c" "envoy://pair?p=AA:BB:CC:DD:EE:FF%26c=99"

echo "=== TEST: onboarding-completed flag only (o=1) ==="
probe "04_inject_o1" "envoy://pair?p=AA:BB:CC:DD:EE:FF%26o=1"

echo "=== TEST: invalid p (control for validation) ==="
probe "05_invalid_p" "envoy://pair?p=NOT-A-MAC"

echo "=== TEST: same payload through the qr.foundation.xyz http app-link ==="
probe "06_https_applink" "https://qr.foundation.xyz/?p=AA:BB:CC:DD:EE:FF%26o=1%26n=R2-D2"

echo "############################################################"
echo "=== summary of param-consumption evidence ==="
for f in probe-results/*.logcat; do
  printf '%-46s ' "$f"
  if grep -qiE 'deviceName=(ATTACKER|R2-D2)|colorWay=99|prime_repair' "$f"; then echo ' <<<< CONSUMED';
  elif grep -qiE 'Invalid Prime Serial' "$f"; then echo ' rejected-app-side';
  elif grep -qiE 'setupBle' "$f"; then echo ' reached setupBle';
  else echo ' no signal'; fi
done