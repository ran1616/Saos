# 子手册 01：Phase 0 & Phase 1 — 真机基线、UFS 分区备份与双 SDK 环境搭建

> **涵盖原子任务**：`T0.1` – `T1.6`  
> **对标参考**：`references/op6-droid-config`（固件前置要求与双槽对齐逻辑）、`references/op6-ci`（SDK 初始化脚本）  
> **阶段目标**：确保真机硬件与底层固件干净对齐、完整导出不可再生校准分区、配齐宿主机与 Sailfish Platform SDK + HABUILD 双编译容器。

---

## Phase 0：真机基线核验、UFS LUN 解剖与宿主准备

### T0.1 真机型号与硬件变体核验（严防刷错变砖）

- **前置条件**：手机已打开 USB 调试或处于 Fastboot 模式。
- **执行命令**：
  ```bash
  # 在 Fastboot 模式下检查
  fastboot getvar product
  fastboot getvar unlocked
  fastboot getvar current-slot

  # 在 Android ADB 模式下核对精确子型号
  adb shell getprop ro.product.device
  adb shell getprop ro.boot.project_name
  adb shell getprop ro.boot.rf_version
  ```
- **预期输出**：
  - `product` 必须为 **`guacamole`**；
  - `unlocked` 必须为 `yes`（若为 `no`，需先 `fastboot oem unlock`，注意会清空数据）；
  - **强拦截规则**：若返回 `guacamoles`（OnePlus 7 Pro 5G）、`guacamoleb`（OnePlus 7）或 `hotdog`（OnePlus 7T Pro），**立即中止全部移植操作**。

---

### T0.2 一加 7 Pro UFS 3.0 LUN 分区解剖与双槽位底包对齐

#### 1. UFS 3.0 物理布局认知（AI 必须熟记）
与早期 eMMC（`/dev/block/mmcblk0p*`）设备不同，Snapdragon 855 采用 **UFS 3.0 多 LUN（Logical Unit）存储**，主控制器地址为 **`1d84000.ufshc`**：
- **LUN 0 (`/dev/block/sda`)**：全局共享不可切槽分区，含 `ssd`、`persist`、`misc`、`keystore`、`frp`、`userdata`（共享数据分区）。
- **LUN 4 (`/dev/block/sde`) & LUN 5 (`/dev/block/sdf`)**：绝大多数 A/B 槽位分区与射频分区所在地：
  - A/B 底层固件槽：`aop_a/b`、`tz_a/b`、`hyp_a/b`、`modem_a/b`、`bluetooth_a/b`、`dsp_a/b`、`abl_a/b`、`dtbo_a/b`、`vbmeta_a/b`
  - A/B 系统与引导槽：`boot_a/b`、`system_a/b`、`vendor_a/b`
  - 射频 NV 分区：`modemst1`、`modemst2`、`fsg`、`fsc`
- **统一规范**：所有脚本必须通过 `/dev/block/bootdevice/by-name/<分区名>` 或 `/dev/block/platform/soc/1d84000.ufshc/by-name/<分区名>` 访问，严禁硬编码 `/dev/block/sdeXX`。

#### 2. 双槽位底包一致化（防 CrashDump 最关键一步）
若手机 Slot A 是 OxygenOS 11 固件而 Slot B 残留 OxygenOS 10 或 12 固件，一旦从 Slot B 启动 TWRP 或切换槽位，将瞬间触发 **Qualcomm CrashDump Mode**。
- **执行步骤**：
  1. 在真机上刷入官方 **OxygenOS 11.0.9.1**（或同系列最终 11.x 稳定全量包），并在系统内完成一次 OTA 或借助 `copy-partitions-20210323_1922.zip`（LineageOS 官方工具）**将当前槽位的 `modem`、`aop`、`tz`、`dsp`、`bluetooth` 等固件同步复制到另一槽位**。
  2. 刷入 **LineageOS 18.1 (`guacamole`)** 及对应 Recovery，完整开机进入 Android 11 桌面。
  3. **真机基线全硬件体检**（全部通过才允许进入下一步）：
     - 插入双 SIM 卡：验证 4G 移动数据、通话呼入呼出、贴近听筒自动灭屏；
     - Wi-Fi / 蓝牙扫描连接正常；
     - **切换前置摄像头：电机平稳弹出，切换后置或退回桌面立即平稳收回**；
     - 屏下光学指纹录入与解锁正常；
     - 三段式静音滑块上/中/下三档响应正确。

