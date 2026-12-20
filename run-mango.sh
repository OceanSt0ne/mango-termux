#!/data/data/com.termux/files/usr/bin/bash
#
# Launch mango in Termux using the wlroots X11 backend and Termux:X11.
#
# Usage:
#   mango-termux [OPTIONS] [mango options...]
#
#   -h, --help        Show this help and exit.
#   -v, --version     Show the wrapper and installed mango versions and exit.
#       --doctor      Print environment diagnostics without starting a session.
#       --info        Alias for --doctor.
#       --gpu-probe   Print the detected GPU, ICD and real GL renderer.
#       --restart     Replace a running MangoWM session.
#
# Other MangoWM options (-d, -c FILE, -s CMD, -r FD, -p) are passed through
# unchanged. Unknown options are rejected before any X11/Wayland setup.
#
# This script is safe to run again after closing/reopening the Termux app.
# It detects an already running mango instance, recreates stale wayland
# sockets and can tell a live Termux:X11 server from a leftover socket.
#
# Environment:
#   MANGO_BACKEND          x11 (default) | wayland | headless
#   MANGO_X11_DISPLAY      X display to use (default: $DISPLAY or :0)
#   MANGO_BIN              path to the mango binary (default: installed mango,
#                          private GPU build, or ./build/mango)
#   MANGO_TERMUX_RENDERER  turnip (default) = Mesa Zink + Turnip,
#                          ahb = Android EGL/AHardwareBuffer, pixman = software
#   MANGO_TERMUX_GPU       compatibility: 1 = ahb, 0 = pixman, turnip/zink = turnip
#   MANGO_XWAYLAND_GLAMOR  1 = DRI3/glamor Xwayland server; 0 = rollback to
#                          the stable no-glamor server (DRI3 disabled).
#                          Default: auto, 1 when /dev/kgsl-3d0 and the patched
#                          $PREFIX/opt/xwayland-kgsl/bin/Xwayland wrapper exist,
#                          otherwise 0
#   MANGO_X11_INPUT_PREFS  Termux:X11 input preferences applied at startup
#                          (default: "touchMode:1", empty skips)
#   MANGO_GTK_NO_DMABUF    0 = let GTK4 probe dmabuf; default 1 appends
#                          gl-no-dmabuf to GDK_DEBUG and dmabuf to GDK_DISABLE
#                          to avoid KGSL import errors
#   MANGO_RESTART          1 = stop a running mango before starting a new one
set -euo pipefail

# Fallback for an installed copy, which has no meson.build next to it. Keep this
# in sync with project(version) in meson.build; a source checkout reads the
# value from meson.build below, so local runs never report a stale version.
MANGO_TERMUX_VERSION="0.19.11"

# Resolve the script location so dev fallbacks work from any cwd and through
# symlinks. The installed copy normally uses the private GPU binary below.
self_path="$0"
if command -v readlink >/dev/null 2>&1; then
  self_path="$(readlink -f "$0" 2>/dev/null || printf '%s\n' "$0")"
fi
script_dir="$(cd "$(dirname "$self_path")" && pwd)"

wrapper_version() {
  local version="$MANGO_TERMUX_VERSION" source_version=""
  if [[ -r "$script_dir/meson.build" ]]; then
    source_version="$(sed -n "s/^[[:space:]]*version[[:space:]]*:[[:space:]]*'\([^']*\)'.*/\1/p" "$script_dir/meson.build" | head -1 || true)"
    [[ -n "$source_version" ]] && version="$source_version"
  fi
  printf '%s\n' "$version"
}

prefix="${PREFIX:-/data/data/com.termux/files/usr}"
hwa_bin="$prefix/libexec/mango-termux/hwa-bin"

# Build a client PATH with the persistent HWA wrappers first, then the legacy
# per-session runtime dir, removing duplicate entries.
compose_hwa_path() {
  local hwa_dir="$1" rt_dir="$2" old_path="${3:-}"
  local out="" part
  local -a parts=()
  if [[ -n "$old_path" ]]; then
    IFS=: read -r -a parts <<<"$old_path"
  fi
  for part in "${parts[@]}"; do
    [[ -z "$part" ]] && continue
    [[ "$part" == "$hwa_dir" || "$part" == "$rt_dir" ]] && continue
    out="${out:+$out:}$part"
  done
  if [[ -n "$out" ]]; then
    printf '%s:%s:%s' "$hwa_dir" "$rt_dir" "$out"
  else
    printf '%s:%s' "$hwa_dir" "$rt_dir"
  fi
}

