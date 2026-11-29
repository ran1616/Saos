# 子手册 06：Phase 7A — 显示高刷、高通 QMI 双卡通信、Wi-Fi/蓝牙与音频子系统点亮

> **涵盖原子任务**：`T7.1` – `T7.4`  
> **对标参考**：`references/vayu-droid-config`（90Hz/120Hz HWC2）、`references/cepheus-droid-config`（`sm8150` QMI、双卡 `ofono`、Audio HIDL）  
> **操作原则**：所有调试先通过 SSH 在真机上现场验证并备份配置，验证通过后立即回写到宿主机 `$ANDROID_ROOT/hybris/droid-configs/sparse/` 中并做一次 Git Commit！

---

## T7.1 2K+ 90Hz Fluid AMOLED 显示合成、10-bit 背光与 DC 调光

### 1. HWC2 底层渲染独立测试（隔离 Wayland 故障）
当屏幕依然黑屏时，先排除是 `hwcomposer` 问题还是 `Lipstick` UI 问题：
```bash
# 在手机 SSH (root / devel-su) 内执行
systemctl stop user@100000.service   # 或 systemctl-user stop lipstick
/usr/libexec/libhybris/test_hwcomposer
```
- **预期结果**：屏幕应亮起并绘制移动的彩色几何图形。
- **若 `test_hwcomposer` 报错或无输出**：
  1. 检查 `droid-hal-init` 下 `vendor.qti.hardware.display.composer` 与 `allocator` 是否正在运行（`ps aux | grep composer`）；
  2. 检查 `/dev/kgsl-3d0` 与 `/dev/dri/card0` 权限是否为 `0666`；
  3. 检查 `/vendor/lib64/hw/hwcomposer.msmnile.so` 是否因 `linkerconfig` 缺少依赖而加载失败。

### 2. 修复 10-bit 高精度背光（黑屏头号隐藏元凶）
一加 7 Pro 的背光最大值为 **`1023`**（部分内核为 `4095`），而 `mce` 默认假设最大值是 `255` 或路径不匹配，导致屏幕被调到极暗近似黑屏！
先实测节点：
```bash
cat /sys/class/backlight/panel0-backlight/max_brightness
echo 500 > /sys/class/backlight/panel0-backlight/brightness
```
在 `droid-configs/sparse/etc/mce/20hybris-led.ini` 中写入精确映射：
```ini
[LEDConfigHybris]
BacklightDirectory=/sys/class/backlight/panel0-backlight
BacklightBrightnessFile=/sys/class/backlight/panel0-backlight/brightness
BacklightMaxBrightnessFile=/sys/class/backlight/panel0-backlight/max_brightness
```

### 3. 90Hz 高刷新率与 DC 调光调试
- 对标 `references/vayu-adaptation`：
  - 若 90Hz 下 `Lipstick` 出现帧撕裂或唤醒后花屏，先通过 `HWC2` / DRM 查看当前支持的 mode（`1440x3120@90` 与 `1440x3120@60`）；
  - 可在调试阶段用 60Hz 确保稳定，待触摸与动画流畅后再切换至 90Hz 合成。
- **DC 调光节点**（可选写入电源/显示脚本）：
  `/sys/devices/platform/soc/ae00000.qcom,mdss_mdp/drm/card0/card0-DSI-1/dimlayer_bl_en`（写 `1` 开启）。

---

## T7.2 高通 SM8150 QMI 基础设施与双卡 `ofono` 蜂窝通信

### 1. 验证高通基带依赖链（缺一不可）
在 `sm8150` 上，执行以下检查确保全部高通后台守护进程存活：
```bash
ps aux | grep -E "qrtr-ns|pd-mapper|rmt_storage|tftp_server|per_mgr|qcrild"
mount | grep -E "firmware_mnt|dsp|persist"
```
**若 `qcrild` 反复重启**：99% 是 `/vendor/firmware_mnt`（`modem_a/b`）未挂载，或 `rmt_storage` / `pd-mapper` 没有 `/mnt/vendor/persist` 访问权限！

### 2. 完整双卡 `ofono-binder-plugin` 配置模板（直接对标 `cepheus`）

在 `droid-configs/sparse/etc/ofono/` 下创建以下三份配置文件：

1. **`sparse/etc/ofono/binder.conf`**：
   ```ini
   [Settings]
   ExpectSlots=slot1

   [slot1]
   path = /ril_0
   slot = 0
   ```

2. **`sparse/etc/ofono/binder.d/dual-sim.conf`**：
   ```ini
   [Settings]
   ExpectSlots+=slot2

   [slot2]
   path = /ril_1
   slot = 1
   ```

3. **`sparse/etc/ofono/ril_subscription.d/dual-sim.conf`**：
   ```ini
   [ril_0]
   transport=binder:name=slot1
   name=slot1
   ecclistFile=/run/ofono/ril.ecclist0

   [ril_1]
   transport=binder:name=slot2
   name=slot2
   ecclistFile=/run/ofono/ril.ecclist1
   ```

