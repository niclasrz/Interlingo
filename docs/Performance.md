# Measurements on the development Mac

Recorded 13 December 2026 on an M4 with 16 GiB unified memory. These are release-build measurements with system voices generating controlled test recordings. They do not predict intelligibility, timing or accuracy in a real call.

## Sustained Mandarin → English replay

One 3.827 s Mandarin meeting question was followed by silence and repeated 340 times at wall-clock speed. The standalone harness fed the native Swift–Rust bridge, Earshot, SpeechAnalyzer and Apple Translation, including revisions. It did not use a live tap or render a UI. The run began during development, before later provider-selection and capture changes. The same default streaming path was checked on the packaged revision with shorter tests. The harness ran for **1,810.92 s** and processed **1,808.8 s** of input with **340 final translations and zero dropped input frames**. Timing is measured from the scheduled fixture boundaries and includes scheduler jitter. The first and last samples above 1% full scale approximate the speech boundaries.

| Measurement | Median | p95 | Maximum |
| --- | ---: | ---: | ---: |
| First partial after speech onset | 910 ms | 933 ms | 1,130 ms |
| Final recognition after speech end | 569 ms | 586 ms | 710 ms |
| Final translation request | 358 ms | 775 ms | 1,197 ms |
| Final subtitle event after speech end | 941 ms | 1,435 ms | 2,361 ms |
| Process CPU, sampled every 20 s | 4.0% | 11.8% | 13.7% |
| Process resident memory, sampled | 19.67 MiB | 22.72 MiB | 25.64 MiB |

The first 30 subtitles had a 940 ms median endpoint delay, the last 30 had 942 ms. The 91 process samples and the latency distribution showed no progressive increase over this replay. Mean PCM ingress time was 2.484 µs and the largest observation was 618 µs. The value times the Swift call into Rust including the ring push. It excludes callback setup and OS scheduling. The process used 68.86 user and 15.40 system CPU seconds. Its CPU-time-to-audio ratio was 0.0466. Paced wall time divided by audio duration was 1.0012 including setup and drain. Neither ratio measures maximum unpaced recognition throughput. Peak resident size was 25.69 MiB and peak physical footprint was 10.67 MiB per /usr/bin/time. These are distinct memory accounting measures.

The same known sentence transcribed with zero character edits over 5,100 reference characters after removing punctuation and spaces and converting 3:00 to 三点. That is a regression result for one synthetic utterance. There was no independent human reference corpus. The noisy, faster test retained the name Xiao Ming, negation, Friday, 2:30 and the question. Recognition wrote “wecet” for WeChat, while the lightweight translation recovered “Wechat”. No semantic accuracy percentage is inferred.

[Machine-readable replay summary](../benchmarks/mandarin-340.json) and [calculation code](../benchmarks/summarize.rb) include the endpoint rule and nearest-rank percentiles. The 340-turn run used the fixed local fixture. The reproduction script adapts the repeat count to the installed voice.

## Provider comparisons

Six repetitions per mode, same Mandarin input, with outbound connections denied to the harness. Numbers below use the lower middle observation for the median. The Apple models execute partly in separate OS services, so process CPU and memory exclude some system work. GPU utilization and whole-machine power were not measured. Tests overlapped with other development work.

| Final translation path | Median request | p95, n=6 | Harness peak RSS | Peak footprint |
| --- | ---: | ---: | ---: | ---: |
| Apple Translation | 355 ms | 372 ms | 26.47 MiB | 10.63 MiB |
| Apple Foundation Models, typed output | 840 ms | 1,796 ms | 33.02 MiB | 14.81 MiB |

All six typed replies returned plain English without fallback. The first free-form version sometimes returned a JSON object. The typed schema resolved that defect on the repeated fixture. Context mode remains optional because it cost more time and did not demonstrate an accuracy advantage here.

Whisper Small Q5_1 loaded in 5.33 s on the cold Metal run. Subsequent preparations with the verified file took 0.26–0.48 s. In the four-turn German → English Metal run, the harness used 0.85 CPU seconds over 18.60 wall seconds with 594.28 MiB peak RSS and 581.11 MiB peak footprint. An initial CPU-only test overran the ring. Moving window assembly to its own task and bounding pending windows resolved that loss. A repeated single-turn CPU check then used 8.69 CPU seconds over 6.79 wall seconds and about 641 MiB peak RSS, without drops. The public build uses Metal for Whisper. The CPU and GPU runs differed in length and are not a controlled speedup ratio.

A short standalone 48 kHz bridge test processed 4.816 seconds of input through resampling and VAD in 1.78 ms, approximately 0.00037 real-time factor for that stage only. A signed app idle snapshot after 24 seconds showed 0.0% CPU and 71.8 MiB RSS. GUI residency varied with settings, memory pressure and time since launch.

## Live capture and final matrix

* Core Audio delivered Chrome playback to the real SwiftUI session and NSPanel following an idle start. The final code revision’s run had 451 callbacks, a 2.360 µs mean and 9.083 µs peak ingress time, a final sample timestamp age of 10.70 ms and zero dropped frames. Core Audio also translated a separately targeted native player and a system-wide mix. Both tests passed after the earlier signed helper had timed out at the audio permission prompt.
* A ScreenCaptureKit whole-system browser test had 422 callbacks, 2.278 µs mean ingress and 59.833 µs peak ingress, with the final input 38.85 ms old. The window rendered the expected [English question](browser-subtitle.png). A native single-app player also passed. ScreenCaptureKit's Chrome-only test received silent buffers.
* The built-in and default USB microphone tests delivered 3.60 and 3.49 seconds of audio respectively with no drops. They did not retain or recognize live microphone speech. The simultaneous test injected independent, paced speech tracks and validated source attribution, final subtitles, pinyin, pause, clear and shutdown.
* The matrix restricted the inference process’s outgoing network access, without changing system-wide settings. It does not prove a disconnected cold start or limit Apple services outside the process.

| Direction | ASR | Final ASR from playback start | Translation call | Final subtitle from playback start |
| --- | --- | ---: | ---: | ---: |
| Mandarin → English | Apple | 4,243 ms | 347 ms | 4,942 ms |
| Mandarin → German | Apple | 4,249 ms | 843 ms | 5,173 ms |
| English → Mandarin | Apple | 2,574 ms | 299 ms | 2,887 ms |
| English → German | Apple | 2,579 ms | 782 ms | 3,375 ms |
| German → Mandarin | Whisper | 3,180 ms | 298 ms | 4,013 ms |
| German → English | Whisper | 3,170 ms | 280 ms | 3,962 ms |

These are individual paced trials with different recording lengths. The gap between recognition and a subtitle includes waiting for prior translation work and queue polling. The request column measures only the actual translation call. The Mac's language asset inventory and competing workloads affect results.
