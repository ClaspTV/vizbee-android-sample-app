#!/bin/bash
#
#  measure_casting.sh
#
#  Casting cost of the Android sample app (benchmark builds) over ADB, on any Android version. For each round and
#  build (the build order rotates each round):
#    1. Reinstalls the build and its test APK, and checks the installed APK matches the file.
#    2. The instrumentation test ("connected" scenario) launches the app, casts the first video to CAST_TV and reports
#       ready once it plays; the script then waits SETTLE seconds.
#    3. Checks the phone can still reach ROUTER and the app is in front.
#    4. Over WINDOW seconds, in the same window: the app's CPU (per minute and per thread) and Google Play services' CPU
#       from /proc, and Android's estimated power use (dumpsys batterystats) for the app, Play services and mdnsd.
#    5. Checks the app is the same process and still in front, then reads memory (dumpsys meminfo, median of 3).
#  The test stops casting and disconnects after the window.
#  Appends to casting.csv; per-run files go to <output dir>/<label>-<round>/.
#
#  Usage: ./measure_casting.sh <output dir> <rounds> <label>=<app.apk>,<test.apk>,<test class> ...
#  Settings: CAST_TV (TV name as the cast list shows it), SETTLE (default 30 s), WINDOW (default 180 s),
#  ROUTER (default 192.168.1.1), ANDROID_SERIAL (the phone), CLOSE_CARD=1 (press Back once if the Vizbee player card is in front),
#  LAUNCH_WAIT (default 30 s: time from launch until the test opens the device list)
#
set -uo pipefail

OUT=$1
ROUNDS=$2
shift 2
SETTLE=${SETTLE:-30}
CAST_TV=${CAST_TV:?set CAST_TV}
CLOSE_CARD=${CLOSE_CARD:-0}
LAUNCH_WAIT=${LAUNCH_WAIT:-30}
WINDOW=${WINDOW:-180}
ROUTER=${ROUTER:-192.168.1.1}
PKG=tv.vizbee.demo
GMS=com.google.android.gms
mkdir -p "$OUT"
[ -f "$OUT/casting.csv" ] || echo "label,round,start,system busy %,cpu %,cpu % per minute,play services cpu %,app mAh,app % battery per hour,play services mAh,pss MB,app power breakdown,mdnsd mAh" > "$OUT/casting.csv"

phone() {
    adb shell "$@" < /dev/null | tr -d '\r'
}

in_front() {
    [[ "$(phone "dumpsys activity activities | grep -m 1 mResumedActivity")" == *"$PKG/"* ]]
}

# Prints: pid, uptime, process CPU ticks, then "thread <tid> <utime> <stime> <name>" per live thread.
# Fields are read after the ")" that ends the name, because names can contain spaces. A tick is 1/100 s.
app_snapshot() {
    phone "p=\$(pidof $PKG); [ -n \"\$p\" ] || exit 1; echo \"pid \$p\"; echo \"uptime \$(cut -d' ' -f1 /proc/uptime)\"; echo \"process \$(sed 's/^.*) //' /proc/\$p/stat | cut -d' ' -f12,13)\"; echo \"start \$(sed 's/^.*) //' /proc/\$p/stat | cut -d' ' -f20)\"; for t in /proc/\$p/task/*; do s=\$(sed 's/^.*) //' \$t/stat 2>/dev/null | cut -d' ' -f12,13) && [ -n \"\$s\" ] && echo \"thread \${t##*/} \$s \$(cat \$t/comm 2>/dev/null)\"; done"
}

# Prints the total CPU ticks of all running Play services processes
gms_ticks() {
    phone "t=0; for p in \$(pidof $GMS $GMS.persistent $GMS.unstable $GMS:car 2>/dev/null); do t=\$((t + \$(sed 's/^.*) //' /proc/\$p/stat | cut -d' ' -f12) + \$(sed 's/^.*) //' /proc/\$p/stat | cut -d' ' -f13))); done; echo \$t"
}

