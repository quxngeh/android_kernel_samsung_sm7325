# a52sxq On-Device / ROM-Source Information Request

Use this as a checklist for an agent with ADB access to the SM-A528B (a52sxq, ColorOS 17 / Android 17) and/or the Samsung/ColorOS ROM source/5.4 vendor kernel tree.

Run ADB commands as root (`adb root` / `adb shell su -c '...'`) where needed for dmesg, debugfs, proc config, and power-supply sysfs. Capture full command output, not just `grep` hits, when a path exists.

For each section: **what to send** and **why it is needed**.

---

## 0. Baseline snapshot (send once)

```sh
adb shell 'uname -a; cat /proc/version; cat /proc/cmdline'
adb shell 'getprop ro.build.version.release; getprop ro.build.version.incremental; getprop ro.product.device'
adb shell 'zcat /proc/config.gz | grep -E "CONFIG_(SCHED_WALT|QCOM_STATS|TAOYAO_PERF_COMPAT|ARM_PSCI_S2IDLE_ONLY|ALARMTIMER_RTC_DEV_WAKEUP|QCOM_LMH|QCOM_TSENS|QCOM_BWMON|QCOM_MEMLAT|ION|QRTR|SEC_NFC|SECURITY_SELINUX|PSTORE|SLUB_DEBUG|SCHED_DEBUG)"'
adb shell 'cat /sys/power/mem_sleep; cat /sys/power/suspend_stats'
adb shell 'cat /sys/kernel/debug/wakeup_sources'
adb shell 'dmesg | grep -iE "rpmh|rsc|tcs|walt|boost|thermal|bcl|lmh|limits|nfc|ufs|kgsl|adreno|geni|uart|alarmtimer" | tail -400'
```

```sh
adb shell 'for p in current_now charge_counter batt_full_capacity siop_level batt_slate_mode charge_otg_control health status capacity voltage_now temp; do echo "$p=$(cat /sys/class/power_supply/battery/$p 2>/dev/null)"; done'
adb shell 'ls -l /proc/touchpanel/; for f in double_tap_enable double_tap_enable_indep coordinate gesture_support fp_enable game_switch_enable; do echo "== $f"; cat /proc/touchpanel/$f 2>&1 | head -5; done'
adb shell 'find /sys -name fod_pressed -exec sh -c "echo \\"$1: $(cat $1)\\"" _ {} \\; 2>/dev/null'
adb shell 'getenforce; ls -l /sys/fs/pstore/ 2>/dev/null; ls -l /proc/device-tree/reserved-memory/ramoops* 2>/dev/null'
```

**ROM source:** identify the boot image kernel version/config and whether the ROM uses KSU+SUSFS or a Non-KSU image, plus the vendor partition source tree path for DTBO overlays and init/post_boot scripts.

---

## 1. SM7325 LMH (`qcom,limits-dcvs`)

**Why needed:** CPU nodes currently have no `qcom,lmh-dcvs` phandle, and `yupik-thermal.dtsi`'s `qcom,limits-dcvs` node lacks `llm-base-addr`, `osm-base-addr`, and an IRQ. Adding a broken phandle would make `msm_lmh_dcvs_probe()` fail instead of early-returning.

**ROM source (5.4 vendor kernel / Samsung DTBO / ColorOS source):**
```sh
grep -rn "qcom,lmh-dcvs\|limits-dcvs\|msm-hw-limits\|llm-base-addr\|osm-base-addr\|lmh_freq_limit\|limits_sensor" \
  arch/arm64/boot/dts drivers/thermal drivers/cpufreq include 2>/dev/null
```
Send:
- Complete `qcom,limits-dcvs` DT node (registers, interrupts, supplies, settings).
- CPU node phandle assignments (`qcom,lmh-dcvs = <&...>`), if any.
- SM7325/yupik downstream `msm_lmh_dcvs.c`/`qcom-cpufreq-hw.c`/`lmh.c` relevant probe/register definitions if present.
- Whether LMH is handled in firmware/hardware only (so software cooler is intentionally absent).

