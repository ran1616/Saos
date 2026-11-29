# 子手册 05：Phase 6 — Kickstart 打包、FBE 加密避坑、一加 `SLOT_a` 防砖刷机与 RNDIS 盲调

> **涵盖原子任务**：`T6.1` – `T6.7`  
> **对标参考**：`references/op6-droid-config`（`SLOT_a` 防砖刷机逻辑与 TWRP 槽位约定）、`references/op6-ci`（Kickstart `.ks` 生成参数）  
> **运行环境**：`mic` 打包在 **Platform SDK (`sfossdk`)**；刷机与 RNDIS 联调在 **宿主机**。

---

## T6.1 Kickstart (`.ks`) 文件校验与 `mic` 生成 Rootfs 镜像

1. **生成并检查 Kickstart 文件**：
   在 `sfossdk` 内运行 `droid-configs` 的 kickstart 生成脚本或直接调用 `build_packages.sh --mic`：
   ```bash
   source ~/.hadk.env
   cd "$ANDROID_ROOT"
   ./rpm/dhd/helpers/build_packages.sh --mic 2>&1 | tee logs/build_mic.log
   ```
2. **手动核查 `.ks` 关键项（若 `mic` 报错包冲突或架构不匹配）**：
   - 检查 `Jolla-@RELEASE@-guacamole-@ARCH@.ks`：
     - `repo --name=adaptation-community-common-guacamole` 正确指向本地 `file://$ANDROID_ROOT/droid-local-repo/guacamole`；
     - `mic` 命令行必须携带 `--arch=aarch64`（若手动调用：`sudo mic create fs ... --arch=aarch64`）；
     - 确认 `@Jolla Configuration guacamole` 在 `%packages` 段中被选中。
3. **检查产出物**：
   在 `$ANDROID_ROOT/sfe-guacamole-$RELEASE/` 下应产出可刷写 ZIP 包（或 rootfs tarball `.tar.bz2`）。

---

## T6.2 深度避坑：一加 7 Pro `userdata` FBE 加密 (`fileencryption=ice`) 与部署模式决策

> [!WARNING]
> **这是移植一加 7 Pro 最容易在首次开机卡死的原因之一！**

### 问题原理
一加 7 Pro 运行 OxygenOS 11 / LineageOS 18.1 时，`/data` (`userdata`) 默认开启高通 **ICE 文件级加密（FBE, `fileencryption=ice`）**。  
一旦 Android 开过机生成加密密钥，**`hybris-boot` 的早期 Linux `initrd` 没有 Android Keymaster/FBE 解密守护进程**，挂载 `/dev/block/bootdevice/by-name/userdata` 后，里面全是一堆乱码目录名，根本找不到 `/data/.stowaways/sailfishos`！

### 两种合规解决路径（二选一）

| 部署模式 | 适用阶段 | 操作方式与优缺点 |
| :--- | :--- | :--- |
| **模式 1：`userdata` `.stowaways/sailfishos`（调试期首选）** | **早期 Bring-up 与日常双系统测试** | 在 Slot B 启动 TWRP，执行 **Wipe → Format Data（输入 `yes` 彻底清除 FBE 加密元数据）**；随后**不要重启进 Android**，直接在 TWRP 下将 Sailfish rootfs 解压到 `/data/.stowaways/sailfishos`（或将 `sailfishos.img` 放到 `/data/.stowaways/`）。<br>**优点**：不受 `system_a` 分区容量上限限制，可轻松保留多份 rootfs 快照切换。 |
| **模式 2：物理写入 `system_a` 分区（对标 `sailfishos-oneplus6` `SLOT_a`）** | **成熟发行版打包** | 直接将 rootfs 打包为 ext4 镜像或通过 TWRP 刷入 `/dev/block/bootdevice/by-name/system_a`，不依赖未加密的 `userdata`（`/home` 用户数据再挂载或使用独立镜像）。<br>**注意**：必须确认 Sailfish rootfs 总体积未超过一加 `guacamole` 原生 `system_a` 分区大小（约 3GB 左右）。 |

