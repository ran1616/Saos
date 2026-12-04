# Sailfish OS (`guacamole`) 移植实时状态与交接看板（STATE.md）

> **AI Agent 必读**：每次开始执行任务前，先核对下方的**全局决策锁**与**当前所处阶段**；每完成一个原子任务（如 `T0.1`），立即将其勾选为 `[x]` 并在第 3 节记录关键产物路径、Git Commit Hash 或遇到的阻塞假设，方便下一位 AI 无缝接力。

---

## 1. 全局架构决策锁（一旦锁定，中途禁止私自变更）

| 决策项 | 当前锁定值 | 备选值 / 变更条件 |
| :--- | :--- | :--- |
| **目标机型代号** | `guacamole` (OnePlus 7 Pro 4G: GM1910/1911/1913/1917) | 严禁用于 `guacamoleb` / `guacamoles` / `hotdog` |
| **Hybris / Android 基线** | **方案 A：`hybris-18.1` + LineageOS 18.1 (Android 11)** | 仅在方案 A 全线跑通后，才可开分支升级方案 B (`hybris-20.0`) |
| **官方底包固件版本** | **OxygenOS 11.0.9.1**（双槽位 A/B 均已同步） | 禁止混刷 OxygenOS 12.1 动态分区固件 |
| **目标用户空间架构** | `aarch64`（纯 64 位） | 无备选 |
| **编译基础设施模式** | **方案 A：Windows 本地 + GitHub Actions 免费三阶段流水线（已配齐 `.gitattributes` 与实体 `rpm/`/`hybris/` 骨架）** | 备选：本地 250GB Ubuntu 物理机 / 混合云 Self-Hosted Runner |
| **Sailfish OS 目标版本** | `4.6.0.13`（匹配 `coderus/sailfishos-platform-sdk:4.6.0.13` 真实容器标签） | 进阶可选 `5.0.0.43` |
| **Rootfs 部署方案** | `userdata` `.stowaways/sailfishos`（调试期首选） / `SLOT_a` | 需在 `T6.2` 确认 `userdata` FBE 加密处理方式 |
| **内核 Defconfig 路径** | `vendor/sm8150-perf_defconfig`（已核实：`sm8150-common/BoardConfigCommon.mk` 中的 `TARGET_KERNEL_CONFIG`） | 以 `BoardConfigCommon.mk` 中 `TARGET_KERNEL_CONFIG` 为准 |

---

## 2. 全量原子任务进度清单（WBS Checklist: `T0.1` – `T8.4` & 云编译 `C1.1` – `C1.6`）

### Cloud Build 基础设施准备（方案 A — 见 [08-github-actions-cloud-build.md](./docs/08-github-actions-cloud-build.md)）
- [ ] **C1.1** 本地生成 `~/.ssh/id_ed25519` 并为公开移植仓库添加带 `Allow write access` 的 Deploy Key
- [ ] **C1.2** 验证 `ssh -T git@github.com` 认证通过，且 `git status` 确认 `.gitignore` 严格屏蔽 `backups/` 与 `*.img`
- [x] **C1.3** 初始化本地 Git 仓库并推送至 GitHub `main`（本次执行前本地 `main` 与 `origin/main` 已对齐）
- [x] **C1.4** 推送 `build/kernel` 跑通 `.github/workflows/01-kernel-check-and-build.yml` 并从 `ci-kernel-latest` 拉回日志（云端首次即通过：`mer_verify_kernel_config` 0 错 + `Image-dtb` & `.dtbo` 编译成功）
- [x] **C1.5** 推送 `build/hal-base` 跑通 `.github/workflows/02-hybris-hal-base.yml` 缓存底座到 `hal-base-hybris-18.1`（Run `47242932046` 全绿：27580/27580 targets 100%，Release 已发布 `guacamole-hybris-hal-base.tar.zst` 308.2MB + `hybris-boot.img` 58.2MB）
- [ ] **C1.6** 推送 `build/sfos-image` 跑通 `.github/workflows/03-sfos-packages-and-rootfs.yml` 并下载 `SLOT_a` 刷机包

### Phase 0：真机基线准备与宿主环境搭建（见 [01-phase0-1-env-backup-and-sdk.md](./docs/01-phase0-1-env-backup-and-sdk.md)）
- [ ] **T0.1** 真机型号核验（确认 `guacamole`，排除 5G `guacamoles` / `guacamoleb`）
- [ ] **T0.2** UFS LUN 核查、双槽位刷齐 OxygenOS 11.0.9.1 与 LineageOS 18.1 全硬件体检
- [ ] **T0.3** 导出保命分区（`persist`、`modemst1`、`modemst2`、`fsg`、`param`、`op2`、`boot_a`、`dtbo_a`、`vbmeta_a`）并校验 `SHA256SUMS`
- [ ] **T0.4** Ubuntu 宿主机依赖、16GB Swap、`ccache`、`~/.hadk.env`、`~/.mersdk*.profile` 配置完成

### Phase 1：Sailfish Platform SDK 与 HABUILD 双容器搭建（见 [01-phase0-1-env-backup-and-sdk.md](./docs/01-phase0-1-env-backup-and-sdk.md)）
- [ ] **T1.1** 下载并解压 Sailfish Platform SDK，验证 `mer-sdk-chroot` 正常进入
- [ ] **T1.2** 在 Platform SDK 中安装 `android-tools-hadk` 等工具并建立 Ubuntu `ubu-chroot` HABUILD 容器
- [ ] **T1.3** 修复 chroot 内 DNS/hosts/sudoers 权限问题
- [ ] **T1.4** `sdk-assistant` 创建 `SailfishOS-$RELEASE` Tooling 与 `oneplus-guacamole-aarch64` Target
- [ ] **T1.5** 使用 `sb2 -t oneplus-guacamole-aarch64` 交叉编译测试程序验证工具链
- [ ] **T1.6** 克隆 `references/` 全部 6+ 个对标成功案例仓库

