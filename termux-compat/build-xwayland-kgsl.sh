#!/data/data/com.termux/files/usr/bin/bash
#
# Build and install Xwayland 24.1.15 with Bionic patches and KGSL glamor
# support under $PREFIX/opt/xwayland-kgsl.
set -euo pipefail

version="24.1.15"
default_prefix="/data/data/com.termux/files/usr"
tarball_name="xwayland-${version}.tar.xz"
tarball_url="https://xorg.freedesktop.org/releases/individual/xserver/${tarball_name}"
tarball_sha256="7311b4bcda22cfc19cb99680eb1c35cfc1ea885981310639f0429fe2948c122e"

script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
script_path="$script_dir/build-xwayland-kgsl.sh"
patch_file="$script_dir/patches/xwayland-kgsl.patch"

quiet=0
force=0
check_only=0
prefix="${PREFIX:-$default_prefix}"
if [[ -z ${HOME:-} ]]; then
  HOME="$(dirname "$prefix")/home"
fi
: "${PATH:=}"
for _path_dir in "$prefix/bin" "$HOME/.local/bin"; do
  case ":$PATH:" in
    *":$_path_dir:"*) ;;
    *) PATH="$_path_dir${PATH:+:$PATH}" ;;
  esac
done
unset _path_dir
export PATH

usage() {
  cat <<'EOF'
Usage: build-xwayland-kgsl.sh [OPTIONS]

Build and install Xwayland 24.1.15 with Bionic patches and KGSL glamor
support into $PREFIX/opt/xwayland-kgsl.

Options:
  --quiet           Minimal output (errors are still printed)
  --force           Rebuild and reinstall even when the stamp matches
  --check           Check whether the installed build is up to date
  --prefix DIR      Install prefix (default: /data/data/com.termux/files/usr)
  -h, --help        Show this help

Environment:
  JOBS              Parallel ninja jobs (default: 3)
  TMPDIR            Build work directory root (default: $PREFIX/tmp)
EOF
}