---

### T0.3 救砖级关键分区导出与 SHA256 校验归档

- **前置条件**：设备已临时引导至 TWRP（`fastboot boot twrp-guacamole.img`）或已开启 LineageOS ADB Root（开发者选项启用 Rooted Debugging 后运行 `adb root`）。
- **执行脚本**：
  ```bash
  mkdir -p backups
  PARTS=(persist modemst1 modemst2 fsg param op2 boot_a dtbo_a vbmeta_a)
  for part in "${PARTS[@]}"; do
    echo "[*] Backing up ${part}..."
    adb shell "dd if=/dev/block/bootdevice/by-name/${part} of=/tmp/${part}.img bs=4M"
    adb pull "/tmp/${part}.img" "./backups/${part}.img"
    adb shell "rm -f /tmp/${part}.img"
  done
  (cd backups && sha256sum *.img > SHA256SUMS && cat SHA256SUMS)
  ```
- **预期输出**：`backups/` 下存在 9 个 `.img` 文件及 `SHA256SUMS`，其中 `persist.img`（约 32MB 或 64MB）非空且无 I/O 报错。
- **失败回滚**：若 `adb shell` 无权限读取 `/dev/block/bootdevice/by-name/*`，改用 `fastboot boot twrp.img` 进入 TWRP 后以 Root Shell 重跑上述脚本。

---

### T0.4 Ubuntu 宿主机依赖、Swap、`ccache` 与环境变量配置文件

- **宿主机基线要求**：Ubuntu 20.04 LTS 或 22.04 LTS（x86_64），可用硬盘 **≥ 250 GB**，内存 **≥ 16 GB**。
- **执行步骤**：
  1. **安装宿主机基础包与配置 16 GB Swap**（防止链接 `libxul` / `droidmedia` / Clang LTO 时 OOM）：
     ```bash
     sudo apt-get update && sudo apt-get install -y \
       git repo curl wget bzip2 cpio kmod lz4 xz-utils zstd \
       python3 python-is-python3 android-tools-adb android-tools-fastboot \
       bc bison build-essential flex libelf-dev libssl-dev \
       unzip zip qemu-user-static ccache pigz ripgrep jq

     # 若物理内存 < 32GB，创建 16GB Swap
     if [ "$(swapon --show | wc -l)" -eq 0 ]; then
       sudo fallocate -l 16G /swapfile
       sudo chmod 600 /swapfile
       sudo mkswap /swapfile
       sudo swapon /swapfile
       echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab
     fi
     ```
  2. **配置 Git 与 `ccache`（50 GB）**：
     ```bash
     git config --global user.name "Sailfish Porter"
     git config --global user.email "porter@localhost"
     git config --global color.ui false
     ccache -M 50G
     ```
  3. **写入标准 `~/.hadk.env`**：
     ```bash
     cat << 'EOF' > ~/.hadk.env
     export MER_ROOT="$HOME/sailfishos"
     export ANDROID_ROOT="$MER_ROOT/hadk/android/lineage"
     export VENDOR="oneplus"
     export DEVICE="guacamole"
     export PORT_ARCH="aarch64"
     export RELEASE="4.6.0.15"
     export TOOLCHAIN="aarch64-meego-linux-gnu"
     export USE_CCACHE=1
     export CCACHE_EXEC=/usr/bin/ccache
     export CCACHE_DIR="$HOME/.ccache"
     EOF
     source ~/.hadk.env
     ```
  4. **写入 `~/.mersdk.profile` 与 `~/.mersdkubu.profile`**：
     ```bash
     cat << 'EOF' > ~/.mersdk.profile
     function hadk() { source "$HOME/.hadk.env"; echo "Platform SDK Env: $VENDOR/$DEVICE ($PORT_ARCH) - SFOS $RELEASE"; }
     export PS1="PlatformSDK [\${DEVICE}] \w \$ "
     hadk
     EOF

     cat << 'EOF' > ~/.mersdkubu.profile
     function hadk() { source "$HOME/.hadk.env"; echo "HABUILD Env: $VENDOR/$DEVICE ($PORT_ARCH)"; }
     export PS1="HABUILD_SDK [\${DEVICE}] \w \$ "
     hadk
     EOF
     ```

