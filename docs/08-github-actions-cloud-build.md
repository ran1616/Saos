# 子手册 08：GitHub Actions 方案 A 免费云端编译与纯 SSH Key 闭环指南

> **涵盖任务**：`C1.1` – `C1.6`  
> **架构定位**：在无本地 250GB Ubuntu 物理机的条件下，采用 **“Windows 本地（AI Agent + Git SSH + `adb`/`fastboot`）+ GitHub Actions 公开仓库免费 Runner（三阶段拆解 + Release 中继）”** 完成全链路编译。  
> **配套清单与工作流**：  
> - 隐私保护：[../.gitignore](../.gitignore)  
> - 源码清单：[../manifests/guacamole.xml](../manifests/guacamole.xml) 与 [../manifests/slimming-hybris-18.1.xml](../manifests/slimming-hybris-18.1.xml)  
> - 三条流水线：[01-kernel-check-and-build.yml](../.github/workflows/01-kernel-check-and-build.yml)、[02-hybris-hal-base.yml](../.github/workflows/02-hybris-hal-base.yml)、[03-sfos-packages-and-rootfs.yml](../.github/workflows/03-sfos-packages-and-rootfs.yml)

---

## C1.1 纯 SSH Key 连接 GitHub 与隐私防泄漏红线

**为什么不需要把账号密码或 Personal Access Token 交给 AI？**  
本项目的三条 GitHub Actions 流水线均已配置 **“分支推送即触发（`push` to `build/kernel` / `build/hal-base` / `build/sfos-image`）+ 自动将编译日志与镜像上传至公开 GitHub Releases（借助 Runner 内置 `GITHUB_TOKEN`）”**。因此，本地 Windows 端**只需要 SSH Key** 即可实现完整闭环！

### 推荐方案：单仓库 Deploy Key（最小权限隔离，最安全）

相比全局账户 SSH Key，强烈推荐在 GitHub 新建一个专门的 **Public（公开）仓库**（例如 `sailfishos-guacamole-port`，公开仓库才享有免费无限 GitHub Actions 时长），并仅为其绑定 **Deploy Key**：

1. **在 Windows PowerShell 生成专用 `ed25519` 密钥对**：
   ```powershell
   ssh-keygen -t ed25519 -C "sailfishos-guacamole" -f "$HOME\.ssh\id_ed25519"
   Get-Content "$HOME\.ssh\id_ed25519.pub"
   ```
2. **在 GitHub 添加 Deploy Key**：
   - 打开你新建的公开仓库 → `Settings` → `Deploy keys` → `Add deploy key`
   - Title 填 `guacamole-ai-porter`
   - Key 粘贴上一步输出的 `ssh-ed25519 ...` 公钥内容
   - **务必勾选 `Allow write access`**（允许推送代码与触发编译，且该密钥完全无法访问你账号下的任何其他仓库！）
3. **验证 SSH 连通性**：
   ```powershell
   ssh -T git@github.com
   # 预期看到: Hi <owner>/<repo>! You've successfully authenticated, but GitHub does not provide shell access.
   ```
4. **本地仓库绑定远程地址**：
   ```powershell
   git init -b main
   git remote add origin git@github.com:<你的用户名>/<你的仓库名>.git
   ```

> [!CAUTION]
> **公开仓库隐私铁律（Public Repo Privacy Redline）**：
> - 由于仓库为 Public，**绝对禁止**将 `backups/`（含 `persist.img`、`modemst1.img`、`modemst2.img`、`fsg.img`、`param.img`）提交或推送至 GitHub！这些分区包含你手机的真实 IMEI、Wi-Fi/蓝牙 MAC 与唯一指纹校准数据。
> - 每次 `git add` 前务必检查 `git status`，确保根目录的 `.gitignore` 正常拦截了 `backups/`、`*.img`、`logs/`、`downloads/`、`references/`。

---

## C1.2 GitHub 免费 Runner (`ubuntu-22.04`) 磁盘账本与源码极限瘦身原理

GitHub 免费 `ubuntu-22.04` Runner 默认仅有 ~25–30 GB 剩余空间，直接执行 Phase 4 的 `hybris-18.1` 全量同步必定报 `No space left on device`。`02-hybris-hal-base.yml` 通过以下四重组合拳把空间压入可用区间：

| 优化手段 | 节省 / 释放空间 | 实现位置 |
| :--- | :--- | :--- |
| **1. `easimon/maximize-build-space@v10` LVM 合并 + 8GB Swap** | **腾出 ~105+ GB 连续空间** + 8GB Swap 防 `ld.lld` OOM | 自动清理 dotnet/android/haskell/codeql/docker 并合并 `/` 与 `/mnt` 到 `/mnt/habuild` |
| **2. 容器内非 root `builder` 用户 + `USER` 变量** | 防止 Android 11 Soong 因 root 或缺 `USER` 报错退出 | 在 `ubuntu:20.04` 内以宿主机 `$UID:$GID` 建 `builder` 用户执行 `make` |
| **3. 浅克隆 `repo init --depth=1` + `-c`** | **节省 ~25–30 GB** | 仅拉当前分支最新 1 次提交（不加 `--fetch-submodules`） |
| **4. `manifests/slimming-hybris-18.1.xml` 裁剪** | **再省 ~20–25 GB** | 移除 `darwin-x86` 工具链、`chromium-webview`、`cts`、`pdk`、`test/vts` |

