#!/data/data/com.termux/files/usr/bin/bash
#
# setup.sh - single interactive installer for mango-termux.
#
# It installs the Termux build dependencies, optionally the Noctalia shell and
# the desktop integrations, configures the selected GPU/X11 backends, and
# finally installs the single user-facing launcher: mango-termux.
#
# Usage:
#   bash setup.sh                 interactive installation
#   bash setup.sh --from-profile  reinstall/update using the saved profile
#   bash setup.sh --yes           accept the default answers
#   bash setup.sh --help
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
export PREFIX HOME TMPDIR

profile_dir="$PREFIX/etc/mango-termux"
install_env="$profile_dir/install.env"
profile="$profile_dir/setup.conf"
private_dir="$PREFIX/libexec/mango-termux"

quiet=0
from_profile=0
assume_yes=0
skip_deps=0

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

usage() {
  cat <<'EOF'
Install or update mango-termux with one interactive pipeline.

Options:
  --from-profile  Reuse $PREFIX/etc/mango-termux/setup.conf without prompts.
  --with-deps     With --from-profile, install/update system packages too.
  --yes           Accept all default answers (non-interactive).
  --no-deps       Do not touch the package manager (for offline reinstalls).
  --quiet         Print only warnings and errors.
  -h, --help      Show this help.

The installer writes the selected configuration to:
  $PREFIX/etc/mango-termux/setup.conf

After installation the only launcher you need is:
  mango-termux
EOF
}

while (($#)); do
  case "$1" in
    --from-profile) from_profile=1 ;;
    --with-deps) skip_deps=0 ;;
    --no-deps) skip_deps=1 ;;
    --yes) assume_yes=1 ;;
    --quiet) quiet=1 ;;
    -h|--help) usage; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
  shift
done

if ((from_profile)) && [[ ! -r $profile ]]; then
  die "saved profile not found: $profile (run: bash setup.sh)"
fi

load_profile() {
  # install.env is the primary source; setup.conf is kept for compatibility.
  local env_file="$install_env"
  [[ -r $env_file ]] || env_file="$profile"
  [[ -r $env_file ]] || return 1
  # shellcheck disable=SC1090
  set -a
  . "$env_file"
  set +a
  return 0
}

if ((from_profile)); then
  load_profile
  skip_deps=1
fi

x11_cmd="${MANGO_X11_CMD:-}"
install_noctalia="${MANGO_WITH_NOCTALIA:-}"
install_integrations="${MANGO_WITH_PATCHES:-}"
driver="${MANGO_DRIVER:-}"

ask() {
  local prompt="$1" default="$2" answer=""
  if ((assume_yes)) || [[ ! -t 0 ]]; then
    printf '%s' "$default"
    return 0
  fi
  read -r -p "$prompt [$default]: " answer || true
  printf '%s' "${answer:-$default}"
}

ask_yes_no() {
  local prompt="$1" default="$2" answer
  answer="$(ask "$prompt (Y/n)" "$default")"
  case "${answer,,}" in
    y|yes|1|true|on|д|да) return 0 ;;
    *) return 1 ;;
  esac
}

pkg_installed() {
  command -v dpkg >/dev/null 2>&1 && dpkg -s "$1" >/dev/null 2>&1
}

