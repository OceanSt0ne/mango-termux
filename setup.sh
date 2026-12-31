#!/data/data/com.termux/files/usr/bin/bash
#
# setup.sh - interactive TUI installer for mango-termux.
#
# It installs the Termux build dependencies, optionally the Noctalia shell and
# the desktop integrations, configures the selected GPU/X11 backends, and
# finally installs the single user-facing launcher: mango-termux.
#
# Usage:
#   bash setup.sh                 interactive TUI installation
#   bash setup.sh --from-profile  reinstall/update using the saved profile
#   bash setup.sh --yes           accept all defaults (non-interactive)
#   bash setup.sh --no-deps       skip package installation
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
# Make pip-installed build tools (meson, ninja) visible even when the caller
# starts with a minimal PATH.
: "${PATH:=}"
for _path_dir in "$PREFIX/bin" "$HOME/.local/bin"; do
  case ":$PATH:" in
    *":$_path_dir:"*) ;;
    *) PATH="$_path_dir${PATH:+:$PATH}" ;;
  esac
done
unset _path_dir
export PREFIX HOME TMPDIR PATH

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
Install or update mango-termux with an interactive TUI installer.

Options:
  --from-profile  Reuse $PREFIX/etc/mango-termux/install.env without prompts.
  --with-deps     With --from-profile, install/update system packages too.
  --yes           Accept all default answers (non-interactive).
  --no-deps       Do not touch the package manager (for offline reinstalls).
  --quiet         Print only warnings and errors.
  -h, --help      Show this help.

The installer writes the selected configuration to:
  $PREFIX/etc/mango-termux/install.env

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

if ((from_profile)) && [[ ! -r $install_env && ! -r $profile ]]; then
  die "saved profile not found: $install_env (run: bash setup.sh)"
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

# =====================================================================
# Pure-Bash TUI renderer (ANSI escape codes, no dialog/whiptail)
# All TUI output goes to /dev/tty; all input is read from /dev/tty.
# set -e is disabled around TUI code so a read() return != 0 does not abort.
# =====================================================================

# Resolve the output terminal for TUI drawing. Prefer /dev/tty (the real
# controlling terminal) so the menu is visible even when stdout is redirected.
# Fall back to stderr when /dev/tty is unavailable (e.g. under timeout or in
# a non-interactive context).
if [[ -t 0 && -w /dev/tty ]]; then
  TUI_TTY="/dev/tty"
else
  TUI_TTY="/dev/stderr"
fi

restore_cursor() {
  printf '\033[?25h' >"$TUI_TTY" 2>/dev/null  # show cursor
  [[ -t 0 ]] && stty echo 2>/dev/null || true
}
trap 'restore_cursor' EXIT INT TERM

tui_clear() {
  printf '\033[H\033[2J' >"$TUI_TTY"
}

tui_hide_cursor() {
  printf '\033[?25l' >"$TUI_TTY"
}

tui_show_cursor() {
  printf '\033[?25h' >"$TUI_TTY"
}

