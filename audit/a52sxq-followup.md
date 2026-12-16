# a52sxq Follow-up Work (Deferred / Needs Hardware Docs or Runtime Measurements)

Items in the main audit that are too large, hardware-dependent, or risky to patch blindly are tracked here for another agent or on-device session.

## Applied fixes vs. remaining work

Applied as individual commits after the audit report:
- P0: WALT default boost; SM7325 WALT profile + `size_mismatch` init; BCL zones enabled; RPMh `CONTROL_TCS 1`; `pca9468` wake lock; `sec_nfc` wake locks (plus logger callback guard); `msm_geni_serial` `geni_wake`; thermal legacy CPU cdev names + shared sensor zones; PSCI s2idle-only + RTC-parent alarmtimer.
- P1: 5.4 perf compat for a52sxq (`TAOYAO_PERF_COMPAT` + DT include); legacy wake/interface Kconfig parity; forced 64K anon THP removed; debug/NFC/IPC logging trimmed; charging/power hot-path printk cleanup; MUIC/PDIC periodic debug register dumps stopped; UFS devfreq polling relaxed; ZRAM multi-compression enabled.
- Additional vendor compat applied: `QRTR_NS_EXTENDED_LIMITS`, `ION_LEGACY_SYSFS_STATS`, and `UTS_QGKI_NETMGRD_COMPAT` extended to `MACH_SAMSUNG_SM7325`.
- `sm5714_charger` periodic health/monitor register dumps are gated behind the `debug_regmap` module parameter (default off), so the `chg_print_regmap()` I2C read overhead is no longer paid on every health/monitor call.
- `qcom_stats` now creates `/sys/kernel/debug/rpmh_stats -> qcom_stats` for legacy stat paths.

See `audit/a52sxq-info-request.md` for the exact ADB commands and ROM-source questions needed from the on-device/ROM agent to resolve the remaining deferred items.

KSU+SUSFS build note: `drivers/kernelsu/Kconfig` defaults `CONFIG_KSU_SUSFS_ENABLE_LOG=y` when `CONFIG_KSU_SUSFS` is enabled, and KernelSU's build script enables SUSFS after the board defconfig is loaded. The `# CONFIG_KSU_SUSFS_ENABLE_LOG is not set` line in `a52sxq_defconfig` covers the plain/non-SUSFS config. For the KSU+SUSFS flavor, also pass `-d CONFIG_KSU_SUSFS_ENABLE_LOG` to `scripts/config` (or disable logging in the KSU build fragment) before the final `olddefconfig`.

## 1. SM7325 LMH (`qcom,limits-dcvs`) integration
- **Files:** `arch/arm64/boot/dts/vendor/qcom/yupik-thermal.dtsi:294-301`, `drivers/thermal/qcom/msm_lmh_dcvs.c:311-338`, CPU nodes in `yupik.dtsi`.
- **Why deferred:** CPU nodes have no `qcom,lmh-dcvs` phandles, and the DT `limits-dcvs` node only has isens supplies/settings. `msm_lmh_dcvs.c` probe, when given a phandle match, requires `llm-base-addr`, `osm-base-addr`, and an IRQ (`of_get_address(dn, 0/1)`, `of_irq_get(..., 0)`). Adding phandles without correct SM7325 registers/interrupts makes probe fail instead of early-returning.
- **Needed:** SM7325/yupik LMH register base addresses, interrupt number(s), sensor naming, and whether firmware already applies LMH in hardware. Add label + complete node properties + CPU phandles, then verify cooling devices and `lmh_freq_limit`.
- **Verify:** `find /sys/devices -name 'lmh_freq_limit' -o -name 'limits_sensor*'`, `cat /sys/devices/platform/soc/*.cpufreq/hw/dcvsh_freq_limit`, `dmesg | grep -iE 'limits_dcvs|lmh|isens'`.

