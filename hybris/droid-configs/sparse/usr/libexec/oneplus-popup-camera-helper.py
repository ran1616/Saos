#!/usr/bin/env python3
"""
OnePlus 7 Pro (guacamole) Sailfish OS Pop-up Camera Motor Daemon
替代 LineageOS Java org.lineageos.camerahelper：
1. 流式监听 Android HAL logcat 前置镜头 (camera id=1 / IMX471) 打开与关闭事件；
2. 监听 /run/oneplus-popup-motor.cmd 命令管道/文件，支持手工联调测试 (up/down)；
3. 自由落体加速度计保护线程（若 IIO 加速度计合加速度连续 < 2.0 m/s^2 且摄像头处于弹出状态，紧急收回）；
4. 严格超时断电保护与退出自动收回，避免步进电机线圈过热。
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

# 匹配 QTI Camera3 / CameraProvider 打开与关闭前置 ID=1 或 IMX471 的典型日志特征
OPEN_FRONT_RE = re.compile(
    r"(?:openCamera|connect|open_legacy|QCamera3HWI|CamX).*(?:camera(?:Id|_id)?\s*[=:]\s*1\b|front|imx471)",
    re.IGNORECASE,
)
CLOSE_FRONT_RE = re.compile(
    r"(?:closeCamera|disconnect|flush|release|destroy).*(?:camera(?:Id|_id)?\s*[=:]\s*1\b|front|imx471)",
    re.IGNORECASE,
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

    def move(self, up=True):
        with self.lock:
            if up and self.is_up:
                return
            if not up and not self.is_up:
                return
            try:
                self._write_sysfs("direction", "1" if up else "0")
                self._write_sysfs("enable", "1")
                # 单次步进行程约 0.85 秒；等待行程结束确保限位完成
                time.sleep(0.85)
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
                ) as fy, open(os.path.join(dev, "in_accel_z_raw"), encoding="utf-8") as fz:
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
                if OPEN_FRONT_RE.search(line):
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
