#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/.build}"
OUT_DIR="${OUT_DIR:-$BUILD_DIR/out}"
SUKISU_REF="v3.0.0"
SUKISU_COMMIT="c60f21b9e00e35e898f8d21e0612465b76b9beec"
FINASU_REF="v2.1.0"
FINASU_COMMIT="4a9b5d6a775c29c727e282f2fea658879f93d964"
MARKER_BEGIN="# GUAMP-AUTO-ROOT-INTEGRATION-BEGIN"
MARKER_END="# GUAMP-AUTO-ROOT-INTEGRATION-END"

usage() {
  echo "Usage: $0 [--preflight|--cleanup] <SukiSU|FinaSU> [standard|debug]" >&2
  exit 2
}

MODE="configure"
if [[ "${1:-}" == "--preflight" || "${1:-}" == "--cleanup" ]]; then
  MODE="${1#--}"
  shift
fi
ROOT_IMPL="${1:-}"
BUILD_VARIANT="${2:-standard}"
[[ "$ROOT_IMPL" == "SukiSU" || "$ROOT_IMPL" == "FinaSU" ]] || usage
[[ "$BUILD_VARIANT" == "standard" || "$BUILD_VARIANT" == "debug" ]] || usage

DRIVER_DIR="$ROOT_DIR/drivers"
DRIVER_MAKEFILE="$DRIVER_DIR/Makefile"
DRIVER_KCONFIG="$DRIVER_DIR/Kconfig"
KERNELSU_LINK="$DRIVER_DIR/kernelsu"
SOURCE_DIR="$BUILD_DIR/root-source/$ROOT_IMPL"

cleanup_sukisu() {
  for file in "$DRIVER_MAKEFILE" "$DRIVER_KCONFIG"; do
    if grep -Fq "$MARKER_BEGIN" "$file"; then
      sed -i "/^${MARKER_BEGIN}\$/,/^${MARKER_END}\$/d" "$file"
    fi
  done
  if [[ -L "$KERNELSU_LINK" ]] &&
     [[ "$(readlink "$KERNELSU_LINK")" == "$(realpath --relative-to="$DRIVER_DIR" "$SOURCE_DIR/kernel")" ]]; then
    rm "$KERNELSU_LINK"
  fi
}

cleanup_finasu() {
  local state_dir="$BUILD_DIR/root-integration-state/FinaSU"
  local status=0
  if [[ -x "$SOURCE_DIR/kernel/setup.sh" ]]; then
    (cd "$ROOT_DIR" && FINASU_KEEP_SOURCE=1 "$SOURCE_DIR/kernel/setup.sh" --cleanup) || status=$?
  fi
  if [[ -f "$state_dir/drivers-Makefile" ]]; then
    cp -p "$state_dir/drivers-Makefile" "$DRIVER_MAKEFILE" || status=$?
  fi
  if [[ -f "$state_dir/drivers-Kconfig" ]]; then
    cp -p "$state_dir/drivers-Kconfig" "$DRIVER_KCONFIG" || status=$?
  fi
  if (( status == 0 )) && [[ -d "$state_dir" ]]; then
    rm -f "$state_dir/drivers-Makefile" "$state_dir/drivers-Kconfig"
    rmdir "$state_dir"
  fi
  return "$status"
}

cleanup() {
  case "$ROOT_IMPL" in
    SukiSU) cleanup_sukisu ;;
    FinaSU) cleanup_finasu ;;
  esac
}

preflight() {
  [[ -d "$DRIVER_DIR" && -f "$DRIVER_MAKEFILE" && -f "$DRIVER_KCONFIG" ]] || {
    echo "Expected kernel drivers/ Kconfig and Makefile were not found." >&2
    return 1
  }
  if [[ -e "$KERNELSU_LINK" || -L "$KERNELSU_LINK" ]] ||
     grep -q 'kernelsu' "$DRIVER_MAKEFILE" "$DRIVER_KCONFIG"; then
    echo "Existing drivers/kernelsu integration detected; refusing to overwrite it." >&2
    return 1
  fi
}

if [[ "$MODE" == "preflight" ]]; then
  preflight
  exit
fi
if [[ "$MODE" == "cleanup" ]]; then
  cleanup
  exit
