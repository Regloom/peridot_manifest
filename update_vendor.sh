#!/bin/bash
# Update Regloom/vendor_xiaomi_peridot using LineageOS 24 extract-utils and
# guidixx_device/extract-files.py (no separate DumprX clone required).
#
# Modes:
#   ./update_vendor.sh --regen [--prune] [--force]
#       Regenerate Android.bp / Android.mk / BoardConfigVendor.mk /
#       peridot-vendor.mk from proprietary-files.txt without downloading or
#       unpacking firmware. With --prune, remove orphan files under
#       vendor/proprietary/ that are no longer listed in proprietary-files.txt.
#
#   ./update_vendor.sh [--force] <source>... [extract-utils flags...]
#       Extract blobs and firmware from a URL (https://bigota.d.miui.com/...),
#       local fastboot .tgz, recovery OTA .zip, or unpacked dump directory
#       (e.g. DumprX/out or a previous --keep-dump dir), then apply all
#       blob_fixups and regenerate makefiles. Multiple sources are treated as
#       a base dump followed by incremental OTAs.
#
# Environment overrides:
#   LINEAGE_DIR   (default: ../lineage)
#   DEVICE_DIR    (default: ../guidixx_device)
#   VENDOR_DIR    (default: ../guidixx_vendor)
#   DOWNLOAD_DIR  (default: ../firmware-downloads)

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SOURCES_DIR="$(dirname "$SCRIPT_DIR")"

LINEAGE_DIR="${LINEAGE_DIR:-$SOURCES_DIR/lineage}"
DEVICE_DIR="${DEVICE_DIR:-$SOURCES_DIR/guidixx_device}"
VENDOR_DIR="${VENDOR_DIR:-$SOURCES_DIR/guidixx_vendor}"
DOWNLOAD_DIR="${DOWNLOAD_DIR:-$SOURCES_DIR/firmware-downloads}"

usage() {
    cat <<EOF
Usage:
  $(basename "$0") --regen [--prune] [--force]
  $(basename "$0") [--force] <url|tgz|zip|dump-dir>... [extract-utils flags...]

Options:
  --regen       Regenerate makefiles only (no extraction / download)
  --prune       With --regen, delete files in proprietary/ not listed in
                proprietary-files.txt (and prune empty directories)
  --force       Allow running with uncommitted changes in VENDOR_DIR
  -h, --help    Show this help message

Common extract-utils flags passed through in extract mode:
  --skip-firmware, --keep-dump, --keep-images, --download-dir <dir>,
  --download-sha256 <sha>, --section <pattern>, -n/--no-cleanup, -k/--kang

Paths (override via env vars):
  LINEAGE_DIR=$LINEAGE_DIR
  DEVICE_DIR=$DEVICE_DIR
  VENDOR_DIR=$VENDOR_DIR
  DOWNLOAD_DIR=$DOWNLOAD_DIR

Examples:
  $(basename "$0") --regen
  $(basename "$0") --regen --prune
  $(basename "$0") https://bigota.d.miui.com/OS3.0.XXX.0.WNPMIXM/peridot_global_images_....tgz
  $(basename "$0") ~/Downloads/peridot_global_images_....tgz --keep-dump
  $(basename "$0") "$SOURCES_DIR/DumprX/out" --skip-firmware
EOF
}

REGEN=0
PRUNE=0
FORCE=0
HAS_DOWNLOAD_DIR=0
EXTRA_ARGS=()

if [ $# -eq 0 ]; then
    usage
    exit 1
fi

while [ $# -gt 0 ]; do
    case "$1" in
        -h|--help)
            usage
            exit 0
            ;;
        --regen|-m|--regenerate_makefiles)
            REGEN=1
            shift
            ;;
        --prune)
            PRUNE=1
            shift
            ;;
        --force)
            FORCE=1
            shift
            ;;
        --download-dir)
            HAS_DOWNLOAD_DIR=1
            EXTRA_ARGS+=("$1")
            shift
            if [ $# -eq 0 ]; then
                echo "Error: --download-dir requires a value" >&2
                exit 1
            fi
            EXTRA_ARGS+=("$1")
            shift
            ;;
        --download-dir=*)
            HAS_DOWNLOAD_DIR=1
            EXTRA_ARGS+=("$1")
            shift
            ;;
        *)
            EXTRA_ARGS+=("$1")
            shift
            ;;
    esac
