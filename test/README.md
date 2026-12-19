# mboot 测试环境与 M1 结果（2026-12-19）

## 环境

- ISO（`/mwdev/ISO/`）：
  - `ubuntu-26.04.1-desktop-amd64.iso`（casper）
  - `Fedora-Workstation-Live-45-1.4.x86_64.iso`（dracut 111）
  - `archlinux-2026.11.01-x86_64.iso`（archiso，仅提供 `boot/grub/loopback.cfg`）
- QEMU `qemu-system-x86_64`（KVM 可用）；OVMF 用系统 `/usr/share/OVMF/`。
- 单盘 e2e 载体（`test/run-e2e.sh`）：GPT 测试盘 = p1 ESP（`mboot.efi` + grub + 载荷）
  + p2 数据分区（放 ISO）；数据分区可选 FAT32（默认）或 ext4（`^64bit,^metadata_csum`,
  `-m 0`）。OVMF 直接引导 p1 的 `EFI/BOOT/BOOTX64.EFI`。

## M1 端到端结果

| 族 | ISO | 数据分区 | 结果 | 证据 |
|----|-----|----------|------|------|
| dracut | Fedora 45 | FAT32 | **pass** | `localhost-live login:`；dmsquash 消费 `/dev/loop7` |
| archiso | Arch 2026.11.01 | FAT32 | **pass** | `archiso login:`；由 loopback.cfg 的 img_dev/img_loop 启动 |
| casper | Ubuntu 26.04.1 | ext4 | **pass** | GDM 启动，`ubuntu login:` |

详细版本/哈希见 `ISO-MATRIX.md`。

## M1 实测要点（踩坑记录）

- **cpio 必须含目录条目**：用 `find . -type f` 打包时缺少 `./mboot/`，内核解包后
  `/mboot` 不存在，`rdinit=/mboot/init` 检查失败（`check access ... -2`）。
- **Ubuntu 在 rdinit 阶段没有块设备**：`/proc/partitions` 只有表头；包装器需预加载
  `ahci/libahci/sd_mod/...` 等存储驱动并有界等待（Fedora/Arch 不受影响）。
- **族识别用目录**：Ubuntu 26.04 的 casper squashfs 文件名已变化，按 `/casper`、
  `/LiveOS`、`/arch` 目录判断。
- **Arch 无 `grub.cfg`**：仅 `boot/grub/loopback.cfg`，需作为配置回退执行（依赖
  `iso_path`）。
- **Fedora 的 grub.cfg 用了 `==`**：GRUB 2.12 报 syntax error（菜单仍可执行），
  不影响启动；记录为兼容性观察项。
- `mboot.debug=1` 当前默认开启（附加 `console=ttyS0` 与 `mboot.debug=1`），发版前关闭。

## 待办

- M2：清理调试参数、增加失败呈现用例、补齐 `test/ISO-MATRIX.md` 回归
- M4：Windows wimboot 路径