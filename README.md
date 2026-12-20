# mboot

云固件（Multiware）扩展项目：基于定制 GRUB 实现的 LiveCD/ISO 启动 Helper 程序。
目标是让 ISO 文件不依赖自身引导脚本即可启动。

## 项目目标

- **Windows ISO 启动**：引导 Windows 安装 ISO，进入 Windows 安装流程。
- **Linux ISO 启动**：引导 Linux ISO 文件，直接进入发行版的 LiveCD 体验模式，不依赖
  ISO 内部自生的 initrd 脚本支持。
- **光驱等价体验**：透出 ISO 原生菜单，本质是模拟该 ISO 在 CDROM 光驱中正常启动——
  ISO 提供的引导功能（各菜单入口）都能正常使用，用户使用上无感差异。
- **归一化启动**：不同发行版、不同 init 脚本体系（casper / dracut / mkinitcpio 等）的
  ISO 都走同一套机制启动，不借助 ISO 内部 findiso / fromiso 之类脚本定义。

## 核心想法

### 形态：mboot.efi（基于 grub2 定制构建）

- mboot.efi 由 grub2 源码定制构建（grub-mkimage + 自制模块集），不是独立 UEFI 应用；
  放 helper 镜像内作为 EFI 引导文件，镜像命名 **`MBT.HPR`**。`\EFI\MW\Helper\` 支持
  多个 HPR 并存（现有 `WIN.HPR`、`MultiOS.HPR`），由 menu.config 的 `helper` 条目
  选择启用（或按代码内嵌默认），**无需替换任何现有 HPR**。
- 定制 grub2 代码分离在 mboot 项目内自行维护（vendored fork），不跟随上游；自制 grub 模块
  承载 ISO/initrd/squashfs 解析与 overlay 构造等能力（细化见下文各节与架构文档）。

### 引导：定制 GRUB 穿透 ISO（原生执行配置，命令层追加）

- 不重写、不转译 ISO 的引导配置：定制 GRUB 以**原生解析器**加载并执行 ISO 内的 grub
  配置（配置文件不动、解析不变），内核/initrd 由配置自身的 `linux` / `initrd` 命令装载。
- 与原版 GRUB 的差异在执行层：改造 `linux` 命令实现启动参数**追加**、改造 `initrd`
  命令实现定制 initrd **追加**（helper 内预置）——即「配置文件不动、解析不变、执行追加」。
- 菜单与超时逻辑随 ISO 配置原样透出（不做二次干预）：各菜单入口按 ISO 原生行为执行，
  目标是与「该 ISO 放进 CDROM 光驱正常启动」体验等价。
- 不使用 ISO 自带的 GRUB 二进制作为引导器（用其配置，不用其执行程序）。
- 归一化边界：initrd 运行期零 per-ISO 定制；仅追加各发行版**原生文档化**的介质定位参数
  （如 casper `live-media=/dev/loop7`、dracut `root=live:`），不依赖 findiso/fromiso 之类
  非原生补丁机制；体系差异收敛在 helper 的 `linux` / `initrd` 命令追加层。casper 族
  会丢弃 ISO 原生的 `iso-scan/filename=`/`live-media=`，统一改为 `live-media=/dev/loop7`
  （直接挂载 helper 建立的只读 `/dev/loop7`，避免 rw 挂载源分区和可写 loop）。

### initrd 阶段：脚本检测 + 按需注入块设备映射模块（loop / dm），把 ISO 挂成虚拟光驱

- 定制 initrd（`/mboot/init` 包装器 + 检测脚本）预置在 helper 镜像（HPR）内，引导时由
  GRUB 动态加载，经 `initrd` 参数**前置**在 ISO 自身 initrd 之前（cpio 串联；未压缩
  cpio 在前、压缩流在后，三族实测通过）。
- 注入靠「运行时脚本判断」实现，不随附预编译模块库——live ISO 的 initrd 本来就为
  CD/live 启动而建，`loop.ko`、`dm-*` 以及目标分区的文件系统模块（`vfat` / `exfat` /
  `ntfs3` 等）通常已在 ISO 内（initrd 模块树或同源模块树），脚本按下列层级检测、只补缺：
  1. 内核已内置 loop → 无需任何注入；
  2. initrd 模块树已含 → 直接 insmod（live ISO 的常态路径）；
  3. initrd 缺、但模块在 ISO 内可达 → （v1.x 增强）GRUB 期经 squashfs 驱动自提 .ko，
     用 `newc:` 在内存中生成补丁 cpio 作为附加 initrd（不修改 helper 内静态 initrd；
     模块与运行内核同源同版本，ABI 天然匹配；受 grub squashfs 压缩格式支持限制）；
     **首版先实现检测与明确报错**；
  4. 都不可达（含 ISO 内核未携带所需文件系统模块）→ 该 ISO 判为无法归一化启动。
- 分工约束：loop 是内核唯一的「文件 → 块设备」原语，负责把 ISO 文件映射为 loop 块设备；
  dm（device-mapper）在块设备之上做叠加映射（快照/可写层，Fedora 系 `root=live:` 即
  loop + dm-snapshot）；dm 表只能引用块设备，无法从文件直接建块设备，不能完全替代 loop。
- ISO 内的 LiveCD 启动逻辑随发行版自身流程自然走到，无需 ISO 内部 findiso 等脚本定义。
- 由此把各种 init 脚本体系归一化：统一呈现「虚拟光驱设备 = 完整 ISO 内容」这一形态。

### Windows ISO：沿用 wimboot 方案

- Windows 安装不走 loop/dm 注入路径；沿用现有 `Support/LiveCD/windows-iso.cfg` 的
  方案（multios-usb 风格）：GRUB loopback 挂 ISO → `newc:` 提取 `sources/boot.wim` →
  wimboot 引导，安装阶段再以注入的 mountiso 工具把 ISO 呈现给安装器。
- Windows 侧组件与 Linux 侧同源处理：wimboot 本体、mountiso、`Winpeshl.ini`、`grubenv`
  等均预置在 helper 镜像（HPR）内，引导时动态加载，经 `initrd` 参数的 `newc:` 条目
  一并传入 wimboot。

## 参考项目

- **multios-usb**：GRUB 多系统 USB 启动方案，loopback 直接引导各发行版 ISO 内核/initrd。
- **Ventoy**：U 盘多 ISO 启动工具，兼容引导模式解析 ISO 内部引导配置并透传。

## 与云固件现有实现的关系

MultiwarePkg 目前已有部分 ISO 启动能力，mboot 是在其之上做「归一化、不依赖 ISO
内部脚本」的扩展：

- `Utilities/isoboot/`：现有 UEFI 应用，查找 ISO 文件并把引导文件装载到虚拟盘启动。
- `Support/LiveCD/`：现有 LiveCD 启动配置（随固件部署到 ESP 的 GRUB 配置集）：
  - `grub.cfg`：定位 vdisk 中的 ISO 文件；Linux ISO 优先加载 ISO 内
    `/boot/grub/loopback.cfg`（即 ISO 自带 GRUB 路径），否则回退到目录下的 `livecd.cfg`；
    Windows ISO 走 `windows-iso.cfg`。
  - `windows-iso.cfg`：loopback + wimboot 引导 `sources/boot.wim`（multios-usb 风格）。
  - `livecd.cfg`：按发行版定制的启动项（如 elementary OS：`boot=casper … iso-scan/filename=…`），
    依赖 casper 的 iso-scan 脚本（即依赖 ISO 内部脚本）。

对 mboot 而言，现有 `livecd.cfg` 路径是「每个发行版一份定制 + 依赖 ISO 内脚本」；
mboot 要的是用块设备映射注入（loop / dm 组合）做归一化，摆脱逐个发行版适配。

## 与云固件的集成

- 通讯方式沿用当前 helper：云固件把 ISO 文件所在分区、文件名、路径信息写入**内存盘里的
  GRUB 配置文件**（当前 helper 即 `/grub/vd.cfg`，字段 `vdir` / `vdisk` / `vpartuuid` /
  `vostype`）作为通讯通道；GRUB 启动时 `source` 该文件，再经 `search -f` 与
  `probe --part-uuid` 定位承载 ISO 的分区（现实现见 `Support/LiveCD/grub.cfg`）。
  该文件在选中 ISO 后动态生成、不持久化——内存盘随本次启动销毁，下次启动重新生成；
  多 ISO 由固件菜单多条目各自选择实现，与 `vd.cfg` 单实例不冲突。
- BootUI 侧「选中镜像 → 写配置 → 链式启动 helper」的现有链路**不改动（硬约束）**，
  改动集中在 helper 内部：Linux 走 loop/dm 脚本检测注入，Windows 走 wimboot。
- Secure Boot：**不支持、不开启 SB**（已定案）——云固件虽支持 SB，但链路其他阶段无法
  完整支持，mboot 不提供 SB 支持，部署需处于 SB 关闭状态。

## 待定 / 开放项

- 模块来源已定方向「运行时脚本分层检测 + 优先取 ISO 同源模块」；剩余难点是第 3 档
  （GRUB 期自提 squashfs 内模块）的压缩格式兼容，以及第 4 档（都不可达）的失败呈现方式。
- 注入入口已由三体系钩子改为 `rdinit=/mboot/init` 包装器（S3 实测：Ubuntu 只跑
  `ORDER`、Arch 只跑 `$HOOKS`、dracut pre-mount 晚于 initqueue）；剩余风险是 ISO 配置
  自带 `rdinit=` 时的覆盖行为与慢设备（USB）等待窗口，待验证。
- 各发行版 initrd 定位启动介质的方式不一，已判定**无法靠「把块设备映射成光驱设备」实现
  完全零差异**：用户空间无法把 loop/dm 块设备变成真正的光驱（`/dev/sr*` 由 SCSI 子系统按
  INQUIRY 类型枚举、`GENHD_FL_CD` 由驱动侧置位），udev 符号链接/`ID_CDROM` 化妆只对
  「字面扫 `/dev/sr*` 或按 LABEL」一类脚本有效，对按设备类型过滤或走「引导器传设备参数」
  的体系无效。残余差异的收敛方式：casper 系投递 `live-media=/dev/loop7`（直接挂载
  helper 建立的只读 `/dev/loop7`；不使用会令 casper 以 rw 挂载源分区并建立可写 loop 的
  `iso-scan/filename=`），dracut 系投递 `root=live:`、archiso 投递 `archisodevice=`——
  即「统一设备化步骤 + 少量按脚本体系的引导参数」；主体参数由 ISO 配置原生执行提供，
  helper 仅在 `linux` 命令追加每族一个原生介质定位参数。
  可写层机制也不一（Fedora 系 dm-snapshot、Ubuntu/Debian 系 overlayfs），待验证。
- ISO 原生菜单中非 Linux 入口（`chainloader` 类、依赖 BIOS/CD 语义的项）在 helper 环境下
  的等价性需按实际 ISO 清单验证后界定（部分入口无对应语义时如何呈现，待定）。
- grub2 定制树自行维护（不跟随上游）的配套事项：安全修复回掏节奏与最小增量原则待定；
  第三方件（wimboot、mountiso 等）的许可证与 GPLv3 相容关系需在仓库注明。