# Draw a double-line box title: ┌─────┐ / │ title │ / └─────┘
tui_draw_box() {
  local title="$1" step="$2"
  local width=60
  local i pad spad
  printf '\033[1;36m' >"$TUI_TTY"  # cyan
  printf '┌' >"$TUI_TTY"
  for ((i = 0; i < width - 2; i++)); do printf '─' >"$TUI_TTY"; done
  printf '┐\n' >"$TUI_TTY"
  printf '│' >"$TUI_TTY"
  pad=$(( (width - 2 - ${#title}) / 2 ))
  (( pad < 0 )) && pad=0
  printf '%*s%s%*s' "$pad" "" "$title" "$((width - 2 - pad - ${#title}))" "" >"$TUI_TTY"
  printf '│\n' >"$TUI_TTY"
  if [[ -n $step ]]; then
    printf '│' >"$TUI_TTY"
    spad=$(( (width - 2 - ${#step}) / 2 ))
    (( spad < 0 )) && spad=0
    printf '%*s%s%*s' "$spad" "" "$step" "$((width - 2 - spad - ${#step}))" "" >"$TUI_TTY"
    printf '│\n' >"$TUI_TTY"
  fi
  printf '└' >"$TUI_TTY"
  for ((i = 0; i < width - 2; i++)); do printf '─' >"$TUI_TTY"; done
  printf '┘\033[0m\n' >"$TUI_TTY"
}

# Draw one menu item:  > [1] label  desc
tui_draw_item() {
  local idx="$1" label="$2" desc="$3" disabled="$4"
  local num=$((idx + 1))
  if [[ $idx -eq $TUI_SELECTED ]]; then
    printf '\033[1;33m> \033[0m' >"$TUI_TTY"  # yellow highlight
  else
    printf '  ' >"$TUI_TTY"
  fi
  if [[ $disabled == "1" ]]; then
    printf '\033[0;90m' >"$TUI_TTY"  # dim gray (unavailable)
  elif [[ $idx -eq $TUI_SELECTED ]]; then
    printf '\033[1;32m' >"$TUI_TTY"  # bright green (selected)
  else
    printf '\033[0;37m' >"$TUI_TTY"  # white
  fi
  printf '[%d] %s' "$num" "$label" >"$TUI_TTY"
  if [[ -n $desc ]]; then
    printf '  %s' "$desc" >"$TUI_TTY"
  fi
  printf '\033[0m\n' >"$TUI_TTY"
}

# Read one keypress from /dev/tty, handling ANSI escape sequences for arrow keys.
# Uses read -rsn1 -t 0.1 for escape-sequence parts so a lone Esc does not hang.
# Termux/Android on-screen keyboard sends \r (not \n) for Enter; also handle
# empty string and alternative CSI sequences \x1bOA / \x1bOB.
tui_get_key() {
  # Disable exit-on-error inside this subshell so read() timeouts do not abort.
  set +e 2>/dev/null || true
  local key="" k2="" k3=""
  IFS= read -rsn1 key <"$TUI_TTY" || true
  # Empty string can occur on some terminals for Enter
  if [[ -z "$key" ]]; then
    printf 'ENTER'
    return
  fi
  if [[ $key == $'\x1b' ]]; then
    IFS= read -rsn1 -t 0.1 k2 <"$TUI_TTY" || true
    if [[ $k2 == '[' ]]; then
      IFS= read -rsn1 -t 0.1 k3 <"$TUI_TTY" || true
      case $k3 in
        A|OA) printf 'UP' ;;
        B|OB) printf 'DOWN' ;;
        *) printf 'ESC' ;;
      esac
    elif [[ $k2 == 'O' ]]; then
      # \x1bOA / \x1bOB arrow keys (some terminals)
      IFS= read -rsn1 -t 0.1 k3 <"$TUI_TTY" || true
      case $k3 in
        A) printf 'UP' ;;
        B) printf 'DOWN' ;;
        *) printf 'ESC' ;;
      esac
    else
      printf 'ESC'
    fi
    return
  fi
  if [[ $key == $'\n' || $key == $'\r' ]]; then
    printf 'ENTER'
    return
  fi
  if [[ $key == $'\x7f' || $key == $'\b' ]]; then
    printf 'BACK'
    return
  fi
  printf '%s' "$key"
}

# Run a TUI menu. Globals used:
#   TUI_TITLE  TUI_STEP  TUI_HINT  TUI_SELECTED  TUI_STATUS  TUI_STATUS_COLOR
#   TUI_INFO   (array of extra info lines shown between box and items)
#   TUI_ITEMS  (array of "label|desc|disabled")
# Echoes the selected index (0-based) or "BACK".
tui_input_loop() {
  local key item_count=${#TUI_ITEMS[@]}
  TUI_SELECTED=0
  TUI_STATUS=""
  TUI_STATUS_COLOR=""

  tui_hide_cursor

  # Disable set -e for the duration of the TUI loop so that read() returning
  # non-zero (e.g. timeout on escape-sequence parts) does not abort the script.
  set +e

  while true; do
    # Draw the full menu to /dev/tty BEFORE reading any key.
    tui_clear
    tui_draw_box "$TUI_TITLE" "$TUI_STEP"
    printf '\n' >"$TUI_TTY"

    # Extra info lines (summary, warnings, etc.)
    if (( ${#TUI_INFO[@]} > 0 )); then
      local line
      for line in "${TUI_INFO[@]}"; do
        printf '  %s\n' "$line" >"$TUI_TTY"
      done
      printf '\n' >"$TUI_TTY"
    fi

    local i label desc disabled
    for ((i = 0; i < item_count; i++)); do
      IFS='|' read -r label desc disabled <<< "${TUI_ITEMS[$i]}"
      tui_draw_item "$i" "$label" "$desc" "${disabled:-0}"
    done

    printf '\n' >"$TUI_TTY"
    if [[ -n $TUI_STATUS ]]; then
      printf '%b\n' "$TUI_STATUS_COLOR$TUI_STATUS\033[0m" >"$TUI_TTY"
    fi
    printf '\n\033[0;36m%s\033[0m\n' "$TUI_HINT" >"$TUI_TTY"

    # Read a single key from /dev/tty (no subshell pipe before read).
    local tui_key=""
    tui_key="$(tui_get_key)"
    case "$tui_key" in
      UP)
        if (( TUI_SELECTED > 0 )); then
          ((TUI_SELECTED--))
        else
          TUI_SELECTED=$((item_count - 1))
        fi
        ;;
      DOWN)
        if (( TUI_SELECTED < item_count - 1 )); then
          ((TUI_SELECTED++))
        else
          TUI_SELECTED=0
        fi
        ;;
      ENTER)
        IFS='|' read -r _ _ disabled <<< "${TUI_ITEMS[$TUI_SELECTED]}"
        if [[ $disabled == "1" ]]; then
          TUI_STATUS="This option is not available yet. Please select another."
          TUI_STATUS_COLOR='\033[0;31m'
        else
          tui_show_cursor
          printf '%d' "$TUI_SELECTED"
          set -e
          return 0
        fi
        ;;
      [1-9])
        local d=$((10#$tui_key - 1))
        if (( d >= 0 && d < item_count )); then
          IFS='|' read -r _ _ disabled <<< "${TUI_ITEMS[$d]}"
          if [[ $disabled == "1" ]]; then
            TUI_STATUS="This option is not available yet. Please select another."
            TUI_STATUS_COLOR='\033[0;31m'
          else
            tui_show_cursor
            printf '%d' "$d"
            set -e
            return 0
          fi
        fi
        ;;
      0)
        if (( item_count > 9 )); then
          IFS='|' read -r _ _ disabled <<< "${TUI_ITEMS[9]}"
          if [[ $disabled == "1" ]]; then
            TUI_STATUS="This option is not available yet. Please select another."
            TUI_STATUS_COLOR='\033[0;31m'
          else
            tui_show_cursor
            printf '9'
            set -e
            return 0
          fi
        fi
        ;;
      BACK|ESC|q|Q)
        tui_show_cursor
        printf 'BACK'
        set -e
        return 0
        ;;
    esac
  done

  set -e
}

# =====================================================================
# Installation logic (unchanged, only UI replaced)
# =====================================================================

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
    xtrans xorgproto libepoxy \
    libglvnd-dev mesa mesa-dev mesa-vulkan-icd-freedreno \
    littlecms vulkan-loader pcre2 pango cjson libandroid-wordexp \
    dpkg curl glib xdg-user-dirs gsettings-desktop-schemas termux-tools

  # Optional native Noctalia dependencies. Keep them best-effort: MangoWM
  # itself still builds and runs without a glibc rootfs.
  apt_install_checked glibc-repo proot-distro foot
  apt update || warn "apt update failed after adding glibc-repo"
  apt_install_checked glibc-runner

  if ! command -v meson >/dev/null 2>&1; then
    info "    installing Meson with pip"
    if command -v python >/dev/null 2>&1; then
      python -m pip install --user meson || warn "could not install Meson with pip"
      hash -r 2>/dev/null || true
    else
      warn "python not found; cannot install Meson with pip"
    fi
  fi
  if ! command -v meson >/dev/null 2>&1; then
    warn "Meson is not on PATH; add $HOME/.local/bin and $PREFIX/bin to PATH"
  fi
  info "    package step complete"
}

# --- Stage 1: X11 Server ----------------------------------------------

tui_stage_x11() {
  if ((from_profile)); then
    info "Step 1/5: X11 server — using saved: ${x11_cmd:-termux-x11}"
    return 0
  fi
  if ((assume_yes)) || [[ ! -t 0 ]]; then
    x11_cmd=termux-x11
    info "Step 1/5: X11 server — default: termux-x11"
    return 0
  fi

  if command -v termux-x11-extra >/dev/null 2>&1 || pkg_installed termux-x11-extra; then
    TUI_TITLE="MANGO-TERMUX SETUP"
    TUI_STEP="Step 1/5: Select X11 Server"
    TUI_HINT="↑/↓ - move, Enter - select"
    TUI_INFO=()
    TUI_ITEMS=(
      "termux-x11 (Default)|The standard Termux:X11 server|0"
      "termux-x11-extra|Extended Termux:X11 server (extra features)|0"
    )
    local choice
    choice="$(tui_input_loop)"
    if [[ $choice == "BACK" ]]; then
      die "Installation cancelled."
    fi
    case "$choice" in
      0) x11_cmd=termux-x11 ;;
      1) x11_cmd=termux-x11-extra ;;
    esac
  else
    x11_cmd=termux-x11
    info "Step 1/5: X11 server — termux-x11-extra is not installed; using termux-x11"
  fi
}