### 3. `ofono` 命令行独立验证与抓包排错
```bash
# 查看已注册的 Modem 与 SIM 状态
/usr/lib64/ofono/test/list-modems
# 若 Modem 处于 offline 状态，尝试手动上线：
/usr/lib64/ofono/test/online-modem /ril_0
# 开启前台调试日志定位 RIL Binder 报错：
systemctl stop ofono
OFONO_RIL_TRACE=1 /usr/sbin/ofonod -n -d 2>&1 | tee /tmp/ofono_debug.log
```

---

## T7.3 Wi-Fi (`qca_cld3_wlan.ko`) 与蓝牙 (`bluebinder`) 适配

### 1. Wi-Fi 内核模块与固件加载服务
一加 7 Pro 的 Wi-Fi 驱动在高通 `sm8150` 上编译为可加载内核模块 `/vendor/lib/modules/qca_cld3_wlan.ko`（或触发内核内置驱动的 `boot_wlan` sysfs）。在 `droid-configs/sparse/usr/lib/systemd/system/wlan-module-load.service` 创建自启服务：
```ini
[Unit]
Description=Load Qualcomm qca_cld3_wlan module after QMI pd-mapper is ready
After=droid-hal-init.service droid-mount-partitions.service
Before=network.target connman.service wpa_supplicant.service

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c '\
  sleep 2; \
  if [ -f /vendor/lib/modules/qca_cld3_wlan.ko ]; then \
    insmod /vendor/lib/modules/qca_cld3_wlan.ko || modprobe qca_cld3_wlan; \
  elif [ -e /sys/kernel/boot_wlan/boot_wlan ]; then \
    echo 1 > /sys/kernel/boot_wlan/boot_wlan; \
  fi'

[Install]
WantedBy=multi-user.target
```
*(提示：若 `insmod` 后无 `wlan0` 网卡，查 `dmesg | grep -iE "wlan|cnss|qca"`，常见原因为 `cnss_daemon` 或 `pd-mapper` 未启动导致 WLAN 固件校验超时。)*

### 2. 蓝牙 (`bluebinder`) 验证
- 确认 `/vendor/bt_firmware` 已从 `bluetooth_a/b` 挂载；
- 确认 `vendor.qti.hardware.bluetooth@1.0-service-qti`（或 `@1.0` HIDL）处于运行态；
- 测试命令：
  ```bash
  systemctl status bluebinder bluetooth
  bluetoothctl power on
  bluetoothctl scan on
  ```

---

## T7.4 双扬声器立体声、听筒与蓝牙音频 (`pulseaudio-modules-droid-hidl`)

### 1. 验证声卡与路由
一加 7 Pro 在 `hybris-18.1` 下**必须使用 `pulseaudio-modules-droid-hidl`** 来对接 Android 11 Audio HIDL（`android.hardware.audio@6.0-service`）。
```bash
# 查看 PulseAudio 是否加载了 droid 声卡
devel-su -p pactl list cards short
devel-su -p pactl list sinks short
```
- **预期输出**：应看到 `droid_card.primary` 与 `sink.primary_output`。

### 2. 常见音频故障修复模板
- **问题 1：只有底部扬声器响，顶部听筒双扬声器立体声未开启**：
  核对 `/vendor/etc/mixer_paths_tavil.xml` 与 `/vendor/etc/audio_policy_configuration.xml` 中 `speaker` 路由是否被完整挂载到容器内。
- **问题 2：通话时双方无声（Call Audio 路由失败）**：
  检查 `pulseaudio-modules-droid-hidl` 参数文件 `sparse/etc/pulse/arm_droid_default.pa` 中 `load-module module-droid-card` 是否传入了匹配的 `voice_virtual_stream=true` 或 `quirks=` 参数（直接用 `rg` 对比 `references/cepheus-droid-config` 与 `references/op6-droid-config` 的 `.pa` 文件！）：
  ```bash
  # 在宿主机对比参考仓库 PulseAudio 配置
  rg -n "module-droid-card|quirks" references/cepheus-droid-config references/op6-droid-config
  ```
- **问题 3：蓝牙通话（HFP/SCO）无声**：
  检查 `bluebinder` 与 `pulseaudio` 的 `sco` 路由以及 `/vendor/etc/audio_policy_configuration.xml` 中 BT SCO 声明。

---

## Phase 7A 验收门禁（Exit Criteria）

- [ ] `Lipstick` Wayland 桌面稳定亮屏，锁屏与手动/自动亮度调节平滑无闪屏；
- [ ] 双卡 SIM1/SIM2 均可识别，4G 上网、呼入/呼出通话、短信收发全部通过；
- [ ] Wi-Fi（2.4G/5G）稳定连接且重启后 MAC 地址不漂移；蓝牙扫描与音频配对正常；
- [ ] 外放双扬声器、通话听筒/麦克风、蓝牙音频播放正常；
- [ ] 所有改动已同步至 `hybris/droid-configs/sparse/` 并更新 [STATE.md](../STATE.md) 中的 `T7.1` – `T7.4`。