apt_install_checked() {
  local -a missing=() pkg
  for pkg in "$@"; do
    pkg_installed "$pkg" || missing+=("$pkg")
  done
  ((${#missing[@]})) || return 0
  if apt install -y "${missing[@]}"; then
    return 0
  fi
  warn "batch install failed; retrying packages one by one"
  for pkg in "${missing[@]}"; do
    apt install -y "$pkg" || warn "could not install: $pkg"
  done
}

stage_dependencies() {
  info "==> Step 0: Termux packages"
  if ((skip_deps)); then
    info "    skipping package installation (--no-deps/--from-profile)"
    return 0
  fi
  command -v apt >/dev/null 2>&1 || {
    warn "apt is not available; install the build dependencies manually"
    return 0
  }

  apt update || warn "apt update failed; continuing with the current package lists"
  apt install -y x11-repo tur-repo || warn "could not install x11-repo/tur-repo"
  apt update || warn "apt update failed after adding the repositories"

  apt_install_checked \
    termux-x11-nightly clang pkg-config ninja patchelf git python-pip \
    wlroots libwayland libwayland-protocols libxkbcommon libpixman \
    libdrm libxcb xcb-util-wm xcb-util-renderutil xwayland \
    libglvnd-dev mesa mesa-dev mesa-vulkan-icd-freedreno \
    littlecms vulkan-loader pcre2 pango cjson libandroid-wordexp \
    dpkg curl

  # Optional native Noctalia dependencies. Keep them best-effort: MangoWM
  # itself still builds and runs without a glibc rootfs.
  apt_install_checked glibc-repo proot-distro foot
  apt update || warn "apt update failed after adding glibc-repo"
  apt_install_checked glibc-runner

  if ! command -v meson >/dev/null 2>&1; then
    info "    installing Meson with pip"
    python -m pip install --user meson || warn "could not install Meson with pip"
  fi
  info "    package step complete"
}

choose_x11_backend() {
  local default_choice=1 answer
  if ((from_profile)); then
    # Keep the saved choice when re-applying a profile (update.sh).
    info ""
    info "==> Step 1: X11 server"
    info "    using saved backend: ${x11_cmd:-termux-x11}"
    return 0
  fi
  if command -v termux-x11-extra >/dev/null 2>&1 || pkg_installed termux-x11-extra; then
    info ""
    info "==> Step 1: X11 server"
    info "    1) termux-x11 (default)"
    info "    2) termux-x11-extra"
    answer="$(ask "Select the X11 server" "1")"
    case "$answer" in
      2|termux-x11-extra|extra) x11_cmd=termux-x11-extra ;;
      *) x11_cmd=termux-x11 ;;
    esac
  else
    x11_cmd=termux-x11
    info ""
    info "==> Step 1: X11 server"
    info "    termux-x11-extra is not installed; using termux-x11"
  fi
}

choose_noctalia() {
  if ((from_profile)); then
    return 0
  fi
  info ""
  info "==> Step 2: Noctalia shell"
  if ask_yes_no "Install the Noctalia desktop shell?" "y"; then
    install_noctalia=1
  else
    install_noctalia=0
  fi
}

choose_integrations() {
  if ((from_profile)); then
    return 0
  fi
  info ""
  info "==> Step 3: Patches and integrations"
  info "    Firefox GPU launcher, terminal desktop entries, TERMINAL env, autostart."
  if ask_yes_no "Install additional patches and integrations?" "y"; then
    install_integrations=1
  else
    install_integrations=0
  fi
}

choose_driver() {
  local answer
  if ((from_profile)); then
    case "$driver" in
      freedreno|"") driver=freedreno ;;
      *) die "unsupported driver in the saved profile: $driver" ;;
    esac
    return 0
  fi
  info ""
  info "==> Step 4: Graphics driver"
  while :; do
    info "    1) freedreno (Adreno / Turnip + Zink)"
    info "    2) panfrost (Mali - soon / скоро)"
    answer="$(ask "Select the GPU driver" "1")"
    case "$answer" in
      1|freedreno)
        driver=freedreno
        return 0
        ;;
      2|panfrost)
        info ""
        info "    Panfrost support is coming soon (soon / скоро)."
        info "    Please use freedreno for now."
        info ""
        if ((assume_yes)) || [[ ! -t 0 ]]; then
          driver=freedreno
          return 0
        fi
        ;;
      *)
        info "    Please choose 1 (freedreno) or 2 (panfrost)."
        ;;
    esac
  done
}

print_summary() {
  local x11_label noctalia_label integrations_label
  case "$x11_cmd" in
    termux-x11-extra) x11_label="termux-x11-extra" ;;
    *) x11_label="termux-x11" ;;
  esac
  [[ "$install_noctalia" == 1 ]] && noctalia_label="yes" || noctalia_label="no"
  [[ "$install_integrations" == 1 ]] && integrations_label="yes" || integrations_label="no"

  info ""
  info "==> Step 5: Summary"
  info "    X11 server:          $x11_label"
  info "    Noctalia shell:      $noctalia_label"
  info "    Integrations:        $integrations_label"
  info "    Graphics driver:     $driver (Turnip + Zink / KGSL)"
  info ""
}

