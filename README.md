# Moto G9 Play (guamp) kernel build

This repository contains the Motorola Moto G9 Play (`guamp`) ARM64 kernel source. The build workflow targets the in-tree Linux **4.19.248** kernel and uses `arch/arm64/configs/vendor/guamp_defconfig`.

## Supported root implementations

The manual build supports one built-in implementation per run:

- **SukiSU Ultra**: uses the official [SukiSU-Nova](https://github.com/SukiSU-Nova/SukiSU-Nova) kernel source, pinned to [release `v3.0.0`](https://github.com/SukiSU-Nova/SukiSU-Nova/releases/tag/v3.0.0) (`c60f21b9e00e35e898f8d21e0612465b76b9beec`). The project has evolved under the SukiSU-Nova name and documents Linux 4.14+ for manual builds; 4.19 is in that stated range. Its `kernel/setup.sh` currently checks out a separate mirror, so this build instead links the pinned official `kernel/` tree into `drivers/` and sources its own Kconfig.
- **FinaSU**: uses the official [FinaSU](https://github.com/LyraVoid/FinaSU) kernel source, pinned to [release `v2.1.0`](https://github.com/LyraVoid/FinaSU/releases/tag/v2.1.0) (`4a9b5d6a775c29c727e282f2fea658879f93d964`), and invokes FinaSU's `kernel/setup.sh`.

Both use built-in `CONFIG_KSU=y` with Kprobes, Kallsyms, and ext4 enabled. FinaSU uses its tracepoint backend. SUSFS and its kernel patches are not included; SUSFS options are explicitly disabled. SukiSU KPM is also disabled because it is optional and is outside this build's scope. Linux 4.19 compatibility adjustments guard newer module-namespace and page-table headers and provide the missing nofault memory-copy APIs and C11 assertions expected by current root sources.

The kernel embeds the certificate identities from the matching official manager releases: SukiSU Nova `v3.0.0` and FinaSU `v2.1.0`. These values were verified from their ARM64/release APK assets; the manager APK is not included in the kernel artifact, so install the matching official manager version.

**Build limitation:** both pinned root sources currently fail to compile against this kernel's Linux 4.19 SELinux internals: their policy code expects `selinux_state.policy_mutex` and `selinux_state.policy`, neither of which exists in this kernel. Although upstream instructions cite Linux 4.14+, that does not make these specific SELinux integrations compatible. No unverified SELinux backport or behavior-changing workaround is applied, and a successful full kernel build has not been verified.

`standard` disables the root implementation's debug option; `debug` enables `CONFIG_KSU_DEBUG`. This variant does not otherwise rewrite the device defconfig.

## Build locally

Install the build dependencies listed in `.github/workflows/build-kernel.yml`, then run:

```sh
bash scripts/build.sh "SukiSU Ultra" Standard AnyKernel3
bash scripts/build.sh FinaSU Debug "Kernel only"
```

The failed workflow reached toolchain setup and stopped after attempting to initialize both GCC cross-compilers; it did not reach kernel compilation. Reproducing the tool setup showed that the Android GCC 4.9 compiler launchers use a `/usr/bin/python` shebang, which is absent on Ubuntu 22.04. The workflow now installs `python-is-python3`, and setup reports that prerequisite explicitly. GCC is fetched from the verified `LineageOS` Android 4.9 repositories on `lineage-19.1`, which contain both expected compiler drivers and architecture-specific `readelf` tools. The Clang r383902 archive remains on its Android `android11-release` source. Downloads and clones retry on transient errors, and setup checks compiler targets plus emitted ARM64/ARM32 object architectures before configuring the kernel.

The build continues to use `ARCH=arm64`, `aarch64-linux-android-`, and `arm-linux-androideabi-` prefixes with the in-tree Linux 4.19 sources and `vendor/guamp_defconfig`. Toolchains, root-source checkouts, packaging sources, intermediates, logs, and outputs are kept under ignored `.toolchains/` and `.build/` directories.

## GitHub Actions

Open **Actions → Build guamp kernel → Run workflow**, then select the root implementation, `Standard` or `Debug`, and `Kernel only`, `AnyKernel3`, `boot.img`, or `Both`. `Both` requests AnyKernel3 plus a standalone boot image. The job runs on Ubuntu 22.04 and uploads an artifact even when the build fails so the log and available configuration can be inspected.

Successful builds always contain `Image.gz-dtb`, generated DTBs/DTBOs, `kernel.config`, and `build.log`. Selecting `AnyKernel3` also creates a flashable ZIP from the official `osm0sis/AnyKernel3` repository, pinned to its `master` commit `41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1`. The package restricts installation to the `guamp` product, uses AnyKernel3's live boot-partition and slot detection, and lets its boot-image tools retain the installed ramdisk and metadata while using the kernel's appended DTB. ZIP integrity and required entries are checked before artifact upload.

Standalone `boot.img` generation is deliberately disabled: this checkout has no inspected stock guamp boot image or verified boot header/ramdisk/DTB metadata. Selecting `boot.img` or `Both` fails closed before compilation instead of using guessed offsets or partition settings. The AnyKernel3 ZIP is a live-device installer and is not a prebuilt `boot.img`.

## Device and installation warnings

The build is configured for guamp only. It does not build the legacy cebu/sunburn targets. A successful compile alone does not establish that the image is bootable on a specific device revision. Preserve a stock boot image and working recovery method before testing; flashing an incompatible kernel may prevent booting or require device recovery. Follow the relevant root implementation's manager/signature requirements.

The repository's pre-existing `compile.sh` and `kernel_compile.yml` remain as a separate legacy SunBurn build path. They are not used by the manual guamp workflow described here.
