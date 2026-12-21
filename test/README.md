# mboot 测试环境与 M1/M2/M4 结果（更新至 2026-12-21）

## 环境

- ISO（`/mwdev/ISO/`）：
  - `ubuntu-26.04.1-desktop-amd64.iso`（casper）
  - `Fedora-Workstation-Live-45-1.4.x86_64.iso`（dracut 111）
  - `archlinux-2026.11.01-x86_64.iso`（archiso，仅提供 `boot/grub/loopback.cfg`）
- QEMU `qemu-system-x86_64`（KVM 可用）；OVMF 用系统 `/usr/share/OVMF/`。
- 单盘 e2e 载体（`test/run-e2e.sh`）：GPT 测试盘 = p1 ESP（`mboot.efi` + grub + 载荷）
  + p2 数据分区（放 ISO）；数据分区可选 FAT32（默认）、ext4（`^64bit,^metadata_csum`,
  `-m 0`）或 exFAT。OVMF 直接引导 p1 的 `EFI/BOOT/BOOTX64.EFI`。
- 脚本环境变量：
  - `MBOOT_DEBUG=1|0`（默认 1）——是否在 `vd.cfg` 写 `mboot_debug=1`；
  - `E2E_TIMEOUT`（默认 240，矩阵 300）；
  - `EXPECT=pass|E##`——失败用例断言 `fail code=E##`，其余断言 `evt=rdinit_done`。
- 失败用例：`test/run-fail.sh e02|e04`（默认 e02）。

## M1 端到端结果

| 族 | ISO | 数据分区 | 结果 | 证据 |
|----|-----|----------|------|------|
| dracut | Fedora 45 | FAT32 | **pass** | `localhost-live login:`；dmsquash 消费 `/dev/loop7` |
| archiso | Arch 2026.11.01 | FAT32 | **pass** | `archiso login:`；由 loopback.cfg 的 img_dev/img_loop 启动 |
| casper | Ubuntu 26.04.1 | ext4 | **pass** | GDM 启动，`ubuntu login:` |

详细版本/哈希见 `ISO-MATRIX.md`。

## M2 收口结果

### 调试参数改为显式开关

- `grub.cfg` 默认 `set mboot_debug=0`；`vd.cfg`（或命令行）可写 `mboot_debug=1`
  打开。`tools/mkhpr.sh` 第 4 个参数为 1 时写入该行，`test/run-e2e.sh` 由
  `MBOOT_DEBUG`（默认 1）透传。
- `grub-core/loader/mboot.h` 的 `mboot_debug_on()` 只认 `1`/`yes`/`true`；
  打开时追加 `mboot.debug=1` + `console=ttyS0,115200`，关闭时两者都不追加。

### 失败用例（`test/run-fail.sh [e02|e04]`）

| 用例 | 构造 | 断言 | 结果 |
|------|------|------|------|
| E02 | 空数据分区 + `vdisk="missing.iso"`（GRUB 层） | `fail code=E02`、`press Enter to reboot`、无 `Unknown command`、超时前未退出（未自动重启） | **pass** |
| E04 | Ubuntu ISO 放 exFAT 分区（包装器层，initrd 无 exfat 模块） | `fail code=E04`（`mount exfat on /dev/sda2 failed`） | **pass** |
| E08 | `vdisk="a b.iso"`（GRUB 层） | `fail code=E08` + `whitespace`、`press Enter`、超时未退出 | **pass** |
| E11 | helper 的 p1 删除 `wimboot.x86_64`（GRUB 层，用例可恢复） | `fail code=E11` + `wimboot.x86_64`、`press Enter`、超时未退出 | **pass** |

- 两级失败入口都按 R3 停住等待回车，读不到输入就一直等，**不自动重启、不循环**：
  - GRUB 层 `mboot_fail`（`read -s` + `reboot`；依赖 mkimage 的 `read` 模块）；
  - 包装器 `mboot_fail`（`read < /dev/console` 阻塞等待 + `reboot -f`）。
