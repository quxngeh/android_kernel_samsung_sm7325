# Samsung SM-A528B (`a52sxq`, SM7325/yupik) 6.12.96 Custom Kernel Audit

**Scope:** battery consumption, suspend/deep-sleep, thermal/BCL, scheduler/DVFS, debug overhead, and msm-5.4 vendor compatibility.  
**Config basis:** actual built `out/.config` (matches on-device `/proc/config.gz`), cross-checked against `arch/arm64/configs/a52sxq_defconfig` and the `taoyao` reference port.  
**Note:** This report is the pre-fix audit. Applied fixes are tracked in git history; unresolved/large items are in `audit/a52sxq-followup.md`.

---

## Priority Summary

| Priority | ID | Finding | Primary location |
|---|---|---|---|
| P0 | P0-1 | WALT forces `FULL_THROTTLE_BOOST` at boot; legacy `sched_boost` path mismatch | `kernel/sched/walt/boost.c:349-352`, `kernel/sched/walt/sysctl.c:2480` |
| P0 | P0-2 | BCL level zones disabled in DT; BCL IRQ/cooling mitigation off | `arch/arm64/boot/dts/vendor/qcom/a52sxq-thermal.dtsi:203-279` |
| P0 | P0-3 | RPMh `CONTROL_TCS 0` and `FAST_PATH_TCS 0` disable next-wakeup programming | `arch/arm64/boot/dts/vendor/qcom/yupik.dtsi:2005-2009` |
| P0 | P0-4 | `pca9468` monitor wake lock can leak indefinitely | `drivers/power/supply/samsung/pca9468_charger.c:3512,997-1015` |
| P0 | P0-5 | `sec_nfc` indefinite wake locks / clk_req wake / suspend does not release | `techpack/nfc/sec_nfc/sec_nfc.c:916-926,558-569,1043-1057,1420-1428` |
| P0 | P0-6 | `msm_geni_serial` `geni_wake` leak on error paths; active vote aborts suspend | `drivers/tty/serial/msm_geni_serial.c:6350,6915,6955-6956,6978-6984,7053-7062` |
| P0 | P0-7 | Thermal CPU cooling device uses 6.12 name `cpufreq-cpuN`, not 5.4 `thermal-cpufreq-N`; `thermal-governor` DT parsing gated | `drivers/thermal/cpufreq_cooling.c:592-596`, `drivers/thermal/thermal_of.c:250-252` |
| P0 | P0-8 | `ARM_PSCI_S2IDLE_ONLY` and `ALARMTIMER_RTC_DEV_WAKEUP` taoyao-only | `drivers/firmware/psci/Kconfig:5-6`, `kernel/time/Kconfig:12-13` |
| P1 | P1-1 | WALT lacks `SM7325` config branch; generic defaults; uninitialized `size_mismatch` | `kernel/sched/walt/walt_config.c:26-155,377-470`, `walt_cfs.c:16-33` |
| P1 | P1-2 | 5.4 perf compatibility layer (`sched_*` sysctls + `bw_hwmon` devfreq) is taoyao-only | `drivers/soc/qcom/dcvs/Kconfig`, `taoyao_perf_compat.c`, `taoyao-perf-compat.dtsi` |
| P1 | P1-3 | `limits-dcvs` has no CPU `qcom,lmh-dcvs` phandles; LMH cooling not initialized | `yupik-thermal.dtsi:294-301`, `msm_lmh_dcvs.c:311-338` |
| P1 | P1-4 | Legacy wake-source/interface compatibility Kconfigs taoyao-only | multiple Kconfigs (see P1-4) |
| P1 | P1-5 | Boot cmdline forces 64K anonymous THP `always` on 6 GB device | `arch/arm64/boot/dts/vendor/qcom/yupik-hlos.dtsi:12` |
| P1 | P1-6 | Debug/logging overhead enabled in built config | `out/.config`, `fs/susfs.c:39`, `drivers/kernelsu/Kconfig:204-209` |
| P1 | P1-7 | Charging/power hot-path `pr_info` spam and periodic MUIC/PDIC debug register reads | `pca9468_charger.c`, `sm5714_charger.c`, `sm5714_fuelgauge.c`, `sec_battery.c`, `sm5714-muic.c`, `sm5714_typec.c`, `sm5714-muic-pdic.c` |
| P1 | P1-8 | UFS devfreq polling interval at aggressive default (5 ms) | `ufs-qcom.c:5259-5264`, `a52sxq-storage.dtsi:26` |
| P1 | P1-9 | ZRAM multi-compression not enabled | `arch/arm64/configs/a52sxq_defconfig:378-385` |
| P2 | P2-1 | `qcom_stats` debugfs exposes only `qcom_stats/`, not 5.4 `rpmh_stats`/`system_sleep` paths | `qcom_stats.c:211-214,230-261` |
| P2 | P2-2 | GPU `throttling` sysfs is A5xx LM knob; A642L/A6xx throttling verified via A6xx counters/cooling devices | `techpack/graphics/adreno_sysfs.c:356-460`, `adreno_a6xx.c:1311-1361` |
| P2 | P2-3 | MGLRU `0x0003` is expected on arm64; `bwmon_l3` disable and GPU speed bin require runtime verification | `yupik-hlos.dtsi:16`, `yupik.dtsi:1916-1940`, `gpu/yupik-gpu-pwrlevels.dtsi` |

