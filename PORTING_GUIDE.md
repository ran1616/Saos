# OnePlus 7 Pro (`guacamole`) Sailfish OS 完整移植工程总控蓝图

> **文档定位**：本套工程手册（共 9 份 Markdown 文档）专为 **AI Coding Agent** 编写，用于指导将 **Sailfish OS（旗鱼系统）** 基于 **HADK（Hardware Adaptation Development Kit）+ `libhybris`** 架构移植到 **OnePlus 7 Pro（代号 `guacamole`，SoC 为高通骁龙 855 `sm8150`）**。  
> **核心工作哲学**：**真实案例源码对标（Diff-Driven Porting） → 原子任务门禁（`T0.1`–`T8.4`） → 最小改动验证（One-Change-One-Verify）**。

---

## 1. AI Agent 协作协议与上下文按需加载规则（Context Routing Protocol）

为防止下游 AI 在长达数周的移植工程中出现“上下文窗口溢出”、“跳步破坏状态”或“凭空编造配置文件”等问题，所有接手本项目的 AI 必须严格遵守以下执行协议：

### 1.1 会话启动与上下文路由协议
1. **每次新会话必读**：
   - 先读取本总控文件 [PORTING_GUIDE.md](./PORTING_GUIDE.md) 的第 1–4 节；
   - 再读取实时进度文件 [STATE.md](./STATE.md)，确认当前处于哪个 `Phase` 与具体原子任务编号（如 `T3.3`）、当前锁定基线方案及阻塞项。
2. **严格按需加载子手册（严禁一次全量读入无关子手册）**：
   - 仅读取当前任务所属的 `docs/0X-*.md` 子文档；
   - 未通过当前任务与当前 `Phase` 的 `Exit Criteria（验收门禁）` 之前，**严禁跨阶段执行后续命令**。
3. **Diff-Driven 强制原则**：
   - 凡涉及修改 `defconfig`、`.spec`、`.inc`、`udev` 规则、`ofono`、`pulseaudio`、`mce`、刷机脚本时，必须先用 `rg` 在本地 `references/` 对标仓库中搜索同名或同功能文件，对比后再生成 `guacamole` 专属版本。
4. **单次原子化提交与日志留痕**：
   - 所有关键命令的标准输出/报错输出必须通过 `tee` 留存到 `logs/`；每完成 1 个原子任务，更新 [STATE.md](./STATE.md) 勾选框与产物校验和。

### 1.2 四大绝对安全红线（Safety Redlines）

> [!CAUTION]
> 以下红线属于硬件/校准不可逆风险，**任何 AI 生成的脚本或命令只要触及以下任一禁区，必须立即中止执行！**

1. **高危底层与出厂校准分区绝对禁写令**：
   - 严禁在任何 `dd`、`fastboot flash/erase`、`parted`、`sgdisk` 或刷机脚本中修改、擦除或格式化以下分区：
     - **高通引导链分区**：`xbl_a/b`、`xbl_config_a/b`、`abl_a/b`、`tz_a/b`、`hyp_a/b`、`aop_a/b`、`devcfg_a/b`、`cmnlib*_a/b`、`keymaster_a/b`、`qupfw_a/b`
     - **基带与射频 NV 分区**：`modem_a/b`（仅允许只读挂载）、`modemst1`、`modemst2`、`fsg`、`fsc`
     - **出厂校准与机器身份分区**：**`persist`**（内含 Goodix 屏下光学指纹唯一光学校准矩阵、加速度计/陀螺仪/距感出厂标定参数，一旦丢失极难恢复）、`param`、`op2`、`ssd`
2. **严禁跨固件代际混刷（OxygenOS 11 vs OxygenOS 12.1）**：
   - **OxygenOS 11** 采用 **传统静态物理 A/B 分区**（`system_a/b`、`vendor_a/b` 均为独立物理 GPT 分区）。
   - **OxygenOS 12.1** 采用 **Retrofit Dynamic Partitions（改造式 `super` 动态分区）**，重新组织了逻辑分区映射。
   - **铁律**：选定基线后必须在 [STATE.md](./STATE.md) 锁定，**绝对禁止**在 OOS 11 固件底包上刷入为 OOS 12 构建的动态分区镜像，或反之！
