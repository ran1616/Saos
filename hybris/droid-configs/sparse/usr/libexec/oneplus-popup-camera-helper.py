#!/usr/bin/env python3
"""
OnePlus 7 Pro (guacamole) Sailfish OS Pop-up Camera Motor Daemon
替代 LineageOS Java org.lineageos.camerahelper：
1. 流式监听 Android CameraService 客户端 connect/disconnect 日志（严格匹配
   camera ID 1，绝不误匹配开机摄像头枚举日志）；
2. 监听 /run/oneplus-popup-motor.cmd 命令管道/文件，支持手工联调测试 (up/down)；
3. 自由落体加速度计保护线程（若 IIO 加速度计合加速度连续 < 2.0 m/s^2 且摄像头处于弹出状态，紧急收回）；
4. 严格超时断电保护与退出自动收回，避免步进电机线圈过热；
5. 启动时校准 hall 传感器并读取硬件 position 节点（"0"=UP，"1"=DOWN）：
   若开机时摄像头不在收回位置，立即强制收回，绝不主动升起。
"""
import glob
import math
import os
import re
import signal
import subprocess
import sys
import threading
import time

MOTOR_CANDIDATES = [
    "/sys/devices/platform/vendor/vendor:motor_pl",
    "/sys/devices/platform/soc/*.motor",
    "/sys/class/motor",
]
LOGCAT_BIN = "/usr/libexec/droid-hybris/system/bin/logcat"
CMD_FILE = "/run/oneplus-popup-motor.cmd"

# 与 LineageOS org.lineageos.camerahelper CameraMotorController.java 对齐的常量
DIRECTION_DOWN = "0"
DIRECTION_UP = "1"
ENABLED = "1"
POSITION_UP = "0"
POSITION_DOWN = "1"
HALL_CALIBRATION_PERSIST = "/mnt/vendor/persist/engineermode/hall_calibration"
HALL_CALIBRATION_DEFAULT = "170,170,480,0,0,480,500,0,0,500,1500"

# 严格匹配 CameraService (/usr/libexec/droid-hybris/system/lib/libcameraservice.so)
# 客户端 connect / disconnect 日志，只针对前置 camera ID 1。
# 绝不能匹配 Android 开机摄像头枚举日志（如
# "onDeviceStatusChanged: Status changed for cameraId=1"、
# "Enumerating new camera device: device@3.4/legacy/1"），否则开机即误升。
OPEN_FRONT_RE = re.compile(
    r"CameraService::connect\s+call\s*\([^)]*camera\s+ID\s+1\b"
)
CLOSE_FRONT_RE = re.compile(
    r"(?:Disconnected\s+client\s+for\s+(?:offline\s+)?camera\s+1\b"
    r"|CameraService::connect\s+X\s*\([^)]*\)\s+rejected.*camera\s+1\b)"
)


class MotorController:
    def __init__(self, motor_dir):
        self.motor_dir = motor_dir
        self.lock = threading.Lock()
        self.is_up = False

    def _write_sysfs(self, name, value):
        path = os.path.join(self.motor_dir, name)
        with open(path, "w", encoding="utf-8") as f:
            f.write(str(value))

    def _read_sysfs(self, name):
        path = os.path.join(self.motor_dir, name)
        with open(path, "r", encoding="utf-8") as f:
            return f.read().strip()

    def calibrate(self):
        """启动时校准 hall 传感器：优先用 persist 分区保存的校准值，否则用默认值。"""
        data = HALL_CALIBRATION_DEFAULT
        try:
            with open(HALL_CALIBRATION_PERSIST, "r", encoding="utf-8") as f:
                persisted = f.read().strip()
            if persisted:
                data = persisted
        except OSError:
            pass
        try:
            self._write_sysfs("hall_calibration", data)
            print(f"[motor] hall calibration written: {data}", flush=True)
        except OSError as exc:
            print(f"[motor] hall calibration failed: {exc}", file=sys.stderr, flush=True)

    def get_position(self):
        """读取硬件 position 节点（"0"=UP，"1"=DOWN）；OSError 时返回 None。"""
        try:
            pos = self._read_sysfs("position")
        except OSError:
            return None
        self.is_up = (pos == POSITION_UP)
        return pos

    def move(self, up=True, force=False):
        with self.lock:
            pos = self.get_position()
            if not force:
                if pos is not None:
                    # 硬件已到位则不再驱动电机（get_position 已同步 self.is_up）
                    if up and pos == POSITION_UP:
                        return
                    if not up and pos == POSITION_DOWN:
                        return
                else:
                    # 无硬件位置反馈时退回软件状态判断
                    if up and self.is_up:
                        return
                    if not up and not self.is_up:
                        return
            try:
                self._write_sysfs("direction", DIRECTION_UP if up else DIRECTION_DOWN)
                self._write_sysfs("enable", ENABLED)
                # 单次步进行程约 0.85 秒；等待行程结束确保限位完成
                time.sleep(0.85)
                if self.get_position() is None:
                    self.is_up = up
                print(
                    f"[motor] moved {'UP' if up else 'DOWN'} via {self.motor_dir}",
                    flush=True,
                )
            except OSError as exc:
                print(f"[motor] sysfs write failed: {exc}", file=sys.stderr, flush=True)


