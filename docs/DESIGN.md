# mboot 详细设计

- 版本：v0.3（2026-12-19）
- 对应：`docs/ARCHITECTURE.md` v0.4（总体设计）
- 范围：按总体设计各段展开——helper 布局、引导期总控、命令层改造、注入载荷、
  Windows 路径、集成、构建、验收、事件码与验证清单

## 1. 约定与术语

| 术语 | 含义 |
|------|------|
| helper 镜像（HPR） | `MBT.HPR`，GPT+FAT 镜像，内含 `mboot.efi` 与全部随附文件 |
| `helper_root` | grub 启动时的根设备（helper 内存盘分区），`/grub`、`/mboot` 所在 |
| `vfile` | ISO 在所在分区内的绝对路径 `"${vdir}/${vdisk}"` |
| 载荷（payload） | `/mboot/initrd.cpio`，注入用定制 initrd |
| 族（family） | `casper` / `dracut` / `archiso` / `unknown` |
| 档位 | 模块来源层级 1~4（§5.3） |
| 机制 A / B | 设备别名（v1.x）/ 族原生参数（首版） |
| 执行期 | grub 期（引导器内）/ initrd 期（内核 initramfs 内）/ WinPE 期 |

约定：

- 参数命名空间统一 `mboot.`；日志统一 `mboot:` 前缀。
- 路径约束：`vdir` / `vdisk` **不允许包含空格、引号、换行**（内核 cmdline 无法安全表达）；
  grub 期检测到即失败（E08）。
- 所有对用户分区的访问只读；不修改 ISO、不修改 ISO 原 initrd。
- initrd 叠加顺序：未压缩 cpio（载荷）**前置**，ISO 原 initrd 在后（"cpio + 压缩流"）。
- 注入入口：`rdinit=/mboot/init`（包装器，先于发行版 init；完成后 `exec /init`）。
  不向任何发行版钩子目录/列表投文件（S3 实测否决，见 §5.2）。

## 2. helper 镜像与文件布局

### 2.1 镜像

- 与现有 `WIN.HPR` 等同形态：GPT 磁盘镜像，单 EFI System Partition。
- 默认 8MB：ESP 7MB、FAT16（1KB 簇）、p1 从 128 扇区开始；需要更大 ESP 时用
  `ESP_MB`/`HPR_MB`/`ESP_START` 覆盖。
- 内嵌三份 EFI：`EFI/BOOT/BOOTX64.EFI`（运行基线）、`BOOTIA32.EFI`、
  `BOOTAA64.EFI`（后两者仅编译，未运行验证，R1）。
- 三份 EFI + 工具装入后 ESP 约余 4.1MB。

### 2.2 目录布局

| 路径 | 生成者 | 说明 |
|------|--------|------|
| `EFI/BOOT/BOOTX64.EFI` | 构建 | `mboot.efi`（定制 grub2 + 补丁，运行基线） |
| `EFI/BOOT/BOOTIA32.EFI` | 构建 | IA32 构建产物（仅编译，未运行验证） |
| `EFI/BOOT/BOOTAA64.EFI` | 构建 | AARCH64 构建产物（仅编译，未运行验证） |
| `/grub/{x86_64,i386,arm64}-efi/udf.mod` | 构建 | UDF 运行时模块，按 GRUB 平台目录分开放置 |
| `/grub/grub.cfg` | 构建 | 引导期总控（§3） |
| `/grub/family.cfg` | 构建 | 族识别路径表与例外表（§3.4/§3.5） |
| `/grub/vd.cfg` | 固件（运行期） | 通讯通道，动态生成、不持久化 |
| `/grub/grubenv` | 构建/运行期 | Windows 路径 `save_env iso_path` 使用 |
| `/mboot/initrd.cpio` | 构建 | 注入载荷（§5） |
| `/mboot/version` | 构建 | 载荷版本标记（如 `payload=0.1 family_proto=1`） |
| `/mboot/tools/wimboot-*/wimboot.x86_64` | 构建 | Windows 路径组件（保留版本子目录，匹配现有 glob 习惯） |
| `/mboot/tools/mountiso/mountiso64.exe` | 构建 | WinPE 侧挂载 ISO |
| `/mboot/tools/windows/Winpeshl.ini` | 构建 | WinPE 启动脚本约定 |

> 现有 LiveCD helper 使用 `${helper_root}/tools/...`；mboot 统一迁到 `${helper_root}/mboot/tools/...`，
> grub 配置与 `newc:` 条目按新路径书写。

### 2.3 构建产物

`MBT.HPR`（签名后随发布链投放）、`mboot.efi`（中间产物）、`initrd.cpio`（中间产物）、
`SHA256SUMS`（构建校验）。

## 3. `/grub/grub.cfg` 设计（引导期总控）

### 3.1 输入契约（`vd.cfg`）

| 字段 | 类型 | 来源/约束 |
|------|------|-----------|
| `vdir` | 字符串 | ISO 目录，形如 `"/images/ubuntu"`（可无尾斜杠） |
| `vdisk` | 字符串 | ISO 文件名，如 `"ubuntu-24.04.iso"` |
| `vpartuuid` | 字符串 | 承载分区 `PARTUUID`（grub `probe --part-uuid` 形式） |
| `vostype` | 枚举 | `linux` / `windows` |

- 格式沿用现有实现：`var="value"` 行式，grub 以 `source /grub/vd.cfg` 读取。
- 缺失 `vd.cfg` 或关键字段为空 ⇒ `E01`，进入失败流程（§3.7）。
- `vd.cfg` 每次启动由固件动态生成，不持久化（helper 内存盘随本次启动销毁）。

### 3.2 定位与校验