---

## T6.3 完整一加 A/B 防砖刷机脚本模板（对标 `sailfishos-oneplus6`）

参考 `sailfishos-oneplus6`（`enchilada`/`fajita`）防止误刷引发 Qualcomm CrashDump 的成熟经验，构建刷机 ZIP 内的 `META-INF/com/google/android/update-binary` 必须包含**三重安全锁**：
1. 校验设备代号必须为 `guacamole`；
2. 校验刷机包文件名必须包含 `_SLOT_a`（强制提醒操作者刷入 Slot A，而 TWRP 从 Slot B 引导）；
3. 严禁触碰 `xbl`/`abl`/`persist`/`modem` 等红线分区。

```sh
#!/sbin/sh
# OnePlus 7 Pro (guacamole) Sailfish OS Safe A/B Flasher (Referenced from sailfishos-oneplus6)
OUTFD=$2
ZIPFILE=$3

ui_print() { echo "ui_print $1" > /proc/self/fd/$OUTFD; echo "ui_print" > /proc/self/fd/$OUTFD; }
abort() { ui_print "ERROR: $1"; exit 1; }

# 1. 强校验机型代号
DEVICE=$(getprop ro.product.device)
[ "$DEVICE" = "guacamole" ] || abort "Device mismatch: expected guacamole, got '$DEVICE'!"

# 2. 强校验 SLOT_a 命名锁（防止误在 Slot A Recovery 中覆盖当前正在运行的系统槽）
case "$(basename "$ZIPFILE")" in
  *_SLOT_a*) ui_print "Slot lock verified: target SLOT_a" ;;
  *) abort "Filename must contain _SLOT_a to confirm A/B slot safety!" ;;
esac

# 3. 确认当前处于 Slot B Recovery 才建议写入 Slot A（可选警告）
CUR_SLOT=$(grep -o 'androidboot\.slot_suffix=_[ab]' /proc/cmdline | cut -d= -f2)
ui_print "Current Recovery Slot: ${CUR_SLOT:-unknown}"

# 4. 校验并部署至 .stowaways/sailfishos 或 system_a
mkdir -p /data/.stowaways/sailfishos
ui_print "Extracting Sailfish OS rootfs to /data/.stowaways/sailfishos..."
unzip -p "$ZIPFILE" "sailfishos.tar.bz2" | tar --numeric-owner -xj -C /data/.stowaways/sailfishos || abort "Rootfs extraction failed!"

# 5. 刷入 hybris-boot.img 至 boot_a（仅当验证过 fastboot boot 成功后的正式包启用）
# ui_print "Flashing hybris-boot.img to boot_a..."
# unzip -p "$ZIPFILE" "hybris-boot.img" > /dev/block/bootdevice/by-name/boot_a || abort "Failed to flash boot_a!"

ui_print "Sailfish OS installation to Slot A / .stowaways complete!"
exit 0
```

---

## T6.4 关闭 AVB 2.0 校验与 `fastboot boot` 零风险内存试引导

在首次刷机调试期，**绝对不要直接覆盖 `boot_a`**！按以下顺序执行：

```bash
# 1. 重启进入 Bootloader (Fastboot)
adb reboot bootloader

# 2. 禁用 Android Verified Boot 2.0 (AVB) 对修改后 boot/system 的校验拦截
#    注意：仅刷写 vbmeta，切勿擦除其他底层分区！
fastboot --disable-verity --disable-verification flash vbmeta_a backups/vbmeta_a.img
fastboot --disable-verity --disable-verification flash vbmeta_b backups/vbmeta_a.img

# 3. 切换到 Slot A 并通过内存临时引导 hybris-boot.img（掉电/重启自动恢复原状！）
fastboot set_active a
fastboot boot "$ANDROID_ROOT/out/target/product/guacamole/hybris-boot.img"
```

---

