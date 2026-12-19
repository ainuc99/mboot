# mboot 架构设计

- 版本：v0.2（2026-12-19）
- 状态：初稿（基于 [README](../README.md) 的需求定案、Q1~Q9 方向性决议与 R1~R8 复核决议）
- 范围：本文描述 mboot 的系统结构、引导流程、定制 grub2 改造面、注入载荷、集成契约与验收口径

## 1. 范围与目标

### 1.1 目标

1. **Windows ISO 启动**：从云固件菜单启动 Windows 安装 ISO，进入安装流程（wimboot 路径）。
2. **Linux ISO 启动**：启动 Linux Live ISO，进入发行版 LiveCD 体验（loop/dm 注入路径）。
3. **归一化启动**：initrd 运行期零 per-ISO 定制；体系差异收敛在 helper 的 `linux` /
   `initrd` 命令追加层，不依赖 findiso / fromiso 之类非原生补丁机制。
4. **光驱等价体验**：透出 ISO 原生菜单与超时逻辑，ISO 提供的各菜单入口按原生行为执行，
   用户使用上无感差异。

### 1.2 非目标（明确不做）

- **Secure Boot 不支持**：云固件虽支持 SB，但链路其他阶段无法完整支持；mboot 不开启
  SB、不提供 SB 支持，部署需处于 SB 关闭状态。
- **不做设备类型伪装**：不尝试把 loop/dm 块设备变成 `/dev/sr*`（内核无此通道，
  sr 只能由 SCSI 子系统枚举）。
- **不重写、不转译 ISO 引导配置**：配置文件不动、解析不变（见 §4.2）。
- **不定义多 ISO 菜单**：mboot 每次启动只处理一个 ISO——`vd.cfg` 是固件在选中 ISO 后
  动态生成的瞬时配置（不持久化，helper 内存盘随本次启动销毁）；多 ISO 支持由固件菜单
  多条目各自选择 ISO 实现，与 `vd.cfg` 单实例不冲突。
- **不改动 BootUI / 固件协议**：通讯契约沿用现有 `vd.cfg` 字段（硬约束）。
- **首版仅 X64**：只构建 `x86_64-efi` 的 `MBT.HPR`；IA32 / AARCH64 后续按需扩展。

### 1.3 设计原则

- **配置不动、解析不变、执行追加**：ISO 配置由 GRUB 原生解析器原样执行；差异仅在
  `linux` / `initrd` 命令执行层追加。
- **注入物随 helper 交付**：定制 initrd 与 Windows 侧工具（wimboot、mountiso 等）全部
  预置在 helper 镜像内，引导时动态加载，不做 per-ISO 打包。
- **差异单点收敛**：per-ISO 差异只存在于命令追加层与注入载荷，其余组件与 ISO 无关。
- **光驱等价为验收口径**：不是"能启动"，而是"ISO 提供的引导功能都能正常"。

## 2. 系统上下文

### 2.1 部署拓扑

```
┌───────────────┐  vd.config 条目         ┌───────────────────────────────────┐
│    云固件      │──────────────────────→│ helper 镜像 MBT.HPR（加载为内存盘） │
│    BootUI     │  写 /grub/vd.cfg        │  EFI/BOOT/BOOTX64.EFI = mboot.efi  │
└───────────────┘  链式启动              │  /grub/grub.cfg   /grub/vd.cfg    │
                                          │  /mboot/initrd.cpio   /mboot/tools/│
                                          └───────────────┬───────────────────┘
                                                          │ loopback + configfile
                                                          ▼
                                          ┌───────────────────────────────────┐
                                          │ ISO 内 grub 配置（原生解析执行）    │
                                          │  linux  → 参数追加                 │
                                          │  initrd → 追加 helper 注入载荷     │
                                          └───────────────┬───────────────────┘
                                                          ▼
                                          ┌───────────────────────────────────┐
                                          │ Linux 内核 + 合并 initrd           │
                                          │  载荷挂点：检测 → loop → 族参数兜底 │
                                          │  发行版原生 live 流程接管           │
                                          └───────────────────────────────────┘
```

### 2.2 helper 镜像（`MBT.HPR`）内容

