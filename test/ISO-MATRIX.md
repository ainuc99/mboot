# mboot 验收 ISO 矩阵（M1，2026-12-19）

| 族 | ISO（固定版本） | SHA256 | 数据分区 | 结果 | 备注 |
|----|-----------------|--------|----------|------|------|
| dracut | Fedora-Workstation-Live-45-1.4.x86_64.iso | `68338c6bfe4f0d64151f2e47efe9f44a8855ad05b460e56b844fb3fa2c9a3beb` | FAT32 | pass | dmsquash 消费 `/dev/loop7` |
| archiso | archlinux-2026.11.01-x86_64.iso | `01bcdcf01af2f7d58f2794899c834770d25c9bfc945bd092b32bb66672a4a216` | FAT32 | pass | 仅 `loopback.cfg` |
| casper | ubuntu-26.04.1-desktop-amd64.iso | `601e30fbf5d97759367c632e2c33630665039b7e2158fd068403da3ccf1bda1f` | ext4 | pass | `-O ^64bit,^metadata_csum -m 0` |

说明：

- 测试载体为 `test/run-e2e.sh` 生成的单盘（p1 ESP + p2 数据分区），OVMF 直接引导；
  不涉及 `/dev/sdd` 与 `/mwvm` 资产。
- 换 ISO 版本时先更新本表，再跑回归。
- Windows 10/11 ISO 的 wimboot 路径在 M4 接入后补充本表。