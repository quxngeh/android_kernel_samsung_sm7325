# a52sxq Follow-up Work — Status After Stock 5.4 Source + Live ADB Answers

The on-device/ROM-source answers in `audit/a52sxq-info-request.md` resolved every previously deferred design question. All answered items are now either implemented or explicitly confirmed as **no action needed**. Only post-flash validation remains.

## Applied fixes (commits after `9a4325935`)

- P0: WALT default boost; SM7325 WALT profile + `size_mismatch` init; BCL zones enabled; RPMh `CONTROL_TCS 1`; `pca9468` wake lock; `sec_nfc` wake locks + logger callback guard; `msm_geni_serial` `geni_wake`; thermal legacy CPU cdev names + shared sensor zones; PSCI s2idle-only + RTC-parent alarmtimer.
- P1: 5.4 perf compat for a52sxq (`TAOYAO_PERF_COMPAT` + DT include); legacy wake/interface Kconfig parity; forced 64K anon THP removed; debug/NFC/IPC logging trimmed; charging/power hot-path printk cleanup; MUIC/PDIC periodic debug register dumps stopped; UFS devfreq polling `<40 ms>`; ZRAM multi-compression enabled.
- Additional vendor compat: `QRTR_NS_EXTENDED_LIMITS`, `ION_LEGACY_SYSFS_STATS`, `UTS_QGKI_NETMGRD_COMPAT` enabled for `MACH_SAMSUNG_SM7325`.
- `sm5714_charger`: `chg_print_regmap()` gated behind the `debug_regmap` module parameter (default off).
- `qcom_stats`: legacy `/sys/kernel/debug/rpmh_stats -> qcom_stats` symlink added.
- UFS: boot auto-hibernate idle timer changed from 5 ms to stock 5.4's 10 ms; thermal no-mitigation restore also uses 10 ms.

## Answers from stock 5.4 source / ADB and decisions

1. **SM7325 LMH (`qcom,limits-dcvs`) — closed, no action.**
   - Stock 5.4 DT matches the 6.12 regulator-only node: no `llm-base-addr`, `osm-base-addr`, IRQs, or CPU `qcom,lmh-dcvs` phandles.
   - Hardware DCVSH is active in firmware: `dcvsh_freq_limit` = 1804800 (cpu0), 2400000 (cpu4), 2400000 (cpu7).
   - Leave `qcom,limits-dcvs` regulator-only; do NOT add phandles.

2. **RPMh `FAST_PATH_TCS` — closed, keep 0.**
   - Stock 5.4 `drv@2` uses `<ACTIVE_TCS 2>, <SLEEP_TCS 3>, <WAKE_TCS 3>, <CONTROL_TCS 0>` with `FAST_PATH_TCS 0` (same raw DT values on device).
   - Keep `FAST_PATH_TCS 0`.
   - **Verification needed:** stock 5.4 used `CONTROL_TCS 0`; 6.12 sets `<CONTROL_TCS 1>` so `rpmh_rsc_write_next_wakeup()` can program wakeups. Confirm clean RPMh boot/suspend behavior post-flash (no `rpmh`/`rsc`/`tcs` errors, suspend/resume stable). If 6.12 firmware unexpectedly rejects `CONTROL_TCS 1`, revisit this single cell.

3. **`system_sleep/stats` / `rpmh_stats` — closed, no `system_sleep/stats` implementation.**
   - ROM/vendor scans found zero references to `system_sleep`, `rpmh_stats`, or `qcom_stats` in `/vendor/etc`, `/vendor/bin`, `/system/etc`, `/system_ext/etc`, `/product/etc`, `/my_product/etc`, or strings of `thermal-engine`, `perf@2.2-service`, `libperfmgr`, `energy-awareness`.
   - `debugfs` is not mounted by default on Android 17 user builds.
   - Skip `/sys/kernel/debug/system_sleep/stats`; the harmless `rpmh_stats` symlink can remain.

4. **`sec_nfc` clk_req IRQ wake — closed, leave as-is.**
   - Wakeup stats showed `nfc_clk_wake_lock`: active=0, wake=0, expire=0, total_ms=0; the 76-minute leak was entirely `nfc_wake_lock` (fixed by `550c266a2`).
   - Leave `enable_irq_wake(clk_irq)` untouched so `CONFIG_ESE_COLDRESET`/DeepStby NFC wake continues to work.

5. **UFS AHIT — applied.**
   - Stock 5.4 default: `hba->ahit` timer=10, scale=3 (10 ms), `rpm-level=3`, `spm-level=3` (live 6.12 already has `rpm_lvl=3`, `spm_lvl=3`).
   - 6.12 now matches 10 ms boot default/thermal-restore; `qcom,devfreq_polling_ms=<40>` remains applied.
   - Post-flash: re-measure `hibern8_count` and `devfreq/trans_stat` if desired.

