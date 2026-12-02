#!/data/data/com.termux/files/usr/bin/bash
# Install the Mesa libEGL patched to keep the kopper (Zink/Turnip) presentation
# path when EGL falls back to the Wayland software-surface path.
#
# Background: on this device the compositor has no accessible DRM render node,
# so Mesa's Wayland EGL first fails the DRM init and then retries with the
# swrast fallback.  The stock fallback forces driver_name="swrast" and disables
# kopper, which presents Zink's rendered image through the swrast wl_shm copy
# path and results in an all-black window.  The patch keeps driver_name="zink"
# and enables kopper when the loader is forced to Zink, so the client presents
# through Vulkan WSI instead.
#
# The patched binary is shipped prebuilt because rebuilding Mesa's EGL needs a
# full Mesa checkout plus the matching Arch libgallium.  The source patch lives
# in termux-compat/patches/mesa-wayland-kopper-zink.patch.
#
# Usage: install-egl-kopper.sh [ROOTFS] [--force]
set -euo pipefail

PREFIX="${PREFIX:-/data/data/com.termux/files/usr}"
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PREBUILT="$SELF_DIR/prebuilt/libEGL_mesa_kopper.prebuilt"
MARKER="mango-egl-kopper"

force=0
rootfs_arg=""
for arg in "$@"; do
  case "$arg" in
    --force) force=1 ;;
    --*) printf 'install-egl-kopper: error: unknown argument: %s\n' "$arg" >&2; exit 2 ;;
    *)
      if [[ -n $rootfs_arg ]]; then
        printf 'install-egl-kopper: error: unexpected argument: %s\n' "$arg" >&2
        exit 2
      fi
      rootfs_arg="$arg"
      ;;
  esac
done
ROOTFS="${rootfs_arg:-${NOCTALIA_ROOTFS:-$PREFIX/var/lib/proot-distro/containers/archlinuxarm/rootfs}}"
ROOTFS="${ROOTFS%/}"
TARGET="$ROOTFS/usr/lib/libEGL_mesa.so.0.0.0"
LINK="$ROOTFS/usr/lib/libEGL_mesa.so.0"
BACKUP="$ROOTFS/root/libEGL_mesa.so.0.0.0.orig"

log() { printf 'install-egl-kopper: %s\n' "$*"; }
die() { printf 'install-egl-kopper: error: %s\n' "$*" >&2; exit 1; }

[[ -d "$ROOTFS" ]] || die "rootfs not found: $ROOTFS"
[[ -f "$PREBUILT" ]] || die "prebuilt patched libEGL missing: $PREBUILT"

if ((!force)) && [[ -f "$TARGET" ]] && grep -aq "$MARKER" "$TARGET"; then
  log "already installed: $TARGET"
  exit 0
fi

if [[ -f "$TARGET" && ! -f "$BACKUP" ]]; then
  mkdir -p "$ROOTFS/root"
  cp -f "$TARGET" "$BACKUP"
  log "backed up original libEGL to $BACKUP"
fi

install -m 0755 "$PREBUILT" "$TARGET"
grep -aq "$MARKER" "$TARGET" || die "installed libEGL does not contain the expected marker"
if [[ ! -e "$LINK" ]]; then
  ln -sfn "${TARGET##*/}" "$LINK"
  log "created symlink: $LINK -> ${TARGET##*/}"
fi
log "installed patched libEGL: $TARGET"
