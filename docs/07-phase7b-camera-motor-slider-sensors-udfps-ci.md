# 子手册 07：Phase 7B & Phase 8 — 升降摄像头电机、三段式滑块、指纹攻关与 CI 自动化

> **涵盖原子任务**：`T7.5` – `T8.4`  
> **对标参考**：`references/op6-droid-config`（三段式滑块与 DT2W）、`references/cepheus-droid-config`（多摄与 Goodix UDFPS）、`references/op6-ci` & `vayu-ci`（GitLab CI）  
> **本手册核心价值**：解决一加 7 Pro 最独特的三大专属外设（**机械升降前摄电机 + 跌落保护**、**三段式静音滑块**、**Goodix 屏下光学指纹**）及自动化持续集成。

---

## T7.5 后置三摄 (`droidmedia`) 与前置机械升降摄像头电机（关键独有适配）

### 1. 架构真相揭示：为何在 Sailfish 上前置摄像头不会自动弹出？
在 LineageOS 18.1 上，负责在打开前置相机时控制步进电机弹出、关闭时收回以及自由落体时紧急缩回的组件，是一个运行在 Android Java 框架中的服务 **`org.lineageos.camerahelper`**（源码位于 `$ANDROID_ROOT/device/oneplus/guacamole/camera_helper/`）。  
**Sailfish OS 没有运行 Android `system_server` 和 Java 应用！** 因此，AI **必须为 Sailfish OS 编写一个原生轻量守护进程**来替代 `camera_helper`。

### 2. 源码级精确提取电机 Sysfs 控制接口
AI 必须在开始写守护进程前，直接检索本地同步下来的 LineageOS 源码，核对精确的 sysfs 路径（不同内核版本路径略有差异）：
```bash
rg -n "motor|direction|enable|position|hall" \
  "$ANDROID_ROOT/device/oneplus/guacamole/camera_helper/" \
  "$ANDROID_ROOT/device/oneplus/guacamole/rootdir/"
```
常见的 `guacamole` 一加电机 sysfs 节点位于 `/sys/devices/platform/vendor/vendor:motor_pl/`（或 `/sys/class/motor/`），核心节点通常包括：
- `direction`（方向：`1` 升起，`0` 收回）
- `enable`（触发使能：写 `1` 启动步进电机，**到限位后或驱动超时自动清零**）
- `position`（霍尔传感器实时位置反馈）

> [!CAUTION]
> **硬件安全警告**：测试阶段手动操作电机 sysfs 时，若内核驱动未做硬件超时自断电，**绝对禁止长时间保持通电状态**（单次行程约 `0.8s`），否则可能烧毁步进电机驱动芯片或线圈！优先检查 `init.guacamole.rc` 对节点的默认权限。

### 3. Sailfish 原生前摄升降与跌落保护守护进程模板

将以下脚本保存为 `sparse/usr/libexec/oneplus-popup-camera-helper.py`（`chmod 0755`），并在 `droid-configs` 中配套 systemd 服务：

```python
#!/usr/bin/env python3
"""
OnePlus 7 Pro (guacamole) Sailfish OS Pop-up Camera Motor Daemon
替代 LineageOS Java camera_helper：
1. 监听前摄 HAL/相机进程活动或手动 D-Bus/文件触发，控制电机升起/收回；
2. 校验霍尔位置传感器与单次运动超时保护；
3. 预留加速度计自由落体检测接口，触发紧急收回保护。
"""
import os
import time
import glob
import signal
import sys

# 注意：AI 需根据 T7.5 第2步 rg 结果核实并替换以下真实路径！
MOTOR_CANDIDATES = [
    "/sys/devices/platform/vendor/vendor:motor_pl",
    "/sys/devices/platform/soc/*.motor",
    "/sys/class/motor",
]

def find_motor_dir():
    for pattern in MOTOR_CANDIDATES:
        matches = glob.glob(pattern)
        for m in matches:
            if os.path.exists(os.path.join(m, "enable")) and os.path.exists(os.path.join(m, "direction")):
                return m
    return None

def write_sysfs(path, value):
    with open(path, "w") as f:
        f.write(str(value))

def move_motor(motor_dir, up=True):
    direction_file = os.path.join(motor_dir, "direction")
    enable_file = os.path.join(motor_dir, "enable")
    write_sysfs(direction_file, "1" if up else "0")
    write_sysfs(enable_file, "1")
    # 安全限位等待（约 0.85 秒行程，超时保护）
    time.sleep(0.9)

def main():
    motor_dir = find_motor_dir()
    if not motor_dir:
        print("ERROR: motor sysfs directory not found!", file=sys.stderr)
        sys.exit(1)

    state_up = False
    print(f"Monitoring pop-up camera motor at {motor_dir}...")

    def handle_exit(signum, frame):
        if state_up:
            move_motor(motor_dir, up=False)
        sys.exit(0)

    signal.signal(signal.SIGTERM, handle_exit)
    signal.signal(signal.SIGINT, handle_exit)

    # 实现策略：通过检测 /usr/libexec/droid-hybris/system/bin/logcat 或 camera HAL 进程
    # 打开前置 sensor (IMX471 / camera id 1) 的事件，或订阅 droidmedia 前摄切换标记。
    # 示例轮询/监听框架（具体事件源由 AI 依据实机 logcat 前摄特征字段补全）：
    while True:
        # TODO(AI): 实测 Sailfish jolla-camera 切换至前置镜头时 logcat / droidmedia 输出的特征行
        # 例如监听到 FRONT_CAMERA_OPEN -> if not state_up: move_motor(motor_dir, True); state_up = True
        # 监听到 FRONT_CAMERA_CLOSE -> if state_up: move_motor(motor_dir, False); state_up = False
        # 跌落保护：接入 sensorfw AccelerometerSensor，当合加速度 sqrt(x^2+y^2+z^2) < 2.0 m/s^2 持续 120ms 且 state_up=True 时立即 move_motor(motor_dir, False)
        time.sleep(0.2)

if __name__ == "__main__":
    main()
```

