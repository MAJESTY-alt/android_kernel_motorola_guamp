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

apply_linux_419_compatibility() {
  local init_source="$SOURCE_DIR/kernel/core/init.c"

  [[ -f "$init_source" ]] || {
    echo "Expected $ROOT_IMPL kernel source file is missing: $init_source" >&2
    return 1
  }
  python3 - "$init_source" <<'PY'
from pathlib import Path
import sys

source_path = Path(sys.argv[1])
source = source_path.read_text()
marker = "GUAMP-LINUX-419"
import_line = "MODULE_IMPORT_NS(VFS_internal_I_am_really_a_filesystem_and_am_NOT_a_driver);\n"
if marker not in source and "MODULE_IMPORT_NS(" in source:
    if source.count(import_line) != 1:
        raise SystemExit(f"Unrecognized module namespace imports in {source_path}")
    guarded_line = (
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 4, 0) /* GUAMP-LINUX-419 */\n"
        + import_line
        + "#endif\n"
    )
    source = source.replace(import_line, guarded_line, 1)
    source_path.write_text(source)
    print("Applied Linux 4.19 compatibility guard to module namespace imports.")

sucompat_path = source_path.parent.parent / "feature" / "sucompat.c"
if not sucompat_path.is_file():
    raise SystemExit(f"Expected {sucompat_path} to apply Linux 4.19 compatibility.")
sucompat = sucompat_path.read_text()
pgtable_include = "#include <linux/pgtable.h>\n"
pgtable_marker = "GUAMP-LINUX-419-PGTABLE"
if pgtable_include in sucompat and pgtable_marker not in sucompat:
    guarded_include = (
        "#include <linux/version.h>\n"
        "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 4, 0) "
        "/* GUAMP-LINUX-419-PGTABLE */\n"
        + pgtable_include
        + "#endif\n"
    )
    sucompat_path.write_text(sucompat.replace(pgtable_include, guarded_include, 1))
    print("Applied Linux 4.19 compatibility guard to the pgtable header include.")

