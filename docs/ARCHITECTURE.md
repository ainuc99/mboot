# mboot 架构设计

- 版本：v0.4（2026-12-19）
- 状态：初稿（基于 README 定案、Q1~Q9 方向性决议、R1~R8 复核决议、A1~C7 设计复核修订
  与 S1~S4 实测结论；注入入口已确定为 `rdinit=/mboot/init` 包装器）
- 范围：本文描述 mboot 的系统结构、引导流程、定制 grub2 改造面、注入载荷、集成契约与验收口径

## 1. 范围与目标

### 1.1 目标

1. **Windows ISO 启动**：从云固件菜单启动 Windows 安装 ISO，进入安装流程（wimboot 路径）。
2. **Linux ISO 启动**：启动 Linux Live ISO，进入发行版 LiveCD 体验（loop/dm 注入路径）。
3. **归一化启动**：initrd 运行期零 per-ISO 定制；体系差异收敛在 helper 的命令改造层
   （`linux` 参数追加 / `initrd` 载荷前置）与唯一的 `rdinit` 包装器入口，
   不依赖 findiso / fromiso 之类非原生补丁机制。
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
- **首版运行仅 X64**：运行验证以 `x86_64-efi` 为准；IA32/AARCH64 的编译产物已随
  `MBT.HPR`（`BOOTIA32.EFI`/`BOOTAA64.EFI` + 各自 `udf.mod`），暂未做运行验证。
- **只支持内核可见的真实存储**：ISO 所在分区必须由目标内核自带驱动识别（AHCI/NVMe/
  USB/SATA 等）；位于固件虚拟盘（VHDX 容器）内的 ISO 首版不支持（目标内核无驱动）。

### 1.3 设计原则

- **配置不动、解析不变、执行追加**：ISO 配置由 GRUB 原生解析器原样执行；差异仅在
  `linux` / `initrd` 命令执行层（参数追加、载荷前置）。
- **注入物随 helper 交付**：定制 initrd 与 Windows 侧工具（wimboot、mountiso 等）全部
  预置在 helper 镜像内，引导时动态加载，不做 per-ISO 打包。
- **差异单点收敛**：per-ISO 差异只存在于命令改造层与注入载荷，其余组件与 ISO 无关。
- **单一注入入口**：载荷以 `rdinit=/mboot/init` 在发行版 init 之前执行，完成后
  `exec /init`；不向发行版 initramfs 的钩子目录/列表投文件（三族差异全部绕过）。
- **光驱等价为验收口径**：不是"能启动"，而是"ISO 提供的引导功能都能正常"。

## 2. 系统上下文

### 2.1 部署拓扑

```
┌───────────────┐  菜单条目               ┌───────────────────────────────────┐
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
                                          │  initrd → 前置 helper 注入载荷     │
                                          └───────────────┬───────────────────┘
                                                          ▼
                                          ┌───────────────────────────────────┐
                                          │ Linux 内核 + 合并 initrd           │
                                          │  rdinit 包装器：loop → exec /init  │
                                          │  发行版原生 live 流程接管           │
                                          └───────────────────────────────────┘
```

### 2.2 helper 镜像（`MBT.HPR`）内容

| 路径 | 内容 | 说明 |
|------|------|------|
| `EFI/BOOT/BOOTX64.EFI` | `mboot.efi` | 定制 grub2 构建产物（X64，运行验证基线） |
| `EFI/BOOT/BOOTIA32.EFI` | `mboot-ia32.efi` | IA32 构建产物（仅编译，未运行验证） |
| `EFI/BOOT/BOOTAA64.EFI` | `mboot-aa64.efi` | AARCH64 构建产物（仅编译，未运行验证） |
| `/grub/grub.cfg` | mboot 入口配置 | 定位 ISO、loopback、执行 ISO 配置、Windows 分支 |
| `/grub/vd.cfg` | 固件动态生成 | 通讯通道（`vdir`/`vdisk`/`vpartuuid`/`vostype`）；不持久化，随内存盘本次启动后销毁 |
| `/grub/grubenv` | grubenv | Windows 路径使用（`save_env iso_path`，mountiso 读取） |
| `/grub/{x86_64,i386,arm64}-efi/udf.mod` | 运行时模块 | Windows 安装介质主树在 UDF；仅在 Windows 分支 `insmod udf`，按 GRUB 平台目录分开放置 |
| `/grub/family.cfg` | 构建 | 族识别路径表与 loopback 例外表（§3.4/§3.5） |
| `/mboot/initrd.cpio` | 注入载荷 | `/mboot/init`（rdinit 包装器）+ 公共脚本（§5） |
| `/mboot/version` | 构建 | 载荷协议版本标记 |
| `/mboot/tools/` | wimboot、mountiso、`Winpeshl.ini` 等 | Windows 路径组件 |

