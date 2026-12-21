#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

# Idempotent Steam ARM64-on-Termux fixups.
#
# Companion to setup.sh/update.sh. Safe to run repeatedly and from Steam
# launch wrappers: every write goes through a temporary file, is compared
# first, and is validated before replacing the destination. Optional
# failures only emit warnings and never fail a Steam launch.

PREFIX=${PREFIX:-/data/data/com.termux/files/usr}
HOME=${HOME:-/data/data/com.termux/files/home}
STEAM_ROOT=${STEAM_ARM64_INSTALL_DIR:-$HOME/.local/share/steam-arm64-termux}
COMMON=$STEAM_ROOT/steam-home/Steam/steamapps/common
PRIVATE_DIR=$PREFIX/libexec/mango-termux
script_dir=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)

QUIET=0
LAUNCH=0
FORCE=0
CHANGES=0

log() { if (( QUIET == 0 )); then printf '%s\n' "$*"; fi; }
warn() { printf 'steam-termux-fixups: warning: %s\n' "$*" >&2; }
changed() { CHANGES=$((CHANGES + 1)); log "updated: $*"; }
have() { command -v "$1" >/dev/null 2>&1; }

usage() {
  cat <<'EOF'
Usage: steam-termux-fixups.sh [--quiet] [--launch] [--force] [-h|--help]

Idempotently apply Termux compatibility fixups for Steam ARM64.

Options:
  --quiet       Suppress normal progress output (warnings still go to stderr).
  --launch      Launch mode (used by the Steam wrapper; same idempotent checks).
  --force       Recompile/refresh generated helpers even when thought current.
  -h, --help    Show this help and exit.

Every optional step warns and continues so a Steam launch is never blocked.
EOF
}

while [[ $# -gt 0 ]]; do
  case $1 in
    --quiet) QUIET=1 ;;
    --launch) LAUNCH=1 ;;
    --force) FORCE=1 ;;
    -h|--help) usage; exit 0 ;;
    *)
      warn "unknown option: $1"
      usage >&2
      exit 2
      ;;
  esac
  shift
done

# Write a content string to a target if it differs. $3 is an octal mode or
# "preserve". Writes temp+mv and never fails the helper.
write_content() {
  local target=$1 content=$2 mode=$3
  local dir tmp final_mode cur
  dir=$(dirname -- "$target")
  mkdir -p -- "$dir" 2>/dev/null || { warn "cannot create directory $dir"; return 0; }
  tmp=$(mktemp "$dir/.$(basename -- "$target").XXXXXX" 2>/dev/null) || {
    warn "mktemp failed for $target"
    return 0
  }
  if ! printf '%s\n' "$content" > "$tmp" 2>/dev/null; then
    rm -f -- "$tmp"
    warn "cannot write temporary file for $target"
    return 0
  fi
  if [[ $mode == preserve ]]; then
    if [[ -e $target ]]; then
      final_mode=$(stat -c %a -- "$target" 2>/dev/null || printf '644')
    else
      final_mode=644
    fi
  else
    final_mode=$mode
  fi
  if ! chmod "$final_mode" "$tmp" 2>/dev/null; then
    rm -f -- "$tmp"
    warn "cannot chmod temporary file for $target"
    return 0
  fi
  if [[ -f $target ]] && cmp -s -- "$tmp" "$target"; then
    rm -f -- "$tmp"
    if [[ $mode != preserve ]]; then
      cur=$(stat -c %a -- "$target" 2>/dev/null || true)
      if [[ $cur != "$final_mode" ]]; then
        if chmod "$final_mode" "$target" 2>/dev/null; then
          changed "chmod $final_mode $target"
        else
          warn "cannot chmod $target"
        fi
      fi
    fi
    return 0
  fi
  if mv -f -- "$tmp" "$target" 2>/dev/null; then
    changed "$target"
  else
    rm -f -- "$tmp"
    warn "cannot replace $target"
  fi
}

# Copy a file to target if content differs, forcing mode.
copy_if_changed() {
  local src=$1 target=$2 mode=$3
  [[ -f $src ]] || { warn "missing source $src"; return 0; }
  local dir tmp cur
  dir=$(dirname -- "$target")
  mkdir -p -- "$dir" 2>/dev/null || { warn "cannot create directory $dir"; return 0; }
  tmp=$(mktemp "$dir/.$(basename -- "$target").XXXXXX" 2>/dev/null) || {
    warn "mktemp failed for $target"
    return 0
  }
  if ! cp -- "$src" "$tmp" 2>/dev/null; then
    rm -f -- "$tmp"
    warn "cannot copy $src"
    return 0
  fi
  if ! chmod "$mode" "$tmp" 2>/dev/null; then
    rm -f -- "$tmp"
    warn "cannot chmod temporary file for $target"
    return 0
  fi
  if [[ -f $target ]] && cmp -s -- "$tmp" "$target"; then
    rm -f -- "$tmp"
    cur=$(stat -c %a -- "$target" 2>/dev/null || true)
    if [[ $cur != "$mode" ]]; then
      if chmod "$mode" "$target" 2>/dev/null; then
        changed "chmod $mode $target"
      else
        warn "cannot chmod $target"
      fi
    fi
    return 0
  fi
  if mv -f -- "$tmp" "$target" 2>/dev/null; then
    changed "$target"
  else
    rm -f -- "$tmp"
    warn "cannot replace $target"
  fi
}

