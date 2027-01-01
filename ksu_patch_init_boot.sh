#!/bin/bash
# Patch out/target/product/peridot/init_boot.img with KernelSU LKM (ksud boot-patch).
# Produces init_boot_kernelsu.img next to the input image without modifying the original.
#
# Usage:
#   bash ksu_patch_init_boot.sh [path/to/init_boot.img] [output_dir]
#
# Env overrides:
#   KSU_VERSION  KernelSU release tag (default: v3.3.2)
#   KSU_KMI      GKI KMI string (default: android14-6.1)
#   KSU_CACHE    Directory to cache the host ksud binary (default: ${XDG_CACHE_HOME:-$HOME/.cache}/peridot-ksu)

set -euo pipefail

KSU_VERSION="${KSU_VERSION:-v3.3.2}"
KSU_KMI="${KSU_KMI:-android14-6.1}"
KSU_CACHE="${KSU_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/peridot-ksu}"

INIT_BOOT="${1:-out/target/product/peridot/init_boot.img}"
OUT_DIR="${2:-$(dirname "$INIT_BOOT")}"
OUT_NAME="init_boot_kernelsu.img"

if [ ! -f "$INIT_BOOT" ]; then
    echo "ERROR: init_boot image not found: $INIT_BOOT" >&2
    exit 1
fi

ARCH="$(uname -m)"
case "$ARCH" in
    x86_64)  KSUD_ASSET="ksud-x86_64-unknown-linux-musl" ;;
    aarch64) KSUD_ASSET="ksud-aarch64-unknown-linux-musl" ;;
    *)
        echo "ERROR: unsupported host arch for ksud: $ARCH" >&2
        exit 1
        ;;
esac

KSUD_BIN="${KSU_CACHE}/${KSUD_ASSET}-${KSU_VERSION}"
if [ ! -x "$KSUD_BIN" ]; then
    mkdir -p "$KSU_CACHE"
    URL="https://github.com/tiann/KernelSU/releases/download/${KSU_VERSION}/${KSUD_ASSET}"
    echo "Downloading ${URL}..."
    TMP_BIN="${KSUD_BIN}.tmp.$$"
    curl -fSL --retry 3 -o "$TMP_BIN" "$URL"
    chmod +x "$TMP_BIN"
    mv -f "$TMP_BIN" "$KSUD_BIN"
fi

mkdir -p "$OUT_DIR"
rm -f "${OUT_DIR}/${OUT_NAME}"

"$KSUD_BIN" boot-patch \
    -b "$INIT_BOOT" \
    --kmi "$KSU_KMI" \
    -o "$OUT_DIR" \
    --out-name "$OUT_NAME"

ls -lh "${OUT_DIR}/${OUT_NAME}"