6. **GPU speed bin / throttling — closed, no DT change.**
   - Stock 5.4 `qcom,gpu-pwrlevels-2` speed-bin 117 is exactly 550/450/315 MHz.
   - Live device: `gpu_model = Adreno642Lv1`, available frequencies `550000000 450000000 315000000`, `max_gpuclk = 550000000`, `idle_timer = 58`, `bus_split = 1`; `cooling_device30` (`thermal-devfreq-0`, 0/2) present.
   - Leave GPU pwrlevels untouched.

7. **`bwmon_l3` / bus_dcvs — closed, keep `bwmon_l3` disabled.**
   - Stock 5.4 had `qcom,cpu-llcc-ddr-bw`, `qcom,cpu-cpu-llcc-bw`, `qcom,snoop-l3-bw`.
   - ColorOS `powerhint_a52sxq_612.json` directly drives native 6.12 `bus_dcvs/{DDR,LLCC}/boost_freq` and `bwmon-ddr`/`bwmon-llcc`; it does not use `bwmon_l3`.
   - Keep `bwmon_l3` disabled; post-flash verify `/sys/kernel/taoyao/perf_compat`.

8. **`sec_battery` sleep polling — closed, no change.**
   - Stock 5.4 DT polling matches 6.12 exactly (`polling_time = <10 30 30 30 3600>`, `polling_type = 1`).
   - Live wakeup stats: `sec-battery-monitor` active=1489, total_ms=90076 (90 s), max_ms=245 ms; not a drain source. The 84-minute hold was `pca9468-charger-monitor` (fixed).
   - Leave polling logic untouched.

9. **ZRAM / THP / MGLRU — closed, no further MM patch.**
   - Live pre-fix stats validated the THP problem: `hugepages-64kB/enabled=[always]`, `compact_stall=40235`, `compact_fail=17066`, `compact_free_scanned=585987225`, `pswpin=28380317`, `pswpout=49747070`, `pgmajfault=29061261`.
   - Live ZRAM: 4194300 KB, `comp_algorithm=[zstd]`, swappiness=100 (ROM init sets 130), `lru_gen=0x0003`, `min_ttl_ms=1000`; ROM `/vendor/etc/fstab.ramplus` uses `zramsize=50%`.
   - Dropping `thp_anon=64K:always` + enabling `ZRAM_MULTI_COMP` is sufficient; no further kernel MM tuning before post-flash measurements.

10. **ION 64K max order — closed, keep OFF.**
    - Stock 5.4 `ion_msm_system_heap.h` uses 64-bit `orders[] = {9, 4, 0}`, not `{4, 0}`.
    - Do NOT enable `ION_MSM_SYSTEM_HEAP_64K_MAX_ORDER`; keep `ION_LEGACY_SYSFS_STATS` only.

11. **`msm_geni_serial` BT UART — closed for now, verify post-flash.**
    - BT UART is `/dev/ttyHS0` (`99c000.qcom,qup_uart`), opened by `android.hardware.bluetooth@1.0-service-qti` (fd 8).
    - Idle: `runtime_status=suspended`, `control=auto`, `autosuspend_delay_ms=500`.
    - Leave geni fix as-is; re-check suspend `-EBUSY` post-flash.

12. **Alarmtimer `-16` — closed for now, verify post-flash.**
    - Live `alarmtimer.0.auto`: active=21, wake=21, expire=21, total_ms=44940, max_ms=2208; top system alarms are normal periodic alarms (`TIME_TICK`, `LINKPOWER_LOOP_ALARM`, `NETWORK_STATS_POLL`, `*job.delay*`).
    - Re-test after flashing `ALARMTIMER_RTC_DEV_WAKEUP` + `CONTROL_TCS 1`; no further kernel change until new logs.

## Remaining open item: post-flash validation only

Flash the new build (both Non-KSU and KSU+SUSFS as applicable) and run the verification block in `audit/a52sxq-info-request.md` section 13, plus:

- Confirm `CONTROL_TCS 1` boots cleanly (no RPMh/RSC/TCS errors; suspend/resume works).
- Confirm suspend `-EBUSY`/alarmtimer `-16` aborts are gone or reduced.
- Confirm `/sys/kernel/taoyao/perf_compat` = 1.
- Confirm `/proc/sys/walt/sched_boost` = 0 and energy-model costs are sane.
- Confirm BCL zones enabled, `thermal-cpufreq-N` cooling devices visible, and `msm_gpu` cooling device present.
- Confirm FOD (`fod_pressed`)/`/proc/touchpanel/*`, `sec-battery` Battery Health properties, SELinux Enforcing, and pstore/ramoops files remain intact.
- Confirm `qcom_stats`/`rpmh_stats` symlink works if debugfs is mounted manually (`mount -t debugfs none /sys/kernel/debug` in a root shell for diagnostics).