## 2. RPMh `FAST_PATH_TCS` enablement
- **Files:** `arch/arm64/boot/dts/vendor/qcom/yupik.dtsi:2008-2009`, `drivers/soc/qcom/rpmh-rsc.c:1069,1133,1425,1462`.
- **Why deferred:** `CONTROL_TCS 1` is the safe required fix and is applied. Whether SM7325 firmware allocates fast-path TCS (upstream/taoyao value, typically 2) needs firmware/TCS map confirmation. A wrong count can corrupt RPMh TCS slots or cause fast-path failures.
- **Needed:** compare against SM7325 firmware/yupik downstream `qcom,tcs-config`, test `FAST_PATH_TCS 2` with heavy RPMh voting and suspend/resume stress, check `rpmh_rsc_init_fast_path` errors.
- **Verify:** `dmesg | grep -iE 'rpmh|fast.?path|tcs'`; `qcom_stats` sleep counters; suspend/resume stress test.

## 3. `qcom_stats` legacy debugfs aliases (`rpmh_stats`, `system_sleep/stats`)
- **Files:** `drivers/soc/qcom/qcom_stats.c:187-220,230-261`.
- **Applied:** `/sys/kernel/debug/rpmh_stats -> qcom_stats` symlink is now created/cleaned up by the driver.
- **Still deferred:** `/sys/kernel/debug/system_sleep/stats` format/content depends on the vendor consumer. Real 6.12 output is `/sys/kernel/debug/qcom_stats/{modem,adsp,adsp_island,cdsp,apss,aosd,cxsd,ddr}`.
- **Needed:** identify ColorOS/vendor scripts that read `system_sleep/stats` and capture expected format (see `audit/a52sxq-info-request.md` section 3), then add a debugfs file in `qcom_stats_probe()` without changing real files.
- **Verify:** `ls -l /sys/kernel/debug/qcom_stats/ /sys/kernel/debug/rpmh_stats`, inspect `system_sleep/stats`, run vendor diagnostic script if available.

## 4. `sec_nfc` clk_req wake IRQ mode gating
- **Files:** `techpack/nfc/sec_nfc/sec_nfc.c:544-578,1043-1057,1407-1429`, `a52sxq-nfc.dtsi:29-30`.
- **Why deferred:** Applied fixes bound `nfc_wake_lock`/`nfc_clk_wake_lock`, release on clk enable failure, and release stale locks on suspend. Permanently armed `enable_irq_wake(pdata->clk_irq)` at probe is required for NFC CLK_REQ wake from sleep; gating it by NFC mode risks breaking NFC wake/ESE transport. In particular, with `CONFIG_ESE_COLDRESET` the `SEC_NFC_MODE_OFF` path keeps VEN powered in DeepStby (`sec_nfc_set_mode()` lines 731-748), so the chip may still assert clk_req while userspace considers NFC "off".
- **Needed:** trace NFC HAL ioctl/mode transitions (`SEC_NFC_SLEEP`, `SEC_NFC_WAKEUP`, `SEC_NFC_SET_NPT_MODE`) and check whether clk_req wake should be disabled while NFC is in full power-off, enabled only in NFC on/NPT mode. Test NFC tag read, screen-off NFC, and ESE transactions.
- **Verify:** `wakeup_sources`, `dmesg | grep -i nfc`, NFC/ESE functional tests.

## 5. UFS auto-hibernate timer (AHIT) tuning
- **Files:** `drivers/ufs/host/ufs-qcom.c:2565` (`hba->ahit` default 5 ms/scale 3), `3495/3513` (`5000`/`1000` us dynamic values), `a52sxq-storage.dtsi`.
- **Why deferred:** Applied fix only sets `qcom,devfreq_polling_ms = <40>` (driver-parsed). AHIT is hardcoded; changing it requires adding a DT parse path and verifying storage latency/power. Do not lower/raise blindly because hibern8 transitions affect both power and I/O latency.
- **Needed:** collect `hibern8_count`, `hibern8_exit_cnt`, `devfreq/trans_stat`, storage latency and standby current before/after; if beneficial, add a DT property (e.g. `qcom,ahit-timer-us`) and parse it before `ufshcd_auto_hibern8_update`, or tune via existing sysfs/debugfs.
- **Verify:** `/sys/class/ufs/*`, `ufshcd` debugfs, `dmesg | grep -i ufshcd`, storage benchmark.

