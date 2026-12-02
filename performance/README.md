# SDK performance measurement on Android

This folder holds the scripts that measure what a cast SDK costs an Android app on a real phone: startup, idle and casting CPU, memory and energy, memory over repeated cast sessions, and frame drops while scrolling. The method shared by all platforms (the builds, the rules that keep runs comparable, the results format) is in [SDK Performance Measurement](https://github.com/ClaspTV/vizbee-ios-sample-app/blob/performance/tools/performance/performance-measurement.md). This page covers the Android tools, how to run them, and the traps found while setting them up.

## Builds

All the measurements compare builds of this sample app that differ only in the SDK they contain. Each build is on its own branch:

| Branch | Build |
|---|---|
| `performance/no-sdk` | No SDK (the baseline) |
| `performance/google-cast-sdk` | Google Cast SDK only |
| `performance/vizbee-sdk` | Vizbee SDK with Google Cast. Released SDK by default; `-PvizbeeSdkVersion=<version>` builds it with another version |
| `performance/vizbee-sdk-no-google-cast` | Vizbee SDK with Google Cast removed (SDK build `6.9.16-nogc`) |
| `performance/tools` | These scripts and the results summaries |

All the builds share the same screens: a home list of 40 videos without thumbnails (image loading would hide the SDK's cost), no cast bar, SDK logging off, and the same Google Cast options (no media notification). Each branch also holds the UI Automator tests the scripts drive.

## What there is to run

| Metric | Command |
|---|---|
| Startup: CPU and memory in the first 30 s | `run_android.sh … startup` |
| Idle on the home screen: CPU, memory, energy | `run_android.sh … idle` |
| Casting: CPU, memory, energy | `run_android.sh … casting` |
| Memory over repeated cast sessions, leaked Views | `run_android.sh … sessions` |
| Frame drops while scrolling | `run_android.sh … jank` |
| Idle, discovery and casting in one pass | `measure_android.sh` |
| Energy per scenario | `measure_energy.sh` |
| Memory growth while idle and over repeated discovery | `measure_growth.sh` |

## Requirements

- JDK 17 for the sample app (Android Studio's: `export JAVA_HOME="/Applications/Android Studio.app/Contents/jbr/Contents/Home"`).
- The phone connected over USB with USB debugging on, and the screen kept on while charging (Developer options > Stay awake). It must be on the same Wi-Fi as the TVs and signed in to Google Play services.
- `ANDROID_SERIAL` set to the phone's serial (`adb devices`), and `CAST_TV` set to the TV's name as the cast list shows it. Use a Chromecast or a TV with Google Cast built in, so both SDKs can cast to it.
- The TVs switched on for the whole run, with automatic standby off. Discovery costs depend on the TVs that answer, so use the same TVs when comparing runs.

## Building the APKs

From each build branch:

```bash
./gradlew app:assembleBenchmark app:assembleDebugAndroidTest
cp app/build/outputs/apk/benchmark/app-benchmark.apk <apk dir>/<build>.apk
cp app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk <apk dir>/<build>-test.apk
```

Name them `no-sdk.apk`, `google-cast.apk` and `google-cast-test.apk`, `vizbee.apk` and `vizbee-test.apk`.

For the jank positive control, apply `jank-positive-control.patch` to `performance/no-sdk`, build it as `no-sdk-stall.apk`, then revert the patch.

### Unreleased SDK builds

To measure an SDK branch before it is released (for example `perf/6.9.16-allfixes` in the SDK repository):

1. In the SDK repository, run `./gradlew :sender-sdk:publishToMavenLocal -PdeploySenderSdk -PPUBLISH_VERSION=<version>`. If the branch changes the `utils` or `sync` modules, publish those first with the versions named in `gradle/versions.gradle`.
2. Build `performance/vizbee-sdk` with `./gradlew -PvizbeeSdkVersion=<version> app:assembleBenchmark app:assembleDebugAndroidTest`.

## Running

```bash
cd performance
ANDROID_SERIAL=<serial> CAST_TV="<TV name>" ./run_android.sh <apk dir> <output dir>          # startup, idle, casting, sessions, jank: about 3 hours
ANDROID_SERIAL=<serial> CAST_TV="<TV name>" ./run_android.sh <apk dir> <output dir> jank     # one step
ANDROID_SERIAL=<serial> ./run_android.sh <apk dir> <output dir> jank-control                 # the jank positive control
```

| Step | Script and settings | What it writes |
|---|---|---|
| startup | `measure_startup.sh`, `FROM_LAUNCH=1 WINDOW=30`, 3 rounds | `startup/startup.csv`: CPU from launch to 30 s, Play services CPU, memory |
| idle | `measure_startup.sh`, `SETTLE=45 WINDOW=180`, 3 rounds | `idle/startup.csv`: CPU, energy and memory 45–225 s after launch |
| casting | `measure_casting.sh`, `CLOSE_CARD=1 SETTLE=5 WINDOW=180`, 3 rounds | `casting/casting.csv`: CPU, energy and memory over 3 minutes of casting |
| sessions | `measure_sessions.sh`, 10 sessions | `sessions/sessions.csv`: memory and View counts after each session, and a heap dump |
| jank | `measure_jank.sh`, `ITERATIONS=5`, 3 rounds | `jank/jank.csv`: frames, janky frames and percentiles, on the home screen and while casting |
| jank-control | `measure_jank.sh` on `no-sdk-stall.apk` | The number of freezes logged and the number of frames of 100 ms or more, which should match |

`ROUNDS` changes the number of rounds. Each script's header describes its steps, its checks and all its settings, and each one can be run on its own.

Don't touch the phone while a step runs. A tap can take the app out of its scenario: the run is then dropped or, worse, measured on the wrong screen.

Only each run's `summary.md` (and `summary.csv`, `device.json`) goes into `results/<date>-<device>/`. The CSVs, logs and heap dumps stay local.

## How each metric is measured

Everything is driven over `adb` and works on any Android version (the Nexus 6 runs Android 7, which has no Perfetto). The builds are taken in turn within each round.

| Metric | Tool |
|---|---|
| CPU | CPU time from `/proc/<pid>/stat` (all threads, including ended ones) over the window, plus Google Play services' CPU, because Google Cast discovery runs there |
| Main thread | The main thread's CPU time from `/proc/<pid>/task/<pid>/stat` |
| Memory | `dumpsys meminfo` TOTAL PSS, median of 3 samples 10 s apart, read after the CPU window |
| Energy | `dumpsys batterystats` estimated power use for the app and Play services, with the phone marked unplugged |
| Cast sessions | UI Automator test with the same steps as the iOS one; it reports each step as an instrumentation status |
| Leaks | View, Activity and AppContext counts after each session, and a heap dump after the last |
| Frame drops | `dumpsys gfxinfo` janky frames |

**Frame drops.** The frame statistics are reset, then the list is scrolled with `adb input swipe`: 3 flings down and 3 back up, 5 times (about 76 s). gfxinfo reports the frames drawn and the janky frames (frames that missed their deadline), with frame time percentiles. 3 rounds per build. For reference, Android vitals counts an app as slow when more than 50% of frames take over 16 ms, and frozen when more than 0.1% take over 700 ms.

**Positive control for frame drops.** A no-SDK build that blocks the main thread for 100 ms every 0.5 s while the list scrolls (`jank-positive-control.patch`). The method passes if it counts about one frame of 100 ms or more per freeze the app logs. On the Nexus 6: 63 freezes logged, 63 frames of 93 ms or slower.

## Traps that silently break a run

Each of these produced wrong numbers at least once before it was caught.

- A build without an SDK may have no INTERNET permission (the SDKs' libraries normally add it). It then loads no images and looks far lighter than it is. Check that every build declares it.
- Google Cast's media notification is rebuilt on every status message from the TV. With it on in one build only, Vizbee's casting CPU looked 4× higher than it is. Keep the Google Cast options the same in every build.
- `dumpsys meminfo` makes the app do work. Never run it inside a CPU window.
- Android updates each app's CPU total in batterystats only now and then, so an energy window can include CPU from before it. Check it against the `/proc` CPU of the same window.
- The Vizbee SDK's `RemoteActivity` is transparent and can stay in front after its card closes. UI Automator then can't see the app under it, so the tests press Back until the app's own screen is visible.
- A partial player card configuration (without `firstPlayerCard`) crashes the SDK. Pass the complete configuration when suppressing the player card.
- An instrumentation test holds the UI Automation connection, so `uiautomator dump` fails while it runs and a stale dump file can be read. The scripts delete the dump before each read.
- The cloud config decides whether the SDK opens cards at startup (cast introduction, for example). Check the config the SDK downloads before measuring.
- Play Protect may ask about the test builds. `run_android.sh` can tap the dialog away (`PLAY_PROTECT_TAP`).

## Adding a metric

1. Write `measure_<metric>.sh` in this folder:
   - The header describes the steps, the checks, the usage and every setting.
   - The builds are taken in turn each round.
   - Each run is checked before it counts: the app is in front, it is the same process, and the TV answered.
   - Results are appended to a CSV.
2. Add it to `run_android.sh` as a step, and to the tables above.
3. If the metric is new to every platform, describe it in the shared [SDK Performance Measurement](https://github.com/ClaspTV/vizbee-ios-sample-app/blob/performance/tools/performance/performance-measurement.md) page.