3. **严禁未验证即直刷物理 `boot_a/b`**：
   - 早期内核与 `initrd` 调试**一律使用 `fastboot boot hybris-boot.img` 内存引导**。必须等到 USB RNDIS (`192.168.2.15`) 可连、Telnet/SSH 正常且未触发高通 `Qualcomm CrashDump Mode` 后，方可刷入当前活动槽位。
   - 构建可刷写 ZIP 时，必须参考 `sailfishos-oneplus6` 引入 **槽位锁（`SLOT_a` 文件名强制校验 + 设备代号强校验）**。
4. **硬件变体强校验（严防跨机型刷砖）**：
   - 本工程**仅适用于 OnePlus 7 Pro 4G 版（`guacamole`，具体型号 `GM1910` / `GM1911` / `GM1913` / `GM1917`）**。
   - **严禁**混用以下兄弟机型的设备树、内核 `dtb`/`dtbo` 或专有 blobs：
     - OnePlus 7（`guacamoleb`）
     - OnePlus 7 Pro 5G（`guacamoles` / `GM1925`，高通 X50 外挂基带与独立固件/设备树）
     - OnePlus 7T（`hotdogb`）与 OnePlus 7T Pro（`hotdog`，屏幕/相机模组驱动有差异）

---

## 2. 网上已有成功移植案例深度对标矩阵

由于一加 7 Pro (`guacamole`) 同时具备**一加特色硬件 + 骁龙 855 (`sm8150`) + 90Hz AMOLED + Goodix 屏下光学指纹 + 机械升降前摄**，没有任何单一仓库覆盖全部特性。下游 AI 必须将以下 **5 组真实开源社区成功/原型项目** 克隆至 `references/`，分模块精准“抄作业”。

### 2.1 五大真实开源参考案例全解

| 编号 | 参考机型与项目 | 维护者/组织 | 核心开源仓库地址 | 重点抄作业目标（对应 `guacamole` 痛点） |
| :--- | :--- | :--- | :--- | :--- |
| **Ref-1** | **OnePlus 6 / 6T** (`enchilada` / `fajita`) | `rinigus` 开创，`VerdandiTeam` (`Mister_Magister`) 维护 | `https://github.com/sailfishos-oneplus6/droid-config-enchilada`<br>`https://github.com/sailfishos-oneplus6/droid-config-fajita`<br>`https://gitlab.com/sailfishos-porters-ci/enchilada-ci` | **一加 A/B 防砖刷机逻辑（Slot B TWRP 刷入 `SLOT_a`）**、一加三段式静音滑块（`tri-state-key`）、双击唤醒（DT2W）、一加 AMOLED `mce` 配置、GitLab CI `.ks` 与 `.gitlab-ci.yml`。 |
| **Ref-2** | **小米 9** (`cepheus`, 同款 `sm8150`) | Sailfish `cepheus` 社区维护组（已迭代至 Sailfish 4.x/5.x 日用版） | `https://github.com/sailfishos-cepheus/droid-config-cepheus`<br>`https://github.com/sailfishos-cepheus/droid-hal-cepheus`<br>`https://github.com/sailfishos-cepheus/android_kernel_xiaomi_sm8150` | **`sm8150` Linux 4.14 内核 `systemd` 补丁集**、`sm8150` 多摄 `gst-droid` 与 `pulseaudio-modules-droid-hidl` 组合、高通双卡 `ofono` binder 配置、AMOLED + Goodix 屏下光学指纹（UDFPS）实践。 |
| **Ref-3** | **Poco X3 Pro** (`vayu`, 同款 `sm8150`) | `Verevka` | `https://github.com/SailfishOS-vayu/sfos-adaptation-vayu`<br>`https://github.com/SailfishOS-vayu/droid-config-vayu`<br>`https://gitlab.com/sailfishos-porters-ci/vayu-ci` | **高刷屏幕（90Hz/120Hz）HWC2 合成参数与防黑屏/防撕裂环境变量**、Android 11–13 (`hybris-18.1`/`20.0`) 现代 `linkerconfig`/APEX/VNDK overlay 组织方式。 |
| **Ref-4** | **Sony Xperia 1 / 5** (`griffin` / `bahamut`, `kumano`) | `mer-hybris` 社区 | `mer-hybris` 生态下 `droid-config-griffin` / `droid-config-bahamut` | **官方级骁龙 855 (`sm8150`) 纯 64 位（`PORT_ARCH="aarch64"`）编译宏基准**、`droid-hal-device.inc` 参数与标准图形栈环境变量。 |
| **Ref-5** | **OnePlus 7 Pro / 7T Pro** 原型与驱动逆向 | `xreactx` / `ZedDoesCoding` / `Sr-0w` | `https://github.com/xreactx/droid-config-guacamole`<br>`https://github.com/xreactx/droid-hal-guacamole`<br>`https://github.com/xreactx/droid-hal-version-guacamole`<br>`Sr-0w/hotdog-linux-bringup` | 提取 `guacamole` 早期 HADK 包骨架与分辨率参数（**不可直接老旧分支编译，仅作骨架参考**）；交叉核对一加 7/7T Pro 面板背光与**升降前摄步进电机霍尔限位驱动**节点。 |