### Phase 2：源码同步与 Blobs 提取（见 [02-phase2-3-source-sync-kernel-and-sar.md](./docs/02-phase2-3-source-sync-kernel-and-sar.md)）
- [x] **T2.1** 初始化 `mer-hybris/android` (`hybris-18.1`，未加 `--fetch-submodules`)（Run `46550752647` 已云端实测通过）
- [x] **T2.2** 编写 `.repo/local_manifests/guacamole.xml`（已核对 `hybris-18.1` 清单、`lineage.dependencies`、`TheMuppets` `lineage-18.1` 及 `slimming-hybris-18.1.xml`）
- [x] **T2.3** 完成 `repo sync` 并验证 `vendor/oneplus/guacamole` 与 `sm8150-common` Blobs 完整无缺（Run `46550752647` Step 7 & Step 8 补丁全部零报错通过）

### Phase 3：骁龙 855 内核补丁与 A/B SAR 改造（见 [02-phase2-3-source-sync-kernel-and-sar.md](./docs/02-phase2-3-source-sync-kernel-and-sar.md)）
- [x] **T3.1** 定位 `BoardConfigCommon.mk` 中真实内核 `defconfig` 路径
- [x] **T3.2** 对标 `cepheus` 修改内核配置，通过 `mer_verify_kernel_config`（0 Errors / 0 Failures；4 项架构/版本不适用警告）
- [x] **T3.3** 实施 `init/initramfs.c` `skip_initramfs` 绕过 C 补丁并配置 `androidboot.selinux=permissive`
- [ ] **T3.4** 核实真机 `/dev/block/platform/soc/1d84000.ufshc/by-name/*` 块设备映射
- [x] **T3.5** 编写 `hybris/hybris-boot/fixup-mountpoints` 的 `guacamole` 分支
- [x] **T3.6** 核对 `dtbo.img` / `dtb` 打包与 `BoardConfig` cmdline 参数（云端 `01-kernel-check-and-build.yml` 已验证 `.dtbo` + `Image-dtb` 编译打包通过）
- [x] **T3.7** 独立编译 `make hybris-boot` 验证内核与 ramdisk 可成功生成 `hybris-boot.img`（Run `47242932046` 产出 `hybris-boot.img` 58.2MB）

### Phase 4：HABUILD 编译与 Android 11 服务裁剪（见 [03-phase4-hybris-hal-initrc-and-droidmedia.md](./docs/03-phase4-hybris-hal-initrc-and-droidmedia.md)）
- [x] **T4.1** 配置 `LC_ALL=C` 与 `lunch lineage_guacamole-userdebug`（Run `47242932046` 云端已验证）
- [x] **T4.2** 完成 `make -j$(nproc) hybris-hal droidmedia` 编译（Run `47242932046`：`make -j3` 27580/27580 targets 100%，01:35:13）
- [ ] **T4.3** `unpack_bootimg` 检验 `hybris-boot.img` 内部 cmdline 与 `/init` 脚本
- [ ] **T4.4** 裁剪 Android 冲突服务（禁用 `surfaceflinger`/`zygote`/`audioserver`/`netd`），确认保留高通 QMI 链与一加 `motor` HAL
- [ ] **T4.5** 验证 Android 11 `/apex`、VNDK v30 与 `linkerconfig` 生成逻辑
- [x] **T4.6** 校验 `droidmedia` (`libdroidmedia.so` / `minisf`) 产物路径（随 `out/.../system` 打入 `guacamole-hybris-hal-base.tar.zst`）
- [ ] **T4.7** 归档 HABUILD 编译产物与内核补丁至 `patches/`

### Phase 5：Platform SDK RPM 打包与 `droid-config-guacamole`（见 [04-phase5-rpm-droid-configs-and-patterns.md](./docs/04-phase5-rpm-droid-configs-and-patterns.md)）
- [x] **T5.1** 初始化 `rpm/dhd`、`hybris/droid-configs`、`hybris/droid-hal-version-guacamole` 目录结构（spec/`patterns/*.inc`/`sparse/*` 全套文件已核实存在，`rpm/dhd` 经 `%include rpm/dhd/droid-hal-device.inc` 由 Stage 3 解包 HAL base 生成）
- [x] **T5.2** 编写 `rpm/droid-hal-guacamole.spec`（含 `droid_target_aarch64`/`have_custom_img_recovery`/`enable_dtbo_update` 等宏）
- [x] **T5.3** 编写 `hybris/droid-configs/rpm/droid-config-guacamole.spec`
- [x] **T5.4** 编写 `sparse/usr/lib/udev/rules.d/999-droid-system.rules`
- [x] **T5.5** 编写槽位感知分区挂载脚本 `droid-mount-partitions.sh`（挂载 `vendor`、`modem`、`dsp`、`bluetooth`、`persist`）（附 `droid-mount-partitions.service`）
- [x] **T5.6** 编写图形环境变量 `droid-hal-device.conf` 与 USB UDC (`a600000.dwc3`) 配置
- [x] **T5.7** 编写 `patterns/jolla-hw-adaptation-guacamole.yaml` 与 `jolla-configuration-guacamole.yaml`（已按上游机制迁移为 `patterns-sailfish-device-{adaptation,configuration}-guacamole.inc` 元包，Stage3-PreFlight 核实 `--gg`/`--mic` 均要求 `.inc` 格式）
- [x] **T5.8** 编写 `droid-hal-version-guacamole.spec`（含 `have_vibrator_binder 1`）
- [ ] **T5.9** 依次跑通 `build_packages.sh --droid-hal / --configs / --mw / --gg / --version`