```
mboot_boot():
  insmod fat exfat ntfs udf ext2 part_msdos part_gpt regexp probe loopback
  helper_root=${root}; export helper_root
  if not exists /grub/vd.cfg: fail(E01)
  source /grub/vd.cfg
  vfile="${vdir}/${vdisk}"
  if [ "${vfile#/}" = "${vfile}" ]; then vfile="/${vfile}"; fi   # 强制绝对路径
  export vdir vdisk vfile vpartuuid vostype
  if vfile contains space/quote/newline: fail(E08)

  # 与现有实现一致的定位：search -f 得候选，再按 PARTUUID 精确匹配
  search -f "${vfile}" --no-floppy --set=cands
  vroot=""
  for d in ${cands}:
     probe --set pu --part-uuid (${d})
     if [ "${pu}" = "${vpartuuid}" ]: vroot=${d}; break
  if [ -z "${vroot}" ]: fail(E02)
```

### 3.3 建立 ISO 上下文

```
  root=${vroot}
  if exists (loop): loopback -d loop
  loopback loop "${vfile}"
  probe --set fs_uuid --fs-uuid (${vroot})   # 承载分区 FS UUID（Linux 侧 blkid -U 可查）
  export fs_uuid                              # 注意：不是 vd.cfg 的 vpartuuid（PARTUUID）
```

### 3.4 族识别（grub 期）

按 ISO 内固定路径判定，只做"存在性探测"，不解析配置内容：

| 族 | 判据（目录存在，2026-12-19 三族实测） |
|----|------------------|
| `casper` | `(loop)/casper` 目录（Ubuntu 26.04 的 squashfs 文件名已变化，勿按固定文件判断） |
| `dracut` | `(loop)/LiveOS` 目录 |
| `archiso` | `(loop)/arch` 目录 |
| `unknown` | 以上均不命中（记录 `E09` 警告，继续尝试） |

> 路径清单集中在 `/grub/family.cfg` 维护；识别结果写入 `family` 变量。

### 3.5 执行 ISO 配置（R2）

```
  if [ "${vostype}" = "windows" ]: configfile ${helper_root}/grub/windows-iso.cfg

  # linux：默认执行 ISO 原生 grub 配置
  cfg=""
  for p in (loop)/boot/grub/grub.cfg (loop)/boot/grub2/grub.cfg (loop)/grub/grub.cfg \
           (loop)/boot/grub/loopback.cfg:
      if exists "${p}": cfg=${p}; break
  # 例外表（/grub/family.cfg）：family=xxx mode=loopback → 改用 (loop)/boot/grub/loopback.cfg
  if [ "${family_mode}" = "loopback" ] and exists (loop)/boot/grub/loopback.cfg:
      cfg=(loop)/boot/grub/loopback.cfg
  if [ -z "${cfg}" ]: fail(E10)
  root=(loop)
  prefix=<cfg 的目录部分>
  iso_path="${vfile}"; export iso_path   # 兼容 loopback.cfg 契约
  configfile "${cfg}"                    # 原生解析执行，不转译
```

- 例外表仅登记**实测确认**原生配置存在不可用入口的族；默认空表。
- Arch 2026.11 实测仅提供 `/boot/grub/loopback.cfg`（无 `grub.cfg`），按回退执行；
  loopback.cfg 依赖 `iso_path`（已导出）。
- 无 grub 配置的 ISO（BIOS-only）落到 `E10`：首版不支持，需明确报错。
- 菜单、超时、默认项均由 ISO 配置自身决定（Q9）。

### 3.6 Windows 分支（`/grub/windows-iso.cfg`）

Windows 安装介质的主文件树在 **UDF**（其 ISO9660 视图只有 `readme.txt` 等 stub），
所以 `udf` 不内置于 `mboot.efi`，而是作为 `/grub/{x86_64,i386,arm64}-efi/udf.mod`
随 HPR 发布（按 GRUB 平台目录分开放置）；进入 Windows 分支后先 `insmod udf`
（运行时注册，探测顺序在 iso9660 之前），再
`loopback`。实测（2026-12-19，Win11 26H2）Setup 能列出 ISO 所在数据分区并进入安装界面
（QEMU 无 TPM 时被 Win11 的 TPM 检查阻断，属环境门槛；2026-12-21 物理机 TPM 2.0
环境完整安装通过）。

```
windows_boot():                    # 调用前：mboot_mode=windows，root=${vroot}，
                                   # iso_path=${vfile}，helper_root 已导出
  HELPER="(${helper_root})"
  if ! insmod udf: fail(E11)
  if exists (loop): loopback -d loop
  loopback loop "${iso_path}"; if not (loop): fail(E02)
  if not -f (loop)/sources/boot.wim: fail(E11)
  for f in ${HELPER}/mboot/tools/wimboot-v2.8.0-1/wimboot.x86_64 \
           ${HELPER}/mboot/tools/mountiso/mountiso64.exe \
           ${HELPER}/mboot/tools/windows/Winpeshl.ini \
           ${HELPER}/grub/grubenv:
      if not -f "${f}": fail(E11)
  save_env iso_path                  # mountiso 通过 $prefix/grubenv 取 ISO 路径
  linux ${HELPER}/mboot/tools/wimboot-v2.8.0-1/wimboot.x86_64 [quiet]
  initrd newc:boot.wim:(loop)/sources/boot.wim \
         newc:mountIso.exe:${HELPER}/mboot/tools/mountiso/mountiso64.exe \
         newc:grubenv:${HELPER}/grub/grubenv \
         newc:Winpeshl.ini:${HELPER}/mboot/tools/windows/Winpeshl.ini
  boot
```