---

## Phase 1：Sailfish OS Platform SDK 与 HABUILD 双容器搭建

> **重要架构区分**：Sailfish OS 移植必须严格区分两个容器环境，**绝对不可混用命令**：
> - **Platform SDK (`sfossdk`)**：基于 Sailfish/Mer 的 RPM 编译环境，用于运行 `sb2`、`mb2`、`build_packages.sh`、`mic`、`sdk-assistant`。
> - **HABUILD SDK (`ubu-chroot`)**：嵌套在 `sfossdk` 下的 Ubuntu 编译环境，专门用于运行 Android `repo`、`lunch`、`make hybris-hal`、`make hybris-boot`。

### T1.1 安装与进入 Sailfish Platform SDK

- **执行命令**：
  ```bash
  source ~/.hadk.env
  mkdir -p "$MER_ROOT/sdks/sfossdk"
  # 从 https://releases.sailfishos.org/sdk/installers/latest/ 获取最新版 Platform SDK tarball URL
  curl -k -O "https://releases.sailfishos.org/sdk/installers/latest/Jolla-latest-Sailfish_SDK_Platform-i486.tar.bz2"
  # 注：若官方提供了 x86_64 宿主版 Platform SDK，优先选用 x86_64 版本以减少 32 位库依赖
  sudo tar --numeric-owner -p -xjf Jolla-latest-Sailfish_SDK_Platform-*.tar.bz2 -C "$MER_ROOT/sdks/sfossdk"

  # 写入便捷启动别名到 ~/.bashrc
  grep -q "sfossdk" ~/.bashrc || cat << 'EOF' >> ~/.bashrc
  alias sfossdk="$HOME/sailfishos/sdks/sfossdk/mer-sdk-chroot"
  EOF
  source ~/.bashrc
  ```
- **验证进入**：运行 `sfossdk`，提示符应切换为 `PlatformSDK [guacamole] ... $`。

---

### T1.2 安装 HADK 工具链并构建 Ubuntu HABUILD (`ubu-chroot`) 容器

- **执行环境**：以下在 **`sfossdk`（Platform SDK）** 内执行。
- **执行命令**：
  ```bash
  sudo zypper ref
  sudo zypper in -y android-tools-hadk kmod cpio bsdtar createrepo_c

  # 下载 Ubuntu 20.04 (Focal) 或 Ubuntu 18.04 (Bionic) 基础 rootfs 用于 Android 11 编译
  # LineageOS 18.1 推荐使用 Ubuntu 20.04 Focal (x86_64)
  mkdir -p "$MER_ROOT/sdks/ubuntu"
  curl -O "https://cdimage.ubuntu.com/ubuntu-base/releases/20.04/release/ubuntu-base-20.04.5-base-amd64.tar.gz"
  sudo tar --numeric-owner -p -xzf ubuntu-base-20.04.5-base-amd64.tar.gz -C "$MER_ROOT/sdks/ubuntu"

  # 验证进入 HABUILD 容器
  ubu-chroot -r "$MER_ROOT/sdks/ubuntu"
  ```
- **在 `ubu-chroot` 内部初始化编译依赖**（Android 11 / `hybris-18.1` 所需）：
  ```bash
  # 若刚解压的 ubuntu-base 缺 DNS，先在宿主机或 sfossdk 复制 /etc/resolv.conf
  apt-get update && apt-get install -y \
    bc bison build-essential ccache curl flex g++-multilib gcc-multilib git \
    gnupg gperf imagemagick lib32ncurses5-dev lib32readline-dev lib32z1-dev \
    liblz4-tool libncurses5 libncurses5-dev libsdl1.2-dev libssl-dev libxml2 \
    libxml2-utils lzop pngcrush rsync schedtool squashfs-tools xsltproc zip \
    zlib1g-dev python3 python-is-python3 openjdk-11-jdk sudo kmod cpio

  # 安装最新 Google repo 脚本
  curl https://storage.googleapis.com/git-repo-downloads/repo > /usr/local/bin/repo
  chmod a+x /usr/local/bin/repo
  ```

