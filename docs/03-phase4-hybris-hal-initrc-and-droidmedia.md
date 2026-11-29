# 子手册 03：Phase 4 — HABUILD 编译 `hybris-hal`、Android 11 `init.rc` 裁剪与 `droidmedia`

> **涵盖原子任务**：`T4.1` – `T4.7`  
> **对标参考**：`references/cepheus-droid-hal`、`references/vayu-adaptation`（Android 11+ `linkerconfig` 与 APEX 处理）  
> **运行环境**：全部操作在 **HABUILD (`ubu-chroot`)** 内执行。

---

## T4.1 编译环境变量校准与 `lunch` 检查

- **执行命令**：
  ```bash
  cd "$ANDROID_ROOT"
  source build/envsetup.sh
  export LC_ALL=C
  export USE_CCACHE=1
  # 若 Ubuntu 20.04 内置 Python/Java 环境异常，显式指定 OpenJDK 11
  export JAVA_HOME=/usr/lib/jvm/java-11-openjdk-amd64
  lunch lineage_guacamole-userdebug
  ```
- **预期输出**：终端打印 `TARGET_PRODUCT=lineage_guacamole`、`TARGET_BUILD_VARIANT=userdebug`、`TARGET_ARCH=arm64`。

---

## T4.2 全量编译 `hybris-hal` 与 `droidmedia` 及典型编译报错排错

- **执行命令**：
  ```bash
  cd "$ANDROID_ROOT"
  make -j$(nproc) hybris-hal droidmedia 2>&1 | tee logs/build_hybris_hal.log
  ```

### 高频编译报错与 AI 自愈方案表

| 报错特征 | 原因 | 立即修复方案 |
| :--- | :--- | :--- |
| **`out of memory` / `ld.lld` 被 `SIGKILL (137)` 杀掉** | 并发链接数过高耗尽内存 | 验证宿主机 16GB Swap 已挂载；将 `-j$(nproc)` 降为 `-j4` 或 `-j2` 单步续编 |
| **`external/droidmedia` 报 Camera/Media 头文件或隐藏接口缺失** | `hybris-18.1` 的 `droidmedia` 分支与 LineageOS 18.1 源码微版本存在微小 API 差异 | 对比 `references/cepheus-droid-hal` 或升级 `external/droidmedia` 至 `mer-hybris/droidmedia` 最新 `hybris-18.1` HEAD |
| **Soong `hiddenapi` 或 `check_vintf` 校验报错** | `hybris-hal` 裁剪了部分系统组件触发 VINTF 依赖报错 | 参考 `hybris/hybris-boot` 的 `hybris.mk` 变量（如确保未强行编译完整 Android framework），检查 `BoardConfig` 是否启用了不必要检查 |
| **Clang 报内核 `-Werror,-Wunused-function` 等警告转错误** | 补丁引入未使用的静态函数或旧语法 | 在修改的内核源码文件消除未使用变量，或在对应子目录 `Makefile` 添加 `ccflags-y += -Wno-error` |

---

## T4.3 解剖验证 `hybris-boot.img` 内部结构

编译完成后，必须校验 `hybris-boot.img` 内确实打包了 Sailfish 的 `init`（而不是 Android 原生 C++ `init`）：

```bash
mkdir -p /tmp/unpack_hybris_boot
python3 "$ANDROID_ROOT/system/tools/mkbootimg/unpack_bootimg.py" \
  --boot_img "$ANDROID_ROOT/out/target/product/guacamole/hybris-boot.img" \
  --out /tmp/unpack_hybris_boot | tee logs/unpack_hybris_boot.log

mkdir -p /tmp/unpack_hybris_boot/ramdisk_fs && cd /tmp/unpack_hybris_boot/ramdisk_fs
lz4 -dc ../ramdisk | cpio -idmv 2>/dev/null || gzip -dc ../ramdisk | cpio -idmv
ls -la init init-debug fixup-mountpoints
head -n 30 init
```
- **验收标准**：
  - `init` 是一个 **Shell 脚本（含 `hybris` / `stowaways` 挂载逻辑）**，而不是 ELF 二进制文件；
  - `logs/unpack_hybris_boot.log` 中 `command line` 包含 `androidboot.selinux=permissive`。

---

## T4.4 Android 11 (`/system` & `/vendor`) `init.rc` 服务精细裁剪清单

在 Sailfish OS 中，Android 子系统以受限容器（由 `droid-hal-init.service` 拉起 `/usr/libexec/droid-hybris/system/bin/init`）的形式在后台运行，仅为 `libhybris` 提供 HAL 服务。**如果放任 Android 原生 UI/网络/音频服务启动，会与 Sailfish OS 争抢硬件导致彻底卡死。**

### 服务保留与禁用对照表（`guacamole` 专属）