**ADB:**
```sh
adb shell 'dmesg | grep -iE "lmh|limits|isens|dcvsh"'
adb shell 'ls -l /sys/devices/platform/soc/*.cpufreq/hw/ 2>/dev/null'
adb shell 'cat /sys/devices/platform/soc/*.cpufreq/hw/dcvsh_freq_limit 2>/dev/null'
adb shell 'find /sys/devices -name "lmh_freq_limit" -o -name "limits_sensor*" 2>/dev/null'
adb shell 'for c in /sys/class/thermal/cooling_device*; do echo "$(cat $c/type) $c $(cat $c/cur_state)/$(cat $c/max_state)"; done'
```

**Decision needed:** either send valid register/IRQ values for a complete LMH node, or confirm firmware handles LMH and we should leave the node as regulator-only.

---

## 2. RPMh `FAST_PATH_TCS`

**Why needed:** `CONTROL_TCS 0 -> 1` is fixed. `FAST_PATH_TCS 0` is still unchanged because the firmware TCS allocation is unknown; a wrong count can corrupt TCS slots.

**ROM source:**
```sh
grep -rn "qcom,tcs-config\|FAST_PATH_TCS\|CONTROL_TCS\|ACTIVE_TCS" arch/arm64/boot/dts/vendor/qcom/yupik*.dtsi arch/arm64/boot/dts/vendor/qcom/*a52sxq* drivers/soc/qcom/rpmh-rsc.c 2>/dev/null
```
Send the 5.4/source `qcom,tcs-config` for `apps_rsc_drv2 / drv@2 / channel@0` (and whether taoyao/upstream SM7325 uses `FAST_PATH_TCS 2` or `0`).

**ADB (device tree / runtime):**
```sh
adb shell 'find /proc/device-tree -name "qcom,tcs-config" -print 2>/dev/null'
adb shell 'for f in $(find /proc/device-tree -name "qcom,tcs-config" 2>/dev/null); do echo "== $f"; od -An -tx4 "$f"; done'
adb shell 'dmesg | grep -iE "rpmh|rsc|tcs|fast.?path"'
adb shell 'cat /sys/kernel/debug/qcom_stats/aosd 2>/dev/null; cat /sys/kernel/debug/qcom_stats/cxsd 2>/dev/null; cat /sys/kernel/debug/qcom_stats/ddr 2>/dev/null'
```

---

## 3. `qcom_stats` legacy debugfs (`rpmh_stats`, `system_sleep/stats`)

**Why needed:** We added a compatibility symlink `/sys/kernel/debug/rpmh_stats -> qcom_stats` (so `/sys/kernel/debug/rpmh_stats/<stat>` should resolve). We still need the exact expected format/consumer for `/sys/kernel/debug/system_sleep/stats` before creating it.

**ROM source / binaries:**
Search vendor scripts, init rc files, HALs, and diagnostic binaries for:
```sh
grep -rn "system_sleep\|rpmh_stats\|qcom_stats\|/sys/kernel/debug" \
  vendor/ system/ product/ device/ 2>/dev/null | head -200
# If a binary references it, run strings:
strings <vendor_binary> | grep -E "system_sleep|rpmh_stats|qcom_stats"
```
Send:
- Which daemon/script reads these paths.
- A sample of the expected file content from stock 5.4 firmware (exact path and lines).
- Whether `/sys/kernel/debug/system_sleep/stats` is a single file or directory; and its field format.

**ADB:**
```sh
adb shell 'ls -ld /sys/kernel/debug/qcom_stats /sys/kernel/debug/rpmh_stats /sys/kernel/debug/system_sleep /sys/kernel/debug/system_sleep/stats 2>&1'
adb shell 'cat /sys/kernel/debug/rpmh_stats/aosd 2>&1 | head -40'
adb shell 'cat /sys/kernel/debug/system_sleep/stats 2>&1 | head -80'
```

---

## 4. `sec_nfc` `clk_req` IRQ wake behavior