write_profile() {
  local tmp
  mkdir -p "$profile_dir" || die "cannot create $profile_dir"

  # install.env is the single source of truth for the saved installation
  # choices. It is read by mango-termux and update.sh.
  tmp="$(mktemp "$profile_dir/.install.env.XXXXXX")" || die "cannot create a temporary profile"
  {
    printf '# Generated by setup.sh. Used by mango-termux and update.sh.\n'
    printf 'MANGO_X11_CMD=%q\n' "${x11_cmd:-termux-x11}"
    printf 'MANGO_WITH_NOCTALIA=%q\n' "${install_noctalia:-0}"
    printf 'MANGO_WITH_PATCHES=%q\n' "${install_integrations:-0}"
    printf 'MANGO_DRIVER=%q\n' "${driver:-freedreno}"
  } >"$tmp"
  chmod 0644 "$tmp"
  mv -f "$tmp" "$install_env"
  info "saved installation profile: $install_env"

  # Keep setup.conf for backward compatibility.
  tmp="$(mktemp "$profile_dir/.setup.conf.XXXXXX")" || die "cannot create a temporary profile"
  {
    printf '# Generated by setup.sh. Used by update.sh and mango-termux.\n'
    printf 'MANGO_SETUP_VERSION=1\n'
    printf 'MANGO_SETUP_X11_BACKEND=%q\n' "${x11_cmd:-termux-x11}"
    printf 'MANGO_SETUP_NOCTALIA=%q\n' "${install_noctalia:-0}"
    printf 'MANGO_SETUP_INTEGRATIONS=%q\n' "${install_integrations:-0}"
    printf 'MANGO_SETUP_DRIVER=%q\n' "${driver:-freedreno}"
  } >"$tmp"
  chmod 0644 "$tmp"
  mv -f "$tmp" "$profile"
  info "saved installation profile (compat): $profile"
}

backup_once() {
  local file="$1" backup="$1.mango-bak"
  [[ -e $backup || -L $backup ]] && return 0
  cp -a "$file" "$backup" 2>/dev/null || {
    warn "cannot create backup: $backup"
    return 1
  }
}

set_mode_from() {
  local reference="$1" target="$2" mode
  chmod --reference="$reference" "$target" 2>/dev/null && return 0
  mode="$(stat -c '%a' "$reference" 2>/dev/null || true)"
  [[ -n $mode ]] && chmod "$mode" "$target" 2>/dev/null || true
}

