#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLCHAIN_DIR="${TOOLCHAIN_DIR:-$ROOT_DIR/.toolchains}"
CLANG_DIR="$TOOLCHAIN_DIR/clang"
ARM64_GCC_DIR="$TOOLCHAIN_DIR/binutils"
ARM32_GCC_DIR="$TOOLCHAIN_DIR/binutils-32"
CLANG_ARCHIVE="$TOOLCHAIN_DIR/clang-r383902.tar.gz"
ARM64_GCC_URL="https://github.com/LineageOS/android_prebuilts_gcc_linux-x86_aarch64_aarch64-linux-android-4.9.git"
ARM32_GCC_URL="https://github.com/LineageOS/android_prebuilts_gcc_linux-x86_arm_arm-linux-androideabi-4.9.git"
GCC_REF="lineage-19.1"

mkdir -p "$TOOLCHAIN_DIR"

clone_with_retries() {
  local url="$1"
  local ref="$2"
  local destination="$3"
  local attempt

  for attempt in 1 2 3 4; do
    rm -rf "$destination"
    if git clone --depth=1 --single-branch --branch "$ref" "$url" "$destination"; then
      return 0
    fi
    echo "Toolchain clone failed (attempt $attempt/4): $url#$ref" >&2
    sleep "$((attempt * 2))"
  done

  echo "Unable to download toolchain from $url#$ref after 4 attempts." >&2
  return 1
}

if [[ ! -x "$CLANG_DIR/bin/clang" ]]; then
  rm -rf "$CLANG_DIR"
  mkdir -p "$CLANG_DIR"
  curl --fail --location --retry 5 --retry-all-errors --retry-delay 2 \
    --connect-timeout 30 \
    'https://android.googlesource.com/platform/prebuilts/clang/host/linux-x86/+archive/refs/heads/android11-release/clang-r383902.tar.gz' \
    --output "$CLANG_ARCHIVE"
  tar -xzf "$CLANG_ARCHIVE" -C "$CLANG_DIR"
fi

if [[ "${1:-}" == "clang-only" ]]; then
  export PATH="$CLANG_DIR/bin:$PATH"

  for compiler in clang readelf; do
    if ! command -v "$compiler" >/dev/null 2>&1; then
      echo "Required Clang-only executable is missing: $compiler" >&2
      exit 1
    fi
  done

  clang --version
  echo "Clang-only toolchain setup complete."
  exit 0
fi

if [[ ! -x "$ARM64_GCC_DIR/bin/aarch64-linux-android-gcc" ]]; then
  clone_with_retries "$ARM64_GCC_URL" "$GCC_REF" "$ARM64_GCC_DIR"
fi

if [[ ! -x "$ARM32_GCC_DIR/bin/arm-linux-androideabi-gcc" ]]; then
  clone_with_retries "$ARM32_GCC_URL" "$GCC_REF" "$ARM32_GCC_DIR"
fi

export PATH="$CLANG_DIR/bin:$ARM64_GCC_DIR/bin:$ARM32_GCC_DIR/bin:$PATH"

for compiler in clang aarch64-linux-android-gcc arm-linux-androideabi-gcc readelf; do
  if ! command -v "$compiler" >/dev/null 2>&1; then
    echo "Required toolchain executable is missing after setup: $compiler" >&2
    exit 1
  fi
done

if [[ ! -x /usr/bin/python ]]; then
  echo "Android GCC 4.9 compiler launchers require /usr/bin/python; install python-is-python3." >&2
  exit 1
fi

clang --version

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
clang_header="$(readelf -h "$probe_object")"
if [[ "$clang_header" != *"Machine:"*"AArch64"* ]]; then
  rm -f "$probe_object"
  echo "Clang did not produce an AArch64 object." >&2
  exit 1
fi
rm -f "$probe_object"

probe_source="$TOOLCHAIN_DIR/.gcc-architecture-probe.c"
printf 'int guamp_architecture_probe(void) { return 0; }\n' > "$probe_source"
for target in arm64 arm32; do
  case "$target" in
    arm64)
      compiler=aarch64-linux-android-gcc
      object="$TOOLCHAIN_DIR/.gcc-aarch64-probe.o"
      expected_machine=AArch64
      ;;
    arm32)
      compiler=arm-linux-androideabi-gcc
      object="$TOOLCHAIN_DIR/.gcc-arm32-probe.o"
      expected_machine=ARM
      ;;
  esac
  "$compiler" -c "$probe_source" -o "$object"
  gcc_header="$(readelf -h "$object")"
  if [[ "$gcc_header" != *"Machine:"*"$expected_machine"* ]]; then
    rm -f "$probe_source" "$object"
    echo "$compiler did not produce an $expected_machine object." >&2
    exit 1
  fi
  rm -f "$object"
done
rm -f "$probe_source"

echo "Verified ARM64 compiler target: $arm64_target"
echo "Verified ARM32 compiler target: $arm32_target"
echo "Verified Clang AArch64 code generation."