**Why needed:** Wake locks are fixed; `enable_irq_wake(clk_irq)` is still permanently enabled at probe. With `CONFIG_ESE_COLDRESET`, `SEC_NFC_MODE_OFF` keeps VEN powered in DeepStby, so we must know whether clk_req wake is required while userspace considers NFC off before mode-gating it.

**ROM source:**
- NFC HAL source/daemon (Samsung `sec_nfc` / NXP/ST HAL) ioctl sequencing for `SEC_NFC_SLEEP`, `SEC_NFC_WAKEUP`, `SEC_NFC_SET_NPT_MODE`, `SEC_NFC_SET_MODE`.
- Whether the NFC chip asserts clk_req while in DeepStby / screen-off NFC polling.
- Any `sec-nfc,clk_req_wake` behavior expectations in 5.4 Android vendor source.

**ADB (compare these states: NFC off, NFC on, screen off with NFC on, ESE transaction):**
```sh
adb shell 'cat /sys/kernel/debug/wakeup_sources | grep -iE "nfc|sec-nfc|clk"'
adb shell 'cat /proc/interrupts | grep -iE "nfc|clk|tlmm"'
adb shell 'dmesg | grep -iE "nfc|clk_req|coldreset|DeepStby|NPT" | tail -200'
adb shell 'ls /sys/class/nfc /sys/class/sec_nfc 2>/dev/null; find /sys -maxdepth 4 -iname "*nfc*" 2>/dev/null | head -50'
```
Also tell us whether clk_req edits/wakeups occur after userspace sets NFC mode OFF.

---

## 5. UFS auto-hibernate timer (`ahit`) and storage power/latency

**Why needed:** We set `qcom,devfreq_polling_ms = <40>`, but `hba->ahit` defaults to 5 ms (scale 3) in `ufs-qcom.c`. Tuning needs runtime counters and a chosen target value.

**ROM source:**
```sh
grep -rn "ahit\|qcom,devfreq_polling_ms\|clkscale\|hibern8\|rpm-level\|spm-level" \
  arch/arm64/boot/dts/vendor/qcom/*a52sxq* arch/arm64/boot/dts/vendor/qcom/yupik* \
  drivers/ufs 2>/dev/null | head -200
```
Send Samsung 5.4 UFS DT properties and `ufs-qcom.c` AHIT default/polling values.

**ADB:**
```sh
adb shell 'find /sys -maxdepth 6 \( -name "hibern8_count" -o -name "clkscale_enable" -o -name "trans_stat" -o -name "*ufs*" \) 2>/dev/null | head -80'
adb shell 'for d in /sys/class/devfreq/*ufs*; do echo "== $d"; cat $d/cur_freq $d/available_frequencies $d/trans_stat 2>/dev/null; done'
adb shell 'ls /sys/class/ufs 2>/dev/null; find /sys/kernel/debug -maxdepth 2 -iname "*ufs*" 2>/dev/null'
adb shell 'dmesg | grep -iE "ufshcd|hibern8|clkscale|ahit|ufs" | tail -200'
```
Optional measurement: screen-off idle battery current delta and storage microbenchmark with AHIT at 5 ms vs higher values, plus `hibern8_count` growth over 60 s idle.

---

## 6. GPU speed bin, pwrlevels, and A6xx thermal throttling

**Why needed:** `/sys/class/kgsl/kgsl-3d0/throttling` is an A5xx/A540 LM knob, not A642L/A6xx throttling. Speed-bin 117 has max 550 MHz; actual bin comes from fuse/nvmem. We need the real bin and actual throttle behavior before touching pwrlevels.

