# Frame drops while scrolling, Nexus 6 (Android 7)

`measure_jank.sh`, 3 rounds, builds taken in turn. Each run: 3 flings down and 3 back up, 5 times (about 76 s, about 2,800 frames). Casting: video playing on a Google TV Streamer during the scrolling. Janky frames are frames that missed their deadline (`dumpsys gfxinfo`).

| Scenario | Build | Janky frames, per run | Mean |
|---|---|---|---|
| Home screen | No SDK | 0.39%, 0.39%, 0.32% | 0.37% |
| Home screen | Google Cast | 0.43%, 0.21%, 0.25% | 0.30% |
| Home screen | Vizbee 6.9.16 with fixes + Google Cast | 0.14%, 0.36%, 0.36% | 0.29% |
| Casting | Google Cast | 0.72%, 0.68%, 0.75% | 0.72% |
| Casting | Vizbee 6.9.16 with fixes + Google Cast | 0.68%, 0.72%, 0.75% | 0.72% |

- The 99th percentile frame time is at most 14 ms in every run (16.7 ms budget).
- Vizbee casting round 1 was rerun: in the first attempt the video played on the phone instead of the TV.
- Builds: sample app branches `performance/no-sdk`, `performance/google-cast-sdk` and `performance/vizbee-sdk` (`-PvizbeeSdkVersion=6.9.16-allfixes`, player card suppressed, same Google Cast options as the Google Cast build).
- Positive control (`jank-positive-control.patch`, 100 ms main-thread freezes while scrolling): 63 freezes logged, 63 frames of 93 ms or slower counted, 83 janky frames, 99th percentile 109 ms. The method passes.