- E02 用 `-no-reboot` 运行：若脚本自动重启，QEMU 会提前退出；实测被 `timeout` 杀掉
  （rc=124），证明停在等待状态。
- E11 需要现成 Windows helper（默认 `build/helper-win11b.img`）；用例会临时删除
  helper p1 的 `wimboot.x86_64`，结束时从备份恢复（`trap` 保证异常也恢复）。
- E08 用 GRUB `regexp` 检测空格/引号；`regexp --set=var` 默认取**第 1 个捕获组**，
  模式必须写成 `'( )'` / `'(")'` / `"(')"`，否则无捕获组时会 unset 变量、检测失效。
- E04 走 `mboot_mount_source` 的挂载失败路径：blkid 识别出 `exfat`，但包装器内
  `modprobe/insmod exfat` 均失败 → 报 E04 并停住。GRUB 侧（mboot.efi 内置 exfat）
  能正常读取该分区，两者模块集独立。
- `mboot_scan_by_file` 对“能识别类型但加载不了模块”的分区也会记下类型，扫描结束仍
  未命中时统一报 `E04 fs module missing: <type>`（避免退化成误导性的 E12）。

### 回归矩阵（`test/run-matrix.sh`）

| 族 | 数据分区 | 断言 | 结果 |
|----|----------|------|------|
| dracut（Fedora 45） | FAT32 | `evt=rdinit_done` + `localhost-live login:` | **PASS** |
| archiso（Arch 2026.11.01） | FAT32 | `evt=rdinit_done` + `archiso login:` | **PASS** |
| casper（Ubuntu 26.04.1） | ext4 | `evt=rdinit_done` + `ubuntu login:` | **PASS** |

日志留存：`build/serial-<name>.log`、`build/e2e-<name>.out`；失败用例另有
`build/serial-e02.log`、`build/serial-e04.log`。

## M4 Windows 路径结果（2026-12-19）

| 项 | 结果 | 证据 |
|----|------|------|
| wimboot 引导 | **通过** | Win11 26H2 商业版/LTSC：`wimboot v2.8.0` → `Loading files...` → Windows 11 安装程序界面 |
| mountiso 呈现 ISO | **通过**（LTSC 用例） | Setup 分区页能看到“磁盘 1 分区 2: MBOOTDATA 5.6GB”，即 ISO 所在介质 |
| 实际部署 | **通过（Win10 21H2）** | 越过选择分区，进入“正在准备要安装的文件”，文件复制到 40%（截图 `build/win10-final.png`） |
| Win11 完整安装 | **通过（物理机 TPM 2.0）** | 物理机 TPM 2.0 环境完整安装成功（2026-12-21 确认）；此前 QEMU 无 TPM 时停在兼容性检查，与 mboot 无关 |

- 验收 ISO：`zh-cn_windows_11_business_editions_version_26h2_x64_dvd_74d48a06.iso`
  （**根目录无 `autounattend.xml`**，SHA256 见 `ISO-MATRIX.md`）。
- Win10 部署 ISO：`zh-cn_windows_10_consumer_editions_version_21h2_updated_sep_2022_x64_dvd_7583ae16.iso`
  （无 `autounattend.xml`）；双盘实测进入实际安装，文件复制到 40% 后按用户要求停止，
  后续属于 Windows 自身安装流程、与引导无关。
- 双盘布局（Windows 用例必须）：
  - disk 0：80GB 空白目标盘（Setup 自行分区/安装）；
  - disk 1：helper + NTFS 数据分区放 ISO；QEMU `bootindex=0` 指向 disk 1。
- 脚本：`test/run-win.sh [iso] [target-gb]`（默认 Win11 26H2、80G）；`WIN_GUI=1`
  显示 GTK 窗口，默认 headless 并在 60/120/180s 截屏到 `build/win-*.ppm`；
  `HELPER_IMG=...` 可复用已建 helper（`.stamp` 匹配时跳过 8GB 拷贝）。
