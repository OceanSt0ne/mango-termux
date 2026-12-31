#!/data/data/com.termux/files/usr/bin/bash
#
# update.sh - pull the latest mango-termux changes and rebuild/install.
#
#   bash update.sh          pull + rebuild + reinstall mango-termux
#   bash update.sh --no-deps skip system package updates
set -euo pipefail

self_path="$0"
if command -v readlink >/dev/null 2>&1; then
  self_path="$(readlink -f "$0" 2>/dev/null || printf '%s\n' "$0")"
fi
self_dir="$(cd "$(dirname "$self_path")" && pwd)"

# Always operate inside the repository directory so git/meson paths are stable.
cd "$self_dir" || die "cannot cd to $self_dir"

: "${PREFIX:=/data/data/com.termux/files/usr}"
if [[ -z ${HOME:-} ]]; then
  HOME="$(dirname "$PREFIX")/home"
fi
export PREFIX HOME
: "${PATH:=}"
for _path_dir in "$PREFIX/bin" "$HOME/.local/bin"; do
  case ":$PATH:" in
    *":$_path_dir:"*) ;;
    *) PATH="$_path_dir${PATH:+:$PATH}" ;;
  esac
done
unset _path_dir
export PATH

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

warn() {
  printf 'warning: %s\n' "$*" >&2
}

info() {
  printf '%s\n' "$*"
}

skip_deps=0
while (($#)); do
  case "$1" in
    --no-deps) skip_deps=1 ;;
    -h|--help)
      cat <<'EOF'
Update mango-termux from git and rebuild.

Usage:
  bash update.sh [--no-deps]

Options:
  --no-deps   Skip system package updates (offline / local changes only).
EOF
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      exit 1
      ;;
  esac
  shift
done

branch="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
[[ -n $branch ]] || die "not a git repository: $self_dir"

# Warn about uncommitted local changes before resetting.
if ! git diff --quiet || ! git diff --cached --quiet ||
   [[ -n "$(git ls-files --others --exclude-standard 2>/dev/null)" ]]; then
  warn "uncommitted local changes detected in $self_dir"
  info "  this update will reset tracked files to origin/$branch"
  info "  untracked files are left untouched"
  info "  commit or stash your changes first if you want to keep them"
fi

info "==> Fetching latest changes from origin"
git fetch --all || warn "git fetch failed; trying local history only"

if ! git rev-parse --verify "origin/$branch" >/dev/null 2>&1; then
  warn "no remote branch origin/$branch; falling back to git pull --ff-only"
  git pull --ff-only || die "could not update $branch from remote"
else
  info "==> Resetting $branch to origin/$branch"
  git reset --hard "origin/$branch" || die "git reset --hard origin/$branch failed"
fi

info "==> Rebuilding MangoWM"
if [[ -x ./build-termux.sh ]]; then
  # Build without integrations; setup.sh (run below) applies desktop
  # integrations and Noctalia based on the saved profile.
  MANGO_SKIP_INTEGRATIONS=1 bash ./build-termux.sh || die "build-termux.sh failed"
else
  die "build-termux.sh not found in $self_dir"
fi

# Reinstall the mango-termux launcher from the freshly built tree.
if command -v meson >/dev/null 2>&1 && [[ -f build/build.ninja ]]; then
  meson install -C build || die "meson install failed"
fi

# Reapply the saved installation profile (Noctalia, integrations, driver).
install_env="$PREFIX/etc/mango-termux/install.env"
if [[ -r $install_env ]]; then
  info "==> Reapplying saved installation profile"
  # --from-profile makes setup.sh read install.env and skip interactive prompts.
  bash ./setup.sh --from-profile --no-deps || \
    warn "profile reapplication had issues; mango-termux is still updated"
elif ((!skip_deps)); then
  info "==> Running setup.sh to finalize the installation"
  bash ./setup.sh --yes || warn "setup.sh had issues; mango-termux is still updated"
else
  info "==> Skipping setup.sh (--no-deps); rerun: bash setup.sh"
fi

# Keep the cava/mpd integration and the session audio helper installed even
# when setup.sh is skipped or its integration stage is disabled.
if [[ -x ./termux-compat/setup-cava-mpd.sh ]]; then
  bash ./termux-compat/setup-cava-mpd.sh --quiet || \
    warn "cava/mpd setup had issues; continuing"
fi
if [[ -f ./termux-compat/session-audio.sh ]]; then
  mkdir -p "$PREFIX/libexec/mango-termux" 2>/dev/null || true
  install -m 0644 ./termux-compat/session-audio.sh \
    "$PREFIX/libexec/mango-termux/session-audio.sh" 2>/dev/null || \
    warn "could not install session-audio.sh; audio may be unmanaged"
fi

# Keep the native client HWA environment and persistent wrapper generator
# installed even when setup.sh is skipped or its integration stage is disabled.
if [[ -f ./termux-compat/client-env.sh ]]; then
  mkdir -p "$PREFIX/libexec/mango-termux" 2>/dev/null || true
  install -m 0644 ./termux-compat/client-env.sh \
    "$PREFIX/libexec/mango-termux/client-env.sh" 2>/dev/null || \
    warn "could not install client-env.sh; client HWA env may be unmanaged"