### 2.2 一键初始化 `references/` 对标库与 `ripgrep` 检索指令

```bash
mkdir -p references logs backups patches && cd references
git clone --depth=1 https://github.com/sailfishos-oneplus6/droid-config-enchilada.git op6-droid-config
git clone --depth=1 https://gitlab.com/sailfishos-porters-ci/enchilada-ci.git op6-ci
git clone --depth=1 https://github.com/sailfishos-cepheus/droid-config-cepheus.git cepheus-droid-config
git clone --depth=1 https://github.com/sailfishos-cepheus/droid-hal-cepheus.git cepheus-droid-hal
git clone --depth=1 https://github.com/SailfishOS-vayu/droid-config-vayu.git vayu-droid-config
git clone --depth=1 https://github.com/SailfishOS-vayu/sfos-adaptation-vayu.git vayu-adaptation
git clone --depth=1 https://github.com/xreactx/droid-config-guacamole.git guacamole-legacy-config
git clone --depth=1 https://github.com/xreactx/droid-hal-guacamole.git guacamole-legacy-hal
```

下游 AI 在编写配置文件前，应执行如下对比搜索：
```bash
# 例：对比参考仓库中的 udev、ofono、pulseaudio、patterns、mce 配置
rg -n "tri-state|double_tap|panel0-backlight" references/op6-droid-config references/cepheus-droid-config
rg -n "pulseaudio-modules-droid|ofono-binder|bluebinder" references/cepheus-droid-config references/vayu-droid-config
rg -n "SLOT_a|vbmeta|boot_a" references/op6-droid-config references/op6-ci
```

---

## 3. 全局硬件拓扑、控制器地址与架构决策锁

### 3.1 OnePlus 7 Pro (`guacamole`) 关键内核硬件拓扑速查表

| 硬件子系统 | Linux 内核设备 / Sysfs 控制器真实路径 | 移植关键注意事项 |
| :--- | :--- | :--- |
| **SoC / 架构** | Qualcomm Snapdragon 855 (`sm8150`), `aarch64` | 强制全 64 位编译（`PORT_ARCH="aarch64"`） |
| **UFS 3.0 存储控制器** | `/sys/devices/platform/soc/1d84000.ufshc` | 分区软链在 `/dev/block/platform/soc/1d84000.ufshc/by-name/*` 与 `/dev/block/bootdevice/by-name/*` |
| **USB Type-C DWC3 UDC** | `a600000.dwc3` (`/sys/class/udc/a600000.dwc3`) | `usb-moded` / ConfigFS RNDIS 与 MTP 必须绑定此 UDC |
| **MDSS DRM 显示总线** | `/sys/devices/platform/soc/ae00000.qcom,mdss_mdp/drm/card0/card0-DSI-1/` | 含 `dimlayer_bl_en`（DC 调光）、`hbm` / `notify_fppress`、模式切换节点 |
| **AMOLED 主背光** | `/sys/class/backlight/panel0-backlight/` | `max_brightness` 通常为 `1023`（10-bit）或 `4095`，**绝非默认 `255`**，需写入 `mce` 配置 |
| **Adreno 640 GPU** | `/dev/kgsl-3d0` + `/dev/ion` / `/dev/dma_heap/*` | 必须通过 `udev` 赋予 `graphics` / `video` 组读写权限 |
| **升降前置摄像头电机** | `oneplus_motor`（步进电机 + 霍尔传感器，具体 sysfs 路径见源码 `device/oneplus/guacamole/camera_helper/`） | **重大发现**：LineageOS 用 Java 应用 `org.lineageos.camerahelper` 控制电机，Sailfish 无 Android Java 层，必须在 Phase 7B 编写原生 Python/C++ 守护进程替代！ |
| **三段式静音滑块** | `/sys/devices/virtual/switch/tri-state-key/state` 或 `/proc/tri-state-key/` + input `event*` | 常见状态码 `1`(顶-静音)/`2`(中-振动)/`3`(底-响铃)，需在真机用 `evtest`/`cat` 实测确认 |
| **双击唤醒 (DT2W)** | `/proc/touchpanel/double_tap_enable` | 写入 `1`/`0` 控制，需在 `mce` 中配置手势唤醒路径 |
| **Goodix 屏下光学指纹** | `persist` 分区保存出厂光学校准；内核 DRM HBM 联动 | 依赖 `sailfish-fpd-community` + Goodix HAL + 局部高亮蒙版 |

