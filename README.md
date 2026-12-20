# Moto G9 Play (guamp) kernel build

This repository contains the Motorola Moto G9 Play (`guamp`) ARM64 kernel source. The build workflow targets the in-tree Linux **4.19.248** kernel and uses `arch/arm64/configs/vendor/guamp_defconfig`.

## Supported root implementations

The manual build supports one built-in implementation per run:

- **SukiSU Ultra**: uses the official [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) kernel source, pinned to [release `v3.0.0`](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/tag/v3.0.0) (`c60f21b9e00e35e898f8d21e0612465b76b9beec`). The project has evolved under the SukiSU-Nova name and documents Linux 4.14+ for manual builds; 4.19 is in that stated range. Its `kernel/setup.sh` currently checks out a separate mirror, so this build instead links the pinned official `kernel/` tree into `drivers/` and sources its own Kconfig.
- **FinaSU**: uses the official [FinaSU](https://github.com/LyraVoid/FinaSU) kernel source, pinned to [release `v2.1.0`](https://github.com/LyraVoid/FinaSU/releases/tag/v2.1.0) (`4a9b5d6a775c29c727e282f2fea658879f93d964`), and invokes FinaSU's `kernel/setup.sh`. Upstream documents Linux 4.14+ for manual builds.

Both use built-in `CONFIG_KSU=y` with Kprobes, Kallsyms, and ext4 enabled. FinaSU uses its tracepoint backend. SUSFS and its kernel patches are not included; SUSFS options are explicitly disabled. SukiSU KPM is also disabled because it is optional and is outside this build's scope. No non-upstream root patches are applied.

The kernel embeds the certificate identities from the matching official manager releases: SukiSU Nova `v3.0.0` and FinaSU `v2.1.0`. These values were verified from their ARM64/release APK assets; the manager APK is not included in the kernel artifact, so install the matching official manager version.

`standard` disables the root implementation's debug option; `debug` enables `CONFIG_KSU_DEBUG`. This variant does not otherwise rewrite the device defconfig.

## Build locally

Install the build dependencies listed in `.github/workflows/build-kernel.yml`, then run:

```sh
bash scripts/build.sh "SukiSU Ultra" standard
# or
bash scripts/build.sh FinaSU debug
```

The scripts download the Clang r383902 toolchain and Android GCC 4.9 ARM64/ARM32 cross-compilers used by the existing build script. The build uses `ARCH=arm64`, `aarch64-linux-android-`, and `arm-linux-androideabi-` prefixes. Toolchains, source checkouts, intermediates, logs, and outputs are kept under ignored `.toolchains/` and `.build/` directories.

## GitHub Actions

Open **Actions → Build guamp kernel → Run workflow**, then select `SukiSU Ultra` or `FinaSU` and the `standard` or `debug` variant. The job runs on Ubuntu 22.04, installs host dependencies, builds in parallel, and uploads an artifact even when the build fails so the log and available configuration can be inspected.

Artifacts are named `guamp-SukiSU-build` or `guamp-FinaSU-build`. Successful builds contain:

- `Image.gz-dtb`, the kernel image format selected by `guamp_defconfig`
- Generated `.dtb` files and `.dtbo` overlays, if produced
- `kernel.config`, the final `.config`
- `build.log`

No boot image or flashable ZIP is produced. This checkout does not contain a verified guamp boot-image repacking recipe; the raw kernel image must not be treated as a flashable package.

## Device and installation warnings

The build is configured for guamp only. It does not build the legacy cebu/sunburn targets. A successful compile alone does not establish that the image is bootable on a specific device revision. Preserve a stock boot image and working recovery method before testing; flashing an incompatible kernel may prevent booting or require device recovery. Follow the relevant root implementation's manager/signature requirements.

The repository's pre-existing `compile.sh` and `kernel_compile.yml` remain as a separate legacy SunBurn build path. They are not used by the manual guamp workflow described here.