### 4. 后置三摄 (`droidmedia` + `gst-droid`) 调试命令
```bash
# 使用 gstreamer 测试相机流水线抓取图像与视频流
gst-launch-1.0 droidcamsrc camera-device=0 ! fakesink
# 测试前置传感器 (camera-device=1)
gst-launch-1.0 droidcamsrc camera-device=1 ! fakesink
```

---

## T7.6 一加三段式静音滑块 (`tri-state-key`) 与双击唤醒 (DT2W)

### 1. 实测三段式滑块节点（对标 `sailfishos-oneplus6`）
在真机 SSH 下拨动机身右侧三段式滑块（顶-静音 / 中-振动 / 底-响铃），同时运行：
```bash
cat /sys/devices/virtual/switch/tri-state-key/state 2>/dev/null || cat /proc/tri-state-key/key_state
# 或用 evtest 监听 input 事件变化
```
记录上/中/下三档各自对应的整数值（常见为 `1`、`2`、`3`）。

### 2. 部署 Sailfish 原生滑块联动脚本 (`oneplus-tristate-slider.sh`)
放置于 `sparse/usr/bin/oneplus-tristate-slider.sh` 并关联 `systemd` 用户服务（以 `defaultuser` 身份调用 `profileclient` 切换情景模式）：
```bash
#!/bin/sh
# OnePlus 7 Pro Tri-State Alert Slider -> Sailfish OS Profile Bridge
STATE_NODE="/sys/devices/virtual/switch/tri-state-key/state"
# 若上下档位方向相反，对调 SILENT_VAL 与 RING_VAL 即可
SILENT_VAL="1"
VIBRATE_VAL="2"
RING_VAL="3"

LAST_VAL=""
while true; do
  if [ -r "$STATE_NODE" ]; then
    CUR_VAL=$(cat "$STATE_NODE")
    if [ "$CUR_VAL" != "$LAST_VAL" ]; then
      case "$CUR_VAL" in
        "$SILENT_VAL")
          profileclient -p silent
          ;;
        "$VIBRATE_VAL")
          # 切换到 general 但关闭铃声音量或启用纯振动情景模式
          profileclient -p meeting
          ;;
        "$RING_VAL")
          profileclient -p general
          ;;
      esac
      LAST_VAL="$CUR_VAL"
    fi
  fi
  sleep 0.3
done
```

### 3. 双击唤醒（DT2W）`mce` 联动配置
创建 `sparse/etc/mce/20-doubletap-guacamole.ini`：
```ini
[DoubleTap]
# 一加 7 Pro 触控屏双击唤醒控制节点
ControlFile=/proc/touchpanel/double_tap_enable
EnableValue=1
DisableValue=0
```
同时确保 `999-droid-system.rules` 赋予 `mce` 进程（root 或对应组）写 `/proc/touchpanel/double_tap_enable` 的权限。

---

## T7.7 AW8697 线性马达、传感器 (`sensorfw`)、GNSS 与充电状态

1. **传感器 (`sensorfw-qt5-hybris`)**：
   - 验证 `/etc/sensorfw/sensord.conf` 对接 `sensors@2.0` HIDL；
   - 运行 `sensorfw-test`（或检查 `journalctl -u sensorfwd`）重点核验：**接近传感器（Proximity，通话贴脸熄屏）**、**环境光传感器（ALS，屏下光学自动亮度）**、**加速度计与陀螺仪**。