fixup_schemas() {
  have glib-compile-schemas || return 0
  local dir=$PREFIX/share/glib-2.0/schemas
  [[ -d $dir ]] || return 0
  local compiled=$dir/gschemas.compiled
  local need=0 newer=""
  if (( FORCE == 1 )) || [[ ! -f $compiled ]]; then
    need=1
  else
    newer=$(find "$dir" -maxdepth 1 -type f \
      \( -name '*.gschema.xml' -o -name '*.override' \) \
      -newer "$compiled" -print -quit 2>/dev/null || true)
    if [[ -n $newer ]]; then
      need=1
    fi
  fi
  if (( need == 1 )); then
    if glib-compile-schemas "$dir" >/dev/null 2>&1; then
      changed "compiled glib schemas in $dir"
    else
      warn "glib-compile-schemas failed for $dir"
    fi
  fi
}

fixup_user_dirs() {
  local content=$'# Base XDG user directories for Termux and Steam/GTK file dialogs.\nXDG_DOWNLOAD_DIR="$HOME/Downloads"'
  local f cur d
  for f in "$HOME/.config/user-dirs.dirs" "$STEAM_ROOT/steam-home/.config/user-dirs.dirs"; do
    if [[ ! -f $f ]] || ! grep -q '^XDG_DOWNLOAD_DIR=' "$f" 2>/dev/null; then
      write_content "$f" "$content" 0644
    else
      cur=$(stat -c %a -- "$f" 2>/dev/null || true)
      if [[ $cur != 644 ]]; then
        if chmod 0644 "$f" 2>/dev/null; then
          changed "chmod 0644 $f"
        else
          warn "cannot chmod $f"
        fi
      fi
    fi
  done
  for d in "$HOME/Downloads" "$STEAM_ROOT/steam-home/Downloads"; do
    if [[ ! -d $d ]]; then
      if mkdir -p -- "$d" 2>/dev/null; then
        changed "created $d"
      else
        warn "cannot create $d"
      fi
    fi
  done
}

fixup_libgallium() {
  local src=$PREFIX/opt/mesa-kgsl/lib/libgallium-27.0.0-devel.so
  local dir=$PREFIX/opt/mesa-kgsl/lib/gbm
  local link=$dir/libgallium-27.0.0-devel.so
  [[ -e $src ]] || return 0
  if [[ -L $link && $(readlink -- "$link" 2>/dev/null || true) == ../libgallium-27.0.0-devel.so ]]; then
    return 0
  fi
  if mkdir -p -- "$dir" 2>/dev/null && ln -sfn -- ../libgallium-27.0.0-devel.so "$link" 2>/dev/null; then
    changed "$link"
  else
    warn "cannot create libgallium symlink $link"
  fi
}

fixup_dri_gbm() {
  local libs=$STEAM_ROOT/steam-linux-libs
  [[ -d $libs ]] || return 0
  local target=$libs/gbm/dri_gbm.so
  [[ -s $target ]] && return 0

  local deb=$PREFIX/tmp/steam-termux-libgbm1.deb
  local url='https://snapshot.ubuntu.com/ubuntu/20250831T000000Z/pool/main/m/mesa/libgbm1_25.0.7-0ubuntu0.24.04.1_arm64.deb'
  local sha='11c129ac99e83fcb1a7654a0a2ab7f2af25c4296701d0909f01cce1bbb3840c5'
  local ok=0

  have sha256sum || { warn "sha256sum unavailable; cannot verify dri_gbm.so package"; return 0; }
  if [[ -f $deb ]] && printf '%s  %s\n' "$sha" "$deb" | sha256sum -c - >/dev/null 2>&1; then
    ok=1
  else
    have curl || { warn "curl unavailable; cannot fetch dri_gbm.so"; return 0; }
    mkdir -p -- "$PREFIX/tmp" 2>/dev/null || { warn "cannot create $PREFIX/tmp"; return 0; }
    local tmpdeb
    tmpdeb=$(mktemp "$PREFIX/tmp/.steam-termux-libgbm1.XXXXXX" 2>/dev/null) || {
      warn "mktemp failed for libgbm1 download"
      return 0
    }
    if curl -fsSL --retry 2 --connect-timeout 20 -o "$tmpdeb" "$url" 2>/dev/null \
      && printf '%s  %s\n' "$sha" "$tmpdeb" | sha256sum -c - >/dev/null 2>&1; then
      if mv -f -- "$tmpdeb" "$deb" 2>/dev/null; then
        ok=1
      else
        rm -f -- "$tmpdeb"
        warn "cannot cache $deb"
        return 0
      fi
    else
      rm -f -- "$tmpdeb"
      warn "failed to download or verify libgbm1 package"
      return 0
    fi
  fi
  (( ok == 1 )) || return 0

  have dpkg-deb || { warn "dpkg-deb unavailable; cannot extract dri_gbm.so"; return 0; }
  local xdir
  xdir=$(mktemp -d "$PREFIX/tmp/steam-libgbm1.XXXXXX" 2>/dev/null) || {
    warn "mktemp failed for libgbm1 extraction"
    return 0
  }
  local extracted=$xdir/usr/lib/aarch64-linux-gnu/gbm/dri_gbm.so
  if dpkg-deb -x "$deb" "$xdir" >/dev/null 2>&1 && [[ -s $extracted ]]; then
    copy_if_changed "$extracted" "$target" 0644
  else
    warn "failed to extract dri_gbm.so from $deb"
  fi
  rm -r -- "$xdir" 2>/dev/null || true
}

