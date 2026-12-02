#!/bin/bash
#
#  measure_energy.sh
#
#  Estimated energy of the Android sample app (benchmark build) per scenario, from Android's battery statistics
#  (dumpsys batterystats). For each build and scenario: resets the statistics, marks the phone as unplugged so
#  they are collected over USB, puts the app in the scenario, waits WINDOW seconds, and reads the app's estimated
#  power use (mAh, with its CPU, Wi-Fi and wakelock parts) from the "Estimated power use" section. Android computes
#  it from the app's activity and the phone's power profile; it is an estimate, comparable between builds on the
#  same phone. Scenarios:
#    idle       app on its home screen
#    discovery  cast device list open (instrumentation test), builds with a test class only
#    casting    first video cast to CAST_TV (instrumentation test), builds with a test class only
#  Appends to energy.csv: label, scenario, mAh, mAh per hour, breakdown.
#
#  Usage: ./measure_energy.sh <output dir> <label>=<app.apk>,<test.apk>[,<test class>] ...
#  Settings: WINDOW (default 300 s), CAST_TV, SCENARIOS (default "idle discovery casting"), ANDROID_SERIAL (the phone),
#  ALSO_PKG (a second package, for example com.google.android.gms, whose power in the same window goes to also.csv)
#
set -uo pipefail

OUT=$1
shift
WINDOW=${WINDOW:-300}
CAST_TV=${CAST_TV:-}
ALSO_PKG=${ALSO_PKG:-}
SCENARIOS=${SCENARIOS:-idle discovery casting}
PKG=tv.vizbee.demo
mkdir -p "$OUT"

phone() {
    adb shell "$@" < /dev/null | tr -d '\r'
}

# Prints the app's line from "Estimated power use (mAh)", e.g. "Uid u0a123: 1.23 ( cpu=1.0 wifi=0.2 )"
app_power() {
    local uid=$1
    phone dumpsys batterystats | awk -v u="Uid $uid:" '/Estimated power use/ {f=1} f && index($0, u) {print; exit}'
}

measure() {
    local label=$1 scenario=$2 uid line mah
    uid=$(phone dumpsys package "$PKG" | grep -m 1 -o 'userId=[0-9]*' | cut -d= -f2)
    uid="u0a$((uid - 10000))"
    phone dumpsys batterystats --reset > /dev/null
    phone dumpsys battery unplug
    sleep "$WINDOW"
    line=$(app_power "$uid")
    if [ -n "$ALSO_PKG" ]; then
        local also also_line
        also=$(phone dumpsys package "$ALSO_PKG" | grep -m 1 -o 'userId=[0-9]*' | cut -d= -f2)
        also_line=$(app_power "u0a$((also - 10000))")
        echo "$label,$scenario,$ALSO_PKG,$(echo "$also_line" | awk '{print $3}'),\"$(echo "$also_line" | sed 's/^[^(]*//')\"" >> "$OUT/also.csv"
    fi
    phone dumpsys battery reset
    mah=$(echo "$line" | awk '{print $3}')
    [ -n "$mah" ] || { echo "$label,$scenario,FAILED: no power line for $uid"; return 1; }
    echo "$label,$scenario,$mah,$(echo "$mah $WINDOW" | awk '{printf "%.2f", $1 * 3600 / $2}'),\"$(echo "$line" | sed 's/^[^(]*//')\"" | tee -a "$OUT/energy.csv"
}

with_test() {
    local label=$1 scenario=$2 test_class=$3 log test
    shift 3
    local test_scenario=$scenario
    # The test casts and plays in its "connected" scenario
    [ "$scenario" = casting ] && test_scenario=connected
    phone am force-stop "$PKG"
    log="$OUT/$label-$scenario.log"
    adb shell "am instrument -w -r -e scenario $test_scenario -e settleTime 30000 -e measureDuration $(( (WINDOW + 30) * 1000 )) $* -e class $test_class#putInState $PKG.test/androidx.test.runner.AndroidJUnitRunner" < /dev/null > "$log" 2>&1 &
    test=$!
    while kill -0 "$test" 2> /dev/null && ! grep -q "status=ready" "$log"; do
        sleep 1
    done
    grep -q "status=ready" "$log" && measure "$label" "$scenario" || echo "$label,$scenario,FAILED: see $log"
    wait "$test"
}

for build in "$@"; do
    label=${build%%=*}
    IFS=, read -r apk test_apk test_class <<< "${build#*=}"
    adb uninstall "$PKG" > /dev/null 2>&1
    adb uninstall "$PKG.test" > /dev/null 2>&1
    adb install "$apk" > /dev/null && adb install "$test_apk" > /dev/null || { echo "$label,FAILED: install"; continue; }
    phone monkey -p "$PKG" -c android.intent.category.LAUNCHER 1 > /dev/null
    sleep 60
    [[ " $SCENARIOS " == *" idle "* ]] && measure "$label" idle
    [ -n "$test_class" ] || continue
    [[ " $SCENARIOS " == *" discovery "* ]] && with_test "$label" discovery "$test_class" -e actionWait 1000
    [[ " $SCENARIOS " == *" casting "* ]] && [ -n "$CAST_TV" ] && with_test "$label" connected "$test_class" -e actionWait 30000 -e deviceName "\"$CAST_TV\""
done
