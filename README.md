# Sailfish OS for OnePlus 7 Pro (`guacamole`)

基于 **HADK (`hybris-18.1`) + `libhybris` + OxygenOS `11.0.9.1` 专有底座** 的 **OnePlus 7 Pro 4G（代号 `guacamole`，骁龙 855 `sm8150`）** Sailfish OS（旗鱼系统）`aarch64` 移植工程。已打通 GitHub Actions 三阶段云端自动化构建与 TWRP 可刷写 `.zip` 卡刷包生成，并在真机上实测跑通 Sailfish OS `4.6.0.13`、`5.2.0.15` 与 **Waydroid 安卓容器**。

> [!CAUTION]
> **硬件变体与底包兼容警告**
> - **仅限 OnePlus 7 Pro 4G 版（`guacamole`：`GM1910` / `GM1911` / `GM1913` / `GM1917`）**。严禁用于 OnePlus 7（`guacamoleb`）、OnePlus 7 Pro 5G（`guacamoles`）、OnePlus 7T / 7T Pro（`hotdogb` / `hotdog`）。
> - **仅支持静态物理 A/B 分区的 OxygenOS `11.0.9.1` 固件底座**。严禁在 OxygenOS `12.1` 动态分区（`super`）底包上混刷，或刷入面向 OOS 12 的镜像。
> - **红线分区严禁触碰**：任何时候都禁止覆写/擦除 `xbl`、`xbl_config`、`abl`、`tz`、`hyp`、`modem`、`modemst1`、`modemst2`、`fsg`、`persist`、`param`、`op2` 等高危引导与出厂校准分区。刷机前务必使用 [backup-guacamole-partitions.ps1](./scripts/backup-guacamole-partitions.ps1) 完整备份关键分区。

---

## 已验证硬件与功能状态

以下能力均已在 `guacamole` 真机（`GM1910`，OxygenOS `11.0.9.1` 底座）实测通过：

| 子系统 | 状态 | 实现说明 |
| :--- | :--- | :--- |
| **显示与 90Hz 高刷** | ✅ 已实测 | `1440×3120@90Hz`（HWC2 `composer@2.4` + `oneplus-display-90hz.service` 于 `lipstick.service` 后触发 `dynamic_fps=90`） |
| **10-bit 亮度与双击唤醒** | ✅ 已实测 | `panel0-backlight`（`max_brightness=1023`）与 `mce` 配置 [90-guacamole-led.ini](./hybris/droid-configs/sparse/etc/mce/90-guacamole-led.ini)、DT2W |
| **双卡识别与 4G 移动数据** | ✅ 已实测 | 双 `qcrild` + `ofono`（`/ril_0`、`/ril_1`）+ 官方 `dummy_netd`（`INetd@1.1`），4G LTE 公网连通正常 |
| **Wi-Fi 与蓝牙** | ✅ 已实测 | 内置 `qca_cld3_wlan`（`wlan-module-load.service`）+ `bluebinder` + `bluetooth@1.0-service-qti` |
| **音频与线性马达振动** | ✅ 已实测 | `PulseAudio`（`4.6.0.13` 为 `14.2`，`5.2.0.15` 为 `17.0`）`droid_card.primary` + `ngfd`（`ngfd.ini` 剔除失效 `ffmemless` 后正常） |
| **前摄升降电机与相机** | ✅ 已实测 | `minimediaservice` 后置/前置拍照正常；`oneplus-popup-camera-helper.py` 自动按需升降并默认收回 |
| **三段式静音滑块** | ✅ 已实测 | `oneplus-tristate-slider.sh` 监听 `extcon3` 切换情景模式 |
| **Waydroid 安卓容器** | ✅ 已实测 | 内核独立 `/dev/anbox-{binder,hwbinder,vndbinder}` + `SQUASHFS` + `BRIDGE_NETFILTER` + [99-waydroid-binder.rules](./hybris/droid-configs/sparse/etc/udev/rules.d/99-waydroid-binder.rules)，`5.2.0.15` 实测运行 LineageOS 20（Android 13） |
| **USB RNDIS 与 SSH 调试** | ✅ 已实测 | `usb-moded` 分配 `192.168.2.15`，支持 SSH (`22`) 与早期 initramfs Telnet (`2323`) |
| **待继续完善项** | 🚧 待适配 | Goodix 屏下光学指纹（`sailfish-fpd-community` + HBM）、`sensorfw` `sensord.conf` 校准、GNSS HAL、内核 IIO 跌落加速度计（SM8150 默认走 Hexagon ADSP） |

