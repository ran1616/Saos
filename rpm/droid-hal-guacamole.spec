%define device guacamole
%define vendor oneplus

%define device_pretty OnePlus 7 Pro
%define vendor_pretty OnePlus

# 1440x3120 AMOLED (~516 ppi): 推荐 3.0 或 3.25
%define pixel_ratio 3.0

# 对应 hybris-18.1 (Android 11, sm8150 BoardConfig 为 TARGET_ARCH := arm64)：
# droid-hal-device.inc 检测到 64bit 目标而未定义此宏时会直接 exit 1
%define droid_target_aarch64 1
%define android_version_major 11

# Stage 2 (02-hybris-hal-base) 只产出 hybris-boot.img，未构建 hybris-recovery.img
%define have_custom_img_recovery 1

# dtbo.img 已随内核构建产出，T6 阶段需刷写 dtbo_a
%define enable_dtbo_update 1

# root/ rsync 后残留的 Android 11 挂载点/符号链接无法归入主包 %files，
# 必须由 detritus 子包收纳，否则 rpmbuild 报 unpackaged files 错误。
# 18 条为 Run #7 rsync 日志（droid-hal-guacamole.log 309-349 行）实测 root/ 残留条目。
# 注意：/apex 不可列出（droid-hal-device.inc 的 Android 10-14 分支自带 %dir /apex）；
# /odm 不可列（_remove_cruft 仅在 /odm NOT in straggler_files 时才删除 /odm 及其
# 内部 8 个符号链接）；/data、/default.prop、/dev、/proc、/sys、/res 恒不可列出。
%define straggler_files \
/acct \
/bugreports \
/cache \
/config \
/d \
/data_mirror \
/debug_ramdisk \
/linkerconfig \
/metadata \
/mnt \
/oem \
/postinstall \
/product \
/sdcard \
/storage \
/system \
/system_ext \
/vendor

# Adreno 640 (SM8150) EGL 兼容 quirk；
# QCOM_BSP/QTI_BSP 由 droid-hal-device.inc 从 device/oneplus/*/BoardConfig*.mk 自动检测注入，勿重复定义
%define android_config \
#define MESA_EGL_NO_X11_HEADERS 1

# Static A/B device: fstab entries without _a/_b fail under /dev/disk/by-partlabel/,
# 4.14.190-perf uses legacy /dev/{binder,hwbinder,vndbinder} (no binderfs),
# and /linkerconfig is prepared by droid-hal-early-init.sh.
# Keep config.mount, metadata.mount, and mnt-vendor-persist.mount.
%define makefstab_skip_entries / /system /system_root /vendor /vendor/firmware_mnt /vendor/dsp /vendor/bt_firmware /dev/binderfs /linkerconfig

%include rpm/dhd/droid-hal-device.inc