log() {
  if ((quiet == 0)); then
    printf '%s\n' "$*"
  fi
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

while (($#)); do
  case "$1" in
    --quiet|-q)
      quiet=1
      ;;
    --force|-f)
      force=1
      ;;
    --check)
      check_only=1
      ;;
    --prefix)
      if (($# < 2)); then
        echo "error: --prefix requires a directory" >&2
        exit 2
      fi
      prefix="$2"
      shift
      ;;
    --prefix=*)
      prefix="${1#*=}"
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown argument: $1" >&2
      exit 2
      ;;
  esac
  shift
done

if [[ -z $prefix ]]; then
  echo "error: empty prefix" >&2
  exit 2
fi
prefix="${prefix%/}"
[[ -n $prefix ]] || prefix="/"
if [[ $prefix != /* ]]; then
  echo "error: prefix must be an absolute path: $prefix" >&2
  exit 2
fi

dest="$prefix/opt/xwayland-kgsl"
dest_bin="$dest/bin"
real_bin="$dest_bin/Xwayland.real"
wrapper_bin="$dest_bin/Xwayland"
stamp_file="$dest/stamp"

tmp_root="${TMPDIR:-$prefix/tmp}"
tmp_root="${tmp_root%/}"
[[ -n $tmp_root ]] || tmp_root="/"
work_dir="$tmp_root/xwayland-kgsl-build"
src_dir="$work_dir/xwayland-$version"
build_dir="$work_dir/build"
tarball="$work_dir/$tarball_name"
build_log="$work_dir/build.log"
compat_header="$work_dir/reallocarray_compat.h"
jobs="${JOBS:-3}"

if [[ ! -f $patch_file || ! -r $patch_file ]]; then
  die "patch not found or unreadable: $patch_file"
fi
if [[ ! -r $script_path ]]; then
  die "cannot read script for stamp: $script_path"
fi
if ! command -v sha256sum >/dev/null 2>&1; then
  echo "error: missing required command: sha256sum" >&2
  echo "Install with: sudo apt-get install -y coreutils" >&2
  exit 1
fi

patch_sha256="$(sha256sum "$patch_file" | awk '{print $1}')"
script_sha256="$(sha256sum "$script_path" | awk '{print $1}')"

compute_stamp() {
  printf 'version=%s\ntarball_sha256=%s\npatch_sha256=%s\nscript_sha256=%s\n' \
    "$version" "$tarball_sha256" "$patch_sha256" "$script_sha256" \
    | sha256sum | awk '{print $1}'
}

stamp_value="$(compute_stamp)"
installed_stamp=""
if [[ -f $stamp_file ]]; then
  installed_stamp="$(head -n 1 "$stamp_file" 2>/dev/null || true)"
fi

is_installed_current() {
  [[ -x $real_bin && -x $wrapper_bin && -n $installed_stamp && $installed_stamp == "$stamp_value" ]]
}

if ((check_only)); then
  if is_installed_current; then
    log "Xwayland $version (KGSL) is up to date: $wrapper_bin"
    exit 0
  fi
  log "Xwayland $version (KGSL) is not installed or out of date: $dest"
  exit 1
fi

if ((force == 0)) && is_installed_current; then
  log "Xwayland $version (KGSL) is already up to date: $wrapper_bin"
  exit 0
fi

# Meson is commonly installed through pip into $HOME/.local/bin. Install it
# on demand before checking the full dependency list.
if ! command -v meson >/dev/null 2>&1; then
  if command -v python >/dev/null 2>&1; then
    printf 'meson not found; installing with python -m pip install --user meson\n' >&2
    python -m pip install --user meson >&2 || true
    hash -r 2>/dev/null || true
  fi
fi

# Check required build tools.
missing_commands=()
for cmd in meson ninja pkg-config cc patch tar sha256sum; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    missing_commands+=("$cmd")
  fi
done

downloader=""
if command -v curl >/dev/null 2>&1; then
  downloader="curl"
elif command -v wget >/dev/null 2>&1; then
  downloader="wget"
else
  missing_commands+=("curl|wget")
fi

# Check critical pkg-config build dependencies.
pc_deps=(
  x11 xproto xtrans libdrm epoxy gbm egl gl
  xfont2 xkbfile xau xdmcp libxcvt xkbcommon pixman-1
  wayland-client wayland-protocols xshmfence
  xwaylandproto dri3proto presentproto randrproto renderproto
  xextproto inputproto kbproto fixesproto damageproto xcmiscproto
  bigreqsproto recordproto scrnsaverproto resourceproto
  xinerama xineramaproto xf86vidmodeproto compositeproto videoproto
)
missing_pc=()
for pc in "${pc_deps[@]}"; do
  if ! pkg-config --exists "$pc" 2>/dev/null; then
    missing_pc+=("$pc")
  fi
done

if ((${#missing_commands[@]} > 0 || ${#missing_pc[@]} > 0)); then
  declare -A apt_map=(
    [meson]=meson
    [ninja]=ninja-build
    [pkg-config]=pkg-config
    [cc]=build-essential
    [patch]=patch
    [tar]=tar
    [sha256sum]=coreutils
    [curl]=curl
    [wget]=wget
    ["curl|wget"]=curl
    [x11]=libx11-dev
    [xproto]=x11proto-dev
    [xtrans]=xtrans-dev
    [libdrm]=libdrm-dev
    [epoxy]=libepoxy-dev
    [gbm]=libgbm-dev
    [egl]=libegl-dev
    [gl]=libgl-dev
    [xfont2]=libxfont-dev
    [xkbfile]=libxkbfile-dev
    [xau]=libxau-dev
    [xdmcp]=libxdmcp-dev
    [libxcvt]=libxcvt-dev
    [xkbcommon]=libxkbcommon-dev
    [pixman-1]=libpixman-1-dev
    [wayland-client]=libwayland-dev
    [wayland-protocols]=wayland-protocols
    [xshmfence]=libxshmfence-dev
    [xwaylandproto]=x11proto-dev
    [dri3proto]=x11proto-dev
    [presentproto]=x11proto-dev
    [randrproto]=x11proto-dev
    [renderproto]=x11proto-dev
    [xextproto]=x11proto-dev
    [inputproto]=x11proto-dev
    [kbproto]=x11proto-dev
    [fixesproto]=x11proto-dev
    [damageproto]=x11proto-dev
    [xcmiscproto]=x11proto-dev
    [bigreqsproto]=x11proto-dev
    [recordproto]=x11proto-dev
    [scrnsaverproto]=x11proto-dev
    [resourceproto]=x11proto-dev
    [xinerama]=libxinerama-dev
    [xineramaproto]=x11proto-dev
    [xf86vidmodeproto]=x11proto-dev
    [compositeproto]=x11proto-dev
    [videoproto]=x11proto-dev
  )
  apt_pkgs=()
  declare -A apt_seen=()
  add_apt_pkg() {
    local item="$1" pkg="${apt_map[$1]:-}"
    [[ -n $pkg ]] || pkg="$item"
    if [[ -z ${apt_seen[$pkg]+x} ]]; then
      apt_seen[$pkg]=1
      apt_pkgs+=("$pkg")
    fi
  }
  for item in "${missing_commands[@]}" "${missing_pc[@]}"; do
    add_apt_pkg "$item"
  done

  echo "error: missing build dependencies" >&2
  if ((${#missing_commands[@]} > 0)); then
    echo "  missing commands: ${missing_commands[*]}" >&2
  fi
  if ((${#missing_pc[@]} > 0)); then
    echo "  missing pkg-config modules: ${missing_pc[*]}" >&2
  fi
  echo "Install them with:" >&2
  printf '  sudo apt-get install -y' >&2
  printf ' %s' "${apt_pkgs[@]}" >&2
  printf '\n' >&2
  exit 1
fi

# Require a KGSL-capable Mesa stack.
private_zink="$prefix/opt/mesa-kgsl/lib/dri/zink_dri.so"
private_kgsl="$prefix/opt/mesa-kgsl/lib/dri/kgsl_dri.so"
stock_kgsl="$prefix/lib/dri/kgsl_dri.so"
if [[ ! -e $private_zink && ! -e $private_kgsl && ! -e $stock_kgsl ]]; then
  echo "error: KGSL Mesa stack not found" >&2
  echo "  expected one of:" >&2
  echo "    $private_zink" >&2
  echo "    $private_kgsl" >&2
  echo "    $stock_kgsl" >&2
  echo "Install the private KGSL Mesa stack first (for example with install-freedreno-kgsl.sh)." >&2
  exit 1
fi

verify_tarball() {
  local file="$1" actual
  actual="$(sha256sum "$file" | awk '{print $1}')"
  [[ $actual == "$tarball_sha256" ]]
}

mkdir -p "$work_dir"

# Cache and verify the pristine source tarball.
if [[ -f $tarball ]]; then
  if ! verify_tarball "$tarball"; then
    log "==> Cached tarball checksum mismatch, downloading again"
    rm -f -- "$tarball"
  fi
fi
if [[ ! -f $tarball ]]; then
  log "==> Downloading $tarball_name"
  tmp_download="$tarball.part.$$"
  rm -f -- "$tmp_download"
  download_ok=0
  if [[ $downloader == curl ]]; then
    if curl -fsSL --retry 3 -o "$tmp_download" "$tarball_url"; then
      download_ok=1
    fi
  else
    if wget -q -O "$tmp_download" "$tarball_url"; then
      download_ok=1
    fi
  fi
  if ((download_ok == 0)); then
    rm -f -- "$tmp_download"
    die "failed to download $tarball_url"
  fi
  if ! verify_tarball "$tmp_download"; then
    rm -f -- "$tmp_download"
    die "downloaded tarball checksum mismatch (expected $tarball_sha256)"
  fi
  mv -f -- "$tmp_download" "$tarball"
fi

clean_path() {
  local target="$1"
  case "$target" in
    "$work_dir"/*) ;;
    *)
      echo "error: refusing to clean path outside $work_dir: $target" >&2
      return 1
      ;;
  esac
  if [[ -e $target ]]; then
    find "$target" -mindepth 1 -delete 2>/dev/null || true
    rmdir "$target" 2>/dev/null || true
  fi
}

# Extract a clean source tree and apply all patches.
log "==> Extracting and patching Xwayland $version"
clean_path "$src_dir"
clean_path "$build_dir"
tar -xf "$tarball" -C "$work_dir"
if [[ ! -d $src_dir ]]; then
  die "source tree missing after extraction: $src_dir"
fi
if ! patch -p1 -d "$src_dir" < "$patch_file" >"$work_dir/patch.log" 2>&1; then
  tail -n 40 "$work_dir/patch.log" >&2 || true
  die "failed to apply patch: $patch_file"
fi

cat > "$compat_header" <<'EOF'
#ifndef MANGO_REALLOCARRAY_COMPAT_H
#define MANGO_REALLOCARRAY_COMPAT_H
#include <stdlib.h>
#include <stdint.h>
#include <errno.h>
#if defined(__ANDROID__)
static inline void *mango_reallocarray(void *ptr, size_t nmemb, size_t size) {
	if (size != 0 && nmemb > (size_t)-1 / size) {
		errno = ENOMEM;
		return NULL;
	}
	return realloc(ptr, nmemb * size);
}
#define reallocarray(ptr, nmemb, size) mango_reallocarray((ptr), (nmemb), (size))
#endif
#endif
EOF

compat_flags="-D_GNU_SOURCE -fcommon -fPIC -DFNDELAY=O_NDELAY -Wno-int-to-pointer-cast -Wno-implicit-function-declaration -include $compat_header"
export CFLAGS="$compat_flags"
export CPPFLAGS="$compat_flags"
export LDFLAGS="-landroid-shmem"

log "==> Configuring Xwayland $version"
: > "$build_log"
if ! meson setup "$build_dir" "$src_dir" \
  --prefix="$prefix" \
  --buildtype=release \
  -Doptimization=2 \
  -Dglamor=true \
  -Dglx=true \
  -Ddri3=true \
  -Ddrm=true \
  -Dmitshm=true \
  -Dxvfb=false \
  -Dxdmcp=true \
  -Dxinerama=true \
  -Dxace=true \
  -Dxcsecurity=true \
  -Dxf86bigfont=true \
  -Dscreensaver=true \
  -Dxv=true \
  -Dipv6=true \
  -Dsha1=libcrypto \
  -Dlibunwind=false \
  -Dwerror=false \
  -Ddefault_font_path="$prefix/share/fonts" >>"$build_log" 2>&1; then
  echo "error: meson setup failed (log: $build_log)" >&2
  tail -n 40 "$build_log" >&2 || true
  exit 1
fi

log "==> Building Xwayland $version (jobs: $jobs)"
if ! ninja -C "$build_dir" -j"$jobs" >>"$build_log" 2>&1; then
  echo "error: ninja build failed (log: $build_log)" >&2
  tail -n 40 "$build_log" >&2 || true
  exit 1
fi

built_binary="$build_dir/hw/xwayland/Xwayland"
if [[ ! -x $built_binary ]]; then
  die "built Xwayland binary not found: $built_binary"
fi
if ! grep -a -q 'XWAYLAND_KGSL_DEVICE' "$built_binary"; then
  die "built Xwayland binary is missing KGSL support"
fi

# Stage the installation next to the destination so the final moves are atomic
# and a failed build never clobbers a working installation.
parent_dir="$(dirname "$dest")"
mkdir -p "$parent_dir"
staging="$parent_dir/.xwayland-kgsl-stage.$$"
cleanup_staging() {
  if [[ -n ${staging:-} && -e $staging ]]; then
    find "$staging" -mindepth 1 -delete 2>/dev/null || true
    rmdir "$staging" 2>/dev/null || true
  fi
}
trap cleanup_staging EXIT
if [[ -e $staging ]]; then
  find "$staging" -mindepth 1 -delete 2>/dev/null || true
  rmdir "$staging" 2>/dev/null || true
fi
mkdir -p "$staging/bin"

log "==> Installing to $dest"
cp -- "$built_binary" "$staging/bin/Xwayland.real"
chmod 0755 "$staging/bin/Xwayland.real"

{
  printf '#!%s/bin/bash\n' "$prefix"
  printf '# Generated by build-xwayland-kgsl.sh; do not edit.\n'
  printf 'PREFIX=%q\n' "$prefix"
  printf 'export PREFIX\n'
  cat <<'WRAPPER'
export XWAYLAND_KGSL_DEVICE=/dev/kgsl-3d0
unset EGL_PLATFORM XWAYLAND_NO_GLAMOR LIBGL_DRI3_DISABLE LIBGL_ALWAYS_INDIRECT MESA_GLX_FORCE_INDIRECT

export GALLIUM_DRIVER=zink
export MESA_LOADER_DRIVER_OVERRIDE=zink
export GBM_BACKEND=dri

__kgsl="$PREFIX/opt/mesa-kgsl"
if [ -d "$__kgsl/lib" ]; then
  export LD_LIBRARY_PATH="$__kgsl/lib:$PREFIX/lib"
else
  export LD_LIBRARY_PATH="$PREFIX/lib"
fi
if [ -d "$__kgsl/lib/gbm" ]; then
  export GBM_BACKENDS_PATH="$__kgsl/lib/gbm"
else
  export GBM_BACKENDS_PATH="$PREFIX/lib/gbm"
fi
if [ -d "$__kgsl/lib/dri" ]; then
  export LIBGL_DRIVERS_PATH="$__kgsl/lib/dri"
else
  export LIBGL_DRIVERS_PATH="$PREFIX/lib/dri"
fi
if [ -f "$__kgsl/share/glvnd/egl_vendor.d/50_mesa.json" ]; then
  export __EGL_VENDOR_LIBRARY_FILENAMES="$__kgsl/share/glvnd/egl_vendor.d/50_mesa.json"
else
  export __EGL_VENDOR_LIBRARY_FILENAMES="$PREFIX/share/glvnd/egl_vendor.d/50_mesa.json"
fi
if [ -f "$__kgsl/share/vulkan/icd.d/freedreno_icd.aarch64.json" ]; then
  __vk_icd="$__kgsl/share/vulkan/icd.d/freedreno_icd.aarch64.json"
else
  __vk_icd="$PREFIX/share/vulkan/icd.d/freedreno_icd.aarch64.json"
fi
export VK_DRIVER_FILES="$__vk_icd"
export VK_ICD_FILENAMES="$__vk_icd"
unset __vk_icd

export FD_KGSL_DMABUF=1
export LIBGL_ALWAYS_SOFTWARE=0
export MESA_GL_VERSION_OVERRIDE=4.5
export MESA_GLSL_VERSION_OVERRIDE=450

exec "$PREFIX/opt/xwayland-kgsl/bin/Xwayland.real" "$@"
WRAPPER
} > "$staging/bin/Xwayland"
chmod 0755 "$staging/bin/Xwayland"

printf '%s\n' "$stamp_value" > "$staging/stamp"

mkdir -p "$dest_bin"
mv -f -- "$staging/bin/Xwayland.real" "$dest_bin/Xwayland.real"
mv -f -- "$staging/bin/Xwayland" "$dest_bin/Xwayland"
mv -f -- "$staging/stamp" "$stamp_file"
chmod 0755 "$dest_bin/Xwayland.real" "$dest_bin/Xwayland"
rmdir "$staging/bin" "$staging" 2>/dev/null || true

log "Xwayland $version (KGSL) installed: $wrapper_bin"
exit 0