fixup_openat2_shim() {
  local target_c=$STEAM_ROOT/steam-openat2-shim.c
  local target_so=$STEAM_ROOT/steam-openat2-shim.so
  local src_c="" cand

  for cand in "$script_dir/steam-openat2-shim.c" "$PRIVATE_DIR/steam-openat2-shim.c"; do
    if [[ -f $cand ]]; then
      src_c=$cand
      break
    fi
  done
  if [[ -z $src_c && -f $target_c ]]; then
    src_c=$target_c
  fi
  if [[ -n $src_c ]]; then
    copy_if_changed "$src_c" "$target_c" 0644
  elif [[ ! -f $target_c ]]; then
    warn "steam-openat2-shim.c not found; shim source unavailable"
  fi

  # Preserve a working shim. Only install or compile when it is absent/empty.
  if [[ ! -s $target_so ]]; then
    local installed=0
    for cand in \
      "$script_dir/prebuilt/steam-openat2-shim.prebuilt" \
      "$script_dir/prebuilt/steam-openat2-shim.so" \
      "$script_dir/steam-openat2-shim.so" \
      "$PRIVATE_DIR/prebuilt/steam-openat2-shim.prebuilt" \
      "$PRIVATE_DIR/prebuilt/steam-openat2-shim.so" \
      "$PRIVATE_DIR/steam-openat2-shim.so"
    do
      if [[ -s $cand ]]; then
        copy_if_changed "$cand" "$target_so" 0755
        installed=1
        break
      fi
    done
    if (( installed == 0 )); then
      local cc_bin=""
      for cand in clang gcc cc; do
        if have "$cand"; then
          cc_bin=$(command -v "$cand")
          break
        fi
      done
      if [[ -n $cc_bin && -s $target_c ]]; then
        mkdir -p -- "$STEAM_ROOT" 2>/dev/null || { warn "cannot create $STEAM_ROOT"; return 0; }
        local tmp
        tmp=$(mktemp "$STEAM_ROOT/.steam-openat2-shim.XXXXXX" 2>/dev/null) || tmp=""
        if [[ -n $tmp ]] && "$cc_bin" -shared -fPIC -O2 -o "$tmp" "$target_c" -ldl >/dev/null 2>&1; then
          chmod 0755 "$tmp" 2>/dev/null || true
          if mv -f -- "$tmp" "$target_so" 2>/dev/null; then
            changed "$target_so (compiled)"
          else
            rm -f -- "$tmp"
            warn "cannot install compiled steam-openat2-shim.so"
          fi
        else
          [[ -n $tmp ]] && rm -f -- "$tmp"
          warn "failed to compile steam-openat2-shim.so"
        fi
      else
        warn "steam-openat2-shim.so missing and no compiler available"
      fi
    fi
  else
    local cur
    cur=$(stat -c %a -- "$target_so" 2>/dev/null || true)
    if [[ $cur != 755 ]]; then
      if chmod 0755 "$target_so" 2>/dev/null; then
        changed "chmod 0755 $target_so"
      else
        warn "cannot chmod $target_so"
      fi
    fi
  fi
}

fixup_steam_wrapper() {
  local content
  content=$(cat <<'EOF'
#!/data/data/com.termux/files/usr/bin/bash
set -euo pipefail

PREFIX=${PREFIX:-/data/data/com.termux/files/usr}
steam_root=${STEAM_ARM64_INSTALL_DIR:-${HOME:-/data/data/com.termux/files/home}/.local/share/steam-arm64-termux}
export STEAM_OPENAT2_SHIM="${STEAM_OPENAT2_SHIM:-$steam_root/steam-openat2-shim.so}"
if [ -d "$steam_root/steam-linux-libs/gbm" ]; then
  export GBM_BACKENDS_PATH="$steam_root/steam-linux-libs/gbm"
fi
export GSETTINGS_SCHEMA_DIR="$PREFIX/share/glib-2.0/schemas"
export GTK_USE_PORTAL=0
export XDG_DATA_DIRS="$PREFIX/share"
unset MESA_LOADER_DRIVER_OVERRIDE

steam_fixups="$PREFIX/libexec/mango-termux/steam-termux-fixups.sh"
if [ -z "${MANGO_STEAM_FIXUPS_DONE:-}" ] && [ -x "$steam_fixups" ]; then
  export MANGO_STEAM_FIXUPS_DONE=1
  "$steam_fixups" --quiet --launch || true
fi

exec "$PREFIX/bin/steam-arm64" "$@"
EOF
)
  write_content "$PREFIX/bin/steam" "$content" 0755
}