### 3.2 Android 基线方案对比与决策锁

| 维度 | **方案 A：`hybris-18.1` + LineageOS 18.1（推荐首版锁定）** | **方案 B：`hybris-20.0` + LineageOS 20.0（进阶路线）** |
| :--- | :--- | :--- |
| **对应官方底包** | **OxygenOS 11.0.9.1** | **OxygenOS 12.1 (H.38+)** |
| **分区架构** | **静态物理 A/B 分区**（独立 `system_a/b`、`vendor_a/b`、`boot_a/b`） | **Retrofit Dynamic Partitions（改造式 `super` 逻辑动态分区）** |
| **内核版本** | Linux 4.14 (`android_kernel_oneplus_sm8150`, `lineage-18.1`) | Linux 4.14 (`lineage-20.0`) |
| **挂载复杂度** | 低：直接通过 `by-name/vendor_a` 挂载，与 `cepheus`/`oneplus6` 完全对齐 | 高：需在 `initrd` 引入 `lptools`/`dm-linear` 映射逻辑卷 |
| **音频/RIL 中间件** | `pulseaudio-modules-droid-hidl` + `ofono-binder-plugin` 生态极成熟 | 部分 HIDL/AIDL 接口需额外打补丁 |
| **AI 执行建议** | **默认按方案 A 全线跑通**，完成后再视需要迭代至方案 B | 仅当需要 Android 13 最新 vendor blobs 时启用 |

### 3.3 系统全栈分层架构与冷启动时序图

```mermaid
flowchart TD
    HW["OnePlus 7 Pro 硬件层<br/>SM8150 / UFS 3.0 (1d84000.ufshc) / 90Hz AMOLED / Pop-up Motor / Goodix UDFPS"]
    KRN["Linux 4.14 内核层<br/>skip_initramfs 绕过补丁 + systemd/cgroups/namespace 补丁 + qca_cld3_wlan.ko"]
    INIT["hybris-boot Initramfs<br/>fixup-mountpoints -> 解析 androidboot.slot_suffix -> 挂载 /userdata 或 system_a + /vendor"]
    VND["Android /vendor 最小容器层 (droid-hal-init)<br/>hwservicemanager / qrtr-ns / pd-mapper / rmt_storage / per_mgr / qcrild / hwcomposer / motor HAL"]
    HYB["libhybris & Sailfish 桥接层<br/>EGL_PLATFORM=hwcomposer / droidmedia / gmp-droid / pulseaudio-modules-droid-hidl / ofono-binder-plugin / bluebinder"]
    SFOS["Sailfish OS 用户空间与特色守护进程<br/>systemd / Lipstick (Wayland) / mce / ngfd / ConnMan / oneplus-popup-camera-helper / oneplus-tristate-slider"]

    HW --> KRN --> INIT
    INIT --> SFOS
    INIT --> VND
    VND -->|"Binder / HIDL / Gralloc / Ion"| HYB
    HYB -->|"D-Bus / Wayland / PulseAudio"| SFOS
```