---

## P0 Findings

### P0-1 — WALT forces `FULL_THROTTLE_BOOST` at boot

**Location:** `kernel/sched/walt/boost.c:349-352`, real sysctl path `/proc/sys/walt/sched_boost` at `kernel/sched/walt/sysctl.c:2480`.

**Root cause:** `walt_boost_init()` calls `sched_set_boost(FULL_THROTTLE_BOOST)`. SM7325 vendor scripts commonly write the 5.4 path `/proc/sys/kernel/sched_boost`, which does not exist for WALT on 6.12, so the forced boost is never undone.

**Impact:** higher CPU residency/frequency, earlier thermal load, BCL pressure, idle battery drain.

**Minimal patch:**
```diff
--- a/kernel/sched/walt/boost.c
+++ b/kernel/sched/walt/boost.c
@@ -349,5 +349,5 @@ void walt_boost_init(void)
 {
-	/* force call the callbacks for default boost */
-	sched_set_boost(FULL_THROTTLE_BOOST);
+	/* default to unboosted; PowerHAL/WALT sysfs owns runtime boost */
+	sched_set_boost(NO_BOOST);
 }
```

**Verify:** `cat /proc/sys/walt/sched_boost` should be `0` after boot.

**Non-breakage:** does not touch `/proc/touchpanel/*`, Egis FOD/`fod_pressed`, `sec-battery`, SELinux, or pstore/ramoops; runtime WALT sysctl still works.

---

### P0-2 — BCL level zones disabled in DT

**Location:** `arch/arm64/boot/dts/vendor/qcom/a52sxq-thermal.dtsi:203-279` (`disable-thermal-zone;` at lines 205, 247, 270); `drivers/thermal/qcom/bcl_pmic5.c:521-538,553-578`.

**Root cause:** 6.12 `bcl_pmic5` emulates 5.4 `disable-thermal-zone` by disabling the zones and masking level interrupts. The cooling maps in DT (CPU4-7 pause, CDSP, modem, GPU) never activate.

**Impact:** no PMIC hardware BCL current/voltage mitigation under charging/gaming; higher peak battery skin temperature and health wear.

**Minimal patch:** remove `disable-thermal-zone;` from `pm8350c-bcl-lvl0`, `pm8350c-bcl-lvl1`, `pm8350c-bcl-lvl2`.

**Verify:** thermal zones show `mode=enabled` for `pm8350c-bcl-lvl*`; cooling device states move under load/charging.

**Non-breakage:** reuses existing DT cooling maps; no touch/FOD, `sec-battery`, SELinux, or pstore side effects.

---

### P0-3 — RPMh `CONTROL_TCS`/`FAST_PATH_TCS` zeroed

**Location:** `arch/arm64/boot/dts/vendor/qcom/yupik.dtsi:2001-2010`; `drivers/soc/qcom/rpmh-rsc.c:1149-1156`.

**Root cause:** `qcom,tcs-config` has `<CONTROL_TCS 0>, <FAST_PATH_TCS 0>`. `rpmh_rsc_write_next_wakeup()` returns early when `CONTROL_TCS` count is zero, so RPMh next-wakeup programming is skipped. Upstream `sc7180.dtsi`/`sc7280.dtsi` use `CONTROL_TCS 1`.

**Impact:** unstable deep-sleep wake timing, repeated suspend failures, higher sleep power.