# Universal session defaults. Keep caller overrides when they are non-empty,
# but never inherit the PRoot /bin/bash as SHELL.
export PREFIX="$prefix"
export TMPDIR="$prefix/tmp"
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-$TMPDIR}"
case "$XDG_RUNTIME_DIR" in
  "$prefix"/*) ;;
  *) XDG_RUNTIME_DIR="$TMPDIR" ;;
esac

# Unified native client HWA helpers. Prefer the installed helper; a source
# checkout falls back to termux-compat/client-env.sh. Sourcing is optional so an
# older installation without the helper keeps working.
mango_client_env=""
if [[ -r "$prefix/libexec/mango-termux/client-env.sh" ]]; then
  mango_client_env="$prefix/libexec/mango-termux/client-env.sh"
elif [[ -r "$script_dir/termux-compat/client-env.sh" ]]; then
  mango_client_env="$script_dir/termux-compat/client-env.sh"
fi
if [[ -n "$mango_client_env" ]]; then
  set +u
  # shellcheck disable=SC1090
  . "$mango_client_env" || true
  set -u
fi

# Display owned by the outer Termux:X11 server. Never clean or reuse this one
# for the nested Xwayland that mango starts.
outer_x11_display="${MANGO_X11_DISPLAY:-${DISPLAY:-:0}}"
outer_x11_num="${outer_x11_display#:}"
outer_x11_num="${outer_x11_num%%.*}"
reserved_x11_lock=""

if [[ -x "$prefix/bin/fish" ]]; then
  native_shell="$prefix/bin/fish"
elif [[ -x "$prefix/bin/bash" ]]; then
  native_shell="$prefix/bin/bash"
elif [[ -n "${SHELL:-}" && "$SHELL" != "/bin/bash" ]]; then
  native_shell="$SHELL"
elif [[ -x /system/bin/sh ]]; then
  native_shell="/system/bin/sh"
else
  native_shell="$prefix/bin/sh"
fi
SHELL="$native_shell"
export SHELL

: "${MOZ_ENABLE_WAYLAND:=1}"
: "${GDK_BACKEND:=wayland,x11}"
: "${QT_QPA_PLATFORM:=wayland;xcb}"
: "${SDL_VIDEODRIVER:=wayland}"
: "${ELECTRON_OZONE_PLATFORM_HINT:=auto}"
: "${XDG_CURRENT_DESKTOP:=mango}"
: "${XDG_SESSION_TYPE:=wayland}"
# Termux GTK4 is built without dmabuf texture import support. On KGSL every
# attempt to import an EGL dmabuf fails and logs a MESA error plus a GTK
# fallback warning. Keep GTK4's GL renderer on the CPU-presentation path.
# Set MANGO_GTK_NO_DMABUF=0 to restore GTK's normal dmabuf probing.
if [[ "${MANGO_GTK_NO_DMABUF:-1}" != "0" &&
      "${MANGO_GTK_NO_DMABUF:-1}" != "false" &&
      "${MANGO_GTK_NO_DMABUF:-1}" != "no" &&
      "${MANGO_GTK_NO_DMABUF:-1}" != "off" ]]; then
  case ",${GDK_DEBUG:-}," in
    *,gl-no-dmabuf,*) ;;
    *) GDK_DEBUG="${GDK_DEBUG:+$GDK_DEBUG,}gl-no-dmabuf" ;;
  esac
  case ",${GDK_DISABLE:-}," in
    *,dmabuf,*) ;;
    *) GDK_DISABLE="${GDK_DISABLE:+$GDK_DISABLE,}dmabuf" ;;
  esac
fi
export MOZ_ENABLE_WAYLAND GDK_BACKEND GDK_DEBUG GDK_DISABLE \
  QT_QPA_PLATFORM SDL_VIDEODRIVER
export ELECTRON_OZONE_PLATFORM_HINT XDG_CURRENT_DESKTOP XDG_SESSION_TYPE

# Make sure the Termux prefix is searchable even when the caller inherited a
# minimal PATH, so the terminal probe below sees the installed binaries.
case ":$PATH:" in
  *":$prefix/bin:"*) ;;
  *) PATH="$prefix/bin${PATH:+:$PATH}" ;;
esac
export PATH

# Read the selection made by setup.sh. The profile is intentionally optional:
# existing installations keep working with the built-in defaults.
install_env="$prefix/etc/mango-termux/install.env"
if [[ -r $install_env ]]; then
  set -a
  # shellcheck disable=SC1090
  . "$install_env"
  set +a
fi
MANGO_X11_CMD="${MANGO_X11_CMD:-termux-x11}"
case "$MANGO_X11_CMD" in
  termux-x11-extra)
    x11_command="termux-x11-extra"
    x11_preference_command="termux-x11-extra-preference"
    ;;
  *)
    MANGO_X11_CMD="termux-x11"
    x11_command="termux-x11"
    x11_preference_command="termux-x11-preference"
    ;;
esac
if [[ "$MANGO_X11_CMD" == "termux-x11-extra" ]] &&
   ! command -v "$x11_command" >/dev/null 2>&1; then
  prefix_warning="termux-x11-extra was selected but is not installed; using termux-x11"
  MANGO_X11_CMD="termux-x11"
  x11_command="termux-x11"
  x11_preference_command="termux-x11-preference"
else
  prefix_warning=""
fi

# Termux:X11 shrinks its X screen while the Android IME or the extra keys bar
# reserves space. Tell Mango the full display size so it can create the nested
# output at that size once and then only shrink the usable area at runtime.
detect_host_screen_size() {
  local output line rest width height size="" fallback=""
  host_screen_size_warn=""
  if [[ -n "${MANGO_HOST_SCREEN_WIDTH:-}" && -n "${MANGO_HOST_SCREEN_HEIGHT:-}" ]]; then
    if [[ "$MANGO_HOST_SCREEN_WIDTH" =~ ^[0-9]+$ && "$MANGO_HOST_SCREEN_HEIGHT" =~ ^[0-9]+$ ]] &&
       (( 10#$MANGO_HOST_SCREEN_WIDTH > 0 && 10#$MANGO_HOST_SCREEN_HEIGHT > 0 )); then
      export MANGO_HOST_SCREEN_WIDTH MANGO_HOST_SCREEN_HEIGHT
    fi
    return 0
  fi
  [[ -x /system/bin/wm ]] || return 0
  # A missing or failing window service must never abort the launcher under
  # set -euo pipefail; host screen detection is only an optimization.
  output="$(timeout 3 /system/bin/wm size 2>/dev/null || true)"
  while IFS= read -r line; do
    case "$line" in
      *"Override size:"*)
        rest="${line#*Override size:}"
        if [[ "$rest" =~ ^[[:space:]]*([0-9]+)x([0-9]+) ]]; then
          width="${BASH_REMATCH[1]}"
          height="${BASH_REMATCH[2]}"
          if (( 10#$width > 0 && 10#$height > 0 )); then
            size="$width $height"
            break
          fi
        fi
        ;;
      *"Physical size:"*)
        if [[ -z "$fallback" ]]; then
          rest="${line#*Physical size:}"
          if [[ "$rest" =~ ^[[:space:]]*([0-9]+)x([0-9]+) ]]; then
            width="${BASH_REMATCH[1]}"
            height="${BASH_REMATCH[2]}"
            if (( 10#$width > 0 && 10#$height > 0 )); then
              fallback="$width $height"
            fi
          fi
        fi
        ;;
    esac
  done <<<"$output"
  size="${size:-$fallback}"
  if [[ -n "$size" ]]; then
    width="${size%% *}"
    height="${size##* }"
    if [[ "$width" =~ ^[0-9]+$ && "$height" =~ ^[0-9]+$ ]] &&
       (( 10#$width > 0 && 10#$height > 0 )); then
      export MANGO_HOST_SCREEN_WIDTH="$width" MANGO_HOST_SCREEN_HEIGHT="$height"
      return 0
    fi
  fi
  host_screen_size_warn=1
  return 0
}

detect_host_screen_size

# Read-only GPU/renderer probe. It is also used by setup.sh and the Noctalia
# installer, so it lives here instead of a separate mango-* command.
run_gpu_probe() {
  local check=0 gpu_model_override kgsl low_end
  [[ ${1:-} == --check ]] && check=1
  gpu_model_override="${NOCTALIA_GPU_MODEL:-}"
  local priv="$prefix/libexec/mango-termux"
  local runtime_env="$priv/runtime.env"

  if [[ -f $runtime_env ]]; then
    set -a
    # shellcheck disable=SC1090
    . "$runtime_env"
    set +a
  fi

  local rootfs="${NOCTALIA_ROOTFS:-}"
  local loader="${NOCTALIA_LOADER:-$priv/termux-glibc-libs/ld-linux-aarch64.so.1}"
  local rpath="${NOCTALIA_RPATH:-$priv/rootfs-libs:$priv/termux-glibc-libs}"
  local icd="${VK_ICD_FILENAMES:-${NOCTALIA_VULKAN_FREEDRENO:-}}"
  local egl_manifest="${NOCTALIA_EGL_VENDOR_FILENAMES:-$priv/egl_vendor.d/50_mesa.json}"
  local libgl="${NOCTALIA_LIBGL_DRIVERS:-$priv/rootfs-libs/dri}"
  local runtime_dir="${XDG_RUNTIME_DIR:-$prefix/tmp}"

  gpu_model="${gpu_model_override:-${NOCTALIA_GPU_MODEL:-}}"
  if [[ -z $gpu_model && -r /sys/class/kgsl/kgsl-3d0/gpu_model ]]; then
    gpu_model="$(cat /sys/class/kgsl/kgsl-3d0/gpu_model 2>/dev/null || true)"
    gpu_model="${gpu_model//[[:space:]]/}"
  fi
  kgsl=no
  [[ -e /dev/kgsl-3d0 ]] && kgsl=yes
  low_end=no
  case "$gpu_model" in
    *Adreno4*|*Adreno5*|*Adreno6[0-2][0-9]*|*A4[0-9][0-9]*|*A5[0-9][0-9]*|*A6[0-2][0-9]*)
      low_end=yes
      ;;
  esac

  printf 'GPU: %s (KGSL=%s, low-end=%s)\n' "${gpu_model:-unknown}" "$kgsl" "$low_end"
  printf 'ICD: %s\n' "${icd:-<unset>}"
  local driver_kgsl=no lib
  if [[ -n $icd && -f $icd ]]; then
    lib="$(sed -n 's/.*"library_path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "$icd" | head -1 || true)"
    [[ $lib == /* ]] || lib="$(dirname "$icd")/$lib"
    printf 'ICD library: %s (%s)\n' "$lib" "$([[ -e $lib ]] && echo exists || echo MISSING)"
    if [[ -e $lib ]] && grep -aq '/dev/kgsl-3d0' "$lib" 2>/dev/null; then
      driver_kgsl=yes
    fi
    printf 'ICD KGSL support: %s\n' "$driver_kgsl"
  fi
  printf 'EGL manifest: %s\n' "$egl_manifest"
  printf 'LIBGL_DRIVERS_PATH: %s\n' "$libgl"
  printf 'MESA_LOADER_DRIVER_OVERRIDE=%s GALLIUM_DRIVER=%s\n' \
    "${MESA_LOADER_DRIVER_OVERRIDE:-}" "${GALLIUM_DRIVER:-}"
  printf 'TU_DEBUG=%s MESA_VK_WSI_DEBUG=%s MESA_VK_WSI_PRESENT_MODE=%s\n' \
    "${TU_DEBUG:-}" "${MESA_VK_WSI_DEBUG:-}" "${MESA_VK_WSI_PRESENT_MODE:-}"

  if [[ -z $icd || ! -f $icd ]]; then
    printf 'GL_RENDERER: unavailable (no private Vulkan ICD)\n'
    ((check == 1)) && return 1
    return 0
  fi
  if [[ -z $rootfs || ! -x $loader ]]; then
    printf 'GL_RENDERER: unavailable (rootfs or glibc loader missing)\n'
    ((check == 1)) && return 1
    return 0
  fi

  mkdir -p "$runtime_dir" 2>/dev/null || true
  local out="" renderer=""
  if [[ -x "$rootfs/usr/bin/eglinfo" ]]; then
    out="$(env -u LD_LIBRARY_PATH -u LD_PRELOAD \
      XDG_RUNTIME_DIR="$runtime_dir" EGL_PLATFORM=surfaceless \
      __EGL_VENDOR_LIBRARY_FILENAMES="$egl_manifest" \
      LIBGL_DRIVERS_PATH="$libgl" \
      VK_ICD_FILENAMES="$icd" VK_DRIVER_FILES="$icd" \
      MESA_LOADER_DRIVER_OVERRIDE="${MESA_LOADER_DRIVER_OVERRIDE:-zink}" \
      GALLIUM_DRIVER="${GALLIUM_DRIVER:-zink}" \
      TU_DEBUG="${TU_DEBUG:-noconform}" \
      MESA_VK_WSI_DEBUG="${MESA_VK_WSI_DEBUG:-sw}" \
      MESA_VK_WSI_PRESENT_MODE="${MESA_VK_WSI_PRESENT_MODE:-fifo}" \
      ZINK_DESCRIPTORS="${ZINK_DESCRIPTORS:-lazy}" \
      LIBGL_ALWAYS_SOFTWARE="${LIBGL_ALWAYS_SOFTWARE:-0}" \
      "$loader" --library-path "$rpath" "$rootfs/usr/bin/eglinfo" -B 2>&1 || true)"
    renderer="$(printf '%s\n' "$out" | sed -n 's/^OpenGL ES profile renderer:[[:space:]]*//p' | head -1 || true)"
    if [[ -z $renderer ]]; then
      renderer="$(printf '%s\n' "$out" | sed -n 's/^OpenGL core profile renderer:[[:space:]]*//p' | head -1 || true)"
    fi
  fi
  if [[ -z $renderer && -x "$rootfs/usr/bin/vulkaninfo" ]]; then
    out="$(env -u LD_LIBRARY_PATH -u LD_PRELOAD \
      XDG_RUNTIME_DIR="$runtime_dir" \
      VK_ICD_FILENAMES="$icd" VK_DRIVER_FILES="$icd" \
      TU_DEBUG="${TU_DEBUG:-noconform}" \
      "$loader" --library-path "$rpath" "$rootfs/usr/bin/vulkaninfo" --summary 2>&1 || true)"
    renderer="$(printf '%s\n' "$out" | sed -n 's/^[[:space:]]*deviceName[[:space:]]*=[[:space:]]*//p' | head -1 || true)"
    [[ -n $renderer ]] && renderer="Vulkan: $renderer"
  fi

  if [[ -n $renderer ]]; then
    printf 'GL_RENDERER: %s\n' "$renderer"
  else
    printf 'GL_RENDERER: unavailable (eglinfo/vulkaninfo probe failed)\n'
  fi

  if [[ $kgsl == yes && -n $renderer ]]; then
    case "$renderer" in
      *llvmpipe*|*swrast*|*softpipe*)
        printf 'WARNING: KGSL is present but the renderer is software (%s)\n' "$renderer" >&2
        printf '  reason: no KGSL-capable Turnip, or Zink failed to initialize\n' >&2
        printf '  repair: bash setup.sh --from-profile (or reinstall the KGSL Turnip)\n' >&2
        ((check == 1)) && return 1
        ;;
      *)
        printf 'HWA: hardware rendering active (%s)\n' "$renderer"
        ;;
    esac
  elif [[ $kgsl == yes && $driver_kgsl == no ]]; then
    printf 'WARNING: KGSL is present but the selected ICD has no KGSL support\n' >&2
    ((check == 1)) && return 1
  fi
  return 0
}

