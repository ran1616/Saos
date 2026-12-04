# scripts/ — 真机操作工具集（Phase 0 备份 / Phase 6 防砖刷机 / 首启诊断 / Phase 7 硬件验收）

> 对应文档：[01-phase0-1-env-backup-and-sdk.md](../docs/01-phase0-1-env-backup-and-sdk.md) ·
> [05-phase6-rootfs-mic-ab-flashing-and-debug.md](../docs/05-phase6-rootfs-mic-ab-flashing-and-debug.md) ·
> [09-human-operator-and-edl-unbrick.md](../docs/09-human-operator-and-edl-unbrick.md) ·
> [06-phase7a-display-modem-wifi-audio.md](../docs/06-phase7a-display-modem-wifi-audio.md) ·
> [07-phase7b-camera-motor-slider-sensors-udfps-ci.md](../docs/07-phase7b-camera-motor-slider-sensors-udfps-ci.md)
>
> 运行平台：`.ps1` 在 Windows PowerShell 5.1/7 宿主机；`.sh` 在 Sailfish OS 设备端（经 RNDIS/SSH）。

## 安全使用顺序（严格按此顺序）

| 步骤 | 阶段/任务 | 命令 |
| :--- | :--- | :--- |
| 1 | **T0.3 全量备份（刷机前必做！）** | `.\scripts\backup-guacamole-partitions.ps1` |
| 2 | T6.4 关闭 AVB（首次试引导前，一次性） | `.\scripts\flash-guacamole-slot-a.ps1 -Mode DisableAvb -VbmetaImg backups\<时间戳>\vbmeta_a.img` |
| 3 | T6.4 内存试引导（**零风险**，连续 2 次稳定后再进下一步） | `.\scripts\flash-guacamole-slot-a.ps1 -Mode TestBoot -BootImg hybris-boot.img` |
| 4 | T6.6 首启诊断采集 | 上传并运行 `collect-firstboot-diagnostics.sh`（见下） |
| 5 | T6.7 固化到 `boot_a`（仅当步骤 3 连续 2 次稳定进入 RNDIS/SSH） | `.\scripts\flash-guacamole-slot-a.ps1 -Mode FlashBoot -BootImg hybris-boot.img -ConfirmFlash` |
| 6 | 出问题 | [docs/09 救砖手册](../docs/09-human-operator-and-edl-unbrick.md)（Slot B 回退 → 备份恢复 → 9008 EDL） |

---

## 红线分区（任何情况下禁止写入）

**`xbl` `xbl_config` `abl` `tz` `hyp` `modem` `modemst1` `modemst2` `fsg` `persist` `param` `op2`**

- `xbl` / `xbl_config` / `abl` / `tz` / `hyp`：底层引导链与 TrustZone。写坏 = 黑砖，只能 9008 EDL 救。
- `modem` / `modemst1` / `modemst2` / `fsg`：基带射频 NV 校准。写坏 = 无信号且**不可再生**（备份是唯一恢复来源）。
- `persist`：含 IMEI、Wi-Fi/BT MAC、Goodix 指纹出厂校准。写坏 = 不可再生。
- `param` / `op2`：一加设备参数区。

两条硬性规则：

1. `flash-guacamole-slot-a.ps1` 内置了**硬编码黑名单**并对其自身执行计划做静态自检，任何指向上述分区的写入都会被拒绝退出；请勿删除或绕过该名单。
2. 本目录任何脚本都只允许写 `boot_a` / `dtbo_a` / `vbmeta_a`（及 `vbmeta_b` 关 AVB 时）。

---

## 脚本详解

### 1. backup-guacamole-partitions.ps1（T0.3）

经 ADB 备份 12 个救砖级分区到仓库根 `backups/<时间戳>/`（已被 `.gitignore` 屏蔽）：
`persist modemst1 modemst2 fsg param op2 boot_a boot_b dtbo_a dtbo_b vbmeta_a vbmeta_b`。

安全行为：

- 严格校验 `ro.product.device` / `ro.build.product` 必须为 `guacamole`，遇 `guacamoles` / `guacamoleb` / `hotdog` 或任何其他机型**立即中止**；
- 要求 root shell（TWRP 或 LineageOS Rooted debugging，自动尝试 `adb root`）；
- 只经 `/dev/block/platform/soc/1d84000.ufshc/by-name`（回退 `/dev/block/bootdevice/by-name`）**只读** `dd`，绝不 `fastboot flash`；
- 逐个校验本地文件非零字节，生成 `sha256sum -c` 兼容的 `SHA256SUMS.txt`（LF、无 BOM）。

