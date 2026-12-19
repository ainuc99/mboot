# 测试环境与验证结论（2026-12-19）

## 环境

- ISO：`/mwdev/ISO/`
  - `ubuntu-26.04.1-desktop-amd64.iso`（casper）
  - `Fedora-Workstation-Live-45-1.4.x86_64.iso`（dracut 111）
  - `archlinux-2026.11.01-x86_64.iso`（archiso）
  - `manjaro-kde-26.1.0-260812-linux71.iso`、`openKylin-...`、两套 Windows ISO（备选）
- QEMU：`qemu-system-x86_64`（KVM 可用）；OVMF 用系统 `/usr/share/OVMF/`。
- 直接内核启动（spike）：`qemu -kernel <vmlinuz> -initrd <combined> -append "console=ttyS0 ..."`。

## 已验证结论（S1/S2/S3/S4）

| 项 | 结论 | 证据 |
|----|------|------|
| S1 载荷前置 | 通过：未压缩 cpio 前置于 Ubuntu(cpio)/Fedora(zstd)/Arch(xz) 均可解包并运行 | 三族 `Run /bin/sh`/shell 提示 |
| S1 载荷追加 | 不可靠：追加到 initrd 尾部产生 `Initramfs unpacking failed`（invalid magic/junk） | 四组对照日志 |
| S2 getarg | dracut 与 archiso 均为"最后一次出现生效" | `getarg root` 返回最后一个 `/dev/loop7`；Arch `getarg` 用 `tail -1` |
| S2 loop7 | Ubuntu 运行时 `modprobe loop` 成功，存在 `/dev/loop0..7`；Fedora/Arch 模块树含 loop.ko.xz/.zst | rdinit 诊断包装器输出 |
| S3 挂点 | **目录投文件方案不成立**：Ubuntu 只跑 `ORDER` 列表；Arch 只跑 `/config` 的 `$HOOKS`；dracut 的 `pre-mount` 晚于 `initqueue`（dmsquash 在此） | initrd 解包核对 |
| S3 替代 | **rdinit=/mboot/init 包装器可行**：三族原 init 均正常继续（casper/systemd/archiso） | 三族包装器启动日志 |
| S4 构建 | grub 2.12 out-of-tree 构建成功；mkimage 产出 960KB PE32+ EFI | `mboot-test.efi` |

## 待办（M1）

- 已将 `rdinit` 包装器写入详细设计（ARCHITECTURE v0.4 / DESIGN v0.3）。
- 实现 /mboot/init 的设备准备逻辑（有界等待、fs 模块、loop7、失败停住）。
- 组装 `MBT.HPR` 并用 QEMU OVMF 端到端验证。