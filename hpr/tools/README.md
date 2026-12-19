# hpr/tools

Windows 路径第三方件，`mkhpr.sh` 会原样投放到 HPR 的 `/mboot/tools/`：

| 文件 | 来源 | SHA256 |
|------|------|--------|
| `wimboot-v2.8.0-1/wimboot.x86_64` | MultiOS-USB 构建的 wimboot v2.8.0-1（https://gitlab.com/MultiOS-USB/wimboot/-/releases/v2.8.0-1） | `f1d9c03f48f92e58ff3c54763d630ece3337e0415053fd7e0e1e5ba8750691aa` |
| `mountiso/mountiso64.exe` | MultiOS-USB mountiso v0.1.0（https://gitlab.com/MultiOS-USB/mountiso/-/releases/v0.1.0） | `72b0b68443bee9e92c9005227c56c75b3d5b7cbc0308e1a98391f5ed4f19c885` |
| `windows/Winpeshl.ini` | MultiOS-USB 模板（启动 mountiso 后执行 `x:\setup.exe`） | — |

- 上述二进制取自现有 `Support/Release/EFI/MW/Helper/MultiOS.HPR` 的 `/tools/`，未改动。
- `mountiso/SHA256SUMS` 为上游自带校验文件，64 位哈希与上表一致。
- 许可证随上游（wimboot / mountiso），入库仅保存二进制与来源；GPL 兼容性复核见
  `docs/ARCHITECTURE.md` §9-7（待办）。