### Phase 6：Rootfs 打包、安全刷机与首次 RNDIS 联调（见 [05-phase6-rootfs-mic-ab-flashing-and-debug.md](./docs/05-phase6-rootfs-mic-ab-flashing-and-debug.md)）
- [ ] **T6.1** 生成并校验 Kickstart (`.ks`)，完成 `build_packages.sh --mic`
- [ ] **T6.2** 处理 `userdata` FBE 加密（Format Data 或 `SLOT_a` 物理分区部署）
- [ ] **T6.3** 编写含 `SLOT_a` 槽位保护的 `update-binary` 刷机脚本并打包
- [ ] **T6.4** 关闭 `vbmeta_a/b` 校验并执行 `fastboot boot hybris-boot.img` 内存试引导
- [ ] **T6.5** 建立 USB RNDIS (`192.168.2.15`) Telnet 2323 / SSH 连接
- [ ] **T6.6** 采集首启 `dmesg`、`ramoops`、`journalctl`、`logcat` 确认零致命挂载错误
- [ ] **T6.7** 确认可稳定开机后，将 `hybris-boot.img` 刷入目标槽位 `boot_a`

### Phase 7A：核心日常子系统点亮（见 [06-phase7a-display-modem-wifi-audio.md](./docs/06-phase7a-display-modem-wifi-audio.md)）
- [ ] **T7.1** 屏幕点亮：`test_hwcomposer` 通过、`mce` 10-bit 背光（`max_brightness=1023`）正常、Lipstick 90Hz 桌面稳定运行
- [ ] **T7.2** 蜂窝通信：QMI 链常驻、双卡 `ofono` `binder.d` 识别 SIM1/SIM2、4G 上网/通话/短信正常
- [ ] **T7.3** 无线连接：`qca_cld3_wlan.ko` Wi-Fi 稳定连接；`bluebinder` 蓝牙扫描/配对正常
- [ ] **T7.4** 音频子系统：`pulseaudio-modules-droid-hidl` 双扬声器外放、听筒通话与蓝牙音频正常

### Phase 7B & 8：一加专属外设、指纹攻关与 CI 自动化（见 [07-phase7b-camera-motor-slider-sensors-udfps-ci.md](./docs/07-phase7b-camera-motor-slider-sensors-udfps-ci.md)）
- [ ] **T7.5** 相机与电机：后置三摄可用；**原生 `oneplus-popup-camera-helper` 守护进程驱动前摄自动升降与跌落保护收回**
- [ ] **T7.6** 一加三段式静音滑块情景模式切换 + DT2W 双击唤醒正常
- [ ] **T7.7** AW8697 线性马达、`sensorfw`（含通话接近熄屏）、GNSS 定位、Warp 充电状态读取正常
- [ ] **T7.8** （进阶）Goodix 屏下光学指纹 `sailfish-fpd-community` + HBM 局部高亮联动
- [ ] **T8.1** 所有内核与设备树改动导出为标准 `patches/*.patch`
- [ ] **T8.2** 配置本地/GitLab `.gitlab-ci.yml` 自动化构建流水线
- [ ] **T8.3** 验证 `ssu ar` 与 OTA 升级路径
- [ ] **T8.4** 完成全硬件回归测试清单并封板发布

---

## 3. AI 会话交接记录区（Handoff Log）