- **Windows ISO 的主树在 UDF**：ISO9660 视图只有 `readme.txt`；`udf` 按 GRUB 平台目录
  放在 `/grub/{x86_64,i386,arm64}-efi/udf.mod`，只在 Windows 分支 `insmod`，注册顺序在
  iso9660 之前。Windows 路径运行基线为 X64。
- **带 `autounattend.xml` 的 ISO（两个 LTSC）会 `CLEAN disk 0` 并预分区**：单盘会
  连 helper/ISO 分区一起删掉；双盘会预造 300MB EFI + 16MB MSR + 全盘 Windows 分区，
  在分区页点“下一步”报“选择此分区进行安装时出错”。这类 ISO 只适合验证“能进 Setup”，
  正常安装请用无 `autounattend.xml` 的 ISO，或保证目标盘与 ISO 盘分离。
- 可视化：`-vga std -display gtk` 起窗口；长时运行需 `tmux` / `systemd --user`
  脱离工具会话，否则会话结束会被 SIGTERM 杀掉。

### 真实固件端到端（MWVD-TEST，2026-12-19）

用 `/mwvm/MWVD-TEST/MWVD-TEST-BASE.img` 的 qcow2 覆盖层启动，不改母盘：

- p1 `EFI/MW/MW.efi`：原固件；`mw.config` 的 `timeout` 改为 30，便于选菜单。
- p2（NTFS，`MWVD-TEST`）：放 `\ISO\<Win10 ISO>` 与 helper（2026-12-19 时旧
  固件固定名为 `\EFI\MW\Helper\MultiOS.HPR`；现行 26065 已改为
  `\EFI\MW\Helper\MBT.HPR`，内容 = `build/MBT-fw.hpr`），并在根 `vd.config`
  追加条目：
  `vdtype iso` / `ostype windows` / `bootmode livecd`。
- 结果：固件菜单出现 “Windows 10 21H2 ISO (mboot)” → 加载辅助启动镜像 →
  **静默 wimboot** → Win10 安装程序语言页。
  静默版串口统计：`wimboot v2.8.0` = **0**、`Unknown command` = **0**；
  证据：`build/serial-fw-iso.log`、`build/fw-silent-now2.png`。
- 静默 wimboot 为本地 fork（v2.8.0 + MultiOS 4 patch，仅删 `efi_main` 欢迎横幅），
  源码与重建脚本见 `hpr/tools/wimboot-v2.8.0-1/SILENT.md`。
- `embedded.cfg` 置空：GRUB 会把嵌入配置里的 `#` 注释当命令，产生两条
  `Unknown command '#'` 覆盖固件进度画面；清空后消失。

Fedora 45 LiveCD（真实固件）：

- 现行固件（26065 起）的 LiveCD 路径固定 helper 文件名为
  `\EFI\MW\Helper\MBT.HPR`；`vd.config` 条目写 `helper "MBT.HPR"` 时从 ISO
  所在卷 p2 取 → mboot 执行 Fedora 原生菜单 → LiveCD 桌面（证据：
  `build/fw-fedora-live2.png`）。不写 `helper` 时从固件自身 ESP 取 `MBT.HPR`。
  2026-12-19 旧固件固定 `MultiOS.HPR`，需以该名部署并写 `helper "MultiOS.HPR"`；
  该临时约束已随固件切换解除。

固件契约（实测 + 源码，2026-12-21 更新）：

- `bootmode livecd` + `vdtype iso/raw` 时，BootUI 固定 helper 文件名为
  `\EFI\MW\Helper\MBT.HPR`（`MwBootLib.h` 的 `EMBED_HELPER_LIVECD_FILE`，
  `HelperBoot.c`），并把 `vd.cfg` 写入 helper ESP 的 `/grub/vd.cfg`。
