# 子手册 02：Phase 2 & Phase 3 — 源码清单同步、骁龙 855 内核补丁与 A/B SAR 引导改造

> **涵盖原子任务**：`T2.1` – `T3.7`  
> **对标参考**：`references/cepheus-droid-hal` & `sailfishos-cepheus/android_kernel_xiaomi_sm8150`（`sm8150` 内核补丁）、`references/op6-droid-config`（A/B 挂载修正）  
> **运行环境**：`T2.1`–`T3.7` 主要在 **HABUILD (`ubu-chroot`)** 内执行。

---

## Phase 2：`mer-hybris` 源码拉取与 Vendor Blobs 完整提取

### T2.1 初始化 `mer-hybris` 仓库（防子模块报错规则）

- **执行环境**：`ubu-chroot`（`source ~/.hadk.env`）。
- **执行命令**：
  ```bash
  mkdir -p "$ANDROID_ROOT" && cd "$ANDROID_ROOT"
  repo init -u https://github.com/mer-hybris/android.git -b hybris-18.1
  ```
- **关键警告**：
  - 在 `hybris-18.1` 及更新分支（如 `hybris-20.0`）上，**绝对禁止**向 `repo init` 或 `repo sync` 传递 `--fetch-submodules` 参数，否则会触发大量子仓库拉取失败。

---

### T2.2 编写完整 `.repo/local_manifests/guacamole.xml`

#### 方案 A 模板（`hybris-18.1` + LineageOS 18.1，默认锁定）
```bash
mkdir -p "$ANDROID_ROOT/.repo/local_manifests"
cat << 'EOF' > "$ANDROID_ROOT/.repo/local_manifests/guacamole.xml"
<?xml version="1.0" encoding="UTF-8"?>
<manifest>
  <!-- OnePlus 7 Pro Device, Common & Hardware Trees -->
  <project path="device/oneplus/guacamole" name="LineageOS/android_device_oneplus_guacamole" remote="github" revision="lineage-18.1" />
  <project path="device/oneplus/sm8150-common" name="LineageOS/android_device_oneplus_sm8150-common" remote="github" revision="lineage-18.1" />
  <project path="kernel/oneplus/sm8150" name="LineageOS/android_kernel_oneplus_sm8150" remote="github" revision="lineage-18.1" />
  <project path="hardware/oneplus" name="LineageOS/android_hardware_oneplus" remote="github" revision="lineage-18.1" />

  <!-- Qualcomm SM8150 Display / Media / Audio Common Lineage Trees (若 mer-hybris 主清单已包含且冲突，请使用 <remove-project> 替换) -->
  <!-- <remove-project name="LineageOS/android_hardware_qcom_display" /> -->

  <!-- Proprietary Vendor Blobs -->
  <project path="vendor/oneplus" name="TheMuppets/proprietary_vendor_oneplus" remote="github" revision="lineage-18.1" />
</manifest>
EOF
```

#### 方案 B 差异参考（仅用于 `hybris-20.0` + LineageOS 20.0 进阶路线）
若锁定方案 B，将 `repo init -b hybris-20.0`，并将上述 XML 中的 `revision="lineage-18.1"` 全部替换为 `revision="lineage-20.0"`，同时注意 `LineageOS/android_device_oneplus_sm8150-common` 在 20.0 中已开启 Retrofit Dynamic Partitions (`PRODUCT_USE_DYNAMIC_PARTITIONS := true`)。

---

### T2.3 高可靠源码同步与 Vendor Blobs 完整性双重核验

1. **执行源码同步（支持断点续传）**：
   ```bash
   cd "$ANDROID_ROOT"
   repo sync --no-clone-bundle --optimized-fetch --prune -j$(nproc)
   ```
   *(若因网络超时退出，保留当前目录直接重跑同一条命令，或将 `-j$(nproc)` 降为 `-j4`。)*