## 6. GPU thermal/speed-bin verification and tuning
- **Files:** `arch/arm64/boot/dts/vendor/qcom/gpu/yupik-gpu-pwrlevels.dtsi`, `gpu/yupik-gpu.dtsi`, `techpack/graphics/adreno_sysfs.c`, `adreno_a6xx.c:1311-1361`.
- **Why deferred:** `/sys/class/kgsl/kgsl-3d0/throttling` is an A5xx/A540 LM knob and does not reflect A642L/A6xx throttling. Speed-bin 117 has max 550 MHz; actual bin comes from fuse/nvmem. DT pwrlevel changes affect thermal/performance stability and should not be made without knowing actual bin.
- **Needed:** read `gpu_model`, `gpu_available_frequencies`, max_gpuclk, actual speed bin on target a52sxq units (LPDDR4X vs LPDDR5 may matter for DDR bus OPPs), inspect `msm_gpu` cooling device state under load; verify A6xx `bcl_enabled`/`lm_enabled` counters.
- **Verify:** commands in main report P2-2.

## 7. `bwmon_l3` / memlat / bandwidth topology on a52sxq
- **Files:** `yupik-hlos.dtsi:16` (`&bwmon_l3 { status = "disabled"; }`), `yupik.dtsi:1664-1940`, `taoyao_perf_compat.c`, `drivers/soc/qcom/dcvs/bwmon.c`, `memlat.c`.
- **Why deferred:** After enabling `TAOYAO_PERF_COMPAT` for a52sxq, verify legacy LLCC/DDR devfreq nodes are fully ready (`perf_compat=1`) and whether `bwmon_l3` should stay disabled. Enabling it could duplicate L3 votes or conflict with bus_dcvs topology.
- **Needed:** check devfreq nodes, `bwmon` debugfs, bus_dcvs voters, and L3 floor behavior under PowerHAL `sched_boost` writes. Compare taoyao vs a52sxq.
- **Verify:** `ls /sys/class/devfreq/`, `cat /sys/kernel/taoyao/perf_compat`, debugfs `qcom_bwmon`, `dmesg | grep -iE 'bwmon|memlat|bus_dcvs'`.

## 8. `sec_battery` sleep polling/charging runtime validation
- **Files:** `arch/arm64/boot/dts/vendor/qcom/a52sxq-power.dtsi:32,35`, `drivers/power/supply/samsung/sec_battery.c:3270-3299,8439-8447,8486`.
- **Why deferred:** Static inspection indicates ALARM polling (10 s active, 30 s charging/discharging, 3600 s sleep) and `wc_enable=true`/`d2d_auth=NONE` should permit 3600 s sleep. Frequent wakeups observed may come from UART/NFC/pca/alarmtimer instead. No patch needed until runtime proof.
- **Needed:** on battery with screen off for 30-60 min, capture `wakeup_sources` and `suspend_stats`, confirm `sec-battery-monitor` wakeup cadence; if still frequent, inspect why `polling_in_sleep`/`polling_time` forces shorter interval (e.g., `battery->status`, `wc_enable`, `d2d_auth` changes, charger events).

## 9. ZRAM/THP/MGLRU empirical memory-pressure tuning
- **Files:** `arch/arm64/configs/a52sxq_defconfig:176-181,378-385`, `yupik-hlos.dtsi` (THP removed by applied patch).
- **Why deferred:** Applied fixes remove forced 64K anon THP and enable `ZRAM_MULTI_COMP`. Further tuning (LZ4 vs zstd recompression policy, swappiness, MGLRU min_ttl) should be data-driven under ColorOS 17 memory pressure.
- **Verify:** `zram0` `comp_algorithm`, `mm_stat`, `/proc/swaps`, `vmstat` pswpin/pswpout, `thp_fault_alloc/split`, app launch/jank and standby drain measurements.