fi

preflight
mkdir -p "$BUILD_DIR" "$OUT_DIR"
mkdir -p "$(dirname "$SOURCE_DIR")"

case "$ROOT_IMPL" in
  SukiSU)
    if [[ ! -d "$SOURCE_DIR/.git" ]]; then
      git clone --filter=blob:none https://github.com/SukiSU-Nova/SukiSU-Nova.git "$SOURCE_DIR"
    fi
    git -C "$SOURCE_DIR" fetch --depth=1 origin "refs/tags/$SUKISU_REF"
    git -C "$SOURCE_DIR" checkout --detach "$SUKISU_COMMIT"
    [[ "$(git -C "$SOURCE_DIR" rev-parse HEAD)" == "$SUKISU_COMMIT" ]] || {
      echo "SukiSU $SUKISU_REF does not match the pinned commit." >&2
      exit 1
    }
    [[ -f "$SOURCE_DIR/kernel/Kconfig" && -f "$SOURCE_DIR/kernel/Makefile" ]] || {
      echo "Pinned SukiSU source does not contain its kernel integration files." >&2
      exit 1
    }
    ln -s "$(realpath --relative-to="$DRIVER_DIR" "$SOURCE_DIR/kernel")" "$KERNELSU_LINK"
    printf '%s\nobj-$(CONFIG_KSU) += kernelsu/\n%s\n' "$MARKER_BEGIN" "$MARKER_END" >> "$DRIVER_MAKEFILE"
    printf '%s\nsource "drivers/kernelsu/Kconfig"\n%s\n' "$MARKER_BEGIN" "$MARKER_END" >> "$DRIVER_KCONFIG"
    ;;
  FinaSU)
    if [[ ! -d "$SOURCE_DIR/.git" ]]; then
      git clone --filter=blob:none https://github.com/LyraVoid/FinaSU.git "$SOURCE_DIR"
    fi
    git -C "$SOURCE_DIR" fetch --depth=1 origin "refs/tags/$FINASU_REF"
    git -C "$SOURCE_DIR" checkout --detach "$FINASU_COMMIT"
    [[ "$(git -C "$SOURCE_DIR" rev-parse HEAD)" == "$FINASU_COMMIT" ]] || {
      echo "FinaSU $FINASU_REF does not match the pinned commit." >&2
      exit 1
    }
    state_dir="$BUILD_DIR/root-integration-state/FinaSU"
    if [[ -e "$state_dir" ]]; then
      echo "Stale FinaSU integration state exists at $state_dir; refusing to overwrite it." >&2
      exit 1
    fi
    mkdir -p "$state_dir"
    cp -p "$DRIVER_MAKEFILE" "$state_dir/drivers-Makefile"
    cp -p "$DRIVER_KCONFIG" "$state_dir/drivers-Kconfig"
    FINASU_KEEP_SOURCE=1 FINASU_DIR="$SOURCE_DIR" \
      "$SOURCE_DIR/kernel/setup.sh" "$FINASU_COMMIT"
    ;;
esac

make -C "$ROOT_DIR" O="$OUT_DIR" ARCH=arm64 CC=clang HOSTCC=clang vendor/guamp_defconfig

CONFIG_TOOL="$ROOT_DIR/scripts/config"
"$CONFIG_TOOL" --file "$OUT_DIR/.config" --enable KSU
"$CONFIG_TOOL" --file "$OUT_DIR/.config" --enable KPROBES
"$CONFIG_TOOL" --file "$OUT_DIR/.config" --enable KALLSYMS
"$CONFIG_TOOL" --file "$OUT_DIR/.config" --enable KALLSYMS_ALL
"$CONFIG_TOOL" --file "$OUT_DIR/.config" --enable EXT4_FS

if [[ "$BUILD_VARIANT" == "debug" ]]; then
  "$CONFIG_TOOL" --file "$OUT_DIR/.config" --enable KSU_DEBUG
else
  "$CONFIG_TOOL" --file "$OUT_DIR/.config" --disable KSU_DEBUG
fi

if [[ "$ROOT_IMPL" == "SukiSU" ]]; then
  "$CONFIG_TOOL" --file "$OUT_DIR/.config" --disable KPM