system_busy_percent() {
    local a b
    a=$(phone "head -1 /proc/stat")
    sleep 10
    b=$(phone "head -1 /proc/stat")
    echo "$a $b" | awk '{n = NF / 2; for (i = 2; i <= n; i++) { d = $(i + n) - $i; t += d; if (i == 5 || i == 6) idle += d } printf "%.0f", 100 * (t - idle) / t}'
}

# Prints the "Uid <uid>:" line of "Estimated power use (mAh)" from a saved batterystats dump
power_line() {
    awk -v u="Uid $2:" '/Estimated power use/ {f=1} f && index($0, u) {print; exit}' "$1"
}

# The phone can send: Android's routing rules for wlan0 exist, and ROUTER answers a ping or the gateway is reachable (ARP)
router_ok() {
    phone "ip rule | grep -q wlan0 && { ping -c 3 -W 3 $ROUTER > /dev/null 2>&1 || ip neigh show dev wlan0 | grep -q -E 'REACHABLE|STALE|DELAY'; } && echo ok" | grep -q ok
}

uid_of() {
    local id
    id=$(phone dumpsys package "$1" | grep -m 1 -o -E '(userId|uid)=[0-9]+' | cut -d= -f2)
    echo "u0a$((id - 10000))"
}

memory() {
    local dir=$1 i
    for i in 1 2 3; do
        phone dumpsys meminfo "$PKG" > "$dir/meminfo-$i.txt"
        [ "$i" = 3 ] || sleep 10
    done
    for i in 1 2 3; do
        echo "$(awk '$1=="TOTAL" && $2 ~ /^[0-9]+$/ {print $2; exit}' "$dir/meminfo-$i.txt") $i"
    done | sort -n | sed -n 2p | { read -r kb i; mv "$dir/meminfo-$i.txt" "$dir/meminfo.txt"; echo "$kb" | awk '{printf "%.1f", $1 / 1024}'; }
    rm -f "$dir"/meminfo-?.txt
}

