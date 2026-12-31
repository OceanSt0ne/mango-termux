#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

self_path="$0"
if command -v readlink >/dev/null 2>&1; then
  self_path="$(readlink -f "$0" 2>/dev/null || printf '%s\n' "$0")"
fi
self_dir="$(cd "$(dirname "$self_path")" && pwd)"

: "${PREFIX:=/data/data/com.termux/files/usr}"
if [[ -z ${HOME:-} ]]; then
  HOME="$(dirname "$PREFIX")/home"
fi
if [[ -z ${TMPDIR:-} || $TMPDIR == "/tmp" ]]; then
  TMPDIR="$PREFIX/tmp"
fi
: "${PATH:=}"
for _path_dir in "$PREFIX/bin" "$HOME/.local/bin"; do
  case ":$PATH:" in
    *":$_path_dir:"*) ;;
    *) PATH="$_path_dir${PATH:+:$PATH}" ;;
  esac
done
unset _path_dir
export PREFIX HOME TMPDIR PATH

usage() {
  cat <<'EOF'
Install the native Termux Noctalia launcher from an existing Linux rootfs.

Usage:
  ./install-noctalia-termux.sh [options]

Options:
  --rootfs PATH       Use this rootfs instead of auto-detecting one
  --force             Rebuild the private runtime and replace the launcher
  --check             Read-only validation; no files are created or changed
  --no-integrate      Accepted for compatibility; desktop integration is
                      handled by setup.sh
  --bootstrap-rootfs  Install the menci/archlinuxarm image and Noctalia with
                      proot-distro when no usable rootfs exists (requires
                      network). This is the default when no rootfs is found.
  --no-bootstrap      Fail instead of bootstrapping when no rootfs is found
  --quiet             Suppress normal output
  -h, --help          Show this help

Requirements: glibc-runner (apt install glibc-repo && apt update && apt install glibc-runner),
a usable rootfs, and Termux Mesa/Turnip. Missing Termux and rootfs HWA packages are installed
automatically: mesa, mesa-vulkan-icd-freedreno, mesa-vulkan-icd-swrast, vulkan-tools,
mesa-utils, vulkan-freedreno, vulkan-swrast. mesa-zink is skipped on current Termux because it
conflicts with mesa and points zink_dri.so at software kms_swrast.

Environment:
  NOCTALIA_SKIP_DEPS=1             skip Termux package installation
  NOCTALIA_SKIP_ROOTFS_PACKAGES=1  skip rootfs package installation
  NOCTALIA_SKIP_KGSL_BUILD=1       do not auto-build a KGSL-capable Turnip
  NOCTALIA_SKIP_GPU_TUNING=1       do not write ~/.config/mango/low-end-gpu.conf
  NOCTALIA_USE_MESA_ZINK=1         allow mesa-zink when it does not replace mesa
  NOCTALIA_GPU_MODEL=Adreno610     override the detected GPU model
  NOCTALIA_PRESENT_MODE=mailbox    override MESA_VK_WSI_PRESENT_MODE (default fifo)
  NOCTALIA_TU_DEBUG=...            override TU_DEBUG
  NOCTALIA_EGL_DEBUG=1             Mesa EGL debug logging

The rootfs is discovered from --rootfs, NOCTALIA_ROOTFS,
$PREFIX/var/lib/proot-distro/installed-rootfs/*, then
$PREFIX/var/lib/proot-distro/containers/*/rootfs.

Noctalia runs natively in Termux. proot-distro is only used for optional
rootfs setup and package installation.
EOF
}

quiet=0
force=0
check_only=0
do_integrate=1
bootstrap=auto
rootfs_arg=""

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

warn() {
  printf 'warning: %s\n' "$*" >&2
}

info() {
  if ((!quiet)); then
    printf '%s\n' "$*"
  fi
}

while (($#)); do
  case "$1" in
    --rootfs)
      (($# >= 2)) || die "--rootfs requires a path"
      rootfs_arg="$2"
      shift 2
      ;;
    --rootfs=*)
      rootfs_arg="${1#--rootfs=}"
      shift
      ;;
    --force)
      force=1
      shift
      ;;
    --check)
      check_only=1
      shift
      ;;
    --no-integrate)
      do_integrate=0
      shift
      ;;
    --bootstrap-rootfs)
      bootstrap=1
      shift
      ;;
    --no-bootstrap)
      bootstrap=0
      shift
      ;;
    --quiet)
      quiet=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      break
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
done