fixup_fish_function() {
  local content
  content=$(cat <<'EOF'
function steam --wraps='env -u WAYLAND_DISPLAY SDL_VIDEODRIVER=x11 /data/data/com.termux/files/usr/bin/steam' --description 'alias steam env -u WAYLAND_DISPLAY SDL_VIDEODRIVER=x11 /data/data/com.termux/files/usr/bin/steam'
    env -u WAYLAND_DISPLAY SDL_VIDEODRIVER=x11 /data/data/com.termux/files/usr/bin/steam $argv
end
EOF
)
  write_content "$HOME/.config/fish/functions/steam.fish" "$content" preserve
}

patch_run_steam_tgcompat() {
  local target=$STEAM_ROOT/run-steam-tgcompat.sh
  [[ -f $target ]] || return 0
  have python3 || { warn "python3 unavailable; skipping run-steam-tgcompat.sh patch"; return 0; }

  local tmp
  tmp=$(mktemp "$STEAM_ROOT/.run-steam-tgcompat.XXXXXX" 2>/dev/null) || {
    warn "mktemp failed for $target"
    return 0
  }
  if ! python3 - "$target" "$tmp" <<'PY'
import re
import sys

src, dst = sys.argv[1], sys.argv[2]
with open(src, 'r', encoding='utf-8', errors='surrogateescape', newline='') as f:
    s = f.read()

# 1. OPENAT2_SHIM default right after HERE.
if 'OPENAT2_SHIM=' not in s:
    m = re.search(r'(?m)^(HERE=.*)$', s)
    if m:
        s = s[:m.end()] + '\nOPENAT2_SHIM=${STEAM_OPENAT2_SHIM:-$HERE/steam-openat2-shim.so}' + s[m.end():]

# 2. Marked environment block after FONTCONFIG_PATH.
if '# mango-termux steam env' not in s:
    block = (
        '# mango-termux steam env\n'
        'if [[ -d $STEAM_LINUX_LIBS/gbm ]]; then\n'
        '  export GBM_BACKENDS_PATH="$STEAM_LINUX_LIBS/gbm"\n'
        'fi\n'
        'export GSETTINGS_SCHEMA_DIR="$PREFIX/share/glib-2.0/schemas"\n'
        'export GTK_USE_PORTAL=0\n'
        'export XDG_DATA_DIRS="$PREFIX/share"\n'
        'unset MESA_LOADER_DRIVER_OVERRIDE\n'
        '# mango-termux steam env end\n'
    )
    old_block = (
        'if [[ -d $STEAM_LINUX_LIBS/gbm ]]; then\n'
        '  export GBM_BACKENDS_PATH="$STEAM_LINUX_LIBS/gbm"\n'
        'fi\n'
        'export GSETTINGS_SCHEMA_DIR="$PREFIX/share/glib-2.0/schemas"\n'
        'export GTK_USE_PORTAL=0\n'
        'export XDG_DATA_DIRS="$PREFIX/share"\n'
        'unset MESA_LOADER_DRIVER_OVERRIDE\n'
    )
    m = re.search(r'(?m)^(export FONTCONFIG_PATH=\$HERE\n)', s)
    if m:
        pos = m.end()
        if s.startswith(old_block, pos):
            s = s[:pos] + block + s[pos + len(old_block):]
        else:
            s = s[:pos] + block + s[pos:]
    else:
        m2 = re.search(r'(?m)^(set -[^\n]*\n)', s)
        if m2:
            s = s[:m2.end()] + block + s[m2.end():]

# 3. Copy the openat2 shim beside the patched path shim.
shim_cp = 'cp -p "$OPENAT2_SHIM" "$STEAM_DIR/steam-openat2-shim.so"'
if shim_cp not in s:
    anchor = 'cp -p "$STEAM_DIR/steam-tmp-shim.so" "$STEAM_DIR/steam-path-shim.so"'
    if anchor in s:
        line = 'if [[ -f $OPENAT2_SHIM ]]; then cp -p "$OPENAT2_SHIM" "$STEAM_DIR/steam-openat2-shim.so"; fi'
        s = s.replace(anchor, anchor + '\n' + line, 1)

# 4. Add-needed hooks, leaving STEAM_SIGSYS_CATCH handling untouched.
add_sysinfo = 'patchelf --add-needed steam-openat2-shim.so "$STEAM_DIR/steamsysinfP"'
if add_sysinfo not in s:
    anchor = 'patchelf --add-needed steam-tmp-shim.so "$STEAM_DIR/steamsysinfP"'
    if anchor in s:
        s = s.replace(anchor, anchor + '\n' + add_sysinfo, 1)

add_webhelper = 'patchelf --add-needed steam-openat2-shim.so "$STEAM_DIR/steamwebhelper-patched"'
if add_webhelper not in s:
    anchor = 'patchelf --add-needed libtgcompat-robust.so "$STEAM_DIR/steamwebhelper-patched"'
    if anchor in s:
        s = s.replace(anchor, anchor + '\n' + add_webhelper, 1)

if not re.search(r'(?m)^\s*--add-needed steam-openat2-shim\.so \\$', s):
    m = re.search(r'(?m)^([ \t]*)--add-needed libtgcompat-exec\.so \\$', s)
    if m:
        line_start = m.start()
        indent = m.group(1)
        s = s[:line_start] + indent + '--add-needed steam-openat2-shim.so \\\n' + s[line_start:]

# 5. Launch hook near the top, after OPENAT2_SHIM/STEAM_ROOT init.
if 'MANGO_STEAM_FIXUPS_DONE' not in s:
    prefix_expr = '${PREFIX:-/data/data/com.termux/files/usr}'
    fixups = prefix_expr + '/libexec/mango-termux/steam-termux-fixups.sh'
    hook = (
        'if [[ -z ${MANGO_STEAM_FIXUPS_DONE:-} && -x ' + fixups + ' ]]; then\n'
        '  MANGO_STEAM_FIXUPS_DONE=1 "' + fixups + '" --quiet --launch || true\n'
        'fi\n'
    )
    m = re.search(r'(?m)^((?:OPENAT2_SHIM|STEAM_ROOT)=.*\n)', s)
    if not m:
        m = re.search(r'(?m)^(HERE=.*\n)', s)
    if m:
        s = s[:m.end()] + hook + s[m.end():]
    else:
        m = re.search(r'(?m)^(#!.*\n)', s)
        if m:
            s = s[:m.end()] + hook + s[m.end():]
        else:
            s = hook + s

with open(dst, 'w', encoding='utf-8', errors='surrogateescape', newline='') as f:
    f.write(s)
PY
  then
    rm -f -- "$tmp"
    warn "python transform failed for $target"
    return 0
  fi

  if [[ ! -s $tmp ]]; then
    rm -f -- "$tmp"
    warn "empty transform result for $target"
    return 0
  fi
  if cmp -s -- "$target" "$tmp"; then
    rm -f -- "$tmp"
    return 0
  fi
  if ! bash -n "$tmp" 2>/dev/null; then
    rm -f -- "$tmp"
    warn "patched $target failed bash -n; leaving original"
    return 0
  fi

  local backup_dir=$PREFIX/tmp/steam-termux-fixups-backup
  local backup=$backup_dir/run-steam-tgcompat.sh
  if [[ ! -e $backup ]]; then
    if mkdir -p -- "$backup_dir" 2>/dev/null && cp -p -- "$target" "$backup" 2>/dev/null; then
      log "saved backup: $backup"
    else
      warn "could not save backup $backup"
    fi
  fi

  local mode
  mode=$(stat -c %a -- "$target" 2>/dev/null || printf '700')
  if chmod "$mode" "$tmp" 2>/dev/null && mv -f -- "$tmp" "$target" 2>/dev/null; then
    changed "$target"
  else
    rm -f -- "$tmp"
    warn "cannot replace $target"
  fi
}