| 日期 / 会话 ID | 完成任务编号 | 关键改动路径 / Git Commit | 当前阻塞问题（Blocker）与下一步指令 |
| :--- | :--- | :--- | :--- |
| *示例：2026-11-29* | `初始化` | `PORTING_GUIDE.md`, `docs/*` | 下一步请 AI 从 `T0.1` 开始，先核验真机型号并同步备份 `persist.img`。 |
| 2026-11-30 / M1 | `C1.3`, `T3.1`, `T3.2`, `T3.3`, `T3.5` | `patches/kernel/0001-defconfig-sailfish-systemd.patch`, `patches/kernel/0002-initramfs-ignore-skip-initramfs.patch`, `patches/device/0001-sm8150-common-sailfish-cmdline.patch`, `patches/hybris/0001-hybris-boot-fixup-mountpoints-guacamole.patch`, `.github/workflows/01-kernel-check-and-build.yml`, `logs/mer_kernel_check_before.log`, `logs/mer_kernel_check_after.log` | 上游核实 `TARGET_KERNEL_CONFIG=vendor/sm8150-perf_defconfig`，未发现 `TARGET_KERNEL_ADDITIONAL_CONFIG`。最终生成 `.config` 的检查为 0 errors / 0 failures、4 项 ARM64/4.14 不适用警告。4 份补丁均 `git apply --check` 通过且为 LF，Stage 1 workflow 的 `actionlint` 检查通过。完整本地内核编译受 Fedora 缺少 `openssl/engine.h` 阻塞，GitHub Actions 尚未运行。`hybris-boot` manifest 指向 `master`，上游无 `hybris-18.1` 分支。未执行 `git push`。 |
| 2026-11-30 / CI-1 | `C1.4`, `T3.6` | `ci-kernel-latest` (`kernel_build.log`, `mer_kernel_check.log`) | 云端 `01-kernel-check-and-build.yml` 首次运行即全部绿灯通过：`mer_verify_kernel_config` 0 errors / 0 failures；14,576 行内核编译日志零报错，成功产出 `Image-dtb`、`.dtbo` 叠加层及内核模块。下一步推进 Milestone 2 Pre-Flight 审计。 |
| 2026-11-30 / M2-Pre | `T2.2` | `manifests/slimming-hybris-18.1.xml`, `.github/workflows/02-hybris-hal-base.yml`, `.github/workflows/03-sfos-packages-and-rootfs.yml` | 核实 `TheMuppets/proprietary_vendor_oneplus` (`lineage-18.1`) 公开可用且含 `guacamole`/`sm8150-common`；修正 `slimming-hybris-18.1.xml` 中 12 条上游不存在的 `<remove-project>`；在 `02` 补齐 `droid-hal-device.inc` 所需的 Android 头文件目录归档；在 `03` 移除无效 `--non-interactive` 并修复 `yes` SIGPIPE `pipefail` 问题。准备推送 `build/hal-base` 触发 Stage 2。 |
| 2026-12-01 / M2-Fix | `C1.5` 修复 | `.github/workflows/02-hybris-hal-base.yml` | 唯一固定 SHA 的 AOSP gas 仓浅拉取通过。推送触发默认启用裁剪，浅同步失败后定向低并发重试，双写日志并输出磁盘用量及末尾 100 行。Release 显式指定仓库与默认分支目标，复用同名 Release，过滤空文件，Actions Artifacts 兜底。`actionlint` 返回 0，云端尚未重跑，未执行 `git push`。 |
| 2026-12-01 / CI-2 | `T2.1`, `T2.3` | `46550752647`, `.github/workflows/02-hybris-hal-base.yml` | Run `46550752647` 证实 Step 7 `repo sync` 与 Step 8 4 份补丁全部成功；Step 9 因 `/` 仅剩 1.3GB 触发 `dpkg` `No space left on device`。已将 `root-reserve-mb` 增至 `14336`，在 Step 8 后删除 `.repo` 释放 ~25–30GB 给 `out/`，并改为 `--no-install-recommends` 精简容器包且限制 `ccache -M 8G`。准备重推 `build/hal-base`。 |
| 2026-12-01 / CI-3 | `C1.5` 修复 | `46553758645`, `.github/workflows/02-hybris-hal-base.yml` | Run `46553758645` 证实空间与容器依赖修复已生效（`apt-get` 与 `ccache -M 8G` 成功），随后因 `su -m builder` 内启用 `set -euo pipefail` 在 `source build/envsetup.sh` 第 375 行触发 `ZSH_VERSION: unbound variable`。已将内部 `set -euo pipefail` 改为 `set -eo pipefail`（移除 `-u`），准备重推 `build/hal-base`。 |
| 2026-12-01 / CI-4 | `C1.5` 卡死加固 | `46566746727`, `.github/workflows/02-hybris-hal-base.yml` | Run `46566746727` 自 `03:12:55Z` 起卡在 Step 6 (`Install Host Repo & Container Tools`) 逾 4 小时。已在工作流顶层增加 `concurrency`（`cancel-in-progress: true`），并为 Step 6 补充 `timeout-minutes: 10`、`DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a`、`dpkg` 非交互参数与 `curl` 重试/超时保护，准备重推 `build/hal-base`。 |
| 2026-12-01 / CI-5 | `C1.5` 修复 | `46599050200`, `manifests/slimming-hybris-18.1.xml` | Run `46599050200` Step 1–8 与 Soong bootstrap `182/182` 均已通过，`soong_build` 因裁剪清单移除 `platform/test/vts` 导致缺失 `VtsHalProfilerDefaults`/`VtsHalDriverDefaults`/`vts_proto_fuzzer_default` 而失败。已从 `manifests/slimming-hybris-18.1.xml` 移除 `platform/test/vts`，准备重推 `build/hal-base`。 |
| 2026-12-02 / CI-6 | `C1.5` 修复 | `46605619239`, `.github/workflows/02-hybris-hal-base.yml`, `manifests/slimming-hybris-18.1.xml` | Step 1–8 与 Soong bootstrap 通过。Step 9 的 `soong_build` 因裁剪移除 CTS 和 VTS HAL/fuzz 仓库，缺失 4 个 defaults 模块并报 30 个错误。推送与手动触发默认使用完整浅同步清单，手动启用裁剪时也保留这三个仓库。待云端重跑验证。 |
| 2026-12-02 / CI-7 | `C1.5` 修复 | `46783383260`, `manifests/guacamole.xml`, `.github/workflows/02-hybris-hal-base.yml` | Run `46783383260` 报错从 30 处锐减至 2 处：`hardware/oneplus/{KeyHandler,doze}` 缺少 `org.lineageos.settings.resources`（`snippets/lineage.xml` 将其注释）。已在 `manifests/guacamole.xml` 补齐 `packages/resources/devicesettings`；并在 `02` 顺带修复 3 个前置隐患：Step 8 执行官方 `hybris-patches/apply-patches.sh --mb`、Step 9 导出 `PORT_ARCH=aarch64` 供 `droidmedia` 目标探测、挂载 `/mnt/habuild/tmp:/tmp` 避免编译期撑爆 `/` 分区。准备重推触发 Run #8。 |
| 2026-12-02 / CI-8 | `C1.5` 修复 | `46786746956`, `manifests/guacamole.xml` | Run `46786746956` Soong 全部通过并进入 Kati（`217/413`），因上游 `chromium-webview_patches` `main` 分支于 2025-03-30（`091983e`）将 `Android.mk` 改名为 `os_pickup.mk`，`hybris-18.1` 清单的 `<linkfile src="Android.mk">` 悬空致 `ckati` 失败。已在 `manifests/guacamole.xml` `remove-project` 后锁定至改名前父提交 `aa26780`（含 `Android.mk`/`CleanSpec.mk`/`README`）。准备重推触发 Run #9。 |
| 2026-12-02 / CI-9 | `C1.5` 修复 | `46789318978`, `manifests/guacamole.xml`, `.github/workflows/02-hybris-hal-base.yml` | Run `46789318978` Steps 1–8、Soong、Kati `416/416` 与打包规则均通过，Ninja 阶段报 `hybris-hal` 依赖 `libui_compat_layer` 无构建规则。核实 `mer-hybris/android` `hybris-18.1`（及 17.1）上游清单从未包含 libhybris（传统由 HADK 手动 clone），`libsurfaceflinger` 已由 frameworks/native 提供、其余 `hybris-hal` 依赖均在树内。已在 `manifests/guacamole.xml` 引入 `sailfishos-mirror/libhybris` 挂载 `external/libhybris` 并锁定 `7079712a`（与 `libhybris/libhybris` 最新提交一致，`.gitmodules` 为空无 submodule）；核查 6 个 `compat/*/Android.mk` 全部模块名（`libui/hwc2/camera/input/media/sf_compat_layer` 等）与现有仓库无冲突、依赖（frameworks/av、hardware/interfaces composer@2.1–2.4 等）均在 `hybris-18.1` 清单内。Step 10 打包清单同步加入 `external/libhybris` 源码树（Phase 5 Platform SDK 侧构建 libhybris/droidmedia RPM 时 sb2 编译需要；其编译产物已由 `out/.../system` 覆盖）。准备重推触发 Run #10。 |
| 2026-12-02 / CI-10 | `C1.5` 卡死根治 | `46821361086`, `.github/workflows/02-hybris-hal-base.yml` | Run `46821361086` 在 Step 6 触发 `timeout-minutes: 10`（与 Run #4 同源：GitHub `ubuntu-22.04` 宿主机 `/etc/apt/sources.list.d/` 第三方源偶发卡死无超时 `apt-get update`）。已改为按需检测预装工具（`curl`/`git`/`python3`/`zstd`/`pigz` 均已预装时直接跳过 `apt-get`），缺包时通过 `-o Dir::Etc::sourceparts="-"` 忽略第三方源并强制 15 秒 APT 超时，同时软链 `python3` 到 `/usr/local/bin/python`。准备重推触发 Run #11。 |
| 2026-12-02 / CI-11 | `C1.5` Runner 防失联加固 | `46823799924`, `.github/workflows/02-hybris-hal-base.yml` | Run `46823799924` Step 1–8 全绿（Step 6 秒过）且 Step 9 顺利通过 Soong/Kati/Ninja 持续编译 47 分钟后触发 `The hosted runner lost communication with the server`。定位双根因：(1) 新版 Runner `/mnt` 与 `/` 同盘，`maximize-build-space@v10` 默认 `temp-reserve-mb: 100` 把 `root-reserve-mb` 吃光仅剩 `1.3GB`；(2) `docker run` 未限制内存/日志且 `make -j$(nproc)` 占满 4 核。已改为 `root-reserve-mb: 12288` + `temp-reserve-mb: 10240` + `swap-size-mb: 10240`、容器增加 `--log-driver=none --memory=13g --memory-swap=22g`、设置 `_JAVA_OPTIONS=-Xmx4g`、`ccache -M 6G`、`make -j3`，且日志统一仅写入 `/mnt/habuild/out_release/`。准备重推触发 Run #12。 |
| 2026-12-02 / CI-12 | `C1.5` 同步防卡死 | `46833259069`, `.github/workflows/02-hybris-hal-base.yml` | Run `46833259069` 在 Step 7 (`repo sync`) 挂起逾 38 分钟（Run #11 同清单仅 12m54s），判断为上游 git HTTP 拉取偶发死连接。已为 Step 7 增加 `timeout-minutes: 35` 及 `git config --global http.lowSpeedLimit 1000` / `http.lowSpeedTime 120` 断链自动重试保护，并将 `root-reserve-mb` / `temp-reserve-mb` / `swap-size-mb` 微调为 `10240 / 8192 / 8192`（兼顾 `/` 8GB 裕度与 `/mnt/habuild` +4GB 编译盘空间），推送触发 Run #13（经 `concurrency` 自动取消 Run #12）。 |
| 2026-12-04 / CI-13 | `C1.5` Runner 失联根治 | `46839115996`, `.github/workflows/02-hybris-hal-base.yml` | Run #11/#12/#13（`46839115996`）先后在 `repo sync` / `ninja` 重负载阶段触发 `The hosted runner lost communication with the server`。从 Run #9 `df -h` 定位根因：新版 GitHub `ubuntu-22.04` Runner 仅单块 146GB `/dev/root`（无独立 `/mnt` 盘），`maximize-build-space@v10` 在 `/dev/root` 上创建 `/pv.img` + `/mnt/tmp-pv.img` 两个巨型 loop 文件、以 LVM-over-loop-over-ext4 跑构建盘+swap，导致根盘耗尽与内核 I/O 停滞、重负载下 Runner.Worker 失联。已移除该 action，改为原生 bash 步骤：关闭并删除 `/mnt/swapfile`，删除 `/usr/share/dotnet`、`/usr/local/lib/android`、`/opt/ghc`、`/opt/hostedtoolcache/CodeQL`、`/usr/local/.ghcup` 及 `docker image prune -a` 释放约 40GB，在 `/dev/root` 原生创建 8GB `/swapfile`（fallocate/chmod 600/mkswap/swapon）；`/mnt/habuild` 保持为构建目录（原生落盘 `/dev/root`，约 105GB+ 可用，与 Docker/Runner 无缝共享）。Step 7 `timeout-minutes: 35` 与 `http.lowSpeedLimit/Time`、Step 9 `--log-driver=none --memory=13g --memory-swap=20g`、`_JAVA_OPTIONS=-Xmx4g`、`make -j3` 全部保留。准备重推触发 Run #14。 |
| 2026-12-04 / Stage3-PreFlight | `C1.6` 预检修复 | `.github/workflows/03-sfos-packages-and-rootfs.yml`, `.github/workflows/02-hybris-hal-base.yml`, `rpm/droid-hal-guacamole.spec`, `hybris/droid-configs/rpm/droid-config-guacamole.spec`, `hybris/droid-configs/patterns/*`（yaml→`.inc` 元包迁移）, `hybris/droid-hal-version-guacamole/rpm/droid-hal-version-guacamole.spec` | 依据上游 `droid-hal-device`/`droid-hal-configs`/`droid-hal-version` 真实源码逐项审计修复：**03 workflow**：(1) zstd 步骤改为 `command -v` 探测+仅缺失时 `-o Dir::Etc::sourceparts=-` 15s 超时 APT（同 Run #10 教训）；(2) `/mnt/sfos_work` 改 `sudo mkdir`+`chown`；(3) 补 `concurrency` 组、`--log-driver=none`、gh 命令全部显式 `--repo`/`--target`（含 create 竞态兜底，对齐 02）；(4) 容器内补 sudo 透传 shim（root 下无 sudo 会让 `sudo mic create` 等直接失败）、对无 `.git` 的 `external/{libhybris,droidmedia}` 补 git init+tag（`get_package_version` 依赖 `git describe --tags`，Run 产物已剔除 .git）、mic 产物按 `--outdir`/`--pack-to` 真实路径收集（原 `sfe-guacamole-*/*` 目录不存在）、日志经 `find` 收集。**02 workflow**：`PACK_PATHS` 补 `--droid-hal` 硬依赖——整棵 `obj/KERNEL_OBJ`（.config/kernel.release/modules.builtin）、`obj/ROOT/hybris-boot_intermediates`（boot-initramfs.gz）、`obj/include`、`kernel`、`build/make`（version_defaults.mk + fs_config_generator.py）、`hybris/mer-kernel-check`，并排除 `vmlinux*`/`*.cmd` 控制体积。**spec/patterns**：`droid-hal-guacamole.spec` 补 `droid_target_aarch64 1`（缺失时 %build 直接 exit 1）、`have_custom_img_recovery 1`（Stage 2 无 hybris-recovery.img）、`enable_dtbo_update 1`、`straggler_files` 去 `/apex`（inc 自带 `%dir /apex` 会文件冲突）、删无效 `rpm_device/rpm_vendor/have_vendor_partition/android_version_major` 冗余宏、`QCOM_BSP/QTI_BSP` 改由 inc 从 BoardConfig 自动检测；patterns 由旧 yaml 迁移为 `patterns-sailfish-device-{adaptation,configuration}-guacamole.inc` 元包（`--gg`/`--mic` 探测的 `patterns-sailfish-device-adaptation-$DEVICE.inc` 必须存在，`gstreamer1.0-droid` 与 `droid-hal-kernel-modules` 必须在其中）；`droid-config-guacamole.spec` 删无效 `have_modem/Provides`、由 spec include 元包；version spec 改 `have_vibrator_binder 1`（Q HIDL 震动）并补 `vendor_pretty`。校验：actionlint 0 错、`py_compile`/`bash -n` 通过、YAML/XML 解析通过、全仓 CRLF 检查通过。待 Stage 2 Run #14 出包后推送 `build/sfos-image` 触发首轮 Stage 3。未执行 `git commit/push`。 |
| 2026-12-04 / CI-14 | `C1.5`, `T3.7`, `T4.1`, `T4.2`, `T4.6`, `T5.1`–`T5.8` | Run `47242932046`（commit `d0752ba`）, Release `hal-base-hybris-18.1`（`guacamole-hybris-hal-base.tar.zst` 308.2MB, `hybris-boot.img` 58.2MB） | Stage 2 Run #14 全绿：`make -j3 hybris-hal droidmedia` 27580/27580 targets 100%（01:35:13，总时长 1h45m），Post Restore ccache 成功，Release 已发布；Step 10 tar 剔除 `vmlinux*`/`*.o`/`*.cmd` 控体积至 308.2MB（远低于 2GB 限制）。下一步：推送 `main`（`3d1373c` 含完整 Stage 3 PACK_PATHS）到 `build/hal-base` 跑暖 ccache Run #15，随后立即触发 Stage 3（`build/sfos-image`）。未执行 `git commit/push`。 |
| 2026-12-04 / Phase6-Scripts | T0.3/T6.4/T6.6/T6.7 工具就绪 | `scripts/backup-guacamole-partitions.ps1`, `scripts/flash-guacamole-slot-a.ps1`, `scripts/collect-firstboot-diagnostics.sh`, `scripts/README.md` | Phase 0/Phase 6 真机工具四件套：备份 12 分区（严校验 `guacamole`、`by-name` 只读、SHA256SUMS、`-DryRun`）；防砖刷机（红线分区硬编码黑名单+计划自检、`-Mode DryRun/TestBoot/FlashBoot/DisableAvb`、`-ConfirmFlash` 门禁）；首启只读诊断打包 `tar.gz`。`Parser::ParseFile`×2 PASS、`bash -n` PASS、全部 LF（`.gitattributes` 已含 `*.sh eol=lf`）。真机尚未执行，T0.3/T6.4/T6.6/T6.7 待实跑后再勾选。未执行 `git commit/push`。 |
| 2026-12-04 / Stage3-CI1 | `C1.6` 修复 | `.github/workflows/03-sfos-packages-and-rootfs.yml` | Stage 3 Run #1（`47272952696`）两问题修复：(a) Step 8 被 SKIP——push 事件下 `inputs.publish_release` 为空串被 `!= false` 判 false，已改 `(github.event_name == 'push' \|\| inputs.publish_release) && 'true' \|\| 'false'`，push 必发布；(b) Step 6 仅 2m30s 假绿 exit 0、artifact 仅 23.7MB（hybris-boot.img+日志，无 rootfs）——根因：已核实镜像 Dockerfile `USER mersdk`（免密 sudo），原脚本裸 `zypper refresh/install` 无 root 权限失败被 `\|\| true` 掩盖（`createrepo_c` 等未装上），`build_packages.sh` 早期失败后 `docker run \| tee` 无 pipefail 被 tee 退出码 0 掩盖。修复：外层 `set -eo pipefail` 并捕获 docker 退出码；容器开头输出 whoami/id/HOME/env/`sb2-config -l`/`ls /srv/mer/targets` 诊断；sudo 分支处理（root 装 shim、非 root 校验免密 sudo 后 zypper 全部加 sudo）；显式 export ANDROID_ROOT/VENDOR/DEVICE/PORT_ARCH/RELEASE/EXTRA_NAME（`~/.hadk.env` 的 CI 等价物，上游 `--mic` 要求 RELEASE 非空）；docker run 后 `ls` output 并在无 `*.tar.bz2`/`*.zip` rootfs 时 exit 1（Step 7/8 `if: always()` 仍上传 `sfos_rpm_mic.log` 与 `*.log` 到 sfos-build-latest）。actionlint 0 错、全 LF，未执行 `git commit/push`。 |
| 2026-12-04 / Stage3-CI2 | `C1.6` 修复 | `.github/workflows/03-sfos-packages-and-rootfs.yml` | Stage 3 Run #2（`47275084155`）权限根因修复：mersdk(uid 100000) 对宿主 runner(uid 1001) 挂载的 `/android`、`/output` 无写权限，`git init` 与 `build_packages.sh` 写 `external/libhybris/.git`、`hybris/mw`、`droid-local-repo`、`droid-hal-guacamole.log` 全线 Permission denied。修复：(a) 容器内 sudo 验证后、`tag_local_tree` 前 `sudo chown -R $(id -u):$(id -g) /android /output`；(b) sb2 Target 映射加固——`oneplus-guacamole-aarch64` 缺失时由 `SailfishOS-4.6.0.13-aarch64` 复制映射（先 `rm -rf` 防半成品），原目标带 `.default` 时 `sb2-config -d` 同步设默认，映射后打印 `ls -la ~/.scratchbox2` 与 `sb2-config -l`；(c) docker run 后（成败皆然、产物判定与上传前）宿主 `sudo chown -R $USER:$USER /mnt/sfos_work/output`，保障 upload-artifact 与 gh release upload 可读。actionlint 0 错、内外层 `bash -n` 通过、内层脚本零单引号、全 LF，未执行 `git commit/push`。 |
| 2026-12-04 / Stage3-CI3 | `C1.6` 修复 | `.github/workflows/03-sfos-packages-and-rootfs.yml` | Stage 3 Run #3（`47277522014`）sb2 路径映射根因修复：chown/zypper/`tag_local_tree`/sb2 Target 映射均成功，mb2 构建 `rpm/droid-hal-guacamole.spec`（aarch64-meego-linux-gnu）时报 `Unable to open /android/.mb2/spec: No such file or directory`——根因：sb2 只把 `/home`（`/home/mersdk/...`）与 `/tmp` 映射进 target 根，任意顶层路径（`/android`）在 target 内不存在。修复：(a) 挂载点改 `-v /mnt/sfos_work/android:/home/mersdk/hadk`、`ANDROID_ROOT=/home/mersdk/hadk`，容器内 `sudo chown -R $(id -u):$(id -g) /home/mersdk/hadk /output`；(b) 构建前以 `sb2 -t $HADK_TARGET ls -la $ANDROID_ROOT/rpm` 验证 target 内构建树可见（不可见即 FATAL 并打印 sb2 视角诊断），sb2 Target 存在性判断改宽容正则 `^${HADK_TARGET}(\.default)?$`（`sb2-config -l` 列 default 目标带 `.default` 后缀，原 `grep -qx` 精确匹配会误判缺失而重复重建映射；已核实上游 util.sh 的 mb2 用 `-t $VENDOR-$DEVICE-$PORT_ARCH` 显式指定 target，不依赖 `.default`，但仍同步设默认以利裸 sb2 诊断）；(c) 容器脚本内加 EXIT trap——`find $ANDROID_ROOT -maxdepth 3 -name "*.log"` 始终复制到 `/output`，`set -e` 下 `build_packages.sh` 失败也不再丢失 `droid-hal-guacamole.log` 等日志（Step 7/8 `if: always()` 可正常上传）。actionlint 0 错、内外层 `bash -n` 通过、内层脚本零单引号、全 LF，未执行 `git commit/push`。 |
| 2026-12-04 / Stage3-CI4 | `C1.6` 修复 | `.github/workflows/03-sfos-packages-and-rootfs.yml`, `.github/workflows/02-hybris-hal-base.yml` | Stage 3 Run #4（`47280229793`）build/core 符号链接根因修复：sb2 路径问题已解（mb2 正常进入构建），`mer_verify_kernel_config` 0 errors 通过，随后 droid-hal-device.inc 失败——`./build/core/version_defaults.mk` 不存在导致 `android_version_major` 宏为空，usergroupgen（fs_config_generator.py 生成 usergroup.config）报 `android_id_count` 未声明。根因：AOSP 源码树惯例 `build/core -> make/core` 符号链接，Stage 2 归档只打包了 `build/make`（tar 未保留树外/相对符号链接语义），Stage 3 解包后 `build/core` 缺失。修复：(a) 03 Step 5 解包后 `cd /mnt/sfos_work/android` 立即补链 `[ -d build/make/core ] && [ ! -e build/core ] && ln -s make/core build/core`，并检查 `build/make/tools/fs_config/fs_config_generator.py` 存在（缺失发 `::warning::`）且 `chmod +x` 保证可执行位；(b) 02 Step 10 `PACK_PATHS` 在 `build/make` 旁补 `build/core`，未来 Stage 2 归档直接保留符号链接。actionlint 0 错、Step 5/Step 6 脚本 `bash -n` 通过、全 LF（0 CR），未执行 `git commit/push`。 |
| 2026-12-04 / Stage3-CI5 | `C1.6` 修复 | `.github/workflows/03-sfos-packages-and-rootfs.yml` | Stage 3 Run #5（`47283205889`）python 解释器根因修复：`build/core -> make/core` 符号链接修复已生效（`mer_verify_kernel_config` 0 errors、`android_version_major=11` 正常推导），随后 droid-hal-device.inc 调 `build/make/tools/fs_config/fs_config_generator.py` 报 `/usr/bin/env: python No such file or directory`——根因：该脚本 shebang 为 `#!/usr/bin/env python`，而 Sailfish 4.6.0.13 的 sb2 tooling/target 内只有 `python3` 没有 `python`。修复：(a) 03 Step 5 宿主侧解包后 `find build/make/tools/fs_config system/core/mkbootimg -name "*.py" | xargs -r sed -i 1s|\|^#!/usr/bin/env python$\|#!/usr/bin/env python3\|` 统一重写 shebang；(b) Step 6 容器内 `build_packages.sh` 之前对 `/usr/bin`、`/srv/mer/toolings/SailfishOS-$RELEASE/usr/bin`、`/srv/mer/targets/$SDK_TARGET/usr/bin` 三处（仅当 `python3` 存在时）`sudo ln -sf python3 python` 兜底，并打印 `sb2 -t $HADK_TARGET python --version` 预构建检查。校验：actionlint 0 错、Step 5/6 内外层脚本 `bash -n` 通过、Step 6 内层脚本零单引号、全 LF（0 CR），未执行 `git commit/push`。 |
| 2026-12-04 / Stage3-CI6 | `C1.6` 修复 | `.github/workflows/03-sfos-packages-and-rootfs.yml`, `.github/workflows/02-hybris-hal-base.yml` | Stage 3 Run #6（`47286003432`）fs_config_generator.py Python 2 语法根因修复：Run #5 的 shebang 修复使其进入真实执行后，hybris-18.1 树内该脚本本身仍是 Python 2（print 语句 + import ConfigParser），在 sb2 的 Python 3.8.18 下报 `SyntaxError: Missing parentheses in call to print`。修复：03 Step 5 以 pinned commit（LineageOS/android_build `216978e7`）`curl -fsSL` 下载 Python 3.8 原生版覆盖树内旧版，`chmod +x` 并宿主冒烟验证 `aidarray ... android_filesystem_config.h` 输出含 `android_id_count`。主动补缺（审计 droid-hal-device.inc 发现）：`android_version_major >= 11` 时 `%install` 安装 `system/tools/mkbootimg/mkbootimg.py` 而 Stage 2 PACK_PATHS 未含——02 Step 10 补 `system/tools/mkbootimg`（紧随 system/core）；03 Step 5 对存量归档缺失时浅克隆 LineageOS `lineage-18.1` 兜底（剔除 .git），并与 build/make/tools/fs_config、system/core/mkbootimg 并列纳入 shebang python->python3 重写。校验：actionlint 0 错、Step 5/6 内外层脚本 `bash -n` 通过、Step 6 内层脚本零单引号、全 LF（0 CR），未执行 `git commit/push`。 |
| 2026-12-04 / Stage3-CI7 | `C1.6` 修复 | `.github/workflows/03-sfos-packages-and-rootfs.yml`, `.github/workflows/02-hybris-hal-base.yml`, `rpm/droid-hal-guacamole.spec` | Stage 3 Run #7（`47289764209`）com.android.runtime.apex 根因修复：%build 100% 通过、%install 装好 mkbootimg/simg2img/img2simg/root/system 后，droid-hal-device.inc 744-771 行（android_version_major >= 11 分支）找 `out/target/product/guacamole/apex/com.android.runtime/lib{,64}/bionic/libc.so` 失败——Stage 2 PACK_PATHS 未含 `out/.../apex`，但归档内有 `system/apex/com.android.runtime.apex`（标准 Android 11 ZIP，含 ext4 apex_payload.img 与 lib{,64}/bionic/lib{c,m,dl,dl_android}.so 及 bin/linker*）。修复：03 Step 5（shebang 重写后、mkdir rpm hybris 前）缺失 `apex/.../libc.so` 且存在 `.apex` 时，子 shell + EXIT trap（卸载+清理临时目录）内 python3 zipfile 解出 apex_payload.img、`sudo mount -o loop,ro` 只读挂载、`cp -a` 整树拷入 `apex/com.android.runtime/`、卸载后 `sudo chown -R $USER:$USER`，并 `ls -la` 验证 lib/lib64 两处 libc.so；02 Step 10 PACK_PATHS 在 root 后补 `out/target/product/guacamole/apex`（未来归档直达，03 兜底自动跳过）。主动加固（Run #7 rsync 日志 309-349 行，rpmbuild unpackaged files 预防）：`straggler_files` 移除 `/odm`（`_remove_cruft` 仅当 /odm NOT in straggler_files 才删 /odm 及其内部 8 个符号链接，列入反而漏删）并补齐 18 条 Android 11 root 残留（/acct /bugreports /cache /config /d /data_mirror /debug_ramdisk /linkerconfig /metadata /mnt /oem /postinstall /product /sdcard /storage /system /system_ext /vendor）；/apex /data /default.prop /dev /proc /sys /res 恒不列出。校验：actionlint 0 错、Step 5/6 内外层脚本 `bash -n` 通过、Step 6 内层脚本零单引号、全 LF（0 CR），未执行 `git commit/push`。 |