> 镜像为 GPT 磁盘镜像（与现有 `WIN.HPR` 等同形态），命名 `MBT.HPR`；
> `\EFI\MW\Helper\` 支持多个 HPR 并存，由 menu.config 的 `helper` 条目选择启用（缺省按
> 代码内嵌默认，LiveCD 为 `MBT.HPR`，26065 起；旧版为 `MultiOS.HPR`），
> **无需替换现有 HPR**。

### 2.3 组件职责

| 组件 | 职责 |
|------|------|
| 云固件（BootUI） | 按条目加载 helper 到内存盘；写 `vd.cfg`；链式启动。**零改动** |
| `mboot.efi`（定制 grub2） | 定位 ISO；原生执行 ISO 配置；命令层追加；菜单透出 |
| grub 自制模块（v1.x） | cpio 检测、squashfs(zstd) 自提（§4.3） |
| 注入载荷（initrd.cpio） | `rdinit=/mboot/init`：设备准备（loop/FS/losetup）后 `exec /init`；（v1.x）设备别名 |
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
   （`/boot/grub/grub.cfg`、`/boot/grub2/grub.cfg`、`/grub/grub.cfg`；无上述配置时
   回退 `/boot/grub/loopback.cfg`——Arch 2026.11 实测仅提供 loopback.cfg，依赖
   `iso_path`）；仅当某族实测确认原生配置在 loopback 环境存在不可用入口时，按族
   例外改用 `loopback.cfg`（例外清单登记于 §8）。
5. ISO 原生菜单与超时逻辑原样呈现（不干预、不强制默认项）。
6. 用户选择菜单项后：
   - `linux` / `linuxefi`：保留原参数，**追加** `rdinit=/mboot/init`、mboot 通用参数块
     （§4.2）与按需的族兜底参数（§5.4）；若参数串含单独 `---` 或 `--`，插在其前（`--`
     是内核 init 参数分隔符，之后参数内核不解析）；casper 族的介质定位参数归一化为
     `live-media=/dev/loop7`；同名参数去重、幂等；
   - `initrd` / `initrdefi`：**前置** helper 注入载荷，原 initrd 文件序列保持在后
     （cpio 串联；"未压缩 cpio 在前、压缩 initrd 在后"是内核可靠支持的顺序，
     x86 微码 `ucode.cpio + initrd.img` 即此用法）。
7. 内核与合并后的 initrd 启动。
8. 内核以 `rdinit=/mboot/init` 运行载荷包装器：挂 devtmpfs/proc/sys → 有界等待设备 →
   分层检测 loop（modprobe 优先，未压缩 `.ko` 才 insmod）→ 按 `mboot.fs_uuid` 或文件
   扫描只读挂载源分区 → `losetup -r /dev/loop7` → 卸载源分区 → （v1.x）建立设备别名 →
   `exec /init` 交还发行版原生流程（族兜底参数已在步骤 6 由 `linux` 命令追加）。
9. 发行版 live 流程挂载 live 根，进入 LiveCD 体验。

### 3.2 Windows ISO

1~2 同 §3.1；**不执行第 3 步的 loopback/切根**：设置 `root=${vroot}`、`iso_path="${vfile}"`
后进入 Windows 分支（loopback 由 `windows-iso.cfg` 自己完成）。
3. Windows 安装介质的主文件树在 **UDF**（ISO9660 视图只有 `readme.txt` 等 stub）：
   `udf` 不内置于 `mboot.efi`，而是作为 `/grub/{x86_64,i386,arm64}-efi/udf.mod`
   随 HPR 发布（按 GRUB 平台目录分开放置）；
   进入 Windows 分支先 `insmod udf`（运行时注册，探测顺序在 iso9660 之前），再 `loopback`。
4. 执行 Windows 流程（等价现有 `Support/LiveCD/windows-iso.cfg`）：
   - `linux /mboot/tools/wimboot-v2.8.0-1/wimboot.x86_64`（调试时保留 wimboot 横幅）；
   - `initrd newc:boot.wim:(loop)/sources/boot.wim
     newc:mountIso.exe:/mboot/tools/mountiso/mountiso64.exe
     newc:grubenv:/grub/grubenv
     newc:Winpeshl.ini:/mboot/tools/windows/Winpeshl.ini`；
   - `boot`。
5. WinPE 启动，`mountiso` 将 ISO 呈现给安装器，进入 Windows 安装流程。

> **测试/部署注意**：带 `autounattend.xml` 的安装 ISO 会无条件 `CLEAN disk 0` 并预分区。
> 单盘布局（helper/ISO 与目标同在 disk 0）会把安装介质自己删掉；Windows 用例应使用
> **目标盘在前（disk 0）+ helper/ISO 盘在后（disk 1）** 的双盘布局，或使用无
> `autounattend.xml` 的 ISO。实测 Win11 可正常进入 Setup；LTSC 用例的分区页能看到 ISO
> 所在分区（`MBOOTDATA`）。Win11 的 TPM 检查属于环境门槛，与 mboot 无关（QEMU 无
> TPM 时停在兼容性检查；2026-12-21 物理机 TPM 2.0 环境完整安装通过）。

> **固件 LiveCD 契约（2026-12-21 更新，固件 26065）**：BootUI 对 `bootmode livecd` +
> `vdtype iso/raw` 固定 helper 文件名为 `\EFI\MW\Helper\MBT.HPR`（`MwBootLib.h` 的
> `EMBED_HELPER_LIVECD_FILE`），并把 `vd.cfg` 写入该 helper ESP 的 `/grub/vd.cfg`；
> 菜单 `helper` 字段决定**从哪个卷取**（写了则取 ISO 所在卷，不写取固件自身 ESP；
> 文件名始终固定为 `MBT.HPR`）。2026-12-19 旧固件曾固定 `MultiOS.HPR`，当前已解除；
> 第二块盘的 `vd.config` 不会进入 BootUI 菜单。

### 3.3 失败路径

| 失败点 | 处理 |
|--------|------|
| ISO 定位失败（search/probe 无匹配） | 串口 `mboot:` 事件 + 屏幕提示，停住等待按键重启 |
| loop 设备化失败（第 4 档：模块都不可达） | 同上，明确报告"无法归一化启动" |
| 文件系统模块缺失（ISO 内核无 `exfat`/`ntfs3` 等） | 同上，明确报告缺模块与分区 FS 类型 |
| Windows 路径组件缺失 | 同上，明确缺件名 |

> 族流程是否消费介质无法由 mboot 主动判定（没有可观测条件），不做自动检测；若出现
> 无进展，用日志定位到 `evt=rdinit_done` 之后（由用户观察，不自动降级/重试）。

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
| `linux` / `linuxefi` | 参数**追加**（`mode=linux` 时）：`rdinit=/mboot/init` + 通用块（`mboot.iso=`、`mboot.fs_uuid=`、`mboot.family=`、`mboot.ver=`、可选 `mboot.debug=1`）+ 按需族兜底参数；若参数串含 `---` 则插在其前；去重幂等、不覆盖原值 |
| `initrd` / `initrdefi` | **前置** `/mboot/initrd.cpio`（`mode=linux` 时）：载荷为未压缩 cpio，置于原 initrd 序列之前（"未压缩 cpio + 压缩 initrd"是内核可靠顺序） |
| `linux16` / `initrd16` | EFI 环境不可用：菜单照常显示；选择时明确报错（不改菜单结构，对应 Q9 透出原则） |
| `chainloader` | 保持原生语义；依赖 CD/BIOS 的入口可用性按清单验证（§9） |
| `configfile` / `source` | 不改 |
| 其他命令 | 不改 |

改造只依赖命令执行上下文（已设变量、命令参数），**不做配置文件解析**；`mode` 由入口
流程设置（`linux` / `windows`），**所有追加仅在 `mode=linux` 生效**（Windows 的 wimboot
链路不追加参数与载荷）。追加逻辑对非 Linux 装载方式无影响（无侵入原则，对应光驱等价验收）。

### 4.3 自制模块

| 模块 | 职责 | 备注 |
|------|------|------|
| `mboot_cpio`（v1.x） | 解析 initrd cpio 目录树，判定 `loop.ko` / `dm-*.ko` 及内核版本所在 | 档 3 自提前置；首版不构建 |
| `mboot_squashfs_zstd`（v1.x） | squashfs 只读支持（含 zstd 解压） | 档 3 自提 .ko；首版不构建 |

> 首版档 1~2 的检测在 initrd 运行期完成（§5.3），不依赖上述模块（R5）。

复用上游能力：`iso9660`、`loopback`、`newc:`、`probe`、`fat/exfat/ntfs/udf` 文件系统驱动。

### 4.4 菜单与超时

- 原样透出 ISO 配置的 `menuentry`、`timeout`、`default`、主题行为，不做覆盖。
- 输出渠道沿用 GRUB 原生（gfxterm/console），不引入二次菜单层。

## 5. 注入载荷（定制 initrd）

### 5.1 组成与叠加

- 单一 cpio（newc）文件 `/mboot/initrd.cpio`，由 `hpr/mboot-initrd/` 源目录经
  `tools/` 打包，随 `MBT.HPR` 发布。
- 由改造后的 `initrd` 命令**前置**到 ISO 原 initrd 之前（cpio 串联；载荷为未压缩
  newc、不与 ISO 文件重名，无需覆盖语义）。
- 组成：`/mboot/init`（rdinit 包装器，唯一入口）+ 公共脚本（检测、设备化、设备别名）+
  版本标记文件。
- 不携带预编译内核模块（跨内核 ABI 不可复用）。

### 5.2 唯一入口：`rdinit=/mboot/init`（S3 实测结论）

三族 initramfs 的钩子机制都**不具备可注入性**，因此不向发行版钩子目录/列表投文件：

| 体系 | 实测事实（2026-12-19，三族 ISO 解包核对） |
|------|--------------------------------------------|
| initramfs-tools（Ubuntu/casper） | `run_scripts` 只 `.` 执行 `ORDER` 列表；新增 `/scripts/init-premount/00-mboot` 不会被执行 |
| dracut（Fedora 111） | hookdir=`/var/lib/dracut/hooks`；`pre-mount` 服务在 `initqueue` **之后**，而 `dmsquash-live-root` 由 initqueue 触发——pre-mount 太晚 |
| mkinitcpio/archiso（Arch） | `/init` 只执行 `/config` 中 `$HOOKS` 列表（`udev memdisk archiso ...`）；投 `/hooks/00-mboot` 不会被执行 |

替代方案（三族实测通过）：`linux` 命令追加 `rdinit=/mboot/init`，载荷中的包装器在
发行版 init 之前运行，完成设备准备后 `exec /init`（原 init 正常继续：
casper/systemd/archiso 均验证）。

### 5.3 运行时逻辑（伪代码）

```
# /mboot/init（rdinit=/mboot/init，PID1）
mount devtmpfs/proc/sys；设置最小 PATH
读取 /proc/cmdline → mboot.*；无 mboot.iso → exec /init（非 mboot 场景）
有界等待目标块设备（≤10s，轮询 /sys/class/block）
检测并准备 loop（modprobe 优先；未压缩 .ko 才 insmod；不可用 → 档 4 报错停住）
定位分区与 ISO 文件（优先 mboot.fs_uuid；为空则按文件扫描；有界）
按分区 FS 类型加载 vfat/exfat/ntfs3 等模块（不可用 → 档 4 报错停住）
mount 源分区（只读；NTFS 无内核模块且 initrd 带 ntfs-3g 时回退只读 FUSE）
→ losetup -r /dev/loop7 <iso> → umount 源分区（FUSE 被 loop7 持有时保持挂载）
建立设备别名（v1.x）→ 记录摘要日志（mboot:）→ exec /init
```

### 5.4 媒介定位：首版走族参数（B），设备别名（A）为增强

- **机制 B（首版唯一实现，grub 期完成）**：由 `linux` 命令按族追加其原生参数
  （casper `live-media=/dev/loop7`；dracut `root=live:/dev/loop7`、archiso
  `archisodevice=/dev/loop7`，形态按 §8 实测确定）；参数追加保持幂等，不覆盖 ISO
  配置原有值（**casper 例外**：丢弃 ISO 原生 `iso-scan/filename=`/`live-media=`，
  统一投递 `live-media=/dev/loop7`——`iso-scan/filename=` 会让 casper 以 rw 挂载
  源分区并建立可写 loop，NTFS/FUSE 场景下关机时触发 loop flush EIO 与卡死）；载荷
  不参与参数追加。
- **机制 A（v1.x 增强，待实测后启用）**：设备别名——用 ISO 自带标签/UUID 在
  `/dev/disk/by-label`、`/dev/disk/by-uuid` 建立指向 loop 设备的别名，使 ISO 原生配置
  中的 `CDLABEL=` / `UUID=` 地址**原样命中**，目标零参数追加。
- 已知事实：casper 的默认分区扫描会过滤 loop/ram/fd 设备（`casper-helpers` 的
  `scan_partitions` 枚举 `/sys/block`），机制 A 对 casper 默认路径可能无效——其主路径
  为 B；A 的适用范围实测后界定。
- 云固件环境复核（2026-12-21，BootUI 26065 + KVM）：dracut（Fedora 45）消费
  `root=live:/dev/loop7`（`/run/initramfs/live` 挂 loop7 iso9660 ro，squashfs/base loop
  均 ro）；casper（Ubuntu 26.04.1）消费 `live-media=/dev/loop7`；archiso（Arch
  2026.11.01）因原生 `loopback.cfg` 传 `img_dev=`/`img_loop=`，其 `archiso_loop_mnt`
  优先接管（源分区只读挂载 + `losetup --read-only`，且 `copytoram=auto` 将 rootfs 映像
  复制到 tmpfs 后卸载），`archisodevice=/dev/loop7` 卸载参数不生效但无写风险。三族
  启动/重启均无 loop I/O 错误。

### 5.5 ISO 可达性约束与文件系统模块

- 注入载荷负责挂载 ISO 所在分区：按分区文件系统类型尝试加载对应内核模块
  （`vfat` / `exfat` / `ntfs3` 等），模块来源与 loop/dm 同一分层规则（内核内置 →
  initrd 模块树；档 3 自提为 v1.x 增强）。
- **若 ISO 内核侧缺少对应文件系统模块，直接报错**（等价档 4：无法归一化启动），
  不静默降级、不使用外部模块库。**例外**：`ntfs` 且 initrd 自带 `mount.ntfs`/
  `ntfs-3g` 时，回退**只读** FUSE 挂载（Mint 27 实测）；仍无可用驱动则报 E04。
- 放置优先级：**ESP/FAT32 最稳**（`vfat` 通常内置或必在 initrd）；exFAT/NTFS 依赖
  ISO 内核携带相应模块（或 initrd 自带 ntfs-3g FUSE 只读兜底）；其他文件系统按
  §8 矩阵实测。
- **只读与关机**：源分区始终只读；casper 使用只读 `/dev/loop7` +
  `live-media=/dev/loop7`，squashfs/ISO 两个 loop 均为只读（不置
  `BLK_FEAT_WRITE_CACHE`），关机 fsync 不发 flush，无 loop I/O 错误。
- 分区定位用文件系统 UUID（grub 期 `probe --fs-uuid "${vroot}"` → `mboot.fs_uuid`）与
  文件路径；**不要**把 `vd.cfg` 的 `vpartuuid` 传给 Linux 侧（那是 PARTUUID 命名空间，
  `blkid -U` 不认）。`fs_uuid` 为空时按文件存在性有界扫描。
- **底层存储必须被目标内核/initrd 识别**：ISO 所在分区须位于目标内核/initrd 有驱动
  的真实存储上；`rdinit` 包装器先于发行版 udev 运行，因此 mboot 预加载常见存储控制器
  驱动（AHCI/NVMe/VMD/USB UAS/RAID/MMC 等），未命中时有界启动 `systemd-udevd` 冷插拔
  按 modalias 加载后再退出，失败前输出 `evt=diag` 设备/UUID 诊断。固件虚拟盘（VHDX
  容器）内的 ISO 首版不支持。
- 所有挂载只读，不回写用户分区。

### 5.6 稳健性与诊断

- 扫描有界：候选设备上限 + 超时；失败立即报告，不无限等待。
- 日志统一 `mboot:` 前缀；`mboot.debug=1` 提升详细度。E12 前用 `evt=diag` 打印
  非 loop/ram/fd/sr/zram 块设备列表及各分区 `blkid` 的 `type`/`uuid`（无需串口即可在
  控制台看到），用于区分“驱动未加载（blocks 为空）”与“UUID/文件系统不匹配”。
- 载荷不修改 ISO、不修改 ISO 原 initrd 内容（仅前置叠加）。

## 6. 与云固件的集成

- **通讯契约**：沿用现有 `vd.cfg`（`vdir`、`vdisk`、`vpartuuid`、`vostype`），由固件
  在选中 ISO 后动态写入 helper 内存盘的 `/grub/vd.cfg`；字段与语义不变。`vd.cfg`
  不持久化——helper 内存盘随本次启动销毁，下次启动重新生成；多 ISO 由固件菜单多条目
  各自选择实现，与 `vd.cfg` 单实例不冲突。
- **BootUI 零改动（硬约束）**：不改固件代码、不改协议、不改菜单流程；改动全部收敛在
  `MBT.HPR` 内部。
- **发布**：`MBT.HPR` 投放于 `\EFI\MW\Helper\`，与现有 `WIN.HPR` 等 helper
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
hpr/mboot-initrd/        注入载荷源目录（rdinit 包装器 + 公共脚本）
hpr/tools/               wimboot、mountiso、Winpeshl.ini 等模板
tools/                   构建脚本：grub 构建、mkimage、cpio 打包、HPR 组装
test/                    QEMU 端到端（每族一例 + Windows）
```