> **第 3 阶段容器镜像提示**：`03-sfos-packages-and-rootfs.yml` 默认使用 Docker Hub 已验证存在的 **`coderus/sailfishos-platform-sdk:4.6.0.13`**（Sailfish 5 可切至 `5.0.0.43`），并在容器内自动拉取 `droid-hal-device`/`droid-hal-configs`/`droid-hal-version` 子模块及自动映射 `oneplus-guacamole-aarch64` Target。

> **AI 排错提示（Soong `<remove-project>` 报错）**：若 `repo sync` 报 `remove-project element specifies non-existent project`，说明上游 `hybris-18.1` 清单未包含该名称。AI 只需查看云端 `repo_sync.log` 确认报错行，从 `manifests/slimming-hybris-18.1.xml` 删除或修正对应 `<remove-project>` 后重新推送触发即可。

---

## C1.3 三阶段流水线分工与纯 SSH 触发矩阵

| 阶段流水线 | 纯 SSH 触发指令（本地执行） | 云端核心动作 | 自动发布 Release Tag | 耗时参考 |
| :--- | :--- | :--- | :--- | :--- |
| **01 内核快检流** | `git push origin HEAD:build/kernel -f` | 浅克隆内核 + 打 `patches/kernel/` + `mer_verify_kernel_config` + 编译 `Image.gz-dtb` 与 `.ko` | `ci-kernel-latest` | ~15–25 分钟 |
| **02 HAL 底座流** | `git push origin HEAD:build/hal-base -f` | 清理空间 + 同步瘦身版 `hybris-18.1` + 编译 `hybris-hal` & `droidmedia`（**全周期仅需跑通 1–2 次**） | `hal-base-hybris-18.1` | ~3–5 小时 |
| **03 旗鱼打包装流** | `git push origin HEAD:build/sfos-image -f` | 从 `hal-base-hybris-18.1` 拉取底座 + 在 `coderus/sailfishos-platform-sdk` (`--privileged`) 编译 RPM & `mic` 打包 | `sfos-build-latest` | ~25–40 分钟 |

---

## C1.4 – C1.6 Windows 本地 AI Agent 全自动闭环 SOP（纯 SSH + 免 Token）

### 1. 触发任意阶段云端编译
AI 在本地完成补丁或 `hybris/droid-configs` 修改后：
```powershell
git add patches/ manifests/ rpm/ hybris/ .github/
git status   # 再次肉眼确认不含 backups/ 与 *.img！
git commit -m "chore(guacamole): update kernel or droid-config"
git push origin HEAD:main

# 仅需触发哪一阶段，就强推到对应的 build/* 触发分支：
git push origin HEAD:build/kernel --force
# 或：git push origin HEAD:build/hal-base --force
# 或：git push origin HEAD:build/sfos-image --force
```

### 2. 免鉴权查询公开仓库运行状态（PowerShell）
对于 **Public（公开）仓库**，Windows 无需任何 Token 即可直接查询最新运行状态：
```powershell
$owner = "<你的用户名>"
$repo  = "<你的仓库名>"
$run = (Invoke-RestMethod "https://api.github.com/repos/$owner/$repo/actions/runs?per_page=1").workflow_runs[0]
Write-Output ("RunID=$($run.id) Name=$($run.name) Status=$($run.status) Conclusion=$($run.conclusion) URL=$($run.html_url)")
```

### 3. 自动拉取云端编译日志或刷机产物到 `logs/` & `downloads/`
由于三份 Workflow 均配置了 `if: always()` 发布公开 Release，无论编译**成功还是失败**，AI 都能直接用 `curl.exe` 下载排查或刷机：
```powershell
mkdir -Force logs, downloads

# 示例 1：内核流水线失败时，拉回日志给 AI 自动分析修复
curl.exe -L -o logs\mer_kernel_check.log "https://github.com/$owner/$repo/releases/download/ci-kernel-latest/mer_kernel_check.log"
curl.exe -L -o logs\kernel_build.log     "https://github.com/$owner/$repo/releases/download/ci-kernel-latest/kernel_build.log"

# 示例 2：HAL 底座流水线日志排查
curl.exe -L -o logs\hybris_hal_build.log "https://github.com/$owner/$repo/releases/download/hal-base-hybris-18.1/hybris_hal_build.log"

# 示例 3：第 3 阶段编完后，直接下载刷机包与 hybris-boot.img
curl.exe -L -o logs\sfos_rpm_mic.log     "https://github.com/$owner/$repo/releases/download/sfos-build-latest/sfos_rpm_mic.log"
curl.exe -L -o downloads\hybris-boot.img "https://github.com/$owner/$repo/releases/download/sfos-build-latest/hybris-boot.img"
```
*(若后续安装了 `gh` CLI 并 `gh auth login`，也可直接使用 `gh workflow run` 手动传参运行各流水线、用 `gh run watch` 实时盯盘以及 `gh run view --log-failed` 查看步骤级日志。)*

---

## 云端编译准备验收门禁（Exit Criteria）

- [ ] 已在本地生成 `~/.ssh/id_ed25519` 并为公开移植仓库添加勾选 `Allow write access` 的 Deploy Key；
- [ ] `ssh -T git@github.com` 认证成功；
- [ ] `git status` 验证 `.gitignore` 严格屏蔽了 `backups/` 与 `*.img`；
- [ ] 本地代码已推送至 `main` 及 `build/kernel`，并成功跑通首次 `01-kernel-check-and-build.yml` 获取 `mer_kernel_check.log`；
- [ ] 已更新 [STATE.md](../STATE.md) 中的 `C1.1` – `C1.6`。