# Detect the Adreno model once and export it to the session. Adreno 610-class
# parts need lighter effects and TU_DEBUG=noconform (without sysmem). This runs
# before CLI dispatch so --doctor and a normal session report the same values.
detect_kgsl_gpu_model() {
  local model=""
  if [[ -r /sys/class/kgsl/kgsl-3d0/gpu_model ]]; then
    model="$(cat /sys/class/kgsl/kgsl-3d0/gpu_model 2>/dev/null || true)"
  fi
  printf '%s\n' "${model//[[:space:]]/}"
}
MANGO_GPU_MODEL="${MANGO_GPU_MODEL:-$(detect_kgsl_gpu_model)}"
export MANGO_GPU_MODEL
case "$MANGO_GPU_MODEL" in
  *Adreno4*|*Adreno5*|*Adreno6[0-2][0-9]*|*A4[0-9][0-9]*|*A5[0-9][0-9]*|*A6[0-2][0-9]*)
    MANGO_LOW_END_GPU=1
    ;;
  *)
    MANGO_LOW_END_GPU=0
    ;;
esac
export MANGO_LOW_END_GPU

resolve_mango_binary() {
  if [[ -n "${MANGO_BIN:-}" ]]; then
    printf '%s\n' "$MANGO_BIN"
  elif [[ -x "$prefix/bin/mango" ]]; then
    printf '%s\n' "$prefix/bin/mango"
  elif [[ -x "$prefix/lib/mango-termux/mango" ]]; then
    printf '%s\n' "$prefix/lib/mango-termux/mango"
  elif [[ -x "$script_dir/build/mango" ]]; then
    printf '%s\n' "$script_dir/build/mango"
  else
    command -v mango 2>/dev/null || true
  fi
}

print_version() {
  local bin out
  printf 'mango-termux %s\n' "$(wrapper_version)"
  bin="$(resolve_mango_binary)"
  if [[ -z "$bin" || ! -x "$bin" ]]; then
    printf 'mango: not installed (set MANGO_BIN or run setup.sh)\n'
    return 0
  fi
  printf 'mango binary: %s\n' "$bin"
  if out="$(timeout 5 "$bin" -v 2>&1)"; then
    printf '%s\n' "$out"
  else
    printf 'mango: version check failed: %s\n' "${out:-unknown error}"
  fi
}

print_doctor() {
  local backend renderer driver noctalia native noctalia_state
  backend="${MANGO_BACKEND:-x11}"
  renderer="${MANGO_TERMUX_RENDERER:-}"
  if [[ -z "$renderer" ]]; then
    case "${MANGO_TERMUX_GPU:-}" in
      0) renderer=pixman ;;
      1|ahb) renderer=ahb ;;
      *) renderer=turnip ;;
    esac
  fi
  driver="${MANGO_DRIVER:-auto}"
  noctalia_state="disabled"
  [[ "${MANGO_WITH_NOCTALIA:-0}" == "1" ]] && noctalia_state="enabled"

  printf 'mango-termux: %s\n' "$(wrapper_version)"
  printf 'Backend: %s (WLR_BACKENDS=%s)\n' \
    "$backend" "${WLR_BACKENDS:-$backend}"
  printf 'X11 backend command: %s\n' "$x11_command"
  printf 'X11 display: %s\n' "${MANGO_X11_DISPLAY:-${DISPLAY:-:0}}"
  printf 'Renderer: %s\n' "$renderer"
  printf 'Driver: %s\n' "$driver"
  printf 'GPU: %s (KGSL=%s, low-end=%s)\n' \
    "${MANGO_GPU_MODEL:-unknown}" \
    "$([[ -e /dev/kgsl-3d0 ]] && echo yes || echo no)" \
    "$([[ "$MANGO_LOW_END_GPU" == "1" ]] && echo yes || echo no)"
  printf 'Noctalia: %s (MANGO_WITH_NOCTALIA=%s)\n' \
    "$noctalia_state" "${MANGO_WITH_NOCTALIA:-unset}"

  noctalia="$(command -v noctalia 2>/dev/null || true)"
  printf 'Noctalia binary: %s\n' "${noctalia:-not found}"
  native="$prefix/libexec/mango-termux/noctalia-native"
  printf 'Noctalia native: %s\n' \
    "$([[ -x "$native" ]] && echo "$native" || echo not found)"

  printf 'mango binary: %s\n' "$(resolve_mango_binary || echo not found)"
  printf '\nGPU probe:\n'
  run_gpu_probe || true
}

usage() {
  cat <<'EOF'
Usage: mango-termux [OPTIONS] [mango options...]

Options:
  -h, --help          Show this help and exit.
  -v, --version       Show the mango-termux and installed mango versions.
      --doctor, --info
                      Print environment diagnostics without starting a session.
      --gpu-probe     Print the detected GPU, ICD and real GL renderer.
      --gpu-probe --check
                      Return non-zero when KGSL is present but software
                      rendering would be used.
      --restart       Replace a running MangoWM session.
      --              Pass the remaining arguments to mango unchanged.

MangoWM options passed through unchanged:
  -d                  Enable mango debug logging.
  -c FILE             Use a custom mango configuration file.
  -s COMMAND          Run a startup command.
  -r FD               Write a readiness byte to file descriptor FD.
  -p                  Check the mango configuration and exit.

Unknown options are rejected before any X11/Wayland setup.

Environment overrides: MANGO_TERMUX_RENDERER, MANGO_X11_DISPLAY,
MANGO_BACKEND, MANGO_XWAYLAND_GLAMOR, MANGO_BIN, MANGO_X11_CMD.
EOF
}

mango_args=()
while (($#)); do
  case "$1" in
    -v|--version)
      print_version
      exit 0
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --doctor|--info)
      print_doctor
      exit 0
      ;;
    --gpu-probe)
      shift
      probe_check=0
      if [[ "${1:-}" == "--check" ]]; then
        probe_check=1
        shift
      fi
      if (($#)); then
        echo "error: unexpected argument after --gpu-probe: $1" >&2
        exit 2
      fi
      if ((probe_check)); then
        run_gpu_probe --check || exit $?
      else
        run_gpu_probe || exit $?
      fi
      exit 0
      ;;
    --restart)
      MANGO_RESTART=1
      shift
      ;;
    --)
      shift
      mango_args+=("$@")
      break
      ;;
    -d|-p)
      mango_args+=("$1")
      shift
      ;;
    -c|-s|-r)
      if (($# < 2)); then
        echo "error: $1 requires an argument" >&2
        echo "Try '$0 --help'." >&2
        exit 2
      fi
      mango_args+=("$1" "$2")
      shift 2
      ;;
    -c?*|-s?*|-r?*)
      mango_args+=("$1")
      shift
      ;;
    -[dp]*)
      if [[ "$1" =~ ^-[dp]+$ ]]; then
        mango_args+=("$1")
        shift
      else
        echo "error: unknown option: $1" >&2
        echo "Try '$0 --help'." >&2
        exit 2
      fi
      ;;
    -*)
      echo "error: unknown option: $1" >&2
      echo "Try '$0 --help'." >&2
      exit 2
      ;;
    *)
      echo "error: unexpected argument: $1" >&2
      echo "Try '$0 --help'." >&2
      exit 2
      ;;
  esac
done

if [[ -n $prefix_warning ]]; then
  echo "warning: $prefix_warning" >&2
fi
if [[ -n "${host_screen_size_warn:-}" ]]; then
  echo "warning: could not detect host screen size from 'wm size'; continuing without MANGO_HOST_SCREEN_WIDTH/HEIGHT" >&2
fi

# Noctalia and other launchers resolve $TERMINAL first.  Prefer the clean
# native wrapper (it routes through noctalia-exec and prefers Wayland-native
# foot), then the terminals shipped by Termux.
if [[ -z ${TERMINAL:-} ]]; then
  if [[ -x $prefix/libexec/mango-termux/noctalia-terminal ]]; then
    TERMINAL=$prefix/libexec/mango-termux/noctalia-terminal
  elif [[ -x $prefix/bin/noctalia-terminal ]]; then
    TERMINAL=$prefix/bin/noctalia-terminal
  else
    for candidate in foot kitty ghostty alacritty wezterm xterm; do
      if command -v "$candidate" >/dev/null 2>&1; then
        TERMINAL="$(command -v "$candidate")"
        break
      fi
    done
  fi
fi
if [[ -n ${TERMINAL:-} ]]; then
  export TERMINAL
fi

# Native XKB data and defaults.  MangoWM itself reads input.conf, but
# libxkbcommon clients and XWayland also consult these variables; never let a
# rootfs/glibc xkeyboard-config tree leak into the session.
if [[ -d $prefix/share/X11/xkb ]]; then
  XKB_CONFIG_ROOT=$prefix/share/X11/xkb
  export XKB_CONFIG_ROOT
