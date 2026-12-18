# Visibility and fade results for #530

## Retained visibility changes on December 16, 2026

**The two highlighted workloads recovered on average in every rendered pair.** With four competing effects on each of 16 highlighted actors, fade CPU fell from 1.1396 to 1.0994 ms and whole-frame time fell from 1.4291 to 1.3884 ms. With 19 highlighted tinted actors, fade CPU fell from 1.0555 to 1.0210 ms and whole-frame time fell from 1.3518 to 1.3230 ms. All nine active rendered workloads used less mean fade CPU in each pair. The settled mean increased by 0.0004 ms in the fade interval. The lookup changes are retained and the experiment that grouped writes across highlight listeners remains removed.

[Full verification data](fade-retained-results-dec16.json) cover a new run of the prior measured rewrite and the current local version. Each arm used the same version 4 harness with six alternating process pairs per mode, 48 warmups and 384 recorded updates per workload per trial. All 2,888 files per project were checked against the original staging manifest. The candidate matched the workspace at verification. Five scripts changed together, so the comparison identifies their combined impact. See [the earlier experiment](#lookup-and-highlight-comparison-on-december-16-2026) separately. Differences between separate test sessions are not a controlled comparison.

Each entry gives pooled mean / p95 / p99 in milliseconds across 2,304 observations per side. Fade CPU measures `advance()` on a synthetic 4 ms game clock. Motion CPU measures six position observations per update. These update the map inputs without moving the visible mesh transforms. Whole frame spans the isolated scene between frame callbacks, including CPU, checks, rendering and waits. Do not sum the intervals. These trials omit loading, the live network, ground item changes and full world simulation. There is no separate GPU reading or equivalent original-client fade timing.

### Rendered verification results

| Scenario | Interval | Previous build | Retained build | Mean change | Pairs faster on mean |
|---|---|---:|---:|---:|---:|
| settled23 | Fade CPU | 0.0246 / 0.0300 / 0.0470 | 0.0250 / 0.0300 / 0.0490 | +1.73% | 1/6 |
| settled23 | Whole frame | 0.3587 / 0.9590 / 1.1500 | 0.3592 / 0.9350 / 1.1190 | +0.15% | 4/6 |
| rise17 | Fade CPU | 0.7498 / 0.8630 / 1.0780 | 0.7094 / 0.7880 / 0.9210 | -5.40% | 6/6 |
| rise17 | Whole frame | 1.0285 / 1.2090 / 1.4760 | 0.9886 / 1.1380 / 1.3780 | -3.88% | 6/6 |
| fall23 | Fade CPU | 0.9511 / 1.0520 / 1.2180 | 0.9104 / 1.0050 / 1.1960 | -4.28% | 6/6 |
| fall23 | Whole frame | 1.2471 / 1.4050 / 1.6400 | 1.2050 / 1.3520 / 1.5940 | -3.37% | 6/6 |
| fall23-split | Fade CPU | 1.1965 / 1.3060 / 1.4750 | 1.1594 / 1.2810 / 1.5110 | -3.10% | 6/6 |
| fall23-split | Whole frame | 1.4998 / 1.6720 / 1.8920 | 1.4676 / 1.6480 / 1.9280 | -2.15% | 5/6 |
| fall23-move6 | Fade CPU | 0.9371 / 1.0310 / 1.1880 | 0.8943 / 0.9810 / 1.1050 | -4.57% | 6/6 |
| fall23-move6 | Whole frame | 1.3615 / 1.5460 / 1.8050 | 1.3172 / 1.4790 / 1.7130 | -3.26% | 5/6 |
| fall23-move6 | Position CPU | 0.1169 / 0.1460 / 0.1910 | 0.1142 / 0.1380 / 0.1870 | -2.35% | 4/6 |
| rise16-fx4 | Fade CPU | 0.9343 / 1.0340 / 1.1600 | 0.8867 / 0.9740 / 1.0640 | -5.09% | 6/6 |
| rise16-fx4 | Whole frame | 1.2167 / 1.3640 / 1.5780 | 1.1640 / 1.3030 / 1.4240 | -4.33% | 6/6 |
| tint19 | Fade CPU | 0.8468 / 0.9370 / 1.0930 | 0.8088 / 0.8880 / 0.9680 | -4.48% | 6/6 |
| tint19 | Whole frame | 1.1280 / 1.2770 / 1.4970 | 1.0910 / 1.2300 / 1.3740 | -3.28% | 6/6 |
| tint19-split | Fade CPU | 1.0711 / 1.1820 / 1.3220 | 1.0385 / 1.1500 / 1.2850 | -3.04% | 6/6 |
| tint19-split | Whole frame | 1.3714 / 1.5560 / 1.8250 | 1.3344 / 1.5140 / 1.7090 | -2.69% | 6/6 |
| rise16-fx4-stream | Fade CPU | 1.1396 / 1.2780 / 1.4770 | 1.0994 / 1.2340 / 1.5450 | -3.52% | 6/6 |
| rise16-fx4-stream | Whole frame | 1.4291 / 1.6300 / 1.9350 | 1.3884 / 1.5740 / 2.0430 | -2.85% | 6/6 |
| tint19-stream | Fade CPU | 1.0555 / 1.1700 / 1.5180 | 1.0210 / 1.1300 / 1.2710 | -3.28% | 6/6 |
| tint19-stream | Whole frame | 1.3518 / 1.5530 / 1.9420 | 1.3230 / 1.4970 / 1.7320 | -2.13% | 6/6 |

### Headless verification results

| Scenario | Interval | Previous build | Retained build | Mean change | Pairs faster on mean |
|---|---|---:|---:|---:|---:|
| settled23 | Fade CPU | 0.0101 / 0.0100 / 0.0190 | 0.0103 / 0.0110 / 0.0230 | +1.90% | 2/6 |
| fall6 | Fade CPU | 0.2586 / 0.3550 / 0.4610 | 0.2460 / 0.3340 / 0.4460 | -4.89% | 5/6 |
| rise17 | Fade CPU | 0.7357 / 0.9970 / 1.2130 | 0.6966 / 0.8970 / 1.2470 | -5.32% | 5/6 |
| fall23 | Fade CPU | 0.9387 / 1.1760 / 1.3290 | 0.9010 / 1.1130 / 1.5820 | -4.02% | 5/6 |
| fall23-split | Fade CPU | 1.1975 / 1.4220 / 1.6610 | 1.1483 / 1.3900 / 1.5930 | -4.11% | 6/6 |
| rise38 | Fade CPU | 1.6051 / 1.9010 / 2.1300 | 1.5489 / 1.8810 / 2.2490 | -3.50% | 6/6 |
| fall23-move6 | Fade CPU | 0.9406 / 1.1510 / 1.3370 | 0.9058 / 1.1390 / 1.4180 | -3.70% | 6/6 |
| fall23-move6 | Position CPU | 0.0991 / 0.1330 / 0.2220 | 0.0987 / 0.1350 / 0.2080 | -0.38% | 3/6 |
| rise16-fx4 | Fade CPU | 0.9182 / 1.1360 / 1.3560 | 0.8669 / 1.0710 / 1.2280 | -5.58% | 6/6 |
| tint19 | Fade CPU | 0.8386 / 1.0620 / 1.4920 | 0.7926 / 0.9860 / 1.2000 | -5.48% | 6/6 |
| tint19-split | Fade CPU | 1.0751 / 1.3480 / 1.6530 | 1.0284 / 1.2480 / 1.4610 | -4.35% | 6/6 |
| rise16-fx4-stream | Fade CPU | 1.1459 / 1.4280 / 1.7650 | 1.1008 / 1.3560 / 2.1040 | -3.93% | 5/6 |
| tint19-stream | Fade CPU | 1.0524 / 1.3140 / 1.6230 | 1.0686 / 1.6000 / 2.3230 | +1.54% | 4/6 |

**Tail behavior.** For the 16 highlighted actors, rendered frame p99 increased by 0.108 ms and fade CPU p99 by 0.068 ms. Trial 2 contributed 22 of the 24 slowest candidate frames. Twenty of those 24 also ranked among the 24 slowest fade calls. Samples 107–125 in trial 2 were all above the baseline frame p99. The split 23-actor falling case also had a 0.036 ms frame p99 increase. Headless highlighted tinted actors were slower on mean by 1.54%, with p99 rising from 1.623 to 2.323 ms. Trials 1 and 3 accounted for 22 and two of the 24 slowest candidate updates, respectively. No samples were excluded.

**Hitches.** Three baseline and six candidate intervals exceeded 8.333 ms out of 23,040 rendered intervals per side. No interval exceeded 16.667 ms. The longest grew from 10.630 ms to 11.061 ms. Of that 11.061 ms, 0.974 ms was in the fade interval. The cause of the remaining time is unknown.

**Work and output.** The 24 reports passed 130,248 assertions. All workload counts apart from session reads matched. Each active row saved one session read, with 13,440 → 7,296 per four-effect trial. Each side still executed 6,144 fade steps, 6,144 effect queries, 24,576 effect visits and 24,576 surface writes per such trial. Across both modes, each side had 907,776 actor publications and 3,631,104 surface writes. Final state and rendered hashes matched by scenario, including the earlier version 4 experiment. The three falling workloads end below the shader discard threshold and share a blank final image. Final hashes cannot establish intermediate pixel parity.

**Reproduction.** From the client directory, use `python -B tools/native_parity/visibility/stage_fade_pair.py retainedproof --verify --receipt-sha256 cebdba4bc9526ab5720440dd1a2cab714b811804cb35ad8f250cfc59616fa21c` to check the two staged copies. Use `python -B tools/native_parity/visibility/fade_batch_report.py .cache/visibility-dec16/retainedproof/rendered --pairs 6` and repeat with `cpu` for the saved summaries.

## Lookup and highlight comparison on December 16, 2026

**Decision.** Keep the shared lookup and selection changes. Remove the experiment that batches across models with a highlight listener. The highlighted workloads took more time in all six pairs in both modes. The two alpha publisher files now match their pre-experiment hashes. The retained build was measured in the separate verification above. Item behavior was checked independently.

The [measured pair](fade-lookup-results-dec16.json) compares the previous measured rewrite with a candidate containing both optimizations. The baseline is a fresh run of the earlier code. The two projects shared the updated version 4 harness, engine and libraries. Each mode used six alternating before/after pairs in separate processes, 48 warmup updates and 384 sampled updates per workload. Each entry below gives pooled mean / p95 / p99 in ms over 2,304 observations per side. Fade CPU covers `advance()`. Whole-frame intervals include CPU, rendering and waits. Motion overlaps the whole frame and is listed separately. The 4 ms clock input is synthetic. No separate GPU or native-client fade timer was available.

### Rendered workload results

| Scenario | Interval | Previous build | Candidate | Mean change | Pairs faster on mean |
|---|---|---:|---:|---:|---:|
| settled23 | Fade CPU | 0.0245 / 0.0300 / 0.0430 | 0.0254 / 0.0310 / 0.0510 | +3.85% | 0/6 |
| settled23 | Whole frame | 0.3527 / 0.9680 / 1.1750 | 0.3651 / 0.9460 / 1.1520 | +3.50% | 2/6 |
| rise17 | Fade CPU | 0.7404 / 0.8110 / 0.8930 | 0.7064 / 0.7850 / 0.8670 | -4.59% | 6/6 |
| rise17 | Whole frame | 1.0138 / 1.1450 / 1.2880 | 0.9949 / 1.1170 / 1.3160 | -1.86% | 4/6 |
| fall23 | Fade CPU | 0.9485 / 1.0420 / 1.1540 | 0.9061 / 1.0050 / 1.1130 | -4.47% | 6/6 |
| fall23 | Whole frame | 1.2427 / 1.3950 / 1.5360 | 1.2018 / 1.3470 / 1.5370 | -3.29% | 6/6 |
| fall23-split | Fade CPU | 1.2019 / 1.3250 / 1.4350 | 1.1865 / 1.3050 / 1.4410 | -1.28% | 6/6 |
| fall23-split | Whole frame | 1.5114 / 1.6980 / 1.8780 | 1.5014 / 1.6870 / 1.8940 | -0.66% | 4/6 |
| fall23-move6 | Fade CPU | 0.9370 / 1.0270 / 1.1100 | 0.8926 / 0.9740 / 1.0870 | -4.74% | 6/6 |
| fall23-move6 | Whole frame | 1.3630 / 1.5190 / 1.6990 | 1.3121 / 1.4650 / 1.7040 | -3.74% | 6/6 |
| fall23-move6 | Position CPU | 0.1154 / 0.1380 / 0.1800 | 0.1134 / 0.1330 / 0.1830 | -1.76% | 6/6 |
| rise16-fx4 | Fade CPU | 0.9376 / 1.0360 / 1.1210 | 0.8861 / 0.9730 / 1.0780 | -5.50% | 6/6 |
| rise16-fx4 | Whole frame | 1.2353 / 1.3890 / 1.6290 | 1.1618 / 1.3000 / 1.4830 | -5.95% | 6/6 |
| tint19 | Fade CPU | 0.8441 / 0.9230 / 1.0220 | 0.8057 / 0.8880 / 1.0300 | -4.55% | 6/6 |
| tint19 | Whole frame | 1.1339 / 1.2730 / 1.5180 | 1.0964 / 1.2300 / 1.4460 | -3.31% | 6/6 |
| tint19-split | Fade CPU | 1.0732 / 1.1780 / 1.2860 | 1.0635 / 1.1680 / 1.2690 | -0.90% | 5/6 |
| tint19-split | Whole frame | 1.3746 / 1.5300 / 1.7180 | 1.3558 / 1.5320 / 1.7010 | -1.37% | 5/6 |
| rise16-fx4-stream | Fade CPU | 1.1395 / 1.2630 / 1.4060 | 1.3374 / 1.4770 / 1.6530 | +17.37% | 0/6 |
| rise16-fx4-stream | Whole frame | 1.4314 / 1.5990 / 1.8220 | 1.6387 / 1.8310 / 2.0770 | +14.48% | 0/6 |
| tint19-stream | Fade CPU | 1.0640 / 1.1850 / 1.3980 | 1.3560 / 1.4950 / 1.6280 | +27.45% | 0/6 |
| tint19-stream | Whole frame | 1.3702 / 1.5710 / 2.0290 | 1.6753 / 1.8770 / 2.1700 | +22.27% | 0/6 |

### Headless workload results

| Scenario | Interval | Previous build | Candidate | Mean change | Pairs faster on mean |
|---|---|---:|---:|---:|---:|
| settled23 | Fade CPU | 0.0101 / 0.0100 / 0.0210 | 0.0103 / 0.0110 / 0.0220 | +1.90% | 1/6 |
| fall6 | Fade CPU | 0.2564 / 0.3450 / 0.4520 | 0.2456 / 0.3410 / 0.4350 | -4.21% | 6/6 |
| rise17 | Fade CPU | 0.7204 / 0.8950 / 1.0450 | 0.6864 / 0.8640 / 1.0220 | -4.71% | 6/6 |
| fall23 | Fade CPU | 0.9400 / 1.1400 / 1.3270 | 0.8908 / 1.1100 / 1.2590 | -5.23% | 6/6 |
| fall23-split | Fade CPU | 1.2011 / 1.4350 / 1.6350 | 1.1892 / 1.4360 / 1.6310 | -0.99% | 5/6 |
| rise38 | Fade CPU | 1.6060 / 1.8580 / 2.0920 | 1.5306 / 1.7970 / 2.0000 | -4.69% | 6/6 |
| fall23-move6 | Fade CPU | 0.9465 / 1.1510 / 1.3620 | 0.8957 / 1.0970 / 1.2710 | -5.37% | 6/6 |
| fall23-move6 | Position CPU | 0.0992 / 0.1340 / 0.2070 | 0.0973 / 0.1310 / 0.2030 | -1.86% | 6/6 |
| rise16-fx4 | Fade CPU | 0.9196 / 1.1300 / 1.3360 | 0.8705 / 1.0860 / 1.2400 | -5.34% | 6/6 |
| tint19 | Fade CPU | 0.8470 / 1.0540 / 1.4670 | 0.7921 / 0.9860 / 1.1550 | -6.49% | 6/6 |
| tint19-split | Fade CPU | 1.0783 / 1.3060 / 1.6940 | 1.0526 / 1.2570 / 1.4310 | -2.38% | 6/6 |
| rise16-fx4-stream | Fade CPU | 1.1258 / 1.3500 / 1.6200 | 1.3574 / 1.6740 / 2.4330 | +20.57% | 0/6 |
| tint19-stream | Fade CPU | 1.0409 / 1.2370 / 1.4500 | 1.3685 / 1.6270 / 1.9440 | +31.47% | 0/6 |

**Highlight cost.** Both four-effect paths reduced session reads from 13,440 to 7,296 per trial. They retained 6,144 target queries, 24,576 effect visits and 24,576 material writes. With highlight listeners, the candidate combined those writes into 6,144 calls yet increased fade CPU by 17.37% and frame time by 14.48%. With 19 tinted highlighted actors, 29,184 writes became 7,296 grouped calls and costs rose 27.45% and 22.27%. Checking connections and bound arguments on each model was specific to the rejected path. Its individual cost was not isolated. The ordinary four-effect workload improved fade CPU and frame time in every rendered pair. These percentages describe the measured pair only.

**Tails and hitches.** Across 23,040 rendered intervals per side, five before and one after exceeded 8.333 ms. None exceeded 16.667 ms. The longest before interval was 10.970 ms on movement, with 0.973 ms in the fade timer. The longest after interval was 8.354 ms on tinted highlighted actors, with 1.322 ms in the fade timer. The unmeasured portions include other CPU work and waits. The settled mean frame increased by 0.0124 ms. Small p99 increases also affected some non-highlighted workloads. All trials were retained.

**Checks.** All 24 raw reports and 130,248 harness assertions passed. Output hashes agreed across every pair and trial within each case. The final images also matched in each rendered case. The harness verifies highlight subscriptions and effect membership around the measurement. A matching final image alone cannot prove every intervening frame. This is a controlled comparison of NWNAnalog builds. The original client's direct fade cost and live crowd FPS remain open.

From the client directory, verify the original staged files with `python -B tools/native_parity/visibility/stage_fade_pair.py lookupproof --verify --receipt-sha256 8e4e7846161384a1889b463d69a596595b2617aa1360506c83a08635e48f25a1`. Recompute the summaries with `python -B tools/native_parity/visibility/fade_batch_report.py .cache/visibility-dec16/lookupproof/rendered --pairs 6` and repeat for `cpu`. The digest identifies both staged trees independently of later changes to the working copy.

## Corrected rewrite measurements on December 16, 2026

**All 64 opacity programs remained attached at both checks in every trial.** With 16 rising actors, the rendered mean saved 2.050 ms of fade CPU and 2.123 ms of whole-frame time. These intervals overlap. The fade mean, p95 and p99 and all three frame metrics improved in each of six pairs. The revised session path took the batch route on 6,144 of 6,144 steps per trial, up from zero. Session reads fell from 137,472 to 13,440. Both arms still performed 6,144 target queries, 24,576 reverse-list visits, 6,144 actor writes and 24,576 surface writes. The outputs and final rendered hashes matched across all pairs in every scenario.

These are **NWNAnalog before and after** measurements on the corrected session fixture. No elapsed time for the decompiled NWN:EE routine is available. The authored clock advances 4 ms per update. The test exercises target selection and publication with fixed inputs. It excludes live clock acquisition, effect simulation, initial entry and departures. It cannot predict multiplayer FPS or establish the 110% native target.

Each mode used six alternating process pairs, 48 warmup updates and 384 recorded updates per trial. Each table cell gives pooled mean / p95 / p99 in milliseconds over 2,304 observations per side. The CPU timer brackets `Runtime.advance()`. The frame timer includes CPU, position observation where applicable, rendering and waits between frame callbacks. GPU work has no independent timer here. The rendered trials used a hidden 640 × 360 window on an RTX 5070 Ti, with vertical sync disabled.

| Rendered workload | Fade CPU before | Fade CPU after | Frame before | Frame after |
|---|---:|---:|---:|---:|
| 16 rising, 4 attached effects each | 2.984 / 3.227 / 3.713 | 0.934 / 1.043 / 1.273 | 3.339 / 3.735 / 4.343 | 1.216 / 1.398 / 1.617 |
| 23 falling, split models | 1.735 / 1.851 / 2.089 | 1.191 / 1.319 / 1.556 | 2.052 / 2.240 / 2.484 | 1.493 / 1.685 / 1.972 |
| 23 falling, 6 positions changed | 1.170 / 1.259 / 1.520 | 0.933 / 1.020 / 1.233 | 1.607 / 1.800 / 2.107 | 1.356 / 1.533 / 1.847 |
| 23 falling | 1.188 / 1.291 / 1.570 | 0.950 / 1.052 / 1.313 | 1.493 / 1.669 / 1.955 | 1.255 / 1.437 / 1.745 |
| 17 rising | 0.922 / 1.001 / 1.184 | 0.744 / 0.864 / 1.072 | 1.200 / 1.344 / 1.581 | 1.024 / 1.229 / 1.484 |
| 19 tinted | 1.054 / 1.137 / 1.276 | 0.843 / 0.937 / 1.133 | 1.347 / 1.478 / 1.677 | 1.127 / 1.278 / 1.560 |
| 19 tinted, split models | 1.203 / 1.324 / 1.567 | 1.067 / 1.177 / 1.394 | 1.500 / 1.699 / 1.990 | 1.356 / 1.541 / 1.790 |
| 23 settled | 0.041 / 0.047 / 0.068 | 0.024 / 0.029 / 0.038 | 0.364 / 0.929 / 1.065 | 0.347 / 0.926 / 1.066 |

The separate rendered position interval improved from 0.124 / 0.158 / 0.204 to 0.116 / 0.157 / 0.193 ms. The settled frame p99 rose 0.001 ms, with four of six pairs slower at that percentile.

**Headless.** The attached case improved from 3.110 / 3.694 / 5.127 to 0.952 / 1.307 / 1.687 ms. Every headless mean decreased. The 17-actor rising p95 and p99 worsened from 1.139 / 1.365 to 1.289 / 1.607 ms, with p99 worse in the first two pairs. Separate movement p95 and p99 rose from 0.143 / 0.228 to 0.174 / 0.233 ms. Six falling actors and 38 rising actors had p95 increases of 0.044 and 0.053 ms respectively. All trials were retained.

**Hitches.** Across the fixed mix of 18,432 rendered intervals per side, ten before and four after exceeded 8.333 ms. None exceeded 16.667 ms. The longest settled interval rose from 8.809 to 15.095 ms. The latter was trial 4, sample 101 (one-based), with only 0.026 ms in the fade timer and no fade writes. The remaining 15.069 ms is unattributed. The longest attached interval fell from 11.283 to 7.757 ms. Its corresponding fade times were 3.015 and 0.934 ms. Only two after frames exceeded the old attached frame p99 of 4.343 ms, compared with 23 before.

In the headless 17-actor case, 68 after samples exceeded the old p99 of 1.365 ms. The counts by pair were 41, 25, 0, 0, 1 and 1. The after median was lower in every pair. The runs used separate processes on a shared PC. Light source inspection overlapped the batch. The recordings cannot determine the cause of the spikes.

**Target correctness.** The timed segment ends below the winner at about 0.864. A separate [untimed settlement check](fade_settlement_check.gd) used the same 4 ms input against both staged projects. Both passed 1,000 checks. Update 469 advanced to binary32 `0x3f702071` and overshot the target. Update 470 performed both reads and wrote 0.9375 to every surface. Update 471 made no additional target queries or writes. This exercises the branch at `0x140762eb5` and the tie rule at `0x140763420`.

[Full results](fade-attached-results-dec16.json) include all paired trials, checks, counts, input hashes and the 24 raw report hashes. Reproduce the summaries from the client folder with `python -B tools/native_parity/visibility/fade_batch_report.py .cache/visibility-dec16/clockproof/rendered --pairs 6` and repeat with `cpu`. The separate settlement test was added after staging and run as an external script against both frozen projects.

## Correction to the archived rendered four-effect case

**Withdrawn for competing effects.** Both archived `pair3` projects detached all 64 programs by the second frame boundary and still had zero attached after 48 updates. The list and material counters stayed unchanged. The 3.015 → 1.123 ms CPU and 4.828 → 2.853 ms frame figures describe visits to detached entries. They cannot establish the cost with competing opacity programs. The original [issue comment](https://github.com/dripbilliam/NWNClientRewrite/issues/530#issuecomment-7790274769) and machine-readable report carry the same correction.

Godot re-enabled processing when the fixture joined the tree, allowing the separate effect clock to change authored inputs. The [session fixture](fade_session_fixture.gd) now disables automatic processing after entry and verifies every binding, type, attachment, scope, finish flag and alpha after warmup and after sampling. It uses the same world constructor as the session. The archived benchmark used the base world class. The bridge now accepts the exact session subclass too.

## Untimed checks after the correction

* Repeating the 48-update startup with the corrected fixture retained all 64 attachments and selected 0.9375 for all 16 actors. In a separate default-route check, fixing the world-class guard changed batch admissions from zero to 16 and session reads from 338 to 35 in one steady update, with 64 visits in each. Both the default and explicit scan checks passed 106 assertions each. The scan override is a diagnostic control.
* [The selector oracle](fade_selector_oracle.py) uses the installed executable with SHA256 `3b7cb1252e0edb2ce22d7971f333aade027039ae30a45b4bc64732c3e6bec73a`. It emulates `0x140763420`, its type getter at `0x14096c450` and reverse iterator at `0x140169180` intact. [The bridge check](fade_selector_check.gd) passed 89 assertions across 17 lists. The previous target oracle supplied the effect override as an input.
* [The pixel check](fade_pixels_check.gd) passed 5,718 assertions per arm. All 35 frame hashes, coverage counts, opacities and statuses matched between the frozen and updated rewrite. The final two effect frames both displayed 0.9375, first while rising and then at rest. The local `attachedproof` manifest SHA256 is `b901570f8454bc3870219de0b2152b9cfa1b18b9e7883a81de7cf5f6931fc595`.

These checks establish behavior on the fixtures. They supply no new frame-time measurements.

## Archived rewrite comparison on December 16, 2026

Six pairs of private Godot processes ran in alternating order on Windows with the same Core E executable, Forward+ and an RTX 5070 Ti. Each trial used 48 warmup updates followed by 384 recorded updates. Each actor owned four enhanced box materials. All updates used the same 4 ms logical clock delta. The 640 × 360 test window ran offscreen with vertical sync disabled. Timings below are pooled mean / p95 / p99 in milliseconds, using nearest ranks for percentiles.

| Rendered case | CPU before | CPU after | Frame before | Frame after |
|---|---:|---:|---:|---:|
| 23 settled | .042 / .050 / .079 | .025 / .029 / .047 | .360 / .547 / .907 | .320 / .441 / .553 |
| 17 rising | .919 / .993 / 1.147 | .739 / .809 / .960 | 1.254 / 1.432 / 1.734 | 1.065 / 1.213 / 1.396 |
| 23 falling | 1.206 / 1.358 / 2.053 | .936 / 1.010 / 1.173 | 1.595 / 1.955 / 2.974 | 1.284 / 1.451 / 1.755 |
| 23 falling across split models | 1.786 / 2.005 / 2.843 | 1.197 / 1.344 / 1.561 | 2.229 / 2.658 / 3.976 | 1.566 / 1.849 / 2.086 |
| 23 falling, 6 position changes | 1.191 / 1.314 / 1.967 | .945 / 1.067 / 1.511 | 1.721 / 2.054 / 3.148 | 1.427 / 1.729 / 2.607 |
| 16 rising, detached entries (withdrawn) | 3.015 / 3.285 / 4.014 | 1.123 / 1.342 / 2.041 | 4.828 / 5.361 / 6.833 | 2.853 / 3.512 / 5.120 |

CPU covers `Runtime.advance()`, including the supplied clock, scope checks, target resolution and opacity publication. Frame covers the interval between frame callbacks, including CPU and waits. There is no separate GPU duration. The movement case submits six logical positions through the bridge each update. Its separate observation interval changed from .126 / .170 / .232 to .119 / .179 / .213. The p95 increase of .009 ms remains worth monitoring. The first four-pair headless batch also had a moving fade p99 increase from 1.589 to 1.864. The six-pair rerun warmed movement as well as fades and retained every sample. That headless p99 fell from 2.534 to 2.107.

The detached-entry workload kept 6,144 target queries, 24,576 reverse-list visits, 6,144 actor publications and 24,576 material publications per measured trial. Session reads dropped from 137,472 to 13,440. All six pairs matched output state and final rendered image hashes. These inputs exercise visibility target selection only. They do not simulate a whole multiplayer area or measure all effect processing. The split case uses four one-surface models interleaved with three empty models. Steady-state scenarios exclude model creation, admission and terminal steps.

The [machine-readable report](fade-results-dec16.json) includes trial results, aggregate counts, paired wins, source and binary hashes, image digests and raw report hashes. `pair2` is the earlier four-pair batch. `pair3` is the six-pair batch above. The later first-visible-frame correction and any follow-up tint changes are outside these timings.

## Untimed lookup and highlight checks

The `lookupproof` pair starts with the measured `clockproof/after` implementation. Both copies use the same updated harness. The local manifest SHA256 is `8e4e7846161384a1889b463d69a596595b2617aa1360506c83a08635e48f25a1`. To stage another copy with the pinned local baseline, run `python -B tools/native_parity/visibility/stage_fade_pair.py <fresh_tag> --baseline clockproof` from the client directory. Staging collects no timings.

[The lookup check](fade_lookup_check.gd) counted 35 → 19 session reads and 51 → 35 object table reads in one steady update of 16 actors, both with and without the 64 opacity programs. The bridge reuses the current object table within a target query. A callback can replace the table or change perception before the next query. The effect selector keeps the winning priority and float word together, preserving the public metadata at the interface.

[The stream check](fade_stream_check.gd) bound the actual highlight listener to four models per actor and checked every model after each update. The following counts cover eight steady updates after three warmup updates.

| Workload | Session reads before → after | Grouped calls before → after | Grouped writes before → after | Material writes each side | Effect visits each side |
|---|---:|---:|---:|---:|---:|
| 16 actors with four attached effects each | 280 → 152 | 0 → 128 | 0 → 512 | 512 | 512 |
| 19 tinted actors | 328 → 176 | 0 → 152 | 0 → 608 | 608 | 0 |

[The observer check](fade_highlight_check.gd) compared the stream with scalar publication. The ordinary six-model sequence changed from six individual writes to one group. Adding an observer in the middle kept one individual write between two groups. Disconnecting the extra listener restored the full group.

The stream, observer, lookup and settlement tests passed 1,954 assertions before and 1,966 after with stronger checks enabled. Another 21 untimed suites passed 24,622 assertions on the staged candidate. The live selector check passed all 89 assertions against the executable oracle. The reader reproduced both saved version 3 summaries and rejected missing stream or attachment verification in version 4 format checks.

**Later measurement.** The [paired comparison](#lookup-and-highlight-comparison-on-december-16-2026) found a regression on both subscribed workloads. The grouping counts in this section describe the rejected experiment.

## Ground item visibility and retained code

These checks are **untimed**. The measured `lookupproof` trees predate the item changes. After removing the highlight experiment, 27 Godot suites passed 27,690 assertions against the working copy. The 16-actor highlight check observed 152 session reads over eight updates, down from 280 on the prior measured baseline. All 512 effect visits and 512 material writes remained. Highlighted models returned to individual publication. The 19 tinted actors used 176 reads, down from 328, and still made 608 material writes.

[The installed item code](item_position_oracle.py) ran in Unicorn against the executable identified in [the native review](../visibility-native-review.md#deferred-item-position-after-the-fade-visit). It used the actual item virtual table, area setter, dirty setter, fade and map code, two reveal setters and support probe ordering. The script supplies synthetic tiles, terrain hits, water flags, allocator results, an empty effect list, a fixed clock input, a zero facing vector and no scene wrapper. It starts at the visibility portion of item AI. It checks changed and unchanged areas, two writes before a visit, missing area on settled cases, then a clean visit. The [Godot comparison](fade_item_oracle_check.gd) passed 1,061 assertions across 66 cases. It checks the area result, a control item at the post-fade boundary, then the moved item's final status, desired status and opacity word. Of the 66 position visits, 50 called the two setters and 16 skipped both. Eight took no support pass, 42 took one and 16 took two. The [lifecycle check](fade_item_check.gd) added 51 assertions for coalescing, reentry, owner order, replacements, gates and teardown.

From `godot-client`, run `.cache/core-e-atlas-tools/python/python.exe -B tools/native_parity/visibility/item_position_oracle.py` with the local Unicorn package available. The generated `.cache/visibility-dec16/item-oracle.json` has SHA256 `5573400dab9ce8471339b2be4bf7ac5d7a50804d15403a4a94fab8c8405443a1`. Pass its absolute path as `--item-oracle=<path>` after the Godot argument separator to the headless comparison. Run `item_query_equivalence.py --exe <path-to-nwmain.exe>` for the independent boundary proof.

Seven transport tests, 12 raw delta checks and three self-contained ground-item checks passed. Two older checks require `backups/animations/local-network-renderer-v25.json` and `local-network-renderer-v28-diagnostics.json`, both missing here. No live inventory replay, rendered ground height or original-client timing is established by this evidence.

## Untimed scene clock and departure checks

The `clockproof` comparison pinned the initial visibility scripts and used archived copies of the earlier clock service and world owner. Its pair manifest SHA256 is `2a730dc572f3c30b9b2eb761f5f246882bb96466fbe45fd99c517e81b4019507`. All eight changed scripts in the staged after arm matched the working copy. The 35 sampled images matched the earlier rewrite arm, including the terminal visit with 64 attached programs. Both arms passed 5,718 assertions each.

| Check | Evidence | Result |
|---|---|---:|
| [PE clock call sequence](fade_clock_audit.py) | Original timer, target and renderer call order on the captured instruction paths | 3,365 cases |
| [Scene clock](fade_clock_check.gd) | Real session clock, fixed counter inputs, visibility update, stale phases, rollover and custom timer callbacks | 46 checks |
| [Order](fade_order_check.gd) | Prune an existing sorted list on small removal-only changes, rebuild on insertion or heavy shrink, preserve reentry order | 65 checks |
| [Departure](fade_departure_check.gd) | Hide before final opacity, expiry, reentrant return, replacement, retirement and duplicate frames | 47 checks |

Run `python -B tools/native_parity/visibility/fade_clock_audit.py` from the client directory against the existing PE observations. Their SHA256 is `f4a820510f697aaf22db9f5e7a87d7f0c40d15f7a43ea0bbf02914aa2bfbab72`. The three script tests use the existing client executable with `--headless --path godot-client --script res://tools/native_parity/visibility/<file>.gd` from the repository root. These checks are untimed. The rendering fixture uses its own fixed clock reader. Only the separate session-clock check exercises the primary clock service with explicit counter inputs.

## Saved evidence

### Offline replay limits

[The read-only input check](check_replay_inputs.py) verified two local timelines against their SHA256 manifests. Both had contiguous protocol serials and complete history. No frame included `snapshot_us`, `snapshot_words`, `primarySnapshot` or `nativeWorldTiming`.

| Input SHA256 prefix | Timeline rows | World updates | Clock events | Accepted lifecycle events | Snapshot candidates |
|---|---:|---:|---:|---:|---:|
| 6ce44bfe52a7 | 5,704 | 187 | 59 | 54 | 0 |
| ef8ac9f1cc55 | 643 | 68 | 55 | 51 | 0 |

The two offline launchers specify `--offline-replay=true`. [Clock setup](../../../systems/native_client_clock_runtime.gd) then returns before constructing the primary clock. [Visibility admission](../../../systems/native_render/native_scene_visibility_runtime.gd) requires a valid clock. Lifecycle events cannot supply a fade interval. Use these recordings for setup checks only. Neither replay was launched for the batch.

### Existing trace coverage

[The saved-window reader](../visibility_saved_report.py) found 89 reports. The busiest 240-frame window by alpha attempts averaged 1.043 ms of post-receive visibility and 16.47 attempted alpha writes per frame. Publication used .507 ms within that scope. Do not sum it with its parent or equate attempted writes with completed surfaces.

[The native review](../visibility-native-review.md) records 29 Tracy tables. In the original 1,766 settled frames, the entire client creature AI scope averaged .139164 ms, and the union of eligible client AI callers averaged .370716 ms. Neither establishes time spent on active actor fades. Native workload counts, matched per-fade boundaries, loading and live-area frame impact remain open. #530 has no parity verdict.

## Reproduction

The frozen source set, raw reports and private projects are local to `godot-client/.cache/visibility-dec16`. The starting worktree already differed from Git HEAD. Use the manifest hashes in the JSON to identify that state. From the client folder, run the report reader on an existing batch without launching the game.

```powershell
python -B tools/native_parity/visibility/fade_batch_report.py .cache/visibility-dec16/pair3/rendered --pairs 6
python -B tools/native_parity/visibility/fade_batch_report.py .cache/visibility-dec16/pair3/cpu --pairs 6
```

For a new approved batch use [stage_fade_pair.py](stage_fade_pair.py) with a fresh tag, then [run_fade_batch.ps1](run_fade_batch.ps1) with the same tag and an even trial count. The runner verifies both trees against current sources by default. Pass the original staging digest with `-ReceiptSha256` for an archived pair. Both routes verify the engine hash. Keep the same engine, kernel, authored states and output checks for both arms.
