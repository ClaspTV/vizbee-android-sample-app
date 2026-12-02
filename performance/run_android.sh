#!/bin/bash
#
#  run_android.sh
#
#  Runs the Android measurements one after the other on one phone, with the settings used for the published results.
#  Each step calls one measure_*.sh script in this folder; see the header of each script for what it does.
#
#    startup      first 30 s from launch: app CPU, Play services CPU, memory (3 rounds)
#    idle         home screen, 3 minutes starting 45 s after launch: CPU, energy, memory (3 rounds)
#    casting      casting to CAST_TV, 3 minutes: CPU, energy, memory (3 rounds)
#    sessions     memory after each of 10 cast sessions in a row
#    jank         janky frames while scrolling the home list, and while casting (3 rounds of 5 scroll iterations)
#    jank-control positive control for jank: a no-SDK build that freezes the main thread for 100 ms every 0.5 s while
#                 scrolling (jank-positive-control.patch); expects about one 100 ms frame per logged freeze
#
#  The APK folder holds benchmark builds of the sample app (performance/* branches of this repository):
#    no-sdk.apk                           performance/no-sdk
#    google-cast.apk, google-cast-test.apk performance/google-cast-sdk
#    vizbee.apk, vizbee-test.apk          performance/vizbee-sdk
#    no-sdk-stall.apk                     no-sdk with jank-positive-control.patch (jank-control only)
#  Build each with: ./gradlew app:assembleBenchmark app:assembleDebugAndroidTest (JDK 17), then copy
#  app/build/outputs/apk/benchmark/app-benchmark.apk and app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk.
#
#  Usage: ./run_android.sh <apk dir> <output dir> [step ...]      (default: all steps except jank-control)
#  Settings: ANDROID_SERIAL (the phone), CAST_TV (TV name as the cast list shows it, e.g. "Google TV Streamer"),
#  ROUNDS (default 3), PLAY_PROTECT_TAP ("x y" of the Play Protect dialog's dismiss button; set to tap it away if
#  Play Protect asks about the installed test builds)
#
set -u
APKS=$1; OUT=$2; shift 2
STEPS=${*:-startup idle casting sessions jank}
ROUNDS=${ROUNDS:-3}
DIR=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$OUT"
cd "$DIR"

if [ -n "${PLAY_PROTECT_TAP:-}" ]; then
    ME=$$
    ( while kill -0 $ME 2> /dev/null; do
        focus=$(adb shell dumpsys window windows < /dev/null | tr -d '\r' | grep -m1 mFocusedApp)
        if [[ "$focus" == *PlayProtect* ]]; then sleep 1; adb shell input tap $PLAY_PROTECT_TAP < /dev/null; fi
        sleep 3
    done ) &
fi

GC_CAST="google-cast=$APKS/google-cast.apk,$APKS/google-cast-test.apk,tv.vizbee.demo.ChromecastMemoryBenchmarkHelper"
VZ_CAST="vizbee=$APKS/vizbee.apk,$APKS/vizbee-test.apk,tv.vizbee.demo.MemoryBenchmarkHelper"

for step in $STEPS; do
    echo "[$(date +%T)] $step"
    case $step in
        startup)
            FROM_LAUNCH=1 WINDOW=30 ./measure_startup.sh "$OUT/startup" "$ROUNDS" \
                no-sdk="$APKS/no-sdk.apk" google-cast="$APKS/google-cast.apk" vizbee="$APKS/vizbee.apk" ;;
        idle)
            SETTLE=45 WINDOW=180 ./measure_startup.sh "$OUT/idle" "$ROUNDS" \
                no-sdk="$APKS/no-sdk.apk" google-cast="$APKS/google-cast.apk" vizbee="$APKS/vizbee.apk" ;;
        casting)
            CLOSE_CARD=1 SETTLE=5 WINDOW=180 ./measure_casting.sh "$OUT/casting" "$ROUNDS" "$GC_CAST" "$VZ_CAST" ;;
        sessions)
            mkdir -p "$OUT/sessions"
            for build in "google-cast:google-cast:tv.vizbee.demo.ChromecastCastSessionsBenchmarkHelper" \
                         "vizbee:vizbee:tv.vizbee.demo.CastSessionsBenchmarkHelper"; do
                IFS=: read -r label apk class <<< "$build"
                adb uninstall tv.vizbee.demo > /dev/null 2>&1; adb uninstall tv.vizbee.demo.test > /dev/null 2>&1
                adb install "$APKS/$apk.apk" > /dev/null && adb install "$APKS/$apk-test.apk" > /dev/null
                ./measure_sessions.sh "$label" "$class" "$CAST_TV" 10 "$OUT/sessions"
            done ;;
        jank)
            ITERATIONS=5 ./measure_jank.sh "$OUT/jank" "$ROUNDS" \
                no-sdk=scroll,"$APKS/no-sdk.apk" google-cast=scroll,"$APKS/google-cast.apk" vizbee=scroll,"$APKS/vizbee.apk" \
                google-cast-casting=cast-scroll,"${GC_CAST#google-cast=}" vizbee-casting=cast-scroll,"${VZ_CAST#vizbee=}" ;;
        jank-control)
            adb logcat -c
            ITERATIONS=5 ./measure_jank.sh "$OUT/jank-control" 1 no-sdk-stall=scroll,"$APKS/no-sdk-stall.apk"
            echo "freezes logged: $(adb logcat -d -s PerfStall:I | grep -c 'stall 100 ms')"
            echo "frames of 100 ms or more: $(grep -m1 HISTOGRAM "$OUT/jank-control/no-sdk-stall-1-gfxinfo.txt" | tr ' ' '\n' \
                | awk -F= '$1 ~ /ms$/ { v = $1; sub("ms", "", v); if (v + 0 >= 100) n += $2 } END { print n + 0 }')" ;;
        *) echo "unknown step: $step"; exit 1 ;;
    esac
done
echo "[$(date +%T)] done"