fi
: "${XKB_DEFAULT_LAYOUT:=us,ru}"
: "${XKB_DEFAULT_OPTIONS:=grp:alt_shift_toggle,grp:win_space_toggle}"
: "${XKB_DEFAULT_RULES:=evdev}"
: "${XKB_DEFAULT_MODEL:=pc105}"
export XKB_DEFAULT_LAYOUT XKB_DEFAULT_OPTIONS XKB_DEFAULT_RULES XKB_DEFAULT_MODEL

# Ensure UTF-8 locale so Cyrillic characters are represented correctly in
# clients and the compositor.
: "${LANG:=C.UTF-8}"
: "${LC_ALL:=C.UTF-8}"
export LANG LC_ALL

# Apply low-end GPU tuning config (shared with the Noctalia installer) so that
# the profile is also applied on session start, even without reinstalling.
if [[ "$MANGO_LOW_END_GPU" == "1" && -r "$script_dir/install-noctalia-termux.sh" ]]; then
  check_only=1
  # shellcheck disable=SC1090
  . "$script_dir/install-noctalia-termux.sh" 2>/dev/null || true
  if command -v ensure_low_end_gpu_config >/dev/null 2>&1; then
    ensure_low_end_gpu_config || true
  fi
fi

priv_bin="$prefix/lib/mango-termux/mango"

# Xwayland on Android: DRI3/DRM ioctls can abort the X socket with
# "fatal IO error 25" when an X11 GL client probes the unpatched server.
# Default to the patched KGSL glamor/DRI3 server when /dev/kgsl-3d0 and the
# $PREFIX/opt/xwayland-kgsl/bin/Xwayland wrapper are present. Set
# MANGO_XWAYLAND_GLAMOR=0 to roll back to the stable no-glamor server with
# direct GLX and DRI3 disabled for clients.
xwayland_patched="$prefix/opt/xwayland-kgsl/bin/Xwayland"
xwayland_glamor="${MANGO_XWAYLAND_GLAMOR:-}"
if [[ -z "$xwayland_glamor" ]]; then
  if [[ -e /dev/kgsl-3d0 && -x "$xwayland_patched" ]]; then
    xwayland_glamor=1
  else
    xwayland_glamor=0
  fi
fi
export MANGO_XWAYLAND_GLAMOR="$xwayland_glamor"
if [[ "$xwayland_glamor" == "1" ]]; then
  unset XWAYLAND_NO_GLAMOR
  export LIBGL_DRI3_DISABLE=0
  # A stale outer env must not force indirect GLX when glamor was requested.
  export LIBGL_ALWAYS_INDIRECT=0
  export MESA_GLX_FORCE_INDIRECT=0
  if [[ -z "${WLR_XWAYLAND:-}" ]]; then
    if [[ -x "$xwayland_patched" ]]; then
      export WLR_XWAYLAND="$xwayland_patched"
    else
      echo "warning: MANGO_XWAYLAND_GLAMOR=1 but $xwayland_patched is not executable; using stock Xwayland" >&2
    fi
  fi
else
  export XWAYLAND_NO_GLAMOR=1
  export LIBGL_DRI3_DISABLE=1
  # Indirect GLX is disabled: it reproduces "X connection to :1 broken" on
  # this KGSL stack. Direct GLX with DRI3 disabled is the stable path.
  export LIBGL_ALWAYS_INDIRECT=0
  export MESA_GLX_FORCE_INDIRECT=0

  xwayland_wrapper="$prefix/tmp/mango-xwayland"
  xwayland_real="${WLR_XWAYLAND:-}"
  if [[ -z "$xwayland_real" ]]; then
    if [[ -x "$prefix/opt/xwayland-kgsl/bin/Xwayland.real" ]]; then
      xwayland_real="$prefix/opt/xwayland-kgsl/bin/Xwayland.real"
    elif [[ -x "$prefix/opt/xwayland-kgsl/bin/Xwayland" ]]; then
      xwayland_real="$prefix/opt/xwayland-kgsl/bin/Xwayland"
    elif [[ -x "$prefix/bin/Xwayland" ]]; then
      xwayland_real="$prefix/bin/Xwayland"
    else
      xwayland_real="$(command -v Xwayland 2>/dev/null || true)"
    fi
  fi
  if [[ -n "$xwayland_real" && "$xwayland_real" != "$xwayland_wrapper" ]]; then
    mkdir -p "$prefix/tmp"
    xwayland_tmp="$(mktemp "$prefix/tmp/.mango-xwayland.XXXXXX")"
    {
      printf '#!/data/data/com.termux/files/usr/bin/bash\n'
      printf 'real=%q\n' "$xwayland_real"
      printf 'export XWAYLAND_NO_GLAMOR=1\n'
      printf 'export LIBGL_DRI3_DISABLE=1\n'
      printf 'exec "$real" "$@" +iglx -shm\n'
    } >"$xwayland_tmp"
    chmod 0755 "$xwayland_tmp"
    if [[ -f "$xwayland_wrapper" ]] && cmp -s "$xwayland_tmp" "$xwayland_wrapper"; then
      rm -f "$xwayland_tmp"
    else
      mv -f "$xwayland_tmp" "$xwayland_wrapper"
      chmod 0755 "$xwayland_wrapper"
    fi
    export WLR_XWAYLAND="$xwayland_wrapper"
  fi
fi

# Opt-in software Vulkan WSI for X11 Vulkan clients (for example Godot games).
# Leave unset by default: it would also slow native Wayland Vulkan clients.
if [[ "${MANGO_XWAYLAND_SOFTWARE_WSI:-0}" == "1" ]]; then
  export MESA_VK_WSI_DEBUG=sw
fi

# Pick the renderer before the binary: the Turnip path needs Termux Mesa
# (Zink), while the AHB path needs the private binary patched to Android's
# system EGL/GLES.
renderer="${MANGO_TERMUX_RENDERER:-}"
if [[ -z "$renderer" ]]; then
  case "${MANGO_TERMUX_GPU:-}" in
    0) renderer=pixman ;;
    1|ahb) renderer=ahb ;;
    *) renderer=turnip ;;
  esac
fi
export MANGO_TERMUX_RENDERER="$renderer"

if [[ "$renderer" == "turnip" || "$renderer" == "zink" ]]; then
  # The compositor itself uses the private KGSL/Zink stack. Those private paths
  # stay compositor-only: launched clients get stock Mesa with Zink on Turnip
  # (see persist_session_env), which keeps GTK4/Ghostty off the KGSL driver.
  # termux/zink.c saves/restores these variables around mango's own renderer,
  # so mango still creates its Zink/Turnip context.
  mesa="$prefix/opt/mesa-kgsl"
  kgsl_root=""
  if [[ -f "$mesa/lib/dri/kgsl_dri.so" ]]; then
    kgsl_root="$mesa"
  elif [[ -f "$prefix/lib/dri/kgsl_dri.so" ]]; then
    kgsl_root="$prefix"
  fi

  if [[ -n "$kgsl_root" ]]; then
    export LD_LIBRARY_PATH="$kgsl_root/lib"
    export LIBGL_DRIVERS_PATH="$kgsl_root/lib/dri"
    export GBM_BACKENDS_PATH="$kgsl_root/lib/gbm"
    export MESA_LOADER_DRIVER_OVERRIDE=kgsl
    export GALLIUM_DRIVER=kgsl

    # Keep hardware rendering on KGSL/Zink while avoiding X11 swapchain and
    # cursor pathologies on Adreno: disable DRM modifiers negotiation and EGL
    # modifier negotiation (KGSL buffers do not expose useful modifiers) and
    # use software cursors so no extra cursor buffer competes for the 4-slot
    # swapchain.
    export WLR_DRM_NO_MODIFIERS=1
    export WLR_EGL_NO_MODIFIERS=1
    export WLR_NO_HARDWARE_CURSORS=1

    egl_vendor="$kgsl_root/share/glvnd/egl_vendor.d/50_mesa.json"
    if [[ -f "$egl_vendor" ]]; then
      export __EGL_VENDOR_LIBRARY_FILENAMES="$egl_vendor"
    else
      unset __EGL_VENDOR_LIBRARY_FILENAMES
    fi

    icd=""
    if [[ -f "$mesa/share/vulkan/icd.d/freedreno_icd.aarch64.json" ]]; then
      icd="$mesa/share/vulkan/icd.d/freedreno_icd.aarch64.json"
    elif [[ -f "$prefix/share/vulkan/icd.d/freedreno_icd.aarch64.json" ]]; then
      icd="$prefix/share/vulkan/icd.d/freedreno_icd.aarch64.json"
    fi
    if [[ -n "$icd" ]]; then
      export VK_DRIVER_FILES="$icd"
      export VK_ICD_FILENAMES="$icd"
    else
      unset VK_DRIVER_FILES VK_ICD_FILENAMES
    fi
  else
    # No KGSL DRI driver: clear stale Mesa/KGSL overrides. A Freedreno/Turnip
    # Vulkan ICD is still usable with stock Mesa.
    unset LD_LIBRARY_PATH LIBGL_DRIVERS_PATH GBM_BACKENDS_PATH
    unset MESA_LOADER_DRIVER_OVERRIDE GALLIUM_DRIVER
    unset __EGL_VENDOR_LIBRARY_FILENAMES

    icd=""
    if [[ -f "$mesa/share/vulkan/icd.d/freedreno_icd.aarch64.json" ]]; then
      icd="$mesa/share/vulkan/icd.d/freedreno_icd.aarch64.json"
    elif [[ -f "$prefix/share/vulkan/icd.d/freedreno_icd.aarch64.json" ]]; then
      icd="$prefix/share/vulkan/icd.d/freedreno_icd.aarch64.json"
    fi
    if [[ -n "$icd" ]]; then
      export VK_DRIVER_FILES="$icd"
      export VK_ICD_FILENAMES="$icd"
      echo "warning: turnip-kgsl is not installed; clients use stock Mesa." >&2
      echo "  Install it with termux-compat/install-freedreno-kgsl.sh." >&2
    else
      unset VK_DRIVER_FILES VK_ICD_FILENAMES
      echo "warning: no Freedreno/KGSL Mesa or Vulkan ICD found; using stock Mesa." >&2
    fi
  fi
  # Turnip tuning: Adreno 610/A6xx needs noconform; Adreno 7xx also benefits
  # from sysmem to avoid the black-screen wl_shm path. These variables are
  # inherited by the compositor's Zink context and by Vulkan clients.
  if [[ "$MANGO_LOW_END_GPU" == "1" ]]; then
    export TU_DEBUG="${TU_DEBUG:-noconform}"
  else
    export TU_DEBUG="${TU_DEBUG:-noconform,sysmem}"
  fi
  export MESA_VK_WSI_PRESENT_MODE="${MESA_VK_WSI_PRESENT_MODE:-fifo}"

  # Mesa Zink on top of the Freedreno Vulkan driver (Turnip). The private
  # Mesa 27 build supplies both Zink and the native KGSL driver; termux/zink.c
  # sets the Zink variables only while creating mango's own renderer and then
  # restores the native KGSL session environment.
  if [[ -z "${MANGO_BIN:-}" ]]; then
    if [[ -x "$prefix/bin/mango" ]]; then
      MANGO_BIN="$prefix/bin/mango"
    elif [[ -x "$script_dir/build/mango" ]]; then
      MANGO_BIN="$script_dir/build/mango"
    fi
  fi