# --- Stage 2: Noctalia Shell ------------------------------------------

tui_stage_noctalia() {
  if ((from_profile)); then
    info "Step 2/5: Noctalia shell — using saved: $([[ $install_noctalia == 1 ]] && echo Yes || echo No)"
    return 0
  fi
  if ((assume_yes)) || [[ ! -t 0 ]]; then
    install_noctalia=1
    info "Step 2/5: Noctalia shell — Yes (default)"
    return 0
  fi

  TUI_TITLE="MANGO-TERMUX SETUP"
  TUI_STEP="Step 2/5: Noctalia Desktop Shell"
  TUI_HINT="↑/↓ - move, Enter - select"
  TUI_INFO=()
  TUI_ITEMS=(
    "Yes — Install Noctalia Shell|Install the native Noctalia desktop shell|0"
    "No — Skip Noctalia|Install MangoWM only|0"
  )
  local choice
  choice="$(tui_input_loop)"
  if [[ $choice == "BACK" ]]; then
    die "Installation cancelled."
  fi
  case "$choice" in
    0) install_noctalia=1 ;;
    1) install_noctalia=0 ;;
  esac
}

# --- Stage 3: Additional Patches & Integrations -----------------------

tui_stage_integrations() {
  if ((from_profile)); then
    info "Step 3/5: Integrations — using saved: $([[ $install_integrations == 1 ]] && echo Yes || echo No)"
    return 0
  fi
  if ((assume_yes)) || [[ ! -t 0 ]]; then
    install_integrations=1
    info "Step 3/5: Integrations — Yes (default)"
    return 0
  fi

  TUI_TITLE="MANGO-TERMUX SETUP"
  TUI_STEP="Step 3/5: Additional Patches & Integrations"
  TUI_HINT="↑/↓ - move, Enter - select"
  TUI_INFO=(
    "Firefox GPU launcher, terminal desktop entries, TERMINAL env, Noctalia autostart."
  )
  TUI_ITEMS=(
    "Yes — Install Patches & Integrations|Apply desktop integrations and Firefox wrapper|0"
    "No — Minimal Installation|Skip integrations, MangoWM only|0"
  )
  local choice
  choice="$(tui_input_loop)"
  if [[ $choice == "BACK" ]]; then
    die "Installation cancelled."
  fi
  case "$choice" in
    0) install_integrations=1 ;;
    1) install_integrations=0 ;;
  esac
}