file_wrapper_path = source_path.parent.parent / "infra" / "file_wrapper.c"
if file_wrapper_path.is_file():
    wrapper = file_wrapper_path.read_text()
    if "GUAMP-LINUX-419-IOPOLL" not in wrapper:
        iopoll_start = "#if LINUX_VERSION_CODE >= KERNEL_VERSION(6, 1, 0)\n"
        iopoll_end = (
            "#endif\n\n"
            "#if LINUX_VERSION_CODE < KERNEL_VERSION(6, 6, 0)\n"
            "static int ksu_wrapper_iterate"
        )
        if wrapper.count(iopoll_start) != 1 or wrapper.count(iopoll_end) != 1:
            raise SystemExit(f"Unrecognized iopoll compatibility block in {file_wrapper_path}")
        wrapper = wrapper.replace(
            iopoll_start,
            "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 4, 0) "
            "/* GUAMP-LINUX-419-IOPOLL */\n" + iopoll_start,
            1,
        )
        wrapper = wrapper.replace(
            iopoll_end,
            "#endif\n#endif /* GUAMP-LINUX-419-IOPOLL */\n\n"
            "#if LINUX_VERSION_CODE < KERNEL_VERSION(6, 6, 0)\n"
            "static int ksu_wrapper_iterate",
            1,
        )

    iopoll_assignment = "    p->ops.iopoll = fp->f_op->iopoll ? ksu_wrapper_iopoll : NULL;\n"
    if "GUAMP-LINUX-419-IOPOLL-ASSIGNMENT" not in wrapper:
        if wrapper.count(iopoll_assignment) != 1:
            raise SystemExit(f"Unrecognized iopoll assignment in {file_wrapper_path}")
        wrapper = wrapper.replace(
            iopoll_assignment,
            "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 4, 0) "
            "/* GUAMP-LINUX-419-IOPOLL-ASSIGNMENT */\n"
            + iopoll_assignment
            + "#endif\n",
            1,
        )

    if "GUAMP-LINUX-419-REMAP" not in wrapper:
        remap_start = "// no REMAP_FILE_DEDUP: use file_in\n"
        remap_end = "static int ksu_wrapper_fadvise("
        if wrapper.count(remap_start) != 1 or wrapper.count(remap_end) != 1:
            raise SystemExit(f"Unrecognized remap_file_range block in {file_wrapper_path}")
        wrapper = wrapper.replace(
            remap_start,
            "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 4, 0) "
            "/* GUAMP-LINUX-419-REMAP */\n" + remap_start,
            1,
        )
        wrapper = wrapper.replace(
            remap_end,
            "#endif /* GUAMP-LINUX-419-REMAP */\n\n" + remap_end,
            1,
        )

    remap_assignment = (
        "    p->ops.remap_file_range = fp->f_op->remap_file_range ? "
        "ksu_wrapper_remap_file_range : NULL;\n"
    )
    if "GUAMP-LINUX-419-REMAP-ASSIGNMENT" not in wrapper:
        if wrapper.count(remap_assignment) != 1:
            raise SystemExit(f"Unrecognized remap_file_range assignment in {file_wrapper_path}")
        wrapper = wrapper.replace(
            remap_assignment,
            "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 4, 0) "
            "/* GUAMP-LINUX-419-REMAP-ASSIGNMENT */\n"
            + remap_assignment
            + "#endif\n",
            1,
        )

    qname_declaration = "    const struct qstr qname = QSTR_INIT(name, strlen(name));\n    int error;\n"
    if "GUAMP-LINUX-419-ANON-SECURITY" not in wrapper:
        if wrapper.count(qname_declaration) != 1:
            raise SystemExit(f"Unrecognized anon inode security declarations in {file_wrapper_path}")
        wrapper = wrapper.replace(
            qname_declaration,
            "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 12, 0) "
            "/* GUAMP-LINUX-419-ANON-SECURITY */\n"
            + qname_declaration
            + "#endif\n",
            1,
        )
        security_call = (
            "    error = security_inode_init_security_anon(inode, &qname, context_inode);\n"
            "    if (error) {\n"
            "        iput(inode);\n"
            "        return ERR_PTR(error);\n"
            "    }\n"
        )
        if wrapper.count(security_call) != 1:
            raise SystemExit(f"Unrecognized anon inode security call in {file_wrapper_path}")
        wrapper = wrapper.replace(
            security_call,
            "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 12, 0)\n"
            + security_call
            + "#endif\n",
            1,
        )

    file_wrapper_path.write_text(wrapper)

mount_ns_path = source_path.parent.parent / "infra" / "su_mount_ns.c"
if mount_ns_path.is_file():
    mount_ns = mount_ns_path.read_text()
    mount_include = "#include <uapi/linux/mount.h>\n"
    mount_marker = "GUAMP-LINUX-419-MOUNT-UAPI"
    if mount_include in mount_ns and mount_marker not in mount_ns:
        guarded_include = (
            "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 2, 0) "
            "/* GUAMP-LINUX-419-MOUNT-UAPI */\n"
            + mount_include
            + "#endif\n"
        )
        mount_ns_path.write_text(mount_ns.replace(mount_include, guarded_include, 1))