**Minimal patch:** set `<CONTROL_TCS 1>` (keep `FAST_PATH_TCS 0` unless firmware confirms fast-path TCS support).

**Verify:** `dmesg | grep -iE 'rpmh|rsc|tcs'`; inspect `qcom_stats/aosd|cxsd|ddr`, `/sys/power/suspend_stats`.

**Non-breakage:** DT-only RPMh resource config; no touch/FOD, `sec-battery`, SELinux, or pstore impact.

---

### P0-4 — `pca9468` monitor wake lock imbalance

**Location:** `drivers/power/supply/samsung/pca9468_charger.c:3512` (`__pm_stay_awake`), `997-1015` (`pca9468_stop_charging()` conditional relax), `4924` (wake source registration).

**Root cause:** `pca9468_start_direct_charging()` takes an unconditional stay-awake before many steps that can fail; stop only relaxes inside a state guard. Failure/state desync leaves a permanent `pca9468-charger-monitor` wake lock.

**Minimal patch:** replace indefinite stay-awake with bounded `__pm_wakeup_event(pca9468->monitor_ws, 30000);` and move `__pm_relax(pca9468->monitor_ws)` outside the state guard in `pca9468_stop_charging()` so all stop paths clear it.

**Verify:** `cat /sys/kernel/debug/wakeup_sources | grep pca9468`; check `/sys/power/suspend_stats`.

**Non-breakage:** only wake-lock lifetime; `sec-battery` charging/Battery Health properties unchanged.

---

### P0-5 — `sec_nfc` wake locks and clk_req

**Location:** `techpack/nfc/sec_nfc/sec_nfc.c:916-926` (indefinite `nfc_wake_lock` on `SEC_NFC_WAKEUP`), `558-569` (`nfc_clk_wake_lock` held while clk_req high, error path returns with lock held), `1043-1057` (suspend does not release), `1420-1428` (`enable_irq_wake` on clk_req). DT: `arch/arm64/boot/dts/vendor/qcom/a52sxq-nfc.dtsi:29-30`.

**Root cause:** non-timeout userspace wake lock never released if HAL skips sleep; clk wake lock can stick; suspend callback leaves both held.

**Minimal patch:** bound `SEC_NFC_WAKEUP` and clk path with timeouts, release clk lock on `clk_prepare_enable` error, and release stale locks in `sec_nfc_suspend()`. Preserve `enable_irq_wake(clk_irq)` for NFC wake unless mode gating is implemented.

**Verify:** `cat /sys/kernel/debug/wakeup_sources | grep -E 'nfc_wake|nfc_clk'`; test NFC on/off/tag read.

**Non-breakage:** NFC/ESE modes preserved; no touch/FOD, `sec-battery`, SELinux, or pstore impact.

---

### P0-6 — `msm_geni_serial` wake lock leak / suspend abort

**Location:** `drivers/tty/serial/msm_geni_serial.c:6350-6351`, `6915`, `6955-6956`, `6802-6838` (wait transfer `-EBUSY` paths), `6846-6856` (stop rx fail), `6859-6863` (GSI timeout direct return), `6886-6896` (stop_rx busy), `6903-6907` (resources_off fail), `7053-7062` (`sys_suspend` `-EBUSY` on active runtime-PM vote).

**Root cause:** runtime resume always takes `geni_wake`; runtime suspend relaxes it only after `resources_off` succeeds. Several error returns leave it held. `sys_suspend` returns `-EBUSY` whenever UART has an active runtime-PM vote.

**Minimal patch:** relax `geni_wake` on every runtime-suspend failure exit after the clock-off point (and before returning `-ETIMEDOUT`/`-EBUSY`), so the stay-awake vote is always paired with resume. Keep console/Bluetooth behavior unchanged.

**Verify:** `cat /sys/kernel/debug/wakeup_sources | grep -E 'geni|99c000|uart'`; `/sys/class/tty/ttyHS*/device/power/runtime_status`; `dmesg | grep -iE 'geni|Active runtime-PM vote'`.

**Non-breakage:** UART/Bluetooth/console data paths unchanged; no touch/FOD, `sec-battery`, SELinux, or pstore impact.

---

### P0-7 — Thermal legacy CPU cooling-device names and `thermal-governor` parsing

**Location:** `drivers/thermal/cpufreq_cooling.c:592-596`; `drivers/thermal/Kconfig:502-506`; `drivers/thermal/thermal_of.c:250-252,363-946`.