- 菜单 / `vd.config` 的 `helper` 字段决定**从哪个卷取该 helper**：写了（如
  `helper "MBT.HPR"`）则从 ISO 所在卷取；不写则从固件自身 ESP 取。LiveCD 路径下
  文件名被固定为 `MBT.HPR`（字段值不决定文件名）。
- 2026-12-19 的旧固件曾固定 `MultiOS.HPR`；当前发布模板与固件已统一为 `MBT.HPR`，
  不再需要改名或写 `helper "MultiOS.HPR"`。
- 本测试环境实测：**第二块盘的 `vd.config` 未进入 BootUI 菜单**（卷不在 UI 列表，
  `BootUiAddImageEntry` 返回 `volume not in UI list`）；把 ISO 与 helper 放到引导盘
  p2 后菜单正常出现。

## 实测要点（踩坑记录）

- **cpio 必须含目录条目**：用 `find . -type f` 打包时缺少 `./mboot/`，内核解包后
  `/mboot` 不存在，`rdinit=/mboot/init` 检查失败（`check access ... -2`）。
- **Ubuntu 在 rdinit 阶段没有块设备**：包装器先于发行版 `init-top/udev` 运行，需预加载
  常见存储控制器驱动并等待真实块设备/UUID（旧 `wc -l /proc/partitions > 1` 会被内置 loop
  立即满足而失效）；真实硬件缺失驱动时（VMD/USB UAS/RAID/MMC 等）由有界
  `udev_coldplug` 按 modalias 补加载（2026-12-21 物理机 Mint 27 NTFS E12 修复）。
- **族识别用目录**：Ubuntu 26.04 的 casper squashfs 文件名已变化，按 `/casper`、
  `/LiveOS`、`/arch` 目录判断。
- **Arch 无 `grub.cfg`**：仅 `boot/grub/loopback.cfg`，需作为配置回退执行（依赖
  `iso_path`）。
- **Fedora 的 grub.cfg 用了 `==`**：GRUB 2.12 报 syntax error（菜单仍可执行），
  不影响启动；记录为兼容性观察项。
- **数据分区 FS 与 initrd 模块集相互独立**：GRUB 能读 exFAT 不代表发行版 initrd 能读；
  放 ISO 的分区类型要按目标族选择（Ubuntu 26.04 initrd 无 exfat）。

## 多架构说明

IA32/AARCH64 的 EFI（`BOOTIA32.EFI`/`BOOTAA64.EFI`）与各自 `udf.mod` 已编译并打入
8MB `MBT.HPR`；三份 EFI 均已签名。**未做运行验证**，运行基线仍为 X64。

## casper × NTFS 修复回归（Mint 27，2026-12-20）

环境：真实固件 BootUI（`/mwvm/MWVD-TEST/mint27-ntfs-test.qcow2` 覆盖层，系统 OVMF +
KVM）+ 新 `MBT.HPR` + `linuxmint-27-cinnamon-64bit.iso`（放 NTFS 数据分区 p2）。

> 部署注意：BootUI 的 LiveCD 分支从 **ISO 所在卷**（p2）的 `\EFI\MW\Helper\MBT.HPR`
> 读取 helper；只更新 p1 ESP 里的 `MBT.HPR` 不会生效（本次实测踩坑）。

### 根因（三项叠加）

1. **`--` 分隔符遗漏**：Mint 原生 `grub.cfg` 的 cmdline 末尾是 `--`（两横），mboot 命令层
   原先只识别 `---`，把 `rdinit=/mboot/init` 等追加到 `--` 之后；内核把 `--` 后参数
   原样交给 init（`Run /init as init process`），`rdinit=` 被忽略 ⇒ mboot 包装器在
   Mint 上实际从未运行，`/dev/loop7` 未建立（size=0）。