- 构建链：grub autotools → `grub-mkimage`（模块集 + 嵌入式入口配置）→ 载荷 cpio 打包
  → `MBT.HPR` 组装。
- 目标架构：运行基线 `x86_64-efi`；IA32/AARCH64 编译产物随 HPR，暂未运行验证（R1）。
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
- ISO 原生启动参数不改写（仅追加；唯一例外：casper 介质定位参数归一化为
  `live-media=/dev/loop7`，丢弃原生 `iso-scan/filename=`/`live-media=`）；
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
| 2 | `rdinit=/mboot/init` 兼容性（ISO 配置自带 `rdinit=` 时的覆盖行为）与三族回归 | 三族包装器已通过；覆盖行为待实测 |
| 3 | 机制 B 的族参数形态（dracut/archiso 已实测 last-wins）；机制 A 设备别名（v1.x）适用性；casper loop 排除行为 | B 已实测：casper 改用 `live-media`（Mint 27 NTFS 重启，2026-12-20）；Arch/Fedora/Ubuntu 云固件环境启动+重启无 loop 错误（2026-12-21）；A 待实测 |
| 4 | 非 Linux 菜单入口（`linux16`/`chainloader` 类）等价边界 | 待按 ISO 清单界定 |
| 5 | ISO 所在文件系统可达性矩阵（FAT32/exFAT/NTFS/ext4 × 各族 initrd × ISO 内核是否携带对应 FS 模块；缺模块按档 4 报错） | 部分验证：FAT32/ext4 已测；NTFS（Mint 27 + ntfs-3g 只读兜底，2026-12-20）已测；exFAT 缺模块 E04 已测 |
| 6 | grub2 fork 的安全修复回掏：每次发版前对照 grub 安全公告评估一次，应急 CVE 单独处理；最小增量原则 | 已定节奏 |
| 7 | 第三方件（wimboot/mountiso）许可证与 GPLv3 相容性注明 | 已完成（wimboot GPLv2+ / mountiso GPLv3，源码随包） |
| 8 | 多 ISO：由固件菜单多条目各自选择（mboot 内不定义菜单） | 已定案（§1.2） |
| 9 | ISO 内引导配置路径清单（各发行版实际路径） | 随实测补充 |
| 10 | IA32 / AARCH64 的 `MBT.HPR` 扩展 | 编译产物已入 HPR（未运行验证） |
| 11 | `test/ISO-MATRIX.md` 创建与版本固定 | 已完成（2026-12-19） |