**Root cause:** Without `CONFIG_THERMAL_CPUFREQ_LEGACY_CDEV_NAME`, cpufreq cooling devices are named `cpufreq-cpuN`, not 5.4 `thermal-cpufreq-N`. Without `CONFIG_THERMAL_OF_SHARED_SENSOR_ZONES`, `thermal-governor` DT property is ignored and secondary `*-usr` zones sharing TSENS sensors are not grouped.

**Impact:** vendor thermal-engine throttling lookups fail; `thermal-governor = "step_wise"` etc. ignored; thermal mitigation less effective.

**Minimal patch:** enable both Kconfigs for `MACH_SAMSUNG_SM7325`:
```diff
--- a/drivers/thermal/Kconfig
+++ b/drivers/thermal/Kconfig
@@ -502,7 +502,7 @@ config THERMAL_CPUFREQ_LEGACY_CDEV_NAME
-	def_bool MACH_XIAOMI_TAOYAO
+	def_bool MACH_XIAOMI_TAOYAO || MACH_SAMSUNG_SM7325
 
 config THERMAL_OF_SHARED_SENSOR_ZONES
-	def_bool MACH_XIAOMI_TAOYAO
+	def_bool MACH_XIAOMI_TAOYAO || MACH_SAMSUNG_SM7325
```

**Verify:** cooling device types show `thermal-cpufreq-N`; thermal zones show expected `policy` from DT `thermal-governor`.

**Non-breakage:** no trip/sensor changes; no touch/FOD, `sec-battery`, SELinux, or pstore impact.

---

### P0-8 — `ARM_PSCI_S2IDLE_ONLY` and `ALARMTIMER_RTC_DEV_WAKEUP` taoyao-only

**Location:** `drivers/firmware/psci/Kconfig:5-6`, `drivers/firmware/psci/psci.c:556-576`; `kernel/time/Kconfig:12-13`, `kernel/time/alarmtimer.c:66-76,102-122,256-333`.

**Root cause:** `yupik-hlos.dtsi` sets `mem_sleep_default=s2idle`, but PSCI `SYSTEM_SUSPEND` still registers if firmware reports support; SM7325 s2idle-only is documented in `psci.c:563-566`. Without RTC parent wakeup, alarmtimer uses its own platform-device wakeup source and can abort suspend with `-EBUSY` when next alarm <2 s (`alarmtimer.c:305-308`).

**Minimal patch:** enable both for `MACH_SAMSUNG_SM7325` in Kconfig.

**Verify:** `cat /sys/power/mem_sleep` shows only `[s2idle]`; `suspend_stats.last_failed_dev` no longer shows `alarmtimer` `-16`.

**Non-breakage:** no touch/FOD, `sec-battery`, SELinux, or pstore impact.

---

## P1 Findings

### P1-1 — WALT lacks `SM7325` config branch; uninitialized `size_mismatch`

**Location:** `kernel/sched/walt/walt_config.c:26-155,377-470`; `kernel/sched/walt/walt_cfs.c:16-33`.

**Root cause:** `socinfo_get_id_string()` returns `"SM7325"` (`drivers/soc/qcom/socinfo.c:27,733`), but `walt_config()` has no SM7325 branch. Generic defaults enable aggressive conservative boost/uclamp/per-task/colocation/pipeline/thermal-halt features. `early_walt_config()` has no SM7325 table (uses EM costs via `size_mismatch`). `bool size_mismatch` is uninitialized when `nr_perf_states <= soc_cluster_freq_table_size[id]`.

**Minimal patch:** initialize `bool size_mismatch = false;` in `create_freq_to_cost_pd()`, and add an explicit SM7325 branch in `walt_config()` matching conservative battery-friendly settings (see applied commit).

**Verify:** `/proc/sys/walt/*` thresholds/features; `/sys/kernel/debug/energy_model/*/*`; dmesg WALT messages.

**Non-breakage:** no touch/FOD, `sec-battery`, SELinux, or pstore impact.

---

### P1-2 — 5.4 perf compatibility layer taoyao-only

**Location:** `drivers/soc/qcom/dcvs/Kconfig` (`TAOYAO_PERF_COMPAT` depends on `MACH_XIAOMI_TAOYAO`), `drivers/soc/qcom/dcvs/taoyao_perf_compat.c`, `arch/arm64/boot/dts/vendor/qcom/taoyao-perf-compat.dtsi` (included only by `taoyao-sm7325.dtsi:13`).