| 路径 | 内容 | 说明 |
|------|------|------|
| `EFI/BOOT/BOOTX64.EFI` | `mboot.efi` | 定制 grub2 构建产物（内嵌自制模块） |
| `/grub/grub.cfg` | mboot 入口配置 | 定位 ISO、loopback、执行 ISO 配置、Windows 分支 |
| `/grub/vd.cfg` | 固件动态生成 | 通讯通道（`vdir`/`vdisk`/`vpartuuid`/`vostype`）；不持久化，随内存盘本次启动后销毁 |
| `/grub/grubenv` | grubenv | 现有 Windows 路径使用 |
| `/mboot/initrd.cpio` | 注入载荷 | 三体系挂点脚本 + 公共脚本（§5） |
| `/mboot/tools/` | wimboot、mountiso、`Winpeshl.ini` 等 | Windows 路径组件 |

> 镜像为 GPT 磁盘镜像（与现有 `WIN.HPR` / `MultiOS.HPR` 同形态），命名 `MBT.HPR`；
> `\EFI\MW\Helper\` 支持多个 HPR 并存，由 menu.config 的 `helper` 条目选择启用（缺省按
> 代码内嵌默认，LiveCD 为 `MultiOS.HPR`），**无需替换现有 HPR**。

### 2.3 组件职责

| 组件 | 职责 |
|------|------|
| 云固件（BootUI） | 按条目加载 helper 到内存盘；写 `vd.cfg`；链式启动。**零改动** |
| `mboot.efi`（定制 grub2） | 定位 ISO；原生执行 ISO 配置；命令层追加；菜单透出 |
| grub 自制模块 | cpio 检测、squashfs(zstd) 自提（§4.3） |
| 注入载荷（initrd.cpio） | 运行时检测 loop/dm、设备化、（v1.x）设备别名、兜底参数启用 |
| ISO 原生 initrd | 发行版本体流程（挂载 live 根、启动桌面/安装器），不被替换 |

## 3. 引导流程

### 3.1 Linux ISO

1. 固件按菜单条目（menu.config 的 `helper` 字段指向 `MBT.HPR`；缺省按代码内嵌默认）
   加载对应 HPR 为内存盘，写入 `/grub/vd.cfg`（`vdir` / `vdisk` / `vpartuuid` /
   `vostype=linux`），链式启动 `mboot.efi`。
2. `mboot.efi` 执行 `/grub/grub.cfg`：`source /grub/vd.cfg` → 组装
   `vfile="${vdir}/${vdisk}"` → `search -f` 找候选分区 → `probe --part-uuid`
   与 `vpartuuid` 比对定位承载 ISO 的分区。
3. `loopback loop "${vfile}"`；设置 `root=(loop)`、`prefix=<ISO 引导前缀>`，导出
   `iso_path` 等外部引导器契约变量。
4. 执行 ISO 的引导配置（原生解析，不做转译）：**默认执行 ISO 原生 grub 配置**
   （`/boot/grub/grub.cfg`、`/boot/grub2/grub.cfg`、`/grub/grub.cfg` 等，路径清单按
   §8 实测确认）；仅当某族实测确认其原生配置在 loopback 环境存在不可用入口时，按族
   例外改用 ISO 的 `loopback.cfg`（例外清单登记于 §8）。
5. ISO 原生菜单与超时逻辑原样呈现（不干预、不强制默认项）。
6. 用户选择菜单项后：
   - `linux` / `linuxefi`：保留原参数，末尾**追加** mboot 通用参数块（§4.2）与按需的
     族兜底参数（§5.4）；同名参数去重、幂等，不覆盖原值；
   - `initrd` / `initrdefi`：保留原 initrd 文件序列，末尾**追加** helper 注入载荷
     （cpio 串联；后入的同名文件覆盖先入者）。
7. 内核与合并后的 initrd 启动。
8. 注入载荷挂点脚本运行：分层检测 loop/dm → 将 ISO 设备化（只读 losetup）→ （v1.x）
   建立设备别名 → 按需启用族兜底参数 → 退出，交还发行版原生流程。
9. 发行版 live 流程挂载 live 根，进入 LiveCD 体验。

### 3.2 Windows ISO

1~3 同 §3.1（`vostype=windows`）。
4. 执行 Windows 流程（等价现有 `Support/LiveCD/windows-iso.cfg`）：
   - `linux /mboot/tools/wimboot.x86_64`；
   - `initrd newc:boot.wim:(loop)/sources/boot.wim
     newc:mountIso.exe:/mboot/tools/mountiso/mountiso64.exe
     newc:grubenv:/grub/grubenv
     newc:Winpeshl.ini:/mboot/tools/windows/Winpeshl.ini`；
   - `boot`。
5. WinPE 启动，`mountiso` 将 ISO 呈现给安装器，进入 Windows 安装流程。

### 3.3 失败路径

| 失败点 | 处理 |
|--------|------|
| ISO 定位失败（search/probe 无匹配） | 串口 `mboot:` 事件 + 屏幕提示，停住等待按键重启 |
| loop 设备化失败（第 4 档：模块都不可达） | 同上，明确报告"无法归一化启动" |
| 文件系统模块缺失（ISO 内核无 `exfat`/`ntfs3` 等） | 同上，明确报告缺模块与分区 FS 类型 |
| 族流程未消费介质（参数/别名不生效） | 同上，携带族名与已尝试机制 |
| Windows 路径组件缺失 | 同上，明确缺件名 |

原则：**不静默降级**；失败一律**停住显示错误信息、用户按键后重启**（不自动重启、不
循环）；日志在串口统一 `mboot:` 前缀，供 QEMU 端到端判定。

## 4. 定制 grub2

### 4.1 维护策略

- grub2 源码以 **vendored fork** 形式放入 mboot 仓库（`src/grub/`），记录基线版本与
  commit；不跟随上游同步。**基线版本：grub 2.12**（保留 squashfs zstd 支持能力，供
  档 3 自提增强使用）。
- 自定义实现尽量收敛为补丁清单（`src/patches/`）与独立模块（`src/modules/`），减少
  与上游代码的交织面。
- 安全修复按人工评估回掏（CVE 清单化，见 §9 开放项）。

### 4.2 命令层改造

| 命令 | 处理 |
|------|------|
| `linux` / `linuxefi` | 参数**追加**：通用块（`mboot.iso=`、`mboot.iso_label=`、`mboot.iso_uuid=`、`mboot.part_uuid=`、可选 `mboot.debug=1`）+ 按需族兜底参数；去重幂等，不覆盖原值 |
| `initrd` / `initrdefi` | 在原 initrd 文件序列末尾**追加** `/mboot/initrd.cpio`；保持"ISO 原 initrd 在先、载荷在后" |
| `linux16` / `initrd16` | EFI 环境不可用：菜单照常显示；选择时明确报错（不改菜单结构，对应 Q9 透出原则） |
| `chainloader` | 保持原生语义；依赖 CD/BIOS 的入口可用性按清单验证（§9） |
| `configfile` / `source` | 不改 |
| 其他命令 | 不改 |

改造只依赖命令执行上下文（已设变量、命令参数），**不做配置文件解析**；追加逻辑对
非 Linux 装载方式无影响（无侵入原则，对应光驱等价验收）。

### 4.3 自制模块

| 模块 | 职责 | 备注 |
|------|------|------|
| `mboot_cpio` | 解析 initrd cpio 目录树，判定 `loop.ko` / `dm-*.ko` 及内核版本所在 | 档位 2 判定的依据 |
| `mboot_squashfs_zstd` | squashfs 只读支持（含 zstd 解压） | 档位 3 自提 .ko；受压缩格式支持范围限制 |

复用上游能力：`iso9660`、`loopback`、`newc:`、`probe`、`fat/exfat/ntfs/udf` 文件系统驱动。

### 4.4 菜单与超时

- 原样透出 ISO 配置的 `menuentry`、`timeout`、`default`、主题行为，不做覆盖。
- 输出渠道沿用 GRUB 原生（gfxterm/console），不引入二次菜单层。

## 5. 注入载荷（定制 initrd）

### 5.1 组成与叠加

- 单一 cpio（newc）文件 `/mboot/initrd.cpio`，由 `hpr/mboot-initrd/` 源目录经
  `tools/` 打包，随 `MBT.HPR` 发布。
- 由改造后的 `initrd` 命令追加到 ISO 原 initrd 之后（cpio 串联，后入同名文件覆盖）。
- 组成：三体系挂点脚本（§5.2）+ 公共脚本（检测、设备化、设备别名）+ 版本标记文件。
- 不携带预编译内核模块（跨内核 ABI 不可复用）。

### 5.2 三体系挂点

| init 体系 | 挂点（initrd 内） | 说明 |
|-----------|------------------|------|
| initramfs-tools（Ubuntu/Debian、casper） | `/scripts/init-premount/99-mboot` | 预挂载阶段执行 |
| dracut（Fedora 等） | `/usr/lib/dracut/hooks/pre-mount/99-mboot.sh` | pre-mount 阶段执行 |
| mkinitcpio（Arch、archiso） | `/hooks/mboot` | 提供 `run_earlyhook` / `run_hook` 等阶段函数 |

> 挂点路径与执行阶段以各发行版实际 initrd 为准（§9 待验证项），上表为设计目标。

### 5.3 运行时逻辑（伪代码）

```
read /proc/cmdline → mboot.*
检测并准备 loop（内核内置 → initrd 模块树；档 3 自提为 v1.x 增强；不可用 → 档 4 报错停住）
定位分区与 ISO 文件（有界扫描；优先 mboot.part_uuid / mboot.iso 路径）
按分区 FS 类型加载 vfat/exfat/ntfs3 等模块（同分层来源；不可用 → 档 4 报错停住）
losetup --read-only ISO → /dev/loopN
建立设备别名（v1.x）：/dev/disk/by-label/<mboot.iso_label> → loopN
              /dev/disk/by-uuid/<mboot.iso_uuid>   → loopN