2. **核验 `guacamole` 与 `sm8150-common` 专有 Blobs 是否齐备**：
   - 检查 `device/oneplus/guacamole/proprietary-files.txt` 与 `device/oneplus/sm8150-common/proprietary-files.txt` 中列出的关键 `.so`/firmware 文件在 `vendor/oneplus/` 下是否真实存在：
     ```bash
     ls -la "$ANDROID_ROOT/vendor/oneplus/guacamole/proprietary/vendor/lib64/"
     ls -la "$ANDROID_ROOT/vendor/oneplus/sm8150-common/proprietary/vendor/bin/" | grep -E "qcril|pd-mapper|qrtr|rmt_storage|camera"
     ```
   - **缺漏补救方案（二选一）**：
     - **方法 1（真机直提）**：真机开机在 LineageOS 18.1 下开启 Rooted Debugging，宿主机运行 `adb root`，随后在 `ubu-chroot` 中进入 `device/oneplus/guacamole` 执行 `./extract-files.sh`。
     - **方法 2（离线 ROM ZIP 提取）**：下载官方 `lineage-18.1-*-nightly-guacamole-signed.zip`，用 `payload-dumper-go` 解包出 `system.img`、`vendor.img`、`product.img`，挂载到本地目录 `/mnt/los_dump` 后执行 `./extract-files.sh /mnt/los_dump`。

---

## Phase 3：骁龙 855 内核配置补丁与 A/B System-as-Root (`skip_initramfs`) 改造

### T3.1 定位真实内核配置路径与 `BoardConfig` 宏

1. **核查真实 Defconfig 与内核构建参数**：
   ```bash
   cd "$ANDROID_ROOT"
   rg -n "TARGET_KERNEL|BOARD_KERNEL_CMDLINE|AB_OTA_UPDATER|BOARD_BUILD_SYSTEM_ROOT_IMAGE" \
     device/oneplus/guacamole/ device/oneplus/sm8150-common/
   ```
   常见 LineageOS 18.1 `sm8150-common` 配置为：
   - `TARGET_KERNEL_CONFIG := vendor/sm8150-perf_defconfig`（可能叠加 `vendor/guacamole.config` 片段）。
   - 如果存在多个 `.config` 片段，必须同时核对主 `defconfig` 与设备专属片段！

---

### T3.2 运行 `mer_verify_kernel_config` 并应用 35+ 项 Sailfish 必需内核配置

1. **执行 Sailfish 官方内核配置体检**：
   ```bash
   cd "$ANDROID_ROOT"
   ./hybris/mer-kernel-check/mer_verify_kernel_config \
     kernel/oneplus/sm8150/arch/arm64/configs/vendor/sm8150-perf_defconfig \
     | tee logs/mer_kernel_check_initial.log
   ```
2. **对照 `sailfishos-cepheus/android_kernel_xiaomi_sm8150` 补齐必需宏**：
   将以下配置写入 `sm8150-perf_defconfig`（或独立创建 `arch/arm64/configs/vendor/sailfish_guacamole.config` 并在 `BoardConfig.mk` 中追加合并，**全部必须为 `=y`，严禁 `=m`**）：

   ```ini
   # --- 1. Systemd 核心进程与资源隔离 (必须 =y) ---
   CONFIG_CGROUPS=y
   CONFIG_CGROUP_FREEZER=y
   CONFIG_CGROUP_PIDS=y
   CONFIG_CGROUP_DEVICE=y
   CONFIG_CPUSETS=y
   CONFIG_CGROUP_CPUACCT=y
   CONFIG_MEMCG=y
   CONFIG_CGROUP_SCHED=y
   CONFIG_NAMESPACES=y
   CONFIG_UTS_NS=y
   CONFIG_IPC_NS=y
   CONFIG_USER_NS=y
   CONFIG_PID_NS=y
   CONFIG_NET_NS=y

   # --- 2. 文件系统与挂载命名空间 ---
   CONFIG_DEVTMPFS=y
   CONFIG_DEVTMPFS_MOUNT=y
   CONFIG_AUTOFS4_FS=y
   CONFIG_AUTOFS_FS=y
   CONFIG_TMPFS_POSIX_ACL=y
   CONFIG_TMPFS_XATTR=y
   CONFIG_FHANDLE=y
   CONFIG_FANOTIFY=y
   CONFIG_FANOTIFY_ACCESS_PERMISSIONS=y
   CONFIG_POSIX_MQUEUE=y
   CONFIG_OVERLAY_FS=y
   CONFIG_EXT4_FS_POSIX_ACL=y
   CONFIG_EXT4_FS_SECURITY=y
   CONFIG_F2FS_FS_POSIX_ACL=y

   # --- 3. 安全与审计（关闭或允许宽松模式） ---
   CONFIG_SECCOMP=y
   CONFIG_SECCOMP_FILTER=y
   CONFIG_KEYS=y
   CONFIG_ENCRYPTED_KEYS=y
   # 必须关闭强制始终 Enforcing，允许 cmdline androidboot.selinux=permissive 生效
   # CONFIG_SECURITY_SELINUX_ALWAYS_ENFORCE is not set
   CONFIG_SECURITY_SELINUX_DEVELOP=y

   # --- 4. Hybris Binder 与内存共享 ---
   CONFIG_ANDROID_BINDER_IPC=y
   CONFIG_ANDROID_BINDER_DEVICES="binder,hwbinder,vndbinder"
   # Linux 4.14 传统 hybris 建议关闭 binderfs 以保持 /dev/binder 经典节点
   # CONFIG_ANDROID_BINDERFS is not set

   # --- 5. 网络、ConnMan 与 USB RNDIS 调试 ---
   CONFIG_USB_CONFIGFS=y
   CONFIG_USB_CONFIGFS_RNDIS=y
   CONFIG_USB_CONFIGFS_NCM=y
   CONFIG_USB_CONFIGFS_ECM=y
   CONFIG_USB_CONFIGFS_F_FS=y
   CONFIG_NF_CONNTRACK=y
   CONFIG_NETFILTER_XT_MATCH_OWNER=y
   CONFIG_IP_NF_IPTABLES=y
   CONFIG_IP6_NF_IPTABLES=y
   ```