**Root cause:** legacy `/proc/sys/kernel/sched_*` nodes and `qcom,cpu-cpu-llcc-bw` / `qcom,cpu-llcc-ddr-bw` devfreq nodes with `bw_hwmon` sysfs are absent on a52sxq.

**Impact:** vendor PowerHAL bandwidth/boost writes fail or hit missing paths; compounds P0-1.

**Minimal patch:** extend Kconfig depends to `MACH_SAMSUNG_SM7325`, include `taoyao-perf-compat.dtsi` from `a52sxq-sm7325.dtsi`, enable `CONFIG_TAOYAO_PERF_COMPAT=y` for a52sxq. `tpc_sched_boost` is separate from WALT boost; P0-1 fixes WALT independently.

**Verify:** legacy `/proc/sys/kernel/sched_boost` + devfreq nodes exist; `/sys/kernel/taoyao/perf_compat` is `1`.

**Non-breakage:** additive compatibility nodes; no touch/FOD, `sec-battery`, SELinux, or pstore impact.

---

### P1-3 — LMH `limits-dcvs` has no CPU phandles

**Location:** `arch/arm64/boot/dts/vendor/qcom/yupik-thermal.dtsi:294-301`, `drivers/thermal/qcom/msm_lmh_dcvs.c:311-338`, CPU nodes in `yupik.dtsi:72-230`.

**Root cause:** no CPU node has `qcom,lmh-dcvs = <&limits_dcvs>`, so probe only initializes isens regulators and returns early. Also the DT node lacks the `llm-base-addr`/`osm-base-addr` and IRQ properties required if phandles are added; enabling a broken phandle causes probe failure.

**Status:** deferred to `audit/a52sxq-followup.md` pending SM7325 LMH register/IRQ documentation or firmware verification.

**Verify:** `find /sys/devices -name 'lmh_freq_limit' -o -name 'limits_sensor*'`; `dcvsh_freq_limit` under cpufreq_hw.

---

### P1-4 — Legacy wake-source/interface compatibility options taoyao-only

**Location:**
- `drivers/thermal/qcom/Kconfig:2-3` (`QCOM_TSENS_NO_WAKEUP_SOURCE`)
- `drivers/soc/qcom/Kconfig:585-589` (`QCOM_FSA4480_NO_WAKEUP`, `QCOM_WDT_SKIP_SUSPENDED_PANIC_BITE`)
- `drivers/power/reset/Kconfig:346-347` (`POWER_RESET_QCOM_PON_PARENT_WAKEUP`)
- `drivers/remoteproc/Kconfig:390-394` (`QCOM_SYSMON_QUIET_LEGACY_RETRY`, `QCOM_MSM_SUBSYS_WPSS_PARENT_WAKEUP`)
- `drivers/usb/dwc3/Kconfig:201-202` (`USB_DWC3_MSM_DATA_ENABLED_ATTR`)
- `drivers/spmi/Kconfig:48-49` (`SPMI_LEGACY_BUS_PREFIX`)
- `drivers/cpufreq/Kconfig:20-24` (`CPU_FREQ_GOV_SCHEDUTIL_SPLIT_RATE_LIMITS`, `CPU_FREQ_ROUND_UP_MAX_CAP`)
- `drivers/firmware/psci/Kconfig:8-9` (`ARM_PSCI_RESET2_PANIC_FALLBACK`)

**Root cause:** all `def_bool MACH_XIAOMI_TAOYAO`; disabled on a52sxq. TSENS registers `enable_irq_wake` (`tsens.c:1493-1512`) and `device_init_wakeup` (`1773-1776`); FSA4480 calls `device_init_wakeup` (`fsa4480-i2c.c:406-407`); PON/WPSS child wake sources differ from 5.4 parent wakeup; SPMI device names are `"0-xx"` instead of `"spmi0-xx"` (`drivers/spmi/spmi.c:67-71`); schedutil rate-limit/cap rounding differs.

**Minimal patch:** extend each `def_bool` to `MACH_XIAOMI_TAOYAO || MACH_SAMSUNG_SM7325`.

**Caveat:** verify SPMI legacy naming does not break any Samsung driver lookup assuming `"0-xx"`; verify TSENS critical interrupts still function (only wake capability removed).

