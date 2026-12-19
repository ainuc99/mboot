# Silent wimboot fork (v2.8.0)

This directory ships a **locally patched** `wimboot.x86_64` so its welcome banner
does not overwrite the Multiware BootUI progress screen.

- Upstream: https://github.com/ipxe/wimboot (tag `v2.8.0`)
- MultiOS-USB patches (applied): `0001`…`0004` from
  https://gitlab.com/MultiOS-USB/wimboot (release `v2.8.0-1`)
- Local change: remove the unconditional banner `printf()` in
  `src/efimain.c` (`/* Print welcome banner */`). No other behavior changes.
  `quiet` cannot suppress it: the banner is printed before the command line
  (including `quiet`) is parsed.
- License: GPLv2-or-later (upstream copyright); the complete modified source is
  included as `wimboot-v2.8.0-silent-src.tar.gz` for GPL compliance.
- Binary SHA256: see `sha256sum wimboot.x86_64` after building (recorded in
  `hpr/tools/README.md`).

## Rebuild (offline)

```sh
cd hpr/tools/wimboot-v2.8.0-1
./build-silent.sh
```

Requires `make`, `gcc`, `ld`, `ar`, `objcopy` (same as upstream wimboot build).
The script extracts the bundled source, builds
`src/wimboot.x86_64.unsigned`, and copies it to `wimboot.x86_64`.

## Verification

Tested in the real MWVD-TEST firmware: serial log contains **0** occurrences of
`wimboot v2.8.0` and **0** of `Unknown command` after selecting the Win10 ISO;
Windows Setup is reached. See `test/README.md` §真实固件端到端.