patch_webhelper_script() {
  local target=$1 variant=$2
  [[ -f $target ]] || return 0
  have python3 || { warn "python3 unavailable; skipping $target patch"; return 0; }
  local dir tmp
  dir=$(dirname -- "$target")
  tmp=$(mktemp "$dir/.$(basename -- "$target").XXXXXX" 2>/dev/null) || {
    warn "mktemp failed for $target"
    return 0
  }
  if ! python3 - "$target" "$tmp" "$variant" "$PREFIX" <<'PY'
import re
import sys

src, dst, variant, prefix = sys.argv[1:5]
with open(src, 'r', encoding='utf-8', errors='surrogateescape', newline='') as f:
    s = f.read()

lines = s.splitlines(keepends=True)

# Fix the classic /bin/bash shebang to Termux bash.
if lines and re.match(r'^#!\s*/bin/bash\b', lines[0]):
    if lines[0].endswith('\r\n'):
        eol = '\r\n'
    elif lines[0].endswith('\n'):
        eol = '\n'
    else:
        eol = ''
    lines[0] = '#!' + prefix + '/bin/bash' + eol

if '# mango-termux steam env' not in s:
    if variant == 'patched':
        block = [
            '# mango-termux steam env',
            'TERMUX_PREFIX=${PREFIX:-/data/data/com.termux/files/usr}',
            'export GSETTINGS_SCHEMA_DIR="$TERMUX_PREFIX/share/glib-2.0/schemas"',
            'export GTK_USE_PORTAL=0',
            'export XDG_DATA_DIRS="$TERMUX_PREFIX/share"',
            'if [ -d "$BASE/steam-linux-libs/gbm" ]; then export GBM_BACKENDS_PATH="$BASE/steam-linux-libs/gbm"; fi',
            'unset MESA_LOADER_DRIVER_OVERRIDE',
            '# mango-termux steam env end',
        ]
    else:
        block = [
            '# mango-termux steam env',
            'TERMUX_PREFIX=${PREFIX:-/data/data/com.termux/files/usr}',
            'export GSETTINGS_SCHEMA_DIR="$TERMUX_PREFIX/share/glib-2.0/schemas"',
            'export GTK_USE_PORTAL=0',
            'export XDG_DATA_DIRS="$TERMUX_PREFIX/share"',
            'MANGO_STEAM_LIBS="${HOME:-/data/data/com.termux/files/home}/.local/share/steam-arm64-termux/steam-linux-libs"',
            'if [ ! -d "$MANGO_STEAM_LIBS/gbm" ]; then',
            '    MANGO_SCRIPT_DIR=$(CDPATH= cd -P -- "$(dirname -- "$0")" && pwd -P)',
            '    for MANGO_CANDIDATE in "$MANGO_SCRIPT_DIR/../../steam-linux-libs" "$MANGO_SCRIPT_DIR/../steam-linux-libs" "$MANGO_SCRIPT_DIR/steam-linux-libs"; do',
            '        if [ -d "$MANGO_CANDIDATE/gbm" ]; then MANGO_STEAM_LIBS=$MANGO_CANDIDATE; break; fi',
            '    done',
            'fi',
            'if [ -d "$MANGO_STEAM_LIBS/gbm" ]; then export GBM_BACKENDS_PATH="$MANGO_STEAM_LIBS/gbm"; fi',
            'unset MESA_LOADER_DRIVER_OVERRIDE',
            '# mango-termux steam env end',
        ]

    insert_at = None
    if variant == 'patched':
        for i, line in enumerate(lines):
            if re.match(r'^\s*STEAM_LINUX_LIBS=', line):
                insert_at = i + 1
                break
        if insert_at is None:
            for i, line in enumerate(lines):
                if re.match(r'^\s*BASE=', line):
                    insert_at = i + 1
    else:
        insert_at = 1 if (lines and lines[0].startswith('#!')) else 0
    if insert_at is None:
        insert_at = 0
    lines[insert_at:insert_at] = [line + '\n' for line in block]

with open(dst, 'w', encoding='utf-8', errors='surrogateescape', newline='') as f:
    f.write(''.join(lines))
PY
  then
    rm -f -- "$tmp"
    warn "python transform failed for $target"
    return 0
  fi

  if [[ ! -s $tmp ]]; then
    rm -f -- "$tmp"
    warn "empty transform result for $target"
    return 0
  fi
  if cmp -s -- "$target" "$tmp"; then
    rm -f -- "$tmp"
    return 0
  fi
  if ! sh -n "$tmp" 2>/dev/null; then
    rm -f -- "$tmp"
    warn "patched $target failed sh -n; leaving original"
    return 0
  fi

  local mode
  mode=$(stat -c %a -- "$target" 2>/dev/null || printf '700')
  if chmod "$mode" "$tmp" 2>/dev/null && mv -f -- "$tmp" "$target" 2>/dev/null; then
    changed "$target"
  else
    rm -f -- "$tmp"
    warn "cannot replace $target"
  fi
}