**Verify:** `wakeup_sources` names; `/sys/bus/spmi/devices/`; `find /sys -name data_enabled`; thermal zones.

**Non-breakage:** no touch/FOD, `sec-battery`, SELinux, or pstore impact.

---

### P1-5 — Forced 64K anonymous THP `always`

**Location:** `arch/arm64/boot/dts/vendor/qcom/yupik-hlos.dtsi:12` and base `yupik.dtsi:33`: `thp_anon=64K:always;2048K:inherit`; `out/.config` has `CONFIG_TRANSPARENT_HUGEPAGE_MADVISE=y`.

**Root cause:** boot cmdline forces order-4 anonymous THP allocation on fault for every process, overriding `MADVISE`. On 6 GB memory pressure this increases compaction/reclaim and ZRAM activity.

**Minimal patch:** remove `thp_anon=64K:always;2048K:inherit` from bootargs (shared hlos affects a52sxq and taoyao; both are yupik SM7325).

**Verify:** `/proc/cmdline`; `/sys/kernel/mm/transparent_hugepage/enabled`; `vmstat` `thp_fault_alloc/split`, `compact_*`.

**Non-breakage:** file-backed read-only THP remains; no touch/FOD, `sec-battery`, SELinux, or pstore impact.

---

### P1-6 — Debug/logging overhead in built config

**Location (`out/.config`):** `CONFIG_SLUB_DEBUG=y`, `CONFIG_SCHED_DEBUG=y`, `CONFIG_KSU_SUSFS_ENABLE_LOG=y` (Kconfig default y at `drivers/kernelsu/Kconfig:204-209`; `fs/susfs.c:39` static key true), `CONFIG_SEC_NFC_LOGGER=y`, `CONFIG_IPC_LOGGING=m`, `CONFIG_PM_DEBUG=y`, `CONFIG_PM_ADVANCED_DEBUG=y`, `CONFIG_DPM_WATCHDOG=y` (`ENABLED` not set), `CONFIG_FTRACE=y`, `CONFIG_DEBUG_FS_ALLOW_ALL=y`, `DEBUG_INFO`/BTF.

**Root cause/impact:** debug features add code size/branches, extra sysfs/debugfs, SUSFS log spam, NFC/IPC logging ring buffers, and potential wakeups.

**Minimal patch:** disable SLUB_DEBUG, SCHED_DEBUG, KSU_SUSFS_ENABLE_LOG, SEC_NFC_LOGGER, IPC_LOGGING, PM_DEBUG/PM_ADVANCED_DEBUG in a52sxq defconfig. Keep DEBUG_FS, PSTORE*, SECURITY_SELINUX, LRU_GEN, and DEBUG_INFO/BTF (KSU/modules may require BTF).

**Verify:** `zcat /proc/config.gz`; pstore/ramoops files still present; SELinux Enforcing.

**Non-breakage:** no touch/FOD, `sec-battery`, SELinux, or pstore/ramoops impact; debugfs still available for qcom_stats/energy_model/thermal.

---

### P1-7 — Charging/power hot-path logging spam and MUIC/PDIC debug work

**Location:**
- `sec_battery.c:3794,3804,3816` three `pr_info` every monitor cycle charging; `8845,8875,8895,8905` suspend/resume `dev_info`.
- `sm5714_fuelgauge.c:533,542,547`, `2010` (`charge_counter` read), `2114` (health set), `1379`, `2180`.
- `sm5714_charger.c:378-408` register dump called unconditionally from `psy_chg_get_health` line 554 and monitor work line 643.
- `pca9468_charger.c:188-230` (`test_read` huge register dump + monitor `pr_info`), `4294-4306` set_property START/prop prints, `3423/3529/3834` etc. START dumps.
- `sm5714-muic.c:1978-2020`, `2372-2373`, `2518-2519`: 18 I2C reads + 3 `pr_info` lines every 10 s initially, then every 60 s.
- `sm5714_typec.c:3471-3509`, `3633-3634`: 20 register reads + huge `pr_info` every 10 s then 60 s.
- `sm5714-muic-pdic.c`: per-interrupt/event `pr_info` lines throughout.

**Minimal patch:** convert periodic/hot-path `pr_info` to `pr_debug`; remove the initial self-rescheduling MUIC/PDIC debug work (or gate on debug parameter); convert PDIC event prints to `pr_debug` while retaining errors.