fi
if [[ -f ./termux-compat/setup-hwa-wrappers.sh ]]; then
  mkdir -p "$PREFIX/libexec/mango-termux" 2>/dev/null || true
  if install -m 0755 ./termux-compat/setup-hwa-wrappers.sh \
    "$PREFIX/libexec/mango-termux/setup-hwa-wrappers.sh" 2>/dev/null; then
    bash "$PREFIX/libexec/mango-termux/setup-hwa-wrappers.sh" --quiet || \
      warn "client HWA wrapper setup had issues; continuing"
  else
    warn "could not install setup-hwa-wrappers.sh; client wrappers may be unmanaged"
  fi
fi

# Keep the Noctalia wrappers in sync with the repo even when setup.sh is
# skipped (--no-deps) or its integration stage is disabled.
mkdir -p "$PREFIX/bin" 2>/dev/null || true
for noctalia_wrapper in noctalia-exec noctalia-terminal; do
  if [[ -f "./termux-compat/$noctalia_wrapper" ]]; then
    install -m 0755 "./termux-compat/$noctalia_wrapper" \
      "$PREFIX/bin/$noctalia_wrapper" 2>/dev/null || \
      warn "could not install $noctalia_wrapper; Noctalia wrapper may be stale"
  fi
done

# Keep the patched KGSL glamor/DRI3 Xwayland installed even when setup.sh is
# skipped (--no-deps) or its integration stage is disabled.
if [[ -e /dev/kgsl-3d0 && -f ./termux-compat/build-xwayland-kgsl.sh ]]; then
  mkdir -p "$PREFIX/libexec/mango-termux/patches" 2>/dev/null || true
  install -m 0755 ./termux-compat/build-xwayland-kgsl.sh \
    "$PREFIX/libexec/mango-termux/build-xwayland-kgsl.sh" 2>/dev/null || \
    warn "could not install build-xwayland-kgsl.sh; patched Xwayland helper unavailable"
  if [[ -f ./termux-compat/patches/xwayland-kgsl.patch ]]; then
    install -m 0644 ./termux-compat/patches/xwayland-kgsl.patch \
      "$PREFIX/libexec/mango-termux/patches/xwayland-kgsl.patch" 2>/dev/null || \
      warn "could not install xwayland-kgsl.patch"
  fi
  bash ./termux-compat/build-xwayland-kgsl.sh --quiet || \
    warn "patched KGSL Xwayland build failed; stock Xwayland fallback remains available"
fi

# Keep the Steam Termux fixups helper, shim source, and prebuilt shim in sync
# even when setup.sh is skipped (--no-deps) or its integration stage is disabled.
if [[ -f ./termux-compat/steam-termux-fixups.sh ]]; then
  mkdir -p "$PREFIX/libexec/mango-termux/prebuilt" 2>/dev/null || true
  install -m 0755 ./termux-compat/steam-termux-fixups.sh \
    "$PREFIX/libexec/mango-termux/steam-termux-fixups.sh" 2>/dev/null || \
    warn "could not install steam-termux-fixups.sh; Steam fixups unavailable"
  if [[ -f ./termux-compat/steam-openat2-shim.c ]]; then
    install -m 0644 ./termux-compat/steam-openat2-shim.c \
      "$PREFIX/libexec/mango-termux/steam-openat2-shim.c" 2>/dev/null || \
      warn "could not install steam-openat2-shim.c"
  fi
  if [[ -f ./termux-compat/prebuilt/steam-openat2-shim.prebuilt ]]; then
    install -m 0755 ./termux-compat/prebuilt/steam-openat2-shim.prebuilt \
      "$PREFIX/libexec/mango-termux/prebuilt/steam-openat2-shim.so" 2>/dev/null || \
      warn "could not install prebuilt steam-openat2-shim.so"
  fi
  if [[ -f ./termux-compat/steam-pv-root-shim.c ]]; then
    install -m 0644 ./termux-compat/steam-pv-root-shim.c \
      "$PREFIX/libexec/mango-termux/steam-pv-root-shim.c" 2>/dev/null || \
      warn "could not install steam-pv-root-shim.c"
  fi
  if [[ -f ./termux-compat/prebuilt/steam-pv-root-shim.prebuilt ]]; then
    install -m 0755 ./termux-compat/prebuilt/steam-pv-root-shim.prebuilt \
      "$PREFIX/libexec/mango-termux/prebuilt/steam-pv-root-shim.so" 2>/dev/null || \
      warn "could not install prebuilt steam-pv-root-shim.so"
  fi
  bash ./termux-compat/steam-termux-fixups.sh --quiet || \
    warn "Steam Termux fixups had issues; continuing"
fi

info ""
info "Update complete."
info "Start the session with:"
info "  mango-termux"