3. **重新运行 `mer_verify_kernel_config` 复检**，若报某项遗漏，逐条修补至 **0 ERRORS / 0 FAILURES**。
   *(提示：部分现代工具链编译 4.14 内核会因高版本 GCC/Clang 触发 `-Werror` 警告中断，可在 `kernel/oneplus/sm8150/Makefile` 必要位置或对照 `cepheus` 内核提交修复。)*

---

### T3.3 攻克一加 7 Pro A/B System-as-Root (`skip_initramfs`) 源码级 C 补丁

#### 问题原理
一加 7 Pro 为原生 A/B + System-as-Root (SAR) 设备。高通 ABL Bootloader 在引导时会自动在内核命令行追加 `skip_initramfs`（以及可能存在的 `root=/dev/...`）。如果不处理，内核会直接跳过 `hybris-boot.img` 里打包的 Sailfish `init` ramdisk，直接试图把 `system_a` 当根挂载并运行 Android `/init`，导致瞬间 Kernel Panic 或黑屏卡 Logo。

#### 修复方法（内核源码级补丁，最稳健）
检查 `kernel/oneplus/sm8150/init/initramfs.c` 中解析 `skip_initramfs` 的函数，使其忽略 `skip_initramfs` 标记（等效于强制执行 `want_initramfs`）：

```diff
--- a/init/initramfs.c
+++ b/init/initramfs.c
@@ -587,10 +587,13 @@ static int __init skip_initramfs_param(char *str)
 {
-	if (*str)
-		return 0;
-	do_skip_initramfs = 1;
+	/* Sailfish OS / mer-hybris: 始终执行 hybris-boot initramfs，禁止 bootloader 跳过 */
+	pr_info("hybris: ignoring bootloader skip_initramfs flag\n");
+	do_skip_initramfs = 0;
 	return 1;
 }
 __setup("skip_initramfs", skip_initramfs_param);
```
*(注意：不同 Linux 4.14 衍生版本的变量名可能是 `do_skip_initramfs` 或 `skip_initramfs` 函数位于 `init/do_mounts.c` / `init/main.c`，请先用 `rg -n "skip_initramfs" kernel/oneplus/sm8150/init/` 核实精确符号名后打补丁！)*

#### 同步修改 `BoardConfigCommon.mk` 调试内核命令行
在 `device/oneplus/sm8150-common/BoardConfigCommon.mk` 中确保 `BOARD_KERNEL_CMDLINE` 包含以下调试参数（同时检查是否开启了 `BOARD_BUILD_SYSTEM_ROOT_IMAGE`，确保不冲突）：
```makefile
BOARD_KERNEL_CMDLINE += androidboot.selinux=permissive
BOARD_KERNEL_CMDLINE += systemd.unified_cgroup_hierarchy=0
# 早期无屏盲调可临时允许 console/ramoops 输出
BOARD_KERNEL_CMDLINE += printk.devkmsg=on
```