done

if [ "$PRUNE" -eq 1 ] && [ "$REGEN" -eq 0 ]; then
    echo "Error: --prune is only valid with --regen" >&2
    exit 1
fi

if [ "$REGEN" -eq 0 ] && [ ${#EXTRA_ARGS[@]} -eq 0 ]; then
    echo "Error: missing source argument (or pass --regen)" >&2
    usage
    exit 1
fi

# Pre-flight checks
for required in \
    "$LINEAGE_DIR/tools/extract-utils" \
    "$DEVICE_DIR/extract-files.py" \
    "$DEVICE_DIR/proprietary-files.txt" \
    "$VENDOR_DIR/.git"; do
    if [ ! -e "$required" ]; then
        echo "Error: missing required path: $required" >&2
        exit 1
    fi
done

if [ "$FORCE" -eq 0 ] && [ -n "$(git -C "$VENDOR_DIR" status --porcelain)" ]; then
    echo "Error: $VENDOR_DIR has uncommitted changes. Commit/stash them or pass --force." >&2
    git -C "$VENDOR_DIR" status -sb >&2
    exit 1
fi

HAS_URL=0
for arg in "${EXTRA_ARGS[@]}"; do
    case "$arg" in
        http://*|https://*|ftp://*)
            HAS_URL=1
            ;;
    esac
done

PY_ARGS=()
if [ "$REGEN" -eq 1 ]; then
    PY_ARGS+=(--regenerate_makefiles)
else
    if [ "$HAS_URL" -eq 1 ] && [ "$HAS_DOWNLOAD_DIR" -eq 0 ]; then
        mkdir -p "$DOWNLOAD_DIR"
        PY_ARGS+=(--download-dir "$DOWNLOAD_DIR")
    fi
    PY_ARGS+=("${EXTRA_ARGS[@]}")
fi

echo "====== Update vendor ======"
echo "  Lineage: $LINEAGE_DIR"
echo "  Device:  $DEVICE_DIR"
echo "  Vendor:  $VENDOR_DIR"
if [ "$REGEN" -eq 1 ]; then
    echo "  Mode:    regenerate makefiles (prune=$PRUNE)"
else
    echo "  Mode:    extract (${PY_ARGS[*]})"
fi

# Run extract-utils pointing at DEVICE_DIR and VENDOR_DIR while keeping
# module.vendor_rel_path ("vendor/xiaomi/peridot") unchanged.
(
    cd "$DEVICE_DIR"
    export PYTHONDONTWRITEBYTECODE=1
    export PYTHONPATH="$LINEAGE_DIR/tools/extract-utils"
    export _UV_DEVICE_DIR="$DEVICE_DIR"
    export _UV_VENDOR_DIR="$VENDOR_DIR"
    export _UV_REGEN="$REGEN"
    export _UV_PRUNE="$PRUNE"

    python3 - "${PY_ARGS[@]}" <<'PY'
import importlib.util
import os
import sys

from extract_utils.main import ExtractUtils
from extract_utils.module import ProprietaryFileType

device_dir = os.path.abspath(os.environ["_UV_DEVICE_DIR"])
vendor_dir = os.path.abspath(os.environ["_UV_VENDOR_DIR"])
regen = os.environ["_UV_REGEN"] == "1"
prune = os.environ["_UV_PRUNE"] == "1"

spec = importlib.util.spec_from_file_location(
    "peridot_extract_files",
    os.path.join(device_dir, "extract-files.py"),
)
if spec is None or spec.loader is None:
    raise SystemExit("Failed to load extract-files.py")

mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

module = mod.module
orig_device_path = module.device_path

# Redirect filesystem paths only; keep module.vendor_rel_path as
# "vendor/xiaomi/peridot" so generated makefiles match the Android tree.
module.device_path = device_dir
module.vendor_path = vendor_dir
module.vendor_rro_path = os.path.join(vendor_dir, "rro_overlays")

for pf in module.proprietary_files:
    if pf.file_list_path is not None:
        rel = os.path.relpath(pf.file_list_path, orig_device_path)
        pf.file_list_path = os.path.join(device_dir, rel)


class StrictExtractUtils(ExtractUtils):
    def __init__(self, device_module):
        super().__init__(device_module)
        self.all_copied = True

    def process_modules(self, source):
        ok = super().process_modules(source)
        if not ok:
            self.all_copied = False
        return ok


utils = StrictExtractUtils(module)

if regen:
    utils.parse_modules()
    expected = set()
    prop_root = os.path.join(vendor_dir, "proprietary")
    for pf in module.proprietary_files:
        if pf.kind is ProprietaryFileType.BLOBS and pf.vendor_rel_sub_path == "proprietary":
            for f in pf.file_list.files:
                expected.add(os.path.normpath(f.dst))

    orphans = []
    if os.path.isdir(prop_root):
        for root, _, files in os.walk(prop_root):
            for name in files:
                full = os.path.join(root, name)
                rel = os.path.normpath(os.path.relpath(full, prop_root))
                if rel not in expected:
                    orphans.append((rel, full))

    if orphans:
        orphans.sort()
        if prune:
            print(f"Pruning {len(orphans)} orphan file(s) from proprietary/:")
            for rel, full in orphans:
                print(f"  - {rel}")
                os.remove(full)
            for root, dirs, files in os.walk(prop_root, topdown=False):
                if root != prop_root and not dirs and not files:
                    os.rmdir(root)
        else:
            print(
                f"WARNING: {len(orphans)} orphan file(s) in proprietary/ not listed in "
                "proprietary-files.txt (pass --prune to remove):",
                file=sys.stderr,
            )
            for rel, _ in orphans[:20]:
                print(f"  ? {rel}", file=sys.stderr)
            if len(orphans) > 20:
                print(f"  ... and {len(orphans) - 20} more", file=sys.stderr)

    utils.write_updated_proprietary_files()
    utils.write_makefiles()
else:
    utils.run()
    if not utils.all_copied:
        print("Error: one or more blobs or fixups failed.", file=sys.stderr)
        sys.exit(1)
PY
)

echo "====== Post-flight checks ======"
python3 - "$VENDOR_DIR" <<'PY'
import os
import re
import sys

vendor_dir = sys.argv[1]
bp_path = os.path.join(vendor_dir, "Android.bp")
if not os.path.isfile(bp_path):
    raise SystemExit(f"Error: missing {bp_path}")

text = open(bp_path, encoding="utf-8").read()
refs = sorted(set(re.findall(r'"(proprietary/[^"]+)"', text)))
missing = [r for r in refs if not os.path.exists(os.path.join(vendor_dir, r))]
if missing:
    print(f"Error: {len(missing)} dangling proprietary/ ref(s) in Android.bp:", file=sys.stderr)
    for m in missing[:30]:
        print(f"  ! {m}", file=sys.stderr)
    sys.exit(1)
print(f"Android.bp check OK ({len(refs)} proprietary/ refs, 0 missing)")
PY

if command -v git-lfs >/dev/null 2>&1; then
    LFS_OUT="$(git -C "$VENDOR_DIR" lfs ls-files 2>/dev/null || true)"
    if [ -n "$LFS_OUT" ]; then
        echo "Git LFS files:"
        echo "$LFS_OUT"
        if echo "$LFS_OUT" | grep -q '^[0-9a-f]\+ - '; then
            echo "Error: one or more Git LFS files are pointer stubs (run 'git lfs checkout' in $VENDOR_DIR)." >&2
            exit 1
        fi
    fi
fi

echo "====== Vendor git status ======"
git -C "$VENDOR_DIR" status -sb
git -C "$VENDOR_DIR" diff --stat
echo "Done. Review changes in $VENDOR_DIR before committing/pushing."