emit_firefox_wrapper() {
  local out="$1"
  cat >"$out" <<'FIREFOX_WRAPPER'
#!/data/data/com.termux/files/usr/bin/bash
# Firefox launcher generated by mango-termux setup.sh.
# Uses the DMA-BUF-capable Mesa Zink/Turnip stack for WebGL.
set -euo pipefail

prefix="${PREFIX:-/data/data/com.termux/files/usr}"
firefox="$prefix/lib/firefox/firefox"

if [[ ! -x $firefox ]]; then
  echo "error: Firefox is not installed at $firefox" >&2
  exit 1
fi

if [[ -n ${WAYLAND_DISPLAY:-} ]]; then
  if [[ $WAYLAND_DISPLAY == /* ]]; then
    wayland_socket="$WAYLAND_DISPLAY"
  else
    wayland_socket="${XDG_RUNTIME_DIR:-${TMPDIR:-$prefix/tmp}}/$WAYLAND_DISPLAY"
  fi
  [[ -S $wayland_socket ]] && export MOZ_ENABLE_WAYLAND=1 || export MOZ_ENABLE_WAYLAND=0
else
  export MOZ_ENABLE_WAYLAND=0
fi
export MOZ_X11_EGL=1

private_mesa="${MESA_KGSL_DIR:-$prefix/opt/mesa-kgsl}"
mesa=""
if [[ -f $private_mesa/lib/dri/zink_dri.so ]] &&
   compgen -G "$private_mesa/lib/libgallium*.so" >/dev/null; then
  mesa="$private_mesa"
elif [[ -f $prefix/lib/dri/zink_dri.so ]] &&
     compgen -G "$prefix/lib/libgallium*.so" >/dev/null; then
  mesa="$prefix"
fi

if [[ -z $mesa ]]; then
  echo "warning: no usable Mesa Zink stack found; using the current environment" >&2
  exec "$firefox" "$@"
fi

export LD_LIBRARY_PATH="$mesa/lib"
export LIBGL_DRIVERS_PATH="$mesa/lib/dri"
export GBM_BACKENDS_PATH="$mesa/lib/gbm"
export MESA_LOADER_DRIVER_OVERRIDE=zink
export GALLIUM_DRIVER=zink
export FD_KGSL_DMABUF=1

icd=""
if [[ -f $mesa/share/vulkan/icd.d/freedreno_icd.aarch64.json ]]; then
  icd="$mesa/share/vulkan/icd.d/freedreno_icd.aarch64.json"
elif [[ -f $prefix/share/vulkan/icd.d/freedreno_icd.aarch64.json ]]; then
  icd="$prefix/share/vulkan/icd.d/freedreno_icd.aarch64.json"
fi
if [[ -n $icd ]]; then
  export VK_DRIVER_FILES="$icd" VK_ICD_FILENAMES="$icd"
else
  unset VK_DRIVER_FILES VK_ICD_FILENAMES
fi

egl=""
if [[ -f $mesa/share/glvnd/egl_vendor.d/50_mesa.json ]]; then
  egl="$mesa/share/glvnd/egl_vendor.d/50_mesa.json"
elif [[ -f $prefix/share/glvnd/egl_vendor.d/50_mesa.json ]]; then
  egl="$prefix/share/glvnd/egl_vendor.d/50_mesa.json"
fi
if [[ -n $egl ]]; then
  export __EGL_VENDOR_LIBRARY_FILENAMES="$egl"
else
  unset __EGL_VENDOR_LIBRARY_FILENAMES
fi

unset EGL_PLATFORM LIBGL_ALWAYS_SOFTWARE MESA_GL_VERSION_OVERRIDE
exec "$firefox" "$@"
FIREFOX_WRAPPER
}

install_firefox_wrapper() {
  local target="$PREFIX/bin/firefox" tmp
  [[ -x "$PREFIX/lib/firefox/firefox" ]] || return 0
  mkdir -p "$PREFIX/bin" || return 0
  tmp="$(mktemp "$PREFIX/bin/.firefox.XXXXXX")" || return 0
  emit_firefox_wrapper "$tmp"
  chmod 0755 "$tmp"
  if [[ -e $target || -L $target ]] && ! cmp -s "$tmp" "$target"; then
    backup_once "$target" || true
  fi
  if ! mv -f "$tmp" "$target"; then
    rm -f "$tmp"
    warn "cannot install Firefox launcher: $target"
    return 0
  fi
  info "installed Firefox GPU launcher: $target"
}

patch_firefox_desktop() {
  local file="$1" tmp
  tmp="$(mktemp "${file}.tmp.XXXXXX")" || return 0
  if ! awk -v wrapper="$PREFIX/bin/firefox" '
    function basename_of(path, n, parts) {
      n = split(path, parts, "/")
      return parts[n]
    }
    function token_at(value, pos, len, start) {
      len = length(value)
      while (pos <= len && (substr(value, pos, 1) == " " || substr(value, pos, 1) == "\t"))
        pos++
      if (pos > len) { TOKEN = ""; TOKEN_END = pos; return pos }
      start = pos
      while (pos <= len && substr(value, pos, 1) != " " && substr(value, pos, 1) != "\t")
        pos++
      TOKEN = substr(value, start, pos - start)
      TOKEN_END = pos
      return pos
    }
    function parse_command(value, pos, first) {
      pos = token_at(value, 1)
      if (TOKEN == "") return ""
      first = TOKEN
      if (basename_of(first) == "env") {
        while (1) {
          pos = token_at(value, pos)
          if (TOKEN == "") return ""
          if (TOKEN == "--") {
            pos = token_at(value, pos)
            if (TOKEN == "") return ""
            CMD_END = TOKEN_END
            return TOKEN
          }
          if (substr(TOKEN, 1, 1) == "-") {
            if (TOKEN == "-u" || TOKEN == "--unset") {
              pos = token_at(value, pos)
              if (TOKEN == "") return ""
            }
            continue
          }
          CMD_END = TOKEN_END
          return TOKEN
        }
      }
      CMD_END = TOKEN_END
      return first
    }
    {
      if (index($0, "Exec=") == 1) {
        value = substr($0, 6)
        sub(/^[[:space:]]+/, "", value)
        command = parse_command(value)
        base = basename_of(command)
        if (base == "firefox" || base == "mango-firefox") {
          tail = substr(value, CMD_END)
          print "Exec=" wrapper tail
          next
        }
      }
      print
    }
  ' "$file" >"$tmp" 2>/dev/null; then
    rm -f "$tmp"
    warn "cannot rewrite desktop entry: $file"
    return 0
  fi
  if cmp -s "$file" "$tmp"; then
    rm -f "$tmp"
    return 0
  fi
  backup_once "$file" || {
    rm -f "$tmp"
    return 0
  }
  set_mode_from "$file" "$tmp"
  if ! mv -f "$tmp" "$file"; then
    rm -f "$tmp"
    warn "cannot replace desktop entry: $file"
    return 0
  fi
  info "patched Firefox desktop entry: $file"
}

patch_firefox_desktops() {
  local file
  [[ -d "$PREFIX/share/applications" ]] || return 0
  while IFS= read -r -d '' file; do
    [[ -f $file ]] || continue
    grep -qi 'firefox' "$file" || continue
    grep -q '^Exec=' "$file" || continue
    patch_firefox_desktop "$file"
  done < <(find "$PREFIX/share/applications" -maxdepth 1 -type f -name '*.desktop' -print0 2>/dev/null || true)
}

restore_terminal_desktop() {
  local file="$1" backup="$1.mango-bak" tmp
  if [[ -e $backup && ! -L $backup ]] && ! grep -q 'mango-host-run' "$backup"; then
    tmp="$(mktemp "${file}.tmp.XXXXXX")" || return 0
    cp "$backup" "$tmp" 2>/dev/null || { rm -f "$tmp"; return 0; }
    set_mode_from "$backup" "$tmp"
    if mv -f "$tmp" "$file"; then
      info "restored terminal desktop entry: $file"
    else
      rm -f "$tmp"
    fi
    return 0
  fi

  grep -q 'mango-host-run' "$file" || return 0
  tmp="$(mktemp "${file}.tmp.XXXXXX")" || return 0
  if ! awk '
    function token_at(value, pos, len, start) {
      len = length(value)
      while (pos <= len && (substr(value, pos, 1) == " " || substr(value, pos, 1) == "\t"))
        pos++
      if (pos > len) { TOKEN = ""; TOKEN_START = pos; return pos }
      start = pos
      while (pos <= len && substr(value, pos, 1) != " " && substr(value, pos, 1) != "\t")
        pos++
      TOKEN = substr(value, start, pos - start)
      TOKEN_START = start
      return pos
    }
    {
      if (index($0, "Exec=") == 1) {
        value = substr($0, 6)
        sub(/^[[:space:]]+/, "", value)
        n = split(value, parts, /[[:space:]]+/)
        for (i = 1; i <= n; i++) {
          if (parts[i] == "mango-host-run" && i < n) {
            out = ""
            for (j = i + 1; j <= n; j++) out = out (out == "" ? "" : " ") parts[j]
            print "Exec=" out
            next
          }
        }
      }
      print
    }
  ' "$file" >"$tmp" 2>/dev/null; then
    rm -f "$tmp"
    warn "cannot rewrite desktop entry: $file"
    return 0
  fi
  if cmp -s "$file" "$tmp"; then
    rm -f "$tmp"
    return 0
  fi
  backup_once "$file" || { rm -f "$tmp"; return 0; }
  set_mode_from "$file" "$tmp"
  if mv -f "$tmp" "$file"; then
    info "restored terminal desktop entry: $file"
  else
    rm -f "$tmp"
  fi
}

restore_terminal_desktops() {
  local file base
  [[ -d "$PREFIX/share/applications" ]] || return 0
  while IFS= read -r -d '' file; do
    [[ -f $file ]] || continue
    base="${file##*/}"
    base="${base,,}"
    case "$base" in
      kitty*.desktop|foot*.desktop|*ghostty*.desktop)
        restore_terminal_desktop "$file"
        ;;
      *)
        grep -q 'mango-host-run' "$file" && restore_terminal_desktop "$file"
        ;;
    esac
  done < <(find "$PREFIX/share/applications" -maxdepth 1 -type f -name '*.desktop' -print0 2>/dev/null || true)
}