- `quiet` 仅在 `mboot_debug` 关闭时传入；调试时保留 wimboot 横幅（`wimboot v2.8.0`）。
- `grubenv` 是 HPR 内的 1024B 模板（`/grub/grubenv`），`save_env` 写入后由
  `newc:grubenv` 交给 WinPE 的 mountiso。
- 该分支**不**经过 loopback 切根与 `linux` 参数追加（`mboot_mode=windows`）。
- 测试/部署注意：带 `autounattend.xml` 的安装 ISO 会无条件 `CLEAN disk 0` 并预分区；
  单盘（helper/ISO 与目标同在 disk 0）会把安装介质自己删掉，Windows 用例应使用
  **目标盘在前（disk 0）+ helper/ISO 盘在后（disk 1）** 的双盘布局，或使用无
  `autounattend.xml` 的 ISO。

**固件 LiveCD 契约（2026-12-21 更新，对应固件 26065）**：

- BootUI 对 `bootmode livecd` + `vdtype iso/raw` 固定 helper 文件名为
  `\EFI\MW\Helper\MBT.HPR`（`MwBootLib.h` 的 `EMBED_HELPER_LIVECD_FILE`），
  随后把 `vd.cfg` 写入该 helper ESP 的 `/grub/vd.cfg`。
- 菜单 / `vd.config` 的 `helper` 字段决定**从哪个卷取该文件**：写了（如
  `helper "MBT.HPR"`）则从 ISO 所在卷取；不写则从固件自身 ESP 取。LiveCD 路径下
  文件名由固件固定，字段值不决定文件名。
- 2026-12-19 旧固件曾固定 `MultiOS.HPR`（需以该名部署并写
  `helper "MultiOS.HPR"`）；当前固件与发布模板已统一为 `MBT.HPR`，该临时约束解除。
- 若把 ISO 放第二块盘，其 `vd.config` 不会进入 BootUI 菜单（本测试环境实测，卷不在
  UI 列表），需把 ISO/helper 放到引导盘的数据分区。
- **静默 wimboot**：为不覆盖固件 BootUI 进度画面，使用本地 fork 的 wimboot
  （v2.8.0 + MultiOS 4 patch，仅删除 `efi_main` 欢迎横幅；GPLv2+，源码随
  `hpr/tools/wimboot-v2.8.0-1/`）。`embedded.cfg` 保持空文件：GRUB 会把嵌入配置中的
  `#` 注释当命令，产生两条 `Unknown command '#'` 覆盖画面。

### 3.7 grub 期失败

- 统一入口 `mboot_fail(code, detail)`（grub 脚本函数）：串口/控制台输出
  `mboot: fail code=... detail=...`，**停住等待回车**（`read -s`），回车后 `reboot`
  （R3）。此阶段不保证有 CJK 字体，提示用英文，保证可读。
- grub 期错误码：`E01` 配置缺失/无效、`E02` ISO 未定位、`E08` 路径含空格、
  `E10` 无可执行配置、`E11` Windows 组件缺失。

```
mboot_fail(code, detail):
  echo "mboot: fail code=${code} detail=${detail}"
  echo "mboot: boot failed (${code}): ${detail}"
  echo "mboot: press Enter to reboot"
  read -s _key
  reboot
```

## 4. 命令层改造详细设计

### 4.1 `linux` / `linuxefi` 追加

触发条件：ISO 上下文已建立（`mboot.iso` 已生成）且本次为普通 linux 装载。

追加块（追加在原参数之后；参数串含单独 ` ---` 或 ` --` 时插在其前——`--` 是内核的
init 参数分隔符，之后的参数不会被内核解析）：

| 键 | 值 | 条件 |
|----|----|------|
| `rdinit=` | `/mboot/init` | 总是（`mode=linux`；若原参数已含 `rdinit=` 则不重复，覆盖行为待实测） |
| `mboot.iso=` | `"${vfile}"` | 总是 |
| `mboot.fs_uuid=` | `"${fs_uuid}"` | 非空时（`probe --fs-uuid`，非 `vpartuuid`） |
| `mboot.family=` | `casper/dracut/archiso/unknown` | 总是 |
| `mboot.ver=` | 载荷协议版本（`1`） | 总是 |
| `mboot.debug=` | `1` | 仅调试构建/开关打开 |

族兜底参数（机制 B，R6；追加在 `mboot.*` 之后）：

| 族 | 追加参数 | 说明 |
|----|----------|------|
| `casper` | `live-media=/dev/loop7` | 直接挂载 mboot 建立的只读虚拟光驱（见下方归一化规则） |
| `dracut` | `root=live:/dev/loop7` | 固定 loop 索引；依赖"最后一次 root= 生效"语义（待实测） |
| `archiso` | `archisodevice=/dev/loop7` | 同上 |
| `unknown` | 无 | 仅记录 `E09`，不追加 |

规则：

- **幂等/去重**：若原参数已包含同名键（`mboot.*` 或族参数键），不再追加该键；
  保留原值原序。
- **casper 归一化（例外）**：丢弃 ISO 原生参数中的 `iso-scan/filename=` 与
  `live-media=`，统一追加唯一 `live-media=/dev/loop7`。原因：`iso-scan/filename=`
  会让 casper 的 `20iso_scan` 以 **rw** 挂载源分区并通过 `setup_loop` 建立**可写**
  loop（ISO 文件位于 ntfs-3g FUSE 挂载上时，关机阶段 systemd-shutdown 杀掉
  ntfs-3g 后该 loop 的 flush 触发 `I/O error, dev loop0, sector 0 op 0x1:(WRITE)
  flags 0x800` 并卡住关机）；`live-media=/dev/loop7` 直接挂载 mboot 的只读
  `/dev/loop7`，不产生 rw 源分区挂载与可写 loop。