---

### T1.3 修复 chroot 常见环境阻断问题（AI 自检清单）

在无图形界面或自动化容器内运行 `sfossdk` / `ubu-chroot` 时，极易卡在以下 3 个点，提前一次性修复：
1. **DNS 无法解析 GitHub**：
   ```bash
   sudo cp /etc/resolv.conf "$MER_ROOT/sdks/ubuntu/etc/resolv.conf"
   ```
2. **容器内 `sudo` 提示找不到主机名**：
   在容器 `/etc/hosts` 确保存在 `127.0.0.1 localhost $(hostname)`。
3. **`mer-sdk-chroot` 退出后宿主工作目录挂载未清理**：
   确保不在宿主机的 `$ANDROID_ROOT` 下直接删除文件，避免误删 bind mount 源目录；先退出所有 chroot 再做清理。

---

### T1.4 – T1.5 初始化 `SailfishOS-$RELEASE` Tooling 与 `aarch64` Target

- **执行环境**：在 **`sfossdk`（Platform SDK）** 内执行（退出 `ubu-chroot` 后）。
- **执行命令**：
  ```bash
  source ~/.hadk.env
  # 1. 创建主机端 Tooling
  sdk-assistant create "SailfishOS-$RELEASE" \
    "https://releases.sailfishos.org/sdk/targets/Sailfish_OS-$RELEASE-Sailfish_SDK_Tooling-i486.tar.7z"

  # 2. 创建目标架构 aarch64 Target (注意：一加 7 Pro 使用纯 64 位 aarch64)
  sdk-assistant create "$VENDOR-$DEVICE-$PORT_ARCH" \
    "https://releases.sailfishos.org/sdk/targets/Sailfish_OS-$RELEASE-Sailfish_SDK_Target-aarch64.tar.7z"

  # 3. 交叉编译验证 (T1.5)
  cat << 'EOF' > /tmp/hello_arm64.c
  #include <stdio.h>
  int main() { printf("guacamole aarch64 ok\n"); return 0; }
  EOF
  sb2 -t "$VENDOR-$DEVICE-$PORT_ARCH" gcc /tmp/hello_arm64.c -o /tmp/hello_arm64
  file /tmp/hello_arm64
  sb2 -t "$VENDOR-$DEVICE-$PORT_ARCH" /tmp/hello_arm64
  rm -f /tmp/hello_arm64.c /tmp/hello_arm64
  ```
- **预期输出**：
  - `file /tmp/hello_arm64` 显示 `ELF 64-bit LSB executable, ARM aarch64`；
  - `sb2` 通过 QEMU 用户态仿真打印 `guacamole aarch64 ok`。

---

### T1.6 拉取 `references/` 全部对标成功案例

返回宿主机工作目录（例如 `~/sailfishos-guacamole-workspace`），运行总控手册第 2.3 节脚本克隆 `op6-droid-config`、`op6-ci`、`cepheus-droid-config`、`cepheus-droid-hal`、`vayu-droid-config`、`vayu-adaptation`、`guacamole-legacy-config`、`guacamole-legacy-hal`，供后续 Phase 2–8 随时比对。

---

## Phase 0 & Phase 1 联合验收门禁（Exit Criteria）

- [ ] `backups/persist.img`、`modemst1.img`、`modemst2.img`、`param.img` 全部备份完成且 `sha256sum` 校验通过；
- [ ] 真机确认型号为 `guacamole`，双槽位均为 OxygenOS 11.0.9.1 固件，LineageOS 18.1 全外设运行正常；
- [ ] `sfossdk` 内 `sb2 -t oneplus-guacamole-aarch64` 成功编译并运行 `aarch64` 测试二进制；
- [ ] `ubu-chroot` 内 `java -version`（OpenJDK 11）、`python --version`、`repo --version` 均正常返回；
- [ ] `references/` 对标仓库拉取完成，并已更新 [STATE.md](../STATE.md) 中的 `T0.1`–`T1.6`。
