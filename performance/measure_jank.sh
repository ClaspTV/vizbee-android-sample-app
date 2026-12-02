#!/bin/bash
#
#  measure_jank.sh
#
#  Dropped frames (jank) while scrolling the Android sample app's home list, over ADB, on Android 6 or later.
#  For each round and build (the build order rotates each round):
#    1. Reinstalls the build, and its test APK for the casting scenario.
#    2. scroll: launches the app and waits SETTLE seconds on the home list.
#       cast-scroll: the instrumentation test ("connected" scenario) launches the app, casts the first video to CAST_TV
#       and reports ready once it plays; Back closes the player card and returns to the home list; waits SETTLE seconds.
#    3. Resets the app's frame statistics (dumpsys gfxinfo reset), then scrolls the home list ITERATIONS times:
#       3 flings down and 3 back up (adb input swipe), PAUSE seconds apart.
#    4. Reads the app's frame statistics (dumpsys gfxinfo): frames rendered, janky frames (frames that missed their
#       deadline), frame time percentiles, and the cause Android counts for each janky frame.
#    5. cast-scroll: checks the cast session is still running, then lets the test stop casting and disconnect.
#  Appends to jank.csv; the full gfxinfo output of each run goes to <output dir>/<label>-<round>-gfxinfo.txt.
#
#  Usage: ./measure_jank.sh <output dir> <rounds> <label>=scroll,<app.apk> | <label>=cast-scroll,<app.apk>,<test.apk>,<test class> ...
#  Settings: ITERATIONS (default 10), PAUSE (default 1.5 s), SETTLE (default 15 s), CAST_TV (cast-scroll only),
#  LAUNCH_WAIT (default 30 s: time from launch until the test opens the device list), ANDROID_SERIAL (the phone),
#  SWIPE (default "720 2100 720 600 100": x1 y1 x2 y2 duration in ms for a fling down the list; set for the phone's screen)
#
set -uo pipefail

OUT=$1
ROUNDS=$2
shift 2
ITERATIONS=${ITERATIONS:-10}
PAUSE=${PAUSE:-1.5}
SETTLE=${SETTLE:-15}
LAUNCH_WAIT=${LAUNCH_WAIT:-30}
SWIPE=${SWIPE:-720 2100 720 600 100}
PKG=tv.vizbee.demo
LIST_RES=$PKG:id/VideoList
mkdir -p "$OUT"
[ -f "$OUT/jank.csv" ] || echo "label,scenario,round,start,scroll s,frames,janky frames,janky %,p50 ms,p90 ms,p95 ms,p99 ms,missed vsync,high input latency,slow UI thread,slow bitmap uploads,slow draw commands,cast still running" > "$OUT/jank.csv"

phone() {
    adb shell "$@" < /dev/null | tr -d '\r'
}

focus() {
    phone "dumpsys window windows | grep -m 1 mCurrentFocus"
}

list_on_screen() {
    phone "rm -f /sdcard/jank-ui.xml; uiautomator dump /sdcard/jank-ui.xml > /dev/null 2>&1; cat /sdcard/jank-ui.xml" | grep -q "resource-id=\"$LIST_RES\""
}

# Closes the player card and goes back to the home list, without pressing Back on the home list itself.
back_to_list() {
    for _ in 1 2 3 4; do
        list_on_screen && [[ "$(focus)" == *"$PKG/"*MainActivity* ]] && return 0
        phone input keyevent KEYCODE_BACK
        sleep 3
    done
    list_on_screen
}

scroll() {
    read -r x1 y1 x2 y2 ms <<< "$SWIPE"
    for _ in $(seq 1 "$ITERATIONS"); do
        for _ in 1 2 3; do phone input swipe "$x1" "$y1" "$x2" "$y2" "$ms"; sleep "$PAUSE"; done
        for _ in 1 2 3; do phone input swipe "$x2" "$y2" "$x1" "$y1" "$ms"; sleep "$PAUSE"; done
    done
}