- **`---` / `--` 位置**：若参数串含单独 `---` 或 `--`，新参数插在其前（其后属
  init 参数区；内核遇到 `--` 后不再解析内核参数，`rdinit=` 等必须在前）。
- `linuxefi` 与 `linux` 共用同一处理器（命令别名注册到同一实现）。
- **调试开关**：`mboot_debug` 默认 `0`；仅当 `vd.cfg`（或命令行）显式 `mboot_debug=1`
  时才追加 `mboot.debug=1` 与 `console=ttyS0,115200`，发版默认不带串口调试参数。
- **仅 `mode=linux` 生效**；Windows 的 wimboot 链路（`mode=windows`）不追加。

```
linux_append(args):
  if ctx.mode != "linux": return args
  head, tail = split_at_separator(args, " ---" | " --")   # 无分隔符时 tail=""
  add = []
  if ctx.family == "casper":                      # 归一化：丢弃原生定位参数
      head, tail = drop_keys(head + " " + tail, ["iso-scan/filename", "live-media"])
  for kv in mboot_block(ctx) + family_fallback(ctx.family, ctx):
      if not has_key(head + " " + tail, kv.key): add += [kv]
  out = head + " " + join(add) + tail
  log("evt=append family=%s keys=%s", ctx.family, keys(add))
  return out
```

### 4.2 `initrd` / `initrdefi` 前置

- 每次执行都在**原文件序列之前**前置 `/mboot/initrd.cpio`（未压缩 newc cpio）。
  理由：内核只对「未压缩 cpio 在前、压缩 initrd 在后」提供可靠支持（x86 微码
  `ucode.cpio + initrd.img` 即此顺序）；压缩流尾部挂裸 cpio 会因解码器把尾随数据
  当作帧而失败。
- 载荷与 ISO 文件不重名，不需要"后入覆盖"语义；不替换、不重排原文件。
- 多次调用时每次重建都包含载荷，不做跨调用去重。
- **仅 `mode=linux` 生效**（Windows 的 wimboot initrd 不注入）。

```
initrd_prepend(files):
  if ctx.mode != "linux": return files
  return [ (${helper_root})/mboot/initrd.cpio ] + files
```

### 4.3 `linux16` / `initrd16`（R4）

- EFI 构建不注册真实实现；注册**桩命令**：被调用时打印
  `mboot: fail entry=linux16 unsupported_on_efi` 与双语提示，进入失败流程（R3）。
- 菜单结构不改（条目仍显示）。

### 4.4 其余命令

`chainloader`、`configfile`、`source`、`search`、`probe`、`loopback`：保持上游语义，不做改造。

### 4.5 自制模块时机（R5）

- 首版**无**自制 grub 模块：档位检测与报错全部在 initrd 运行期完成（§5.3），
  档 3 自提不实现。
- v1.x 预留：`mboot_cpio`（initrd cpio 枚举）与 `mboot_squashfs_zstd`（squashfs 只读 + zstd），
  接口在附录 B 登记，首版不构建。

### 4.6 重入与状态

- grub 期状态用变量保存（`vfile`/`vroot`/`family`/`fs_uuid`/`mode`），
  菜单项间不清空；返回菜单后再次执行 `linux`/`initrd` 时按同一规则处理（幂等）。
- 不写 grubenv（Windows 分支的 `save_env iso_path` 除外，沿用现有实现）。

## 5. 注入载荷详细设计

### 5.1 组成

| 路径（载荷内） | 作用 |
|----------------|------|
| `/mboot/init` | **唯一入口**：内核以 `rdinit=/mboot/init` 运行；设备准备后 `exec /init` |
| `/mboot/common.sh` | 公共函数库（仅定义函数，无副作用；POSIX sh） |
| `/mboot/version` | `payload=0.1`（协议版本） |

- 全部为文本脚本，打包为 newc cpio；固定 mtime/uid/gid 保证可复现。
- 只依赖 busybox + util-linux 最小集（`blkid`、`losetup`、`mount`、`insmod/modprobe`）；
  缺命令时按 E03/E04 失败，不静默。

### 5.2 唯一入口与“为什么不用钩子”

S3 实测（2026-12-19，三族 ISO 解包核对）：

| 体系 | 事实 |
|------|------|
| initramfs-tools（Ubuntu/casper） | `run_scripts` 只 `. ORDER` 列表；新增 `/scripts/init-premount/00-mboot` 不会执行 |
| dracut（Fedora 111） | hookdir=`/var/lib/dracut/hooks`；`pre-mount` 服务在 `initqueue` **之后**，dmsquash 由 initqueue 触发（太晚） |
| mkinitcpio/archiso（Arch） | `/init` 只执行 `/config` 的 `$HOOKS` 列表；投 `/hooks/00-mboot` 不会执行 |

因此**按目录/列表投挂点全部不可行**。统一方案：`linux` 命令追加
`rdinit=/mboot/init`。包装器先于发行版 init 运行，设备准备完成后 `exec /init`，
三族 init 原样继续（已实测：casper/systemd/archiso）。

### 5.3 公共库（`common.sh`）

约定：所有函数成功返回 0，失败调用 `mboot_fail`（不返回）。包装器只在
`rdinit=/mboot/init` 时运行一次，无需防重入；`mboot_bootstrap` 先挂 devtmpfs/proc/sys
并设置最小 PATH；`exec /init` 前不修改任何发行版文件。

