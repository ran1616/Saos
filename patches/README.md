# Patch Directory Convention for GitHub Actions CI (`01` & `02` Workflows)

将 Phase 3 与 Phase 4 在内核、设备树与 `hybris-boot` 中产生的修改，按字母序导出标准 `.patch` 文件放在对应子目录：

- `patches/kernel/`：应用于 `kernel/oneplus/sm8150`（例如 `0001-defconfig-sailfish-systemd.patch`、`0002-initramfs-ignore-skip-initramfs.patch`）
- `patches/device/`：应用于 `device/oneplus/sm8150-common`（例如 `0001-boardconfig-permissive-cmdline.patch`）
- `patches/hybris/`：应用于 `hybris/hybris-boot`（例如 `0001-fixup-mountpoints-guacamole-ufs.patch`）

`01-kernel-check-and-build.yml` 与 `02-hybris-hal-base.yml` 会在编译前自动按文件名顺序执行 `git apply`。
