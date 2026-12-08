
#!/usr/bin/env bash
set -euo pipefail

DEVICE="${1:-guamp}"
ROOT_MANAGER="${ROOT_MANAGER:-none}"

UPLD="${UPLD:-1}"
UPLD_PROV="https://oshi.at"
UPLD_PROV2="https://transfer.sh"

case "$DEVICE" in
    guamp|cebu) ;;
    *)
        echo "[ERROR] Unsupported device: $DEVICE"
        exit 1
        ;;
esac

case "$ROOT_MANAGER" in
    none|sukisu-nova|finasu) ;;
    lazesu)
        echo "[ERROR] LazeSU integration is not verified yet."
        exit 1
        ;;
    *)
        echo "[ERROR] Unknown root manager: $ROOT_MANAGER"
        exit 1
        ;;
esac

echo "[+] Device: $DEVICE"
echo "[+] Root: $ROOT_MANAGER"

sudo apt-get update
sudo apt-get install -y ccache curl git zip

# Toolchains
mkdir -p clang

curl -Lsq \
"https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android11-release/clang-r383902.tar.gz" \
| tar -xzf - -C clang

git clone --depth=1 \
-b android11-release \
https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9 \
binutils

git clone --depth=1 \
-b android11-release \
https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.9 \
binutils-32

export PATH="$(pwd)/clang/bin:$(pwd)/binutils/bin:$(pwd)/binutils-32/bin:$PATH"

# AnyKernel3
git clone --depth=1 \
-b "sunburn-$DEVICE" \
https://github.com/100Daisy/AnyKernel3

# Clean output
rm -rf out
mkdir -p out

# Device configuration
make "vendor/sunburn-${DEVICE}_defconfig" \
    ARCH=arm64 \
    O=out \
    CC=clang

# Root integration
case "$ROOT_MANAGER" in
    none)
        echo "[+] Building without built-in root"
        ;;

    sukisu-nova)
        echo "[+] Integrating SukiSU Nova"

        curl -LSs \
        "https://git.zako.shirkneko.top:20004/shirkneko/SukiSU/raw/branch/main/kernel/setup.sh" \
        | bash -s builtin-new

        scripts/config --file out/.config --enable KSU
        scripts/config --file out/.config --enable KPROBES
        scripts/config --file out/.config --enable EXT4_FS
        ;;

    finasu)
        echo "[+] Integrating FinaSU"

        git clone --depth=1 -b "${FINASU_REF:-dev}" \
        https://github.com/LyraVoid/FinaSU.git FinaSU

        ./FinaSU/kernel/setup.sh --dir "$(pwd)/FinaSU"

        scripts/config --file out/.config --enable KSU
        scripts/config --file out/.config --enable KPROBES
        scripts/config --file out/.config --enable KALLSYMS_ALL
        scripts/config --file out/.config --enable EXT4_FS
        scripts/config --file out/.config --enable HEADERS_INSTALL
        ;;
esac

# Reconcile configuration
make -j"$(nproc --all)" \
    O=out \
    ARCH=arm64 \
    CC=clang \
    olddefconfig

if [ "$ROOT_MANAGER" != "none" ]; then
    if ! grep -q '^CONFIG_KSU=y$' out/.config; then
        echo "[ERROR] CONFIG_KSU=y was not enabled"
        exit 1
    fi
fi

# Build
build_clang() {
    make -j"$(nproc --all)" \
        O=out \
        ARCH=arm64 \
        CC=clang \
        HOSTCC=clang \
        CLANG_TRIPLE=aarch64-linux-gnu- \
        CROSS_COMPILE=aarch64-linux-android- \
        CROSS_COMPILE_ARM32=arm-linux-androideabi- \
        "$@"
}

case "$ROOT_MANAGER" in
    finasu)
        if [ -n "${KSU_EXPECTED_SIZE:-}" ] && \
           [ -n "${KSU_EXPECTED_HASH:-}" ]; then

            build_clang \
                KSU_REQUIRE_PREINIT=1 \
                KSU_EXPECTED_SIZE="$KSU_EXPECTED_SIZE" \
                KSU_EXPECTED_HASH="$KSU_EXPECTED_HASH"
        else
            echo "[WARNING] FinaSU Manager signature not supplied."
            echo "[WARNING] Kernel may compile but Manager recognition may fail."
            build_clang KSU_REQUIRE_PREINIT=1
        fi
        ;;

    *)
        build_clang
        ;;
esac

# Package kernel
FILE="out/arch/arm64/boot/Image.gz-dtb"

if [ ! -f "$FILE" ]; then
    echo "[ERROR] Kernel compilation failed"
    exit 1
fi

cp "$FILE" AnyKernel3/Image.gz-dtb

BUILD_TIME="$(date +%d%m%Y-%H%M)"
KERNEL_NAME="SunBurn-${DEVICE}-${ROOT_MANAGER}-${BUILD_TIME}"

cd AnyKernel3
zip -r9 "${KERNEL_NAME}.zip" ./*
cd ..

KERN_FINAL="$(pwd)/AnyKernel3/${KERNEL_NAME}.zip"

echo "[SUCCESS] Kernel compiled"
echo "[OUTPUT] $KERN_FINAL"

# Upload
if [ "$UPLD" = "1" ]; then
    for URL in "$UPLD_PROV" "$UPLD_PROV2"; do
        curl --connect-timeout 10 -T "$KERN_FINAL" "$URL" || true
        echo
    done
fi