```mermaid
sequenceDiagram
    participant ABL as "Bootloader (ABL)"
    participant KRN as "Linux 4.14 Kernel"
    participant INIT as "hybris-boot /init"
    participant SYS as "Sailfish systemd"
    participant HAL as "droid-hal-init (/vendor)"
    participant UI as "Lipstick / mce / oFono"

    ABL->>KRN: 加载 boot_a + dtbo_a, 注入 androidboot.slot_suffix=_a & skip_initramfs
    KRN->>KRN: C 补丁忽略 skip_initramfs, 强制解包内嵌 initramfs
    KRN->>INIT: 执行 /init 与 fixup-mountpoints
    INIT->>INIT: 读取 slot_suffix, 挂载 rootfs (userdata/.stowaways 或 system_a)
    INIT->>SYS: switch_root /sbin/init (Sailfish systemd)
    SYS->>SYS: droid-mount-partitions.sh 挂载 vendor_a, modem_a, dsp_a, bluetooth_a, persist
    SYS->>HAL: 启动 droid-hal-init (仅拉起 hwservicemanager, QMI 链, HWC2, Audio/Camera HAL)
    HAL-->>UI: Binder/HIDL 就绪，加载 qca_cld3_wlan.ko
    UI->>UI: 启动 Lipstick (EGL_PLATFORM=hwcomposer) -> 屏幕点亮进入桌面
```

---

## 4. 全量 WBS 任务分解总索引（`T0.1` – `T8.4`）与子手册路由

下游 AI 必须严格按下列子手册顺序推进，并将实时状态登记在 [STATE.md](./STATE.md)：

| 阶段 | 子手册路由链接 | 涵盖原子任务范围 | 核心交付物与阶段门禁 |
| :--- | :--- | :--- | :--- |
| **Phase 0 & 1** | [01-phase0-1-env-backup-and-sdk.md](./docs/01-phase0-1-env-backup-and-sdk.md) | `T0.1` – `T1.6` | 真机型号核验、UFS LUN 解剖、双槽位 OOS 11.0.9.1 对齐、`persist` 等保命分区备份、Ubuntu 宿主 + Platform SDK + HABUILD `aarch64` 就绪 |
| **Phase 2 & 3** | [02-phase2-3-source-sync-kernel-and-sar.md](./docs/02-phase2-3-source-sync-kernel-and-sar.md) | `T2.1` – `T3.7` | `hybris-18.1` + `guacamole.xml` 清单、Vendor Blobs 完整提取、`mer_verify_kernel_config` 0 报错、`skip_initramfs` C 补丁、`fixup-mountpoints` 改造 |
| **Phase 4** | [03-phase4-hybris-hal-initrc-and-droidmedia.md](./docs/03-phase4-hybris-hal-initrc-and-droidmedia.md) | `T4.1` – `T4.7` | `make hybris-hal droidmedia` 编译通过、Android 11 `init.rc` 冲突服务裁剪（保留高通 QMI 链与一加电机服务）、`linkerconfig`/VNDK v30 验证 |
| **Phase 5** | [04-phase5-rpm-droid-configs-and-patterns.md](./docs/04-phase5-rpm-droid-configs-and-patterns.md) | `T5.1` – `T5.9` | `droid-hal-guacamole.spec`、`droid-config-guacamole` 全套 `sparse/` 覆盖文件、`udev` 规则、槽位感知分区挂载、YAML patterns 与全量 RPM 构建 |
| **Phase 6** | [05-phase6-rootfs-mic-ab-flashing-and-debug.md](./docs/05-phase6-rootfs-mic-ab-flashing-and-debug.md) | `T6.1` – `T6.7` | `mic` rootfs 打包、处理 `userdata` FBE 加密陷阱、一加 `SLOT_a` 防砖刷机脚本、`vbmeta` 禁校验、`fastboot boot` 试引导与 RNDIS/Telnet/ramoops 排错 |
| **Phase 7A** | [06-phase7a-display-modem-wifi-audio.md](./docs/06-phase7a-display-modem-wifi-audio.md) | `T7.1` – `T7.4` | 90Hz HWC2 点亮与 10-bit 背光（`max_brightness=1023`）、高通 QMI + 双卡 oFono 通话/4G、`qca_cld3_wlan` Wi-Fi 与 `bluebinder` 蓝牙、双扬声器音频路由 |
| **Phase 7B & 8** | [07-phase7b-camera-motor-slider-sensors-udfps-ci.md](./docs/07-phase7b-camera-motor-slider-sensors-udfps-ci.md) | `T7.5` – `T8.4` | 多摄与**原生前摄升降电机+跌落保护守护进程**、三段式静音滑块、DT2W、线性马达/传感器/GNSS、Goodix UDFPS 攻关、GitLab CI 自动构建与 OTA |
| **云端编译模式 (方案 A)** | [08-github-actions-cloud-build.md](./docs/08-github-actions-cloud-build.md) | `C1.1` – `C1.6` | **当前锁定编译模式**：Windows 本地 + GitHub Actions 免费三阶段流水线（`01-kernel` / `02-hybris-hal` / `03-sfos-image`）与实体 `rpm/`、`hybris/` 骨架 |
| **人工配合与 9008 救砖** | [09-human-operator-and-edl-unbrick.md](./docs/09-human-operator-and-edl-unbrick.md) | 人工前置/兜底 | **真机操作者必读**：人机分工边界、Windows USB RNDIS 驱动配置与高通 9008 / MSMDownloadTool 终极救砖流程 |