observer_path = source_path.parent.parent / "manager" / "pkg_observer.c"
if observer_path.is_file():
    observer = observer_path.read_text()
    if "GUAMP-LINUX-419-FSNOTIFY" not in observer:
        start = "static int ksu_handle_inode_event("
        end = "static const struct fsnotify_ops ksu_ops = {"
        if observer.count(start) != 1 or observer.count(end) != 1:
            raise SystemExit(f"Unrecognized fsnotify handler in {observer_path}")
        callback = """#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 15, 0) /* GUAMP-LINUX-419-FSNOTIFY */
static int ksu_handle_inode_event(struct fsnotify_mark *mark, u32 mask, struct inode *inode, struct inode *dir,
                                  const struct qstr *file_name, u32 cookie)
#elif LINUX_VERSION_CODE >= KERNEL_VERSION(5, 10, 0)
static int ksu_handle_inode_event(struct fsnotify_mark *mark, u32 mask, struct inode *inode, struct inode *dir,
                                  const struct qstr *file_name)
#elif LINUX_VERSION_CODE >= KERNEL_VERSION(5, 4, 0)
static int ksu_handle_event(struct fsnotify_group *group, struct inode *inode, u32 mask, const void *data,
                            int data_type, const struct qstr *file_name, u32 cookie,
                            struct fsnotify_iter_info *iter_info)
#else
static int ksu_handle_event(struct fsnotify_group *group, struct inode *inode, u32 mask, const void *data,
                            int data_type, const unsigned char *file_name, u32 cookie,
                            struct fsnotify_iter_info *iter_info)
#endif
{
    if (!file_name || (mask & FS_ISDIR))
        return 0;
#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 4, 0)
    if (file_name->len == 13 && !memcmp(file_name->name, "packages.list", 13))
#else
    if (!strcmp((const char *)file_name, "packages.list"))
#endif
    {
        pr_info("packages.list detected: %d\\n", mask);
        ksu_defer_track_throne();
    }
    return 0;
}

"""
        start_index = observer.index(start)
        ops_index = observer.index(end, start_index)
        free_mark = "static void ksu_free_mark("
        free_mark_index = observer.find(free_mark, start_index, ops_index)
        end_index = free_mark_index if free_mark_index >= 0 else ops_index
        observer = observer[:start_index] + callback + observer[end_index:]
        handler = "    .handle_inode_event = ksu_handle_inode_event,\n"
        if observer.count(handler) != 1:
            raise SystemExit(f"Unrecognized fsnotify operations in {observer_path}")
        observer = observer.replace(
            handler,
            "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 10, 0) "
            "/* GUAMP-LINUX-419-FSNOTIFY-OPS */\n"
            + handler
            + "#else\n"
            + "    .handle_event = ksu_handle_event,\n"
            + "#endif\n",
            1,
        )

    leftover_handler = """struct fsnotify_mark *mark, u32 mask, struct inode *inode, struct inode *dir,
                                  const struct qstr *file_name, u32 cookie)
{
    if (!file_name)
        return 0;
    if (mask & FS_ISDIR)
        return 0;
    if (file_name->len == 13 && !memcmp(file_name->name, "packages.list", 13)) {
        pr_info("packages.list detected: %d\\n", mask);
        ksu_defer_track_throne();
    }
    return 0;
}
"""
    if observer.count(leftover_handler) > 1:
        raise SystemExit(f"Unexpected duplicate fsnotify handler in {observer_path}")
    if leftover_handler in observer:
        observer = observer.replace(leftover_handler, "", 1)

    notify_define = """#if LINUX_VERSION_CODE < KERNEL_VERSION(5, 10, 0)
#define KSU_TASK_WORK_NOTIFY true
#else
#define KSU_TASK_WORK_NOTIFY TWA_RESUME
#endif
"""
    if "KSU_TASK_WORK_NOTIFY" not in observer:
        define_anchor = "#define MASK_SYSTEM (FS_CREATE | FS_MOVE | FS_EVENT_ON_CHILD)\n"
        if observer.count(define_anchor) != 1:
            raise SystemExit(f"Unrecognized task_work compatibility point in {observer_path}")
        observer = observer.replace(define_anchor, define_anchor + "\n" + notify_define, 1)
        notify_call = "task_work_add(current, cb, TWA_RESUME)"
        if observer.count(notify_call) != 1:
            raise SystemExit(f"Unrecognized task_work notification in {observer_path}")
        observer = observer.replace(
            notify_call,
            "task_work_add(current, cb, KSU_TASK_WORK_NOTIFY)",
            1,
        )
    observer_path.write_text(observer)