**Verify:** `dmesg | grep -cE 'EXPIRED_TIME|charge_counter|AFC_CNTL|JIGON|pca9468|please keep this log'`; observe `dmesg` growth while charging/screen off; grep counts after 60 s.

**Non-breakage:** no change to charging state machine or `sec-battery` properties; no touch/FOD, SELinux, or pstore impact.

---

### P1-8 — UFS devfreq polling interval

**Location:** `drivers/ufs/host/ufs-qcom.c:5259-5264` (`p->polling_ms = 5`, parses `qcom,devfreq_polling_ms`); `arch/arm64/boot/dts/vendor/qcom/a52sxq-storage.dtsi:26`.

**Root cause:** default 5 ms devfreq polling; no DT override. Auto-hibernate timer is also 5 ms (`ufs-qcom.c:2565`), not DT-configurable.

**Minimal patch:** add `qcom,devfreq_polling_ms = <40>;` to `&ufshc_mem` in `a52sxq-storage.dtsi`. Auto-hibernate timer tuning deferred to followup until runtime `hibern8_count`/perf is observed.

**Verify:** UFS debugfs/sysfs `hibern8_count`, `clkscale_enable`, `trans_stat`, `dmesg | grep -i ufshcd`.

**Non-breakage:** does not alter PHY/tuning/boot storage, `spm-level`, or `max-cpus`.

---

### P1-9 — ZRAM multi-compression

**Location:** `arch/arm64/configs/a52sxq_defconfig:378-385`.

**Root cause:** `CONFIG_ZRAM_MULTI_COMP` not set; default compressor LZ4. Optional zstd recompression/writeback unavailable.

**Minimal patch:** enable `CONFIG_ZRAM_MULTI_COMP=y` (opt-in sysfs feature; default compressor remains LZ4).

**Verify:** `cat /sys/block/zram0/comp_algorithm`, `mm_stat`, `/proc/swaps`, `vmstat pswpin/pswpout`.

**Non-breakage:** default swap behavior unchanged until userspace configures recompression; no touch/FOD, `sec-battery`, SELinux, or pstore impact.

---

## P2 Verification Notes

### P2-1 — `qcom_stats` debugfs paths
`drivers/soc/qcom/qcom_stats.c:187-220` creates `/sys/kernel/debug/qcom_stats/` with subsystem and sleep-stat files (`aosd`, `cxsd`, `ddr` for `qcom,rpmh-stats`, DT at `yupik.dtsi:2049-2054`). Legacy `rpmh_stats`/`system_sleep` paths are absent. Alias implementation deferred pending vendor parser format verification. Verify `ls /sys/kernel/debug/qcom_stats/`.

### P2-2 — GPU throttling sysfs / speed bin
`techpack/graphics/adreno_sysfs.c:356-460` `throttling` is an A5xx/A540 LM-throttling knob; A642L/A6xx throttling is via `a6xx_read_throttling_counters()` (`adreno_a6xx.c:1311-1361`) gated on `lm_enabled || bcl_enabled`. Verify via cooling devices and A6xx `bcl_enabled`/`lm_enabled`. Speed-bin 117 in `gpu/yupik-gpu-pwrlevels.dtsi:222-276` has max 550 MHz (matches stock max if actual bin=117); confirm actual fuse/`gpu_model` before any DT change.

### P2-3 — MGLRU / `bwmon_l3`
`0x0003` is expected on arm64 (BIT(2) nonleaf PMD young is x86-only). `bwmon_l3` disabled in `yupik-hlos.dtsi:16`; verify with `bwmon`/`memlat` debugfs and devfreq nodes whether L3 voting is needed after enabling perf compat.

### P2-4 — `sec_battery` sleep polling
DT `polling_time = <0xa 0x1e 0x1e 0x1e 0xe10>`, `polling_type = <1>` = `SEC_BATTERY_MONITOR_ALARM` (`include/dt-bindings/battery/sec-battery.h:135`). `wc_enable = true` at `sec_battery.c:8486`; `d2d_auth = D2D_AUTH_NONE`. Sleep polling should use 3600 s when discharging; verify wakeup sources after fixing UART/NFC/pca/alarmtimer rather than changing this logic blindly.

---

## Verification Command Summary

