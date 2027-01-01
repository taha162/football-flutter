#!/bin/bash
# Temporary: the tour on the emulator that is running.
OUT="$RUNNER_TEMP/look"; mkdir -p "$OUT"
python3 tool/look/server.py "$OUT" > "$OUT/said.txt" 2>&1 &
adb install -r -g look.apk
adb shell settings put secure show_ime_with_hard_keyboard 1
adb reverse tcp:8123 tcp:8123
adb shell getprop ro.build.version.release; adb shell wm size; adb shell wm density
[ "$LOOK_NAV" = buttons ] && adb shell cmd overlay enable-exclusive --category com.android.internal.systemui.navbar.threebutton
[ "$LOOK_NAV" = gestures ] && adb shell cmd overlay enable-exclusive --category com.android.internal.systemui.navbar.gestural
sleep 12
adb shell dumpsys window | grep -oE 'navigation_bar_height[^ ]*|mNavigationBarHeight.*' | head -n 3
adb logcat -c
timeout 90 adb shell am start -W -n com.almalab.app/.MainActivity
for i in $(seq 420); do [ -f "$OUT/done" ] && break; sleep 1; done
[ -f "$OUT/done" ] || { echo "it did not finish"; adb exec-out screencap -p > "$OUT/stuck.png"; }
adb shell dumpsys display | grep -oE "mActiveModeId=[0-9]+|fps=[0-9.]+|refreshRate=?[ 0-9.]+" | sort | uniq -c | head -n 8
adb shell dumpsys window windows | grep -oE "preferredRefreshRate=[0-9.]+" | sort | uniq -c
adb shell dumpsys meminfo com.almalab.app | grep -E "TOTAL|Graphics|Native Heap" | head -n 5
cat "$OUT/said.txt"
adb logcat -d -v brief | grep -iE "impeller|flutter |AndroidRuntime|FATAL|vulkan|gles" | grep -v "D/EGL" | head -n 90
exit 0