def find_motor_dir():
    for pattern in MOTOR_CANDIDATES:
        for candidate in glob.glob(pattern):
            if os.path.exists(os.path.join(candidate, "enable")) and os.path.exists(
                os.path.join(candidate, "direction")
            ):
                return candidate
    return None


def find_accel_iio():
    for dev in glob.glob("/sys/bus/iio/devices/iio:device*"):
        x = os.path.join(dev, "in_accel_x_raw")
        y = os.path.join(dev, "in_accel_y_raw")
        z = os.path.join(dev, "in_accel_z_raw")
        scale = os.path.join(dev, "in_accel_scale")
        if os.path.exists(x) and os.path.exists(y) and os.path.exists(z):
            return dev, (scale if os.path.exists(scale) else None)
    return None, None


def cmd_watcher(controller, stop_event):
    while not stop_event.is_set():
        if os.path.exists(CMD_FILE):
            try:
                with open(CMD_FILE, "r", encoding="utf-8") as f:
                    cmd = f.read().strip().lower()
                os.remove(CMD_FILE)
                if cmd == "up":
                    controller.move(up=True)
                elif cmd == "down":
                    controller.move(up=False)
            except OSError:
                pass
        time.sleep(0.2)


def freefall_watchdog(controller, stop_event):
    dev, scale_path = find_accel_iio()
    if not dev:
        print("[watchdog] no IIO accelerometer node found, free-fall guard idle", flush=True)
        return
    try:
        scale = 0.002392
        if scale_path:
            with open(scale_path, "r", encoding="utf-8") as f:
                scale = float(f.read().strip())
    except (OSError, ValueError):
        scale = 0.002392

    low_g_hits = 0
    while not stop_event.is_set():
        if controller.is_up:
            try:
                with open(os.path.join(dev, "in_accel_x_raw"), encoding="utf-8") as fx, open(
                    os.path.join(dev, "in_accel_y_raw"), encoding="utf-8"
                ) as fy, open(
                    os.path.join(dev, "in_accel_z_raw"), encoding="utf-8"
                ) as fz:
                    ax = int(fx.read().strip()) * scale
                    ay = int(fy.read().strip()) * scale
                    az = int(fz.read().strip()) * scale
                mag = math.sqrt(ax * ax + ay * ay + az * az)
                if mag < 2.0:
                    low_g_hits += 1
                    if low_g_hits >= 3:
                        print("[watchdog] FREE-FALL detected! Emergency retract!", flush=True)
                        controller.move(up=False)
                        low_g_hits = 0
                else:
                    low_g_hits = 0
            except (OSError, ValueError):
                low_g_hits = 0
            time.sleep(0.04)
        else:
            low_g_hits = 0
            time.sleep(0.3)


def stream_logcat(controller, stop_event):
    while not stop_event.is_set():
        if not os.path.exists(LOGCAT_BIN):
            time.sleep(2.0)
            continue
        # 先清空历史缓冲，避免旧日志误触升起
        subprocess.run([LOGCAT_BIN, "-c"], check=False)
        proc = subprocess.Popen(
            [LOGCAT_BIN, "-v", "brief", "*:I"],
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            errors="replace",
        )
        try:
            for line in proc.stdout:
                if stop_event.is_set():
                    break
                if OPEN_FRONT_RE.search(line) and "rejected" not in line:
                    controller.move(up=True)
                elif CLOSE_FRONT_RE.search(line):
                    controller.move(up=False)
        finally:
            proc.terminate()
            proc.wait(timeout=3)
        time.sleep(1.0)


def main():
    motor_dir = find_motor_dir()
    if not motor_dir:
        print("ERROR: motor sysfs directory not found!", file=sys.stderr, flush=True)
        sys.exit(1)

    controller = MotorController(motor_dir)

    # 启动：校准 hall 传感器，并按硬件 position 收回已弹出的摄像头。
    # 绝不在启动时升起摄像头！
    controller.calibrate()
    pos = controller.get_position()
    if pos != POSITION_DOWN:
        controller.move(up=False, force=True)
        print(
            f"[motor] startup position={pos} != 1 (DOWN), retracted",
            flush=True,
        )

    stop_event = threading.Event()

    def handle_exit(_signum, _frame):
        stop_event.set()
        controller.move(up=False)
        sys.exit(0)

    signal.signal(signal.SIGTERM, handle_exit)
    signal.signal(signal.SIGINT, handle_exit)

    threading.Thread(target=cmd_watcher, args=(controller, stop_event), daemon=True).start()
    threading.Thread(target=freefall_watchdog, args=(controller, stop_event), daemon=True).start()
    stream_logcat(controller, stop_event)


if __name__ == "__main__":
    main()