```sh
# Power/suspend
cat /sys/power/mem_sleep
cat /sys/power/suspend_stats
cat /sys/kernel/debug/wakeup_sources
cat /sys/kernel/debug/qcom_stats/aosd
cat /sys/kernel/debug/qcom_stats/cxsd
cat /sys/kernel/debug/qcom_stats/ddr

# Scheduler/CPU
cat /proc/sys/walt/sched_boost
cat /proc/sys/walt/sched_min_task_util_for_boost
cat /proc/sys/walt/sched_min_task_util_for_uclamp
cat /sys/kernel/debug/energy_model/*/*
cat /proc/sys/kernel/sched_boost 2>/dev/null
ls /sys/class/devfreq/ | grep -E 'llcc|ddr|bwmon|memlat'

# Thermal/BCL/GPU
for z in /sys/class/thermal/thermal_zone*; do
  echo "$(cat $z/type) mode=$(cat $z/mode) temp=$(cat $z/temp) policy=$(cat $z/policy 2>/dev/null)"
done
for c in /sys/class/thermal/cooling_device*; do
  echo "$(cat $c/type) $c cur=$(cat $c/cur_state)/max=$(cat $c/max_state)"
done
cat /sys/class/kgsl/kgsl-3d0/gpu_model
cat /sys/class/kgsl/kgsl-3d0/gpu_available_frequencies
cat /sys/class/kgsl/kgsl-3d0/devfreq/trans_stat
cat /sys/class/kgsl/kgsl-3d0/lm_enabled 2>/dev/null
cat /sys/class/kgsl/kgsl-3d0/bcl_enabled 2>/dev/null

# Memory/ZRAM/THP/MGLRU
cat /proc/cmdline | tr ' ' '\n' | grep -E 'thp_anon|mem_sleep|slub_debug'
cat /sys/kernel/mm/transparent_hugepage/enabled
cat /sys/kernel/mm/transparent_hugepage/hugepages-*/enabled 2>/dev/null
grep -E 'thp_fault_alloc|thp_split|pgmajfault|pswpin|pswpout' /proc/vmstat
cat /sys/kernel/mm/lru_gen/enabled
cat /sys/block/zram0/comp_algorithm
cat /sys/block/zram0/mm_stat
cat /proc/swaps

# Battery/Battery Health
for p in current_now charge_counter batt_full_capacity siop_level batt_slate_mode charge_otg_control health status capacity voltage_now temp; do
  echo "$p=$(cat /sys/class/power_supply/battery/$p 2>/dev/null)"
done

# Touch/FOD/touchpanel proc
ls -l /proc/touchpanel/
for f in double_tap_enable double_tap_enable_indep coordinate gesture_support fp_enable game_switch_enable; do
  echo "== $f"; cat /proc/touchpanel/$f 2>&1 | head -5
done
find /sys -name 'fod_pressed' -exec sh -c 'echo "$1: $(cat $1)"' _ {} \;

# SELinux / pstore
getenforce
ls -l /sys/fs/pstore/ 2>/dev/null
dmesg | grep -iE 'ramoops|pstore' | head -20
ls -l /proc/device-tree/reserved-memory/ramoops* 2>/dev/null

# Printk volume
dmesg | wc -l
dmesg | grep -cE 'EXPIRED_TIME|charge_counter|AFC_CNTL|JIGON|pca9468|please keep this log'
```

---

## Non-Breakage Checklist

- **ColorOS 17 / Android 17:** no vendor ABI, binder, SELinux policy, or userspace service names changed.
- **FOD / Egis `et713` / `fod_pressed`:** no touch/fingerprint code changes; verify `fod_pressed` on lock screen.
- **`/proc/touchpanel/*` format:** untouched; nodes created in `techpack/touch/sec_input/stm/stm_cmd.c:7006-7026`.
- **`sec-battery` charging / Battery Health:** `batt_full_capacity`, `batt_slate_mode`, `siop_level`, `charge_otg_control` semantics unchanged.
- **`stm_ts` DT2W / AOD:** no changes to `a52sxq-touch.dtsi` or STM suspend/FOD paths.
- **SELinux Enforcing:** `getenforce` must return `Enforcing`.
- **`pstore`/ramoops:** `PSTORE*`, ramoops reserved memory, and `console-ramoops-0`/`pmsg-ramoops-0` retained.
- **Build flavors:** changes are in shared defconfig/Kconfig/DT; verify Non-KSU and KSU+SUSFS builds both pick them up (`# CONFIG_KSU_SUSFS_ENABLE_LOG is not set` may need explicit override because KSU Kconfig defaults to y).