elif [[ "$renderer" == "ahb" ]]; then
  if [[ -z "${MANGO_BIN:-}" && -x "$priv_bin" ]]; then
    MANGO_BIN="$priv_bin"
  fi
  export MANGO_TERMUX_GPU="${MANGO_TERMUX_GPU:-1}"
else
  # pixman: use the normal Mesa binary and force software rendering.
  export MANGO_TERMUX_GPU=0
fi

# Disable zwp_linux_dmabuf_v1 global in compositor to force clients (e.g. glibc Zink)
# to use wl_shm for buffer sharing, while keeping compositor's own hardware rendering.
# Default 0 keeps dmabuf enabled; callers may override to 1.
: "${MANGO_NO_DMABUF:=0}"
# Restrict wl_shm to 8-bit ARGB8888/XRGB8888 only to force Mesa EGL
# to pick 8-bit configs (Config ID 26) instead of 10-bit (Config ID 1).
# Default 1 restricts wl_shm to 8-bit; callers may override to 0.
: "${WLR_SHM_8BIT_ONLY:=1}"
export MANGO_NO_DMABUF WLR_SHM_8BIT_ONLY

# ArtCraft (WordCraft/DeckCraft) default to X11 when DISPLAY is set, but the
# nested Xwayland exposes no DRI3 and the freedreno Vulkan backend aborts on
# X11 surfaces. They run natively on Wayland, so make that the session default.
: "${WORDCRAFT_WAYLAND:=1}"
: "${DECKCRAFT_WAYLAND:=1}"
export WORDCRAFT_WAYLAND DECKCRAFT_WAYLAND

# Restart was parsed with the other CLI arguments above.

: "${XDG_RUNTIME_DIR:=${TMPDIR:-$prefix/tmp}}"
export XDG_RUNTIME_DIR
chmod 700 "$XDG_RUNTIME_DIR" 2>/dev/null || true

# Ensure the persistent client HWA wrappers exist and put them first on PATH
# before anything in the session (including autostarted clients) launches.
# Failure here must never abort the compositor launch.
hwa_setup=""
if [[ -r "$prefix/libexec/mango-termux/setup-hwa-wrappers.sh" ]]; then
  hwa_setup="$prefix/libexec/mango-termux/setup-hwa-wrappers.sh"
elif [[ -r "$script_dir/termux-compat/setup-hwa-wrappers.sh" ]]; then
  hwa_setup="$script_dir/termux-compat/setup-hwa-wrappers.sh"
fi
if [[ -n "$hwa_setup" ]]; then
  bash "$hwa_setup" --quiet >/dev/null 2>&1 || true
fi
mkdir -p "$hwa_bin" 2>/dev/null || true
export PREFIX TMPDIR XDG_RUNTIME_DIR
# Put hwa-bin first exactly once, keeping every other non-empty PATH entry in
# order (including the original first entry), and export the result.
hwa_path_new="$hwa_bin"
hwa_path_rest="${PATH:-}"
while [[ -n "$hwa_path_rest" ]]; do
  if [[ "$hwa_path_rest" == *:* ]]; then
    hwa_path_part="${hwa_path_rest%%:*}"
    hwa_path_rest="${hwa_path_rest#*:}"
  else
    hwa_path_part="$hwa_path_rest"
    hwa_path_rest=""
  fi
  if [[ -n "$hwa_path_part" && "$hwa_path_part" != "$hwa_bin" ]]; then
    hwa_path_new="${hwa_path_new}:$hwa_path_part"
  fi
done
PATH="$hwa_path_new"
unset hwa_path_new hwa_path_rest hwa_path_part
export PATH

# Load the optional audio helper (PulseAudio socket + monitor) when installed.
# The helper is created in parallel; stay silent when it is absent.
mango_audio_helper=""
for candidate in \
  "$script_dir/termux-compat/session-audio.sh" \
  "$prefix/libexec/mango-termux/session-audio.sh"; do
  if [[ -f "$candidate" ]]; then
    # shellcheck disable=SC1090
    source "$candidate" || true
    mango_audio_helper="$candidate"
    break
  fi
done
if declare -F session_audio_init >/dev/null 2>&1; then
  session_audio_init || true
fi

# Prepare the per-session client runtime: stock-Mesa Wayland/Vulkan shims.
# Persistent application wrappers live in $prefix/libexec/mango-termux/hwa-bin
# (see setup-hwa-wrappers.sh); keep $rt/mango-3d-bin only as a legacy PATH
# entry and remove old per-session wrapper copies.
prepare_client_runtime() {
  rt="${XDG_RUNTIME_DIR:-$prefix/tmp}"
  local compat="$rt/mango-wlcompat"
  local bindir="$rt/mango-3d-bin"
  local src name

  mkdir -p "$compat" "$bindir" 2>/dev/null || return 0
  chmod 700 "$compat" "$bindir" 2>/dev/null || true

  # Godot dlopens the versioned SONAMEs while Termux ships only the unversioned
  # files; link the names used by dlopen to the real libraries.
  for name in \
    libwayland-client.so.0 \
    libwayland-cursor.so.0 \
    libwayland-egl.so.1 \
    libdecor-0.so.0; do
    src="$prefix/lib/${name%.so.*}.so"
    [[ -e "$src" ]] || continue
    ln -sfn "$src" "$compat/$name" 2>/dev/null || true
  done

  # Drop legacy per-session Godot/Blender wrappers; the persistent hwa-bin
  # wrappers own flag injection and must not be shadowed by stale copies.
  rm -f "$bindir/godot" "$bindir/blender-5.2" 2>/dev/null || true
}