create_terminal_configs() {
  local shell="$PREFIX/bin/fish"
  [[ -x $shell ]] || shell="$PREFIX/bin/bash"
  local config="${XDG_CONFIG_HOME:-$HOME/.config}"

  if [[ ! -e "$config/kitty/kitty.conf" ]]; then
    mkdir -p "$config/kitty" 2>/dev/null && printf 'shell %s\n' "$shell" >"$config/kitty/kitty.conf" 2>/dev/null || true
  fi
  if [[ ! -e "$config/foot/foot.ini" ]]; then
    mkdir -p "$config/foot" 2>/dev/null && printf '[main]\nshell=%s\n' "$shell" >"$config/foot/foot.ini" 2>/dev/null || true
  fi
  if [[ ! -e "$config/ghostty/config.ghostty" ]]; then
    mkdir -p "$config/ghostty" 2>/dev/null && printf 'command = %s\n' "$shell" >"$config/ghostty/config.ghostty" 2>/dev/null || true
  fi
}

detect_terminal() {
  if [[ -x "$private_dir/noctalia-terminal" ]]; then
    printf '%s\n' "$private_dir/noctalia-terminal"
    return 0
  fi
  local candidate
  for candidate in foot kitty ghostty alacritty wezterm xterm; do
    if command -v "$candidate" >/dev/null 2>&1; then
      command -v "$candidate"
      return 0
    fi
  done
  return 1
}