```
log(msg):        echo "mboot: ${msg}" > /dev/kmsg 2>/dev/null || true
cmdline_get(key): 从 /proc/cmdline 取 key=value（按空格切分，最后值生效）
mboot_fail(code, detail):
    log("fail code=${code} detail=${detail}")
    echo "mboot: boot failed (${code}) ${detail}" > /dev/console
    echo "mboot: 启动失败（${code}），按任意键重启" > /dev/console
    n=0
    while [ $n -lt 3 ]; do
        read -r _ < /dev/console && break
        n=$((n+1)); sleep 1
    done                      # 无输入时不无限空转；3 次后走重启兜底
    reboot -f 2>/dev/null || systemctl reboot -f 2>/dev/null || echo b > /proc/sysrq-trigger
```

**启动引导（rdinit 阶段）**

```
mboot_bootstrap():
    mount -t devtmpfs devtmpfs /dev 2>/dev/null
    mount -t sysfs sysfs /sys 2>/dev/null
    mount -t proc proc /proc 2>/dev/null
    export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
```

**档位检测与 loop 准备（运行期，R5）**

```
ensure_loop():
    [ -e /sys/module/loop ] && { log("evt=loop tier=1"); return 0; }
    modprobe loop 2>/dev/null && { log("evt=loop tier=2"); return 0; }
    mod=$(find_plain_ko loop)            # 只回退未压缩 .ko（内核对 .ko.zst 不解压）
    [ -n "$mod" ] && insmod "$mod" && { log("evt=loop tier=2"); return 0; }
    mboot_fail(E03, "loop unavailable")
```

**早阶段设备发现（rdinit 先于发行版 udev 冷插拔）**

`rdinit=/mboot/init` 在发行版 init 的 `init-top/udev` 之前运行，此时只有内核内置或
mboot 显式 `modprobe` 的驱动可用。真实硬件上 Mint 27 的存储控制器驱动（VMD、USB UAS、
RAID、MMC 等）平时由发行版 udev 按 modalias 加载，包装器若不补这步就会在
`/dev/loop7` 建立前报 E12（物理机 Mint 27 NTFS，2026-12-21）。实际流程：

```
device_discovery(uuid, isopath):
    preload_storage_drivers()                # ahci/libahci/ata_piix/ata_generic/sd_mod/scsi_mod,
                                             # usb-storage/uas/xhci/ehci/ohci/uhci,
                                             # vmd/nvme/nvme_core, virtio_blk/pci/scsi,
                                             # megaraid_sas/mpt3sas/smartpqi/hpsa/isci/pm80xx/aacraid,
                                             # sdhci*/mmc_core/mmc_block/rtsx_pci_sdmmc
    ensure_loop()
    dev = (uuid 非空) ? wait_device(uuid, 8) : scan_by_file(isopath)   # 快路径 4s
    if [ -z "$dev" ]; then
        udev_coldplug()                      # 有界 udev 冷插拔（见下）
        [ -n "$uuid" ] && dev = wait_device(uuid, 60)                  # 30s
        if [ -z "$dev" ]; then
            wait_block(40)                   # 等任一真实块设备（排除 loop/ram/fd/sr/zram，20s）
            dev = scan_by_file(isopath)
        fi
    fi
    [ -n "$dev" ] || { diag(uuid, isopath); fail(E12, "partition not found"); }

udev_coldplug():
    # 仅当 initrd 同时具备 udevadm 与 systemd-udevd 时执行；不依赖发行版 init
    systemd-udevd --daemon --resolve-names=never
    wait /run/udev/control（≤3s），失败记 evt=udev start failed
    udevadm trigger --type=subsystems --action=add
    udevadm trigger --type=devices --action=add
    udevadm settle --timeout=15
    udevadm control --exit                 # 退出临时 udevd，把 udev 交还发行版 init
    wait /run/udev/control 消失（≤3s），否则 TERM systemd-udevd 兜底
    log("evt=udev coldplug done")

wait_device(uuid, tries):
    i=0
    while [ $i -lt $tries ]; do
        d=$(blkid -U "$uuid" 2>/dev/null); [ -n "$d" ] && return "$d"
        if [ -e "/dev/disk/by-uuid/$uuid" ]; then readlink -f ... && return; fi
        sleep 0.5; i=$((i+1))
    done
    return ""

diag(uuid, isopath):
    log("evt=diag blocks=<非 loop/ram/fd/sr/zram 块设备列表> uuid=$uuid iso=$isopath")
    for each block: log("evt=diag dev=/dev/<n> type=<blkid TYPE> uuid=<blkid UUID>")

locate_partition(uuid, isopath):
    if [ -n "$uuid" ]; then
        dev=$(blkid -U "$uuid" 2>/dev/null)      # 优先 FS UUID（blkid 不认 PARTUUID）
        [ -n "$dev" ] && return "$dev"
    fi
    for d in candidates_from_sys_block():        # 排除 loop/ram/fd，按大小降序、上限 16 个
        if [ -n "$uuid" ] && [ "$(blkid -o value -s UUID "$d")" != "$uuid" ]; then continue; fi
        mount -t auto -o ro "$d" /run/mboot-probe 2>/dev/null || continue
        [ -f "/run/mboot-probe${isopath}" ] && { umount /run/mboot-probe; return "$d"; }
        umount /run/mboot-probe
    done
    mboot_fail(E12, "partition uuid=${uuid} not found")

mount_source(dev, mnt="/tmp/mboot-src"):
    type=$(blkid -o value -s TYPE "$dev")
    mkdir -p "$mnt"
    for t in fs_types_for(type):                 # ntfs→ntfs3,ntfs；其余同名
        ensure_fs_module "$t" || continue
        mount -t "$t" -o ro "$dev" "$mnt" && { log("evt=fs type=${t}"); return 0; }
    done
    # 内核无 NTFS 模块时，回退 initrd 自带的 ntfs-3g（FUSE，只读；Mint 27 实测）
    type=ntfs && initrd_has_ntfs3g && mount.ntfs -o ro "$dev" "$mnt" \
        && { log("evt=fs type=ntfs-3g"); return 0; }
    mboot_fail(E04, "mount ${type} failed")

attach_iso(mnt, isopath):
    f="${mnt}${isopath}"
    [ -f "$f" ] || mboot_fail(E02, "iso missing ${f}")
    ensure_loop_node 7                          # /dev/loop7；节点缺失→添加失败即 E03
    losetup -r /dev/loop7 "$f" || mboot_fail(E05, "losetup failed")
    log("evt=loop_ready dev=/dev/loop7")
```

