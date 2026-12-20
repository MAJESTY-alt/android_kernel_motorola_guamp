#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-$ROOT_DIR/.toolchains}"
CLANG_DIR="$TOOLCHAIN_DIR/clang"
ARM64_GCC_DIR="$TOOLCHAIN_DIR/binutils"
ARM32_GCC_DIR="$TOOLCHAIN_DIR/binutils-32"
CLANG_ARCHIVE="$TOOLCHAIN_DIR/clang-r383902.tar.gz"

mkdir -p "$TOOLCHAIN_DIR"

if [[ ! -x "$CLANG_DIR/bin/clang" ]]; then
  rm -rf "$CLANG_DIR"
  mkdir -p "$CLANG_DIR"
  curl --fail --location --retry 3 \
    'https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android11-release/clang-r383902.tar.gz' \
    --output "$CLANG_ARCHIVE"
  tar -xzf "$CLANG_ARCHIVE" -C "$CLANG_DIR"
fi

if [[ ! -x "$ARM64_GCC_DIR/bin/aarch64-linux-android-gcc" ]]; then
  rm -rf "$ARM64_GCC_DIR"
  git clone --depth=1 --single-branch --branch android11-release \
    https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/aarch64/aarch64-linux-android-4.9 \
    "$ARM64_GCC_DIR"
fi

if [[ ! -x "$ARM32_GCC_DIR/bin/arm-linux-androideabi-gcc" ]]; then
  rm -rf "$ARM32_GCC_DIR"
  git clone --depth=1 --single-branch --branch android11-release \
    https://android.googlesource.com/platform/prebuilts/gcc/linux-x86/arm/arm-linux-androideabi-4.9 \
    "$ARM32_GCC_DIR"
fi

export PATH="$CLANG_DIR/bin:$ARM64_GCC_DIR/bin:$ARM32_GCC_DIR/bin:$PATH"

command -v clang >/dev/null
command -v aarch64-linux-android-gcc >/dev/null
command -v arm-linux-androideabi-gcc >/dev/null
clang --version | head -n 1

arm64_target="$(aarch64-linux-android-gcc -dumpmachine)"
arm32_target="$(arm-linux-androideabi-gcc -dumpmachine)"
[[ "$arm64_target" == aarch64-linux-android* ]] || {
  echo "Unexpected ARM64 compiler target: $arm64_target" >&2
  exit 1
}
[[ "$arm32_target" == arm-linux-androideabi* ]] || {
  echo "Unexpected ARM32 compiler target: $arm32_target" >&2
  exit 1
}

probe_object="$TOOLCHAIN_DIR/.clang-aarch64-probe.o"
printf 'int guamp_aarch64_probe(void) { return 0; }\n' |
  clang --target=aarch64-linux-gnu -x c -c -o "$probe_object" -
if ! aarch64-linux-android-readelf -h "$probe_object" | grep -q 'Machine:.*AArch64'; then
  rm -f "$probe_object"
  echo "Clang did not produce an AArch64 object." >&2
  exit 1
fi
rm -f "$probe_object"

echo "Verified ARM64 compiler target: $arm64_target"
echo "Verified ARM32 compiler target: $arm32_target"
echo "Verified Clang AArch64 code generation."