dynamic_manager_path = source_path.parent.parent / "manager" / "dynamic_manager.c"
if dynamic_manager_path.is_file():
    dynamic_manager = dynamic_manager_path.read_text()
    task_header = "#include <linux/sched/task.h>\n"
    if task_header not in dynamic_manager:
        sched_header = "#include <linux/sched.h>\n"
        if dynamic_manager.count(sched_header) != 1:
            raise SystemExit(f"Unrecognized task header includes in {dynamic_manager_path}")
        dynamic_manager_path.write_text(dynamic_manager.replace(sched_header, sched_header + task_header, 1))

allowlist_path = source_path.parent.parent / "policy" / "allowlist.c"
if allowlist_path.is_file():
    allowlist = allowlist_path.read_text()
    task_header = "#include <linux/sched/task.h>\n"
    if task_header not in allowlist:
        slab_header = "#include <linux/slab.h>\n"
        if allowlist.count(slab_header) != 1:
            raise SystemExit(f"Unrecognized task header includes in {allowlist_path}")
        allowlist_path.write_text(allowlist.replace(slab_header, slab_header + task_header, 1))

profile_path = source_path.parent.parent / "policy" / "app_profile.c"
if profile_path.is_file():
    profile = profile_path.read_text()
    filter_count_line = "    atomic_set(&current->seccomp.filter_count, 0);\n"
    filter_count_marker = "GUAMP-LINUX-419-SECCOMP-COUNT"
    if filter_count_line in profile and filter_count_marker not in profile:
        guarded_line = (
            "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 4, 0) "
            "/* GUAMP-LINUX-419-SECCOMP-COUNT */\n"
            + filter_count_line
            + "#endif\n"
        )
        profile_path.write_text(profile.replace(filter_count_line, guarded_line, 1))

cpu_spoof_path = source_path.parent.parent / "extension" / "cpu_spoof.c"
if cpu_spoof_path.is_file():
    cpu_spoof = cpu_spoof_path.read_text()
    clocksource_assignment = (
        "                        (*curr_cs_ptr)->vdso_clock_mode =\n"
        "                            VDSO_CLOCKMODE_ARCHTIMER;\n"
    )
    marker = "GUAMP-LINUX-419-VDSO-CLOCKSOURCE"
    if marker not in cpu_spoof:
        if cpu_spoof.count(clocksource_assignment) != 1:
            raise SystemExit(f"Unrecognized vDSO clocksource assignment in {cpu_spoof_path}")
        guarded_assignment = (
            "#if LINUX_VERSION_CODE >= KERNEL_VERSION(5, 4, 0) "
            f"/* {marker} */\n"
            + clocksource_assignment
            + "#endif\n"
        )
        cpu_spoof_path.write_text(cpu_spoof.replace(clocksource_assignment, guarded_assignment, 1))
PY
}

configure_ksu_compat_flags() {
  local build_file="$SOURCE_DIR/kernel/Kbuild"
  local compat_flags

  if [[ ! -f "$build_file" ]]; then
    build_file="$SOURCE_DIR/kernel/Makefile"
  fi
  [[ -f "$build_file" ]] || {
    echo "Expected $ROOT_IMPL kernel Kbuild or Makefile is missing." >&2
    return 1
  }
  for compat_flags in \
    "ccflags-y += -include $ROOT_DIR/scripts/compat/ksu-linux-4.19.h" \
    "subdir-ccflags-y += -include $ROOT_DIR/scripts/compat/ksu-linux-4.19.h"; do
    if ! grep -Fxq "$compat_flags" "$build_file"; then
      printf '\n%s\n' "$compat_flags" >> "$build_file"
    fi
  done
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
    apply_linux_419_compatibility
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
    apply_linux_419_compatibility
    ;;
esac

configure_ksu_compat_flags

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