# Prints the frame statistics from a saved dumpsys gfxinfo as CSV fields.
gfx_fields() {
    awk '
        /Total frames rendered:/ { f = $4 }
        /Janky frames:/ { j = $3; p = $4; gsub(/[()%]/, "", p) }
        /^50th percentile:/ { p50 = $3 } /^90th percentile:/ { p90 = $3 } /^95th percentile:/ { p95 = $3 } /^99th percentile:/ { p99 = $3 }
        /Number Missed Vsync:/ { mv = $4 } /Number High input latency:/ { hi = $5 } /Number Slow UI thread:/ { su = $5 }
        /Number Slow bitmap uploads:/ { sb = $5 } /Number Slow issue draw commands:/ { sd = $6 }
        END { gsub(/ms/, "", p50); gsub(/ms/, "", p90); gsub(/ms/, "", p95); gsub(/ms/, "", p99)
              printf "%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s", f, j, p, p50, p90, p95, p99, mv, hi, su, sb, sd }
    ' "$1"
}

measure() {
    local label=$1 round=$2 spec=$3 scenario apk test_apk test_class test="" log="$OUT/$1-$2-instrument.log" start t0 casting=n/a
    IFS=, read -r scenario apk test_apk test_class <<< "$spec"
    adb uninstall "$PKG" > /dev/null 2>&1
    adb uninstall "$PKG.test" > /dev/null 2>&1
    adb install "$apk" > /dev/null || { echo "$label,$scenario,$round,FAILED: install"; return 1; }
    if [ "$scenario" = cast-scroll ]; then
        adb install "$test_apk" > /dev/null || { echo "$label,$scenario,$round,FAILED: test install"; return 1; }
    fi
    phone input keyevent KEYCODE_WAKEUP
    phone am force-stop "$PKG"

    if [ "$scenario" = cast-scroll ]; then
        local hold=$(( SETTLE + 60 + ITERATIONS * 6 * 3 + 60 ))
        adb shell "am instrument -w -r -e scenario connected -e settleTime $((LAUNCH_WAIT * 1000)) -e actionWait 30000 -e measureDuration $((hold * 1000)) -e deviceName \"$CAST_TV\" -e class $test_class#putInState $PKG.test/androidx.test.runner.AndroidJUnitRunner" < /dev/null > "$log" 2>&1 &
        test=$!
        while kill -0 "$test" 2> /dev/null && ! grep -q "status=ready" "$log"; do sleep 1; done
        grep -q "status=ready" "$log" || { echo "$label,$scenario,$round,FAILED: cast did not start ($(grep -m 1 -E 'Error|Exception|FAIL' "$log"))"; wait "$test"; return 1; }
        sleep 15
    else
        phone monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 > /dev/null
        sleep 5
        back_to_list || { echo "$label,$scenario,$round,FAILED: home list not showing"; return 1; }
    fi
    sleep "$SETTLE"
    [ -n "$test" ] || list_on_screen || { echo "$label,$scenario,$round,FAILED: home list not showing before scrolling"; return 1; }

    start=$(date +%T)
    phone dumpsys gfxinfo "$PKG" reset > /dev/null
    t0=$SECONDS
    scroll
    local secs=$((SECONDS - t0))
    phone dumpsys gfxinfo "$PKG" > "$OUT/$label-$round-gfxinfo.txt"
    [[ "$(focus)" == *"$PKG/"* ]] || { echo "$label,$scenario,$round,FAILED: app not in front after scrolling"; [ -n "$test" ] && wait "$test"; return 1; }

    if [ -n "$test" ]; then
        if kill -0 "$test" 2> /dev/null && ! grep -qiE "disconnect|session ended|FAIL" "$log"; then casting=yes; else casting=NO; fi
        wait "$test"
    fi
    echo "$label,$scenario,$round,$start,$secs,$(gfx_fields "$OUT/$label-$round-gfxinfo.txt"),$casting" | tee -a "$OUT/jank.csv"
}

builds=("$@")
n=${#builds[@]}
for round in $(seq 1 "$ROUNDS"); do
    for k in $(seq 0 $((n - 1))); do
        build=${builds[$(( (k + round - 1) % n ))]}
        measure "${build%%=*}" "$round" "${build#*=}"
    done
    echo "ROUND $round DONE $(date +%T)"
done
echo "ALL ROUNDS DONE $(date +%T)"