## 附录 A：方向性决议记录（Q1~Q9）

| 编号 | 决议 |
|------|------|
| Q1 | `mboot.efi` 由 grub2 源码定制构建（grub-mkimage + 自制模块内嵌），放 helper 镜像（`MBT.HPR`）内；grub2 源码 vendored fork 自维护，不跟随上游 |
| Q2 | 注入物（定制 initrd、Windows 侧 mountiso 等）预置在 helper 内，引导时动态加载；Linux 侧以未压缩 cpio **前置**于 ISO 原 initrd（压缩流在后），Windows 侧经 `newc:` 传入 wimboot |
| Q3 | 模块来源：运行时脚本分层检测，优先取 ISO 同源模块；档 3 用 `newc:` 生成补丁 cpio（v1.x） |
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
| R1 | 首版运行仅 X64（`x86_64-efi`）；IA32/AARCH64 编译产物随 HPR（未运行验证） |
| R2 | 默认执行 ISO 原生 `grub.cfg`；loopback 环境不可用入口按族例外切 `loopback.cfg`（例外清单进 §8） |
| R3 | 失败一律停住显示、按键重启，不自动重启/不循环 |
| R4 | EFI 不可用入口（`linux16` 类）照常显示、选择时明确报错 |
| R5 | 档 3 自提延后至 v1.x，首版只检测 + 报错；grub 基线 2.12 |
| R6 | 机制 A 设备别名延后至 v1.x，首版只实现机制 B（族原生参数） |
| R7 | `MBT.HPR` 纳入现有发布签名流程 |
| R8 | 验收 ISO 固定具体版本，登记 `test/ISO-MATRIX.md` |

