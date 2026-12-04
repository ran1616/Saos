%define device guacamole
%define vendor oneplus

%define device_pretty OnePlus 7 Pro
%define vendor_pretty OnePlus

# 1440x3120 AMOLED (~516 ppi)
%define pixel_ratio 3.0

# 社区移植必需：--configs 构建 community-adaptation-localbuild，--mic 注入
# adaptation-community-guacamole（指向 LOCAL_REPO/repo，位于 apps-@RELEASE@ 之前）
%define community_adaptation 1

%include droid-configs-device/droid-configs.inc
%include patterns/patterns-sailfish-device-adaptation-guacamole.inc
%include patterns/patterns-sailfish-device-configuration-guacamole.inc