- `/dev/loop7` 为**保留索引**（dracut/archiso 参数引用）；若节点不存在，先尝试
  `LOOP_CTL_ADD`（`losetup -f` 循环分配）至 7；仍失败 ⇒ `E03`。
- 扫描有界：候选 ≤16、单次挂载尝试 ≤3 秒；超时/失败即 `E02/E12`。
- **底层存储约束**：ISO 所在分区须位于目标内核/initrd 有驱动的真实存储（AHCI/NVMe/
  USB/RAID/MMC 等）；rdinit 阶段先预加载常见控制器驱动，未覆盖的控制器由
  `udev_coldplug` 按 modalias 加载（见上）；固件虚拟盘（VHDX 容器）内的 ISO 首版不支持。
- **只读挂载与 casper 协调**：源分区始终只读；NTFS 无内核模块时允许用 initrd 自带
  的 ntfs-3g（`/sbin/mount.ntfs`）做**只读 FUSE** 兜底（不引入外部模块/二进制）。
  casper 族只消费 `live-media=/dev/loop7`（见 §4.1），不投递 `iso-scan/filename=`，
  避免 casper 重新以 rw 挂载源分区并建立可写 loop。
- **FUSE 兜底的生命周期**：`losetup -r /dev/loop7 <iso>` 持有 FUSE 挂载中的文件，
  `umount /tmp/mboot-src` 通常因 EBUSY 不生效，ntfs-3g 守护进程随 loop7 存活至关机；
  因为 loop7 与 casper 的 squashfs loop 都是只读（无 `BLK_FEAT_WRITE_CACHE`），
  关机时不会触发 flush/fsync，无 loop I/O 错误（2026-12-20 QEMU 实测）。

**族参数消费**：载荷只读 `mboot.*`（`mboot.iso`、`mboot.fs_uuid`、`mboot.family`、
`mboot.ver`），**不追加/修改内核参数**（参数由 grub 期完成；卷标在运行期用
`blkid -s LABEL -o value /dev/loop7` 获取，仅 v1.x 别名使用）。

### 5.4 唯一入口伪代码

```
# /mboot/init（内核以 rdinit=/mboot/init 执行）
#!/bin/sh
. /mboot/common.sh
mboot_bootstrap
mboot_main
exec /init
```

```
mboot_main():
    ctx.iso=$(cmdline_get mboot.iso)
    [ -z "$ctx.iso" ] && return 0              # 非 mboot 场景，原样交还
    ctx.fs_uuid=$(cmdline_get mboot.fs_uuid)
    ctx.family=$(cmdline_get mboot.family)
    log("evt=rdinit_start family=${ctx.family}")
    ensure_loop
    dev=$(wait_for_device "${ctx.fs_uuid}" "${ctx.iso}")
    [ -z "$dev" ] && dev=$(locate_partition "${ctx.fs_uuid}" "${ctx.iso}")
    mount_source "${dev}" /tmp/mboot-src
    attach_iso /tmp/mboot-src "${ctx.iso}"
    umount /tmp/mboot-src                        # loop 持有 inode，源分区可卸载
    # v1.x：在此建立 /dev/disk/by-label|by-uuid 别名（机制 A）
    log("evt=rdinit_done")
```

### 5.5 失败路径（R3）

- 所有失败走 `mboot_fail(code, detail)`：串口/控制台 `mboot: fail ...`，
  中英提示，**停住等待回车**（读不到输入就一直等），回车后强制重启。
- 事件码见 §10；不自动重试、不降级、不跳过、不自动重启。

### 5.6 时序与顺序约束

- 包装器由内核以 `rdinit` 启动，先于发行版 init 的任何钩子；三族时序差异不再存在。
- 只做只读挂载 + 只读 losetup；完成后 `exec /init`，不修改发行版 init 文件。
- 设备等待有界（`wait_for_device` 20×0.5s）；失败按 R3 停住。

### 5.7 v1.x 预留

- **机制 A**：在 `attach_iso` 之后用 `blkid -s LABEL/-s UUID /dev/loop7` 取值，建立
  `/dev/disk/by-label/<label>`、`/dev/disk/by-uuid/<uuid>` 符号链接（仅当目标不存在）。
- **档 3**：grub 期自提模块并以 `newc:` 追加补丁 cpio；载荷侧无需变更。

## 6. Windows 路径详细设计

- 组件来源：`/mboot/tools/`（wimboot、mountiso、`Winpeshl.ini`）与 `/grub/grubenv`。
- 链路（§3.6）：loopback → `save_env iso_path` → wimboot（伪内核）→
  `newc:` 注入 `boot.wim`、`mountIso.exe`、`grubenv`、`Winpeshl.ini` → `boot`。
- `mountiso` 通过 `grubenv` 的 `iso_path` 获取 ISO 位置（沿用现有契约，不改造组件）。
- 失败：组件缺失 ⇒ `E11`；进入失败流程（R3）。