# --- Stage 4: Graphics Driver -----------------------------------------

tui_stage_driver() {
  if ((from_profile)); then
    case "$driver" in
      freedreno|"") driver=freedreno ;;
      *) die "unsupported driver in the saved profile: $driver" ;;
    esac
    info "Step 4/5: Graphics driver — using saved: $driver"
    return 0
  fi
  if ((assume_yes)) || [[ ! -t 0 ]]; then
    driver=freedreno
    info "Step 4/5: Graphics driver — freedreno (default)"
    return 0
  fi

  local panfrost_disabled=0
  TUI_TITLE="MANGO-TERMUX SETUP"
  TUI_STEP="Step 4/5: Graphics Driver"
  TUI_HINT="↑/↓ - move, Enter - select"
  TUI_INFO=()
  TUI_ITEMS=(
    "Freedreno (Adreno / Turnip + Zink + KGSL)|Hardware acceleration for Adreno GPUs|0"
    "Panfrost (Mali — Soon)|Coming soon — not yet available|1"
  )
  local choice
  choice="$(tui_input_loop)"
  if [[ $choice == "BACK" ]]; then
    die "Installation cancelled."
  fi
  case "$choice" in
    0)
      driver=freedreno
      ;;
    1)
      # Panfrost selected: show "soon" warning and stay on this screen
      TUI_STATUS="Panfrost support is coming soon! Please select Freedreno."
      TUI_STATUS_COLOR='\033[0;33m'
      # Re-run the same screen (loop back)
      tui_stage_driver
      return
      ;;
  esac
}