ensure_terminal_env() {
  local terminal file tmp line
  terminal="$(detect_terminal)" || {
    info "no supported terminal found; TERMINAL env is left unset"
    return 0
  }
  file="${XDG_CONFIG_HOME:-$HOME/.config}/mango/env.conf"
  line="env=TERMINAL,$terminal"
  mkdir -p "${file%/*}" 2>/dev/null || return 0

  if [[ -f $file ]] && grep -q '^env=TERMINAL,' "$file"; then
    grep -qxF "$line" "$file" && return 0
    tmp="$(mktemp "${file}.tmp.XXXXXX")" || return 0
    if ! awk -v line="$line" '
      /^env=TERMINAL,/ { if (!done) { print line; done = 1 } next }
      { print }
      END { if (!done) print line }
    ' "$file" >"$tmp" 2>/dev/null; then
      rm -f "$tmp"
      return 0
    fi
  else
    tmp="$(mktemp "${file}.tmp.XXXXXX")" || return 0
    if [[ -f $file ]]; then
      cat "$file" >"$tmp" 2>/dev/null || { rm -f "$tmp"; return 0; }
    fi
    printf '%s\n' "$line" >>"$tmp"
  fi

  if cmp -s "$file" "$tmp"; then
    rm -f "$tmp"
    return 0
  fi
  [[ -f $file ]] && backup_once "$file"
  [[ -f $file ]] && set_mode_from "$file" "$tmp"
  if mv -f "$tmp" "$file"; then
    info "set TERMINAL env: $file ($terminal)"
  else
    rm -f "$tmp"
    warn "cannot update TERMINAL env: $file"
  fi
}