## 7. 与云固件/发布集成

- `vd.cfg`：字段与格式见 §3.1；动态生成、不持久化；多 ISO 由菜单多条目实现（每次启动
  各自的 `vd.cfg`）。
- `menu.config` 的 `helper` 条目选择 `MBT.HPR`；缺省走代码内嵌默认（不影响
  `WIN.HPR` 等其它 helper）。
- 发布：`MBT.HPR` 纳入现有签名清单（R7）；SB 不支持（部署需 SB 关闭）。
- 版本：镜像内 `/mboot/version` 标记载荷协议版本；`mboot.*` 键今后只增不改语义。

## 8. 构建链详细设计

```
1) grub fork 构建（X64/IA32/AA64，各自 out-of-tree）
   X64:  ./configure --target=x86_64 --with-platform=efi ...
   IA32: ./configure --build=x86_64-linux-gnu --host=x86_64-linux-gnu \
            --target=i386 --with-platform=efi ... TARGET_CC='gcc -m32'
   AA64: ./configure --build=x86_64-linux-gnu --host=x86_64-linux-gnu \
            --target=aarch64-linux-gnu --with-platform=efi ... \
            TARGET_CC=aarch64-linux-gnu-gcc TARGET_OBJCOPY=... 
   touch grub-core/extra_deps.lst      # 2.12 tarball 缺失（已实测）
   make -C 各自 build 目录 -j"$(nproc)"
2) mkimage 产出三份 EFI
   -O x86_64-efi / i386-efi / arm64-efi，分别输出
   build/mboot.efi / mboot-ia32.efi / mboot-aa64.efi
   模块列表共用；X64/IA32 含 efi_uga，AA64 去掉 arm64 不存在的 efi_uga。
   # 说明：newc: 是 linux loader 的语法；chainloader 为内核内置（无 .mod）；
   # save_env 由 loadenv 提供；模块名以 grub 2.12 构建产物校验（已实测通过）。
3) 载荷打包
   (cd hpr/mboot-initrd && find . | LC_ALL=C sort | cpio -o -H newc --reproducible) \
       > build/initrd.cpio
4) HPR 组装（默认 8MB）
   p1 从 128 扇区开始，ESP 7MB、FAT16 -s 2；sgdisk 用 -a 1 关闭对齐；
   填入 BOOTX64/BOOTIA32/BOOTAA64 与 /grub/{x86_64,i386,arm64}-efi/udf.mod。
5) 校验
   sha256sum、mdir 文件清单；三份 EFI 均 sbsign/sbverify；运行验证仅 X64。
```

## 9. 验收详细设计（R8）

### 9.1 `test/ISO-MATRIX.md` 模板

| 族 | ISO（固定版本） | SHA256 | 放置 FS | ISO 内核带 FS 模块 | 菜单入口 | 结果 | 日志 |
|----|-----------------|--------|---------|-------------------|----------|------|------|
| casper | Ubuntu LTS 点版本 | … | ESP/FAT32 | 是/否 | Try/Install、Safe graphics… | pass/fail | serial.log |

### 9.2 QEMU e2e 用例维度

- 族 × 放置文件系统（FAT32 必测；exFAT/NTFS 各测"模块在/缺"两种）×
  菜单入口（各入口逐一启动）× 档位（1~2 必测；4 验证报错；3 不在首版）。
- 判定：串口出现 `mboot: evt=rdinit_done`、内核启动、族日志出现 live 介质挂载成功；
  数值化断言见 §10。
- initrd 顺序：zstd/gzip 压缩 initrd 各族验证「载荷前置 + 原 initrd 后置」可被内核解包；
- 失败用例：ISO 不存在、缺 FS 模块、`linux16` 入口、Windows 组件缺失——均须
  `mboot: fail code=...` 且停住等按键。

## 10. 事件码与诊断

| 事件 | 字段 | 出现时机 |
|------|------|----------|
| `evt=vd_loaded` | `ostype` | vd.cfg 读取成功 |
| `evt=iso_located` | `part=<uuid>` | search/probe 成功 |
| `evt=family` | `family=<f>` | 族识别完成 |
| `evt=cfg_selected` | `cfg=<path> mode=<grub|loopback>` | 执行配置前 |
| `evt=append` | `family=<f> keys=<list>` | linux 参数追加 |
| `evt=rdinit_start` / `evt=rdinit_done` | `family=<f>` | 包装器入口/完成 |
| `evt=loop` | `tier=<1|2>` | loop 就绪 |
| `evt=udev` | `unavailable` / `start failed` / `coldplug done` | 快路径未命中时的 udev 冷插拔结果 |
| `evt=diag` | `blocks=… uuid=… iso=…` / `dev=… type=… uuid=…` | E12 前的设备/UUID 诊断 |
| `evt=fs` | `type=<fstype>` | 源分区挂载成功 |
| `evt=loop_ready` | `dev=/dev/loop7` | ISO 设备化成功 |
| `evt=alias_ready` | `label=<l>` | v1.x 别名建立 |
| `fail code=E##` | `detail=…` | 失败（停住等按键） |

错误码：`E01` 配置、`E02` ISO/路径、`E03` loop 不可用、`E04` FS 模块/挂载、
`E05` losetup、`E08` 路径含空格、`E09` 族未知（警告）、`E10` 无配置、
`E11` Windows 组件、`E12` 分区未找到。

## 11. 开放项与验证清单

