%package -n patterns-sailfish-device-adaptation-guacamole
Summary: Jolla HW Adaptation OnePlus 7 Pro (guacamole)
Requires: droid-hal-guacamole
Requires: droid-hal-guacamole-img-boot
Requires: droid-hal-guacamole-kernel-modules
Requires: droid-config-guacamole
Requires: droid-config-guacamole-sailfish
Requires: droid-config-guacamole-pulseaudio-settings
Requires: droid-config-guacamole-policy-settings
Requires: droid-config-guacamole-preinit-plugin
Requires: droid-config-guacamole-flashing
Requires: droid-config-guacamole-bluez5
Requires: droid-hal-version-guacamole

# Hybris graphics stack
Requires: libhybris-libEGL
Requires: libhybris-libGLESv2
Requires: libhybris-libwayland-egl
Requires: qt5-qpa-hwcomposer-plugin
Requires: qt5-qtwayland-wayland_egl
Requires: qtscenegraph-adaptation

# Sensors & haptics
Requires: hybris-libsensorfw-qt5
Requires: ngfd-plugin-native-vibrator
Requires: qt5-feedback-haptics-native-vibrator
Requires: libngf-qt5-qtfeedback

# Input
Requires: qt5-plugin-generic-evdev

# Audio (Android 11 必须使用 -hidl，不可用 -jb2q)
Requires: pulseaudio-modules-droid
Requires: pulseaudio-modules-droid-hidl

# Multimedia & camera (droidmedia, built by build_packages.sh --gg)
Requires: gstreamer1.0-droid
Requires: qt5-qtmultimedia-plugin-mediaservice-gstmediacapture

# Connectivity & telephony (dual-SIM binder)
Requires: ofono-binder-plugin
Requires: dummy_netd
Requires: jolla-settings-networking-multisim
Requires: bluebinder
Requires: geoclue-provider-hybris-binder
Requires: usb-moded
Requires: rfkill

# Notification LED
Requires: mce-plugin-libhybris

%description -n patterns-sailfish-device-adaptation-guacamole
Pattern with packages for guacamole HW Adaptation

%files -n patterns-sailfish-device-adaptation-guacamole