> **重要说明**：当前项目已锁定 **方案 A 云端编译架构**（见 [08-github-actions-cloud-build.md](./docs/08-github-actions-cloud-build.md)），仓库内已预先生成实体 `rpm/`、`hybris/droid-configs/`、`hybris/droid-hal-version-guacamole/`、`patches/` 与 `.gitattributes`（强制 LF 换行符）。但 **严禁将 `backups/`（含 `persist.img`、`modemst1/2.img`）推送至公开 GitHub 仓库**！

---

## 5. 全局应急救砖与跨阶段排错决策矩阵

| 紧急症状 / 报错特征 | 最可能根因 | 立即执行的止损/排查动作 | 详查子手册 |
| :--- | :--- | :--- | :--- |
| **`repo sync` 报子模块校验失败** | 误加了 `--fetch-submodules` | 清理异常仓库并去掉 `--fetch-submodules` 重同步 | [子手册 02](./docs/02-phase2-3-source-sync-kernel-and-sar.md) |
| **卡一加 Logo 无任何 USB 设备** | 未绕过 `skip_initramfs` 或 `vbmeta` 拦截 | 切回 Slot B TWRP 读取 `/sys/fs/pstore/console-ramoops-0` | [子手册 02](./docs/02-phase2-3-source-sync-kernel-and-sar.md) / [05](./docs/05-phase6-rootfs-mic-ab-flashing-and-debug.md) |
| **Qualcomm CrashDump Mode** | 刷错槽位、跨 OOS11/12 混刷或双槽底层固件不一致 | 音量上+电源强制进 Fastboot；绝不盲刷，核对槽位与 `copy-partitions` | [子手册 01](./docs/01-phase0-1-env-backup-and-sdk.md) / [05](./docs/05-phase6-rootfs-mic-ab-flashing-and-debug.md) |
| **RNDIS 通但 rootfs 找不到** | `userdata` 开启了高通 FBE 加密 (`fileencryption=ice`) 或 `fixup-mountpoints` 路径错误 | Telnet `192.168.2.15:2323` 查 `dmesg`；在 TWRP Format Data 解除 FBE | [子手册 05](./docs/05-phase6-rootfs-mic-ab-flashing-and-debug.md) |
| **SSH 通但屏幕黑屏/闪退** | `mce` 背光最大值 `255` 溢出、`linkerconfig` 报错或 `kgsl-3d0` 权限不足 | 停 `lipstick` 跑 `test_hwcomposer` + `logcat` | [子手册 03](./docs/03-phase4-hybris-hal-initrc-and-droidmedia.md) / [06](./docs/06-phase7a-display-modem-wifi-audio.md) |
| **Wi-Fi 与蜂窝基带双双失联** | `qrtr-ns`、`pd-mapper`、`rmt_storage`、`per_mgr` 未运行或 `/vendor/firmware_mnt` 未挂载 | `ps aux \| grep -E "qrtr\|pd-mapper\|rmt"` 与 `mount \| grep firmware` | [子手册 04](./docs/04-phase5-rpm-droid-configs-and-patterns.md) / [06](./docs/06-phase7a-display-modem-wifi-audio.md) |
| **切换前摄黑屏且摄像头不弹出** | 缺少 LineageOS Java `camera_helper` 等价服务，未触发电机 sysfs | 检查 `oneplus-popup-camera-helper` 守护进程与电机霍尔状态节点 | [子手册 07](./docs/07-phase7b-camera-motor-slider-sensors-udfps-ci.md) |