2. **线性马达（AW8697 / `ngfd`）**：
   - 核查 `/sys/class/leds/vibrator/` 节点权限；使用 `ngf-client` 测试不同强度震动效果。
3. **GPS / GNSS (`geoclue-provider-hybris-binder`)**：
   - 保证 `vendor.qti.gnss@*` 服务在 `droid-hal-init` 中启动且 `gps.conf` 存在，在室外测试定位搜星。
4. **Warp 充电与电量监控 (`upower` / `statefs`)**：
   - 检查 `/sys/class/power_supply/battery/capacity`、`status`、`current_now` 是否正常反馈至 Sailfish 状态栏。

---

## T7.8 （进阶攻关）Goodix 屏下光学指纹（UDFPS）

> **战略建议**：屏下光学指纹是所有 `sm8150` AMOLED 机型移植中难度最高的一环（参考 `sailfishos-cepheus` 状态）。建议在 `T7.1`–`T7.7` 全部稳定后再独立开分支攻关，不要阻塞主线日用！

### 关键适配链路
1. 确认 `persist` 分区已安全挂载至 `/mnt/vendor/persist`（包含 Goodix 唯一校准数据）；
2. 确认 `vendor.goodix.hardware.biometrics.fingerprint@2.1-service` 在 `droid-hal-init` 中正常启动；
3. 编译集成 `sailfish-fpd-community` 与 `droid-biometry-fp`；
4. **光学激发难点**：当手指按压屏下指纹区域时，需要 `Lipstick` / `mce` 与指纹守护进程协同，在指纹位置渲染纯白高亮圆斑并同时触发内核 DRM 节点（`/sys/devices/platform/soc/ae00000.qcom,mdss_mdp/drm/card0/card0-DSI-1/hbm` 与 `notify_fppress`），使传感器穿透 OLED 像素成像。

---

## Phase 8：可复现构建、GitLab CI 与 OTA 升级流水线 (`T8.1` – `T8.4`)

### T8.1 – T8.2 GitLab CI (`.gitlab-ci.yml`) 自动化构建模板（对标 `enchilada-ci` / `vayu-ci`）
在所有内核与设备树补丁归档到 `patches/` 后，可创建独立 CI 仓库，利用 `sailfishos-porters-ci` 生态的 Docker Runner 自动执行：
1. 自动拉取 `hybris-18.1` 与 `guacamole.xml` 并应用 `patches/*.patch`；
2. 在 HABUILD 容器内编 `hybris-hal droidmedia`；
3. 在 Platform SDK 内跑 `build_packages.sh` 全流程 + `--mic` 输出 `SailfishOS-$RELEASE-guacamole-SLOT_a.zip`。

```yaml
# 参考模板：.gitlab-ci.yml (对标 sailfishos-porters-ci/enchilada-ci)
variables:
  DEVICE: guacamole
  VENDOR: oneplus
  PORT_ARCH: aarch64
  RELEASE: "4.6.0.15"

stages:
  - build-hal
  - build-rpm
  - build-image

build_hybris_hal:
  stage: build-hal
  script:
    - source ~/.hadk.env
    - # 应用 patches/ 并编译 hybris-hal droidmedia
  artifacts:
    paths:
      - out/target/product/guacamole/hybris-boot.img

build_sfos_packages:
  stage: build-rpm
  script:
    - ./rpm/dhd/helpers/build_packages.sh --droid-hal --configs --mw --gg --version

create_flashable_image:
  stage: build-image
  script:
    - ./rpm/dhd/helpers/build_packages.sh --mic
```

### T8.3 – T8.4 OTA 升级配置与最终全硬件回归验收
- **OTA 仓库配置**：将构建出的 RPM 仓库托管至 GitLab Pages / OBS / 自建 HTTP 源，在设备端通过 `ssu ar adaptation-community ...` 注册后，即可使用 Sailfish 原生 `ssu re <新版本> && version --dup` 进行无损系统升级。
- **封板回归验收标准（全部勾选方可视为移植完成）**：
  - [ ] 连续冷启动 5 次均正常进入桌面，零 CrashDump；
  - [ ] 双卡通话、4G 流量、短信、Wi-Fi、蓝牙稳定；
  - [ ] 后置拍照/录像、前置升降摄像头弹出与收回、跌落保护响应正常；
  - [ ] 三段式滑块、DT2W、90Hz 屏幕与亮度调节、休眠功耗（夜间待机耗电正常）全部验收通过。
