%define device guacamole
%define vendor oneplus
%define device_pretty OnePlus 7 Pro
%define vendor_pretty OnePlus
# OnePlus 7 Pro 振动马达走 android.hardware.vibrator HIDL HAL，经 binder 插件访问
%define have_vibrator_binder 1
%define have_led 1
%include droid-hal-version/droid-hal-version.inc
