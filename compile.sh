
#!/usr/bin/env bash
set -Eeuo pipefail

DEVICE="${1:-guamp}"
ROOT_MANAGER="${ROOT_MANAGER:-none}"

# Validate selections
case "$DEVICE" in
    guamp|cebu) ;;
    *)
        echo "[ERROR] Unsupported device: $DEVICE"
        exit 1
        ;;
esac

case "$ROOT_MANAGER" in
    none|sukisu-nova|finasu) ;;
    *)
        echo "[ERROR] Unsupported root manager: $ROOT_MANAGER"
        exit 1
        ;;
esac

ROOT_DIR="$(pwd)"
OUT_DIR="$ROOT_DIR/out"

echo "======================================"
echo " SunBurn Kernel Builder"
echo " Device:       $DEVICE"
echo " Root manager: $ROOT_MANAGER"
echo "======================================"

# Install build dependencies
sudo apt-get update
sudo apt-get install -y \
    bc bison build-essential ccache curl flex \
    git libssl-dev libelf-dev lz4 make \
    python3 zip unzip

# Toolchains
mkdir -p clang

if [ ! -x clang/bin/clang ]; then
    curl -L --fail \
      https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android11-release/clang-r383902.tar.gz \
      -o clang.tar.gz

    tar -xzf clang.tar.gz -C clang
    rm clang.tar.gz
fi

if [ ! -d binutils ]; then
    git clone --depth=1 -b android11-release \
      https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9 \
      binutils
fi

if [ ! -d binutils-32 ]; then
    git clone --depth=1 -b android11-release \
      https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.9 \
      binutils-32
fi

export PATH="$ROOT_DIR/clang/bin:$ROOT_DIR/binutils/bin:$ROOT_DIR/binutils-32/bin:$PATH"

# AnyKernel3
if [ ! -d AnyKernel3 ]; then
    git clone --depth=1 -b "sunburn-$DEVICE" \
      https://github.com/100Daisy/AnyKernel3
fi

# Clean previous build output
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

# --------------------------------------------------
# ROOT MANAGER INTEGRATION
# --------------------------------------------------

setup_root_manager() {
    echo "[ROOT] Selected: $ROOT_MANAGER"

    case "$ROOT_MANAGER" in

        none)
            echo "[ROOT] Building without built-in root."
            ;;

        sukisu-nova)
            echo "[ROOT] Integrating SukiSU Nova..."

            curl -L --fail \
              https://raw.githubusercontent.com/SukiSU-Nova/SukiSU-Nova/main/kernel/setup.sh \
              -o /tmp/sukisu-setup.sh

            chmod +x /tmp/sukisu-setup.sh

            # The upstream setup script handles its own source checkout
            sh /tmp/sukisu-setup.sh

            ;;

        finasu)
            echo "[ROOT] Integrating FinaSU..."

            git clone --depth=1 -b dev \
              https://github.com/LyraVoid/FinaSU.git \
              "$ROOT_DIR/FinaSU"

            sh "$ROOT_DIR/FinaSU/kernel/setup.sh" \
              --dir "$ROOT_DIR/FinaSU"

            ;;
    esac
}

# --------------------------------------------------
# CONFIGURATION
# --------------------------------------------------

echo "[CONFIG] Loading vendor/sunburn-${DEVICE}_defconfig"

make "vendor/sunburn-${DEVICE}_defconfig" \
    ARCH=arm64 \
    O="$OUT_DIR" \
    CC=clang

setup_root_manager

if [ "$ROOT_MANAGER" != "none" ]; then
    CONFIG_TOOL="$ROOT_DIR/scripts/config"

    if [ ! -x "$CONFIG_TOOL" ]; then
        echo "[ERROR] scripts/config is missing or not executable."
        exit 1
    fi

    echo "[CONFIG] Enabling built-in root options..."

    "$CONFIG_TOOL" --file "$OUT_DIR/.config" --enable KSU
    "$CONFIG_TOOL" --file "$OUT_DIR/.config" --enable KPROBES
    "$CONFIG_TOOL" --file "$OUT_DIR/.config" --enable KALLSYMS_ALL
    "$CONFIG_TOOL" --file "$OUT_DIR/.config" --enable EXT4_FS

    # FinaSU's documented built-in requirements
    if [ "$ROOT_MANAGER" = "finasu" ]; then
        "$CONFIG_TOOL" --file "$OUT_DIR/.config" --enable HEADERS_INSTALL
    fi

    make olddefconfig \
        ARCH=arm64 \
        O="$OUT_DIR" \
        CC=clang

    if ! grep -q '^CONFIG_KSU=y' "$OUT_DIR/.config"; then
        echo "[ERROR] CONFIG_KSU=y was not accepted by Kconfig."
        echo "[ERROR] Root integration cannot continue."
        exit 1
    fi

    echo "[CONFIG] Built-in root configuration verified."
fi

# --------------------------------------------------
# BUILD
# --------------------------------------------------

build_clang() {
    make -j"$(nproc --all)" \
        O="$OUT_DIR" \
        ARCH=arm64 \
        CC=clang \
        HOSTCC=clang \
        CLANG_TRIPLE=aarch64-linux-gnu- \
        CROSS_COMPILE=aarch64-linux-android- \
        CROSS_COMPILE_ARM32=arm-linux-androideabi-
}

echo "======================================"
echo " Starting kernel compilation"
echo "======================================"

build_clang

# --------------------------------------------------
# PACKAGE
# --------------------------------------------------

KERNEL_IMAGE="$OUT_DIR/arch/arm64/boot/Image.gz-dtb"

if [ ! -f "$KERNEL_IMAGE" ]; then
    echo "[ERROR] Kernel image was not generated."
    exit 1
fi

echo "[PACKAGE] Preparing AnyKernel3..."

rm -f AnyKernel3/Image.gz-dtb
cp "$KERNEL_IMAGE" AnyKernel3/Image.gz-dtb

rm -f AnyKernel3/*.zip

BUILD_TIME="$(date +"%d%m%Y-%H%M")"
KERNEL_NAME="SunBurn-${DEVICE}-${ROOT_MANAGER}-${BUILD_TIME}"

(
    cd AnyKernel3
    zip -r9 "${KERNEL_NAME}.zip" ./*
)

FINAL_ZIP="$ROOT_DIR/AnyKernel3/${KERNEL_NAME}.zip"

echo "======================================"
echo " BUILD SUCCESS"
echo "======================================"
echo "Device:       $DEVICE"
echo "Root manager: $ROOT_MANAGER"
echo "Output:       $FINAL_ZIP"
