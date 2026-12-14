# Shrew CPU and memory overhead

Measured December 14, 2026 on CachyOS x86-64 (Intel Core Ultra 5 250K Plus, 18 logical CPUs, Linux 7.3.6, Qt 6.12.1). The build was Shrew 0.2.2 at commit `4741e1d`, using the Qt offscreen platform and software renderer. Each page was opened on an otherwise idle desktop with the default settings and two-second sampling interval. Each of three runs had five seconds of warm-up and 30 seconds of measurement.

| Open page | Window<br>(% of one core) | Collectors<br>(% of one core) | Total<br>(% of one core) | Total<br>(% of whole 18-core CPU) | Window RSS median | Highest sampled window RSS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Overview | 4.00% | 0.53% | 4.53% | 0.25% | 101.4 MiB | 102.9 MiB |
| Processes | 1.60% | 0.77% | 2.37% | 0.13% | 112.5 MiB | 112.8 MiB |

CPU figures are medians across runs, shown two ways: as a percentage of one CPU core (the scale `top` and `htop` use, where 100% is one core fully busy) and as a percentage of the whole 18-core CPU (the scale most desktop system monitors show). This CPU has no hyperthreading, so each core is one logical CPU. Window and collector CPU are the deltas of the app’s own and reaped-child CPU counters in `/proc/PID/stat`, divided by elapsed wall time. RSS was sampled from `/proc/PID/statm` four times per second. RSS includes shared resident pages and excludes the memory of short-lived collectors. The animated Overview does more rendering work in this software-rendered test. Desktop compositor, hardware acceleration, process count, power mode and refresh interval can change the results.