## 附录 C：设计复核修订记录（A1~C7）

| 编号 | 修订 |
|------|------|
| A1 | initrd 叠加改为**前置**未压缩 cpio（压缩 initrd 在后），改写 §3.1/§4.2/§5.1 |
| A2 | Windows 分支不经过 loopback/切根；追加仅 `mode=linux`（§3.2/§4.2） |
| A3 | `mboot.part_uuid` → `mboot.fs_uuid`（`probe --fs-uuid`），空 UUID 按文件扫描（§4.2/§5.3/§5.5） |
| B1 | 增加"只支持内核可见真实存储"范围约束（§1.2/§5.5） |
| B2 | 参数插在 `---`（以及内核 init 参数分隔符 `--`）之前（§3.1/§4.2） |
| B3 | mkinitcpio 挂点改用 `run_hook`（§5.2）；**已被 S3 结论取代：改为 rdinit 包装器** |
| B4 | grub 模块清单修正（见 DESIGN §8）：删 `newc`，补 `loadenv`/`boot`/`halt` 等；`chainloader` 为内核内置（无 .mod） |
| B5 | dracut 钩子双目录投放（§5.2）；**已被 S3 结论取代：改为 rdinit 包装器** |
| B6 | 删除"族流程未消费介质"不可判定失败项（§3.3） |
| B7 | 首版不发 `mboot.label`（含空格风险），v1.x 运行期 blkid 取（§4.2/§5.3） |
| C1~C7 | modprobe 优先、ntfs 回退、vfile 规范化、label 可选、fail 防死循环、BIOS-only 限制、图注统一（DESIGN §5.3/§3.2/§3.5/§5.3/§3.6 与本文 §2.1） |
| D1 | casper 族改用 `live-media=/dev/loop7`（丢弃原生 `iso-scan/filename=`）；参数同时插在 `--` 之前；NTFS 源分区支持 initrd ntfs-3g 只读 FUSE 兜底（§5.3/§5.4/§5.5） |

