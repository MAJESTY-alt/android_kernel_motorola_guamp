#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ROOT_IMPL="${1:-}"
OUT_DIR="${2:-$ROOT_DIR/.build/out}"
ARTIFACT_DIR="${3:-$ROOT_DIR/.build/artifacts/$ROOT_IMPL}"

[[ "$ROOT_IMPL" == "SukiSU" || "$ROOT_IMPL" == "FinaSU" ]] || {
  echo "Usage: $0 <SukiSU|FinaSU> [out-dir] [artifact-dir]" >&2
  exit 2
}

BOOT_DIR="$OUT_DIR/arch/arm64/boot"
IMAGE="$BOOT_DIR/Image.gz-dtb"
DT_DIR="$BOOT_DIR/dts"

[[ -s "$IMAGE" ]] || {
  echo "Expected guamp kernel image was not produced: $IMAGE" >&2
  exit 1
}
[[ -f "$OUT_DIR/.config" ]] || {
  echo "Kernel configuration is missing: $OUT_DIR/.config" >&2
  exit 1
}
[[ -d "$DT_DIR" ]] || {
  echo "Device-tree output directory is missing: $DT_DIR" >&2
  exit 1
}

mkdir -p "$ARTIFACT_DIR/device-tree"
cp "$IMAGE" "$ARTIFACT_DIR/Image.gz-dtb"
cp "$OUT_DIR/.config" "$ARTIFACT_DIR/kernel.config"
(cd "$DT_DIR" && find . -type f \( -name '*.dtb' -o -name '*.dtbo' \) \
  -exec cp --parents '{}' "$ARTIFACT_DIR/device-tree" \;)

if ! find "$ARTIFACT_DIR/device-tree" -type f -name '*.dtb' -print -quit | grep -q .; then
  echo "No device-tree blobs were produced." >&2
  exit 1
fi

echo "Collected Image.gz-dtb, device trees, overlays (if generated), and kernel.config."
echo "No boot image or flashable package was generated: this repository has no verified guamp boot-image packaging recipe."
