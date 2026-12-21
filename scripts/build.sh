#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_IMPL="${1:-}"
BUILD_VARIANT="${2:-standard}"
BUILD_OUTPUT="${3:-AnyKernel3}"
CONFIG_ONLY="${CONFIG_ONLY:-0}"
if [[ "$ROOT_IMPL" == "SukiSU Ultra" ]]; then
  ROOT_IMPL="SukiSU"
fi
BUILD_VARIANT="${BUILD_VARIANT,,}"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/.build}"
OUT_DIR="${OUT_DIR:-$BUILD_DIR/out}"
ARTIFACT_DIR="$BUILD_DIR/artifacts/$ROOT_IMPL"
TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-$ROOT_DIR/.toolchains}"
JOBS="${JOBS:-$(nproc)}"
export BUILD_DIR OUT_DIR TOOLCHAIN_DIR

usage() {
  echo "Usage: $0 <SukiSU Ultra|FinaSU> [standard|debug] [Kernel only|AnyKernel3|boot.img|Both]" >&2
  exit 2
}

[[ "$ROOT_IMPL" == "SukiSU" || "$ROOT_IMPL" == "FinaSU" ]] || usage
[[ "$BUILD_VARIANT" == "standard" || "$BUILD_VARIANT" == "debug" ]] || usage
[[ "$BUILD_OUTPUT" == "Kernel only" || "$BUILD_OUTPUT" == "AnyKernel3" ||
   "$BUILD_OUTPUT" == "boot.img" || "$BUILD_OUTPUT" == "Both" ]] || usage
[[ "$JOBS" =~ ^[1-9][0-9]*$ ]] || {
  echo "JOBS must be a positive integer." >&2
  exit 2
}

mkdir -p "$ARTIFACT_DIR" "$OUT_DIR"
LOG_FILE="$ARTIFACT_DIR/build.log"
: > "$LOG_FILE"
rm -f "$ARTIFACT_DIR"/AnyKernel3-*.zip "$ARTIFACT_DIR/boot.img"
exec > >(tee "$LOG_FILE") 2>&1

if [[ "$BUILD_OUTPUT" == "boot.img" || "$BUILD_OUTPUT" == "Both" ]]; then
  echo "ERROR: boot.img output is disabled. No inspected stock guamp boot.img and verified repacking metadata are available; refusing to guess header, partition, ramdisk, or DTB settings." >&2
  exit 1
fi

integration_attempted=0
cleanup_on_exit() {
  local status=$?
  trap - EXIT
  if (( integration_attempted )); then
    if ! bash "$ROOT_DIR/scripts/configure-kernel.sh" --cleanup "$ROOT_IMPL"; then
      echo "ERROR: failed to remove temporary $ROOT_IMPL kernel integration." >&2
      status=1
    fi
  fi
  exit "$status"

if [[ "$CONFIG_ONLY" == "1" ]]; then
  [[ -s "$ARTIFACT_DIR/kernel.config" ]] || {
    echo "ERROR: kernel.config was not generated." >&2
    exit 1
  }

  echo "=========================================="
  echo "CONFIGURATION GENERATION SUCCESSFUL"
  echo "Configuration: $ARTIFACT_DIR/kernel.config"
  echo "Kernel compilation skipped."
  echo "=========================================="
  exit 0
fi

}
trap cleanup_on_exit EXIT

echo "Building guamp Linux 4.19 kernel: root=$ROOT_IMPL variant=$BUILD_VARIANT"
bash "$ROOT_DIR/scripts/configure-kernel.sh" --preflight "$ROOT_IMPL" "$BUILD_VARIANT"

if [[ "$CONFIG_ONLY" == "1" ]]; then
  bash "$ROOT_DIR/scripts/setup-toolchain.sh" clang-only
else
  bash "$ROOT_DIR/scripts/setup-toolchain.sh"
fi

export PATH="$TOOLCHAIN_DIR/clang/bin:$TOOLCHAIN_DIR/binutils/bin:$TOOLCHAIN_DIR/binutils-32/bin:$PATH"

integration_attempted=1
bash "$ROOT_DIR/scripts/configure-kernel.sh" "$ROOT_IMPL" "$BUILD_VARIANT"

# These certificate digests come from the pinned official manager APK releases.
case "$ROOT_IMPL" in
  SukiSU)
    manager_args=(
      KSU_PACKAGE_NAME=com.sukisu.nova
      KSU_EXPECTED_SIZE=0x108
      KSU_EXPECTED_HASH=889b2dc4f36374d25f5bf2389dc98154e532c511b5a268f5334bbf5fe95e231b
    )
    ;;
  FinaSU)
    manager_args=(
      KSU_EXPECTED_SIZE=0x108
      KSU_EXPECTED_HASH=f068a1782cc5b58b2c8f2c5810569ed65f507ec43fdf52ca0492dedd122e6ec5
    )
    ;;
esac

make -C "$ROOT_DIR" O="$OUT_DIR" ARCH=arm64 \
  CC=clang HOSTCC=clang \
  CLANG_TRIPLE=aarch64-linux-gnu- \
  CROSS_COMPILE=aarch64-linux-android- \
  CROSS_COMPILE_ARM32=arm-linux-androideabi- \
  KSU_REQUIRE_PREINIT=1 \
  "${manager_args[@]}" \
  -j"$JOBS" Image.gz-dtb

bash "$ROOT_DIR/scripts/package-kernel.sh" "$ROOT_IMPL" "$OUT_DIR" "$ARTIFACT_DIR"
if [[ "$BUILD_OUTPUT" == "AnyKernel3" ]]; then
  bash "$ROOT_DIR/scripts/package-anykernel3.sh" "$ROOT_IMPL" "$BUILD_VARIANT" "$ARTIFACT_DIR"
fi
echo "Build completed. Outputs and build log: $ARTIFACT_DIR"
