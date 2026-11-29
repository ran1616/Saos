# 子手册 04：Phase 5 — Platform SDK 构建 `droid-hal`、`droid-config-guacamole` 与中间件 RPM

> **涵盖原子任务**：`T5.1` – `T5.9`  
> **对标参考**：`references/guacamole-legacy-config`（包名骨架）、`references/cepheus-droid-config`（`sm8150` 中间件与音频/RIL）、`references/op6-droid-config`（一加滑块/DT2W）、`references/vayu-droid-config`（Android 11+ 配置）  
> **运行环境**：全部操作在 **Platform SDK (`sfossdk`)** 内执行（非 `ubu-chroot`！）。

---

## T5.1 初始化 RPM 打包目录树

在 `sfossdk` 下确认目录结构对齐 HADK 标准（先拉取 `mer-hybris/droid-hal-device`）：
```bash
# 在 sfossdk 内执行
source ~/.hadk.env
cd "$ANDROID_ROOT"
mkdir -p rpm hybris
git clone https://github.com/mer-hybris/droid-hal-device.git rpm/dhd
# 以 guacamole-legacy-config 或 cepheus-droid-config 为蓝本初始化 hybris/droid-configs
```
标准仓库布局应为：
```text
$ANDROID_ROOT/
├── rpm/
│   ├── dhd/                             # mer-hybris/droid-hal-device
│   └── droid-hal-guacamole.spec         # T5.2 编写
└── hybris/
    ├── droid-configs/                   # T5.3 - T5.7 编写 (独立 git 仓，含 sparse/ 与 patterns/)
    └── droid-hal-version-guacamole/     # T5.8 编写
```

---

## T5.2 完整 `rpm/droid-hal-guacamole.spec` 模板

创建 `$ANDROID_ROOT/rpm/droid-hal-guacamole.spec`（对照 `cepheus-droid-hal` 与 `kumano` 验证宏参数）：

```spec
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

# 提供给 droid-hal 内部 C 头文件的宏（高通 SM8150 标准）
%define android_config \
#define QCOM_BSP 1\
#define QTI_BSP 1\
#define MESA_EGL_NO_X11_HEADERS 1

%include rpm/dhd/droid-hal-device.inc
```

---

## T5.3 完整 `hybris/droid-configs/rpm/droid-config-guacamole.spec` 模板

创建 `$ANDROID_ROOT/hybris/droid-configs/rpm/droid-config-guacamole.spec`：

```spec
%define device guacamole
%define vendor oneplus

%define vendor_pretty OnePlus
%define device_pretty OnePlus 7 Pro

%define dcd_path ./
%define pixel_ratio 3.0

# 启用蜂窝移动网络适配配置（ofono + SIM）
%define have_modem 1

# Android 11+ 动态 linkerconfig / binder 兼容声明
Provides: droid-config-guacamole
Provides: hadk-version-adaptation

%include droid-configs-device/droid-configs.inc
```

---

## T5.4 完整 `udev` 设备节点权限规则 (`999-droid-system.rules`)

创建 `$ANDROID_ROOT/hybris/droid-configs/sparse/usr/lib/udev/rules.d/999-droid-system.rules`。  
*(注：AI 编写前需用 `rg` 对比 `references/cepheus-droid-config` 和 `references/op6-droid-config` 中的最新权限组名称，确保匹配目标 Sailfish 版本：)*

```udev
# OnePlus 7 Pro (guacamole / sm8150) udev permissions for Sailfish OS

# 1. Qualcomm Adreno 640 GPU & 内存分配器 (DMA-HEAP / ION)
KERNEL=="kgsl-3d0", MODE="0666", OWNER="root", GROUP="graphics"
KERNEL=="ion", MODE="0666", OWNER="root", GROUP="system"
SUBSYSTEM=="dma_heap", KERNEL=="*", MODE="0666", OWNER="root", GROUP="system"

# 2. Android Binder / HWinder / VNDBinder
KERNEL=="binder", MODE="0666", OWNER="root", GROUP="system"
KERNEL=="hwbinder", MODE="0666", OWNER="root", GROUP="system"
KERNEL=="vndbinder", MODE="0666", OWNER="root", GROUP="system"
KERNEL=="ashmem", MODE="0666", OWNER="root", GROUP="system"

# 3. DRM / Framebuffer 显示设备
SUBSYSTEM=="drm", KERNEL=="card*", MODE="0666", GROUP="graphics"
KERNEL=="fb[0-9]*", MODE="0660", OWNER="root", GROUP="graphics"

# 4. 高通诊断、视频编解码、音频与传感子系统
KERNEL=="diag", MODE="0660", OWNER="root", GROUP="system"
KERNEL=="video[0-9]*", MODE="0660", OWNER="root", GROUP="video"
KERNEL=="media[0-9]*", MODE="0660", OWNER="root", GROUP="video"
KERNEL=="v4l-subdev[0-9]*", MODE="0660", OWNER="root", GROUP="video"
KERNEL=="adsprpc-smd", MODE="0666", OWNER="root", GROUP="system"
KERNEL=="adsprpc-smd-secure", MODE="0666", OWNER="root", GROUP="system"

# 5. 输入设备与一加三段式静音滑块 (tri-state-key)
SUBSYSTEM=="input", KERNEL=="event[0-9]*", MODE="0660", GROUP="input"
ACTION=="add|change", SUBSYSTEM=="switch", KERNEL=="tri-state-key", TAG+="systemd"

# 6. 背光与一加屏幕触控双击唤醒节点
SUBSYSTEM=="backlight", KERNEL=="panel0-backlight", RUN+="/bin/chmod 0664 /sys/class/backlight/panel0-backlight/brightness"
```

