# mboot 构建环境说明（v0）

## 依赖（Ubuntu/Debian 宿主，2026-12-19 验证）

```bash
sudo apt-get install -y build-essential bison flex autoconf automake gettext \
    pkg-config libfreetype-dev python3 cpio xz-utils zstd mtools gdisk dosfstools \
    grub-common grub-efi-amd64-bin   # 后两者仅用于对照/调试，不用于本项目构建
```

## grub 构建（out-of-tree）

```bash
cd /home/wave/mboot
mkdir -p build/grub
cd build/grub
../../src/grub/configure --target=x86_64 --with-platform=efi \
    --disable-werror --disable-nls --disable-device-mapper \
    --disable-libzfs --disable-sdl --disable-grub-emu-usb
touch ../../src/grub/grub-core/extra_deps.lst   # 2.12 tarball 缺此文件
make -j"$(nproc)"
```

## mboot.efi（grub-mkimage）

```bash
build/grub/grub-mkimage -d build/grub/grub-core -O x86_64-efi -p /grub \
    -c hpr/grub/embedded.cfg -o build/mboot.efi \
    normal linux echo test search search_fs_file search_label probe loopback \
    configfile loadenv boot halt part_gpt part_msdos fat exfat ntfs udf ext2 \
    regexp cat sleep reboot serial terminal gfxterm gfxmenu font png jpeg \
    all_video efi_gop efi_uga
```

注：`chainloader` 为内核内置命令（无 .mod）；`newc:` 属 linux loader 语法。模块名以
`grub-core/*.mod` 实际存在为准（构建时逐个校验）。

## 载荷与 HPR（待实现）

- 载荷：`hpr/mboot-initrd/` → newc cpio（固定 mtime/uid/gid）。
- HPR：GPT + FAT32，`EFI/BOOT/BOOTX64.EFI` + `/grub` + `/mboot`。