**ADB:**
```sh
adb shell 'cat /sys/class/kgsl/kgsl-3d0/gpu_model; cat /sys/class/kgsl/kgsl-3d0/gpu_available_frequencies; cat /sys/class/kgsl/kgsl-3d0/max_gpuclk; cat /sys/class/kgsl/kgsl-3d0/gpuclk'
adb shell 'cat /sys/class/kgsl/kgsl-3d0/idle_timer; cat /sys/class/kgsl/kgsl-3d0/bus_split; cat /sys/class/kgsl/kgsl-3d0/devfreq/trans_stat'
adb shell 'cat /sys/class/kgsl/kgsl-3d0/lm_enabled 2>/dev/null; cat /sys/class/kgsl/kgsl-3d0/bcl_enabled 2>/dev/null'
adb shell 'for c in /sys/class/thermal/cooling_device*; do echo "$(cat $c/type) $c $(cat $c/cur_state)/$(cat $c/max_state)"; done'
adb shell 'dmesg | grep -iE "kgsl|adreno|speed.?bin|gpu.*freq|a6xx|bcl|lmh" | tail -200'
```
Send actual `gpu_model`, available frequencies, speed bin/fuse evidence, and cooling-device/thermal-zone behavior under a stable GPU load.

**ROM source:** 5.4 a52sxq GPU `qcom,gpu-pwrlevels`/speed-bin mapping and expected max GPU frequency.

---

## 7. `bwmon_l3` / memlat / bus_dcvs runtime topology

**Why needed:** `TAOYAO_PERF_COMPAT` is now enabled for a52sxq, but `bwmon_l3` is still disabled in shared `yupik-hlos.dtsi` (same as taoyao). We need to confirm whether `/sys/kernel/taoyao/perf_compat` is ready and whether L3 voting is intentionally off.

**ADB:**
```sh
adb shell 'ls -l /sys/class/devfreq/'
adb shell 'cat /sys/kernel/taoyao/perf_compat 2>&1'
adb shell 'for d in /sys/class/devfreq/qcom,cpu-cpu-llcc-bw /sys/class/devfreq/qcom,cpu-llcc-ddr-bw; do echo "== $d"; cat $d/cur_freq $d/available_frequencies 2>&1; ls $d/device/bw_hwmon 2>&1; done'
adb shell 'grep -E "qcom,cpu|bwmon|memlat" /proc/sys/kernel/sched_boost /proc/sys/kernel/sched_prefer_spread 2>&1; cat /proc/sys/kernel/sched_boost 2>&1'
adb shell 'find /sys/kernel/debug -maxdepth 3 -iname "*bwmon*" -o -iname "*memlat*" -o -iname "*bus_dcvs*" 2>/dev/null'
adb shell 'dmesg | grep -iE "bwmon|memlat|bus_dcvs|taoyao|perf.compat|devfreq" | tail -200'
```

**ROM source:** 5.4 of a52sxq/yupik bus_dcvs/bwmon/memlat DT and `bwmon_l3` status; taoyao comparison if available; whether vendor PowerHAL/post_boot really touches `cpu-cpu-llcc-bw`/`cpu-llcc-ddr-bw` and L3 controls.

---

## 8. `sec_battery` sleep polling and wakeup cadence

**Why needed:** Static review says ALARM polling should use 3600 s in sleep on battery (`polling_time = <10 30 30 30 3600>`, `polling_type = 1`, `wc_enable = true`, `d2d_auth = NONE`). We need runtime proof of whether `sec-battery-monitor` is actually waking at short intervals.

**ADB:**
- On battery, screen off, idle 10+ minutes:
```sh
adb shell 'cat /sys/kernel/debug/wakeup_sources | grep -iE "sec-battery|alarmtimer|rtc|nfc|geni|uart|pca"'
adb shell 'cat /sys/power/suspend_stats'
adb shell 'dmesg | grep -iE "sec-battery|polling|d2d_auth|wc_enable|alarmtimer|suspend" | tail -300'
adb shell 'cat /sys/class/power_supply/battery/status; cat /sys/class/power_supply/battery/online 2>/dev/null; cat /sys/class/power_supply/battery/charging_enabled 2>/dev/null'
```
- Repeat while charging and while fully charged.
- Send `wakeup_sources` lines with `active_count`, `wakeup_count`, `expire_count`, `active_since`, `total_time`, `max_time`; we need to see which source drives period wakes.

**ROM source:** Samsung `sec_battery.c`/DT polling behavior and whether `battery,wc_enable` or `d2d_auth` is set differently on stock a52sxq.

---

## 9. ZRAM / THP / MGLRU tuning data

