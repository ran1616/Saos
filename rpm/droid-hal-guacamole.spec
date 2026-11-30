%define device guacamole
%define vendor oneplus

%define device_pretty OnePlus 7 Pro
%define vendor_pretty OnePlus

%define rpm_device guacamole
%define rpm_vendor oneplus

# 1440x3120 AMOLED (~516 ppi): 推荐 3.0 或 3.25
%define pixel_ratio 3.0

# 对应 hybris-18.1 (Android 11)
%define android_version_major 11

# 一加 7 Pro 使用独立物理 vendor 分区，且 Android 11 含 apex/linkerconfig
%define have_vendor_partition 1

%define straggler_files \
/vendor \
/apex \
/linkerconfig \
/odm

%define android_config \
#define QCOM_BSP 1\
#define QTI_BSP 1\
#define MESA_EGL_NO_X11_HEADERS 1

%include rpm/dhd/droid-hal-device.inc
