%define device guacamole
%define vendor oneplus

%define vendor_pretty OnePlus
%define device_pretty OnePlus 7 Pro

%define dcd_path ./
%define pixel_ratio 3.0

%define have_modem 1

Provides: droid-config-guacamole
Provides: hadk-version-adaptation

%include droid-configs-device/droid-configs.inc
