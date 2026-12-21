# mboot 验收 ISO 矩阵（M1/M2/M4，2026-12-19）

| 族 | ISO（固定版本） | SHA256 | 数据分区 | 结果 | 备注 |
|----|-----------------|--------|----------|------|------|
| dracut | Fedora-Workstation-Live-45-1.4.x86_64.iso | `68338c6bfe4f0d64151f2e47efe9f44a8855ad05b460e56b844fb3fa2c9a3beb` | FAT32 | pass | dmsquash 消费 `/dev/loop7` |
| archiso | archlinux-2026.11.01-x86_64.iso | `01bcdcf01af2f7d58f2794899c834770d25c9bfc945bd092b32bb66672a4a216` | FAT32 | pass | 仅 `loopback.cfg` |
| casper | ubuntu-26.04.1-desktop-amd64.iso | `601e30fbf5d97759367c632e2c33630665039b7e2158fd068403da3ccf1bda1f` | ext4 | pass | `-O ^64bit,^metadata_csum -m 0` |
| casper (NTFS) | linuxmint-27-cinnamon-64bit.iso | `ec7a7bf20016d2fcc571f3ab677a153086d190c2a956fd15d85e822f48aabbec` | NTFS | pass | 真实固件 BootUI + `MBT.HPR`；`live-media=/dev/loop7` 双只读 loop；ntfs-3g 只读兜底；重启+二次启动通过（2026-12-20） |
| Fedora (云固件 livecd) | Fedora-Workstation-Live-45-1.4.x86_64.iso | `68338c6bfe4f0d64151f2e47efe9f44a8855ad05b460e56b844fb3fa2c9a3beb` | NTFS（引导盘 p2，`MBT.HPR`） | pass | 云固件 BootUI 26065 + 本轮 `MBT.HPR`；`root=live:/dev/loop7`、loop0/loop7 均 RO；默认 Test-media 校验通过；重启 9.9s 回菜单（2026-12-21） |
| Arch (云固件 livecd) | archlinux-2026.11.01-x86_64.iso | `01bcdcf01af2f7d58f2794899c834770d25c9bfc945bd092b32bb66672a4a216` | NTFS（引导盘 p2，`MBT.HPR`） | pass | 云固件 BootUI 26065 + 本轮 `MBT.HPR`；archiso 原生 `img_dev`/`img_loop` 只读路径（loop1/loop7 均 RO，copytoram）；重启 9.1s 回菜单（2026-12-21） |
| Ubuntu (云固件 livecd) | ubuntu-26.04.1-desktop-amd64.iso | `601e30fbf5d97759367c632e2c33630665039b7e2158fd068403da3ccf1bda1f` | NTFS（引导盘 p2，`MBT.HPR`） | pass | 云固件 BootUI 26065 + 本轮 `MBT.HPR`；`live-media=/dev/loop7`、loop0/loop7 及 snap loop 均 RO；ntfs-3g 只读兜底；`systemctl reboot -i` 重启回菜单（2026-12-21） |
| Windows (wimboot) | zh-cn_windows_11_business_editions_version_26h2_x64_dvd_74d48a06.iso | `63fc3d2497f891d64946cb1e9a50c87fe24c605984712391c3441e2f78bc0eb5` | NTFS | pass | 无 `autounattend.xml`；双盘（目标盘 disk 0 + helper/ISO disk 1）；物理机 TPM 2.0 环境完整安装通过（2026-12-21）；QEMU 无 TPM 时仅到 Setup（ISO 可见性由 LTSC 用例分区页证实） |
| Windows 10 (wimboot) | zh-cn_windows_10_consumer_editions_version_21h2_updated_sep_2022_x64_dvd_7583ae16.iso | `4a04679e31beb16d624216af1fb74ab718590edf4a5591c1f95431e4c47a374a` | NTFS | deploy-started | 无 `autounattend.xml`；双盘；越过分区选择，文件复制到 40% 后手动停止（后续为 Windows 自身安装流程） |
| Windows 10 (firmware livecd) | 同上 | `4a04679e31beb16d624216af1fb74ab718590edf4a5591c1f95431e4c47a374a` | NTFS（引导盘 p2） | firmware-to-setup | `MWVD-TEST-BASE.img` qcow2 覆盖层；ISO 放 p2 `\ISO`，helper 以 `\EFI\MW\Helper\MBT.HPR` 命名（26065 起；2026-12-19 旧固件时为 `MultiOS.HPR`）；静默 wimboot→语言页（banner/# 均为 0） |
| Fedora (firmware livecd) | Fedora-Workstation-Live-45-1.4.x86_64.iso | `68338c6bfe4f0d64151f2e47efe9f44a8855ad05b460e56b844fb3fa2c9a3beb` | NTFS（引导盘 p2） | firmware-livecd | vd.config 写 `helper "MBT.HPR"`（决定从 ISO 所在卷取 helper；现行固件固定文件名 MBT.HPR）；写后进入 Fedora Live 桌面 |