---

## T5.5 完整 SM8150 槽位感知固件挂载脚本与 Systemd 服务

**关键原理**：在 `sm8150` 上，如果只挂载 `/vendor` 而忘记挂载 **`/vendor/firmware_mnt`（`modem_a/b`）**、**`/vendor/dsp`（`dsp_a/b`）** 和 **`/vendor/bt_firmware`（`bluetooth_a/b`）**，高通基带、Wi-Fi、蓝牙和音频 DSP 将全部瘫痪。同时 **`persist`** 必须安全挂载至 `/mnt/vendor/persist`（建议加 `nosuid,nodev,noatime`）。

1. **编写挂载脚本 `$ANDROID_ROOT/hybris/droid-configs/sparse/usr/bin/droid-mount-partitions.sh`（赋予 `0755` 权限）**：
   ```bash
   #!/bin/sh
   set -e

   SLOT_SUFFIX=$(grep -o 'androidboot\.slot_suffix=_[ab]' /proc/cmdline | head -n1 | cut -d= -f2)
   [ -z "$SLOT_SUFFIX" ] && SLOT_SUFFIX="_a"

   BY_NAME="/dev/block/platform/soc/1d84000.ufshc/by-name"
   [ -d "$BY_NAME" ] || BY_NAME="/dev/block/bootdevice/by-name"

   mount_ro_if_needed() {
     SRC="$1"
     DST="$2"
     OPTS="$3"
     if [ -e "$SRC" ] && ! mountpoint -q "$DST"; then
       mkdir -p "$DST"
       mount -o "$OPTS" "$SRC" "$DST"
     fi
   }

   # 方案 A（物理静态 A/B 分区）；若切换为方案 B（动态 super），vendor 改从 /dev/mapper/vendor${SLOT_SUFFIX} 挂载
   mount_ro_if_needed "${BY_NAME}/vendor${SLOT_SUFFIX}" "/vendor" "ro,barrier=1"
   mount_ro_if_needed "${BY_NAME}/modem${SLOT_SUFFIX}" "/vendor/firmware_mnt" "ro,shortname=lower,uid=1000,gid=1000,dmask=227,fmask=337,context=u:object_r:firmware_file:s0"
   mount_ro_if_needed "${BY_NAME}/dsp${SLOT_SUFFIX}" "/vendor/dsp" "ro,nosuid,nodev,barrier=1"
   mount_ro_if_needed "${BY_NAME}/bluetooth${SLOT_SUFFIX}" "/vendor/bt_firmware" "ro,shortname=lower,uid=1002,gid=3002,dmask=227,fmask=337"
   # 注意：persist 包含传感器与指纹校准，严禁随意写入，默认建议安全挂载
   mount_ro_if_needed "${BY_NAME}/persist" "/mnt/vendor/persist" "rw,nosuid,nodev,noatime,barrier=1"
   ```
   *(注：若因内核未开启 `vfat` 下的 SELinux context 选项导致 `modem`/`bluetooth` 挂载报错，去掉 `context=...` 参数重试即可！)*

2. **编写 Systemd 挂载单元 `$ANDROID_ROOT/hybris/droid-configs/sparse/usr/lib/systemd/system/droid-mount-partitions.service`**：
   ```ini
   [Unit]
   Description=Mount OnePlus 7 Pro slot-aware vendor and firmware partitions
   DefaultDependencies=no
   Before=droid-hal-init.service local-fs.target
   After=systemd-udevd.service

   [Service]
   Type=oneshot
   RemainAfterExit=yes
   ExecStart=/usr/bin/droid-mount-partitions.sh

   [Install]
   WantedBy=local-fs.target
   ```
   *(并在 `sparse/usr/lib/systemd/system/local-fs.target.wants/` 下建立指向该 service 的软链接！)*

---

## T5.6 图形合成环境与 USB ConfigFS UDC (`a600000.dwc3`) 配置