if (($#)); then
  die "unexpected argument: $1"
fi

if ((check_only)) && [[ $bootstrap == 1 ]]; then
  die "--check cannot be combined with --bootstrap-rootfs"
fi

if ! command -v proot-distro >/dev/null 2>&1; then
  info "proot-distro not found (optional unless --bootstrap-rootfs is used)"
fi
if ! command -v curl >/dev/null 2>&1 &&
   ! command -v wget >/dev/null 2>&1; then
  warn "neither curl nor wget is installed (optional for manual downloads)"
fi

priv_dir="$PREFIX/libexec/mango-termux"
libs_dir="$priv_dir/rootfs-libs"
egl_dir="$priv_dir/egl_vendor.d"
vulkan_dir="$priv_dir/vulkan/icd.d"
native_bin="$priv_dir/noctalia-native"
native_stamp="$native_bin.rootfs"
termux_glibc_libs="$priv_dir/termux-glibc-libs"
termux_loader="$termux_glibc_libs/ld-linux-aarch64.so.1"

runtime_libs=(
  "libEGL_mesa.so.0"
  "libgallium-*"
  "libLLVM.so.*"
  "libgbm.so.1"
  "libxml2.so.16"
  "libglib-2.0.so.0"
  "libgobject-2.0.so.0"
  "libgio-2.0.so.0"
  "libgmodule-2.0.so.0"
  "libgthread-2.0.so.0"
  "libpcre2-8.so.0"
  "libmount.so.1"
  "libstdc++.so.6"
  "libgcc_s.so.1"
  "libz.so.1"
  "libzstd.so.1"
  "libffi.so.8"
  "libSPIRV-Tools.so"
  "libSPIRV-Tools-opt.so"
  "libSPIRV-Tools-shared.so"
  "libsensors.so.5"
  "libicuuc.so.*"
  "libicudata.so.*"
  "libedit.so.0"
  "libncursesw.so.6"
  "libwayland-*.so.0"
  "libwayland-*.so.1"
  "libexpat.so.1"
  "libdrm.so.2"
  "libdisplay-info.so.2"
  "libdisplay-info.so.3"
  "libudev.so.1"
  "libvulkan_freedreno.so"
)

required_lib() {
  case "$1" in
    libEGL_mesa.so.0|libgallium-*|libLLVM.so.*|libgbm.so.1|libstdc++.so.6|libgcc_s.so.1)
      return 0
      ;;
  esac
  return 1
}

# Locate the system Termux glibc loader provided by glibc-runner. The private
# copy under $termux_glibc_libs is created later by setup_private_runtime; this
# helper must be checked first so a fresh install does not fail before the copy.
find_system_termux_loader() {
  local candidate
  for candidate in \
    "$PREFIX/glibc/lib/ld-linux-aarch64.so.1" \
    "$PREFIX/glibc/lib/ld.so" \
    "$PREFIX/glibc/lib64/ld-linux-aarch64.so.1" \
    "$PREFIX/lib/ld-linux-aarch64.so.1" \
    "$PREFIX/lib64/ld-linux-aarch64.so.1"; do
    if [[ -x $candidate ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

# Read the Adreno model exposed by the Android KGSL driver (e.g. Adreno735).
# NOCTALIA_GPU_MODEL overrides sysfs for testing and for devices without KGSL
# sysfs (for example: NOCTALIA_GPU_MODEL=Adreno610).
detect_gpu_model() {
  local model=""
  if [[ -n ${NOCTALIA_GPU_MODEL:-} ]]; then
    printf '%s\n' "${NOCTALIA_GPU_MODEL//[[:space:]]/}"
    return 0
  fi
  if [[ -r /sys/class/kgsl/kgsl-3d0/gpu_model ]]; then
    model="$(cat /sys/class/kgsl/kgsl-3d0/gpu_model 2>/dev/null || true)"
  fi
  printf '%s\n' "${model//[[:space:]]/}"
}

kgsl_present() {
  [[ -e /dev/kgsl-3d0 ]]
}

# Adreno 4xx/5xx/6xx parts are fill-rate limited; the multi-pass backdrop blur
# is the most expensive effect in the default Mango/Noctalia configuration.
gpu_is_low_end() {
  local model="${1:-$(detect_gpu_model)}"
  case "$model" in
    *Adreno4*|*Adreno5*|*Adreno6[0-2][0-9]*|*A4[0-9][0-9]*|*A5[0-9][0-9]*|*A6[0-2][0-9]*)
      return 0
      ;;
  esac
  return 1
}

# A KGSL-capable Turnip has the Android ioctl backend compiled in. Arch's stock
# vulkan-freedreno is DRM/MSM-only, so checking for /dev/kgsl-3d0 is the only
# reliable way to tell the two builds apart.
driver_supports_kgsl() {
  local file="$1"
  [[ -f $file ]] || return 1
  grep -aq '/dev/kgsl-3d0' "$file" 2>/dev/null && return 0
  command -v strings >/dev/null 2>&1 &&
    strings "$file" 2>/dev/null | grep -q 'tu_knl_kgsl' && return 0
  return 1
}

# Return the private glibc driver path referenced by an ICD manifest.
icd_library_path() {
  local manifest="$1" lib
  [[ -f $manifest ]] || return 1
  lib="$(sed -n 's/.*"library_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
    "$manifest" | head -1)"
  [[ -n $lib ]] || return 1
  [[ $lib == /* ]] || lib="$(dirname "$manifest")/$lib"
  printf '%s\n' "$lib"
}

# Return a KGSL-capable glibc Turnip from the known private locations.
find_kgsl_turnip() {
  local candidate
  for candidate in \
    "$PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_freedreno.so" \
    "$ROOTFS/usr/lib/libvulkan_freedreno.so"; do
    if [[ -f $candidate ]] && driver_supports_kgsl "$candidate"; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done
  return 1
}

pkg_installed() {
  command -v dpkg >/dev/null 2>&1 && dpkg -s "$1" >/dev/null 2>&1
}

apt_install() {
  command -v apt >/dev/null 2>&1 || return 1
  apt install -y "$@"
}

# Install the Termux-side packages needed by the native Noctalia runtime and by
# the hardware-accelerated Zink/Turnip stack. This is intentionally best-effort:
# after it runs, the existing checks still report exactly what is missing if the
# network or a repository is unavailable.
ensure_termux_packages() {
  if [[ ${NOCTALIA_SKIP_DEPS:-0} == 1 ]]; then
    info "skipping Termux package installation (NOCTALIA_SKIP_DEPS=1)"
    return 0
  fi
  if ! command -v apt >/dev/null 2>&1; then
    warn "apt not found; cannot install Termux packages automatically"
    return 0
  fi

  local need_repo=0
  pkg_installed x11-repo || need_repo=1
  pkg_installed tur-repo || need_repo=1
  if ((need_repo)); then
    info "installing Termux repositories: x11-repo tur-repo"
    apt_install x11-repo tur-repo || warn "could not install x11-repo/tur-repo"
    apt update || warn "apt update failed"
  fi

  # HWA packages requested by the Adreno/KGSL path. apt is idempotent, so ask
  # for the whole set even when only one package is missing.
  local -a pkgs=()
  local pkg
  for pkg in mesa-vulkan-icd-freedreno mesa-vulkan-icd-swrast vulkan-tools; do
    pkg_installed "$pkg" || pkgs+=("$pkg")
  done
  # `mesa` provides the real hardware Zink driver. The older `mesa-zink`
  # package conflicts with it on current Termux and points zink_dri.so at
  # kms_swrast (software), so only install it when explicitly requested and
  # when it does not replace mesa.
  pkg_installed mesa || pkgs+=(mesa)
  if [[ ${NOCTALIA_USE_MESA_ZINK:-0} == 1 ]] && ! pkg_installed mesa-zink; then
    if apt install -s -y mesa-zink 2>/dev/null | grep -q '^Remv mesa '; then
      warn "skipping mesa-zink: it would replace mesa (hardware Zink)"
    else
      pkgs+=(mesa-zink)
    fi
  fi
  [[ -e "$PREFIX/lib/dri/zink_dri.so" ]] || pkgs+=(mesa)
  command -v patchelf >/dev/null 2>&1 || pkgs+=(patchelf)
  command -v proot-distro >/dev/null 2>&1 || pkgs+=(proot-distro)
  command -v dpkg >/dev/null 2>&1 || pkgs+=(dpkg)
  command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 || pkgs+=(curl)

  if ((${#pkgs[@]})); then
    apt update || warn "apt update failed"
    info "installing Termux HWA packages: ${pkgs[*]}"
    if ! apt_install "${pkgs[@]}"; then
      warn "batch install failed; retrying packages one by one"
      for pkg in "${pkgs[@]}"; do
        info "installing Termux package: $pkg"
        apt_install "$pkg" || warn "could not install $pkg"
      done
    fi
  fi

  if [[ ! -e "$PREFIX/glibc/lib/ld-linux-aarch64.so.1" ]]; then
    if ! pkg_installed glibc-repo; then
      info "installing glibc-repo"
      apt_install glibc-repo || warn "could not install glibc-repo"
      apt update || warn "apt update failed"
    fi
    info "installing glibc-runner"
    apt_install glibc-runner || warn "could not install glibc-runner"
  fi
}

# The Termux session clients (GTK, Xwayland, etc.) use the Bionic KGSL Mesa
# stack. Install it when the device exposes KGSL and it is missing.
ensure_session_kgsl() {
  kgsl_present || return 0
  [[ -f "$PREFIX/opt/mesa-kgsl/lib/dri/kgsl_dri.so" ]] && return 0
  [[ ${NOCTALIA_SKIP_DEPS:-0} == 1 ]] && return 0
  local helper="$self_dir/termux-compat/install-freedreno-kgsl.sh"
  [[ -x $helper ]] || return 0
  info "installing the Termux KGSL Mesa stack for session clients"
  if ! "$helper"; then
    warn "could not install the Termux KGSL Mesa stack (session clients may use llvmpipe)"
  fi
}

declare -gA lib_paths_cache=()
declare -ga rootfs_lib_files=()
declare -ga FOUND_LIB_PATHS=()
rootfs_libs_scanned=""

rootfs_usable() {
  local rootfs="${1%/}"
  [[ -n $rootfs &&
     -x "$rootfs/usr/bin/noctalia" &&
     -e "$rootfs/lib/ld-linux-aarch64.so.1" &&
     -e "$rootfs/usr/lib/libstdc++.so.6" ]]
}

discover_rootfs() {
  local candidate
  for candidate in \
    "$PREFIX"/var/lib/proot-distro/installed-rootfs/* \
    "$PREFIX"/var/lib/proot-distro/containers/*/rootfs; do
    [[ -d $candidate ]] || continue
    if rootfs_usable "$candidate"; then
      printf '%s\n' "${candidate%/}"
      return 0
    fi
  done
  return 1
}

scan_rootfs_libs() {
  if [[ $rootfs_libs_scanned == "$ROOTFS" ]]; then
    return 0
  fi
  local dir file
  rootfs_lib_files=()
  lib_paths_cache=()
  for dir in "$ROOTFS/usr/lib" "$ROOTFS/usr/lib/aarch64-linux-gnu"; do
    [[ -d $dir ]] || continue
    for file in "$dir"/*; do
      [[ -e $file ]] || continue
      rootfs_lib_files+=("$file")
    done
  done
  rootfs_libs_scanned="$ROOTFS"
}

find_lib_paths() {
  local pattern="$1"
  local file base seen=":" out=""
  FOUND_LIB_PATHS=()
  if [[ -n ${lib_paths_cache[$pattern]+x} ]]; then
    if [[ -n ${lib_paths_cache[$pattern]} ]]; then
      mapfile -t FOUND_LIB_PATHS <<< "${lib_paths_cache[$pattern]%$'\n'}"
    fi
    return 0
  fi
  scan_rootfs_libs
  for file in ${rootfs_lib_files[@]+"${rootfs_lib_files[@]}"}; do
    base="${file##*/}"
    [[ $base == $pattern ]] || continue
    case "$seen" in
      *":$base:"*) continue ;;
    esac
    seen+="$base:"
    FOUND_LIB_PATHS+=("$file")
  done
  if ((${#FOUND_LIB_PATHS[@]})); then
    printf -v out '%s\n' "${FOUND_LIB_PATHS[@]}"
  fi
  lib_paths_cache[$pattern]="$out"
}

first_lib() {
  find_lib_paths "$1"
  ((${#FOUND_LIB_PATHS[@]})) || return 1
  printf '%s\n' "${FOUND_LIB_PATHS[0]}"
}

resolve_runtime_rootfs() {
  local discovered=""
  if [[ -n $rootfs_arg ]]; then
    ROOTFS="${rootfs_arg%/}"
    if ! rootfs_usable "$ROOTFS"; then
      if ((check_only)); then
        printf 'FAIL: rootfs is not usable: %s\n' "$ROOTFS" >&2
        return 1
      fi
      die "rootfs is not usable: $ROOTFS (need usr/bin/noctalia, lib/ld-linux-aarch64.so.1, usr/lib/libstdc++.so.6)"
    fi
    return 0
  fi

  if [[ -n ${NOCTALIA_ROOTFS:-} ]]; then
    ROOTFS="${NOCTALIA_ROOTFS%/}"
    if ! rootfs_usable "$ROOTFS"; then
      if ((check_only)); then
        printf 'FAIL: NOCTALIA_ROOTFS is not usable: %s\n' "$ROOTFS" >&2
        return 1
      fi
      die "NOCTALIA_ROOTFS is not usable: $ROOTFS"
    fi
    return 0
  fi

  discovered="$(discover_rootfs || true)"
  if [[ -z $discovered ]]; then
    if ((check_only)); then
      printf 'FAIL: no usable Noctalia rootfs found\n' >&2
      return 1
    fi
    return 1
  fi
  ROOTFS="$discovered"
  return 0
}

bootstrap_rootfs() {
  command -v proot-distro >/dev/null 2>&1 ||
    die "proot-distro is required for automatic rootfs bootstrap"
  local installed=0
  if [[ -d "$PREFIX/var/lib/proot-distro/installed-rootfs/archlinuxarm" ||
        -d "$PREFIX/var/lib/proot-distro/containers/archlinuxarm" ]]; then
    installed=1
  fi
  if ((installed)); then
    info "archlinuxarm rootfs already exists; repairing Noctalia package..."
  else
    # proot-distro derives the container name from the image reference:
    # menci/archlinuxarm -> archlinuxarm, so the login below still works.
    info "Installing the menci/archlinuxarm image with proot-distro..."
    proot-distro install menci/archlinuxarm ||
      die "proot-distro install menci/archlinuxarm failed"
  fi
  info "Installing Noctalia in archlinuxarm..."
  proot-distro login archlinuxarm -- \
    bash -lc 'pacman -Syu --noconfirm --disable-sandbox && pacman -S --needed --noconfirm --disable-sandbox noctalia' ||
    die "Noctalia installation in archlinuxarm failed"
}

# Install the glibc Mesa/Vulkan stack inside the Arch rootfs. The stock
# vulkan-freedreno is DRM-only, but it is still needed for vulkaninfo and as a
# fallback; install_private_vulkan replaces the private copy with a KGSL build
# when one is available.
ensure_rootfs_packages() {
  if [[ ${NOCTALIA_SKIP_ROOTFS_PACKAGES:-0} == 1 ]]; then
    info "skipping rootfs package installation (NOCTALIA_SKIP_ROOTFS_PACKAGES=1)"
    return 0
  fi
  command -v proot-distro >/dev/null 2>&1 || {
    warn "proot-distro not found; cannot install rootfs HWA packages automatically"
    return 0
  }
  local container=""
  case "$ROOTFS" in
    *"/containers/archlinuxarm/rootfs"|*"/installed-rootfs/archlinuxarm")
      container=archlinuxarm
      ;;
    *)
      warn "rootfs is not archlinuxarm; install mesa vulkan-freedreno vulkan-swrast vulkan-tools manually"
      return 0
      ;;
  esac
  local -a rootfs_pkgs=(
    mesa vulkan-freedreno vulkan-swrast vulkan-tools
    byacc bison flex cmake libdisplay-info
  )
  if proot-distro login "$container" -- \
       pacman -Q "${rootfs_pkgs[@]}" \
       >/dev/null 2>&1; then
    info "rootfs HWA packages already installed"
  else
    info "installing rootfs HWA packages: ${rootfs_pkgs[*]}"
    if ! proot-distro login "$container" -- \
         pacman -Sy --noconfirm --needed --disable-sandbox \
         "${rootfs_pkgs[@]}"; then
      warn "could not install rootfs HWA packages (continuing)"
    fi
  fi
  # mesa-utils provides eglinfo/es2_info for the HWA diagnostics. It is not
  # required for rendering, so a failure here is not fatal.
  if ! proot-distro login "$container" -- pacman -Q mesa-utils >/dev/null 2>&1; then
    proot-distro login "$container" -- \
      pacman -Sy --noconfirm --needed --disable-sandbox mesa-utils >/dev/null 2>&1 ||
      warn "could not install mesa-utils in the rootfs (diagnostics only)"
  fi
}

# Build a KGSL Turnip inside the Arch rootfs when the device exposes KGSL but
# neither the private glibc stack nor the rootfs package supports it.
ensure_kgsl_turnip() {
  kgsl_present || return 0
  find_kgsl_turnip >/dev/null 2>&1 && return 0
  if [[ ${NOCTALIA_SKIP_KGSL_BUILD:-0} == 1 ]]; then
    warn "no KGSL-capable Turnip and NOCTALIA_SKIP_KGSL_BUILD=1"
    return 1
  fi
  local builder="$self_dir/termux-compat/build-arch-turnip.sh"
  if [[ ! -x $builder ]]; then
    warn "KGSL Turnip builder missing: $builder"
    return 1
  fi
  case "$ROOTFS" in
    *"/containers/archlinuxarm/rootfs"|*"/installed-rootfs/archlinuxarm") ;;
    *)
      warn "cannot build KGSL Turnip for a non-archlinuxarm rootfs"
      return 1
      ;;
  esac
  info "no KGSL-capable Turnip found; building one inside archlinuxarm"
  info "  this can take several minutes and requires network access"
  if ! "$builder"; then
    warn "KGSL Turnip build failed; HWA may fall back to llvmpipe"
    return 1
  fi
  find_kgsl_turnip >/dev/null 2>&1
}

setup_private_runtime() {
  local pattern entry
  local -a missing_required=()

  mkdir -p "$priv_dir" "$libs_dir" "$egl_dir" "$vulkan_dir" "$termux_glibc_libs"

  # Locate the system Termux glibc loader (glibc-runner) before creating the
  # private copy. This function is also called from the main flow, but keep the
  # fallback here so setup_private_runtime works when invoked directly.
  if [[ -z ${SYSTEM_TERMUX_LOADER:-} ]]; then
    SYSTEM_TERMUX_LOADER="$(find_system_termux_loader || true)"
  fi
  if [[ -z ${SYSTEM_TERMUX_LOADER:-} ]]; then
    die "Termux glibc loader missing: checked $PREFIX/glibc/lib/ld-linux-aarch64.so.1 and other Termux glibc paths (install it with: apt install glibc-repo && apt update && apt install glibc-runner)"
  fi

  # Create a filtered Termux glibc libs directory (exclude ld scripts like
  # libc.so/libm.so to avoid "invalid ELF header"). COPY the loader instead of
  # symlinking it so its $ORIGIN becomes this private directory. Refresh the
  # symlinks on every run so glibc-runner updates are picked up.
  local f soname unversioned glibc_lib_dir
  glibc_lib_dir="$(dirname "$SYSTEM_TERMUX_LOADER")"
  for f in "$glibc_lib_dir"/*.so*; do
    [[ -e $f ]] || continue
    if head -c 4 "$f" 2>/dev/null | grep -q $'\x7fELF'; then
      if [[ "${f##*/}" == "ld-linux-aarch64.so.1" || "$f" -ef "$SYSTEM_TERMUX_LOADER" ]]; then
        if [[ ! -e "$termux_loader" || "$f" -nt "$termux_loader" ]]; then
          cp -f "$f" "$termux_loader"
          chmod 0755 "$termux_loader"
        fi
      else
        ln -sfn "$f" "$termux_glibc_libs/${f##*/}"
      fi
    fi
  done
  # Ensure the loader exists even if the system path was ld.so or another name.
  if [[ ! -e "$termux_loader" ]]; then
    cp -f "$SYSTEM_TERMUX_LOADER" "$termux_loader"
    chmod 0755 "$termux_loader"
  fi
  # Add unversioned soname symlinks (libc.so -> libc.so.6, libm.so -> libm.so.6).
  for soname in libc.so.6 libm.so.6 libpthread.so.0 librt.so.1 libdl.so.2 libgcc_s.so.1; do
    if [[ -e "$termux_glibc_libs/$soname" ]]; then
      unversioned="${soname%.*}"  # e.g., libc.so.6 -> libc.so
      ln -sfn "$soname" "$termux_glibc_libs/$unversioned"
    fi
  done

  for pattern in "${runtime_libs[@]}"; do
    find_lib_paths "$pattern"
    if ((${#FOUND_LIB_PATHS[@]} == 0)); then
      if required_lib "$pattern"; then
        missing_required+=("$pattern")
      else
        warn "rootfs does not provide $pattern; skipping private link"
      fi
      continue
    fi
    for entry in "${FOUND_LIB_PATHS[@]}"; do
      ln -sfn "$entry" "$libs_dir/${entry##*/}"
    done
  done

  if ((${#missing_required[@]})); then
    die "rootfs lacks required Mesa/runtime libraries: ${missing_required[*]}"
  fi

  local xml2=""
  xml2="$(first_lib 'libxml2.so.2' || true)"
  if [[ -z $xml2 ]]; then
    xml2="$(first_lib 'libxml2.so.16' || true)"
    if [[ -n $xml2 ]]; then
      info "private libxml2.so.2 compatibility: $xml2 (not global)"
    fi
  fi
  if [[ -n $xml2 ]]; then
    ln -sfn "$xml2" "$libs_dir/libxml2.so.2"
  else
    warn "rootfs has neither libxml2.so.2 nor libxml2.so.16"
  fi

  local egl_lib="" vk_lib=""
  vk_lib="$(first_lib 'libvulkan_freedreno.so' || true)"

  # Prefer the native glibc mesa-kgsl tree only when it is actually complete.
  # Do not create a fake share/glvnd tree on a clean system: otherwise
  # write_runtime_env would pick the glibc branch with non-existent lib/dri.
  local glibc_mesa_kgsl="/data/data/com.termux/files/usr/glibc/opt/mesa-kgsl"
  local glibc_egl_dir="$glibc_mesa_kgsl/share/glvnd/egl_vendor.d"
  local glibc_vulkan_dir="$glibc_mesa_kgsl/share/vulkan/icd.d"
  local have_glibc_mesa=0
  [[ -d "$glibc_mesa_kgsl/lib/dri" ]] && have_glibc_mesa=1
  if ((have_glibc_mesa)); then
    mkdir -p "$glibc_egl_dir" "$glibc_vulkan_dir"
  fi

  # Use the real libEGL_mesa.so.0 from the selected rootfs directly.
  local rootfs_egl_lib="$ROOTFS/usr/lib/libEGL_mesa.so.0"
  egl_lib="$rootfs_egl_lib"

  if [[ -f $egl_lib ]]; then
    printf '{"file_format_version":"1.0.0","ICD":{"library_path":"%s"}}\n' \
      "$egl_lib" >"$egl_dir/50_mesa.json"
    if ((have_glibc_mesa)); then
      printf '{"file_format_version":"1.0.0","ICD":{"library_path":"%s"}}\n' \
        "$egl_lib" >"$glibc_egl_dir/50_mesa.json"
    fi
  else
    warn "rootfs does not provide libEGL_mesa.so.0; EGL manifest not written"
  fi

  # Vulkan ICD: prefer the native glibc mesa-kgsl Turnip when present.
  local glibc_vk_lib="$glibc_mesa_kgsl/lib/libvulkan_freedreno.so"
  if [[ -f $glibc_vk_lib ]]; then
    # api_version 1.4.363 - matches what Turnip KGSL reports for Adreno 735
    # TU_DEBUG=noconform,sysmem enables Vulkan 1.3+ features required by Zink
    printf '{"file_format_version":"1.0.0","ICD":{"library_path":"%s","api_version":"1.4.363"}}\n' \
      "$glibc_vk_lib" >"$vulkan_dir/freedreno_icd.aarch64.json"
    if ((have_glibc_mesa)); then
      printf '{"file_format_version":"1.0.0","ICD":{"library_path":"%s","api_version":"1.4.363"}}\n' \
        "$glibc_vk_lib" >"$glibc_vulkan_dir/freedreno_icd.aarch64.json"
    fi
  elif [[ -n $vk_lib ]]; then
    # Fallback to the rootfs Vulkan ICD.
    printf '{"file_format_version":"1.0.0","ICD":{"library_path":"%s"}}\n' \
      "$vk_lib" >"$vulkan_dir/freedreno_icd.aarch64.json"
    if ((have_glibc_mesa)); then
      printf '{"file_format_version":"1.0.0","ICD":{"library_path":"%s"}}\n' \
        "$vk_lib" >"$glibc_vulkan_dir/freedreno_icd.aarch64.json"
    fi
  else
    warn "no libvulkan_freedreno.so found; Vulkan ICD not written"
  fi
}

setup_assets_links() {
  local assets="$ROOTFS/usr/share/noctalia/assets"
  if [[ ! -d $assets ]]; then
    warn "rootfs does not provide Noctalia assets: $assets"
    return 0
  fi
  # Noctalia resolves its bundle relative to the glibc loader (the direct
  # loader is the default), so expose the rootfs assets under the Termux
  # glibc prefix. The private fallback binary uses its own libexec prefix.
  mkdir -p "$PREFIX/glibc/lib" "$PREFIX/glibc/share/noctalia" \
    "$priv_dir/share/noctalia" || {
    warn "cannot create Noctalia asset directories"
    return 0
  }
  ln -sfn "$assets" "$PREFIX/glibc/lib/assets"
  ln -sfn "$assets" "$PREFIX/glibc/share/noctalia/assets"
  ln -sfn "$assets" "$priv_dir/assets"
  ln -sfn "$assets" "$priv_dir/share/noctalia/assets"
  info "linked Noctalia assets: $assets"
}

runtime_rpath() {
  local rpath="$libs_dir:$termux_glibc_libs:/data/data/com.termux/files/usr/glibc/opt/mesa-kgsl/lib:$ROOTFS/usr/lib:$ROOTFS/lib"
  local dir
  for dir in "$ROOTFS/usr/lib/aarch64-linux-gnu" \
             "$ROOTFS/lib/aarch64-linux-gnu"; do
    [[ -d $dir ]] && rpath="$rpath:$dir"
  done
  printf '%s\n' "$rpath"
}

# Pick a private glibc Vulkan ICD. Never return a manifest from
# $PREFIX/share/vulkan/icd.d: those point at Bionic Termux libraries and cannot
# be loaded by the glibc Mesa/Zink stack.
find_vulkan_icd() {
  local f
  for f in \
    "$vulkan_dir/freedreno_icd.aarch64.json" \
    "$vulkan_dir/lvp_icd.aarch64.json"; do
    [[ -f $f ]] && { printf '%s\n' "$f"; return 0; }
  done
  return 1
}

install_egl_kopper() {
  local helper="$self_dir/termux-compat/install-egl-kopper.sh"
  local prebuilt="$self_dir/termux-compat/prebuilt/libEGL_mesa_kopper.prebuilt"
  local target="$ROOTFS/usr/lib/libEGL_mesa.so.0.0.0"
  if [[ ! -x $helper ]]; then
    die "EGL kopper helper missing or not executable: $helper (re-clone the repository)"
  fi
  if [[ ! -f $prebuilt ]]; then
    die "patched libEGL prebuilt missing: $prebuilt (re-clone the repository)"
  fi
  if ! "$helper" "$ROOTFS"; then
    die "could not install the patched libEGL; Noctalia would render black"
  fi
  if ! grep -aq mango-egl-kopper "$target" 2>/dev/null; then
    die "patched libEGL verification failed: $target (expected marker mango-egl-kopper)"
  fi
  # The prebuilt links against the exact rootfs libgallium name. Catch a rootfs
  # Mesa upgrade before it shows up as a black window at runtime.
  if command -v readelf >/dev/null 2>&1; then
    local needed_gallium
    needed_gallium="$(readelf -d "$prebuilt" 2>/dev/null |
      sed -n 's/.*NEEDED.*\[\(libgallium[^]]*\)\].*/\1/p' | head -1)"
    if [[ -n $needed_gallium &&
          ! -e "$ROOTFS/usr/lib/$needed_gallium" &&
          ! -e "$libs_dir/$needed_gallium" ]]; then
      die "rootfs Mesa version mismatch: $needed_gallium not found; install the matching Mesa in the rootfs or rebuild termux-compat/prebuilt/libEGL_mesa_kopper.prebuilt"
    fi
  fi
  info "patched libEGL verified: $target"
}

# Install the patched libEGL into the private runtime as well. The private EGL
# manifest is what runtime.env exposes to Noctalia, so the glibc process never
# falls back to an unpatched libEGL from the rootfs or the stock Termux tree.
install_private_egl() {
  local prebuilt="$self_dir/termux-compat/prebuilt/libEGL_mesa_kopper.prebuilt"
  local dst="$libs_dir/libEGL_mesa.so.0.0.0"
  local link="$libs_dir/libEGL_mesa.so.0"
  local manifest="$egl_dir/50_mesa.json"

  [[ -f $prebuilt ]] || die "patched libEGL prebuilt missing: $prebuilt (re-clone the repository)"
  mkdir -p "$libs_dir" "$egl_dir"
  install -m 0755 "$prebuilt" "$dst"
  ln -sfn "${dst##*/}" "$link"
  printf '{"file_format_version":"1.0.0","ICD":{"library_path":"%s"}}\n' \
    "$link" >"$manifest"
  if ! grep -aq mango-egl-kopper "$dst" 2>/dev/null; then
    die "private libEGL verification failed: $dst (expected marker mango-egl-kopper)"
  fi
  info "private patched libEGL: $link"
}

# Check the direct NEEDED entries of a private glibc driver and link any
# dependency that is already present in the rootfs/glibc Mesa tree into
# rootfs-libs. Bionic paths are rejected explicitly.
verify_glibc_elf() {
  local file="$1" needed dir found
  command -v readelf >/dev/null 2>&1 || return 0
  while IFS= read -r needed; do
    [[ -n $needed ]] || continue
    [[ -e "$libs_dir/$needed" || -e "$termux_glibc_libs/$needed" ]] && continue
    found=""
    for dir in "$PREFIX/glibc/opt/mesa-kgsl/lib" "$ROOTFS/usr/lib" "$ROOTFS/lib" \
               "$ROOTFS/usr/lib/aarch64-linux-gnu"; do
      if [[ -e "$dir/$needed" ]]; then
        ln -sfn "$dir/$needed" "$libs_dir/$needed"
        found=1
        break
      fi
    done
    if [[ -z $found ]]; then
      warn "missing glibc dependency for $(basename "$file"): $needed"
    fi
  done < <(readelf -d "$file" 2>/dev/null | sed -n 's/.*NEEDED.*\[\(.*\)\].*/\1/p')
  if readelf -d "$file" 2>/dev/null | grep -q '/data/data/com.termux/files/usr/lib'; then
    warn "Bionic RUNPATH entry in $(basename "$file")"
  fi
}

# Copy glibc Vulkan drivers into rootfs-libs, patch their RPATH/RUNPATH to the
# private runtime, and create private glibc ICD manifests. runtime.env points
# only at these manifests; the Bionic manifests in $PREFIX/share/vulkan/icd.d
# must never reach the glibc Mesa stack.
install_private_vulkan() {
  local candidate f freedreno_src="" lvp_src="" private_driver

  # A KGSL device must get a KGSL-capable Turnip; a DRM-only rootfs build
  # silently fails to see /dev/kgsl-3d0 and makes Zink fall back to llvmpipe.
  if kgsl_present; then
    freedreno_src="$(find_kgsl_turnip || true)"
    if [[ -z $freedreno_src ]]; then
      warn "KGSL device detected (/dev/kgsl-3d0) but no KGSL-capable Turnip was found"
      warn "  hardware acceleration will not work until the KGSL Turnip is installed"
    fi
  fi
  if [[ -z $freedreno_src ]]; then
    for candidate in \
      "$PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_freedreno.so" \
      "$ROOTFS/usr/lib/libvulkan_freedreno.so"; do
      [[ -f $candidate ]] && { freedreno_src="$candidate"; break; }
    done
  fi
  for candidate in \
    "$PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_lvp.so" \
    "$ROOTFS/usr/lib/libvulkan_lvp.so"; do
    [[ -f $candidate ]] && { lvp_src="$candidate"; break; }
  done
  # Best-effort lvp fallback for non-Adreno devices. This is a small package
  # and can be skipped with NOCTALIA_SKIP_ROOTFS_PACKAGES=1.
  if [[ -z $lvp_src && ${NOCTALIA_SKIP_ROOTFS_PACKAGES:-0} != 1 ]] &&
     command -v proot-distro >/dev/null 2>&1 &&
     [[ $ROOTFS == *"/containers/archlinuxarm/rootfs" ||
        $ROOTFS == *"/installed-rootfs/archlinuxarm" ]]; then
    info "installing vulkan-swrast in the rootfs for the lvp fallback"
    proot-distro login archlinuxarm -- pacman -S --needed --noconfirm --disable-sandbox vulkan-swrast ||
      warn "could not install vulkan-swrast in the rootfs"
    if [[ -f "$ROOTFS/usr/lib/libvulkan_lvp.so" ]]; then
      lvp_src="$ROOTFS/usr/lib/libvulkan_lvp.so"
    fi
  fi

  mkdir -p "$vulkan_dir" "$libs_dir/dri" "$libs_dir/gbm"

  if [[ -n $freedreno_src ]]; then
    private_driver="$libs_dir/libvulkan_freedreno.so"
    # setup_private_runtime creates a symlink to the rootfs package; remove it
    # first so cp writes a real private copy and never overwrites the rootfs.
    rm -f "$private_driver"
    cp -f "$freedreno_src" "$private_driver"
    chmod 0755 "$private_driver"
    if command -v patchelf >/dev/null 2>&1; then
      if ! env -u LD_LIBRARY_PATH patchelf --force-rpath \
           --set-rpath "$(runtime_rpath)" "$private_driver"; then
        warn "patchelf could not set RPATH on $private_driver"
      fi
    fi
    verify_glibc_elf "$private_driver"
    printf '{"file_format_version":"1.0.1","ICD":{"library_path":"%s","api_version":"1.4.363"}}\n' \
      "$private_driver" >"$vulkan_dir/freedreno_icd.aarch64.json"
    info "private glibc Turnip ICD: $private_driver"
    if kgsl_present && ! driver_supports_kgsl "$private_driver"; then
      warn "private Turnip has no KGSL support: $private_driver"
      warn "  Zink will not see /dev/kgsl-3d0 and may fall back to llvmpipe"
    elif driver_supports_kgsl "$private_driver"; then
      info "private Turnip has KGSL support: $(detect_gpu_model)"
    fi
  else
    warn "no glibc libvulkan_freedreno.so found; hardware Vulkan unavailable"
  fi

  if [[ -n $lvp_src ]]; then
    rm -f "$libs_dir/libvulkan_lvp.so"
    cp -f "$lvp_src" "$libs_dir/libvulkan_lvp.so"
    chmod 0755 "$libs_dir/libvulkan_lvp.so"
    if command -v patchelf >/dev/null 2>&1; then
      env -u LD_LIBRARY_PATH patchelf --force-rpath \
        --set-rpath "$(runtime_rpath)" "$libs_dir/libvulkan_lvp.so" ||
        warn "patchelf could not set RPATH on libvulkan_lvp.so"
    fi
    verify_glibc_elf "$libs_dir/libvulkan_lvp.so"
    printf '{"file_format_version":"1.0.0","ICD":{"library_path":"%s"}}\n' \
      "$libs_dir/libvulkan_lvp.so" >"$vulkan_dir/lvp_icd.aarch64.json"
    info "private glibc lavapipe ICD: $libs_dir/libvulkan_lvp.so"
  else
    warn "no glibc libvulkan_lvp.so found; lvp fallback unavailable"
    warn "  for non-Adreno devices: proot-distro login archlinuxarm -- pacman -S --needed --noconfirm vulkan-swrast"
  fi

  # Private glibc DRI drivers. The rootfs Mesa matches the patched libEGL;
  # the native glibc Mesa tree supplies anything the rootfs does not provide
  # (the last candidate wins for duplicate names).
  for candidate in "$PREFIX/glibc/opt/mesa-kgsl/lib/dri" "$ROOTFS/usr/lib/dri"; do
    [[ -d $candidate ]] || continue
    for f in "$candidate"/*.so*; do
      [[ -e $f ]] || continue
      ln -sfn "$f" "$libs_dir/dri/${f##*/}"
    done
  done

  # Private glibc GBM backends.
  for candidate in "$PREFIX/glibc/opt/mesa-kgsl/lib/gbm" "$ROOTFS/usr/lib/gbm"; do
    [[ -d $candidate ]] || continue
    for f in "$candidate"/*.so*; do
      [[ -e $f ]] || continue
      ln -sfn "$f" "$libs_dir/gbm/${f##*/}"
    done
  done
}

# Fail early with an actionable message when the Termux/rootfs graphics stack
# is incomplete. This prevents a silent fallback to swrast/llvmpipe.
require_graphics_stack() {
  local -a missing=()
  [[ -e "$PREFIX/lib/dri/zink_dri.so" ]] || \
    missing+=("mesa ($PREFIX/lib/dri/zink_dri.so missing)")
  local have_vk=0 f
  for f in \
    "$PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_freedreno.so" \
    "$ROOTFS/usr/lib/libvulkan_freedreno.so" \
    "$PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_lvp.so" \
    "$ROOTFS/usr/lib/libvulkan_lvp.so"; do
    [[ -f $f ]] && have_vk=1
  done
  ((have_vk)) || \
    missing+=("glibc Vulkan ICD (rootfs libvulkan_freedreno.so or libvulkan_lvp.so missing)")
  if [[ ! -e "$ROOTFS/usr/lib/libEGL_mesa.so.0.0.0" &&
        ! -e "$ROOTFS/usr/lib/libEGL_mesa.so.0" ]]; then
    missing+=("rootfs Mesa EGL ($ROOTFS/usr/lib/libEGL_mesa.so.0 missing)")
  fi
  if ((${#missing[@]})); then
    warn "graphics stack is incomplete: ${missing[*]}"
    warn "  Termux: apt install -y x11-repo tur-repo && apt update && apt install -y mesa mesa-vulkan-icd-freedreno mesa-vulkan-icd-swrast mesa-zink vulkan-tools"
    warn "  rootfs: proot-distro login archlinuxarm -- pacman -S mesa vulkan-freedreno vulkan-swrast vulkan-tools"
    warn "  continuing; run 'mango-termux --gpu-probe --check' after fixing the packages"
  fi
  if kgsl_present; then
    if find_kgsl_turnip >/dev/null 2>&1; then
      info "KGSL Turnip available: $(find_kgsl_turnip)"
    else
      warn "KGSL device present but no KGSL-capable Turnip found"
      warn "  run: $self_dir/termux-compat/build-arch-turnip.sh"
      warn "  or set NOCTALIA_SKIP_KGSL_BUILD=1 to skip the automatic build"
    fi
    if [[ ! -f "$PREFIX/opt/mesa-kgsl/lib/dri/kgsl_dri.so" ]]; then
      warn "KGSL Mesa stack not found: $PREFIX/opt/mesa-kgsl/lib/dri/kgsl_dri.so"
      warn "  session GL clients may fall back to llvmpipe; run: $self_dir/termux-compat/install-freedreno-kgsl.sh"
    fi
  fi
  local rootfs_vk="$ROOTFS/usr/lib/libvulkan_freedreno.so"
  if [[ -f $rootfs_vk ]] && ! driver_supports_kgsl "$rootfs_vk"; then
    info "rootfs Turnip is DRM-only (no /dev/kgsl-3d0); a KGSL Turnip is required on this device"
  fi
}

write_runtime_env() {
  local runtime_env="$priv_dir/runtime.env"
  local tmp has_qt=0 qml="" qt_plugin="" qt_platform=""
  local gpu_model low_end=0 kgsl=0 tu_debug present_mode
  local freedreno_icd="$vulkan_dir/freedreno_icd.aarch64.json"
  local lvp_icd="$vulkan_dir/lvp_icd.aarch64.json"
  local selected_vk="" software_fallback=0 hwa=0 driver_kgsl=0

  if command -v readelf >/dev/null 2>&1 &&
     readelf -d "$ROOTFS/usr/bin/noctalia" 2>/dev/null |
       grep -q 'NEEDED.*libQt6'; then
    has_qt=1
  fi
  if ((has_qt)); then
    if [[ -d "$ROOTFS/usr/lib/qt6/qml" ]]; then
      qml="$ROOTFS/usr/lib/qt6/qml"
    fi
    if [[ -d "$ROOTFS/usr/lib/qt6/plugins" ]]; then
      qt_plugin="$ROOTFS/usr/lib/qt6/plugins"
    fi
    if [[ -d "$ROOTFS/usr/lib/qt6/plugins/platforms" ]]; then
      qt_platform="$ROOTFS/usr/lib/qt6/plugins/platforms"
    fi
  fi

  gpu_model="$(detect_gpu_model)"
  gpu_is_low_end "$gpu_model" && low_end=1
  kgsl_present && kgsl=1

  if [[ -f $freedreno_icd ]]; then
    selected_vk="$freedreno_icd"
    local vk_lib=""
    vk_lib="$(icd_library_path "$freedreno_icd" || true)"
    if [[ -n $vk_lib ]] && driver_supports_kgsl "$vk_lib"; then
      driver_kgsl=1
    fi
  fi
  if ((kgsl && !driver_kgsl)); then
    # A KGSL device without a KGSL Turnip cannot use the GPU. Prefer the
    # explicit lavapipe fallback so Noctalia still starts, but make the
    # degradation loud and visible in the environment.
    if [[ -f $lvp_icd ]]; then
      selected_vk="$lvp_icd"
      software_fallback=1
    fi
  elif [[ -n $selected_vk ]]; then
    hwa=1
  elif [[ -f $lvp_icd ]]; then
    selected_vk="$lvp_icd"
    software_fallback=1
  fi

  tu_debug="${NOCTALIA_TU_DEBUG:-}"
  if [[ -z $tu_debug ]]; then
    if ((low_end)); then
      # Adreno 610/A6xx: noconform is required so Turnip does not hide the
      # Vulkan features Zink needs. Do not force sysmem on 6xx (it costs GMEM).
      tu_debug="noconform"
    else
      # Adreno 7xx: sysmem avoids the black-screen wl_shm path on this stack.
      tu_debug="noconform,sysmem"
    fi
  fi
  present_mode="${NOCTALIA_PRESENT_MODE:-${MESA_VK_WSI_PRESENT_MODE:-fifo}}"

  tmp="$(mktemp "$TMPDIR/.runtime.env.XXXXXX")"
  {
    printf 'export NOCTALIA_ROOTFS=%q\n' "$ROOTFS"
    printf 'export NOCTALIA_LOADER=%q\n' "$termux_loader"
    printf 'export NOCTALIA_RPATH=%q\n' "$(runtime_rpath)"
    printf 'export NOCTALIA_NATIVE_BIN=%q\n' "$native_bin"
    printf 'export NOCTALIA_ASSETS_DIR=%q\n' "$ROOTFS/usr/share/noctalia/assets"
    printf 'export NOCTALIA_TERMUX_GLIBC_LIBS=%q\n' "$termux_glibc_libs"
    printf 'export NOCTALIA_EGL_LIB=%q\n' "$libs_dir/libEGL_mesa.so.0"
    printf 'export NOCTALIA_EGL_MANIFEST=%q\n' "$egl_dir/50_mesa.json"
    # Use native patched binary by default to avoid rootfs binary's RUNPATH issues
    printf 'export NOCTALIA_DIRECT_LOADER=0\n'
    # Always use the private runtime; never fall back to Bionic $PREFIX paths.
    printf 'export NOCTALIA_EGL_DIR=%q\n' "$egl_dir"
    printf 'export NOCTALIA_EGL_VENDOR_FILENAMES=%q\n' "$egl_dir/50_mesa.json"
    printf 'export NOCTALIA_LIBGL_DRIVERS=%q\n' "$libs_dir/dri"
    printf 'export NOCTALIA_GBM_BACKENDS=%q\n' "$libs_dir/gbm"
    printf 'export __EGL_VENDOR_LIBRARY_DIRS=%q\n' "$egl_dir"
    printf 'export LIBGL_DRIVERS_PATH=%q\n' "$libs_dir/dri"
    printf 'export GBM_BACKENDS_PATH=%q\n' "$libs_dir/gbm"
    printf 'export MESA_LOADER_DRIVER_OVERRIDE=zink\n'
    printf 'export GALLIUM_DRIVER=zink\n'
    printf 'export TU_DEBUG=%q\n' "$tu_debug"
    printf 'export MESA_VK_WSI_PRESENT_MODE=%q\n' "$present_mode"
    # Zink descriptor mode: lazy avoids descriptor pool exhaustion issues.
    printf 'export ZINK_DESCRIPTORS=lazy\n'
    printf 'export LIBGL_ALWAYS_INDIRECT=0\n'
    printf 'export LIBGL_ALWAYS_SOFTWARE=0\n'
    # The KGSL Turnip Vulkan WSI crashes while creating the native dmabuf
    # swapchain (SIGBUS in vkCreateWaylandSurfaceKHR/vkCreateSwapchainKHR).
    # Force Mesa's software WSI *presentation* path: rendering still goes
    # through Zink/Turnip on the GPU, but the rendered image is copied to a
    # wl_shm buffer for the compositor instead of using the broken dmabuf
    # swapchain. This does not enable llvmpipe/softpipe.
    printf 'export MESA_VK_WSI_DEBUG=sw\n'
    printf 'export NOCTALIA_GPU_MODEL=%q\n' "$gpu_model"
    printf 'export NOCTALIA_LOW_END_GPU=%d\n' "$low_end"
    printf 'export NOCTALIA_KGSL=%d\n' "$kgsl"
    printf 'export NOCTALIA_DRIVER_KGSL=%d\n' "$driver_kgsl"
    printf 'export NOCTALIA_HWA=%d\n' "$hwa"
    if ((software_fallback)); then
      printf 'export LIBGL_ALWAYS_SOFTWARE=1\n'
      printf 'export MESA_LOADER_DRIVER_OVERRIDE=llvmpipe\n'
      printf 'export GALLIUM_DRIVER=llvmpipe\n'
      printf 'export NOCTALIA_SOFTWARE_FALLBACK=1\n'
    fi
    if [[ -n $selected_vk ]]; then
      printf 'export VK_ICD_FILENAMES=%q\n' "$selected_vk"
      printf 'export VK_DRIVER_FILES=%q\n' "$selected_vk"
    fi
    printf 'export NOCTALIA_VULKAN_DIR=%q\n' "$vulkan_dir"
    if [[ -f $freedreno_icd ]]; then
      printf 'export NOCTALIA_VULKAN_FREEDRENO=%q\n' "$freedreno_icd"
    fi
    if [[ -f $lvp_icd ]]; then
      printf 'export NOCTALIA_VULKAN_LVP=%q\n' "$lvp_icd"
    fi
    printf 'export NOCTALIA_HAS_QT=%d\n' "$has_qt"
    if ((has_qt)); then
      if [[ -n $qml ]]; then
        printf 'NOCTALIA_QML_IMPORT=%q\n' "$qml"
      fi
      if [[ -n $qt_plugin ]]; then
        printf 'NOCTALIA_QT_PLUGIN=%q\n' "$qt_plugin"
      fi
      if [[ -n $qt_platform ]]; then
        printf 'NOCTALIA_QT_PLATFORM_PLUGIN=%q\n' "$qt_platform"
      fi
      printf 'NOCTALIA_QML_CACHE=%q\n' "$HOME/.cache/noctalia/qmlcache"
      printf 'NOCTALIA_QT_LOGGING=%q\n' '*.debug=false'
    fi
  } >"$tmp"
  chmod 0644 "$tmp"
  if [[ -f $runtime_env ]] && cmp -s "$tmp" "$runtime_env"; then
    rm -f "$tmp"
    chmod 0644 "$runtime_env" 2>/dev/null || true
    info "runtime env is up to date: $runtime_env"
    return 0
  fi
  mv -f "$tmp" "$runtime_env"
  info "wrote runtime env: $runtime_env"
  if ((software_fallback && kgsl)); then
    warn "KGSL is present but the private Turnip has no KGSL support; using llvmpipe"
    warn "  repair: termux-compat/build-arch-turnip.sh, then rerun this installer"
  fi
}

build_patched_cache() {
  local libstdcpp rpath tmp
  if ! command -v patchelf >/dev/null 2>&1; then
    warn "patchelf not found; patched fallback cache was not built"
    warn "  install it with: apt install patchelf"
    return 0
  fi

  # Use Arch rootfs libstdc++ for versioned symbols (GLIBCXX_3.4.35),
  # but Termux glibc for libc/libm/libgcc_s/ld-linux via RPATH order
  libstdcpp="$(readlink -f "$ROOTFS/usr/lib/libstdc++.so.6")"
  rpath="$(runtime_rpath)"

  if [[ -x $native_bin && -f $native_stamp ]] &&
     [[ "$(<"$native_stamp")" == "$ROOTFS" ]] &&
     [[ $native_bin -nt $ROOTFS/usr/bin/noctalia ]] &&
     [[ $native_bin -nt $libstdcpp ]] &&
     [[ $native_bin -nt $termux_loader ]]; then
    info "patched fallback cache is up to date"
    return 0
  fi

  mkdir -p "$priv_dir"
  tmp="$(mktemp "$priv_dir/.noctalia-native.XXXXXX")"
  if ! cp "$ROOTFS/usr/bin/noctalia" "$tmp"; then
    rm -f "$tmp"
    warn "cannot copy $ROOTFS/usr/bin/noctalia; patched fallback not built"
    return 0
  fi
  chmod 0755 "$tmp"
  if ! env -u LD_LIBRARY_PATH patchelf --set-interpreter "$termux_loader" --force-rpath \
       --set-rpath "$rpath" "$tmp"; then
    rm -f "$tmp"
    warn "patchelf failed to patch the fallback binary"
    return 0
  fi
  if ! env -u LD_LIBRARY_PATH patchelf --replace-needed libstdc++.so.6 "$libstdcpp" "$tmp"; then
    rm -f "$tmp"
    warn "patchelf failed to pin rootfs libstdc++"
    return 0
  fi
  # Add our EGL wrapper library to intercept eglChooseConfig/eglGetConfigs for 8-bit RGBA8888
  if ! env -u LD_LIBRARY_PATH patchelf --add-needed "$ROOTFS/usr/lib/libEGL_mesa.so.0" "$tmp"; then
    rm -f "$tmp"
    warn "patchelf failed to add libEGL_mesa_wrap.so"
    return 0
  fi
  mv -f "$tmp" "$native_bin"
  printf '%s\n' "$ROOTFS" >"$native_stamp"
  info "built patched fallback cache: $native_bin"
}

emit_launcher() {
  local out="$1"
  local launcher_shell="$PREFIX/bin/fish"
  if [[ ! -x $launcher_shell ]]; then
    launcher_shell="$PREFIX/bin/bash"
  fi
  {
    cat <<'LAUNCHER_HEAD'
#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

LAUNCHER_HEAD
    printf 'PREFIX=%q\n' "$PREFIX"
    printf 'HOME=%q\n' "${HOME:-$PREFIX/home}"
    printf 'SHELL=%q\n' "$launcher_shell"
    cat <<'LAUNCHER_BODY'
TMPDIR="$PREFIX/tmp"
XDG_RUNTIME_DIR="$PREFIX/tmp"
PATH="$PREFIX/bin:/system/bin:/system/xbin"

clear_foreign_env() {
  unset LD_LIBRARY_PATH LD_PRELOAD LIBGL_DRIVERS_PATH GBM_BACKENDS_PATH \
    MESA_LOADER_DRIVER_OVERRIDE GALLIUM_DRIVER VK_DRIVER_FILES \
    VK_ICD_FILENAMES __EGL_VENDOR_LIBRARY_DIRS \
    __EGL_VENDOR_LIBRARY_FILENAMES FD_KGSL_DMABUF EGL_PLATFORM \
    vblank_mode ZINK_DEBUG QML2_IMPORT_PATH QML_IMPORT_PATH \
    QML_DISK_CACHE_PATH QSG_RHI_BACKEND QT_QUICK_BACKEND \
    QT_PLUGIN_PATH QT_QPA_PLATFORM_PLUGIN_PATH QT_LOGGING_RULES \
    GTK_IM_MODULE GTK_IM_MODULES QT_IM_MODULE QT_IM_MODULES \
    SDL_IM_MODULE GLFW_IM_MODULE XMODIFIERS INPUT_METHOD \
    XKB_CONFIG_EXTRA_PATH XKB_DEFAULT_LAYOUT XKB_DEFAULT_VARIANT \
    XKB_DEFAULT_OPTIONS XKB_DEFAULT_RULES XKB_DEFAULT_MODEL \
    XKB_CONFIG_ROOT
  local name
  while IFS= read -r name; do
    unset "$name"
  done < <(compgen -v PROOT_ || true)
}

inherit_wayland="${WAYLAND_DISPLAY-}"
inherit_signature="${MANGO_INSTANCE_SIGNATURE-}"
inherit_display="${DISPLAY-}"
requested_rootfs="${NOCTALIA_ROOTFS-}"

fixed_prefix="$PREFIX"
fixed_home="$HOME"
fixed_shell="$SHELL"

session="$PREFIX/tmp/mango-session.env"
if [[ -f $session ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$session"
  set +a
fi

if [[ -n $inherit_wayland ]]; then
  export WAYLAND_DISPLAY="$inherit_wayland"
fi
if [[ -n $inherit_signature ]]; then
  export MANGO_INSTANCE_SIGNATURE="$inherit_signature"
fi
if [[ -n $inherit_display ]]; then
  export DISPLAY="$inherit_display"
fi

PREFIX="$fixed_prefix"
HOME="$fixed_home"
SHELL="$fixed_shell"
TMPDIR="$PREFIX/tmp"
XDG_RUNTIME_DIR="$PREFIX/tmp"
PATH="$PREFIX/bin:/system/bin:/system/xbin"

# Noctalia runs with rootfs/glibc XKB paths; native clients must use the
# Termux xkeyboard-config tree and the layout exported by run-mango.sh.
export_native_xkb() {
  if [[ -d $PREFIX/share/X11/xkb ]]; then
    export XKB_CONFIG_ROOT="$PREFIX/share/X11/xkb"
  fi
  export XKB_DEFAULT_LAYOUT="${XKB_DEFAULT_LAYOUT:-us,ru}"
  export XKB_DEFAULT_OPTIONS="${XKB_DEFAULT_OPTIONS:-grp:win_space_toggle}"
  export XKB_DEFAULT_RULES="${XKB_DEFAULT_RULES:-evdev}"
  export XKB_DEFAULT_MODEL="${XKB_DEFAULT_MODEL:-pc105}"
}
export_native_xkb

# Noctalia resolves $TERMINAL first. Keep an existing usable value; otherwise
# fall back to a terminal that is actually installed in the Termux prefix.
if [[ -z ${TERMINAL:-} || ! -x ${TERMINAL:-} ]]; then
  unset TERMINAL
  for candidate in "$PREFIX/bin/noctalia-terminal" foot kitty ghostty \
    alacritty wezterm xterm; do
    if [[ $candidate == /* ]]; then
      if [[ -x $candidate ]]; then
        TERMINAL="$candidate"
        break
      fi
    elif found="$(command -v "$candidate" 2>/dev/null)" && [[ -n $found ]]; then
      TERMINAL="$found"
      break
    fi
  done
fi
if [[ -n ${TERMINAL:-} && -x ${TERMINAL:-} ]]; then
  export TERMINAL
else
  unset TERMINAL
fi

export HOME PREFIX TMPDIR XDG_RUNTIME_DIR PATH SHELL TERMINAL

runtime_env="$PREFIX/libexec/mango-termux/runtime.env"
if [[ ! -f $runtime_env ]]; then
  printf 'error: missing runtime env: %s\n' "$runtime_env" >&2
  printf '  re-run install-noctalia-termux.sh\n' >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$runtime_env"

if [[ -n $requested_rootfs && ${requested_rootfs%/} != "$NOCTALIA_ROOTFS" ]]; then
  printf 'error: NOCTALIA_ROOTFS=%s does not match installed rootfs %s\n' \
    "$requested_rootfs" "$NOCTALIA_ROOTFS" >&2
  printf '  re-run install-noctalia-termux.sh to change the rootfs\n' >&2
  exit 1
fi

if [[ ! -d $NOCTALIA_ROOTFS || ! -x $NOCTALIA_ROOTFS/usr/bin/noctalia ]]; then
  printf 'error: installed rootfs is not usable: %s\n' "$NOCTALIA_ROOTFS" >&2
  printf '  re-run install-noctalia-termux.sh\n' >&2
  exit 1
fi
if [[ ! -e $NOCTALIA_LOADER ]]; then
  printf 'error: Termux glibc loader not found at %s\n' "$NOCTALIA_LOADER" >&2
  printf '  re-run install-noctalia-termux.sh\n' >&2
  exit 1
fi

# Save graphics vars from runtime.env BEFORE clear_foreign_env unsets them
_saved_mesa_loader="${MESA_LOADER_DRIVER_OVERRIDE:-}"
_saved_gallium_driver="${GALLIUM_DRIVER:-}"
_saved_vk_icd="${VK_ICD_FILENAMES:-}"
_saved_vk_driver_files="${VK_DRIVER_FILES:-}"
_saved_egl_vendor_dirs="${__EGL_VENDOR_LIBRARY_DIRS:-}"
_saved_libgl_drivers="${NOCTALIA_LIBGL_DRIVERS:-}"
_saved_gbm_backends="${NOCTALIA_GBM_BACKENDS:-}"
_saved_egl_dir="${NOCTALIA_EGL_DIR:-}"
_saved_egl_vendor_filenames_var="${NOCTALIA_EGL_VENDOR_FILENAMES:-}"
_saved_mesa_ext_override="${MESA_EXTENSION_OVERRIDE:-}"
_saved_zink_debug="${ZINK_DEBUG:-}"
_saved_tu_debug="${TU_DEBUG:-}"
_saved_mesa_vk_wsi_debug="${MESA_VK_WSI_DEBUG:-}"
_saved_mesa_vk_wsi_present="${MESA_VK_WSI_PRESENT_MODE:-}"

clear_foreign_env

# Restore saved graphics vars (glibc mesa-kgsl Turnip/Zink paths)
if [[ -n $_saved_mesa_loader ]]; then export MESA_LOADER_DRIVER_OVERRIDE="$_saved_mesa_loader"; fi
if [[ -n $_saved_gallium_driver ]]; then export GALLIUM_DRIVER="$_saved_gallium_driver"; fi
if [[ -n $_saved_vk_icd ]]; then export VK_ICD_FILENAMES="$_saved_vk_icd"; fi
if [[ -n $_saved_vk_driver_files ]]; then export VK_DRIVER_FILES="$_saved_vk_driver_files"; fi
if [[ -n $_saved_egl_vendor_dirs ]]; then export __EGL_VENDOR_LIBRARY_DIRS="$_saved_egl_vendor_dirs"; fi
# __EGL_VENDOR_LIBRARY_FILENAMES is derived from NOCTALIA_EGL_VENDOR_FILENAMES below
if [[ -n $_saved_libgl_drivers ]]; then export LIBGL_DRIVERS_PATH="$_saved_libgl_drivers"; fi
if [[ -n $_saved_gbm_backends ]]; then export GBM_BACKENDS_PATH="$_saved_gbm_backends"; fi
if [[ -n $_saved_egl_dir ]]; then export NOCTALIA_EGL_DIR="$_saved_egl_dir"; fi
if [[ -n $_saved_egl_vendor_filenames_var ]]; then export NOCTALIA_EGL_VENDOR_FILENAMES="$_saved_egl_vendor_filenames_var"; fi
if [[ -n $_saved_tu_debug ]]; then export TU_DEBUG="$_saved_tu_debug"; fi
if [[ -n $_saved_mesa_vk_wsi_debug ]]; then export MESA_VK_WSI_DEBUG="$_saved_mesa_vk_wsi_debug"; fi
if [[ -n $_saved_mesa_vk_wsi_present ]]; then export MESA_VK_WSI_PRESENT_MODE="$_saved_mesa_vk_wsi_present"; fi

# clear_foreign_env drops rootfs XKB state; restore the native values again.
export_native_xkb

export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
unset MESA_SHADER_CACHE_DISABLE MESA_GLSL_CACHE_DISABLE MESA_GLSL_VERSION_OVERRIDE
export MESA_SHADER_CACHE_DIR="$XDG_CACHE_HOME/mesa_shader_cache_noctalia"
export MESA_SHADER_CACHE_MAX_SIZE=256M

if [[ ${NOCTALIA_HAS_QT:-0} == 1 ]]; then
  export QT_LOGGING_RULES="${NOCTALIA_QT_LOGGING:-*.debug=false}"
  if [[ -n ${NOCTALIA_QML_CACHE:-} ]]; then
    export QML_DISK_CACHE_PATH="$NOCTALIA_QML_CACHE"
  fi
  if [[ -n ${NOCTALIA_QML_IMPORT:-} ]]; then
    export QML2_IMPORT_PATH="$NOCTALIA_QML_IMPORT"
    export QML_IMPORT_PATH="$NOCTALIA_QML_IMPORT"
  fi
  if [[ -n ${NOCTALIA_QT_PLUGIN:-} ]]; then
    export QT_PLUGIN_PATH="$NOCTALIA_QT_PLUGIN"
  fi
  if [[ -n ${NOCTALIA_QT_PLATFORM_PLUGIN:-} ]]; then
    export QT_QPA_PLATFORM_PLUGIN_PATH="$NOCTALIA_QT_PLATFORM_PLUGIN"
  fi
fi

if [[ -d $PREFIX/etc/fonts ]]; then
  export FONTCONFIG_PATH="$PREFIX/etc/fonts"
fi

export XDG_DATA_DIRS="$PREFIX/share"
export XDG_CONFIG_DIRS="$PREFIX/etc/xdg"
export NOCTALIA_ASSETS_DIR

if [[ -z ${TERM:-} || $TERM == dumb ]]; then
  TERM=xterm-256color
fi
export TERM
if [[ -d $PREFIX/share/terminfo ]]; then
  export TERMINFO="$PREFIX/share/terminfo"
fi
export XDG_SESSION_TYPE="${XDG_SESSION_TYPE:-wayland}"

# These point inside the rootfs and are required by Noctalia itself.  Child
# applications are started through noctalia-exec, which drops them again.

export __EGL_VENDOR_LIBRARY_DIRS="$NOCTALIA_EGL_DIR"
if [[ -n ${NOCTALIA_EGL_VENDOR_FILENAMES:-} ]]; then
  export __EGL_VENDOR_LIBRARY_FILENAMES="$NOCTALIA_EGL_VENDOR_FILENAMES"
fi
if [[ -n ${NOCTALIA_LIBGL_DRIVERS:-} ]]; then
  export LIBGL_DRIVERS_PATH="$NOCTALIA_LIBGL_DRIVERS"
fi
if [[ -n ${NOCTALIA_GBM_BACKENDS:-} ]]; then
  export GBM_BACKENDS_PATH="$NOCTALIA_GBM_BACKENDS"
fi
# Zink/Turnip (KGSL) driver overrides - critical for hardware acceleration
if [[ -n ${MESA_LOADER_DRIVER_OVERRIDE:-} ]]; then
  export MESA_LOADER_DRIVER_OVERRIDE="$MESA_LOADER_DRIVER_OVERRIDE"
fi
if [[ -n ${GALLIUM_DRIVER:-} ]]; then
  export GALLIUM_DRIVER="$GALLIUM_DRIVER"
fi
if [[ -n ${VK_ICD_FILENAMES:-} ]]; then
  export VK_ICD_FILENAMES="$VK_ICD_FILENAMES"
  export VK_DRIVER_FILES="$VK_ICD_FILENAMES"
fi
if [[ -n ${__EGL_VENDOR_LIBRARY_FILENAMES:-} ]]; then
  export __EGL_VENDOR_LIBRARY_FILENAMES="$__EGL_VENDOR_LIBRARY_FILENAMES"
fi

# Defensive defaults: the installer writes these into runtime.env; setting them
# here keeps a stale runtime.env from silently falling back to swrast/llvmpipe.
: "${MESA_LOADER_DRIVER_OVERRIDE:=zink}"
: "${GALLIUM_DRIVER:=zink}"
: "${MESA_VK_WSI_DEBUG:=sw}"
if [[ ${NOCTALIA_LOW_END_GPU:-0} == 1 ]]; then
  : "${TU_DEBUG:=noconform}"
else
  : "${TU_DEBUG:=noconform,sysmem}"
fi
: "${MESA_VK_WSI_PRESENT_MODE:=fifo}"
: "${ZINK_DESCRIPTORS:=lazy}"
: "${LIBGL_ALWAYS_SOFTWARE:=0}"
: "${LIBGL_ALWAYS_INDIRECT:=0}"
export MESA_LOADER_DRIVER_OVERRIDE GALLIUM_DRIVER MESA_VK_WSI_DEBUG TU_DEBUG
export MESA_VK_WSI_PRESENT_MODE ZINK_DESCRIPTORS
export LIBGL_ALWAYS_SOFTWARE LIBGL_ALWAYS_INDIRECT
if [[ -e /dev/kgsl-3d0 && ${NOCTALIA_HWA:-0} != 1 ]]; then
  printf 'warning: /dev/kgsl-3d0 is present but HWA is not active\n' >&2
  printf '  run: mango-termux --gpu-probe --check (see the reason above)\n' >&2
fi
if [[ ${NOCTALIA_EGL_DEBUG:-0} == 1 ]]; then
  export EGL_LOG_LEVEL=debug
fi

if [[ -n ${NOCTALIA_EGL_DIR:-} && ! -d $NOCTALIA_EGL_DIR ]]; then
  printf 'error: NOCTALIA_EGL_DIR does not exist: %s\n' "$NOCTALIA_EGL_DIR" >&2
  printf '  re-run install-noctalia-termux.sh\n' >&2
  exit 1
fi
if [[ -n ${NOCTALIA_EGL_VENDOR_FILENAMES:-} && ! -f $NOCTALIA_EGL_VENDOR_FILENAMES ]]; then
  printf 'error: EGL vendor manifest not found: %s\n' "$NOCTALIA_EGL_VENDOR_FILENAMES" >&2
  printf '  re-run install-noctalia-termux.sh\n' >&2
  exit 1
fi
if [[ -n ${NOCTALIA_LIBGL_DRIVERS:-} && ! -d $NOCTALIA_LIBGL_DRIVERS ]]; then
  printf 'error: LIBGL_DRIVERS_PATH does not exist: %s\n' "$NOCTALIA_LIBGL_DRIVERS" >&2
  printf '  re-run install-noctalia-termux.sh\n' >&2
  exit 1
fi
if [[ -n ${NOCTALIA_GBM_BACKENDS:-} && ! -d $NOCTALIA_GBM_BACKENDS ]]; then
  printf 'error: GBM_BACKENDS_PATH does not exist: %s\n' "$NOCTALIA_GBM_BACKENDS" >&2
  printf '  re-run install-noctalia-termux.sh\n' >&2
  exit 1
fi
if [[ ! -d ${NOCTALIA_ASSETS_DIR:-} ]]; then
  printf 'error: Noctalia assets not found: %s\n' "${NOCTALIA_ASSETS_DIR:-<unset>}" >&2
  printf '  re-run install-noctalia-termux.sh\n' >&2
  exit 1
fi

# Vulkan ICD fallback: prefer Turnip; use lavapipe only when no freedreno ICD
# exists so Noctalia can still initialize EGL instead of failing hard.
_vk_invalid=0
if [[ -n ${VK_ICD_FILENAMES:-} ]]; then
  if [[ ! -f $VK_ICD_FILENAMES || $VK_ICD_FILENAMES == "$PREFIX/share/vulkan/icd.d/"* ]]; then
    _vk_invalid=1
  else
    _vk_lib="$(sed -n 's/.*"library_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$VK_ICD_FILENAMES" | head -1)"
    if [[ $_vk_lib == "$PREFIX/lib/"* || $_vk_lib == /system/* ]]; then
      _vk_invalid=1
    fi
  fi
else
  _vk_invalid=1
fi

if ((_vk_invalid)); then
  _vk_icd=""
  for _candidate in \
    "${NOCTALIA_VULKAN_FREEDRENO:-}" \
    "$PREFIX/libexec/mango-termux/vulkan/icd.d/freedreno_icd.aarch64.json" \
    "${NOCTALIA_VULKAN_LVP:-}" \
    "$PREFIX/libexec/mango-termux/vulkan/icd.d/lvp_icd.aarch64.json"; do
    if [[ -n $_candidate && -f $_candidate ]]; then
      _vk_icd="$_candidate"
      break
    fi
  done
  if [[ -n $_vk_icd ]]; then
    export VK_ICD_FILENAMES="$_vk_icd"
    export VK_DRIVER_FILES="$_vk_icd"
    printf 'warning: ignoring a Bionic or missing Vulkan ICD; using private glibc ICD: %s\n' "$_vk_icd" >&2
    case "$_vk_icd" in
      *lvp*)
        export LIBGL_ALWAYS_SOFTWARE=1
        export MESA_LOADER_DRIVER_OVERRIDE=llvmpipe
        export GALLIUM_DRIVER=llvmpipe
        printf 'warning: no Turnip ICD found; using software fallback\n' >&2
        ;;
    esac
  else
    printf 'warning: no private glibc Vulkan ICD found; repair the rootfs Vulkan drivers\n' >&2
  fi
fi
unset _vk_invalid _vk_lib _vk_icd _candidate 2>/dev/null || true

if [[ -n ${NOCTALIA_EGL_LIB:-} && ! -e $NOCTALIA_EGL_LIB ]]; then
  printf 'warning: private patched libEGL missing: %s\n' "$NOCTALIA_EGL_LIB" >&2
  printf '  run: install-noctalia-termux.sh --force --no-integrate\n' >&2
fi

: "${DISPLAY:=:0}"
export DISPLAY

# --diagnose must work without a running compositor: print the effective glibc
# runtime and run the GPU probe, then exit before the Wayland socket preflight.
if [[ ${1:-} == "--diagnose" ]]; then
  printf 'noctalia: rootfs=%s native=%s\n' \
    "${NOCTALIA_ROOTFS:-?}" "${NOCTALIA_NATIVE_BIN:-?}" >&2
  printf 'noctalia: renderer=%s MESA_VK_WSI_DEBUG=%s present=%s loader=%s\n' \
    "${MESA_LOADER_DRIVER_OVERRIDE:-?}" "${MESA_VK_WSI_DEBUG:-?}" \
    "${MESA_VK_WSI_PRESENT_MODE:-?}" "${NOCTALIA_LOADER:-?}" >&2
  printf 'noctalia: egl=%s manifest=%s\n' \
    "${NOCTALIA_EGL_LIB:-?}" "${NOCTALIA_EGL_MANIFEST:-?}" >&2
  printf 'noctalia: VK_ICD=%s LIBGL_ALWAYS_SOFTWARE=%s\n' \
    "${VK_ICD_FILENAMES:-?}" "${LIBGL_ALWAYS_SOFTWARE:-?}" >&2
  printf 'noctalia: GPU=%s KGSL=%s low-end=%s HWA=%s driver_kgsl=%s\n' \
    "${NOCTALIA_GPU_MODEL:-unknown}" "${NOCTALIA_KGSL:-0}" \
    "${NOCTALIA_LOW_END_GPU:-0}" "${NOCTALIA_HWA:-0}" \
    "${NOCTALIA_DRIVER_KGSL:-0}" >&2
  if command -v mango-termux >/dev/null 2>&1; then
    mango-termux --gpu-probe || true
  fi
  exit 0
fi

# Wayland socket preflight: never let noctalia start into a missing or stale
# display and exit silently.
wayland_socket() {
  if [[ -n ${WAYLAND_DISPLAY:-} ]]; then
    if [[ $WAYLAND_DISPLAY == /* ]]; then
      printf '%s\n' "$WAYLAND_DISPLAY"
    else
      printf '%s\n' "${XDG_RUNTIME_DIR%/}/$WAYLAND_DISPLAY"
    fi
  fi
}

_runtime_dir="${XDG_RUNTIME_DIR:-$PREFIX/tmp}"
if [[ -z ${WAYLAND_DISPLAY:-} ]]; then
  _auto_socket="$(find "$_runtime_dir" -maxdepth 1 -type s -name 'wayland-*' 2>/dev/null | sort | head -1 || true)"
  if [[ -n $_auto_socket ]]; then
    WAYLAND_DISPLAY="${_auto_socket##*/}"
    export WAYLAND_DISPLAY
  fi
fi
if [[ -n ${WAYLAND_DISPLAY:-} && ! -S "$(wayland_socket)" ]]; then
  _auto_socket="$(find "$_runtime_dir" -maxdepth 1 -type s -name 'wayland-*' 2>/dev/null | sort | head -1 || true)"
  if [[ -n $_auto_socket ]]; then
    printf 'warning: Wayland socket %s not found; using %s\n' \
      "$(wayland_socket)" "$_auto_socket" >&2
    WAYLAND_DISPLAY="${_auto_socket##*/}"
    export WAYLAND_DISPLAY
  fi
fi
if [[ -z ${WAYLAND_DISPLAY:-} ]]; then
  printf 'error: WAYLAND_DISPLAY is not set and no Wayland socket was found in %s\n' "$_runtime_dir" >&2
  printf '  start mango-termux (open Termux:X11) and run noctalia inside the session\n' >&2
  exit 1
fi
if [[ ! -S "$(wayland_socket)" ]]; then
  printf 'error: Wayland socket not found: %s\n' "$(wayland_socket)" >&2
  _available="$(find "$_runtime_dir" -maxdepth 1 -type s -name 'wayland-*' 2>/dev/null | sort | tr '\n' ' ' || true)"
  if [[ -n ${_available:-} ]]; then
    printf '  available Wayland sockets: %s\n' "$_available" >&2
    printf '  try: WAYLAND_DISPLAY=%s noctalia\n' "${_available%% *}" >&2
  else
    printf '  no Wayland sockets are present; start mango-termux first\n' >&2
  fi
  exit 1
fi
unset _runtime_dir _auto_socket _available 2>/dev/null || true

dbus_required=1
case "${1:-}" in
  --version|-v|--help|-h|msg|--diagnose) dbus_required=0 ;;
esac
if ((dbus_required)) &&
   [[ -z ${DBUS_SESSION_BUS_ADDRESS:-} && -z ${NOCTALIA_DBUS_WRAPPED:-} ]]; then
  if dbus_run="$(command -v dbus-run-session)"; then
    self="$0"
    case "$self" in
      /*) ;;
      */*) self="$PWD/$self" ;;
      *) self="$PREFIX/bin/$self" ;;
    esac
    export NOCTALIA_DBUS_WRAPPED=1
    exec "$dbus_run" -- "$self" "$@"
  fi
fi

noctalia_log() {
  printf '%s/noctalia/noctalia.log' "${XDG_CACHE_HOME:-$HOME/.cache}"
}

show_recent_log() {
  local log
  log="$(noctalia_log)"
  if [[ -f $log ]]; then
    printf '  recent log: %s\n' "$log" >&2
    tail -n 20 "$log" >&2 || true
  else
    printf '  log file not found: %s\n' "$log" >&2
  fi
}

print_launch_env() {
  printf 'noctalia: WAYLAND_DISPLAY=%s socket=%s\n' \
    "${WAYLAND_DISPLAY:-}" "$(wayland_socket)" >&2
  printf 'noctalia: renderer=%s MESA_VK_WSI_DEBUG=%s present=%s loader=%s\n' \
    "${MESA_LOADER_DRIVER_OVERRIDE:-?}" "${MESA_VK_WSI_DEBUG:-?}" \
    "${MESA_VK_WSI_PRESENT_MODE:-?}" "${NOCTALIA_LOADER:-?}" >&2
  printf 'noctalia: rootfs=%s native=%s\n' \
    "${NOCTALIA_ROOTFS:-?}" "${NOCTALIA_NATIVE_BIN:-?}" >&2
  printf 'noctalia: egl=%s manifest=%s\n' \
    "${NOCTALIA_EGL_LIB:-?}" "${NOCTALIA_EGL_MANIFEST:-?}" >&2
  printf 'noctalia: VK_ICD=%s LIBGL_ALWAYS_SOFTWARE=%s\n' \
    "${VK_ICD_FILENAMES:-?}" "${LIBGL_ALWAYS_SOFTWARE:-?}" >&2
  printf 'noctalia: GPU=%s KGSL=%s low-end=%s HWA=%s driver_kgsl=%s\n' \
    "${NOCTALIA_GPU_MODEL:-unknown}" "${NOCTALIA_KGSL:-0}" \
    "${NOCTALIA_LOW_END_GPU:-0}" "${NOCTALIA_HWA:-0}" \
    "${NOCTALIA_DRIVER_KGSL:-0}" >&2
  printf 'noctalia: vulkan_dir=%s\n' "${NOCTALIA_VULKAN_DIR:-?}" >&2
}

show_egl_diagnostics() {
  local private_egl="${NOCTALIA_EGL_LIB:-${NOCTALIA_TERMUX_GLIBC_LIBS:-}/libEGL_mesa.so.0}"
  local manifest="${NOCTALIA_EGL_VENDOR_FILENAMES:-${NOCTALIA_EGL_MANIFEST:-}}"
  printf 'noctalia: EGL diagnostics\n' >&2
  printf '  NOCTALIA_EGL_DIR=%s\n' "${NOCTALIA_EGL_DIR:-}" >&2
  printf '  NOCTALIA_EGL_VENDOR_FILENAMES=%s\n' "${NOCTALIA_EGL_VENDOR_FILENAMES:-}" >&2
  printf '  private libEGL: %s\n' "$private_egl" >&2
  if [[ -e $private_egl ]]; then
    printf '    marker: %s\n' "$(grep -aq mango-egl-kopper "$private_egl" && echo yes || echo no)" >&2
  else
    printf '    missing\n' >&2
  fi
  if [[ -f $manifest ]]; then
    printf '  EGL manifest: %s\n' "$manifest" >&2
    printf '    %s\n' "$(cat "$manifest" 2>/dev/null)" >&2
  fi
  printf '  VK_ICD_FILENAMES=%s\n' "${VK_ICD_FILENAMES:-}" >&2
  printf '  VK_DRIVER_FILES=%s\n' "${VK_DRIVER_FILES:-}" >&2
  for _icd in ${VK_ICD_FILENAMES:-} ${VK_DRIVER_FILES:-}; do
    [[ -n $_icd ]] || continue
    if [[ -f $_icd ]]; then
      _lib="$(sed -n 's/.*"library_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$_icd" | head -1)"
      if [[ -n $_lib && $_lib != /* ]]; then
        _lib="$(dirname "$_icd")/$_lib"
      fi
      printf '  ICD: %s\n    %s\n    library: %s (%s)\n' \
        "$_icd" "$(cat "$_icd" 2>/dev/null)" "$_lib" \
        "$([[ -e $_lib ]] && echo exists || echo MISSING)" >&2
      if [[ -e $_lib ]]; then
        printf '    KGSL support: %s\n' \
          "$(grep -aq '/dev/kgsl-3d0' "$_lib" 2>/dev/null && echo yes || echo no)" >&2
      fi
    else
      printf '  ICD missing: %s\n' "$_icd" >&2
    fi
  done
  printf '  NOCTALIA_VULKAN_DIR=%s\n' "${NOCTALIA_VULKAN_DIR:-}" >&2
  printf '  NOCTALIA_VULKAN_FREEDRENO=%s\n' "${NOCTALIA_VULKAN_FREEDRENO:-}" >&2
  printf '  NOCTALIA_VULKAN_LVP=%s\n' "${NOCTALIA_VULKAN_LVP:-}" >&2
  printf '  MESA_LOADER_DRIVER_OVERRIDE=%s GALLIUM_DRIVER=%s LIBGL_ALWAYS_SOFTWARE=%s\n' \
    "${MESA_LOADER_DRIVER_OVERRIDE:-}" "${GALLIUM_DRIVER:-}" "${LIBGL_ALWAYS_SOFTWARE:-}" >&2
  printf '  GPU=%s KGSL=%s low-end=%s HWA=%s driver_kgsl=%s\n' \
    "${NOCTALIA_GPU_MODEL:-unknown}" "${NOCTALIA_KGSL:-0}" \
    "${NOCTALIA_LOW_END_GPU:-0}" "${NOCTALIA_HWA:-0}" \
    "${NOCTALIA_DRIVER_KGSL:-0}" >&2
  if [[ -e /dev/kgsl-3d0 && ${NOCTALIA_HWA:-0} != 1 ]]; then
    printf '  WARNING: /dev/kgsl-3d0 is present but HWA is not active\n' >&2
    printf '    reason: no KGSL-capable Turnip or Zink initialization failed\n' >&2
    printf '    run: mango-termux --gpu-probe --check\n' >&2
  fi
  printf '  repair: install-noctalia-termux.sh --force --no-integrate\n' >&2
  printf '  or: termux-compat/install-egl-kopper.sh "%s" --force\n' "${NOCTALIA_ROOTFS:-}" >&2
  printf '  EGL debug: NOCTALIA_EGL_DEBUG=1 noctalia\n' >&2
  unset _icd _lib 2>/dev/null || true
}

run_noctalia() {
  local rc=0 start=$SECONDS log
  log="$(noctalia_log)"
  if [[ ${NOCTALIA_VERBOSE:-0} == 1 ]]; then
    print_launch_env
  fi

  "$@" &
  local pid=$!
  trap 'kill -TERM "$pid" 2>/dev/null; wait "$pid" 2>/dev/null; exit 130' INT TERM
  wait "$pid" || rc=$?
  trap - INT TERM

  local elapsed=$((SECONDS - start))
  if ((rc != 0)); then
    printf 'error: noctalia exited with status %d after %ds\n' "$rc" "$elapsed" >&2
    show_recent_log
    # Always print the EGL/Vulkan paths on failure; the app may log the
    # eglInitialize error only to stderr or its own log file.
    show_egl_diagnostics
    printf '  check: WAYLAND_DISPLAY=%s socket=%s, runtime.env, and the glibc loader\n' \
      "${WAYLAND_DISPLAY:-}" "$(wayland_socket)" >&2
    exit "$rc"
  fi
  if ((elapsed < 2)) && (( gui_launch == 1 )); then
    printf 'noctalia: exited immediately (status 0); another instance may already be running.\n' >&2
    printf '  use "noctalia msg <command>" to talk to the running shell, or check: %s\n' "$log" >&2
  fi
  return "$rc"
}

launch_noctalia() {
  # Must unset LD_PRELOAD (termux-exec) before exec'ing glibc binary,
  # otherwise libtermux-exec-ld-preload.so causes version conflicts with our libc.
  # The EGL config fix wrapper is loaded via GLVND vendor manifest (50_mesa.json),
  # so LD_PRELOAD is NOT needed. Setting it breaks bionic binaries (git, etc.)
  # inside noctalia with "library libc.so.6 not found".
  unset LD_PRELOAD
  if [[ "${NOCTALIA_DIRECT_LOADER:-1}" != "0" ]]; then
    run_noctalia "$NOCTALIA_LOADER" --library-path "$NOCTALIA_RPATH" \
      "$NOCTALIA_ROOTFS/usr/bin/noctalia" "$@"
    return $?
  fi
  if [[ ! -x $NOCTALIA_NATIVE_BIN ]]; then
    printf 'error: patched fallback binary not found: %s\n' "$NOCTALIA_NATIVE_BIN" >&2
    printf '  re-run install-noctalia-termux.sh\n' >&2
    exit 1
  fi
  run_noctalia "$NOCTALIA_TERMUX_GLIBC_LIBS/ld-linux-aarch64.so.1" \
    --library-path "$NOCTALIA_TERMUX_GLIBC_LIBS:$NOCTALIA_RPATH" \
    "$NOCTALIA_NATIVE_BIN" "$@"
}

gui_launch=0
[[ $# -eq 0 ]] && gui_launch=1

# Refuse a second GUI instance instead of starting one that exits silently.
if [[ $# -eq 0 ]]; then
  _ipc_socket="${XDG_RUNTIME_DIR%/}/noctalia-${WAYLAND_DISPLAY}.sock"
  if [[ -S $_ipc_socket ]]; then
    if ! command -v pgrep >/dev/null 2>&1 ||
       pgrep -f 'libexec/mango-termux/noctalia-native|rootfs/usr/bin/noctalia' >/dev/null 2>&1; then
      printf 'noctalia: another instance is already running (IPC socket %s)\n' "$_ipc_socket" >&2
      printf '  use "noctalia msg <command>" or restart the session\n' >&2
      exit 0
    fi
    rm -f "$_ipc_socket" 2>/dev/null || true
  fi
fi

if [[ $# -eq 0 ]] && command -v flock >/dev/null 2>&1; then
  signature="${MANGO_INSTANCE_SIGNATURE:-}"
  lock_file="$XDG_RUNTIME_DIR/noctalia-${signature##*/}.lock"
  if [[ -d $XDG_RUNTIME_DIR && -w $XDG_RUNTIME_DIR ]] &&
     [[ ! -d $lock_file ]] &&
     ( : >>"$lock_file" ) 2>/dev/null; then
    lock_launch() {
      if ! flock -n 9; then
        printf 'noctalia: another instance is already running\n' >&2
        exit 0
      fi
      launch_noctalia
    }
    lock_launch 9>"$lock_file"
    exit $?
  fi
fi

launch_noctalia "$@"
LAUNCHER_BODY
  } >"$out"
}

emit_noctalia_exec() {
  local out="$1"
  local src="$self_dir/termux-compat/noctalia-exec"
  if [[ ! -f $src ]]; then
    die "missing child-environment wrapper: $src"
  fi
  install -m 0755 "$src" "$out"
}

install_launchers() {
  local tmp bin_noctalia bin_exec bin_terminal
  bin_noctalia="$PREFIX/bin/noctalia"
  bin_exec="$PREFIX/bin/noctalia-exec"
  bin_terminal="$PREFIX/bin/noctalia-terminal"

  mkdir -p "$PREFIX/bin" "$TMPDIR"
  tmp="$(mktemp "$TMPDIR/install-noctalia.XXXXXX")"
  emit_launcher "$tmp"
  chmod 0755 "$tmp"

  if [[ (-e $bin_noctalia || -L $bin_noctalia) &&
        ! -e $bin_noctalia.proot-bak &&
        ! -L $bin_noctalia.proot-bak ]] &&
     ! cmp -s "$tmp" "$bin_noctalia"; then
    cp -a "$bin_noctalia" "$bin_noctalia.proot-bak" ||
      warn "cannot back up $bin_noctalia"
  fi

  install -m 0755 "$tmp" "$bin_noctalia"
  rm -f "$PREFIX/bin/mango-noctalia" "$tmp"
  emit_noctalia_exec "$bin_exec"

  local terminal_src="$self_dir/termux-compat/noctalia-terminal"
  if [[ ! -f $terminal_src ]]; then
    die "missing terminal wrapper: $terminal_src"
  fi
  install -m 0755 "$terminal_src" "$bin_terminal"

  info "installed launcher: $bin_noctalia"
  info "installed child wrapper: $bin_exec"
  info "installed terminal wrapper: $bin_terminal"
}

# The GPU/ICD probe lives in mango-termux --gpu-probe now; the standalone
# gpu-probe helper is not installed as a user command.
install_gpu_probe() {
  return 0
}

# Idempotently point mango's TERMINAL at noctalia-terminal, even when env.conf
# already exists from a base mango installation.
ensure_mango_terminal_env() {
  local file="$HOME/.config/mango/env.conf"
  local line="env=TERMINAL,noctalia-terminal"
  local terminal="$PREFIX/bin/noctalia-terminal"
  local tmp

  [[ -x $terminal ]] || return 0
  mkdir -p "${file%/*}" 2>/dev/null || return 0
  [[ -f $file ]] && grep -qxF "$line" "$file" && return 0

  tmp="$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null)" || return 0
  if [[ -f $file ]]; then
    if ! awk -v line="$line" '
      /^env=TERMINAL,/ {
        if (!done) { print line; done = 1 }
        next
      }
      { print }
      END { if (!done) print line }
    ' "$file" >"$tmp" 2>/dev/null; then
      rm -f "$tmp"
      return 0
    fi
    if cmp -s "$file" "$tmp"; then
      rm -f "$tmp"
      return 0
    fi
  else
    printf '%s\n' "$line" >"$tmp" 2>/dev/null || {
      rm -f "$tmp"
      return 0
    }
  fi

  chmod --reference="$file" "$tmp" 2>/dev/null || true
  if [[ -f $file ]]; then
    backup_once "$file" || {
      rm -f "$tmp"
      return 0
    }
  fi
  if ! mv "$tmp" "$file" 2>/dev/null; then
    rm -f "$tmp"
    warn "cannot replace: $file"
    return 0
  fi
  info "set TERMINAL env to noctalia-terminal: $file"
}

ensure_noctalia_child_command() {
  local wrapper="$PREFIX/bin/noctalia-exec"
  local file tmp
  local command='launch_apps_custom_command = "noctalia-exec $CMD"'

  [[ -x $wrapper ]] || return 0

  for file in "$HOME/.local/state/noctalia/settings.toml" \
              "$HOME/.config/noctalia/settings.toml"; do
    [[ -f $file ]] || continue
    grep -Fqx "$command" "$file" && continue

    tmp="$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null)" || {
      warn "cannot create temporary file for: $file"
      continue
    }
    if ! awk -v cmd="$command" '
      BEGIN { in_shell = 0; wrote = 0 }
      /^\[shell\][[:space:]]*$/ {
        in_shell = 1
        print
        if (!wrote) { print cmd; wrote = 1 }
        next
      }
      /^\[/ { in_shell = 0 }
      in_shell && /^[[:space:]]*launch_apps_custom_command[[:space:]]*=/ { next }
      { print }
      END {
        if (!wrote) {
          print ""
          print "[shell]"
          print cmd
        }
      }
    ' "$file" >"$tmp" 2>/dev/null; then
      rm -f "$tmp"
      warn "cannot rewrite Noctalia settings: $file"
      continue
    fi

    if cmp -s "$file" "$tmp"; then
      rm -f "$tmp"
      continue
    fi
    chmod --reference="$file" "$tmp" 2>/dev/null || true
    backup_once "$file" || {
      rm -f "$tmp"
      continue
    }
    if ! mv "$tmp" "$file" 2>/dev/null; then
      rm -f "$tmp"
      warn "cannot replace: $file"
      continue
    fi
    info "routed Noctalia app launches through noctalia-exec: $file"
  done
}

# Disable Noctalia plugins auto-fetch to prevent CPU spikes on startup.
# The git fetch can hang for seconds and freeze the UI at startup.
disable_noctalia_auto_fetch() {
  local file tmp

  for file in "$HOME/.local/state/noctalia/settings.toml" \
              "$HOME/.config/noctalia/settings.toml"; do
    [[ -f $file ]] || continue

    if grep -Fq 'auto_fetch = false' "$file"; then
      continue
    fi

    tmp="$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null)" || {
      warn "cannot create temporary file for: $file"
      continue
    }

    if ! awk '
      BEGIN { in_plugins = 0; wrote = 0 }
      /^\[plugins\][[:space:]]*$/ {
        in_plugins = 1
        print
        next
      }
      /^\[/ && !/^\[plugins\][[:space:]]*$/ {
        if (in_plugins && !wrote) {
          print "auto_fetch = false"
          wrote = 1
        }
        in_plugins = 0
      }
      in_plugins && /^[[:space:]]*auto_fetch[[:space:]]*=/ {
        print "auto_fetch = false"
        wrote = 1
        next
      }
      { print }
      END {
        if (!wrote) {
          if (in_plugins) {
            print "auto_fetch = false"
          } else {
            print ""
            print "[plugins]"
            print "auto_fetch = false"
          }
        }
      }
    ' "$file" >"$tmp" 2>/dev/null; then
      rm -f "$tmp"
      warn "cannot rewrite Noctalia settings: $file"
      continue
    fi

    if cmp -s "$file" "$tmp"; then
      rm -f "$tmp"
      continue
    fi
    chmod --reference="$file" "$tmp" 2>/dev/null || true
    backup_once "$file" || {
      rm -f "$tmp"
      continue
    }
    if ! mv "$tmp" "$file" 2>/dev/null; then
      rm -f "$tmp"
      warn "cannot replace: $file"
      continue
    fi
    info "disabled Noctalia plugins auto-fetch: $file"
  done
}
# not shrink the usable area and client titlebars are drawn underneath it.
ensure_noctalia_bar_reserve() {
  local file tmp

  for file in "$HOME/.local/state/noctalia/settings.toml" \
              "$HOME/.config/noctalia/settings.toml"; do
    [[ -f $file ]] || continue

    tmp="$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null)" || {
      warn "cannot create temporary file for: $file"
      continue
    }
    if ! awk '
      /^\[bar\.[^.]]+\][[:space:]]*$/ { in_bar = 1; print; next }
      /^\[/ { in_bar = 0 }
      in_bar && /^[[:space:]]*reserve_space[[:space:]]*=/ {
        if ($0 !~ /=[[:space:]]*true[[:space:]]*$/) {
          match($0, /^[[:space:]]*/)
          print substr($0, 1, RLENGTH) "reserve_space = true"
          next
        }
      }
      { print }
    ' "$file" >"$tmp" 2>/dev/null; then
      rm -f "$tmp"
      warn "cannot rewrite Noctalia settings: $file"
      continue
    fi

    if cmp -s "$file" "$tmp"; then
      rm -f "$tmp"
      continue
    fi
    chmod --reference="$file" "$tmp" 2>/dev/null || true
    backup_once "$file" || {
      rm -f "$tmp"
      continue
    }
    if ! mv "$tmp" "$file" 2>/dev/null; then
      rm -f "$tmp"
      warn "cannot replace: $file"
      continue
    fi
    info "reserved space for Noctalia bars: $file"
  done
}

warm_caches() {
  mkdir -p "$HOME/.cache/mesa_shader_cache_noctalia" \
    "$HOME/.cache/noctalia/qmlcache" \
    "$PREFIX/var/cache/noctalia" 2>/dev/null || true
  if command -v fc-cache >/dev/null 2>&1; then
    fc-cache -s >/dev/null 2>&1 || true
  fi
}

backup_once() {
  local file="$1"
  local backup="$file.mango-bak"
  if [[ -e $backup || -L $backup ]]; then
    return 0
  fi
  cp -a "$file" "$backup" 2>/dev/null || {
    warn "cannot create backup: $backup"
    return 1
  }
}

migrate_noctalia_dirs() {
  local rel src dst
  for rel in .config/noctalia .local/state/noctalia .local/share/noctalia; do
    src="$ROOTFS/root/$rel"
    dst="$HOME/$rel"
    [[ -e $src || -L $src ]] || continue
    if [[ -e $dst || -L $dst ]]; then
      info "native Noctalia path exists, not overwriting: $dst"
      continue
    fi
    mkdir -p "${dst%/*}" 2>/dev/null || {
      warn "cannot create directory: ${dst%/*}"
      continue
    }
    if ! mv "$src" "$dst" 2>/dev/null; then
      warn "cannot migrate Noctalia path: $src"
    else
      info "migrated Noctalia path: $dst"
    fi
  done
}

migrate_walls_and_settings() {
  local src="$ROOTFS/root/Walls"
  local dst="$HOME/Walls"
  local file base tmp

  if [[ -d $src ]]; then
    mkdir -p "$dst"
    while IFS= read -r -d '' file; do
      base="${file##*/}"
      [[ -e $dst/$base ]] && continue
      if ! cp -a "$file" "$dst/$base" 2>/dev/null; then
        warn "cannot copy wallpaper: $file"
      else
        info "copied wallpaper: $dst/$base"
      fi
    done < <(find "$src" -maxdepth 1 -type f -print0 2>/dev/null)
  fi

  for file in "$HOME/.local/state/noctalia/settings.toml" \
              "$HOME/.config/noctalia/settings.toml"; do
    [[ -f $file ]] || continue
    grep -q '/root/' "$file" || continue
    tmp="$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null)" || {
      warn "cannot create temporary file for: $file"
      continue
    }
    if ! sed "s|/root/|$HOME/|g" "$file" >"$tmp" 2>/dev/null; then
      rm -f "$tmp"
      warn "cannot rewrite Noctalia paths: $file"
      continue
    fi
    if cmp -s "$file" "$tmp"; then
      rm -f "$tmp"
      continue
    fi
    chmod --reference="$file" "$tmp" 2>/dev/null || true
    backup_once "$file" || {
      rm -f "$tmp"
      continue
    }
    if ! mv "$tmp" "$file" 2>/dev/null; then
      rm -f "$tmp"
      warn "cannot replace: $file"
      continue
    fi
    info "rewrote /root/ paths: $file"
  done
}

patch_start_shim() {
  local file="$HOME/.config/mango/start-noctalia.sh"
  local tmp
  [[ -f $file ]] || return 0
  grep -q 'proot-distro' "$file" || return 0

  tmp="$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null)" || {
    warn "cannot create temporary file for: $file"
    return 0
  }
  {
    printf '#!/data/data/com.termux/files/usr/bin/bash\n'
    printf 'exec "%s/bin/noctalia" "$@"\n' "$PREFIX"
  } >"$tmp" 2>/dev/null || {
    rm -f "$tmp"
    warn "cannot write native Noctalia shim: $tmp"
    return 0
  }
  if cmp -s "$file" "$tmp"; then
    rm -f "$tmp"
    return 0
  fi
  if ! backup_once "$file"; then
    rm -f "$tmp"
    return 0
  fi
  chmod 0755 "$tmp"
  if ! mv "$tmp" "$file" 2>/dev/null; then
    rm -f "$tmp"
    warn "cannot replace: $file"
    return 0
  fi
  info "rewrote native Noctalia shim: $file"
}

patch_mics_config() {
  local file="$HOME/.config/mango/mics.conf"
  local tmp

  if [[ ! -f $file ]]; then
    mkdir -p "${file%/*}"
    # Delay Noctalia startup so X11 output has time to resize to full screen
    # resolution. Without this, MangoWM creates its swapchain at the initial
    # small window size, leading to "No free output buffer slot" spam.
    printf "exec=sh -c 'sleep 0.2 && exec noctalia'\n" >"$file"
    info "created Noctalia autostart: $file"
    return 0
  fi

  tmp="$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null)" || {
    warn "cannot create temporary file for: $file"
    return 0
  }
  if ! awk '
    /^[[:space:]]*exec[[:space:]]*=[[:space:]]*.*(start-noctalia\.sh|proot-distro|\/usr\/bin\/noctalia)/ {
      if (!seen) { print "exec=sh -c '\''sleep 0.2 && exec noctalia'\''"; seen = 1 }
      next
    }
    /^[[:space:]]*exec[[:space:]]*=[[:space:]]*.*noctalia/ {
      if (!seen) { print "exec=sh -c '\''sleep 0.2 && exec noctalia'\''"; seen = 1 }
      next
    }
    { print }
    END { if (!seen) print "exec=sh -c '\''sleep 0.2 && exec noctalia'\''" }
  ' "$file" >"$tmp" 2>/dev/null; then
    rm -f "$tmp"
    warn "cannot rewrite: $file"
    return 0
  fi
  if cmp -s "$file" "$tmp"; then
    rm -f "$tmp"
    return 0
  fi
  chmod --reference="$file" "$tmp" 2>/dev/null || true
  if ! backup_once "$file"; then
    rm -f "$tmp"
    return 0
  fi
  if ! mv "$tmp" "$file" 2>/dev/null; then
    rm -f "$tmp"
    warn "cannot replace: $file"
    return 0
  fi
  info "updated Noctalia autostart: $file"
}

ensure_mics_source() {
  local file="$HOME/.config/mango/config.conf"
  local tmp
  [[ -f $file ]] || return 0
  if grep -qE '^[[:space:]]*source(_optional)?[[:space:]]*=[[:space:]]*.*mics\.conf' \
       "$file"; then
    return 0
  fi
  tmp="$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null)" || {
    warn "cannot create temporary file for: $file"
    return 0
  }
  if ! cp "$file" "$tmp"; then
    rm -f "$tmp"
    warn "cannot copy: $file"
    return 0
  fi
  printf '\n# Native Noctalia autostart (mics.conf)\nsource=./mics.conf\n' >>"$tmp"
  chmod --reference="$file" "$tmp" 2>/dev/null || true
  if ! backup_once "$file"; then
    rm -f "$tmp"
    return 0
  fi
  if ! mv "$tmp" "$file" 2>/dev/null; then
    rm -f "$tmp"
    warn "cannot replace: $file"
    return 0
  fi
  info "enabled Noctalia autostart in: $file"
}

# On fill-rate limited Adreno 6xx parts the multi-pass backdrop blur dominates
# frame time. Drop in a config fragment that disables it and source the fragment
# after windows.conf. The file is only created for low-end GPUs.
ensure_low_end_gpu_config() {
  local model low_end=0
  model="$(detect_gpu_model)"
  gpu_is_low_end "$model" && low_end=1
  ((low_end)) || return 0
  if [[ ${NOCTALIA_SKIP_GPU_TUNING:-0} == 1 ]]; then
    info "skipping low-end GPU tuning (NOCTALIA_SKIP_GPU_TUNING=1)"
    return 0
  fi

  local dir="$HOME/.config/mango"
  local file="$dir/low-end-gpu.conf"
  local conf="$dir/config.conf"
  local tmp

  mkdir -p "$dir" 2>/dev/null || return 0
  tmp="$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null)" || {
    warn "cannot create temporary file for: $file"
    return 0
  }
  {
    printf '# Auto-generated for fill-rate limited Adreno GPUs (%s).\n' "$model"
    printf '# The multi-pass backdrop blur, shadows and animations are the most\n'
    printf '# expensive effects on Adreno 610-class hardware; disable them to keep\n'
    printf '# popups and window management smooth.  border_radius is intentionally\n'
    printf '# left untouched.\n'
    printf 'blur=0\n'
    printf 'blur_layer=0\n'
    printf 'blur_optimized=1\n'
    printf 'blur_params_num_passes=1\n'
    printf 'blur_params_radius=2\n'
    printf 'blur_params_noise=0.0\n'
    printf 'blur_params_brightness=0.9\n'
    printf 'blur_params_contrast=0.9\n'
    printf 'blur_params_saturation=1.0\n'
    printf 'shadows=0\n'
    printf 'layer_shadows=0\n'
    printf 'shadow_only_floating=1\n'
    # Animations: keep them enabled but extremely short so they are nearly
    # instant yet still present; layer animations are disabled entirely.
    printf 'animations=1\n'
    printf 'layer_animations=0\n'
    printf 'animation_duration_move=50\n'
    printf 'animation_duration_open=50\n'
    printf 'animation_duration_close=50\n'
    printf 'animation_duration_tag=50\n'
    printf 'animation_duration_focus=0\n'
  } >"$tmp" 2>/dev/null || {
    rm -f "$tmp"
    warn "cannot write $tmp"
    return 0
  }
  if [[ -f $file ]] && cmp -s "$file" "$tmp"; then
    rm -f "$tmp"
  else
    chmod --reference="$file" "$tmp" 2>/dev/null || true
    if [[ -f $file ]]; then
      backup_once "$file" || { rm -f "$tmp"; return 0; }
    fi
    if ! mv "$tmp" "$file" 2>/dev/null; then
      rm -f "$tmp"
      warn "cannot replace: $file"
      return 0
    fi
    info "wrote low-end GPU tuning: $file"
  fi

  [[ -f $conf ]] || return 0
  grep -qE '^[[:space:]]*source(_optional)?[[:space:]]*=[[:space:]]*.*low-end-gpu\.conf' \
    "$conf" && return 0

  tmp="$(mktemp "${conf}.tmp.XXXXXX" 2>/dev/null)" || {
    warn "cannot create temporary file for: $conf"
    return 0
  }
  if ! cp "$conf" "$tmp"; then
    rm -f "$tmp"
    warn "cannot copy: $conf"
    return 0
  fi
  printf '\n# Low-end Adreno GPU tuning (auto-generated)\nsource_optional=./low-end-gpu.conf\n' >>"$tmp"
  chmod --reference="$conf" "$tmp" 2>/dev/null || true
  if ! backup_once "$conf"; then
    rm -f "$tmp"
    return 0
  fi
  if ! mv "$tmp" "$conf" 2>/dev/null; then
    rm -f "$tmp"
    warn "cannot replace: $conf"
    return 0
  fi
  info "enabled low-end GPU tuning in: $conf"
}

# Reduce render load inside the Noctalia shell itself when the GPU is
# fill-rate limited.  Writes best-effort performance keys into Noctalia's
# settings.toml; unknown keys are simply ignored by Noctalia.
ensure_noctalia_low_end() {
  local model low_end=0
  model="$(detect_gpu_model)"
  gpu_is_low_end "$model" && low_end=1
  ((low_end)) || return 0
  if [[ ${NOCTALIA_SKIP_GPU_TUNING:-0} == 1 ]]; then
    return 0
  fi

  local file tmp section_written=0
  for file in "$HOME/.local/state/noctalia/settings.toml" \
              "$HOME/.config/noctalia/settings.toml"; do
    [[ -f $file ]] || continue
    tmp="$(mktemp "${file}.tmp.XXXXXX" 2>/dev/null)" || {
      warn "cannot create temporary file for: $file"
      continue
    }
    if ! awk -v section_written="$section_written" '
      BEGIN { in_effects = 0; in_shell = 0; effects_done = 0; shell_done = 0 }
      /^\[effects\][[:space:]]*$/ { in_effects = 1; in_shell = 0; print; next }
      /^\[shell\][[:space:]]*$/ { in_shell = 1; in_effects = 0; print; next }
      /^\[/ { in_effects = 0; in_shell = 0 }
      in_effects && /^[[:space:]]*blur[[:space:]]*=/ { print "blur = false"; next }
      in_effects && /^[[:space:]]*shadows[[:space:]]*=/ { print "shadows = false"; next }
      in_effects && !effects_done && /^[[:space:]]*[^[:space:]]/ {
        print "blur = false"
        print "shadows = false"
        effects_done = 1
      }
      in_shell && /^[[:space:]]*animations[[:space:]]*=/ { print "animations = false"; next }
      in_shell && !shell_done && /^[[:space:]]*[^[:space:]]/ {
        print "animations = false"
        shell_done = 1
      }
      { print }
      END {
        if (!effects_done) {
          print ""
          print "[effects]"
          print "blur = false"
          print "shadows = false"
        }
        if (!shell_done) {
          print ""
          print "[shell]"
          print "animations = false"
        }
      }
    ' "$file" >"$tmp" 2>/dev/null; then
      rm -f "$tmp"
      warn "cannot rewrite Noctalia settings: $file"
      continue
    fi
    if cmp -s "$file" "$tmp"; then
      rm -f "$tmp"
      continue
    fi
    chmod --reference="$file" "$tmp" 2>/dev/null || true
    if ! backup_once "$file"; then
      rm -f "$tmp"
      continue
    fi
    if ! mv "$tmp" "$file" 2>/dev/null; then
      rm -f "$tmp"
      warn "cannot replace: $file"
      continue
    fi
    info "applied low-end GPU tuning to Noctalia settings: $file"
  done
}

run_mango_integrate() {
  # Desktop integration is applied by setup.sh; the Noctalia installer only
  # installs the native Noctalia runtime here.
  info "desktop integration is applied by setup.sh (run: bash setup.sh)"
  return 0
}

check_pass() {
  printf 'OK: %s\n' "$*"
}

check_fail() {
  printf 'FAIL: %s\n' "$*" >&2
  check_failed=1
}

run_check() {
  check_failed=0
  local rootfs="$ROOTFS"
  local runtime_env egl_lib vk_lib pattern entry
  local -a missing=()

  check_pass "rootfs: $rootfs"

  if command -v patchelf >/dev/null 2>&1; then
    check_pass "patchelf: $(command -v patchelf)"
  else
    check_fail "patchelf not found (patched fallback unavailable)"
  fi

  if command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1; then
    check_pass "download tool available (curl or wget)"
  else
    info "optional download tool not found (curl/wget)"
  fi

  if command -v proot-distro >/dev/null 2>&1; then
    check_pass "proot-distro available for --bootstrap-rootfs"
  else
    info "optional proot-distro not found"
  fi

  local system_loader="${SYSTEM_TERMUX_LOADER:-}"
  if [[ -z $system_loader ]]; then
    system_loader="$(find_system_termux_loader || true)"
  fi
  if [[ -n $system_loader ]]; then
    check_pass "Termux loader: $system_loader"
    if [[ -e $termux_loader ]]; then
      check_pass "private Termux loader: $termux_loader"
    else
      info "private Termux loader will be created by the installer: $termux_loader"
    fi
  else
    check_fail "Termux loader missing: checked $PREFIX/glibc/lib/ld-linux-aarch64.so.1 (install it with: apt install glibc-repo && apt update && apt install glibc-runner)"
  fi

  if [[ -e "$PREFIX/lib/dri/zink_dri.so" ]]; then
    check_pass "Termux Mesa Zink: $PREFIX/lib/dri/zink_dri.so"
  else
    check_fail "Termux Mesa Zink missing: $PREFIX/lib/dri/zink_dri.so (apt install x11-repo tur-repo && apt update && apt install mesa)"
  fi
  local vk_icd=""
  vk_icd="$(find_vulkan_icd || true)"
  if [[ -n $vk_icd ]]; then
    check_pass "Vulkan ICD: $vk_icd"
  else
    check_fail "Vulkan ICD missing (apt install mesa-vulkan-icd-freedreno or mesa-vulkan-icd-swrast)"
  fi
  if [[ -e "$ROOTFS/usr/lib/libEGL_mesa.so.0.0.0" ||
        -e "$ROOTFS/usr/lib/libEGL_mesa.so.0" ]]; then
    check_pass "rootfs Mesa EGL: $ROOTFS/usr/lib/libEGL_mesa.so.0"
  else
    check_fail "rootfs Mesa EGL missing: $ROOTFS/usr/lib/libEGL_mesa.so.0 (run: proot-distro login archlinuxarm -- pacman -S mesa)"
  fi
  if [[ -f "$self_dir/termux-compat/prebuilt/libEGL_mesa_kopper.prebuilt" ]]; then
    check_pass "patched libEGL prebuilt present"
  else
    check_fail "patched libEGL prebuilt missing: $self_dir/termux-compat/prebuilt/libEGL_mesa_kopper.prebuilt"
  fi
  if [[ -e "$ROOTFS/usr/lib/libEGL_mesa.so.0.0.0" ]] &&
     grep -aq mango-egl-kopper "$ROOTFS/usr/lib/libEGL_mesa.so.0.0.0" 2>/dev/null; then
    check_pass "patched libEGL marker present"
  else
    info "patched libEGL will be installed by the installer"
  fi
  if [[ -e "$libs_dir/libEGL_mesa.so.0" ]] &&
     grep -aq mango-egl-kopper "$libs_dir/libEGL_mesa.so.0" 2>/dev/null; then
    check_pass "private patched libEGL: $libs_dir/libEGL_mesa.so.0"
  else
    check_fail "private patched libEGL missing: $libs_dir/libEGL_mesa.so.0"
  fi
  if [[ -f "$egl_dir/50_mesa.json" ]]; then
    check_pass "private EGL manifest: $egl_dir/50_mesa.json"
  else
    check_fail "private EGL manifest missing: $egl_dir/50_mesa.json"
  fi
  if [[ -e /dev/kgsl-3d0 ]]; then
    if [[ -f "$PREFIX/opt/mesa-kgsl/lib/dri/kgsl_dri.so" ]]; then
      check_pass "KGSL Mesa stack: $PREFIX/opt/mesa-kgsl"
    else
      check_fail "KGSL Mesa stack missing (run termux-compat/install-freedreno-kgsl.sh)"
    fi
  fi
  if [[ -f "$PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_freedreno.so" ]]; then
    check_pass "native glibc Turnip: $PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_freedreno.so"
  else
    info "native glibc Turnip not found; rootfs Mesa will be used"
  fi

  local gpu_model=""
  gpu_model="$(detect_gpu_model)"
  if [[ -n $gpu_model ]]; then
    check_pass "GPU: $gpu_model (KGSL=$([[ -e /dev/kgsl-3d0 ]] && echo yes || echo no), low-end=$(gpu_is_low_end "$gpu_model" && echo yes || echo no))"
  else
    info "GPU model not exposed by KGSL sysfs"
  fi
  local private_vk="$libs_dir/libvulkan_freedreno.so"
  if [[ -f $private_vk ]]; then
    if driver_supports_kgsl "$private_vk"; then
      check_pass "private Turnip has KGSL support: $private_vk"
    elif [[ -e /dev/kgsl-3d0 ]]; then
      check_fail "private Turnip lacks KGSL support: $private_vk (run termux-compat/build-arch-turnip.sh)"
    else
      info "private Turnip is DRM-only (no KGSL device)"
    fi
  else
    info "private Turnip not installed yet"
  fi
  if [[ -f "$vulkan_dir/freedreno_icd.aarch64.json" ]]; then
    local icd_lib=""
    icd_lib="$(icd_library_path "$vulkan_dir/freedreno_icd.aarch64.json" || true)"
    if [[ $icd_lib == "$libs_dir/"* ]]; then
      check_pass "private freedreno ICD uses the private driver: $icd_lib"
    elif [[ -n $icd_lib ]]; then
      check_fail "private freedreno ICD points outside rootfs-libs: $icd_lib"
    fi
  fi
  runtime_env="$priv_dir/runtime.env"
  if [[ -f $runtime_env ]]; then
    if grep -q '^export VK_ICD_FILENAMES=.*/libexec/mango-termux/vulkan/icd.d/' "$runtime_env" &&
       grep -q '^export VK_DRIVER_FILES=.*/libexec/mango-termux/vulkan/icd.d/' "$runtime_env"; then
      check_pass "runtime env pins the private Vulkan ICD"
    else
      check_fail "runtime env does not pin the private Vulkan ICD"
    fi
    if grep -q '^export TU_DEBUG=' "$runtime_env" &&
       grep -q '^export MESA_VK_WSI_PRESENT_MODE=' "$runtime_env"; then
      check_pass "runtime env sets Turnip/WSI tuning"
    else
      check_fail "runtime env is missing TU_DEBUG or MESA_VK_WSI_PRESENT_MODE"
    fi
    if grep -q '^export NOCTALIA_HWA=1' "$runtime_env"; then
      check_pass "runtime env reports hardware acceleration"
    elif [[ -e /dev/kgsl-3d0 ]]; then
      check_fail "runtime env reports no hardware acceleration (KGSL is present)"
    fi
  fi
  if command -v mango-termux >/dev/null 2>&1; then
    local probe_out
    probe_out="$(mktemp "$TMPDIR/.gpu-probe.XXXXXX" 2>/dev/null || printf '%s\n' "$TMPDIR/.gpu-probe.out")"
    if mango-termux --gpu-probe --check >"$probe_out" 2>&1; then
      check_pass "GPU probe: $(sed -n 's/^GL_RENDERER:[[:space:]]*//p' "$probe_out" | head -1)"
    else
      check_fail "GPU probe: $(sed -n 's/^GL_RENDERER:[[:space:]]*//p' "$probe_out" | head -1)"
      sed 's/^/  /' "$probe_out" >&2 || true
    fi
    rm -f "$probe_out"
  else
    info "GPU probe not installed yet (mango-termux --gpu-probe)"
  fi
  for entry in \
    "$ROOTFS/usr/lib/libvulkan_freedreno.so" \
    "$ROOTFS/usr/lib/libvulkan_lvp.so" \
    "$ROOTFS/usr/bin/vulkaninfo" \
    "$ROOTFS/usr/bin/eglinfo"; do
    if [[ -e $entry ]]; then
      check_pass "rootfs HWA file: $entry"
    else
      info "optional rootfs HWA file missing: $entry"
    fi
  done

  if [[ -e $rootfs/usr/lib/libstdc++.so.6 ]]; then
    check_pass "rootfs libstdc++: $rootfs/usr/lib/libstdc++.so.6"
  else
    check_fail "rootfs libstdc++ missing: $rootfs/usr/lib/libstdc++.so.6"
  fi

  for entry in "$priv_dir" "$libs_dir" "$egl_dir" "$vulkan_dir"; do
    if [[ -d $entry ]]; then
      check_pass "private directory: $entry"
    else
      check_fail "private directory missing: $entry"
    fi
  done

  if [[ -d $rootfs/usr/share/noctalia/assets ]]; then
    for entry in "$PREFIX/glibc/lib/assets" \
                 "$PREFIX/glibc/share/noctalia/assets" \
                 "$priv_dir/assets" "$priv_dir/share/noctalia/assets"; do
      if [[ -d $entry ]]; then
        check_pass "Noctalia assets: $entry"
      else
        check_fail "Noctalia assets link missing: $entry"
      fi
    done
  fi

  for pattern in "${runtime_libs[@]}"; do
    find_lib_paths "$pattern"
    if ((${#FOUND_LIB_PATHS[@]} == 0)); then
      if required_lib "$pattern"; then
        check_fail "rootfs library missing: $pattern"
      else
        missing+=("$pattern")
      fi
      continue
    fi
    for entry in "${FOUND_LIB_PATHS[@]}"; do
      if [[ -e "$libs_dir/${entry##*/}" ]]; then
        check_pass "private link: ${entry##*/}"
      else
        check_fail "private link missing: $libs_dir/${entry##*/}"
      fi
    done
  done

  egl_lib="$(first_lib 'libEGL_mesa.so.0' || true)"
  vk_lib="$(first_lib 'libvulkan_freedreno.so' || true)"
  if [[ -z $egl_lib ]]; then
    check_fail "rootfs library missing: libEGL_mesa.so.0"
  fi
  if [[ -z $vk_lib ]]; then
    info "optional rootfs Vulkan ICD not found: libvulkan_freedreno.so"
    info "  Noctalia uses EGL; noctalia-exec supplies native Vulkan to children."
  fi

  # Accept the private patched library or either rootfs library in the manifest.
  local wrapper_lib="$ROOTFS/usr/lib/libEGL_mesa.so.0"
  local private_egl_lib="$libs_dir/libEGL_mesa.so.0"
  if [[ -f $egl_dir/50_mesa.json ]] &&
     { grep -Fq "\"library_path\":\"$private_egl_lib\"" "$egl_dir/50_mesa.json" ||
       { [[ -n $egl_lib ]] && grep -Fq "\"library_path\":\"$egl_lib\"" "$egl_dir/50_mesa.json"; } ||
       grep -Fq "\"library_path\":\"$wrapper_lib\"" "$egl_dir/50_mesa.json"; }; then
    check_pass "EGL manifest: $egl_dir/50_mesa.json"
  else
    check_fail "EGL manifest missing or incorrect: $egl_dir/50_mesa.json"
  fi

  if [[ -n $vk_lib ]]; then
    # Accept the private glibc driver or the rootfs/glibc Mesa source.
    local glibc_vk_lib="/data/data/com.termux/files/usr/glibc/opt/mesa-kgsl/lib/libvulkan_freedreno.so"
    local private_vk_lib="$libs_dir/libvulkan_freedreno.so"
    if [[ -f $vulkan_dir/freedreno_icd.aarch64.json ]] &&
       { grep -Fq "\"library_path\":\"$private_vk_lib\"" "$vulkan_dir/freedreno_icd.aarch64.json" ||
         { [[ -n $vk_lib ]] && grep -Fq "\"library_path\":\"$vk_lib\"" "$vulkan_dir/freedreno_icd.aarch64.json"; } ||
         grep -Fq "\"library_path\":\"$glibc_vk_lib\"" "$vulkan_dir/freedreno_icd.aarch64.json"; }; then
      check_pass "Vulkan ICD: $vulkan_dir/freedreno_icd.aarch64.json"
    else
      check_fail "Vulkan ICD missing or incorrect: $vulkan_dir/freedreno_icd.aarch64.json"
    fi
    if [[ -f $vulkan_dir/lvp_icd.aarch64.json ]]; then
      if grep -Fq "\"library_path\":\"$libs_dir/libvulkan_lvp.so\"" "$vulkan_dir/lvp_icd.aarch64.json"; then
        check_pass "Vulkan lvp ICD: $vulkan_dir/lvp_icd.aarch64.json"
      else
        check_fail "Vulkan lvp ICD incorrect: $vulkan_dir/lvp_icd.aarch64.json"
      fi
    fi
  fi

  if [[ -n $egl_lib ]]; then
    if [[ -e $libs_dir/libxml2.so.2 ]]; then
      check_pass "private libxml2.so.2 compatibility: $libs_dir/libxml2.so.2"
    else
      check_fail "private libxml2.so.2 compatibility missing: $libs_dir/libxml2.so.2"
    fi
  fi

  if [[ -f $PREFIX/bin/noctalia && ! -L $PREFIX/bin/noctalia &&
        -x $PREFIX/bin/noctalia ]]; then
    check_pass "launcher executable: $PREFIX/bin/noctalia"
  else
    check_fail "launcher missing, not a regular file, or not executable: $PREFIX/bin/noctalia"
  fi

  if [[ -x $PREFIX/bin/noctalia-exec ]]; then
    check_pass "child wrapper executable: $PREFIX/bin/noctalia-exec"
  else
    check_fail "child wrapper missing or not executable: $PREFIX/bin/noctalia-exec"
  fi

  if [[ -f $HOME/.config/mango/mics.conf &&
        -f $HOME/.config/mango/config.conf ]]; then
    if grep -qE '^[[:space:]]*source(_optional)?[[:space:]]*=[[:space:]]*.*mics\.conf' \
         "$HOME/.config/mango/config.conf"; then
      check_pass "Noctalia autostart: mics.conf is sourced"
    else
      check_fail "Noctalia autostart: config.conf does not source mics.conf"
    fi
    if grep -qE '^[[:space:]]*exec[[:space:]]*=[[:space:]]*.*noctalia' \
         "$HOME/.config/mango/mics.conf"; then
      check_pass "Noctalia autostart: mics.conf starts noctalia"
    else
      check_fail "Noctalia autostart: mics.conf has no exec=...noctalia line"
    fi
  fi

  if [[ -f $HOME/.config/mango/env.conf ]] &&
     grep -qxF 'env=TERMINAL,noctalia-terminal' "$HOME/.config/mango/env.conf"; then
    check_pass "TERMINAL env: noctalia-terminal"
  else
    check_fail "TERMINAL env missing: $HOME/.config/mango/env.conf (run: bash setup.sh)"
  fi

  if [[ -f $PREFIX/bin/noctalia ]] &&
     grep -Fq 'export XDG_DATA_DIRS="$PREFIX/share"' "$PREFIX/bin/noctalia" &&
     ! grep -Fq 'XDG_DATA_DIRS="$PREFIX/share:$NOCTALIA_ROOTFS' "$PREFIX/bin/noctalia"; then
    check_pass "launcher keeps rootfs paths out of XDG_DATA_DIRS"
  else
    check_fail "launcher still exports rootfs paths in XDG_DATA_DIRS"
  fi

  runtime_env="$priv_dir/runtime.env"
  if [[ -f $runtime_env ]] &&
     ( set +u; source "$runtime_env" 2>/dev/null;
       [[ ${NOCTALIA_ROOTFS:-} == "$rootfs" ]] ); then
    check_pass "runtime env matches rootfs: $runtime_env"
  else
    check_fail "runtime env missing or stale: $runtime_env"
  fi

  if [[ -f $PREFIX/bin/noctalia ]] &&
     grep -Fq 'libexec/mango-termux/runtime.env' "$PREFIX/bin/noctalia"; then
    check_pass "launcher sources precomputed runtime env"
  else
    check_fail "launcher does not use precomputed runtime env"
  fi

  if ((${#missing[@]})); then
    info "optional rootfs libraries not present: ${missing[*]}"
  fi

  return "$check_failed"
}

if ((!check_only)); then
  ensure_termux_packages
  ensure_session_kgsl
fi

if ! resolve_runtime_rootfs; then
  if ((check_only)); then
    exit 1
  fi
  if [[ $bootstrap == 0 ]]; then
    die "no usable Noctalia rootfs found; use --rootfs PATH or --bootstrap-rootfs"
  fi
  if [[ -n $rootfs_arg || -n ${NOCTALIA_ROOTFS:-} ]]; then
    die "the requested rootfs is not usable; refusing automatic bootstrap"
  fi
  info "No usable rootfs found; starting automatic bootstrap."
  bootstrap_rootfs
  if ! resolve_runtime_rootfs; then
    die "no usable Noctalia rootfs found after bootstrap"
  fi
fi

if ((check_only)); then
  run_check
  exit $?
fi

info "Noctalia rootfs: $ROOTFS"

if ((!check_only)); then
  ensure_rootfs_packages
  ensure_kgsl_turnip || true
fi

if [[ -z ${SYSTEM_TERMUX_LOADER:-} ]]; then
  SYSTEM_TERMUX_LOADER="$(find_system_termux_loader || true)"
fi
if [[ -z ${SYSTEM_TERMUX_LOADER:-} ]]; then
  die "Termux glibc loader missing: checked $PREFIX/glibc/lib/ld-linux-aarch64.so.1 and other Termux glibc paths (install it with: apt install glibc-repo && apt update && apt install glibc-runner)"
fi

require_graphics_stack

if ((force)); then
  info "rebuilding private runtime: $priv_dir"
  rm -rf "$priv_dir"
fi

setup_private_runtime
if [[ ! -e $termux_loader ]]; then
  die "failed to create the private Termux glibc loader: $termux_loader"
fi
setup_assets_links
build_patched_cache
install_egl_kopper
install_private_egl
install_private_vulkan
write_runtime_env

migrate_noctalia_dirs
migrate_walls_and_settings
patch_start_shim
patch_mics_config
ensure_mics_source
ensure_low_end_gpu_config
ensure_noctalia_low_end
install_launchers
install_gpu_probe
ensure_noctalia_child_command
ensure_mango_terminal_env
if ((do_integrate)); then
  run_mango_integrate
fi
disable_noctalia_auto_fetch
ensure_noctalia_bar_reserve
warm_caches

info "Noctalia is installed natively. Start it with: noctalia"
info "Set NOCTALIA_DIRECT_LOADER=0 to use the patched fallback cache."