按需启用族兜底参数（预置文件形式，§5.4）
记录摘要日志（mboot:）→ 退出，交还族流程
```

### 5.4 媒介定位：首版走族参数（B），设备别名（A）为增强

- **机制 B（首版唯一实现）**：按族追加其原生参数（casper `iso-scan/filename=`；
  dracut/archiso 形态按 §8 实测确定）；参数追加保持幂等，不覆盖 ISO 配置原有值。
- **机制 A（v1.x 增强，待实测后启用）**：设备别名——用 ISO 自带标签/UUID 在
  `/dev/disk/by-label`、`/dev/disk/by-uuid` 建立指向 loop 设备的别名，使 ISO 原生配置
  中的 `CDLABEL=` / `UUID=` 地址**原样命中**，目标零参数追加。
- 已知事实：casper 的默认分区扫描会过滤 loop/ram/fd 设备（`casper-helpers` 的
  `scan_partitions` 枚举 `/sys/block`），机制 A 对 casper 默认路径可能无效——其主路径
  为 B；A 的适用范围实测后界定。

### 5.5 ISO 可达性约束与文件系统模块

- 注入载荷负责挂载 ISO 所在分区：按分区文件系统类型尝试加载对应内核模块
  （`vfat` / `exfat` / `ntfs3` 等），模块来源与 loop/dm 同一分层规则（内核内置 →
  initrd 模块树；档 3 自提为 v1.x 增强）。
- **若 ISO 内核侧缺少对应文件系统模块，直接报错**（等价档 4：无法归一化启动），
  不静默降级、不使用外部模块库。
- 放置优先级：**ESP/FAT32 最稳**（`vfat` 通常内置或必在 initrd）；exFAT/NTFS 依赖
  ISO 内核携带相应模块；其他文件系统按 §8 矩阵实测。
- 分区定位用文件系统 UUID（`probe --fs-uuid`）与文件路径，与 `search -f` 语义对齐；
  不依赖卷 GUID / GPT GUID 的编码形式。
- 所有挂载只读，不回写用户分区。

### 5.6 稳健性与诊断

- 扫描有界：候选设备上限 + 超时；失败立即报告，不无限等待。
- 日志统一 `mboot:` 前缀；`mboot.debug=1` 提升详细度。
- 载荷不修改 ISO、不修改 ISO 原 initrd 内容（仅追加叠加）。

## 6. 与云固件的集成

- **通讯契约**：沿用现有 `vd.cfg`（`vdir`、`vdisk`、`vpartuuid`、`vostype`），由固件
  在选中 ISO 后动态写入 helper 内存盘的 `/grub/vd.cfg`；字段与语义不变。`vd.cfg`
  不持久化——helper 内存盘随本次启动销毁，下次启动重新生成；多 ISO 由固件菜单多条目
  各自选择实现，与 `vd.cfg` 单实例不冲突。
- **BootUI 零改动（硬约束）**：不改固件代码、不改协议、不改菜单流程；改动全部收敛在
  `MBT.HPR` 内部。
- **发布**：`MBT.HPR` 投放于 `\EFI\MW\Helper\`，与现有 `WIN.HPR` / `MultiOS.HPR`
  并存；由 menu.config `helper` 条目选择启用（或代码内嵌默认），无需替换现有 HPR。
  **纳入现有发布签名流程**（签名清单追加 `MBT.HPR`）；SB 不支持见 §1.2，签名仅为与
  发布链保持一致。

## 7. 仓库结构与构建

```
docs/ARCHITECTURE.md     本文
src/grub/                grub2 vendored fork（记录基线版本/commit）
src/patches/             命令层改造补丁（linux/initrd 追加、命令别名）
src/modules/             mboot_cpio、mboot_squashfs_zstd
hpr/grub/                /grub 内容：grub.cfg 入口、grubenv 等
hpr/mboot-initrd/        注入载荷源目录（三体系挂点 + 公共脚本）
hpr/tools/               wimboot、mountiso、Winpeshl.ini 等模板
tools/                   构建脚本：grub 构建、mkimage、cpio 打包、HPR 组装
test/                    QEMU 端到端（每族一例 + Windows）
```

- 构建链：grub autotools → `grub-mkimage`（模块集 + 嵌入式入口配置）→ 载荷 cpio 打包
  → `MBT.HPR` 组装。
- 目标架构：首版仅 `x86_64-efi`；IA32 / AARCH64 后续按需（R1 决议）。
- 版本记录：mboot 版本自管；grub2 基线版本与 commit 记录在 `src/grub/BASE`。
- 许可证：仓库 GPLv3；第三方件（wimboot、mountiso 等）来源与许可需注明（§9）。

## 8. 验收

### 8.1 矩阵（首版）

| 族 / init 体系 | 代表 ISO | 判定要点 |
|----------------|----------|----------|
| casper（initramfs-tools） | Ubuntu LTS、elementaryOS | 原生菜单透出；Try/Install、Safe graphics 等入口可启动 |
| dracut | Fedora Workstation Live | 同上；`root=live:` 类入口正常 |
| mkinitcpio/archiso | Arch 官方镜像 | 同上；`archisodevice=` 类入口正常 |
| wimboot | Windows 10/11 安装 ISO | 进入安装器，ISO 可见 |

> 各族 ISO **固定具体版本**登记于 `test/ISO-MATRIX.md`（Ubuntu LTS 点版本、Fedora
> 当季 stable、Arch 当月快照、Windows 10 22H2 / Windows 11 当前稳定版），保证回归可重复。

### 8.2 光驱等价判据（对应 Q9）

- ISO 原生菜单、菜单项文案与超时行为与"该 ISO 在 CDROM 中启动"一致；
- 各 Linux 菜单入口可启动（不是仅默认项）；
- ISO 原生启动参数不被改写（仅追加）；
- 注入档位覆盖：档 1~2 全测；档 4 验证错误呈现；档 3 不在首版范围（v1.x 增强）；
- 放置矩阵：ESP/FAT32 必测；exFAT/NTFS 分别覆盖「ISO 携带对应 FS 模块可启动」与
  「缺模块清晰报错」两种情况；
- 判定依据：QEMU 端到端日志（`mboot:` 事件）+ 屏幕/串口输出。

### 8.3 失败呈现判据

- 任何失败都有明确事件与提示，不静默、不无限等待；
- 不破坏用户数据（只读挂载）。

## 9. 开放项与风险

| # | 事项 | 状态 |
|---|------|------|
| 1 | 档 3 自提（v1.x 增强）：squashfs 压缩格式支持范围；首版只检测 + 报错 | 延后（首版不做） |
| 2 | 三体系挂点路径与执行阶段（§5.2 表） | 待实测确认 |
| 3 | 机制 B 的族参数形态（dracut/archiso 待实测）；机制 A 设备别名（v1.x）适用性；casper loop 排除行为 | B 首版实现；A 待实测 |
| 4 | 非 Linux 菜单入口（`linux16`/`chainloader` 类）等价边界 | 待按 ISO 清单界定 |
| 5 | ISO 所在文件系统可达性矩阵（FAT32/exFAT/NTFS/ext4 × 各族 initrd × ISO 内核是否携带对应 FS 模块；缺模块按档 4 报错） | 待验证 |
| 6 | grub2 fork 的安全修复回掏：每次发版前对照 grub 安全公告评估一次，应急 CVE 单独处理；最小增量原则 | 已定节奏 |
| 7 | 第三方件（wimboot/mountiso）许可证与 GPLv3 相容性注明 | 待办 |
| 8 | 多 ISO：由固件菜单多条目各自选择（mboot 内不定义菜单） | 已定案（§1.2） |
| 9 | ISO 内引导配置路径清单（各发行版实际路径） | 随实测补充 |
| 10 | IA32 / AARCH64 的 `MBT.HPR` 扩展 | 首版不做（仅 X64） |
| 11 | `test/ISO-MATRIX.md` 创建与版本固定 | 待办 |

## 附录 A：方向性决议记录（Q1~Q9）

| 编号 | 决议 |
|------|------|
| Q1 | `mboot.efi` 由 grub2 源码定制构建（grub-mkimage + 自制模块内嵌），放 helper 镜像（`MBT.HPR`）内；grub2 源码 vendored fork 自维护，不跟随上游 |
| Q2 | 注入物（定制 initrd、Windows 侧 mountiso 等）预置在 helper 内，引导时动态加载，经 `initrd` 参数叠加到 ISO initrd 之后 |
| Q3 | 模块来源：运行时脚本分层检测，优先取 ISO 同源模块；档 3 用 `newc:` 生成补丁 cpio |
| Q4 | ISO 引导配置原生解析执行；差异仅在 `linux`/`initrd` 命令层追加（配置不动、解析不变） |
| Q5 | BootUI / 固件协议零改动（硬约束） |
| Q6 | 不支持、不开启 Secure Boot（链路其他阶段无法完整支持） |
| Q7 | 首版验收：casper、dracut、archiso 三族 + Windows 10/11；QEMU 端到端 |
| Q8 | 本文定位 `docs/ARCHITECTURE.md`；仓库结构见 §7 |
| Q9 | 光驱等价体验：透出 ISO 原生菜单，各菜单入口按原生行为执行 |
| — | helper 镜像命名：`MBT.HPR`；Helper 目录多 HPR 并存，menu.config `helper` 条目选择启用（或内嵌默认），不替换现有 HPR |

## 附录 B：复核决议记录（R1~R8）

| 编号 | 决议 |
|------|------|
| R1 | 首版仅 X64（`x86_64-efi`） |
| R2 | 默认执行 ISO 原生 `grub.cfg`；loopback 环境不可用入口按族例外切 `loopback.cfg`（例外清单进 §8） |
| R3 | 失败一律停住显示、按键重启，不自动重启/不循环 |
| R4 | EFI 不可用入口（`linux16` 类）照常显示、选择时明确报错 |
| R5 | 档 3 自提延后至 v1.x，首版只检测 + 报错；grub 基线 2.12 |
| R6 | 机制 A 设备别名延后至 v1.x，首版只实现机制 B（族原生参数） |
| R7 | `MBT.HPR` 纳入现有发布签名流程 |
| R8 | 验收 ISO 固定具体版本，登记 `test/ISO-MATRIX.md` |