2. **casper `iso-scan/filename=` 路径**：Mint 原生配置把
   `iso-scan/filename=${iso_path}` 传给 casper；`20iso_scan` 用 ntfs-3g 以 **rw** 挂载
   源分区到 `/isodevice`，`setup_loop` 又在 ISO 文件上建**可写** loop0。关机时
   systemd-shutdown 的 `(sd-fsync)` 对 loop0 做块设备 fsync → `blkdev_issue_flush` →
   loop `lo_req_flush`；此时 ntfs-3g 守护进程已被杀，FUSE 返回 EIO → 块层反复打印
   `I/O error, dev loop0, sector 0 op 0x1:(WRITE) flags 0x800 phys_seg 0` 并卡住关机。
3. **NTFS 源分区无内核驱动**：Mint 27 initrd 不含 ntfs3/ntfs 内核模块，mboot 包装器
   `mboot_mount_source` 直接以 E04 失败；需用 initrd 自带的 `mount.ntfs`（ntfs-3g）
   做**只读 FUSE** 兜底。

### 修复

- `src/grub/grub-core/loader/mboot.h`：
  - casper 族参数改为 `live-media=/dev/loop7`；移除原生 `iso-scan/filename=` /
    `live-media=`（分隔符前后均处理），统一追加唯一 `live-media=/dev/loop7`。
  - 参数插入位置同时识别 `---` 与内核 init 参数分隔符 `--`。
- `hpr/mboot-initrd/mboot/common.sh`：新增 `mboot_mount_fuse_ro()`；
  `mboot_mount_source` 与 `mboot_scan_by_file` 在内核 NTFS 模块不可用时回退
  `/sbin/mount.ntfs -o ro ...`（只读、日志 `evt=fs type=ntfs-3g`）。
- `test/run-e2e.sh`：修正断言行 `${EXPECT:-pass}` 未定义变量报警（`set -u`）。

### 结果

| 场景 | 判定 | 证据 |
|------|------|------|
| Mint 27 NTFS live 启动 | **PASS** | cmdline `... mboot.debug=1 console=ttyS0,115200 live-media=/dev/loop7 --`（无 `iso-scan/filename=`）；`/cdrom` = loop7 iso9660 RO、`/rofs` = loop0 squashfs RO；无 `/isodevice`；`ps` 仅 `/sbin/mount.ntfs -o ro /dev/sda2 /tmp/mboot-src`；`dmesg` I/O error=0；mboot 日志 `evt=fs type=ntfs-3g` + `evt=loop_ready dev=/dev/loop7` |
| `sudo systemctl reboot` | **PASS** | 21.6s 后自动回到 BootUI 菜单；无 `I/O error, dev loop0` 刷屏、无 sd-fsync 重试风暴，日志只有 `reboot: Restarting system` |
| 重启后二次启动 | **PASS** | 再选 Mint：cmdline/loop0+loop7 RO=1 同上；`dmesg` I/O error=0 |
| Ubuntu 26.04.1 casper（ext4） | **PASS** | `MBOOT_DEBUG=1 E2E_TIMEOUT=300 test/run-e2e.sh ... ext4`：`evt=rdinit_done`（fs type=ext4）+ `ubuntu login:` |

残留观察（非错误）：关机日志有 `[FAILED] Failed unmounting cdrom.mount - /cdrom.`
与 `shutdown[1]: Could not detach loopback /dev/loop0|loop7: Device or resource busy`
——因 `/rofs` 的 squashfs loop 持有 `/cdrom` 上的 backing 文件，属 live 系统常见
卸载顺序现象，不影响重启且无 loop I/O 错误。

## Arch/Fedora/Ubuntu 云固件环境复核（2026-12-21）

环境同 Mint 回归：真实固件 BootUI（26065）+ 本轮 `MBT.HPR`（调试串口）+ KVM，ISO 放在
NTFS 数据分区 p2（临时目录中删去 overlay 内 Mint ISO 后换入目标 ISO，改 `vd.config`）。

### 静态复核结论（initrd 脚本/模块）