## T6.5 – T6.7 首启无屏盲调全套手册（RNDIS / Telnet 2323 / ramoops / SSH）

### 1. 编译与使用 `init-debug` 救援模式
若正式 `hybris-boot.img` 启动后 USB 无反应，在 `hybris/hybris-boot` 下检查 `init-debug` 选项开启早期 `rndis` + `telnetd`（端口 `2323`），在进入 `switch_root` 切换到 Sailfish `systemd` 之前就暴露一个救援 Shell！

### 2. 宿主机配置 USB RNDIS 静态网络
连接手机后，`ip link`（Linux）或设备管理器（Windows）应出现新的 RNDIS 虚拟网卡（如 `usb0` / `enp0s20f0u1`）：
```bash
# Ubuntu 宿主机设置静态 IP 访问手机 (手机默认 IP 为 192.168.2.15)
USB_IF=$(ip -o link show | awk -F': ' '/usb|rndis|enx/{print $2; exit}')
sudo ip addr flush dev "$USB_IF"
sudo ip addr add 192.168.2.1/24 dev "$USB_IF"
sudo ip link set "$USB_IF" up

ping -c 3 192.168.2.15
```

### 3. 三级排错通道（按深入程度依次使用）
- **通道 A（USB 未拉起，卡一加 Logo 或黑屏重启）**：
  长按「音量上 + 电源键」约 10 秒强制重启进 Fastboot → 切回 Slot B 启动 TWRP（`fastboot boot twrp.img`）→ 读取内核遗留日志（Pstore）：
  ```bash
  adb shell "ls -la /sys/fs/pstore/"
  adb pull /sys/fs/pstore/console-ramoops-0 logs/ramoops_boot_fail.log
  adb pull /sys/fs/pstore/dmesg-ramoops-0 logs/dmesg_ramoops_fail.log 2>/dev/null || true
  ```
- **通道 B（RNDIS 已通，早期 `init-debug` Telnet）**：
  ```bash
  telnet 192.168.2.15 2323
  # 在 Telnet 内立刻检查根目录、userdata、vendor 是否成功挂载：
  ls -la / /sysroot /sysroot/vendor 2>/dev/null
  dmesg | tail -n 80
  ```
- **通道 C（已进入 Sailfish `systemd` 用户态，SSH 登录）**：
  ```bash
  ssh defaultuser@192.168.2.15   # 或 nemo@192.168.2.15（取决于 Sailfish 版本预设用户名）
  # 在手机端采集全量首启诊断日志：
  devel-su
  mkdir -p /tmp/sfos_diag
  dmesg > /tmp/sfos_diag/dmesg.log
  journalctl -b --no-pager > /tmp/sfos_diag/journal.log
  systemctl --failed > /tmp/sfos_diag/failed_units.log
  /usr/libexec/droid-hybris/system/bin/logcat -d > /tmp/sfos_diag/logcat.log
  ```

### 4. 固化 `hybris-boot.img` 到 `boot_a`
当且仅当 **连续 2 次** `fastboot boot hybris-boot.img` 都能稳定进入 RNDIS + SSH 且挂载全部正常时，执行固化：
```bash
fastboot flash boot_a "$ANDROID_ROOT/out/target/product/guacamole/hybris-boot.img"
fastboot reboot
```

---

## Phase 6 验收门禁（Exit Criteria）

- [ ] `mic` 成功产出 `aarch64` Sailfish OS rootfs 镜像；
- [ ] 已清除或规避 `userdata` FBE 加密，`hybris-boot` 能无报错定位并 `switch_root` 到 Sailfish 根目录；
- [ ] `fastboot boot hybris-boot.img` 稳定拉起 `192.168.2.15` USB RNDIS，SSH 登录成功；
- [ ] 已导出首启 `dmesg.log`、`journal.log`、`logcat.log` 至 `logs/`，并完成 `boot_a` 固化；
- [ ] 已更新 [STATE.md](../STATE.md) 中的 `T6.1` – `T6.7`。
