#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_IMPL="${1:-}"
BUILD_VARIANT="${2:-standard}"
ARTIFACT_DIR="${3:-$ROOT_DIR/.build/artifacts/$ROOT_IMPL}"
BUILD_DIR="${BUILD_DIR:-$ROOT_DIR/.build}"
IMAGE="$ARTIFACT_DIR/Image.gz-dtb"
AK3_DIR="$BUILD_DIR/packaging/AnyKernel3"
AK3_URL="https://github.com/osm0sis/AnyKernel3.git"
AK3_COMMIT="41f04bdb4ee30a44e429c2c1131d5e8bb32b15f1"

[[ "$ROOT_IMPL" == "SukiSU" || "$ROOT_IMPL" == "FinaSU" ]] || {
  echo "Usage: $0 <SukiSU|FinaSU> [standard|debug] [artifact-dir]" >&2
  exit 2
}
[[ "$BUILD_VARIANT" == "standard" || "$BUILD_VARIANT" == "debug" ]] || {
  echo "Build variant must be standard or debug." >&2
  exit 2
}
mkdir -p "$ARTIFACT_DIR"
ARTIFACT_DIR="$(cd "$ARTIFACT_DIR" && pwd)"
[[ -s "$IMAGE" ]] || {
  echo "Expected built kernel image was not found: $IMAGE" >&2
  exit 1
}

clone_official_anykernel3() {
  local attempt
  mkdir -p "$(dirname "$AK3_DIR")"
  for attempt in 1 2 3 4; do
    rm -rf "$AK3_DIR"
    if git clone --quiet --depth=1 --single-branch --branch master \
      "$AK3_URL" "$AK3_DIR"; then
      return 0
    fi
    echo "AnyKernel3 download failed (attempt $attempt/4)." >&2
    sleep "$((attempt * 2))"
  done
  echo "Unable to download official AnyKernel3 commit $AK3_COMMIT after 4 attempts." >&2
  return 1
}

clone_official_anykernel3
[[ "$(git -C "$AK3_DIR" rev-parse HEAD)" == "$AK3_COMMIT" ]] || {
  echo "AnyKernel3 checkout does not match the pinned official commit." >&2
  exit 1
}
[[ -f "$AK3_DIR/LICENSE" && -f "$AK3_DIR/tools/ak3-core.sh" &&
   -f "$AK3_DIR/META-INF/com/google/android/update-binary" ]] || {
  echo "The official AnyKernel3 checkout is missing required packaging files." >&2
  exit 1
}

cp "$IMAGE" "$AK3_DIR/Image.gz-dtb"
cp "$ROOT_DIR/scripts/anykernel.sh" "$AK3_DIR/anykernel.sh"

ZIP_PATH="$ARTIFACT_DIR/AnyKernel3-guamp-${ROOT_IMPL}-${BUILD_VARIANT}.zip"
rm -f "$ZIP_PATH"
(
  cd "$AK3_DIR"
  zip -q -r9 "$ZIP_PATH" * -x 'README.md'
)

unzip -tqq "$ZIP_PATH"
entries="$(unzip -Z1 "$ZIP_PATH")"
for required in \
  Image.gz-dtb \
  anykernel.sh \
  LICENSE \
  tools/ak3-core.sh \
  META-INF/com/google/android/update-binary; do
  if ! grep -Fxq "$required" <<<"$entries"; then
    echo "AnyKernel3 ZIP is missing required entry: $required" >&2
    exit 1
  fi
done
installer="$(unzip -p "$ZIP_PATH" anykernel.sh)"
for required in \
  'do.devicecheck=1' \
  'device.name1=guamp' \
  'BLOCK=boot;' \
  'IS_SLOT_DEVICE=auto;' \
  'dump_boot;' \
  'write_boot;'; do
  if ! grep -Fq "$required" <<<"$installer"; then
    echo "AnyKernel3 installer is missing required guamp behavior: $required" >&2
    exit 1
  fi
done
if grep -q '^\.git/' <<<"$entries"; then
  echo "AnyKernel3 ZIP unexpectedly contains Git metadata." >&2
  exit 1
fi

echo "Validated AnyKernel3 ZIP: $ZIP_PATH"