ensure_noctalia_autostart() {
  local conf="$HOME/.config/mango/config.conf"
  local mics="$HOME/.config/mango/mics.conf"
  local autostart="exec=sh -c 'sleep 0.2 && exec noctalia'"
  local tmp

  [[ -x "$PREFIX/bin/noctalia" ]] || return 0
  mkdir -p "$HOME/.config/mango" 2>/dev/null || return 0

  if [[ ! -f $mics ]]; then
    printf '%s\n' "$autostart" >"$mics" 2>/dev/null || true
  else
    tmp="$(mktemp "${mics}.tmp.XXXXXX")" || return 0
    if ! awk -v line="$autostart" '
      /^[[:space:]]*exec[[:space:]]*=[[:space:]]*.*noctalia/ { if (!seen) { print line; seen = 1 } next }
      { print }
      END { if (!seen) print line }
    ' "$mics" >"$tmp" 2>/dev/null; then
      rm -f "$tmp"
      return 0
    fi
    if ! cmp -s "$mics" "$tmp"; then
      backup_once "$mics" || { rm -f "$tmp"; return 0; }
      set_mode_from "$mics" "$tmp"
      mv -f "$tmp" "$mics" 2>/dev/null || rm -f "$tmp"
    else
      rm -f "$tmp"
    fi
  fi

  [[ -f $conf ]] || return 0
  grep -qE '^[[:space:]]*source(_optional)?[[:space:]]*=[[:space:]]*.*mics\.conf' "$conf" && return 0
  tmp="$(mktemp "${conf}.tmp.XXXXXX")" || return 0
  cp "$conf" "$tmp" 2>/dev/null || { rm -f "$tmp"; return 0; }
  printf '\n# Noctalia autostart (mics.conf)\nsource=./mics.conf\n' >>"$tmp"
  backup_once "$conf" || { rm -f "$tmp"; return 0; }
  set_mode_from "$conf" "$tmp"
  mv -f "$tmp" "$conf" 2>/dev/null || rm -f "$tmp"
}

cleanup_legacy_commands() {
  local name
  # Remove the legacy, per-tool mango-* commands. setup.sh folds their logic
  # into a single pipeline, and mango-termux is the only user-facing launcher.
  for name in \
    mango-integrate mango-noctalia mango-firefox mango-gpu-run \
    mango-gpu-probe mango-x11-check; do
    rm -f "$PREFIX/bin/$name" 2>/dev/null || true
    rm -f "$PREFIX/bin/$name".mango-bak "$PREFIX/bin/$name".proot-bak 2>/dev/null || true
  done
  rm -f "$PREFIX/bin/mango-noctalia.mango-bak" "$PREFIX/bin/noctalia.proot-bak" 2>/dev/null || true
  rm -f "$PREFIX/bin/mango-integrate.stamp" 2>/dev/null || true
}

apply_integrations() {
  info ""
  info "==> Applying desktop integrations"
  cleanup_legacy_commands
  restore_terminal_desktops
  if [[ "$install_integrations" == 1 ]]; then
    install_firefox_wrapper
    patch_firefox_desktops
    create_terminal_configs
    ensure_terminal_env
  fi
  if [[ "$install_noctalia" == 1 && -x "$PREFIX/bin/noctalia" ]]; then
    ensure_noctalia_autostart
  fi
}

install_mango() {
  info ""
  info "==> Building and installing MangoWM"
  MANGO_SKIP_INTEGRATIONS=1 bash "$self_dir/build-termux.sh"
}

install_noctalia_stack() {
  [[ "$install_noctalia" == 1 ]] || return 0
  info ""
  info "==> Installing the Noctalia shell"
  if ! bash "$self_dir/install-noctalia-termux.sh" --quiet --no-integrate; then
    warn "Noctalia installation failed; MangoWM is still installed and usable"
    return 0
  fi
}

stage_dependencies
choose_x11_backend
choose_noctalia
choose_integrations
choose_driver
print_summary

if ((!assume_yes)) && ((!from_profile)); then
  if ! ask_yes_no "Continue installation?" "y"; then
    info "Installation cancelled."
    exit 0
  fi
fi

write_profile
install_mango
install_noctalia_stack
apply_integrations
cleanup_legacy_commands

info ""
info "Installation complete."
info "Start the session with:"
info "  mango-termux"
info "Update later with:"
info "  bash update.sh"