说明：

- Linux 测试载体为 `test/run-e2e.sh` 生成的单盘（p1 ESP + p2 数据分区），OVMF 直接引导；
  不涉及 `/dev/sdd` 与 `/mwvm` 资产。
- Windows 测试必须双盘：目标盘在前（Windows 的 disk 0），helper/ISO 盘在后；带
  `autounattend.xml` 的 ISO 会 `CLEAN disk 0`，单盘会把 ISO 分区一起删掉。
- 真实固件（MWVD-TEST）实测：BootUI 只把引导盘的卷加入 UI 列表，第二块盘的
  `vd.config` 不会出现在菜单；ISO 与 helper 需放引导盘数据分区。LiveCD 路径固定加载
  该卷的 `\EFI\MW\Helper\MBT.HPR`（文件名固定为 MBT.HPR；menu 的 `helper` 字段
  决定取哪个卷；2026-12-19 旧固件曾固定 `MultiOS.HPR`）。
- 换 ISO 版本时先更新本表，再跑回归。

## 回归记录

| 日期 | 范围 | 命令 | 结果 |
|------|------|------|------|
| 2026-12-19 | M1 端到端 | `test/run-e2e.sh <iso> fat\|ext4` | 三族 pass |
| 2026-12-19 | M2 三族矩阵 | `test/run-matrix.sh all` | Fedora/Arch/Ubuntu 均 PASS |
| 2026-12-19 | M2 失败用例 | `test/run-fail.sh e02`；`test/run-fail.sh e04` | E02/E04 断言通过（均停住等回车） |
| 2026-12-19 | M4 E11 用例 | `HELPER_IMG=build/helper-win11b.img test/run-fail.sh e11` | PASS（缺 wimboot 时停住等回车，helper 已恢复） |
| 2026-12-19 | M4 E08 用例 | `test/run-fail.sh e08`；随后 `e02` 回归 | 均 PASS（空格路径/缺 ISO 均停住） |
| 2026-12-19 | M4 Windows | 双盘手工用例（Win11 26H2 无 autounattend） | 进入 Setup；ISO 分区可见；TPM 阻断继续 |
| 2026-12-19 | M4 Windows 脚本 | `HELPER_IMG=build/helper-win11b.img test/run-win.sh` | PASS；120s 截图为语言选择页 |
| 2026-12-19 | M4 Win10 部署 | 双盘手工（disk0 80G + disk1 `helper-win10.img`） | wimboot → Setup → 越过分区选择，文件复制 40%（截图 `build/win10-final.png`） |
| 2026-12-19 | 真实固件 ISO | `MWVD-TEST-BASE.img` qcow2 覆盖层 + p2 `\ISO`/`MultiOS.HPR` | 固件菜单 → wimboot → Win10 Setup 语言页（`build/fw-iso-setup.png`） |
| 2026-12-20 | casper×NTFS 修复回归（Mint 27） | QEMU KVM + 真实固件 BootUI：启动 → live 检查 → `sudo systemctl reboot` → BootUI 菜单 → 再次启动 | PASS：`live-media=/dev/loop7`；loop0(squashfs)/loop7(iso) RO=1；无 `/isodevice`；I/O error=0；重启 21.6s 回菜单且无 loop0 报错；二次启动正常 |
| 2026-12-20 | casper 回归（Ubuntu 26.04.1） | `MBOOT_DEBUG=1 E2E_TIMEOUT=300 test/run-e2e.sh ubuntu-26.04.1-desktop-amd64.iso ext4` | PASS：`evt=rdinit_done`（fs type=ext4）→ `ubuntu login:`；`live-media=/dev/loop7` 路径正常 |
| 2026-12-21 | 云固件环境复核（Fedora 45） | 真实固件 BootUI + `/tmp/MBT-fw-test.HPR`（debug=1）+ NTFS p2 ISO | PASS：`evt=fs type=ntfs3`；loop7 iso9660 RO + loop0 erofs RO；`systemctl reboot` 9.9s 回 BootUI，I/O error=0 |
| 2026-12-21 | 云固件环境复核（Arch 2026.11.01） | 同环境 + `archlinux-2026.11.01-x86_64.iso` | PASS：`evt=fs type=ntfs3`；archiso 自行只读挂源分区 + ro loop，copytoram 后仅 loop1(squashfs ro)/loop7(ro)；重启 9.1s 回 BootUI，I/O error=0 |
| 2026-12-21 | 云固件环境复核（Ubuntu 26.04.1） | 同环境 + `ubuntu-26.04.1-desktop-amd64.iso` | PASS：`evt=fs type=ntfs-3g`；`/cdrom`=loop7 iso9660 RO、`/rofs`=loop0 squashfs RO、snap loop 全 RO；`systemctl reboot -i` 回 BootUI，无 loop I/O 错误 |
| 2026-12-21 | M4 Win11 完整安装 | 物理机（TPM 2.0） | PASS：Win11 完整安装成功（2026-12-21 确认） |