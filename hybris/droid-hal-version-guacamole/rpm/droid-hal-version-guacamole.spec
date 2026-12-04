%define device guacamole
%define vendor oneplus
%define device_pretty OnePlus 7 Pro
%define vendor_pretty OnePlus
# SailfishOS 4.6.0.13 仓库仅提供 native 振动链：ngfd-plugin-native-vibrator
# （jolla 另有 qt5-feedback-haptics-native-vibrator），由 have_vibrator_native 控制拉入
%define have_vibrator_native 1
%define have_led 1
%include droid-hal-version/droid-hal-version.inc
