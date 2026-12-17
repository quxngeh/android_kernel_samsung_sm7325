# SPDX-License-Identifier: GPL-2.0
# Qualcomm's DT headers come before ACK's, as in Qualcomm's own DT build
DTC_INCLUDE := $(srctree)/arch/arm64/boot/dts/vendor/include $(DTC_INCLUDE)
# The audio nodes use the audio drivers' own binding numbers
DTC_INCLUDE += $(srctree)/techpack/audio/include
# The camera nodes use the camera driver's own binding numbers
DTC_INCLUDE += $(srctree)/techpack/camera

# Xiaomi taoyao (Mi 12 Lite, PM7250B): build base DTB with __symbols__ (-@)
# and separated DTBO without emitting a duplicate pre-overlaid .dtb into dtb.img
DTC_FLAGS_yupik-taoyao := -@
DTC_FLAGS_yupik-a52sxq := -@

dtb-$(CONFIG_MACH_XIAOMI_TAOYAO) += yupik-taoyao.dtb taoyao-sm7325-overlay.dtbo
dtb-$(CONFIG_MACH_SAMSUNG_A52SXQ) += yupik-a52sxq.dtb \
	a52sxq-sm7325-overlay.dtbo \
	a52sxq-sm7325-overlay-r01.dtbo \
	a52sxq-sm7325-overlay-r00.dtbo