# --- Stage 5: Summary & Confirmation ----------------------------------

tui_stage_summary() {
  local x11_label noctalia_label integrations_label
  case "$x11_cmd" in
    termux-x11-extra) x11_label="termux-x11-extra" ;;
    *) x11_label="termux-x11" ;;
  esac
  [[ "$install_noctalia" == 1 ]] && noctalia_label="Yes" || noctalia_label="No"
  [[ "$install_integrations" == 1 ]] && integrations_label="Yes" || integrations_label="No"

  if ((from_profile)) || ((assume_yes)) || [[ ! -t 0 ]]; then
    info "Step 5/5: Summary & Confirmation"
    info "  X11 Server:      $x11_label"
    info "  Noctalia Shell:  $noctalia_label"
    info "  Integrations:    $integrations_label"
    info "  Graphics Driver: $driver (Turnip + Zink / KGSL)"
    return 0
  fi

  TUI_TITLE="MANGO-TERMUX SETUP"
  TUI_STEP="Step 5/5: Summary & Confirmation"
  TUI_HINT="↑/↓ - move, Enter - select"
  TUI_INFO=(
    "X11 Server     : $x11_label"
    "Noctalia Shell : $noctalia_label"
    "Integrations   : $integrations_label"
    "Graphics Driver: $driver (Turnip + Zink / KGSL)"
  )
  TUI_ITEMS=(
    "Start Installation|Begin installing with the selected options|0"
    "Restart Setup|Go back and change options|0"
    "Exit|Cancel installation|0"
  )

  while true; do
    local choice
    choice="$(tui_input_loop)"
    if [[ $choice == "BACK" ]]; then
      die "Installation cancelled."
    fi
    case "$choice" in
      0)
        return 0  # proceed
        ;;
      1)
        return 1  # restart setup
        ;;
      2)
        die "Installation cancelled."
        ;;
    esac
  done
}

