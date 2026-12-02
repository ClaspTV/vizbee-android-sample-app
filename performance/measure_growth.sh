#!/bin/bash
#
#  measure_growth.sh
#
#  Memory growth and leak check for the Android sample app (installed benchmark build) outside casting:
#    idle       app on its home screen for <minutes>; memory and object counts read once a minute
#    discovery  <cycles> times: app sent to the background and back (which restarts the active scan),
#               memory and object counts read 40 s after each return
#  Each reading is dumpsys meminfo: TOTAL PSS and the Views, ViewRootImpl, AppContexts and Activities counts.
#  A leak shows up as object counts that keep growing. Appends to growth.csv in the output directory:
#  label, scenario, step, PSS MB, Views, ViewRootImpl, AppContexts, Activities.
#
#  Usage: ./measure_growth.sh <label> <output dir> <idle minutes> <discovery cycles>
#  Settings: ANDROID_SERIAL (the phone)
#
set -uo pipefail

LABEL=$1
OUT=$2
MINUTES=$3
CYCLES=$4
PKG=tv.vizbee.demo
mkdir -p "$OUT"

read_counts() {
    adb shell dumpsys meminfo "$PKG" < /dev/null | tr -d '\r' | awk '
        $1=="TOTAL" && !t {t=$2}
        /^ *Views:/ {v=$2; r=$4}
        /AppContexts:/ {c=$2; a=$4}
        END {printf "%.1f,%s,%s,%s,%s", t/1024, v, r, c, a}'
}

adb shell am force-stop "$PKG" < /dev/null
adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 < /dev/null > /dev/null
sleep 60
for minute in $(seq 1 "$MINUTES"); do
    echo "$LABEL,idle,$minute,$(read_counts)" | tee -a "$OUT/growth.csv"
    sleep 60
done

for cycle in $(seq 1 "$CYCLES"); do
    adb shell input keyevent KEYCODE_HOME < /dev/null
    sleep 5
    adb shell monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 < /dev/null > /dev/null
    sleep 40
    echo "$LABEL,discovery,$cycle,$(read_counts)" | tee -a "$OUT/growth.csv"
done