| 族 | 原生配置与分隔符 | 源码/模块结论 | 是否有同类问题 |
|----|------------------|---------------|----------------|
| Fedora 45（dracut） | `boot/grub2/grub.cfg` 无 `--`/`---`，`root=live:CDLABEL=... rd.live.image` | `dmsquash-live-root` 对 `livedev` 默认 `ro` 挂载（仅 cmdline 显式 `rw` 才 rw）；squashfs loop `losetup -r`、`BASE_LOOPDEV` 默认 `readonly_base=1`（只读）；cow 在 tmpfs；initrd 含 `ntfs3.ko.xz`/`ntfs.ko.xz`（无 ntfs-3g） | 无；全程只读 |
| Arch 2026.11.01（archiso） | 仅 `boot/grub/loopback.cfg`，无 `--`；传 `img_dev=UUID=... img_loop="${iso_path}"` | `archiso_loop_mnt` 因 `img_dev`+`img_loop` 接管：`_mnt_dev ... -r` 只读挂源分区，`losetup --read-only` 建 ISO loop，`archiso_mount_handler` 只读挂载；`copytoram=auto` 满足条件时复制 rootfs 到 tmpfs 并卸载/分离；initrd 含 `ntfs3.ko.zst`/ntfs-3g | 无同类 flush 问题；但原生 `img_dev/img_loop` 使 `archisodevice=/dev/loop7` 不生效（只读无风险） |
| Ubuntu 26.04.1（casper） | `boot/grub/grub.cfg` 为 `--- quiet splash`，无 iso-scan | casper 脚本与 Mint 26.04.2 相同；mboot 归一化为 `live-media=/dev/loop7`，不再走 `20iso_scan` rw 挂源分区；initrd 有 ntfs-3g、无内核 NTFS 模块 → 走 `evt=fs type=ntfs-3g` 只读兜底 | 修复前旧 `iso-scan/filename=` 会触发同类 rw/可写 loop 路径；本轮修复后无 |

### 实测结果（云固件 BootUI 启动 + OS 内重启）

| 族 | cmdline 关键参数 | live 现场 | 重启 | I/O error |
|----|------------------|-----------|------|-----------|
| Fedora 45 | `... mboot.family=dracut ... console=ttyS0,115200 root=live:/dev/loop7`（无分隔符问题） | `/run/initramfs/live`=loop7 iso9660 **RO**；`/run/rootfsbase`=loop0 erofs **RO**；根 overlay 在 tmpfs；mboot `evt=fs type=ntfs3`；默认菜单项带 `rd.live.check`，checkisomd5 通过 | `systemctl reboot` 9.9s 回 BootUI | 0 |
| Arch | `... img_dev=UUID=... img_loop=//archlinux-...iso ... archisodevice=/dev/loop7` | loop1=squashfs **RO**（`/run/archiso/copytoram/airootfs.sfs`）、loop7=iso9660 **RO**（mboot 建，archiso 未用）；根 overlay 在 cowspace tmpfs；无 `/run/archiso/img_dev` 常驻挂载 | `systemctl reboot` 9.1s 回 BootUI | 0 |
| Ubuntu 26.04.1 | `... console=ttyS0,115200 live-media=/dev/loop7 --- quiet splash` | `/cdrom`=loop7 iso9660 **RO**；`/rofs`=loop0 squashfs **RO**；snap loop3..18 全 **RO**；无 `/isodevice`；仅 `mount.ntfs -o ro /dev/sda2 /tmp/mboot-src`；`evt=fs type=ntfs-3g` | 初次 `systemctl reboot` 被 GNOME 会话 inhibitor 拦住；`systemctl reboot -i` 后回到 BootUI 菜单 | 无 loop I/O 错误 |

