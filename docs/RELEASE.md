# Release build（签名 MBT.HPR）

`tools/build-release.sh` 负责构建 → 签名 X64/IA32/AARCH64 三份 EFI → 打包 `MBT.HPR`
→ 校验，用于正式发布链。**HPR 容器本身没有 EFI 签名**：Secure Boot 校验的是 HPR 内
ESP 对应架构的 `BOOT*.EFI`，所以必须**先签 EFI、再打包**。
现有 `Support/SecureBoot/tools/sign_efi.sh` 只扫描 `.efi` 文件，不能签 HPR。

## 命令

```sh
cd /home/wave/mboot
MBOOT_DB_KEY=/path/to/mw-db.key \
MBOOT_DB_CERT=/path/to/mw-db.crt \
  tools/build-release.sh \
    00000000-0000-0000-0000-000000000000 Win10.iso build/MBT.HPR 0 windows
```

- 第 1/2 参是 `vd.cfg` 的占位值；固件启动时会覆盖 `/grub/vd.cfg`，发布 HPR 不依赖它们。
- 第 4 参 `debug=1` 会写 `mboot_debug=1`（仅测试）；正式发布用 `0`。
- 第 5 参 `ostype` 为占位，固件按菜单条目覆盖；Linux/Windows 发布可用同一 HPR。
- 签名失败、或 HPR 内任一 `BOOT*.EFI` 校验失败时脚本会退出非 0。

## 默认尺寸（约 8MB）

`mkhpr.sh` 默认 `ESP_MB=7`、`HPR_MB=8`、`ESP_START=128`，小 ESP 用
**FAT16 + 1KB 簇**（与 `WIN.HPR` 同量级，避免 160MB 空包）；需要更大 ESP 时用同名
环境变量覆盖。8MB 包已在真实固件中启动到 Win10 Setup 验证。

## 三架构布局

`MBT.HPR` 的 ESP 同时包含：

- `/EFI/BOOT/BOOTX64.EFI`、`BOOTIA32.EFI`、`BOOTAA64.EFI`（构建/签名产物，文件名不同）；
- `/grub/x86_64-efi/udf.mod`、`/grub/i386-efi/udf.mod`、`/grub/arm64-efi/udf.mod`
  （同名模块按 GRUB 平台目录分开，不会互相覆盖）；
- `grub.cfg`、`initrd.cpio`、`grubenv`、`/mboot/tools/` 三架构共用。

IA32/AARCH64 为**编译产物**，尚未做运行验证；运行基线仍是 X64。

## 可选：装入发布模板

```sh
MBOOT_INSTALL_DIR=/home/wave/edk2-202605/MultiwarePkg/Support/Release/EFI/MW/Helper \
  tools/build-release.sh ... 
```

`publish.sh` 会把模板里的 `MW/Helper/*.HPR` 整树带入发布包；`sign_efi.sh` 之后
只签发布树里的 `.efi`，不会改 HPR（HPR 内的 EFI 已在打包前签好）。

## 无签名测试构建

```sh
MBOOT_SIGN=0 tools/build-release.sh 0000... Win10.iso build/MBT-unsigned.hpr 1 windows
```

## 边界

- mboot **不支持、不开启 Secure Boot**（R6）；这里的签名只为与现有发布链保持一致，
  不代表获得 SB 支持。
- 签名证书是 MultiwarePkg `Private/SecureBoot/certs/mw-db.{key,crt}`，不入库。
- wimboot/mountiso 的许可证与源码见 `hpr/tools/README.md` 与各自 `SOURCE.md`/`SILENT.md`。