else
  "$CONFIG_TOOL" --file "$OUT_DIR/.config" --disable KSU_SUSFS
  "$CONFIG_TOOL" --file "$OUT_DIR/.config" --disable KSU_HOOK_SUSFS_INLINE
fi

make -C "$ROOT_DIR" O="$OUT_DIR" ARCH=arm64 CC=clang HOSTCC=clang olddefconfig
# The aggregate target also enters techpack, whose headers use Android checkout-layout symlinks.
# The root preinit runner only consumes generic and ARM64 UAPI headers.
make -C "$ROOT_DIR" O="$OUT_DIR" ARCH=arm64 CC=clang HOSTCC=clang __headers
UNIFDEF_LINK="$ROOT_DIR/scripts/unifdef"
if [[ -e "$UNIFDEF_LINK" || -L "$UNIFDEF_LINK" ]]; then
  echo "Refusing to overwrite existing $UNIFDEF_LINK." >&2
  exit 1
fi
ln -s "$OUT_DIR/scripts/unifdef" "$UNIFDEF_LINK"
cleanup_unifdef_link() {
  rm -f "$UNIFDEF_LINK"
}
trap cleanup_unifdef_link EXIT
for header_dir in include/uapi arch/arm64/include/uapi; do
  make -C "$ROOT_DIR" O="$OUT_DIR" ARCH=arm64 CC=clang HOSTCC=clang \
    -f "$ROOT_DIR/scripts/Makefile.headersinst" \
    "srctree=$ROOT_DIR" "objtree=$OUT_DIR" SRCARCH=arm64 \
    "INSTALL_HDR_PATH=$OUT_DIR/usr" "obj=$header_dir" dst=include
done
rm "$UNIFDEF_LINK"
trap - EXIT

require_config() {
  local symbol="$1"
  grep -Fxq "CONFIG_${symbol}=y" "$OUT_DIR/.config" || {
    echo "Required configuration CONFIG_${symbol}=y is unavailable after olddefconfig." >&2
    exit 1
  }
}

require_config KSU
require_config KPROBES
require_config KALLSYMS
require_config KALLSYMS_ALL
require_config EXT4_FS
grep -Fxq 'CONFIG_BUILD_ARM64_APPENDED_DTB_IMAGE=y' "$OUT_DIR/.config" || {
  echo "guamp_defconfig must produce the appended-DTB Image.gz-dtb format." >&2
  exit 1
}
grep -Fxq 'CONFIG_BUILD_ARM64_DT_OVERLAY=y' "$OUT_DIR/.config" || {
  echo "guamp_defconfig must retain device-tree overlay support." >&2
  exit 1
}

if [[ "$ROOT_IMPL" == "FinaSU" ]]; then
  require_config KSU_HOOK_TRACEPOINT
  if grep -Fxq 'CONFIG_KSU_SUSFS=y' "$OUT_DIR/.config" ||
     grep -Fxq 'CONFIG_KSU_HOOK_SUSFS_INLINE=y' "$OUT_DIR/.config"; then
    echo "FinaSU SUSFS options require kernel patches not applied by this build." >&2
    exit 1
  fi
fi
if [[ "$ROOT_IMPL" == "SukiSU" ]] && grep -Fxq 'CONFIG_KPM=y' "$OUT_DIR/.config"; then
  echo "SukiSU KPM was unexpectedly enabled." >&2
  exit 1
fi

if [[ "$BUILD_VARIANT" == "debug" ]]; then
  require_config KSU_DEBUG
elif grep -Fxq 'CONFIG_KSU_DEBUG=y' "$OUT_DIR/.config"; then
  echo "CONFIG_KSU_DEBUG must be disabled for the standard variant." >&2
  exit 1
fi

[[ -f "$OUT_DIR/usr/include/linux/unistd.h" ]] || {
  echo "Target UAPI headers were not installed; refusing a build without preinit." >&2
  exit 1
}

mkdir -p "$BUILD_DIR/artifacts/$ROOT_IMPL"
cp "$OUT_DIR/.config" "$BUILD_DIR/artifacts/$ROOT_IMPL/kernel.config"
echo "Configured guamp_defconfig for $ROOT_IMPL ($BUILD_VARIANT)."