## 附录 D：S1~S4 实测记录（2026-12-19）

| 项 | 结论 | 证据 |
|----|------|------|
| S1 载荷前置 | 通过 | Ubuntu（cpio×3 + zstd 段）、Fedora（微码 cpio + zstd）、Arch（early cpio + xz）前置后均进入发行版 init；尾部追加出现 `Initramfs unpacking failed` |
| S2 getarg | 通过 | dracut `getarg root` 返回最后一个 `live:/dev/loop7`；Arch `getarg` 实现为 `grep ... | tail -1` |
| S2 loop7 | 通过 | Ubuntu 运行时 `modprobe loop` 成功、`/dev/loop0..7` 存在；Fedora/Arch initrd 含 loop.ko.xz/.zst |
| S3 钩子 | **否决** | Ubuntu 只跑 `ORDER`；Arch 只跑 `/config` 的 `$HOOKS`；dracut `pre-mount` 晚于 `initqueue`（dmsquash 在此） |
| S3 替代 | 通过 | `rdinit=/mboot/init` 包装器在三族均打印标记后正常进入 casper/systemd/archiso |
| S4 构建 | 通过 | grub 2.12 out-of-tree 构建成功；`grub-mkimage -d build/grub/grub-core` 产出 960KB PE32+ EFI |
| S4 修正 | 已记录 | 2.12 tarball 缺 `grub-core/extra_deps.lst`（touch 空文件）；`chainloader` 内置；`newc` 非模块 |