---

### T3.4 – T3.5 核实 UFS 块设备路径并改造 `hybris-boot/fixup-mountpoints`

1. **在真机（LineageOS 18.1 或 TWRP）核对真实块设备软链接**：
   ```bash
   adb shell "ls -la /dev/block/platform/soc/1d84000.ufshc/by-name/" | tee logs/guacamole_by_name.log
   ```
   记录 `system_a`、`system_b`、`vendor_a`、`vendor_b`、`userdata`、`persist`、`modem_a`、`dsp_a`、`bluetooth_a` 对应的真实 `/dev/block/sd*` 编号。

2. **修改 `hybris/hybris-boot/fixup-mountpoints` 添加 `guacamole` 专属分支**：
   ```bash
   # 打开 $ANDROID_ROOT/hybris/hybris-boot/fixup-mountpoints
   # 在 case "$DEVICE" in ... 块内添加：
   ```
   ```sh
       "guacamole")
           # 解析当前启动槽位后缀 (_a 或 _b)
           SLOT_SUFFIX=$(grep -o 'androidboot\.slot_suffix=_[ab]' /proc/cmdline | cut -d= -f2)
           [ -z "$SLOT_SUFFIX" ] && SLOT_SUFFIX="_a"

           # UFS 3.0 1d84000.ufshc 路径规范化到 /dev/block/bootdevice/by-name
           mkdir -p /dev/block/bootdevice
           if [ -d /dev/block/platform/soc/1d84000.ufshc/by-name ] && [ ! -e /dev/block/bootdevice/by-name ]; then
               ln -s /dev/block/platform/soc/1d84000.ufshc/by-name /dev/block/bootdevice/by-name
           fi

           sed -i \
               -e "s|/dev/block/bootdevice/by-name/system|/dev/block/platform/soc/1d84000.ufshc/by-name/system${SLOT_SUFFIX}|g" \
               -e "s|/dev/block/bootdevice/by-name/vendor|/dev/block/platform/soc/1d84000.ufshc/by-name/vendor${SLOT_SUFFIX}|g" \
               -e "s|/dev/block/bootdevice/by-name/userdata|/dev/block/platform/soc/1d84000.ufshc/by-name/userdata|g" \
               "$@"
           ;;
   ```
   *(注：若在方案 B 动态分区环境下，此处需在 `initrd` 先执行 `lptools`/`dm-linear` 生成 `/dev/mapper/system${SLOT_SUFFIX}` 与 `vendor${SLOT_SUFFIX}`，不可直接挂载物理分区。)*

---

### T3.6 – T3.7 核对 `dtbo.img` 并独立试编译 `hybris-boot`

- **执行命令（在 `ubu-chroot` 内）**：
  ```bash
  cd "$ANDROID_ROOT"
  source build/envsetup.sh
  export LC_ALL=C
  lunch lineage_guacamole-userdebug
  make -j$(nproc) hybris-boot dtboimage | tee logs/build_hybris_boot.log
  ```
- **检查关键产物**：
  - `out/target/product/guacamole/hybris-boot.img`
  - `out/target/product/guacamole/dtbo.img`
  - `out/target/product/guacamole/obj/KERNEL_OBJ/arch/arm64/boot/Image.gz-dtb`（或单独 DTB）
  *(注：使用 `hybris-boot` 时，确保不破坏真机匹配 OOS 11.0.9.1 的 `dtbo_a/b`；若仅修改了内核配置未改设备树，通常保持原有兼容 `dtbo` 即可。)*

---

## Phase 2 & Phase 3 联合验收门禁（Exit Criteria）

- [ ] `repo sync` 完整结束，`device/oneplus/guacamole`、`sm8150-common`、`kernel/oneplus/sm8150`、`vendor/oneplus` 均已就位；
- [ ] `./hybris/mer-kernel-check/mer_verify_kernel_config` 输出 **0 ERRORS / 0 FAILURES**；
- [ ] `init/initramfs.c` `skip_initramfs` 绕过补丁与 `fixup-mountpoints` 的 `guacamole` 分支已提交至 `patches/`；
- [ ] `make hybris-boot` 零报错生成 `out/target/product/guacamole/hybris-boot.img`；
- [ ] 已更新 [STATE.md](../STATE.md) 中 `T2.1` – `T3.7` 复选框。