结论：三族均**不存在** Mint 的 loop0 零长写/flush I/O 错误问题；Ubuntu 的 casper
原生路径已被本轮 `live-media` 归一化覆盖（且 NTFS 上依赖 ntfs-3g 只读兜底）。Arch
的原生 `img_dev`/`img_loop` 与 casper `iso-scan` 同属机制 B 原生路径，但 archiso 全程
只读，无写风险；如后续要求 archiso 也消费 mboot 的 loop7，可剥离 `img_dev`/`img_loop`
走 `archisodevice=/dev/loop7`（需再回归）。

## 物理机 Mint 27 NTFS E12 修复（2026-12-21）

### 现象

真实物理机测试 Mint 27 ISO（载体盘 NTFS）失败于 mboot 包装器：

```
mboot: evt=rdinit_start family=casper
mboot: evt=loop tier=1
mboot: fail code=E12 detail=partition not found
```

同一 ISO/修复在 QEMU（AHCI 盘）环境通过，未暴露该问题。

### 根因

- `rdinit=/mboot/init` 先于 Mint `/init` 的 `init-top/udev` 运行；Mint initrd 的存储驱动
  多为模块（`ahci`、`vmd`、`nvme`、`uas`、RAID、MMC 等），`/conf/modules` 仅含
  raid/linear/efivarfs，控制器冷插拔由 udev 按 modalias 完成。
- 旧包装器只 `modprobe` 少量固定模块（`ahci libahci ata_piix sd_mod scsi_mod usb-storage
  xhci_pci xhci_hcd virtio_blk virtio_pci nvme nvme_core`），缺少 `vmd`（Intel VMD/NVMe）、
  `uas` 等真实硬件所需驱动；旧等待条件 `wc -l /proc/partitions > 1` 又会被内核内置
  `loop0..7` 立即满足，实际没有等待设备枚举。
- 控制器驱动未加载 ⇒ 看不到目标分区 ⇒ `mboot_wait_device` 与文件扫描均失败 ⇒ E12。

### 修复（`hpr/mboot-initrd/mboot/common.sh`）

- 预加载列表扩展为常见真实存储控制器：AHCI/IDE、NVMe、VMD、USB（uhci/ohci/ehci/xhci/
  usb-storage/uas）、virtio-blk/scsi、megaraid_sas/mpt3sas/smartpqi/hpsa/isci/pm80xx/aacraid、
  sdhci*/mmc_core/mmc_block/rtsx_pci_sdmmc。
- `mboot_wait_device` 增加尝试次数参数；快路径 8 次（4s）。未命中时执行有界
  `mboot_udev_coldplug`（`systemd-udevd --daemon` → `udevadm trigger` subsystems/devices
  → `udevadm settle --timeout=15` → `udevadm control --exit` 并等待退出），再按 UUID
  等 60 次（30s）；之后 `mboot_wait_block`（40 次=20s，排除 loop/ram/fd/sr/zram）等待
  真实块设备再扫描。
- E12 前新增 `mboot_diag`：输出 `evt=diag blocks=... uuid=... iso=...` 与每个分区
  `evt=diag dev=/dev/... type=... uuid=...`（无串口也能在控制台看到）。

### 验证（QEMU 云固件 BootUI 26065 + KVM，NTFS p2）

| 场景 | 结果 | 证据 |
|------|------|------|
| Mint 27 最终代码快路径 | **PASS** | 日志 `rdinit_start → loop tier=1 → fs type=ntfs-3g → loop_ready → rdinit_done`（无 `evt=udev`）；启动到桌面/串口登录 |
| Mint 27 强制 udev 路径（测试临时跳过预加载与快路径，仅走 `mboot_udev_coldplug`） | **PASS** | 日志 `evt=udev coldplug done`（约 5.25s）→ `evt=fs type=ntfs-3g` → `evt=loop_ready` → `evt=rdinit_done`；由 udev 按 modalias 加载 `ahci` 并找到 NTFS；进入 Mint 后仅 Mint 自身 `systemd-udevd` 存活（active），`dmesg` I/O error=0 |
| Ubuntu 26.04.1 / Fedora 45 / Arch 2026.11.01 回归 | **PASS** | 三族快路径均成功（`evt=fs type=ntfs-3g` / `ntfs3`），无 loop I/O 错误 |