# =====================================================================
# Remaining installation helpers (unchanged from previous version)
# =====================================================================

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
        grep -q 'mango-host-run' "$file" && restore_terminal_desktop "$file" || true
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
  if [[ -x "$PREFIX/bin/noctalia-terminal" ]]; then
    printf '%s\n' "$PREFIX/bin/noctalia-terminal"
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
  grep -qE '^[[:space:]]*source(_optional)?[[:space:]]*=[[:space:]]*.*mics\.conf' "$conf" && return 0 || true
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

install_session_audio_helper() {
  local src="$self_dir/termux-compat/session-audio.sh"
  [[ -f "$src" ]] || return 0
  mkdir -p "$private_dir" || return 0
  install -m 0644 "$src" "$private_dir/session-audio.sh" 2>/dev/null || {
    warn "could not install session-audio.sh; audio may be unmanaged"
    return 0
  }
}

install_hwa_helpers() {
  local client_env="$self_dir/termux-compat/client-env.sh"
  local setup_wrappers="$self_dir/termux-compat/setup-hwa-wrappers.sh"
  mkdir -p "$private_dir" || return 0
  if [[ -f "$client_env" ]]; then
    install -m 0644 "$client_env" "$private_dir/client-env.sh" 2>/dev/null || \
      warn "could not install client-env.sh; client HWA env may be unmanaged"
  fi
  [[ -f "$setup_wrappers" ]] || return 0
  install -m 0755 "$setup_wrappers" "$private_dir/setup-hwa-wrappers.sh" 2>/dev/null || {
    warn "could not install setup-hwa-wrappers.sh; client wrappers may be unmanaged"
    return 0
  }
  bash "$private_dir/setup-hwa-wrappers.sh" --quiet || \
    warn "client HWA wrapper setup had issues; continuing"
  return 0
}

install_noctalia_wrappers() {
  local name src
  mkdir -p "$PREFIX/bin" 2>/dev/null || true
  for name in noctalia-exec noctalia-terminal; do
    src="$self_dir/termux-compat/$name"
    [[ -f "$src" ]] || continue
    install -m 0755 "$src" "$PREFIX/bin/$name" 2>/dev/null || \
      warn "could not install $name; Noctalia wrapper may be stale"
  done
  return 0
}

install_xwayland_kgsl() {
  local script="$self_dir/termux-compat/build-xwayland-kgsl.sh"
  local patch="$self_dir/termux-compat/patches/xwayland-kgsl.patch"

  # Patch/build/install is only meaningful on Adreno (KGSL) devices.
  [[ -e /dev/kgsl-3d0 ]] || return 0
  [[ -f "$script" ]] || return 0

  mkdir -p "$private_dir/patches" 2>/dev/null || true
  install -m 0755 "$script" "$private_dir/build-xwayland-kgsl.sh" 2>/dev/null || \
    warn "could not install build-xwayland-kgsl.sh; patched Xwayland helper unavailable"
  if [[ -f "$patch" ]]; then
    install -m 0644 "$patch" "$private_dir/patches/xwayland-kgsl.patch" 2>/dev/null || \
      warn "could not install xwayland-kgsl.patch"
  fi

  bash "$script" --quiet || \
    warn "patched KGSL Xwayland build failed; stock Xwayland fallback remains available"
  return 0
}