| # | 事项 | 验证方式 |
|---|------|----------|
| 1 | dracut/archiso 参数 last-wins 与固定 loop7 | **已实测**：dracut/arch getarg last-wins；Ubuntu `/dev/loop0..7` 存在 |
| 1a | 载荷前置顺序 × 压缩 initrd（zstd/gzip）内核解包兼容 | 已实测（Fedora/Ubuntu/Arch，前置 cpio） |
| 1b | `fs_uuid` 为空分区按文件扫描兜底 | 构造用例 |
| 2 | `rdinit` 覆盖行为（ISO 配置自带 `rdinit=` 时）与设备等待窗口 | 三族 QEMU 用例 |
| 3 | loop 索引可用性（Fedora/Arch 实机确认 loop0..7） | 已完成（三族 QEMU，loop7） |
| 4 | 挂载时 udev 未就绪（by-uuid 不存在）的 blkid 回退 | 早阶段用例 |
| 5 | 路径含空格/引号的固件侧约束 | 部分（空格已测；引号分支未测） |
| 6 | 例外表（loopback.cfg）触发条件 | 已完成（Arch 仅 loopback.cfg） |
| 7 | Windows 组件路径迁移后的 wimboot 行为 | 已完成（Win10 部署 / Win11 Setup） |
| 8 | `test/ISO-MATRIX.md` 建立与版本固定 | 已完成（2026-12-19） |
| 9 | M1 端到端（Fedora/Arch/Ubuntu）已通过；结果与固定版本见 `test/ISO-MATRIX.md` | 已完成（2026-12-19） |
| 10 | M2 收口：调试开关显式化、E02/E04 失败用例、三族回归矩阵 | 已完成（2026-12-19，见 `test/README.md`） |
| 11 | M4 Windows：wimboot + mountiso 进入 Setup（Win11 26H2）；Win10 21H2 越过分区选择进入文件复制（40% 后停止，后续为 Windows 自身流程） | 已完成（2026-12-19，见 `test/README.md`） |
| 12 | 真实固件（MWVD-TEST）LiveCD：菜单加载 MBT.HPR → wimboot → Win10 Setup 语言页；固件 LiveCD helper 名已统一为 `MBT.HPR`（26065 起；旧版为 `MultiOS.HPR`） | 已完成（2026-12-19 首测 / 2026-12-21 统一，见 `test/README.md`） |
| 13 | casper × NTFS（Mint 27）+ 正常重启：`live-media=/dev/loop7` 双只读 loop、ntfs-3g 只读兜底；
| 16 | 真实物理机 Mint 27 NTFS E12（rdinit 早于 udev）：预加载扩展 + 有界 udev 冷插拔 + E12 设备诊断 | QEMU 快路径/强制 udev 路径 + 四发行版回归已通过；物理机待复测（新诊断行可定位剩余问题） |重启无 loop I/O 错误、不卡关机 | 已完成（2026-12-20，真实固件 BootUI + QEMU KVM，见 `test/README.md`） |
| 14 | Arch/Fedora/Ubuntu 云固件环境复核：三族均无类似 loop0 写/flush 错误（Fedora dmsquash 全只读；Ubuntu casper 已走 `live-media`；Arch 原生 `img_dev`/`img_loop` 路径只读接管） | 已完成（2026-12-21，云固件 BootUI 启动+重启，见 `test/README.md`） |
| 15 | Win11 完整安装（TPM 2.0）：物理机实测通过（此前 QEMU 无 TPM 停在兼容性检查） | 已完成（2026-12-21，用户确认） |

## 附录 A：参数键汇总

`rdinit=/mboot/init`（固定）、`mboot.iso`、`mboot.fs_uuid`、`mboot.family`、`mboot.ver`、
`mboot.debug`；族参数：`live-media=/dev/loop7`（casper）、`root=live:`（dracut）、
`archisodevice`（archiso）。规则：仅 `mode=linux`；插在 `---`/`--` 之前；同名不重复
（casper 例外：丢弃原生 `iso-scan/filename=`/`live-media=` 后追加唯一
`live-media=/dev/loop7`）；载荷为**前置**未压缩 cpio；入口为 `rdinit` 包装器（S3 结论）。

## 附录 B：v1.x 模块接口预留

- `mboot_cpio`：`mboot_cpio_has <cpio> <path>` → `$?`（0 命中）；支持 newc 及 gzip/xz/zstd 包装。
- `mboot_squashfs_zstd`：只读打开 squashfs（含 zstd），供 `newc:` 自提 `.ko`。
- 机制 A：`mboot_alias <dev> <label> <uuid>`（载荷内函数，v1.x 启用）。

## 附录 C：S1~S4 实测记录（2026-12-19）

| 项 | 结论 | 证据 |
|----|------|------|
| S1 载荷前置 | 通过 | Ubuntu（cpio×3 + zstd 段）、Fedora（微码 cpio + zstd）、Arch（early cpio + xz）前置后均进入发行版 init；尾部追加报 `Initramfs unpacking failed` |
| S2 getarg | 通过 | dracut `getarg root` 返回最后一个 `live:/dev/loop7`；Arch `getarg` 为 `grep ... | tail -1` |
| S2 loop7 | 通过 | Ubuntu 运行时 `modprobe loop` 成功、`/dev/loop0..7`；Fedora/Arch 含 loop.ko.xz/.zst |
| S3 钩子 | 否决 | Ubuntu 只跑 `ORDER`；Arch 只跑 `/config` 的 `$HOOKS`；dracut `pre-mount` 晚于 `initqueue`（dmsquash 在此） |
| S3 替代 | 通过 | `rdinit=/mboot/init` 包装器在三族均让 casper/systemd/archiso 正常继续 |
| S4 构建 | 通过 | grub 2.12 out-of-tree 构建成功；`grub-mkimage -d build/grub/grub-core` 产出 960KB PE32+ EFI |