```powershell
# 预演（不读不写任何分区）
.\scripts\backup-guacamole-partitions.ps1 -DryRun
# 实际备份（多设备时用 -Serial）
.\scripts\backup-guacamole-partitions.ps1 -Serial <serial>
# 校验（Git Bash / WSL）
cd backups\<时间戳>; sha256sum -c SHA256SUMS.txt
```

退出码：`0` 全部成功；`1` 任一分区失败（此时**禁止**进入任何刷机步骤）。

### 2. flash-guacamole-slot-a.ps1（T6.4 / T6.7）

四种模式（`-Mode`）：

| 模式 | 行为 | 额外要求 |
| :--- | :--- | :--- |
| `DryRun` | 打印给定镜像下将要执行的 fastboot 命令，不执行 | 需 `-BootImg` |
| `TestBoot` | `fastboot boot`（仅 RAM 引导，重启即恢复原系统） | 需 `-BootImg` |
| `FlashBoot` | 写 `boot_a`（+ 可选 `dtbo_a`/`vbmeta_a`） | 需 `-BootImg` + 显式 `-ConfirmFlash` |
| `DisableAvb` | `--disable-verity --disable-verification` 刷 `vbmeta_a`（`-IncludeSlotB` 加刷 `vbmeta_b`） | 需 `-VbmetaImg` |

安全行为：

- 先校验 `fastboot getvar product` 必须为 `guacamole`，否则拒绝执行；
- 红线黑名单见上节；AVB 关闭参数**只**在显式选择 `DisableAvb` 模式时出现；
- 先 `TestBoot` 零风险验证，连续 2 次稳定后才 `-Mode FlashBoot -ConfirmFlash` 固化。

```powershell
.\scripts\flash-guacamole-slot-a.ps1 -Mode DryRun -BootImg hybris-boot.img
.\scripts\flash-guacamole-slot-a.ps1 -Mode TestBoot -BootImg hybris-boot.img
.\scripts\flash-guacamole-slot-a.ps1 -Mode DisableAvb -VbmetaImg backups\<时间戳>\vbmeta_a.img -IncludeSlotB
.\scripts\flash-guacamole-slot-a.ps1 -Mode FlashBoot -BootImg hybris-boot.img -DtboImg dtbo.img -ConfirmFlash
```

### 3. collect-firstboot-diagnostics.sh（T6.6）

在**手机端** Sailfish OS 上以 root 运行的只读诊断采集器，收集：

`uname`、`/proc/cmdline`、`dmesg`、`/sys/fs/pstore/*`（ramoops 上次崩溃记录）、`mount`/`lsblk`/`/proc/partitions`、
`/dev/block/platform/soc/1d84000.ufshc/by-name` 分区映射、`systemctl --failed`、`journalctl -b`（尾部 800 行）、
`logcat -d`（自动探测，含 `/usr/libexec/droid-hybris/system/bin/logcat`）、
ofono / QMI / hwcomposer / backlight / popup-motor（弹出电机）/ tristate-slider（三段式滑块）状态、网络接口。

产出 `/tmp/guacamole-firstboot-diag-<时间戳>.tar.gz`。

```bash
# 宿主机上传（RNDIS 已通、手机 IP 192.168.2.15，宿主机网卡配 192.168.2.1/24）
scp scripts/collect-firstboot-diagnostics.sh defaultuser@192.168.2.15:/tmp/

# 登录运行
ssh defaultuser@192.168.2.15
devel-su
bash /tmp/collect-firstboot-diagnostics.sh

# 取回宿主机
scp defaultuser@192.168.2.15:/tmp/guacamole-firstboot-diag-*.tar.gz .
```

非 root 运行会警告但不退出（dmesg/journalctl/pstore 可能采集失败）。

### 4. verify-guacamole-hardware.sh（Phase 7A/7B，T7.1–T7.7）

在**手机端**运行的 Phase 7A/7B 硬件验收脚本（对应 docs/06、docs/07），逐子系统探测并输出
PASS/WARN/FAIL 汇总表（含针对性修复提示）：

- **T7.1** 显示：`panel0-backlight`（`max_brightness=1023` 10-bit 校验）、当前亮度、`mce` 服务与
  `90-guacamole-led.ini` 映射、HWC2 节点（`/dev/dri/card0`、`/dev/kgsl-3d0`）、Lipstick 用户会话、90Hz 面板 mode；