measure() {
    local label=$1 round=$2 apk test_apk test_class log test dir="$OUT/$1-$2" path pid busy start uid gms_uid capacity g0 g1 m line gline
    IFS=, read -r apk test_apk test_class <<< "$3"
    mkdir -p "$dir"
    adb uninstall "$PKG" > /dev/null 2>&1
    adb uninstall "$PKG.test" > /dev/null 2>&1
    adb install "$apk" > /dev/null && adb install "$test_apk" > /dev/null || { echo "$label,$round,FAILED: install"; return 1; }
    path=$(phone pm path "$PKG" | sed 's/package://')
    [ "$(phone md5sum "$path" | cut -d' ' -f1)" = "$(md5 -q "$apk")" ] || { echo "$label,$round,FAILED: installed APK differs from $apk"; return 1; }

    phone input keyevent KEYCODE_WAKEUP
    phone am force-stop "$PKG"
    uid=$(uid_of "$PKG")
    gms_uid=$(uid_of "$GMS")
    log="$dir/test.log"
    adb shell "am instrument -w -r -e scenario connected -e settleTime $((LAUNCH_WAIT * 1000)) -e actionWait 30000 -e measureDuration $(( (SETTLE + WINDOW + 90) * 1000 )) -e deviceName \"$CAST_TV\" -e class $test_class#putInState $PKG.test/androidx.test.runner.AndroidJUnitRunner" < /dev/null > "$log" 2>&1 &
    test=$!
    while kill -0 "$test" 2> /dev/null && ! grep -q "status=ready" "$log"; do
        sleep 1
    done
    grep -q "status=ready" "$log" || { echo "$label,$round,FAILED: test did not start casting, see $log"; wait "$test"; return 1; }
    if [ "$CLOSE_CARD" = 1 ] && [[ "$(phone "dumpsys window windows | grep -m 1 mCurrentFocus")" == *RemoteActivity* ]]; then
        phone input keyevent KEYCODE_BACK
        sleep 3
    fi
    echo "  screen in the window: $(phone "dumpsys window windows | grep -m 1 mCurrentFocus" | grep -o '[^ ]*/[^ }]*')"
    sleep "$SETTLE"
    busy=$(system_busy_percent)
    in_front || { echo "$label,$round,FAILED: app not in front before the window"; wait "$test"; return 1; }
    router_ok || { echo "$label,$round,FAILED: phone cannot reach $ROUTER"; wait "$test"; return 1; }
    pid=$(phone pidof "$PKG")
    start=$(date +%T)
    phone dumpsys batterystats --reset > /dev/null
    phone dumpsys battery unplug
    app_snapshot > "$dir/cpu-0.txt"
    g0=$(gms_ticks)
    for m in $(seq 1 $((WINDOW / 60))); do
        sleep 60
        app_snapshot > "$dir/cpu-$m.txt"
    done
    g1=$(gms_ticks)
    phone dumpsys batterystats > "$dir/batterystats.txt"
    phone dumpsys battery reset

    [ "$(phone pidof "$PKG")" = "$pid" ] || { echo "$label,$round,FAILED: app restarted"; return 1; }
    in_front || { echo "$label,$round,FAILED: app not in front at the end of the window"; return 1; }
    router_ok || { echo "$label,$round,FAILED: phone could not reach $ROUTER at the end of the window"; return 1; }
    line=$(power_line "$dir/batterystats.txt" "$uid")
    gline=$(power_line "$dir/batterystats.txt" "$gms_uid")
    capacity=$(grep -m 1 -o 'Capacity: [0-9]*' "$dir/batterystats.txt" | grep -o '[0-9]*')

    local LAST=$((WINDOW / 60))

    # Per-thread table for the whole window
    awk '
        FNR == 1 { f++ }
        $1 == "uptime" { up[f] = $2 }
        $1 == "thread" { name = $5; for (i = 6; i <= NF; i++) name = name " " $i; if (f == 1) b[$2] = $3 + $4; else ms[name] += ($3 + $4 - b[$2]) * 10 }
        END { for (n in ms) if (ms[n] > 0) printf "%8.0f ms  %6.3f%%  %s\n", ms[n], ms[n] / 10 / (up[2] - up[1]), n }
    ' "$dir/cpu-0.txt" "$dir/cpu-$LAST.txt" | sort -rn > "$dir/threads.txt"

    local cpu per_min gms_cpu mah pss mdnsd
    cpu=$(awk '$1=="uptime"{u[FILENAME]=$2} $1=="process"{t[FILENAME]=$2+$3} END{a=ARGV[1]; b=ARGV[2]; printf "%.3f", (t[b]-t[a])/(u[b]-u[a])}' "$dir/cpu-0.txt" "$dir/cpu-$LAST.txt")
    per_min=$(for m in $(seq 1 $LAST); do awk '$1=="uptime"{u[FILENAME]=$2} $1=="process"{t[FILENAME]=$2+$3} END{a=ARGV[1]; b=ARGV[2]; printf "%.2f", (t[b]-t[a])/(u[b]-u[a])}' "$dir/cpu-$((m - 1)).txt" "$dir/cpu-$m.txt"; echo; done | paste -sd' ' -)
    gms_cpu=$(echo "$g0 $g1" | awk -v u0="$(awk '$1=="uptime"{print $2}' "$dir/cpu-0.txt")" -v u1="$(awk '$1=="uptime"{print $2}' "$dir/cpu-$LAST.txt")" '{printf "%.3f", ($2 - $1) / (u1 - u0)}')
    mah=$(echo "$line" | awk '{print $3}')
    mdnsd=$(power_line "$dir/batterystats.txt" 1020 | awk '{print $3}')
    pss=$(memory "$dir")
    echo "$label,$round,$start,$busy,$cpu,$per_min,$gms_cpu,${mah:-0},$(echo "${mah:-0} $WINDOW $capacity" | awk '{printf "%.4f", $1 * 3600 / $2 / $3 * 100}'),$(echo "$gline" | awk '{print $3}'),$pss,\"$(echo "$line" | sed 's/^[^(]*//')\",${mdnsd:-0}" | tee -a "$OUT/casting.csv"
    wait "$test"
    grep -q "OK (1 test)" "$log" || echo "  note: the test did not finish cleanly, see $log"
    echo "  top threads: $(head -5 "$dir/threads.txt" | sed 's/  */ /g' | paste -sd';' -)"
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