## 10. Remaining additional 5.4 vendor compatibility options
- **Applied:** `QRTR_NS_EXTENDED_LIMITS` (`net/qrtr/Kconfig`), `ION_LEGACY_SYSFS_STATS` (`drivers/staging/android/ion/Kconfig`), and `UTS_QGKI_NETMGRD_COMPAT` (`init/Kconfig`) now also enable for `MACH_SAMSUNG_SM7325`.
- **Still deferred:** `ION_MSM_SYSTEM_HEAP_64K_MAX_ORDER` changes the system-heap page-pool orders from `{9,4,0}` to `{4,0}`; enable only after measuring ION allocation behavior/performance on a52sxq. Xiaomi-specific interfaces (`MI_THERMAL_*`, `MI_MEMORY_SYSFS`, `DEBUG_POWER_MI`, Xiaomi HID/techpack defaults) are deliberately not enabled for Samsung. Compare against Samsung vendor `post_boot`/userspace consumers before adding anything else gated on `MACH_XIAOMI_TAOYAO`.

## 11. `sm5714_charger` regmap dump on every health/monitor call (fixed)
- **Files:** `drivers/power/supply/samsung/sm5714_charger.c`.
- **Status:** Fixed. `chg_print_regmap()` is gated behind a `debug_regmap` module parameter (default off), so the periodic health/monitor path no longer performs 32+17 I2C register reads unless explicitly enabled for debugging.

## 12. `msm_geni_serial` `sys_suspend` `-EBUSY` policy
- **Files:** `drivers/tty/serial/msm_geni_serial.c:7048-7062`, `1836-1868`.
- **Why deferred:** Applied fix releases `geni_wake` on runtime-suspend error paths, eliminating kernel wake-lock leaks. The remaining `sys_suspend()` `-EBUSY` when an active runtime-PM vote exists (`ioctl_count`/`usage_count`) is a design choice shared with vendor BT HAL. If wakeups still abort suspend after fixes, identify which userspace actor holds `vote_clock_on` (`ioctl_count`, `usage_count` via sysfs) and fix HAL callers; do not silently drop active votes while UART data transfer may be in progress unless you add safe quiescing.
- **Verify:** `dmesg | grep 'Active runtime-PM vote'`; `/sys/class/tty/ttyHS*/device/power/{runtime_status,usage_count}`.

## 13. Alarmtimer short-alarm suspend aborts (`-16`)
- **Files:** `kernel/time/alarmtimer.c:264-333`, `kernel/time/Kconfig:12-13`.
- **Why deferred:** Applied fix enables `ALARMTIMER_RTC_DEV_WAKEUP` for `MACH_SAMSUNG_SM7325`, aligning the wakeup source and avoiding the standalone platform-device path. If `alarmtimer ... -16` aborts still appear, find the userspace owner arming <2 s alarms (likely BT/NFC/vendor timers) via `dmesg`/timer tracing; kernel cannot avoid this short-alarm `-EBUSY` logic without changing alarm semantics.
- **Verify:** `cat /sys/power/suspend_stats`, `dmesg | grep -iE 'alarmtimer|suspend.*-16'`.

## 14. Full build + on-device validation before fork/push
- Build both Non-KSU and KSU+SUSFS flavors with the updated defconfig/DT/Kconfig.
- Ensure no pre-existing KSU/SUSFS changes were accidentally staged into audit commits; review `git log --stat` and `git diff` before pushing.
- Run all verification commands from the main report, especially FOD (`fod_pressed`), `/proc/touchpanel/*`, `sec-battery` Battery Health props, `getenforce` = Enforcing, and pstore/ramoops files.
- Confirm `CONFIG_KSU_SUSFS_ENABLE_LOG` stays off in both flavors (may require explicit `# CONFIG_KSU_SUSFS_ENABLE_LOG is not set` in the KSU build fragment in addition to a52sxq_defconfig).
