# mboot

云固件（Multiware）扩展项目：基于定制 GRUB 实现的 LiveCD/ISO 启动 Helper 程序。
目标是让 ISO 文件不依赖自身引导脚本即可启动。

## 项目目标

- **Windows ISO 启动**：引导 Windows 安装 ISO，进入 Windows 安装流程。
- **Linux ISO 启动**：引导 Linux ISO 文件，直接进入发行版的 LiveCD 体验模式，不依赖
  ISO 内部自生的 initrd 脚本支持。
- **归一化启动**：不同发行版、不同 init 脚本体系（casper / dracut / mkinitcpio 等）的
  ISO 都走同一套机制启动，不借助 ISO 内部 findiso / fromiso 之类脚本定义。

## 核心想法

### 引导：定制 GRUB 穿透 ISO

- 用定制 GRUB 直接读取 ISO 内部的内核、initrd 与启动参数（穿透到 ISO 中的 GRUB 配置）；
  启动参数按当前 ISO 自带的引导配置**转译提取**，随发行版更新自动跟随，不做硬编码参数表。
- 不使用 ISO 自带的 GRUB 作为引导器。
- 归一化边界：initrd 运行期零 per-ISO 定制、只用各发行版**原生文档化**的启动参数（如
  casper `iso-scan/filename=`、dracut `root=live:`）；体系差异收敛到 helper 的 ISO
  引导配置解析器这一层，不依赖 findiso/fromiso 之类非原生补丁机制。

### initrd 阶段：脚本检测 + 按需注入块设备映射模块（loop / dm），把 ISO 挂成虚拟光驱

- 注入靠「运行时脚本判断」实现，不随附预编译模块库——live ISO 的 initrd 本来就为
  CD/live 启动而建，`loop.ko`、`dm-*` 通常已包含在 ISO（initrd 模块树）里，脚本按
  下列层级检测、只补缺：
  1. 内核已内置 loop → 无需任何注入；
  2. initrd 模块树已含 → 直接 insmod（live ISO 的常态路径）；
  3. initrd 缺、但模块在 ISO 内可达 → GRUB 期经 squashfs 驱动自提 .ko 打进 overlay
     （模块与运行内核同源同版本，ABI 天然匹配；受 grub squashfs 压缩格式支持限制）；
  4. 都不可达 → 该 ISO 判为无法归一化启动。
- 分工约束：loop 是内核唯一的「文件 → 块设备」原语，负责把 ISO 文件映射为 loop 块设备；
  dm（device-mapper）在块设备之上做叠加映射（快照/可写层，Fedora 系 `root=live:` 即
  loop + dm-snapshot）；dm 表只能引用块设备，无法从文件直接建块设备，不能完全替代 loop。
- ISO 内的 LiveCD 启动逻辑随发行版自身流程自然走到，无需 ISO 内部 findiso 等脚本定义。
- 由此把各种 init 脚本体系归一化：统一呈现「虚拟光驱设备 = 完整 ISO 内容」这一形态。

### Windows ISO：沿用 wimboot 方案

- Windows 安装不走 loop/dm 注入路径；沿用现有 `Support/LiveCD/windows-iso.cfg` 的
  方案（multios-usb 风格）：GRUB loopback 挂 ISO → `newc:` 提取 `sources/boot.wim` →
  wimboot 引导，安装阶段再以注入的 mountiso 工具把 ISO 呈现给安装器。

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
- 因此 BootUI 侧「选中镜像 → 写配置 → 链式启动 helper」的现有链路可沿用，改动集中在
  helper 内部：Linux 走 loop/dm 脚本检测注入，Windows 走 wimboot。
- Secure Boot 环境：helper（定制 GRUB）本体沿用现有发布签名链装载；ISO 内内核/模块的
  验签与 kernel lockdown 约束见开放项。

## 待定 / 开放项

- 模块来源已定方向「运行时脚本分层检测 + 优先取 ISO 同源模块」；剩余难点是第 3 档
  （GRUB 期自提 squashfs 内模块）的压缩格式兼容，以及第 4 档（都不可达）的失败呈现方式。
- 检测脚本的挂载点归一化：脚本需要进入各 init 体系的执行链（initramfs-tools `/scripts`、
  dracut hooks、mkinitcpio `/hooks` 挂点各不相同），这是「统一虚拟光驱呈现」之外
  仍然存在的体系差异，待验证。
- 各发行版 initrd 定位启动介质的方式不一，已判定**无法靠「把块设备映射成光驱设备」实现
  完全零差异**：用户空间无法把 loop/dm 块设备变成真正的光驱（`/dev/sr*` 由 SCSI 子系统按
  INQUIRY 类型枚举、`GENHD_FL_CD` 由驱动侧置位），udev 符号链接/`ID_CDROM` 化妆只对
  「字面扫 `/dev/sr*` 或按 LABEL」一类脚本有效，对按设备类型过滤或走「引导器传设备参数」
  的体系无效。残余差异的收敛方式：casper 系投递其原生 `iso-scan/filename=`（内建 loop
  消费），dracut 系投递 `root=live:`、archiso 投递 `archisodevice=`——即「统一设备化步骤
  + 少量按脚本体系的引导参数」；参数由 ISO 内引导配置转译提取（每族一个原生消费参数），
  投递点（cmdline 或注入脚本）待验证。
  可写层机制也不一（Fedora 系 dm-snapshot、Ubuntu/Debian 系 overlayfs），待验证。
- Secure Boot 硬约束（待设计）：SB 下 wimboot 链的装载需签名/shim；ISO 内 vmlinuz 未签名
  会被拒；kernel lockdown 生效时只允许 insmod 带签名模块——第 1~3 档取自发行版 ISO 原件
  （自带签名）可行，但封死「自编模块救急」式兜底，失败呈现需覆盖 SB 场景。
- 定制 GRUB 的实现深度：原则是不动 GRUB C 源码，用官方 grub2 + 模块集 + cfg 实现
  （loopback/newc/wimboot 等需求均在脚本与模块化能力内）；第三方件（wimboot、mountiso
  等）的许可证与 GPLv3 的相容关系需在仓库注明。