**Why needed:** Applied fixes remove forced 64K anon THP and enable `ZRAM_MULTI_COMP`; remaining tuning (LZ4 vs zstd recompression, swappiness, MGLRU `min_ttl`) should be measured.

**ADB:**
```sh
adb shell 'cat /sys/block/zram0/comp_algorithm; cat /sys/block/zram0/mm_stat; cat /proc/swaps'
adb shell 'grep -E "pswpin|pswpout|pgmajfault|thp_fault_alloc|thp_fault_fallback|thp_split|compact_" /proc/vmstat'
adb shell 'cat /sys/kernel/mm/transparent_hugepage/enabled; cat /sys/kernel/mm/transparent_hugepage/hugepages-*/enabled 2>/dev/null'
adb shell 'cat /sys/kernel/mm/lru_gen/enabled; cat /sys/kernel/mm/lru_gen/min_ttl_ms 2>/dev/null'
adb shell 'cat /proc/meminfo | head -40'
adb shell 'getprop | grep -iE "zram|lowmemory|swappiness"' 2>/dev/null
```
- Send after a representative app workload and after 30+ min idle.
- Report vendor init/fstab ZRAM config (size, compressor, recompression enabled, swappiness, `memory.low`/LMKD settings).

**ROM source:** ColorOS/Samsung `fstab.qcom`/`init.*.rc`/`post_boot` ZRAM and memory tuning settings.

---

## 10. ION 64K max order and other vendor compat checks

**Why needed:** We enabled `ION_LEGACY_SYSFS_STATS`, `QRTR_NS_EXTENDED_LIMITS`, and `UTS_QGKI_NETMGRD_COMPAT` for SM7325. `ION_MSM_SYSTEM_HEAP_64K_MAX_ORDER` changes system-heap pool orders `{9,4,0}` -> `{4,0}`; enable only if stock/vendor behavior requires it.

**ROM source:**
- Stock Samsung 5.4 `ion_msm_system_heap.h` orders / defconfig for a52sxq (does stock use 64K max order or order-9 pool?).
- Any vendor init/HAL reading `/sys/kernel/ion/*` or `ion:ion_stat` tracepoints.
- Search `post_boot`/vendor scripts for paths under `/sys/kernel/debug`, `/sys/class/devfreq`, `/sys/class/kgsl`, `/proc/sys/kernel/sched_*`, `/sys/class/power_debug`, `/sys/class/mi_memory` (we want to know if the ROM expects any Xiaomi-only sysfs paths—likely not, but confirm).

**ADB:**
```sh
adb shell 'ls -l /sys/kernel/ion 2>&1; cat /sys/kernel/ion/total_heaps_kb /sys/kernel/ion/total_pools_kb 2>&1'
adb shell 'cat /proc/sys/kernel/sched_boost /proc/sys/kernel/sched_prefer_spread /proc/sys/kernel/sched_busy_hyst_ns 2>&1'
```

---

## 11. `msm_geni_serial` active runtime-PM vote / suspend `-EBUSY`

**Why needed:** We fixed `geni_wake` leaks/balancing, but `msm_geni_serial_sys_suspend()` still returns `-EBUSY` when a userspace UART runtime-PM vote is active. We need to know whether suspend still aborts and who holds the vote.