persist_session_env() {
  local rt="${XDG_RUNTIME_DIR:-$prefix/tmp}"
  prepare_client_runtime
  local dir="$prefix/tmp"
  local out="$dir/mango-session.env"
  local tmp var dri3_disable=1
  if [[ "$xwayland_glamor" == "1" ]]; then
    dri3_disable=0
  fi
  if ! mkdir -p "$dir" 2>/dev/null; then
    echo "warning: cannot create $dir; skipping session env file." >&2
    return 0
  fi
  if ! tmp="$(mktemp "$dir/.mango-session.env.XXXXXX" 2>/dev/null)"; then
    echo "warning: cannot create a temp file in $dir; skipping session env file." >&2
    return 0
  fi
  {
    printf 'export WAYLAND_DISPLAY=%q\n' "${WAYLAND_DISPLAY:-wayland-0}" &&
    printf 'export DISPLAY=%q\n' "${DISPLAY:-}" &&
    printf 'export XDG_RUNTIME_DIR=%q\n' "${XDG_RUNTIME_DIR:-}" &&
    for var in \
      PREFIX \
      TMPDIR \
      SHELL \
      TERMINAL \
      XKB_CONFIG_ROOT \
      XKB_DEFAULT_LAYOUT \
      XKB_DEFAULT_OPTIONS \
      XKB_DEFAULT_RULES \
      XKB_DEFAULT_MODEL \
      XDG_CURRENT_DESKTOP \
      XDG_SESSION_TYPE \
      MOZ_ENABLE_WAYLAND \
      GDK_BACKEND \
      GDK_DEBUG \
      GDK_DISABLE \
      QT_QPA_PLATFORM \
      SDL_VIDEODRIVER \
      ELECTRON_OZONE_PLATFORM_HINT; do
      printf 'export %s=%q\n' "$var" "${!var:-}"
    done &&
    for var in \
      DBUS_SESSION_BUS_ADDRESS \
      PULSE_SERVER \
      PULSE_RUNTIME_PATH \
      MANGO_AUDIO_MONITOR \
      XCURSOR_THEME \
      XCURSOR_SIZE \
      MANGO_TERMUX_RENDERER \
      MANGO_TERMUX_GPU \
      MANGO_X11_CMD \
      MANGO_DRIVER \
      MANGO_GPU_MODEL \
      MANGO_LOW_END_GPU \
      MANGO_NO_DMABUF \
      WLR_SHM_8BIT_ONLY \
      WORDCRAFT_WAYLAND \
      DECKCRAFT_WAYLAND \
      TU_DEBUG \
      MESA_VK_WSI_DEBUG \
      MESA_VK_WSI_PRESENT_MODE \
      FD_KGSL_DMABUF \
      MANGO_XWAYLAND_GLAMOR \
      XWAYLAND_NO_GLAMOR \
      LIBGL_DRI3_DISABLE \
      LIBGL_ALWAYS_INDIRECT \
      MESA_GLX_FORCE_INDIRECT \
      LANG \
      LC_ALL \
      LC_CTYPE; do
      if [[ -n "${!var:-}" ]]; then
        printf 'export %s=%q\n' "$var" "${!var}"
      fi
    done &&
    # Launched clients use the unified native HWA environment: stock Mesa Zink
    # on Turnip with software Vulkan WSI. Use client-env.sh when installed;
    # keep an inline fallback for standalone/older layouts. This block lands
    # last so no per-var loop value can overwrite it.
    if declare -F mango_hwa_emit_session_exports >/dev/null 2>&1 &&
       mango_hwa_emit_session_exports; then
      :
    else
      if [[ "$xwayland_glamor" == "1" ]]; then
        printf 'unset MESA_LOADER_DRIVER_OVERRIDE\n'
      else
        printf 'export MESA_LOADER_DRIVER_OVERRIDE=%q\n' zink
      fi &&
      printf 'export GALLIUM_DRIVER=%q\n' zink &&
      printf 'export TU_DEBUG=%q\n' "${MANGO_CLIENT_TU_DEBUG:-noconform}" &&
      printf 'export LIBGL_DRI3_DISABLE=%q\n' "$dri3_disable" &&
      printf 'export LIBGL_ALWAYS_SOFTWARE=%q\n' 0 &&
      printf 'export LIBGL_ALWAYS_INDIRECT=%q\n' 0 &&
      printf 'export MESA_GLX_FORCE_INDIRECT=%q\n' 0 &&
      printf 'export MESA_GL_VERSION_OVERRIDE=%q\n' 4.5 &&
      printf 'export MESA_GLSL_VERSION_OVERRIDE=%q\n' 450 &&
      printf 'export MESA_VK_WSI_DEBUG=%q\n' "${MESA_VK_WSI_DEBUG:-sw}" &&
      printf 'export LIBGL_DRIVERS_PATH=%q\n' "$prefix/lib/dri" &&
      printf 'export LD_LIBRARY_PATH=%q\n' "$rt/mango-wlcompat" &&
      if [[ -f "$prefix/share/vulkan/icd.d/freedreno_icd.aarch64.json" ]]; then
        printf 'export VK_DRIVER_FILES=%q\n' \
          "$prefix/share/vulkan/icd.d/freedreno_icd.aarch64.json" &&
        printf 'export VK_ICD_FILENAMES=%q\n' \
          "$prefix/share/vulkan/icd.d/freedreno_icd.aarch64.json"
      elif [[ -f "$prefix/opt/mesa-kgsl/share/vulkan/icd.d/freedreno_icd.aarch64.json" ]]; then
        printf 'export VK_DRIVER_FILES=%q\n' \
          "$prefix/opt/mesa-kgsl/share/vulkan/icd.d/freedreno_icd.aarch64.json" &&
        printf 'export VK_ICD_FILENAMES=%q\n' \
          "$prefix/opt/mesa-kgsl/share/vulkan/icd.d/freedreno_icd.aarch64.json"
      else
        printf 'unset VK_DRIVER_FILES VK_ICD_FILENAMES\n'
      fi &&
      printf 'unset EGL_PLATFORM\n'
    fi &&
    printf 'export PATH=%q\n' \
      "$(compose_hwa_path "$hwa_bin" "$rt/mango-3d-bin" "$PATH")"
  } >"$tmp" 2>/dev/null || {
    rm -f "$tmp"
    echo "warning: cannot write $out; skipping session env file." >&2
    return 0
  }
  chmod 0600 "$tmp" 2>/dev/null || true
  if ! mv -f "$tmp" "$out" 2>/dev/null; then
    rm -f "$tmp"
    echo "warning: cannot install $out; skipping session env file." >&2
    return 0
  fi
  chmod 0600 "$out" 2>/dev/null || true
}

# The compositor publishes its nested Xwayland display in
# $XDG_RUNTIME_DIR/mango-xwayland-display once it is created. Rewrite the
# persisted DISPLAY so apps launched later (launcher, fresh shell) target the
# managed Xwayland server instead of the outer Termux:X11 host display.
refresh_session_display() {
  local dir="$prefix/tmp"
  local out="$dir/mango-session.env"
  local file="${XDG_RUNTIME_DIR:-$dir}/mango-xwayland-display"
  local i xd tmp
  for i in $(seq 1 30); do
    if [[ -s "$file" ]]; then
      xd="$(tr -d '\r\n' <"$file" 2>/dev/null || true)"
      [[ -n "$xd" ]] && break
    fi
    sleep 0.1
  done
  [[ -n "${xd:-}" ]] || return 0
  [[ -f "$out" ]] || return 0
  tmp="$(mktemp "$dir/.mango-session.env.XXXXXX" 2>/dev/null)" || return 0
  if ! awk -v d="$xd" '
      /^export DISPLAY=/ { print "export DISPLAY=" d; seen = 1; next }
      { print }
      END { if (!seen) print "export DISPLAY=" d }
    ' "$out" >"$tmp" 2>/dev/null; then
    rm -f "$tmp"
    return 0
  fi
  chmod 0600 "$tmp" 2>/dev/null || true
  if mv -f "$tmp" "$out" 2>/dev/null; then
    chmod 0600 "$out" 2>/dev/null || true
  else
    rm -f "$tmp"
  fi
}

# Remove wayland-N sockets/locks left behind by a killed compositor, so mango
# gets a predictable socket name (wayland-0) again. A live compositor holds an
# exclusive flock on its lock file, which is how we distinguish the two cases.
cleanup_stale_wayland() {
  local lock pid alive
  for lock in "$XDG_RUNTIME_DIR"/wayland-*.lock; do
    [[ -e "$lock" ]] || continue
    if command -v flock >/dev/null 2>&1; then
      if flock -n "$lock" true 2>/dev/null; then
        rm -f "$lock" "${lock%.lock}"
      fi
      continue
    fi
    pid="$(tr -d '\0' <"$lock" 2>/dev/null || true)"
    [[ "$pid" =~ ^[0-9]+$ ]] || continue
    alive=false
    [[ -d "/proc/$pid" ]] && alive=true
    kill -0 "$pid" 2>/dev/null && alive=true
    if [[ "$alive" == false ]]; then
      rm -f "$lock" "${lock%.lock}"
    fi
  done
}

# Clean up orphaned X11 lock files (.X*-lock) and socket files in /tmp/.X11-unix/
# Preserves the active Termux:X11 display (usually :0) by checking if the owning process is alive.
cleanup_stale_x11() {
  local tmpdir="${TMPDIR:-/data/data/com.termux/files/usr/tmp}"
  local socket_dir="$tmpdir/.X11-unix"
  local lock_file socket display pid alive

  [[ -d "$socket_dir" ]] || return 0

  # Remove orphaned lock files
  for lock_file in "$tmpdir"/.X[0-9]*-lock; do
    [[ -e "$lock_file" ]] || continue
    # Extract display number
    display="${lock_file##*/.X}"
    display="${display%-lock}"
    [[ "$display" =~ ^[0-9]+$ ]] || continue
    # The outer host's lock lives in the Termux:X11 app sandbox, so absence of
    # a lock here does not mean its socket is stale. Keep the outer display.
    [[ "$display" == "$outer_x11_num" ]] && continue

    # Read PID from lock file
    pid="$(tr -d '\0 ' <"$lock_file" 2>/dev/null || true)"
    [[ "$pid" =~ ^[0-9]+$ ]] || continue

    # Check if process is alive
    alive=false
    [[ -d "/proc/$pid" ]] && alive=true
    kill -0 "$pid" 2>/dev/null && alive=true

    if [[ "$alive" == false ]]; then
      # Process dead - remove lock and corresponding socket files
      rm -f "$lock_file"
      rm -f "$socket_dir/X$display"
      rm -f "$socket_dir/X${display}_"
      echo "Cleaned up orphaned X11 display :$display (dead PID $pid)" >&2
    fi
  done

  # Also remove any socket files without corresponding lock files (extra safety)
  for socket in "$socket_dir"/X[0-9]*; do
    [[ -e "$socket" ]] || continue
    display="${socket##*/X}"
    display="${display%_}"
    [[ "$display" =~ ^[0-9]+$ ]] || continue
    # The outer host's lock lives in the Termux:X11 app sandbox, so absence of
    # a lock here does not mean its socket is stale. Keep the outer display.
    [[ "$display" == "$outer_x11_num" ]] && continue
    lock_file="$tmpdir/.X$display-lock"
    [[ -e "$lock_file" ]] && continue
    # No lock file - likely orphaned
    rm -f "$socket"
    echo "Cleaned up orphaned X11 socket :$display (no lock file)" >&2
  done
}

cleanup_stale_x11

# Kill Noctalia instances left behind by a replaced compositor. Match the
# process arguments (not the executable name) so both the rootfs binary and the
# patched native fallback are caught; pkill -x would miss the loader wrapper.
kill_leftover_noctalia() {
  local pid
  ps -eo pid=,args= 2>/dev/null |
    grep -E '([/]usr/bin/noctalia|libexec[/]mango-termux/noctalia-native)' |
    awk '{print $1}' |
    while read -r pid; do
      [[ "$pid" =~ ^[0-9]+$ ]] && kill "$pid" 2>/dev/null || true
    done || true
  for _ in $(seq 1 20); do
    if ! ps -eo args= 2>/dev/null |
       grep -Eq '([/]usr/bin/noctalia|libexec[/]mango-termux/noctalia-native)'; then
      return 0
    fi
    sleep 0.1
  done
  ps -eo pid=,args= 2>/dev/null |
    grep -E '([/]usr/bin/noctalia|libexec[/]mango-termux/noctalia-native)' |
    awk '{print $1}' |
    while read -r pid; do
      [[ "$pid" =~ ^[0-9]+$ ]] && kill -9 "$pid" 2>/dev/null || true
    done || true
}