refresh_webhelper_patched_copy() {
  local src=$STEAM_ROOT/steamwebhelper-patched.sh
  local dst=$STEAM_ROOT/valve-client/steamrtarm64/steamwebhelpeP.sh
  [[ -f $src && -f $dst ]] || return 0
  cmp -s -- "$src" "$dst" && return 0
  local dir tmp mode
  dir=$(dirname -- "$dst")
  tmp=$(mktemp "$dir/.steamwebhelpeP.XXXXXX" 2>/dev/null) || {
    warn "mktemp failed for $dst"
    return 0
  }
  cp -- "$src" "$tmp" 2>/dev/null || { rm -f -- "$tmp"; warn "cannot copy $src to $dst"; return 0; }
  if ! sh -n "$tmp" 2>/dev/null; then
    rm -f -- "$tmp"
    warn "refreshed $dst failed sh -n; leaving original"
    return 0
  fi
  mode=$(stat -c %a -- "$dst" 2>/dev/null || printf '700')
  if chmod "$mode" "$tmp" 2>/dev/null && mv -f -- "$tmp" "$dst" 2>/dev/null; then
    changed "$dst"
  else
    rm -f -- "$tmp"
    warn "cannot replace $dst"
  fi
}

fixup_webhelper_scripts() {
  local patched=$STEAM_ROOT/steamwebhelper-patched.sh
  local helper=$STEAM_ROOT/valve-client/steamrtarm64/steamwebhelper.sh
  local alt=$STEAM_ROOT/steam-home/.steam/root/steamrtarm64/steamwebhelper.sh

  patch_webhelper_script "$patched" patched
  patch_webhelper_script "$helper" helper
  if [[ -f $alt ]] && ! { [[ -f $helper ]] && [[ $alt -ef $helper ]]; }; then
    patch_webhelper_script "$alt" helper
  fi
  refresh_webhelper_patched_copy
}