---

## 分支与 GitHub Releases 说明

本仓库通过 GitHub Actions 三阶段流水线独立维护多条分支与发布渠道：

| 发布标签 (Release) | 对应分支 | 说明 |
| :--- | :--- | :--- |
| [`sfos-5.2-latest`](https://github.com/ran1616/Saos/releases/tag/sfos-5.2-latest) | `build/sfos-5.2` | **Sailfish OS `5.2.0.15 (Finlayson)` + Waydroid**：包含完整 TWRP 卡刷包 `sailfishos-5.2.0.15-guacamole-waydroid-twrp_SLOT_a.zip`（含 `ngfd` 修复与 `/etc/udev/rules.d/99-waydroid-binder.rules`）、`.tar.bz2` rootfs 与 `hybris-boot.img` |
| [`sfos-build-latest`](https://github.com/ran1616/Saos/releases/tag/sfos-build-latest) | `build/sfos-image` | **Sailfish OS `4.6.0.13 (Sauna)` 黄金基线**：保留给需要 `4.6.0.13` 稳定对照归档的用户 |
| [`hal-base-hybris-18.1`](https://github.com/ran1616/Saos/releases/tag/hal-base-hybris-18.1) | `build/hal-base` | Stage 2 产出的 Android 11 (`hybris-18.1`) HAL 底座与最新 Waydroid 支持版 `hybris-boot.img` |
| [`ci-kernel-latest`](https://github.com/ran1616/Saos/releases/tag/ci-kernel-latest) | `build/kernel` | Stage 1 内核配置检查（`mer_verify_kernel_config` 0 Errors）与编译日志归档 |
| — | `main` | 内核/设备补丁、移植文档、[PORTING_GUIDE.md](./PORTING_GUIDE.md) 与 [STATE.md](./STATE.md) 进度看板 |

---

## 快速刷入指南（TWRP `.zip` 卡刷）

### 1. 前置准备
1. 解锁 Bootloader，并确保 **Slot A / Slot B 双槽位均为 OxygenOS `11.0.9.1`**。
2. 强烈建议在刷机前运行 [scripts/backup-guacamole-partitions.ps1](./scripts/backup-guacamole-partitions.ps1) 备份 `persist`、`modemst1`、`modemst2`、`fsg`、`param`、`op2`、`vbmeta_a` 等关键分区。
3. **关闭 AVB 2.0 校验**（仅需对 `vbmeta_a` 执行一次，切勿擦除其他底层分区）：
   ```bash
   fastboot --disable-verity --disable-verification flash vbmeta_a backups/vbmeta_a.img
   ```
4. 使用兼容的 TWRP（实测 `twrp-3.6.2_11-0-guacamole.img`）进入 Recovery：
   ```bash
   fastboot boot twrp-3.6.2_11-0-guacamole.img
   ```

### 2. 清除 FBE 加密并刷入 ROM
> [!NOTE]
> `hybris-boot` 在早期 `initrd` 阶段直接挂载 `/data/.stowaways/sailfishos`，因此 `/data` 必须处于未加密状态。刷机脚本 [scripts/twrp/update-binary](./scripts/twrp/update-binary) 会自动校验机型、红线分区安全以及 `/data` 是否仍受 `/dev/block/dm-*` FBE 加密。

1. 若当前 `/data` 为 OxygenOS FBE 加密状态：在 TWRP 中进入 **Wipe → Format Data**，输入 `yes` 清除加密元数据（会清空内置存储，请提前备份个人数据）。
2. 从 [`sfos-5.2-latest`](https://github.com/ran1616/Saos/releases/tag/sfos-5.2-latest) 下载 `sailfishos-5.2.0.15-guacamole-waydroid-twrp_SLOT_a.zip`，拷入手机或通过 `adb push` 传至 `/sdcard/`。
3. 在 TWRP 中选择该 `.zip` 刷入：
   - **默认文件名（含 `_SLOT_a`）**：自动清空重建 `/data/.stowaways/sailfishos`，并同步将 Waydroid 内核 `hybris-boot.img` 写入 `boot_a`。
   - **仅更新 rootfs（不覆写 `boot_a`）**：可将文件名改为包含 `_NOBOOT`（例如 `..._NOBOOT.zip`），脚本会跳过刷写 `boot_a`，适合配合 `fastboot boot hybris-boot.img` 内存试引导。
4. 刷写完成后重启进入 Sailfish OS 桌面并完成向导（默认 USB 调试网段为 `192.168.2.15`）。

---

## 在 Sailfish OS `5.2.0.15` 上安装 Waydroid（安卓应用支持）

手机进入桌面并开启开发者模式后，确保网络连接正常（Wi-Fi 或 4G 移动数据），通过终端或 `ssh defaultuser@192.168.2.15` 执行：

```sh
# 1. 添加 SailfishOS:Chum (5.2_aarch64) 社区源并刷新
devel-su ssu ar sailfishos-chum https://repo.sailfishos.org/obs/sailfishos:/chum/5.2_aarch64/
devel-su ssu ur
devel-su zypper --non-interactive --gpg-auto-import-keys refresh sailfishos-chum

# 2. 安装 Chum 商店客户端与 Waydroid 组件
devel-su zypper --non-interactive install \
  sailfishos-chum-gui waydroid waydroid-gbinder-config-hybris \
  waydroid-runner waydroid-settings

# 3. 初始化 LineageOS 20 (VANILLA + HALIUM_11) 镜像
devel-su waydroid init -s VANILLA -f

# 4. 启用并启动容器服务
devel-su systemctl enable --now waydroid-container.service
```

完成后在桌面应用抽屉打开 **Waydroid Runner** 或通过终端启动会话与安装 APK：

```sh
waydroid session start
waydroid app install /home/defaultuser/Downloads/example.apk
```

---

## 仓库目录与三阶段云编译架构

```text
.
├── .github/workflows/
│   ├── 01-kernel-check-and-build.yml        # Stage 1: 内核补丁、mer_verify_kernel_config 与编译
│   ├── 02-hybris-hal-base.yml               # Stage 2: LineageOS 18.1 hybris-hal/droidmedia 与 hybris-boot.img
│   └── 03-sfos-packages-and-rootfs.yml      # Stage 3: Platform SDK RPM、MIC rootfs 与 TWRP ZIP 自动打包
├── hybris/droid-configs/                    # 设备配置文件、patterns、systemd 单元、udev 与 ngfd 配置
├── manifests/                               # guacamole.xml 与瘦身裁剪清单
├── patches/                                 # 内核 (systemd/binder/anbox/squashfs)、device 与 hybris-boot 补丁
├── rpm/                                     # droid-hal-guacamole.spec 打包定义
├── scripts/                                 # 分区备份、防砖刷机脚本、硬件自检脚本与 TWRP update-binary
├── docs/                                    # Phase 0 – Phase 8 详细工程子手册
├── PORTING_GUIDE.md                         # 移植工程总控文档与安全红线
└── STATE.md                                 # 实时原子任务进度与交接看板
```

---

## 致谢（Acknowledgements）

- [Sailfish OS](https://sailfishos.org/) 与 `mer-hybris`（HADK / `libhybris`）
- [sailfishos-oneplus6](https://github.com/sailfishos-oneplus6)（一加 A/B 防砖刷机、三段式滑块、MCE 参考）
- [sailfishos-cepheus](https://github.com/sailfishos-cepheus) & [SailfishOS-vayu](https://github.com/SailfishOS-vayu)（`sm8150` 内核、双卡 `ofono`、90Hz/120Hz HWC2 与 Android 11 linkerconfig 参考）
- [LineageOS](https://lineageos.org/) / [TheMuppets](https://github.com/TheMuppets)（`guacamole` / `sm8150-common` 设备与硬件适配）
- [Waydroid](https://waydro.id/) 与 [SailfishOS:Chum](https://github.com/sailfishos-chum)