1. **Wayland / Lipstick 图形合成配置 (`sparse/var/lib/environment/compositor/droid-hal-device.conf`)**：
   ```ini
   EGL_PLATFORM=hwcomposer
   QT_QPA_EGLFS_HWCOMPOSER=1
   HYBRIS_EGLPLATFORM_DIR=/usr/lib64/libhybris
   QT_WAYLAND_FORCE_DPI=516
   LIPSTICK_OPTIONS=-plugin evdevtouch -plugin evdevkeyboard
   # 如遇 90Hz 下早期合成闪烁，可先取消注释下两行强制 60Hz 调试：
   # HWC_NO_VSYNC=0
   ```

2. **USB Gadget ConfigFS 配置 (`sparse/etc/usb-moded/10-guacamole-udc.ini`)**：
   ```ini
   [udev]
   # 一加 7 Pro 高通 DWC3 USB 控制器精准地址
   gadget_name = a600000.dwc3
   ```

---

## T5.7 完整 `patterns/` YAML 清单（精准匹配 `hybris-18.1`）

创建 `$ANDROID_ROOT/hybris/droid-configs/patterns/jolla-hw-adaptation-guacamole.yaml`（对标 `cepheus-droid-config`）：

```yaml
Description: Jolla HW Adaptation pattern for OnePlus 7 Pro (guacamole)
Name: jolla-hw-adaptation-guacamole
Requires:
  - droid-hal-guacamole
  - droid-hal-guacamole-img-boot
  - droid-hal-guacamole-kernel-modules
  - droid-config-guacamole
  - droid-config-guacamole-sailfish
  - droid-config-guacamole-pulseaudio-settings
  - droid-config-guacamole-policy-settings
  - droid-config-guacamole-preinit-values
  - droid-hal-version-guacamole

  # Hybris Core & Graphics
  - libhybris-libEGL
  - libhybris-libGLESv2
  - libhybris-libwayland-egl
  - qt5-qpa-hwcomposer-plugin
  - qtscenegraph-adaptation

  # Multimedia & Camera (Android 11)
  - droidmedia
  - gstreamer1.0-droid
  - gmp-droid

  # Audio (Android 11 必须使用 -hidl，不可用 -jb2q!)
  - pulseaudio-modules-droid-hidl
  - pulseaudio-policy-enforcement

  # Telephony / Dual-SIM / Connectivity
  - ofono-binder-plugin
  - jolla-settings-networking-multisim
  - bluebinder
  - usb-moded-defaults-android

  # Sensors & Location
  - sensorfw-qt5-hybris
  - geoclue-provider-hybris-binder

  # Fingerprint (进阶可选，首版若无社区包可先注释)
  # - sailfish-fpd-community

Summary: Jolla HW Adaptation OnePlus 7 Pro (guacamole)
```

同时确保存在 `patterns/jolla-configuration-guacamole.yaml` 引入 `@Jolla Configuration common` 与 `jolla-hw-adaptation-guacamole`。

---

## T5.8 – T5.9 编写 `droid-hal-version-guacamole.spec` 并运行 5 步 RPM 构建

1. **创建 `$ANDROID_ROOT/hybris/droid-hal-version-guacamole/rpm/droid-hal-version-guacamole.spec`**：
   ```spec
   %define device guacamole
   %define rpm_device guacamole
   %define device_pretty OnePlus 7 Pro
   %define have_vibrator 1
   %define have_led 1
   %include droid-hal-version/droid-hal-version.inc
   ```
2. **在 `sfossdk` 内执行完整 5 步构建脚本**：
   ```bash
   source ~/.hadk.env
   cd "$ANDROID_ROOT"

   ./rpm/dhd/helpers/build_packages.sh --droid-hal 2>&1 | tee logs/rpm_droid_hal.log
   ./rpm/dhd/helpers/build_packages.sh --configs   2>&1 | tee logs/rpm_configs.log
   ./rpm/dhd/helpers/build_packages.sh --mw        2>&1 | tee logs/rpm_mw.log
   ./rpm/dhd/helpers/build_packages.sh --gg        2>&1 | tee logs/rpm_gg.log
   ./rpm/dhd/helpers/build_packages.sh --version   2>&1 | tee logs/rpm_version.log
   ```
   *(注：若 `--mw` 阶段因网络拉取社区 `droidmedia` / `bluebinder` 源码失败，可在 `hybris/mw/` 手动克隆对应仓库后加 `-o` 或指定包名重编。)*

---

## Phase 5 验收门禁（Exit Criteria）

- [ ] `droid-local-repo/guacamole/` 下成功生成全部 RPM 包且 `createrepo_c` 索引无报错；
- [ ] 检查确认 `patterns` 中使用的是 `pulseaudio-modules-droid-hidl` 与 `ofono-binder-plugin`（非遗留 `-jb2q` 或 socket RIL）；
- [ ] `droid-mount-partitions.sh` 已设置可执行权限并关联 `local-fs.target.wants`；
- [ ] 已更新 [STATE.md](../STATE.md) 中的 `T5.1` – `T5.9`。