- **T7.2** 基带：QMI 守护链（`qrtr-ns`/`pd-mapper`/`rmt_storage`/`tftp_server`/`per_mgr`/`qcrild`）、
  `firmware_mnt`/`persist` 挂载、`ofono` 服务、双卡 `/ril_0`/`/ril_1` 注册与三份 dual-SIM 配置；
- **T7.3** 无线：`qca_cld3_wlan.ko` / `boot_wlan` 触发源、`wlan-module-load.service`、`wlan0` 网卡与固件加载、
  `bluebinder`、`bt_firmware`、BT HAL 进程；
- **T7.4** 音频：`droid_card.primary` 与 `sink.primary_output`（`pulseaudio-modules-droid-hidl`）；
- **T7.5** 弹出前摄：`oneplus-popup-camera.service`、电机 sysfs（`vendor:motor_pl` 的 `direction`/`enable`/`position`）、
  IIO 加速度计（自由落体保护）、`droidcamsrc` 元素；
- **T7.6** 三段式滑块 `tri-state-key/state`、`oneplus-tristate-slider` 桥接进程、DT2W
  `/proc/touchpanel/double_tap_enable` 与 `20-doubletap-guacamole.ini`；
- **T7.7** AW8697 振动器（`/sys/class/leds/vibrator`）、`ngfd`、`sensorfwd`、GNSS HAL 与 `gps.conf`、
  电池 `capacity`/`status`/`current_now`。

```bash
# 宿主机上传（RNDIS，手机 IP 192.168.2.15）
scp scripts/verify-guacamole-hardware.sh defaultuser@192.168.2.15:/tmp/

# 登录运行（默认人类可读表格；脚本会尝试 devel-su 自提权）
ssh defaultuser@192.168.2.15 'devel-su bash /tmp/verify-guacamole-hardware.sh'

# 机器可读 JSON（信息走 stderr，JSON 走 stdout）
ssh defaultuser@192.168.2.15 'devel-su bash /tmp/verify-guacamole-hardware.sh' --json

# 额外执行一次弹出电机升降测试（唯一写入路径，且只经守护进程命令文件
# /run/oneplus-popup-motor.cmd，绝不直接写电机 sysfs）
ssh defaultuser@192.168.2.15 'devel-su bash /tmp/verify-guacamole-hardware.sh' --test-motor
```

安全行为：

- **默认 100% 只读**——只 `cat` sysfs / 查 `systemctl is-active` / D-Bus 查询（`org.ofono.Manager.GetModems`、
  `com.nokia.mce.get_display_status`），不写任何节点；
- `--test-motor` 是唯一可选写入路径，且只写 `/run/oneplus-popup-motor.cmd`，由
  `oneplus-popup-camera-helper.py` 守护进程（带 0.85s 单次行程超时与退出自动收回保护）执行；
- 退出码：`0` 无 FAIL；`2` 存在 FAIL（WARN 不影响）；
- 非 root 运行会尝试 `devel-su` 自提权重跑，失败则降级继续（dmesg/journalctl/pactl 可能不完整）。

---

## RNDIS 连接备忘（Windows）

手机进入 Sailfish 后模拟 USB RNDIS 网卡（手机 IP `192.168.2.15`）。Windows 常把它识别为未知设备，
需手动安装「基于远程 NDIS 的 Internet 共享设备」驱动并将宿主机网卡 IP 设为 `192.168.2.1/24`——
详见 [docs/09 第 2 节](../docs/09-human-operator-and-edl-unbrick.md)。早期救援通道为 `telnet 192.168.2.15 2323`。

## 救砖顺序（docs/09 摘要）

1. 强制重启（音量上 + 电源 10–15 秒）→ Fastboot；
2. `fastboot set_active b && fastboot reboot` 切回 Slot B；
3. Fastboot 下刷回 `backups/` 中原版 `boot_a` / `dtbo_a` / `vbmeta_a`；
4. 黑砖兜底：9008 EDL + MSMDownloadTool（会清数据、可能重写 `persist`——Phase 0 备份是唯一恢复来源）。

## 敏感数据警告

`backups/` 内含 IMEI、Wi-Fi/BT MAC、指纹出厂校准等不可再生数据：已被 `.gitignore` 屏蔽，
**绝对禁止**提交到 Git 或上传到任何云端。
