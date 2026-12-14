# Shrew CPU and memory overhead

Measured December 14, 2026 on CachyOS x86-64 (Intel Core Ultra 5 250K Plus, 18 logical CPUs, Linux 7.3.6, Qt 6.12.1). The build was Shrew 0.2.2 at commit `4741e1d`, using the Qt offscreen platform and software renderer. Each page was opened on an otherwise idle desktop with the default settings and two-second sampling interval. Each of three runs had five seconds of warm-up and 30 seconds of measurement.

| Open page | Window CPU | Collector CPU | Combined CPU | Window RSS median | Highest sampled window RSS |
| --- | ---: | ---: | ---: | ---: | ---: |
| Overview | 4.00% | 0.53% | 4.53% | 101.4 MiB | 102.9 MiB |
| Processes | 1.60% | 0.77% | 2.37% | 112.5 MiB | 112.8 MiB |

CPU figures are medians across runs, expressed as a share of one logical CPU (the scale `top` uses). On this 18-CPU machine, the Overview's combined 4.53% is about 0.25% of the whole machine, and the Processes page's 2.37% is about 0.13%. Window and collector CPU are the deltas of the app’s own and reaped-child CPU counters in `/proc/PID/stat`, divided by elapsed wall time. RSS was sampled from `/proc/PID/statm` four times per second. RSS includes shared resident pages and excludes the memory of short-lived collectors. The animated Overview does more rendering work in this software-rendered test. Desktop compositor, hardware acceleration, process count, power mode and refresh interval can change the results.
