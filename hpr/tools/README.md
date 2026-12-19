# hpr/tools

Windows 路径第三方件，`mkhpr.sh` 会原样投放到 HPR 的 `/mboot/tools/`：

| 文件 | 来源 | SHA256 |
|------|------|--------|
| `wimboot-v2.8.0-1/wimboot.x86_64` | **本地静默 fork**：ipxe/wimboot v2.8.0 + MultiOS-USB 4 个 patch，仅删除欢迎横幅（详见 `SILENT.md`） | `1d4db6623fa64e2a361c204bfcb1fa95fbc5b411de667be412578b2492599c4d` |
| `wimboot-v2.8.0-1/wimboot-v2.8.0-silent-src.tar.gz` | 上述 fork 的完整修改源码（GPLv2+ 合规） | `643a4d6da95bb2aa6c7cf83359fa3c1aaa07e079990b0d3233d604971b212740` |
| `mountiso/mountiso64.exe` | MultiOS-USB mountiso v0.1.0（GPLv3，https://gitlab.com/MultiOS-USB/mountiso/-/releases/v0.1.0） | `72b0b68443bee9e92c9005227c56c75b3d5b7cbc0308e1a98391f5ed4f19c885` |
| `mountiso/mountiso-v0.1.0-src.tar.gz` | mountiso v0.1.0 完整源码（GPLv3 合规） | `efd22015e635bb3f123efe3a128eaad19170be47595c8ea8d1d38ad7c5017f7e` |
| `windows/Winpeshl.ini` | MultiOS-USB 模板（启动 mountiso 后执行 `x:\setup.exe`） | — |

- wimboot 原版二进制取自现有 `Support/Release/EFI/MW/Helper/MultiOS.HPR` 的 `/tools/`；
  本地 fork 仅删除 `src/efimain.c` 的欢迎横幅，避免覆盖固件 BootUI 进度画面。
  上游 `quiet` 压不掉横幅（横幅在解析命令行前打印）。
- 重建：`cd hpr/tools/wimboot-v2.8.0-1 && ./build-silent.sh`（源码已随包，离线可建）。
- `mountiso/SHA256SUMS` 为上游自带校验文件，64 位哈希与上表一致。
- 许可证：wimboot **GPLv2-or-later**、mountiso **GPLv3**，均与 mboot 的 GPLv3
  兼容；两者的完整源码均已随包（`*-src.tar.gz`），无需外部获取。