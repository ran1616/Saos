# 子手册 09：人工配合操作清单、Windows RNDIS 驱动与高通 9008 终极救砖指南

> **文档定位**：本手册专门写给 **真机操作者（你本人）** 阅读。AI 负责写补丁、推代码到 GitHub Actions、拉回云端日志与排错，但以下**物理按键、USB 驱动与救砖操作**必须由你在 Windows 电脑旁手动配合完成。

---

## 1. 人机协作分工边界清单

| 阶段 | AI 在电脑上自动完成 | 需要你配合的真机物理操作 |
| :--- | :--- | :--- |
| **Phase 0 准备** | 生成备份脚本、校验 `SHA256SUMS` | 解锁 Bootloader；刷齐双槽 **OOS 11.0.9.1** + **LineageOS 18.1**；开机验证 Wi-Fi/双卡/前置弹出 |
| **Phase 1–5 编译** | 写补丁、`droid-configs` 改配置、推送 `build/*` 触发云编译、分析失败日志 | 无需插手机，等待云端构建完成即可 |
| **Phase 6 试引导** | `curl.exe` 下载 `hybris-boot.img` 与刷机包、运行 `fastboot boot` | 手机音量下+电源进 Fastboot；如进 TWRP 需手动点击 **Wipe → Format Data (`yes`)** |
| **Phase 6–7 联调** | SSH 登录 `192.168.2.15` 抓 `dmesg`/`logcat` 调外设 | 插拔数据线、按指示测试拨号/双卡/拍照前摄弹出/拨动三段式滑块 |

---

## 2. Windows 10/11 必踩坑：USB RNDIS 网卡驱动配置（连不上 `192.168.2.15` 解法）

手机引导进入 Sailfish OS 调试/用户态后，会模拟成 **USB RNDIS 虚拟网卡**（默认手机 IP `192.168.2.15`）。但 Windows 10/11 经常把它识别成带黄色感叹号的未知设备或串口，导致 `ping 192.168.2.15` 超时！

### 手把手修复步骤（仅需设置一次）
1. 手机插上电脑，右键“此电脑” → **管理** → **设备管理器**。
2. 在“其他设备”或“端口 (COM 和 LPT)”中找到带感叹号的 **`RNDIS`** / **`OnePlus`** / **`Android`** 设备，右键 → **更新驱动程序**。
3. 选择 **浏览我的电脑以查找驱动程序** → **让我从计算机上的可用驱动程序列表中选取**。
4. 在硬件类型列表中双击 **网络适配器**。
5. 左侧厂商选择 **Microsoft**，右侧型号选择 **`基于远程 NDIS 的 Internet 共享设备`（或 `Remote NDIS Compatible Device`）** → 点击下一步确认安装。
6. 打开 Windows **控制面板 → 网络和 Internet → 更改适配器选项**，找到新出现的“远程 NDIS”网卡，右键 **属性 → Internet 协议版本 4 (TCP/IPv4)**：
   - IP 地址：`192.168.2.1`
   - 子网掩码：`255.255.255.0`
   - 默认网关留空 → 确定保存。
7. 验证：打开 PowerShell 运行 `ping 192.168.2.15`，收到回复即打通！

---

## 3. 应急重启与物理救砖三板斧

### 第一级：屏幕黑屏/卡 Logo/进入 Qualcomm CrashDump Mode
- **操作**：长按 **音量上键 + 电源键** 持续 10～15 秒强制断电重启；震动瞬间改为按住 **音量下键 + 电源键** 即可回到 Fastboot 界面。
- **如果误刷了 `boot_a` 导致开不了机**：在 Fastboot 里直接切回备用的 **Slot B** 恢复：`fastboot set_active b && fastboot reboot`（前提是按 [01 号手册](./01-phase0-1-env-backup-and-sdk.md) 保持了 Slot B 完整！）。

### 第二级：Fastboot 还在，但分区表/引导混乱
- 切到 Fastboot 后刷回 `backups/` 备份的原版 `boot_a.img`、`dtbo_a.img`、`vbmeta_a.img`：
  ```powershell
  fastboot flash boot_a backups\boot_a.img
  fastboot flash dtbo_a backups\dtbo_a.img
  fastboot flash vbmeta_a backups\vbmeta_a.img
  ```

### 第三级（终极兜底）：黑砖无显示 / 连 Fastboot 都进不去 → 高通 9008 (EDL) + MSMDownloadTool
只要硬件没烧毁，高通骁龙 855 内置固化在芯片 ROM 里的 **EDL（Emergency Download / 9008）模式** 永远可以救活一加 7 Pro：

1. **准备工作（建议在移植前就提前下载好）**：
   - 下载 OnePlus 7 Pro (`guacamole`) 对应地区（国行 HydrogenOS 或国际版 OxygenOS 11）的 **MSMDownloadTool V4.0 线刷救砖包** 与 **高通 Qualcomm HS-USB QDLoader 9008 驱动**。
   - **重要**：刷完 9008 工具后，手机会**重新锁回 Bootloader 并清空全部数据**（包括 `persist` 有时也会被重写，因此**你在 Phase 0 备份的 `persist.img` 和 `modemst1/2.img` 依然是无价之宝**！）。
2. **盲操进入 9008 模式（不需要屏幕亮）**：
   - 拔掉 USB 线，长按 **电源键 + 音量上** 15 秒确保手机完全彻底关机；
   - **同时按住「音量上键 + 音量下键」不松手**保持约 5 秒；
   - 保持按住两个音量键的同时，将 USB 数据线插入电脑（**直接插主板后置 USB 口，尽量别用扩展坞**）；
   - 在 Windows 设备管理器 **端口 (COM 和 LPT)** 中看到 **`Qualcomm HS-USB QDLoader 9008 (COMx)`** 即说明成功进入 9008，松开按键（注意：如果在 9008 停留超过 10 秒没点 Start，手机可能会自动退出 9008 重启，建议先打开 MSM 工具再插线）。
3. **执行一键救砖**：
   - 管理员身份运行 `MsmDownloadTool V4.0.exe`（Target 选对应版本如 `O2` / `H2`），列表中状态显示 **`Connected`** 后点击 **Start**；
   - 等待约 5 分钟进度条走完显示绿色 `Download Complete`，手机自动重启回到全新出厂系统！