# Kill a leftover Termux:X11 server on the restart path so a fresh display is
# started. termux-x11 is an Android app, so this is attempted non-fatally; the
# caller falls back to reusing a live server if the kill is not permitted.
kill_leftover_termux_x11() {
  local display="${1:-:0}"
  local pid
  pid="$(ps -eo pid=,args= 2>/dev/null |
    grep -E "(termux-x11|termux-x11-extra)[[:space:]]+${display}([[:space:]]|$)" |
    awk '{print $1}' | head -1 || true)"
  [[ -n "$pid" && "$pid" =~ ^[0-9]+$ ]] || return 0
  kill "$pid" 2>/dev/null || true
  for _ in $(seq 1 20); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.1
  done
  kill -9 "$pid" 2>/dev/null || true
}

# Kill every leftover nested Xwayland (any display). The outer Termux:X11
# host is a different binary (`termux-x11`/`termux-x11-extra`), so this does
# not touch :0. A stale Xwayland on :0/:1 used to survive --restart.
kill_stale_xwayland() {
  local pat='(^|/)(Xwayland|Xwayland\.real)([[:space:]]|$)'
  pkill -TERM -f "$pat" 2>/dev/null || true
  for _ in $(seq 1 20); do
    pgrep -f "$pat" >/dev/null 2>&1 || return 0
    sleep 0.1
  done
  pkill -KILL -f "$pat" 2>/dev/null || true
}

cleanup_stale_wayland
cleanup_stale_x11

# Return the IPC socket of a healthy running mango, if any. Dead sockets from
# a previous Termux session are removed on the way.
find_running_mango() {
  local sock pid
  for sock in "$XDG_RUNTIME_DIR"/mango-*.sock; do
    [[ -S "$sock" ]] || continue
    pid="${sock##*-}"
    pid="${pid%.sock}"
    if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
      if ! command -v mmsg >/dev/null 2>&1 ||
         MANGO_INSTANCE_SIGNATURE="$sock" timeout 2 mmsg get version >/dev/null 2>&1; then
        echo "$sock"
        return 0
      fi
    fi
    rm -f "$sock"
  done
  return 1
}

backend="${MANGO_BACKEND:-x11}"
export WLR_BACKENDS="${WLR_BACKENDS:-$backend}"

# Desktop integrations are applied by setup.sh, not on every session start.
# Reuse a compositor that survived the Termux app restart instead of starting
# a second instance on the same X display.
if ipc="$(find_running_mango)"; then
  if [[ "${MANGO_RESTART:-0}" == "1" ]]; then
    pid="${ipc##*-}"
    pid="${pid%.sock}"
    echo "Restarting mango (pid $pid) ..." >&2
    kill "$pid" 2>/dev/null || true
    for _ in $(seq 1 8); do
      kill -0 "$pid" 2>/dev/null || break
      sleep 0.05
    done
    kill -9 "$pid" 2>/dev/null || true
    rm -f "$ipc"
  else
    echo "mango is already running (IPC socket: $ipc)." >&2
    echo "Use '$0 --restart' to replace it." >&2
    exit 0
  fi
fi

# On --restart: comprehensive cleanup of all leftover processes and sockets
# before starting a new session. All cleanup commands are protected with || true
# to prevent set -e from aborting the script.
if [[ "${MANGO_RESTART:-0}" == "1" ]]; then
  echo "Performing restart cleanup..." >&2

  # Kill leftover mango processes (in case find_running_mango missed any)
  # Exclude current script PID ($$) and parent PID ($PPID) to avoid killing self
  pgrep -f "^/.*/mango" | grep -vE "^($$|$PPID)$" | xargs -r kill -TERM 2>/dev/null || true
  sleep 0.1
  pgrep -f "^/.*/mango" | grep -vE "^($$|$PPID)$" | xargs -r kill -KILL 2>/dev/null || true
  # A relative argv (./build/mango) is missed above; match the exact process
  # name instead. This never matches this bash script.
  pkill -TERM -x mango 2>/dev/null || true
  sleep 0.1
  pkill -KILL -x mango 2>/dev/null || true

  # Kill leftover noctalia processes
  kill_leftover_noctalia || true

  # Kill leftover nested Xwayland processes on any display. The outer
  # Termux:X11 host is a different binary and is left running.
  kill_stale_xwayland || true

  # Kill leftover dbus-daemon from this session (if any)
  pkill -TERM -f "dbus-daemon.*session" 2>/dev/null || true
  sleep 0.1
  pkill -KILL -f "dbus-daemon.*session" 2>/dev/null || true

  # Clean up stale Wayland sockets and locks
  cleanup_stale_wayland || true

  # Clean up stale X11 locks/sockets for displays :2+ (preserve :0, :1 if alive)
  cleanup_stale_x11 || true

  # Clear the session log so it doesn't grow unbounded across restarts
  : >"$prefix/tmp/mango-session.log" 2>/dev/null || true
fi

display="$outer_x11_display"
export DISPLAY="$display"
num="${display#:}"
num="${num%%.*}"
sockdir="${TMPDIR:-$prefix/tmp}/.X11-unix"
sock="$sockdir/X${num}"
lockdir="${TMPDIR:-$prefix/tmp}"
lock="$lockdir/.X${num}-lock"
x11_log="$lockdir/termux-x11.log"

# Drop a lock left by a server that no longer exists. The pid inside the lock
# is the only trustworthy part after the Termux app is reopened.
if [[ -f "$lock" ]]; then
  lock_pid="$(tr -d '\0' <"$lock" 2>/dev/null || true)"
  if [[ "$lock_pid" =~ ^[0-9]+$ ]] && ! kill -0 "$lock_pid" 2>/dev/null; then
    rm -f "$lock" "$sock" 2>/dev/null || true
  fi
fi

# wlroots picks the nested Xwayland display by creating .X<d>-lock starting
# at :0. The outer Termux:X11 server cannot create that lock from its app
# sandbox, so reserve its display with a live PID (this script) to make
# wlroots start the nested server directly on the next free display instead
# of failing to bind @.../X0 and logging an error.
reserve_outer_x11_lock() {
  [[ "$backend" == "x11" ]] || return 0
  [[ "$outer_x11_num" =~ ^[0-9]+$ ]] || return 0
  local lock="$lockdir/.X${outer_x11_num}-lock" pid
  if [[ -e "$lock" ]]; then
    pid="$(tr -d '\0 ' <"$lock" 2>/dev/null || true)"
    if [[ "$pid" =~ ^[0-9]+$ ]] && kill -0 "$pid" 2>/dev/null; then
      return 0
    fi
    rm -f "$lock" 2>/dev/null || true
  fi
  if ( umask 022; printf '%10d' "$$" >"$lock" ) 2>/dev/null; then
    reserved_x11_lock="$lock"
  else
    echo "warning: could not reserve X display $outer_x11_display for Termux:X11" >&2
  fi
}
release_outer_x11_lock() {
  [[ -n "${reserved_x11_lock:-}" ]] || return 0
  local pid
  pid="$(tr -d '\0 ' <"$reserved_x11_lock" 2>/dev/null || true)"
  [[ "$pid" == "$$" ]] && rm -f "$reserved_x11_lock" 2>/dev/null || true
  reserved_x11_lock=""
}

# A real X11 handshake is the only reliable "is the server usable?" test
# after the Termux app restarts: a socket may exist with no server behind it,
# and the process may live outside the current ps namespace.
x11_connected() {
  if [[ -x "$prefix/libexec/mango-termux/x11-check" ]]; then
    timeout 3 "$prefix/libexec/mango-termux/x11-check" >/dev/null 2>&1
  elif [[ -x "$script_dir/build/x11-check" ]]; then
    timeout 3 "$script_dir/build/x11-check" >/dev/null 2>&1
  else
    [[ -S "$sock" ]]
  fi
}

x11_server_alive() {
  ps -eo args= 2>/dev/null |
    grep -qE "(termux-x11|termux-x11-extra) .*${display}([[:space:]]|$)"
}

# Termux:X11 delivers touch input as absolute coordinates in its other modes,
# which breaks pointer capture for locked 3D games. Trackpad mode (1) is the
# only mode that keeps the pointer stream relative (true deltas), so it is the
# default and is applied live; override or disable it with
# MANGO_X11_INPUT_PREFS. Other input settings (tapToMove, pointerCapture) and
# the extra-keys bar preferences (showAdditionalKbd, ekbar*) are intentionally
# left untouched: tapToMove does not apply to trackpad mode, pointerCapture
# only affects physical mice, and the extra-keys bar must keep its own config.
apply_termux_x11_input_prefs() {
  [[ "$backend" == "x11" ]] || return 0
  command -v "$x11_preference_command" >/dev/null 2>&1 || return 0
  local prefs="${MANGO_X11_INPUT_PREFS-touchMode:1}"
  [[ -n "$prefs" ]] || return 0
  # Reduce X11 display resolution to 1808x813 to reduce SHM swapchain pressure
  # on Termux:X11 (which uses SHM buffers instead of DRI3). Lower resolution
  # means smaller SHM buffers, faster copy, faster slot release.
  local res_prefs="displayResolutionMode:exact displayResolutionExact:1808x813"
  prefs="$prefs $res_prefs"
  # shellcheck disable=SC2086
  if timeout 3 "$x11_preference_command" $prefs >/dev/null 2>&1; then
    echo "Applied $MANGO_X11_CMD preferences: $prefs" >&2
  fi
  return 0
}