强制 udev 路径直接验证了真实硬件缺失预加载驱动时的机制：取消预加载/快路径后，
只靠 `mboot_udev_coldplug` 也能加载 AHCI、找到 NTFS 分区并完成只读挂载与 loop7 建立，
且临时 udevd 退出干净、不影响 Mint 自己的 udev 初始化。

## USB 存储承载盘 LiveCD 验证（2026-12-21）

环境：QEMU 11.0.2 + KVM + 系统 OVMF，`-machine q35` +
`-device qemu-xhci,id=xhci -device usb-storage,bus=xhci.0,drive=hd0,bootindex=0`；
**仅挂一块 USB 存储盘**（无 IDE/AHCI/NVMe 盘）。承载盘为
`MWVD-TEST/mint27-ntfs-test.qcow2` 覆盖层（p1 vfat ESP：固件 1.8.26065 +
最新签名 `MBT.HPR`；p2 NTFS：`linuxmint-27-cinnamon-64bit.iso` + Mint 27 livecd 菜单项）。

| 场景 | 结果 | 证据 |
|------|------|------|
| 云固件 USB 引导 + BootUI 菜单 | **PASS** | OVMF 从 USB xHCI 盘 ESP 启动 `BOOTX64.EFI` → `MW.x64.efi`；BootUI 菜单约 9.7s 出现并选中 Linux Mint 27 条目 |
| Mint 27 LiveCD（USB 盘，调试 HPR） | **PASS** | 串口 `mboot:` 日志 `evt=rdinit_start family=casper → evt=loop tier=1 → evt=fs type=ntfs-3g → evt=loop_ready dev=/dev/loop7 → evt=rdinit_done`；进入桌面/串口登录；客机 `lsblk` 显示 `sda 35.2G disk usb`（p1 vfat/p2 ntfs/p3），`loop0`/`loop7` `RO=1`；`dmesg` 有 `xhci_hcd`、`usb-storage 2-1:1.0`、`sd 6:0:0:0 [sda]`，无 I/O error |
| 签名发布 `MBT.HPR`（`build/MBT.HPR`，md5 `95f697a61dfd727f135285679cd7721b`）USB 启动 | **PASS** | 同样进入 Mint 27 LiveCD 桌面（QEMU 截图确认） |
| USB LiveCD 内重启 | **PASS** | `sudo systemctl reboot` 后约 10.2s 回到 BootUI 菜单；无 loop0/loop7 I/O error；菜单超时二次自动启动亦完成 `evt=rdinit_done` |

说明：本结果验证的是云固件 BootUI + mboot LiveCD 的 USB 存储承载路径（USB xHCI +
QEMU `usb-storage` BOT）；`MWVD-TEST/README.md` §3 关于 Windows boot 阶段 `usbstor`
三层栈不启动的结论不受影响。

## 待办

（无）

### 已办结（2026-12-21）

- **Win11 完整安装（TPM 2.0）**：物理机 TPM 2.0 环境实测完整安装成功（此前 QEMU
  无 TPM 停在兼容性检查，属环境门槛）。
- **LiveCD helper 文件名**：固件 26065 已切换为固定加载 `\EFI\MW\Helper\MBT.HPR`
  （`MwBootLib.h` 的 `EMBED_HELPER_LIVECD_FILE`），不再需要旧 `MultiOS.HPR` 命名；
  发布模板 `Support/Release/EFI/MW/Helper/MBT.HPR` 已更新为本轮修复后的签名版。

已完成：`MBT.HPR` 发布签名（8MB 签名包，`tools/build-release.sh`）；wimboot/mountiso 许可证复核（GPLv2+/GPLv3，源码随包）。