fixup_shebangs() {
  [[ -d $COMMON ]] || return 0
  have python3 || { warn "python3 unavailable; skipping shebang fixups"; return 0; }
  local -a roots=()
  local dir
  shopt -s nullglob
  for dir in "$COMMON"/FEX-Emu* "$COMMON"/Proton* "$COMMON"/SteamLinuxRuntime*; do
    [[ -d $dir ]] && roots+=("$dir")
  done
  shopt -u nullglob
  (( ${#roots[@]} > 0 )) || return 0

  local fixer=0
  have termux-fix-shebang && fixer=1
  local fixed=0 path name rest
  while IFS= read -r -d '' path && IFS= read -r -d '' name && IFS= read -r -d '' rest; do
    [[ -f $path ]] || continue
    if (( fixer == 1 )); then
      if termux-fix-shebang "$path" >/dev/null 2>&1; then
        fixed=$((fixed + 1))
      else
        warn "termux-fix-shebang failed: $path"
      fi
    else
      local mode tmp
      mode=$(stat -c %a -- "$path" 2>/dev/null) || continue
      tmp=$(mktemp "$(dirname -- "$path")/.shebang.XXXXXX" 2>/dev/null) || {
        warn "mktemp failed for shebang fix: $path"
        continue
      }
      if { printf '%s\n' "#!$PREFIX/bin/$name$rest"; tail -n +2 -- "$path"; } > "$tmp" 2>/dev/null; then
        chmod "$mode" "$tmp" 2>/dev/null || true
        if mv -f -- "$tmp" "$path" 2>/dev/null; then
          fixed=$((fixed + 1))
        else
          rm -f -- "$tmp"
          warn "cannot replace shebang file $path"
        fi
      else
        rm -f -- "$tmp"
        warn "cannot rewrite shebang file $path"
      fi
    fi
  done < <(python3 - "$PREFIX" "${roots[@]}" <<'PY'
import os
import re
import stat
import sys

prefix = sys.argv[1]
roots = sys.argv[2:]
pat = re.compile(rb'^#!\s*(/usr/bin/env|/bin/sh|/bin/bash)(?=\s|$)')
termux_hashbang = b'#!' + prefix.encode()
out = sys.stdout.buffer

for root in roots:
    for dirpath, _dirnames, filenames in os.walk(root):
        for filename in filenames:
            path = os.path.join(dirpath, filename)
            try:
                st = os.lstat(path)
            except OSError:
                continue
            if not stat.S_ISREG(st.st_mode):
                continue
            if not (st.st_mode & 0o111):
                continue
            if st.st_size > 2 * 1024 * 1024:
                continue
            try:
                with open(path, 'rb') as f:
                    first = f.read(2)
                    if first != b'#!':
                        continue
                    line = b'#!' + f.readline(4096)
            except OSError:
                continue
            if line.endswith(b'\n'):
                line = line[:-1]
            if line.endswith(b'\r'):
                line = line[:-1]
            if line.startswith(termux_hashbang) or line.startswith(b'#! ' + prefix.encode()):
                continue
            m = pat.match(line)
            if not m:
                continue
            interp = m.group(1)
            name = interp.rsplit(b'/', 1)[1]
            rest = line[m.end():]
            out.write(os.fsencode(path) + b'\0' + name + b'\0' + rest + b'\0')
PY
)
  if (( fixed > 0 )); then
    CHANGES=$((CHANGES + 1))
    log "fixed $fixed shebang(s) under FEX-Emu/Proton/SteamLinuxRuntime"
  fi
}

patch_fex_compat_tool() {
  local tool=$COMMON/FEX-Emu/fex-compat-tool
  [[ -f $tool ]] || return 0
  have python3 || { warn "python3 unavailable; skipping fex-compat-tool patch"; return 0; }
  local dir tmp mode
  dir=$(dirname -- "$tool")
  tmp=$(mktemp "$dir/.fex-compat-tool.XXXXXX" 2>/dev/null) || {
    warn "mktemp failed for $tool"
    return 0
  }
  if ! python3 - "$tool" "$tmp" "$PREFIX" <<'PY'
import re
import sys

src, dst, prefix = sys.argv[1:4]
with open(src, 'r', encoding='utf-8', errors='surrogateescape', newline='') as f:
    s = f.read()

old_call = "subprocess.call(['/usr/bin/printenv'])"
new_call = "subprocess.call([shutil.which('printenv') or '" + prefix + "/bin/printenv'])"
if old_call in s:
    s = s.replace(old_call, new_call)

if not re.search(r'(?m)^\s*import\s+shutil\b', s):
    m = re.search(r'(?m)^(import\s+os\s*)$', s)
    if m:
        s = s[:m.end()] + '\nimport shutil' + s[m.end():]
    else:
        m = re.search(r'(?m)^(#!.*)$', s)
        if m:
            s = s[:m.end()] + '\nimport shutil' + s[m.end():]
        else:
            s = 'import shutil\n' + s

# Let `fex-compat-tool --help` print usage before requiring a compat data path.
if not re.search(r'''(?m)^[ \t]*if\s+any\(arg\s+in\s+\(['"]-h['"],\s*['"]--help['"]\)\s+for\s+arg\s+in\s+sys\.argv\[1:\]\)\s*:''', s):
    m = re.search(r'''(?m)^([ \t]*)(if\s+['"]STEAM_COMPAT_DATA_PATH['"]\s+not\s+in\s+os\.environ\s*:)''', s)
    if m:
        indent = m.group(1)
        guard = (
            f"{indent}if any(arg in ('-h', '--help') for arg in sys.argv[1:]):\n"
            f"{indent}    parser.parse_args()\n"
        )
        s = s[:m.start(1)] + guard + s[m.start(1):]

with open(dst, 'w', encoding='utf-8', errors='surrogateescape', newline='') as f:
    f.write(s)
PY
  then
    rm -f -- "$tmp"
    warn "python transform failed for $tool"
    return 0
  fi

  if cmp -s -- "$tool" "$tmp"; then
    rm -f -- "$tmp"
    return 0
  fi
  if ! python3 -c 'import sys; compile(open(sys.argv[1]).read(), sys.argv[1], "exec")' "$tmp" >/dev/null 2>&1; then
    rm -f -- "$tmp"
    warn "patched $tool failed compile validation; leaving original"
    return 0
  fi
  mode=$(stat -c %a -- "$tool" 2>/dev/null || printf '700')
  if chmod "$mode" "$tmp" 2>/dev/null && mv -f -- "$tmp" "$tool" 2>/dev/null; then
    changed "$tool"
  else
    rm -f -- "$tmp"
    warn "cannot replace $tool"
  fi
}

fixup_elf_interpreters() {
  [[ -d $COMMON ]] || return 0
  have python3 || { warn "python3 unavailable; skipping ELF interpreter fixups"; return 0; }
  have patchelf || { warn "patchelf unavailable; skipping ELF interpreter fixups"; return 0; }

  local loader=""
  if [[ -x $STEAM_ROOT/tgcompat-glibc/current/lib/ld-linux-aarch64.so.1 ]]; then
    loader=$STEAM_ROOT/tgcompat-glibc/current/lib/ld-linux-aarch64.so.1
  elif [[ -x $PREFIX/glibc/lib/ld-linux-aarch64.so.1 ]]; then
    loader=$PREFIX/glibc/lib/ld-linux-aarch64.so.1
  else
    warn "no aarch64 glibc loader found; skipping ELF interpreter fixups"
    return 0
  fi
  local rpath="$STEAM_ROOT/steam-linux-libs:$STEAM_ROOT/tgcompat-glibc/current/lib:$PREFIX/glibc/lib"

  local -a roots=()
  local dir
  shopt -s nullglob
  for dir in "$COMMON"/FEX-Emu* "$COMMON"/Proton*; do
    [[ -d $dir ]] && roots+=("$dir")
  done
  shopt -u nullglob
  (( ${#roots[@]} > 0 )) || return 0

  local -a matches=()
  local path
  while IFS= read -r -d '' path; do
    matches+=("$path")
  done < <(python3 - "${roots[@]}" <<'PY'
import os
import stat
import struct
import subprocess
import sys

for root in sys.argv[1:]:
    for dirpath, _dirnames, filenames in os.walk(root):
        for filename in filenames:
            path = os.path.join(dirpath, filename)
            try:
                st = os.lstat(path)
                if not stat.S_ISREG(st.st_mode):
                    continue
                with open(path, 'rb') as f:
                    hdr = f.read(64)
            except OSError:
                continue
            if len(hdr) < 64:
                continue
            if hdr[:4] != b'\x7fELF':
                continue
            if hdr[4] != 2 or hdr[5] != 1:
                continue
            if struct.unpack('<H', hdr[18:20])[0] != 183:
                continue
            try:
                res = subprocess.run(
                    ['patchelf', '--print-interpreter', path],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.DEVNULL,
                    timeout=10,
                )
            except Exception:
                continue
            if res.returncode != 0:
                continue
            interp = res.stdout.rstrip(b'\n')
            if interp == b'/lib/ld-linux-aarch64.so.1':
                sys.stdout.buffer.write(os.fsencode(path) + b'\0')
PY
)
  (( ${#matches[@]} > 0 )) || return 0

  local patched=0 f mode tmp
  for f in "${matches[@]}"; do
    [[ -f $f && ! -L $f ]] || continue
    mode=$(stat -c %a -- "$f" 2>/dev/null) || continue
    tmp=$(mktemp "$(dirname -- "$f")/.patchelf.XXXXXX" 2>/dev/null) || {
      warn "mktemp failed for $f"
      continue
    }
    if ! cp -p -- "$f" "$tmp" 2>/dev/null; then
      rm -f -- "$tmp"
      warn "cannot copy $f for interpreter patch"
      continue
    fi
    if patchelf --set-interpreter "$loader" --force-rpath --set-rpath "$rpath" "$tmp" >/dev/null 2>&1; then
      chmod "$mode" "$tmp" 2>/dev/null || true
      if mv -f -- "$tmp" "$f" 2>/dev/null; then
        patched=$((patched + 1))
      else
        rm -f -- "$tmp"
        warn "cannot replace $f"
      fi
    else
      rm -f -- "$tmp"
      warn "patchelf failed for $f"
    fi
  done
  if (( patched > 0 )); then
    CHANGES=$((CHANGES + 1))
    log "patched $patched ELF interpreter(s) under FEX-Emu/Proton"
  fi
}

fixup_schemas
fixup_user_dirs
fixup_libgallium
fixup_dri_gbm
fixup_openat2_shim
fixup_steam_wrapper
fixup_fish_function
patch_run_steam_tgcompat
fixup_webhelper_scripts
if [[ -d $COMMON ]]; then
  fixup_shebangs
  patch_fex_compat_tool
  fixup_elf_interpreters
fi

if (( CHANGES == 0 )); then
  log "Steam Termux fixups already up to date."
else
  log "Steam Termux fixups applied ($CHANGES update(s))."
fi
exit 0