start_termux_x11() {
  if ! command -v "$x11_command" >/dev/null 2>&1; then
    echo "$x11_command not found. Install the X11 server:" >&2
    echo "  apt install x11-repo && apt update && apt install termux-x11-nightly" >&2
    return 1
  fi
  : >"$x11_log"
  # Start Termux:X11 with its own renderer environment. The private Mesa/KGSL
  # variables above belong to mango; leaking them into the X server changes
  # how it selects its GL/Vulkan stack.
  nohup env \
    -u LD_LIBRARY_PATH \
    -u LIBGL_DRIVERS_PATH \
    -u GBM_BACKENDS_PATH \
    -u MESA_LOADER_DRIVER_OVERRIDE \
    -u GALLIUM_DRIVER \
    -u FD_KGSL_DMABUF \
    -u VK_DRIVER_FILES \
    -u VK_ICD_FILENAMES \
    -u EGL_PLATFORM \
    -u __EGL_VENDOR_LIBRARY_FILENAMES \
    -u WAYLAND_DISPLAY \
    -u XDG_CURRENT_DESKTOP \
    -u XDG_SESSION_TYPE \
    -u MOZ_ENABLE_WAYLAND \
    -u GDK_BACKEND \
    -u QT_QPA_PLATFORM \
    -u SDL_VIDEODRIVER \
    -u ELECTRON_OZONE_PLATFORM_HINT \
    -u SHELL \
    "$x11_command" "$display" -ac -noreset >>"$x11_log" 2>&1 &

  # Immediately bring Termux:X11 activity to foreground (fast native cmd, fallback to am)
  cmd activity start-activity --user 0 -n com.termux.x11/.MainActivity >/dev/null 2>&1 \
    || am start --user 0 -n com.termux.x11/.MainActivity >/dev/null 2>&1 \
    || true

  local i
  for i in $(seq 1 60); do
    x11_connected && return 0
    sleep 0.2
  done
  return 1
}

if [[ "$backend" == "x11" ]]; then
  if ! x11_connected; then
    echo "Starting X11 backend: $MANGO_X11_CMD on $display ..." >&2
    mkdir -p "$sockdir"
    if ! start_termux_x11; then
      # A first launch can lose the race with an X server that is still
      # starting. If the log says the display is busy, give it more time.
      if grep -qiE "already (running|active)|server is already" "$x11_log" 2>/dev/null; then
        echo "Termux:X11 is already active on $display, waiting for it ..." >&2
        for _ in $(seq 1 30); do
          x11_connected && break
          sleep 0.2
        done
      fi
      # Otherwise the socket/lock is almost certainly stale (Termux was
      # killed). Drop it and try once more.
      if ! x11_connected; then
        echo "Removing stale X11 socket/lock on $display and retrying ..." >&2
        rm -f "$sock" "$lock"
        start_termux_x11 || true
      fi
    fi
  fi

  if ! x11_connected; then
    echo "Failed to connect to Termux:X11 on $display." >&2
    echo "Open the Termux:X11 app; server log: $x11_log" >&2
    exit 1
  fi

  # Wait for Termux:X11 window to resize to the full screen resolution.
  # termux-x11 starts with a small default window and the Android app
  # resizes it asynchronously. MangoWM must see the final resolution
  # before creating its output/swapchain, otherwise we render only in the
  # initial top-left corner and the swapchain exhausts its slots.
  echo "Waiting for Termux:X11 to resize to full screen ..." >&2
  resize_wait=0
  dims="" w=0 h=0
  while [ $resize_wait -lt 300 ]; do
    # Try to query X server for screen dimensions. A transient failure here
    # (Termux:X11 still settling, no dimensions line yet) must not abort the
    # restart under set -e; the loop simply retries.
    if command -v xdpyinfo >/dev/null 2>&1; then
      dims="$(xdpyinfo -display "$display" 2>/dev/null | grep -E 'dimensions:' | head -1 | sed 's/.*dimensions:[[:space:]]*\([0-9]*\)x\([0-9]*\).*/\1 \2/' || true)"
    elif command -v python3 >/dev/null 2>&1; then
      # Use python Xlib if available, otherwise quick socket check
      dims=$(python3 -c "
import sys
try:
    from Xlib import display as xdisplay
    d = xdisplay.Display(':0')
    screen = d.screen()
    print(f'{screen.width_in_pixels} {screen.height_in_pixels}')
except:
    pass
" 2>/dev/null || true)
    fi
    if [ -n "$dims" ]; then
      w=$(echo "$dims" | awk '{print $1}')
      h=$(echo "$dims" | awk '{print $2}')
      if [ "$w" -gt 100 ] && [ "$h" -gt 100 ]; then
        echo "X11 ready: ${w}x${h}" >&2
        break
      fi
    fi
    sleep 0.05
    resize_wait=$((resize_wait + 5))
  done
  # If xdpyinfo/xlib not available or failed, fall through after max 300 iterations (15s)
  # but with 0.05s steps we usually exit much faster on real devices

  # Trackpad mode keeps 3D games from receiving absolute-position jumps.
  apply_termux_x11_input_prefs

  reserve_outer_x11_lock
else
  # Nested/headless modes keep the caller's DISPLAY/WAYLAND_DISPLAY.
  :
fi

if [[ -n "${MANGO_BIN:-}" ]]; then
  bin="$MANGO_BIN"
elif command -v mango >/dev/null 2>&1; then
  bin="$(command -v mango)"
elif [[ -x "$script_dir/build/mango" ]]; then
  bin="$script_dir/build/mango"
else
  echo "mango binary not found; run: meson compile -C build" >&2
  exit 1
fi

if [[ ! -x "$bin" ]] && ! command -v "$bin" >/dev/null 2>&1; then
  echo "mango binary not found or not executable: $bin" >&2
  exit 1
fi

if [[ "$bin" == "$priv_bin" ]]; then
  # The private libraries use absolute NEEDED entries for Android EGL/GLES.
  # An inherited LD_LIBRARY_PATH can make the linker resolve those system
  # dependencies in the Termux namespace; RUNPATH is sufficient here.
  unset LD_LIBRARY_PATH
fi
persist_session_env

if [[ -n "$MANGO_GPU_MODEL" ]]; then
  printf 'mango: GPU=%s KGSL=%s low-end=%s renderer=%s X11=%s\n' \
    "$MANGO_GPU_MODEL" \
    "$([[ -e /dev/kgsl-3d0 ]] && echo yes || echo no)" \
    "$MANGO_LOW_END_GPU" "$renderer" "$MANGO_X11_CMD" >&2
fi
if [[ -e /dev/kgsl-3d0 && "$renderer" == "turnip" && -z "${kgsl_root:-}" ]]; then
  printf 'mango: warning: /dev/kgsl-3d0 is present but the KGSL Mesa stack is missing\n' >&2
  printf '  reinstall the driver with: bash %s/setup.sh --from-profile\n' "$script_dir" >&2
fi

# Function to stream mango logs live to terminal while writing to log file
stream_mango_logs() {
  local log_file="$1"
  local mango_pid="$2"
  local tail_pid=""

  # Ensure log file exists
  touch "$log_file"

  # Start tail -f in background to stream logs live
  tail -n +1 -f "$log_file" &
  tail_pid=$!

  # Trap to clean up tail on exit/interrupt (use ${tail_pid:-} for set -u safety)
  trap 'kill "${tail_pid:-}" 2>/dev/null; wait "${tail_pid:-}" 2>/dev/null; release_outer_x11_lock; exit' INT TERM EXIT

  # Wait for mango to exit
  wait "$mango_pid"
  local mango_exit_code=$?

  # Kill tail and clean up trap
  kill "${tail_pid:-}" 2>/dev/null || true
  wait "${tail_pid:-}" 2>/dev/null || true
  trap - INT TERM EXIT

  return $mango_exit_code
}

rm -f "${XDG_RUNTIME_DIR:-$prefix/tmp}/mango-xwayland-display"

if [[ "${MANGO_RESTART:-0}" == "1" ]]; then
  # Launch the restarted compositor with live log streaming
  LOG_FILE="$prefix/tmp/mango-session.log"
  echo "Starting mango (restart) — live logs below (Ctrl+C to stop)..." >&2
  echo "Log file: $LOG_FILE" >&2

  "$bin" "${mango_args[@]}" < /dev/null >>"$LOG_FILE" 2>&1 &
  mango_restart_pid=$!
  refresh_session_display

  # Bring Termux:X11 to foreground after mango starts rendering
  sleep 0.2
  cmd activity start-activity --user 0 --activity-single-top -n com.termux.x11/.MainActivity >/dev/null 2>&1 \
    || am start --user 0 --activity-single-top -n com.termux.x11/.MainActivity >/dev/null 2>&1 \
    || true

  # Stream logs live (this will block until mango exits)
  stream_mango_logs "$LOG_FILE" "$mango_restart_pid"
  rc=$?
  release_outer_x11_lock
  exit $rc
fi

# Normal mode: fork mango and stream logs live
LOG_FILE="$prefix/tmp/mango-session.log"
echo "Starting mango — live logs below (Ctrl+C to stop)..." >&2
echo "Log file: $LOG_FILE" >&2

"$bin" "${mango_args[@]}" < /dev/null >>"$LOG_FILE" 2>&1 &
mango_pid=$!
refresh_session_display

# Give mango a moment to create its window and send first frame, then bring X11 to front
sleep 0.2
cmd activity start-activity --user 0 --activity-single-top -n com.termux.x11/.MainActivity >/dev/null 2>&1 \
  || am start --user 0 --activity-single-top -n com.termux.x11/.MainActivity >/dev/null 2>&1 \
  || true

# Stream logs live (this will block until mango exits)
stream_mango_logs "$LOG_FILE" "$mango_pid"
rc=$?
release_outer_x11_lock
exit $rc