install_steam_termux_fixups() {
  local helper="$self_dir/termux-compat/steam-termux-fixups.sh"
  local src="$self_dir/termux-compat/steam-openat2-shim.c"
  local prebuilt="$self_dir/termux-compat/prebuilt/steam-openat2-shim.prebuilt"
  local pv_src="$self_dir/termux-compat/steam-pv-root-shim.c"
  local pv_prebuilt="$self_dir/termux-compat/prebuilt/steam-pv-root-shim.prebuilt"

  [[ -f "$helper" ]] || return 0

  mkdir -p "$private_dir/prebuilt" 2>/dev/null || true
  install -m 0755 "$helper" "$private_dir/steam-termux-fixups.sh" 2>/dev/null || \
    warn "could not install steam-termux-fixups.sh; Steam fixups unavailable"
  if [[ -f "$src" ]]; then
    install -m 0644 "$src" "$private_dir/steam-openat2-shim.c" 2>/dev/null || \
      warn "could not install steam-openat2-shim.c"
  fi
  if [[ -f "$prebuilt" ]]; then
    install -m 0755 "$prebuilt" "$private_dir/prebuilt/steam-openat2-shim.so" 2>/dev/null || \
      warn "could not install prebuilt steam-openat2-shim.so"
  fi
  if [[ -f "$pv_src" ]]; then
    install -m 0644 "$pv_src" "$private_dir/steam-pv-root-shim.c" 2>/dev/null || \
      warn "could not install steam-pv-root-shim.c"
  fi
  if [[ -f "$pv_prebuilt" ]]; then
    install -m 0755 "$pv_prebuilt" "$private_dir/prebuilt/steam-pv-root-shim.so" 2>/dev/null || \
      warn "could not install prebuilt steam-pv-root-shim.so"
  fi

  bash "$helper" --quiet || \
    warn "Steam Termux fixups had issues; continuing"
  return 0
}

setup_cava_mpd() {
  local script="$self_dir/termux-compat/setup-cava-mpd.sh"
  [[ -x "$script" ]] || return 0
  bash "$script" --quiet || warn "cava/mpd integration had issues; continuing"
  return 0
}

apply_integrations() {
  info ""
  info "==> Applying desktop integrations"
  cleanup_legacy_commands || true
  restore_terminal_desktops || true
  install_session_audio_helper || true
  install_hwa_helpers || true
  install_noctalia_wrappers || true
  install_xwayland_kgsl || true
  install_steam_termux_fixups || true
  if [[ "$install_integrations" == 1 ]]; then
    install_firefox_wrapper || true
    patch_firefox_desktops || true
    create_terminal_configs || true
    ensure_terminal_env || true
    setup_cava_mpd || true
  fi
  if [[ "$install_noctalia" == 1 && -x "$PREFIX/bin/noctalia" ]]; then
    ensure_noctalia_autostart || true
  fi
  return 0
}

install_wlroots_termux() {
  [[ "$install_noctalia" == 1 ]] || return 0
  [[ "${MANGO_SKIP_WLROOTS_TERMUX:-0}" == "1" ]] && return 0

  local dir="${MANGO_WLROOTS_DIR:-$HOME/wlroots-termux}"
  info ""
  info "==> Building and installing custom wlroots-termux"
  if [[ ! -x "$dir/build-termux.sh" ]]; then
    rm -rf "$dir"
    if ! git clone https://github.com/OceanSt0ne/wlroots-termux.git "$dir"; then
      warn "could not clone wlroots-termux; Noctalia may spam 'No free output buffer slot'"
      return 0
    fi
  fi
  if ! (cd "$dir" && ./build-termux.sh); then
    warn "wlroots-termux build failed; Noctalia may spam 'No free output buffer slot'"
  fi
  return 0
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

# =====================================================================
# Main flow
# =====================================================================

stage_dependencies

if ((from_profile)); then
  # Profile already loaded; skip all TUI stages.
  :
elif ((assume_yes)); then
  # Non-interactive: use defaults for all stages.
  x11_cmd="${x11_cmd:-termux-x11}"
  install_noctalia="${install_noctalia:-1}"
  install_integrations="${install_integrations:-1}"
  driver="${driver:-freedreno}"
else
  # Interactive TUI flow.
  while true; do
    tui_stage_x11
    tui_stage_noctalia
    tui_stage_integrations
    tui_stage_driver
    if tui_stage_summary; then
      break  # proceed with installation
    fi
    # tui_stage_summary returned non-zero: user chose "Restart Setup",
    # so the while loop repeats all TUI stages.
  done
fi

write_profile
install_wlroots_termux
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

exit 0