**ADB:**
```sh
adb shell 'find /sys/class/tty -maxdepth 1 -name "ttyHS*" | while read t; do echo "== $t"; cat $t/device/power/runtime_status $t/device/power/usage_count $t/device/power/control $t/device/power/autosuspend_delay_ms 2>/dev/null; done'
adb shell 'cat /sys/kernel/debug/wakeup_sources | grep -iE "geni|uart|99c000|99?4000|a88000|bluetooth|bt"'
adb shell 'dmesg | grep -iE "msm_geni|Active runtime-PM|qup_uart|geni_wake|bluetooth" | tail -300'
```
**ROM source:**
- Which UART node is Bluetooth on a52sxq (identify exact `qcom,qup_uart@...`; `yupik-qupv3.dtsi` shows several instances; need the ROM's enabled one and DT status).
- Bluetooth HAL/init scripts opening `/dev/ttyHS*` and using `tiocmset`/geni ioctls.
- If suspend aborts with `Active runtime-PM vote`, which process has the tty fd open (`lsof`/`fuser` may not exist; check `ls -l /proc/*/fd | grep ttyHS` as root) and whether `ioctl_count`/`usage_count` returns to zero after BT idle timeout.

---

## 12. Alarmtimer short-alarm `-16` aborts

**Why needed:** `ALARMTIMER_RTC_DEV_WAKEUP` is enabled; if `alarmtimer` `-16` aborts remain, a userspace component is arming <2 s alarms, which `alarmtimer_suspend()` intentionally rejects (`-EBUSY`) and wakes for 2 s.

**ADB (after screen-off idle):**
```sh
adb shell 'cat /sys/power/suspend_stats'
adb shell 'dmesg | grep -iE "alarmtimer|suspend.*(-16|EBUSY)|last_failed_dev|failed_suspend" | tail -200'
adb shell 'cat /sys/kernel/debug/wakeup_sources | grep -iE "alarmtimer|rtc|nfc|bt|wlan|netd"'
adb shell 'dumpsys alarm | head -200'
```
Send the failing alarm owner/package and alarm interval, or `last_failed_dev` details.

**ROM source:** init/HAL/BT/NFC/network services that use short alarms/timers around suspend/resume.

---

## 13. Final on-device verification outputs after flashing the new build

Once the agent flashes a build containing the applied commits, send:

```sh
adb shell 'cat /proc/sys/walt/sched_boost'
adb shell 'cat /sys/power/mem_sleep; cat /sys/power/suspend_stats'
adb shell 'cat /sys/kernel/debug/wakeup_sources'
adb shell 'ls -ld /sys/kernel/debug/qcom_stats /sys/kernel/debug/rpmh_stats; ls /sys/kernel/debug/qcom_stats; cat /sys/kernel/debug/qcom_stats/aosd'
adb shell 'for z in /sys/class/thermal/thermal_zone*; do echo "$(cat $z/type) mode=$(cat $z/mode) temp=$(cat $z/temp) policy=$(cat $z/policy 2>/dev/null)"; done'
adb shell 'for c in /sys/class/thermal/cooling_device*; do echo "$(cat $c/type) $c $(cat $c/cur_state)/$(cat $c/max_state)"; done'
adb shell 'ls /sys/bus/spmi/devices/ | head -20'
adb shell 'ls -l /sys/class/devfreq/ | grep -E "llcc|ddr|bwmon|memlat"; cat /sys/kernel/taoyao/perf_compat 2>/dev/null'
adb shell 'cat /proc/cmdline | tr " " "\n" | grep -E "thp_anon|mem_sleep|slub_debug"'
adb shell 'cat /sys/block/zram0/comp_algorithm; cat /sys/block/zram0/mm_stat'
adb shell 'for p in current_now charge_counter batt_full_capacity siop_level batt_slate_mode charge_otg_control health status capacity; do echo "$p=$(cat /sys/class/power_supply/battery/$p 2>/dev/null)"; done'
adb shell 'ls -l /proc/touchpanel/; for f in double_tap_enable double_tap_enable_indep coordinate gesture_support fp_enable game_switch_enable; do echo "== $f"; cat /proc/touchpanel/$f 2>&1 | head -5; done'
adb shell 'find /sys -name fod_pressed -exec sh -c "echo \\"$1: $(cat $1)\\"" _ {} \\; 2>/dev/null'
adb shell 'getenforce; ls -l /sys/fs/pstore/ 2>/dev/null'
adb shell 'dmesg | grep -cE "EXPIRED_TIME|charge_counter|AFC_CNTL|JIGON|pca9468|please keep this log"'
```
Also test functionally: FOD unlock (`fod_pressed`/fingerprint), DT2W/AOD, NFC tag read, USB charging/Battery Health, SELinux Enforcing, and confirm `console-ramoops-0`/`pmsg-ramoops-0` survive boot.