| 类别 | 服务名称（在 `system/etc/init/` 或 `vendor/etc/init/`） | 决策 | 技术原因说明 |
| :--- | :--- | :--- | :--- |
| **Android 图形/应用框架** | `surfaceflinger`、`bootanim`、`zygote`、`zygote_secondary`、`installd`、`hwcomposer-debug` | **必须禁用** | `Lipstick` (Wayland) 独占 HWC2 与 `/dev/kgsl-3d0`；`surfaceflinger` 启动会抢占显示通道导致永久黑屏 |
| **Android 音频主服务** | `audioserver`、`mediaserver`、`media.swcodec` | **必须禁用** | Sailfish 由 PulseAudio (`pulseaudio-modules-droid-hidl`) 直接调用底层 Audio HIDL，禁止 `audioserver` 抢占声卡 |
| **Android 网络/存储管理** | `netd`、`wificond`、`wpa_supplicant`（Android 侧）、`vold`、`storaged`、`update_engine` | **必须禁用** | 网络由 Sailfish `ConnMan` + `wpa_supplicant` 接管；`vold` 会干扰物理分区挂载 |
| **Android Binder 总线** | `servicemanager`、`hwservicemanager`、`vndservicemanager` | **严格保留** | 全部 HIDL/Binder HAL 通信的注册中心，缺少即全瘫 |
| **高通 SM8150 QMI 基础设施** | `rmt_storage`、`tftp_server`、`qrtr-ns`、`pd-mapper`、`per_mgr`、`qseecomd`、`adsprpcd`、`cdsprpcd` | **严格保留** | **生死线**：缺任一服务都会导致 `sm8150` 基带无限重启且 Wi-Fi 模块无法加载 |
| **高通基带 / Wi-Fi / 蓝牙 HAL** | `vendor.qcrild`、`vendor.qcrild2`、`vendor.qti.hardware.radio.*`、`vendor.qti.hardware.bluetooth@1.0-service-qti`（或 `bluetooth@1.0`） | **严格保留** | 支撑双卡 `ofono-binder-plugin` 与 `bluebinder` |
| **高通显示 / 音频 / 相机 / 传感器 HIDL** | `vendor.qti.hardware.display.composer`、`vendor.qti.hardware.display.allocator`、`vendor.qti.hardware.audio*`、`vendor.qti.camera.provider*`、`vendor.sensors-hal-2-0` | **严格保留** | `libhybris` 直接桥接这些 `.vendor` HIDL 服务 |
| **一加 `guacamole` 专有服务** | `vendor.oneplus.hardware.camera*`、`vendor.goodix.hardware.biometrics.fingerprint*` | **严格保留** | 支撑前置升降摄像头 HAL 协作与 Goodix 屏下指纹 HAL |

### 验证/编写服务屏蔽方式
在 `hybris-hal` 构建流中，`droid-hal-device` 与 `hybris/droid-hal-init` 会处理大部分屏蔽，但针对 `guacamole` 残留服务，可通过 `droid-configs` 的 `sparse/` 或编译后钩子（或在 `/vendor/etc/init/` overlay 中定义 `override` + `disabled`）：
```rc
# 示例：若发现 vendor 或 system 侧残留服务抢占资源，在 droid-hal override .rc 中显式禁用
service surfaceflinger /system/bin/false
    disabled
    override

service audioserver /system/bin/false
    disabled
    override

service netd /system/bin/false
    disabled
    override
```

---

## T4.5 – T4.6 验证 Android 11 `linkerconfig`、APEX/VNDK v30 与 `droidmedia` 产物

1. **检查 `out/target/product/guacamole/` 下的 APEX 与 VNDK 结构**：
   Android 11 引入了动态 `linkerconfig` 机制。如果 `/linkerconfig/ld.config.txt` 在容器启动时未生成，所有 Android 侧进程（包括 `hwservicemanager` 和 `qcrild`）都会报错 `WARNING: linker: ... library "libhidlbase.so" not found` 并秒退！
   - 对标检查 `references/vayu-adaptation` 与 `references/cepheus-droid-hal` 中关于 `linkerconfig` 与 `/apex` 的处理方式：
     - 确认 `droid-hal-guacamole.spec` 的 `%define straggler_files` 包含 `/vendor`、`/apex`、`/linkerconfig`；
     - 确认 `hybris-hal` 编译出的 `/system/bin/linkerconfig` 在容器初始化时（由 `droid-hal-init` 或预启动脚本）执行了等价于 `linkerconfig --target /linkerconfig` 的操作，并正确绑定 `/apex/com.android.vndk.v30` 与 `/apex/com.android.runtime`。
2. **核查 `droidmedia` 产物是否就位**：
   ```bash
   ls -lh "$ANDROID_ROOT/out/target/product/guacamole/system/lib64/libdroidmedia.so" \
          "$ANDROID_ROOT/out/target/product/guacamole/system/bin/minimediaservice" \
          "$ANDROID_ROOT/out/target/product/guacamole/system/bin/minisfservice"
   ```

---

## T4.7 归档补丁至 `patches/`

为确保后续可复现及 CI 构建（Phase 8），将本阶段与 Phase 3 在 `kernel/`、`device/`、`hybris/` 下的全部修改导出为标准 `.patch`：
```bash
mkdir -p patches/kernel patches/device patches/hybris
git -C "$ANDROID_ROOT/kernel/oneplus/sm8150" diff > patches/kernel/0001-guacamole-sailfish-kernel.patch
git -C "$ANDROID_ROOT/device/oneplus/sm8150-common" diff > patches/device/0001-sm8150-common-sailfish.patch
git -C "$ANDROID_ROOT/hybris/hybris-boot" diff > patches/hybris/0001-hybris-boot-guacamole.patch
```

---

## Phase 4 验收门禁（Exit Criteria）

- [ ] `make hybris-hal droidmedia` 完整编译退出码为 `0`；
- [ ] `hybris-boot.img` 解包证实 `init` 为 hybris 脚本而非原生 Android `init`；
- [ ] `libdroidmedia.so`、`minimediaservice`、`minisfservice` 均成功编译生成；
- [ ] 已核实禁用 `surfaceflinger`/`audioserver`/`netd`/`zygote`，且保留 `hwservicemanager`、高通 QMI 链与一加电机服务；
- [ ] 所有改动已生成 `.patch` 归档，并更新 [STATE.md](../STATE.md) 中的 `T4.1` – `T4.7`。
