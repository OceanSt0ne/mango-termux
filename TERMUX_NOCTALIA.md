[English](TERMUX_NOCTALIA.md) | [Русский](TERMUX_NOCTALIA_ru.md)

# Native Noctalia in Termux and MangoWM

Project: [README.md](README.md) | [README_ru.md](README_ru.md)

## Table of Contents

- [1. Overview](#1-overview)
- [2. Requirements](#2-requirements)
- [3. Installation](#3-installation)
- [4. Native Launcher](#4-native-launcher)
- [5. Runtime Environment](#5-runtime-environment)
- [6. MangoWM Integration](#6-mangowm-integration)
- [7. Child Applications](#7-child-applications)
- [8. Verification](#8-verification)
- [9. Troubleshooting](#9-troubleshooting)
- [10. Update and Reset](#10-update-and-reset)

## 1. Overview

Noctalia 5.6.x is an ordinary Wayland client of the nested MangoWM compositor inside Termux:X11.
It does not start a second compositor.

Noctalia is optional. MangoWM is installed and runs independently (see
[README.md](README.md)); MangoWM alone does not need this guide, the custom
`wlroots-termux` fork, or the patched `libEGL`. Install Noctalia only if you want the shell.

- Noctalia runs natively: the launcher `exec`s the rootfs ELF under the Termux glibc loader, so no
  `proot` or `proot-distro` process exists at runtime and no rootfs process runs Noctalia.
- The Arch Linux ARM rootfs is only a source of the binary, libraries, and assets. `proot-distro` is used
  only for optional rootfs bootstrap and package updates.
- The canonical setup is `install-noctalia-termux.sh`: it discovers a rootfs once, builds the private
  runtime under `$PREFIX/libexec/mango-termux`, and installs the launchers and wrappers.
- Settings live in `$HOME/.local/state/noctalia/settings.toml`, falling back to
  `$HOME/.config/noctalia/settings.toml`; MangoWM reads `$HOME/.config/mango/`.

## 2. Requirements

- A working Termux and MangoWM session on Termux:X11 with the Adreno Mesa stack from this project.
  `proot-distro` and network access are needed only for rootfs bootstrap and package updates.
- The custom [wlroots-termux](https://github.com/OceanSt0ne/wlroots-termux) fork (wlroots 0.20.2).
  It adds a larger X11 swapchain (`WLR_SWAPCHAIN_CAP` 4 → 8), immediate buffer release when DRI3 is
  unavailable, 8-bit `wl_shm`, and a wider Xwayland display range. Stock Termux `wlroots` is enough
  for MangoWM alone, but Noctalia can starve or lose output buffers without these patches. Roll back
  with `apt install --reinstall wlroots` when you stop using Noctalia.
- The patched Mesa `libEGL` from `termux-compat/install-egl-kopper.sh` (binary
  `termux-compat/prebuilt/libEGL_mesa_kopper.prebuilt`, source patch
  `termux-compat/patches/mesa-wayland-kopper-zink.patch`). The installer runs the helper
  automatically; it installs into the Arch rootfs and keeps a backup at
  `$ROOTFS/root/libEGL_mesa.so.0.0.0.orig`.
- `MESA_VK_WSI_DEBUG=sw` in `$PREFIX/libexec/mango-termux/runtime.env`, plus
  `MANGO_NO_DMABUF=0`, `WLR_SHM_8BIT_ONLY=1`, and `GDK_DEBUG=gl-no-dmabuf` exported by
  `run-mango.sh` (see section 5.1).
- A usable rootfs containing `usr/bin/noctalia`, `lib/ld-linux-aarch64.so.1`,
  `usr/lib/libstdc++.so.6`, and `usr/share/noctalia/assets`; all four are required.
- The Termux glibc loader at `$PREFIX/glibc/lib/ld-linux-aarch64.so.1`, provided by `glibc-runner`
  (`apt install glibc-repo && apt update && apt install glibc-runner`). The installer checks this
  system loader first and then copies it into
  `$PREFIX/libexec/mango-termux/termux-glibc-libs/`; a missing private copy is not an error. If the
  system loader is missing, the installer exits with `Termux glibc loader missing ...`; `--check`
  reports `FAIL: Termux loader missing`. `patchelf` is optional: direct mode needs no patched binary.
- Termux `mesa` (hardware Zink) and the Vulkan ICDs
  `mesa-vulkan-icd-freedreno`/`mesa-vulkan-icd-swrast`, plus `vulkan-tools`. The installer runs
  `apt update`, installs `x11-repo`/`tur-repo` when missing, then installs the HWA packages; set
  `NOCTALIA_SKIP_DEPS=1` to skip. `mesa-zink` is not installed by default on current Termux because it
  conflicts with `mesa` and points `zink_dri.so` at `kms_swrast` (software); force it with
  `NOCTALIA_USE_MESA_ZINK=1` only on older Termux where it does not replace `mesa`.
- The installer also runs `pacman -Sy --noconfirm --needed mesa vulkan-freedreno vulkan-swrast vulkan-tools`
  inside the Arch rootfs (plus `mesa-utils` for `eglinfo`) and skips that with
  `NOCTALIA_SKIP_ROOTFS_PACKAGES=1`. Package failures are warnings, not fatal.
- On `/dev/kgsl-3d0`, the installer selects a KGSL-capable glibc Turnip, preferring
  `$PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_freedreno.so`, then the rootfs driver, and builds one with
  `termux-compat/build-arch-turnip.sh` when neither supports KGSL (`NOCTALIA_SKIP_KGSL_BUILD=1` skips
  the build).
- A terminal for `noctalia-terminal`: `foot` is recommended; `kitty` and `ghostty` are fallbacks.
  Without one, Noctalia's `runInTerminal` fails with `noctalia-terminal: no supported terminal found
  in $PREFIX/bin`.
- D-Bus is optional. A missing session bus is not fatal; if `DBUS_SESSION_BUS_ADDRESS` is absent and
  `dbus-run-session` exists, a normal launch re-execs under a native Termux session bus.

## 3. Installation

Noctalia is installed on top of an already working MangoWM session. Do not start with Noctalia:
first make sure that `mango-termux` opens a usable desktop on its own.

### 3.1 Install MangoWM first

```bash
cd ~/mango-termux
./build-termux.sh     # base compositor; stock Termux wlroots is enough for this step
mango-termux          # verify that the session starts and the bar/desktop appears
```

`build-termux.sh` may install a Noctalia launcher when it finds a usable rootfs, but that does not
replace the custom wlroots and patched `libEGL` steps below.

### 3.2 Install the custom wlroots-termux

```bash
git clone https://github.com/OceanSt0ne/wlroots-termux.git ~/wlroots-termux
cd ~/wlroots-termux
./build-termux.sh
```

`build-termux.sh` configures, builds, and installs the fork and temporarily handles the Android
`EACCES` on `/data/data/com.termux/files/lib`.

The exact dependency list and troubleshooting are in the
[wlroots-termux README](https://github.com/OceanSt0ne/wlroots-termux#readme). This installs over the
stock Termux `wlroots` package files; `apt install --reinstall wlroots` restores the stock package.

### 3.3 Install Noctalia

Discovery happens once, at install time: `--rootfs PATH`, `NOCTALIA_ROOTFS`,
`$PREFIX/var/lib/proot-distro/installed-rootfs/*`, then `$PREFIX/var/lib/proot-distro/containers/*/rootfs`.

- With no usable rootfs and no explicit override, the installer bootstraps the `menci/archlinuxarm`
  image with `proot-distro`, then runs `pacman -Syu --noconfirm` and
  `pacman -S --needed --noconfirm noctalia`.
- An explicit `--rootfs` or `NOCTALIA_ROOTFS` is fail-fast and never bootstraps; `--no-bootstrap` turns a
  missing rootfs into an error and `--bootstrap-rootfs` requests the bootstrap path. `--check` is
  read-only and also verifies the asset links and the `mics.conf` autostart source; `--force` rebuilds
  the private runtime but keeps the rootfs, `--no-integrate` skips integration, and `--quiet` reduces
  output.
- The installer writes `$PREFIX/libexec/mango-termux` with `rootfs-libs/`, `egl_vendor.d/50_mesa.json`,
  `vulkan/icd.d/freedreno_icd.aarch64.json`, `runtime.env`, and an optional patched `noctalia-native`; it
  links `$ROOTFS/usr/share/noctalia/assets` to `$PREFIX/glibc/lib/assets`,
  `$PREFIX/glibc/share/noctalia/assets`, `$PREFIX/libexec/mango-termux/assets`, and
  `$PREFIX/libexec/mango-termux/share/noctalia/assets`. Noctalia 5.6 resolves its bundle relative to
  the loader, so these links are required. It installs `noctalia` plus the byte-identical
  `mango-noctalia`, `noctalia-exec`, and `noctalia-terminal`.
- It then installs the launchers and runs `mango-integrate`, migrates config, state, data, and
  wallpapers, rewrites `/root/` paths, sets
  `exec=sh -c 'sleep 0.2 && exec noctalia'` in `mics.conf`, `source=./mics.conf` in `config.conf`,
  and `env=TERMINAL,noctalia-terminal` in `env.conf`, sets
  `launch_apps_custom_command = "noctalia-exec $CMD"` and `reserve_space = true`, and warms caches.
  These edits are idempotent and are applied even when `config.conf`, `mics.conf`, or `env.conf`
  already exist from a base MangoWM installation.

```bash
./install-noctalia-termux.sh
./install-noctalia-termux.sh --check
./install-noctalia-termux.sh --bootstrap-rootfs
./install-noctalia-termux.sh --rootfs /path/to/rootfs
./install-noctalia-termux.sh --force --no-integrate
mango-termux --restart
```

## 4. Native Launcher

`$PREFIX/bin/noctalia` and `$PREFIX/bin/mango-noctalia` are generated by `emit_launcher()` and are
byte-identical; an old launcher is backed up once as `.proot-bak` or `.mango-bak`.

- Before starting, the launcher validates `WAYLAND_DISPLAY` and its Unix socket. It auto-detects a
  single `wayland-*` socket when the variable is unset or stale, and exits with an actionable error
  when no socket exists instead of failing silently.
- A second GUI launch is rejected when Noctalia's IPC socket is present and a Noctalia process is
  running; the message points to `noctalia msg` or a session restart.
- The launcher runs Noctalia as a supervised child. On a non-zero exit it prints the exit status and
  the last 20 lines of `$XDG_CACHE_HOME/noctalia/noctalia.log` (normally
  `$HOME/.cache/noctalia/noctalia.log`).
- `noctalia --diagnose` prints the resolved Wayland socket, renderer, loader, rootfs, and native
  binary. Set `NOCTALIA_VERBOSE=1` to print the same block before a normal launch.

- The launcher sets native `PREFIX`, `HOME`, `SHELL` (fish, fallback bash), `TMPDIR`,
  `XDG_RUNTIME_DIR=$PREFIX/tmp`, and `PATH=$PREFIX/bin:/system/bin:/system/xbin`.
- It preserves inherited `WAYLAND_DISPLAY`, `DISPLAY`, and `MANGO_INSTANCE_SIGNATURE` while sourcing
  `$PREFIX/tmp/mango-session.env`, then restores them.
- It loads `$PREFIX/libexec/mango-termux/runtime.env`; a missing or stale runtime, an unusable rootfs, or a
  differing explicit `NOCTALIA_ROOTFS` aborts and asks for an installer rerun.
- Direct loader mode is the default (`NOCTALIA_DIRECT_LOADER=1`) and executes the command below;
  `NOCTALIA_DIRECT_LOADER=0` uses the patched fallback `$NOCTALIA_NATIVE_BIN` when it exists.
- No launch scans the rootfs or recreates symlinks. A no-argument launch takes a `flock`; `msg`,
  `--version`, and `--help` bypass both the lock and the D-Bus re-exec guarded by
  `NOCTALIA_DBUS_WRAPPED=1`.

```bash
exec "$NOCTALIA_LOADER" --library-path "$NOCTALIA_RPATH" \
  "$NOCTALIA_ROOTFS/usr/bin/noctalia" "$@"
```

## 5. Runtime Environment

The launcher clears foreign `LD_*`, `PROOT_*`, rootfs Mesa, EGL, and Vulkan overrides, Qt/QML paths, IM
variables, and XKB overrides before restoring native values.

- XDG paths are native: state and data live under `$HOME`, `XDG_DATA_DIRS` is `$PREFIX/share` only, and
  `XDG_CONFIG_DIRS` is `$PREFIX/etc/xdg`. `MESA_SHADER_CACHE_DIR` is `mesa_shader_cache_noctalia` under
  `$HOME/.cache`, with `MESA_SHADER_CACHE_MAX_SIZE=256M`; inherited `MESA_SHADER_CACHE_DISABLE`,
  `MESA_GLSL_CACHE_DISABLE`, and `MESA_GLSL_VERSION_OVERRIDE` are unset so the cache stays active.
- Graphics stay private: `__EGL_VENDOR_LIBRARY_DIRS`/`__EGL_VENDOR_LIBRARY_FILENAMES` point at
  `$PREFIX/libexec/mango-termux/egl_vendor.d`, `LIBGL_DRIVERS_PATH`/`GBM_BACKENDS_PATH` point at the
  private `rootfs-libs/dri`/`gbm`, and `VK_ICD_FILENAMES`/`VK_DRIVER_FILES` point at the private
  `vulkan/icd.d/freedreno_icd.aarch64.json` (or the `lvp_icd` fallback). `noctalia-exec` still rebuilds
  a native Bionic Vulkan ICD for children only from native Termux files.
- Noctalia 5.6 resolves its asset bundle relative to the glibc loader, not from
  `NOCTALIA_ASSETS_DIR`. The installer links `$ROOTFS/usr/share/noctalia/assets` to
  `$PREFIX/glibc/lib/assets`, `$PREFIX/glibc/share/noctalia/assets`, and the private runtime
  equivalents. `runtime.env` still records `NOCTALIA_ASSETS_DIR` for compatibility, but the links are
  what the binary uses.
- XKB is native: `XKB_CONFIG_ROOT="$PREFIX/share/X11/xkb"` with defaults `XKB_DEFAULT_LAYOUT=us,ru`,
  `XKB_DEFAULT_OPTIONS=grp:win_space_toggle`, `XKB_DEFAULT_RULES=evdev`, and `XKB_DEFAULT_MODEL=pc105`;
  MangoWM `input.conf` remains authoritative.
- `TERMINAL` keeps an existing executable value; otherwise the launcher tries
  `$PREFIX/bin/noctalia-terminal`, then `foot`, `kitty`, `ghostty`, `alacritty`, `wezterm`, and `xterm`;
  `run-mango.sh` also defaults to `$PREFIX/bin/noctalia-terminal`.
- Qt and QML are inactive for Noctalia 5.6 (`NOCTALIA_HAS_QT=0`): the binary is GLib/Pango/Cairo-based
  and does not link `libQt6`, so `QML2_IMPORT_PATH`, `QT_PLUGIN_PATH`, and `QML_DISK_CACHE_PATH` stay
  unset. The launcher keeps conditional Qt/QML exports only when an older or alternative Qt build is
  detected at install time.

### 5.1 Graphics stack (Adreno / KGSL / Turnip / Zink)

On this Android device `/dev/dri/renderD128` is not accessible, so Mesa's Wayland EGL cannot
initialize the DRM path. Stock Mesa then falls back to `swrast`, which presents through `wl_shm` and
never shows the image rendered by Zink — the Noctalia layer comes out black or transparent.

- `termux-compat/install-egl-kopper.sh` installs the patched `libEGL` into the Arch rootfs at
  `$ROOTFS/usr/lib/libEGL_mesa.so.0.0.0` (the original is saved at
  `$ROOTFS/root/libEGL_mesa.so.0.0.0.orig`). The patch keeps `driver_name="zink"` and enables
  kopper in the Wayland swrast fallback, so Zink's image is presented through Vulkan WSI instead of
  the swrast `wl_shm` copy.
- Kopper's native Vulkan WSI path crashes on KGSL Turnip (`SIGBUS` inside
  `vkCreateWaylandSurfaceKHR`/`vkCreateSwapchainKHR`). `MESA_VK_WSI_DEBUG=sw` selects Mesa's
  software WSI *presentation* path: rendering still runs on Zink/Turnip on the Adreno GPU, and only
  the final image is copied to a `wl_shm` buffer. It does not enable `llvmpipe`/`softpipe`.
- `runtime.env` therefore contains `MESA_LOADER_DRIVER_OVERRIDE=zink`, `GALLIUM_DRIVER=zink`,
  `TU_DEBUG=noconform` on Adreno 6xx/5xx/4xx and `TU_DEBUG=noconform,sysmem` on Adreno 7xx,
  `MESA_VK_WSI_PRESENT_MODE=fifo` (override with `NOCTALIA_PRESENT_MODE=mailbox`),
  `LIBGL_ALWAYS_SOFTWARE=0`, and `MESA_VK_WSI_DEBUG=sw`. The compositor itself uses the native
  bionic KGSL stack and is not affected by these variables. `NOCTALIA_TU_DEBUG` overrides `TU_DEBUG`
  for experiments.
- `run-mango.sh` exports `MANGO_NO_DMABUF=0` (boolean: `0/false/no/off` keeps
  `zwp_linux_dmabuf_v1`, any truthy value disables it) and `WLR_SHM_8BIT_ONLY=1` (restricts `wl_shm`
  to 8-bit `ARGB8888`/`XRGB8888`, so Mesa picks an 8-bit config instead of a 10-bit one).
- `run-mango.sh` also appends `gl-no-dmabuf` to `GDK_DEBUG` and `dmabuf` to `GDK_DISABLE` so GTK4
  applications avoid the KGSL dmabuf import path (`MESA: error: fd_bo_dmabuf ...`, `failed to
  import dmabuf`). Set `MANGO_GTK_NO_DMABUF=0` to restore GTK's normal probing. Ghostty 1.4
  overwrites both variables during startup, so it may still log its first fallback before switching
  to CPU presentation.

The installer checks the system loader (`$PREFIX/glibc/lib/ld-linux-aarch64.so.1`) and copies it
into `$PREFIX/libexec/mango-termux/termux-glibc-libs/`, together with base glibc library links. It
also copies the patched prebuilt to
`$PREFIX/libexec/mango-termux/rootfs-libs/libEGL_mesa.so.0`, writes
`$PREFIX/libexec/mango-termux/egl_vendor.d/50_mesa.json`, and sets
`NOCTALIA_EGL_LIB`/`NOCTALIA_EGL_MANIFEST` in `runtime.env`. The wrapper exports
`__EGL_VENDOR_LIBRARY_FILENAMES` from that private manifest, so the glibc process never loads an
unpatched rootfs or stock `libEGL_mesa` (the cause of `fatal: eglInitialize failed`).

The installer copies a **KGSL-capable** glibc `libvulkan_freedreno.so` and the glibc
`libvulkan_lvp.so` into `$PREFIX/libexec/mango-termux/rootfs-libs/`, writes private glibc manifests
`$PREFIX/libexec/mango-termux/vulkan/icd.d/freedreno_icd.aarch64.json` and
`lvp_icd.aarch64.json`, and sets `VK_ICD_FILENAMES`/`VK_DRIVER_FILES` to the private Freedreno
manifest. It never points at `$PREFIX/share/vulkan/icd.d`: those Bionic Termux manifests cannot be
loaded by glibc Mesa/Zink. `LIBGL_DRIVERS_PATH` and `GBM_BACKENDS_PATH` also point to
`rootfs-libs/dri`/`rootfs-libs/gbm`; the rootfs Mesa driver wins because it matches the patched
`libEGL`, and the native glibc Mesa tree supplies anything the rootfs lacks.

Driver selection on a KGSL device (`/dev/kgsl-3d0`):

1. Prefer `$PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_freedreno.so` when it contains the KGSL backend.
2. Otherwise inspect `$ROOTFS/usr/lib/libvulkan_freedreno.so`.
3. If neither supports KGSL, run `termux-compat/build-arch-turnip.sh` to build one inside the rootfs
   with `-Dfreedreno-kmds=msm,kgsl` (`NOCTALIA_SKIP_KGSL_BUILD=1` skips the build).
4. Copy the selected file over the private driver, remove any symlink first, patch `RPATH`/`RUNPATH`
   with `env -u LD_LIBRARY_PATH patchelf`, and rewrite the private ICD to point at the copy.

A DRM-only rootfs Turnip is never used silently on a KGSL device. The installer best-effort installs
`vulkan-swrast` in the rootfs for the glibc `lvp_icd` fallback
(`NOCTALIA_SKIP_ROOTFS_PACKAGES=1` skips it). If no KGSL-capable Turnip is available, `runtime.env`
selects `lvp_icd` and sets `LIBGL_ALWAYS_SOFTWARE=1`/`MESA_LOADER_DRIVER_OVERRIDE=llvmpipe` with a
loud warning, so Noctalia still starts. `NOCTALIA_HWA=0`, `NOCTALIA_KGSL=1`, and
`NOCTALIA_DRIVER_KGSL=0` make the degradation visible; `mango-gpu-probe --check` returns nonzero. On
an EGL initialization failure the wrapper prints the EGL/Vulkan paths, the private libEGL marker, the
ICD JSON and target `.so`, and repair commands. `NOCTALIA_EGL_DEBUG=1 noctalia` adds Mesa EGL debug
logs.

The prebuilt `libEGL` links against the exact rootfs Mesa `libgallium-*`; if a rootfs Mesa update
changes the soname, the installer reports a version mismatch. Rebuild the prebuilt or pin the
matching Mesa in the rootfs.

Check the active values:

```bash
grep -E 'MESA_VK_WSI_DEBUG|MESA_LOADER_DRIVER_OVERRIDE|GALLIUM_DRIVER|VK_ICD_FILENAMES|NOCTALIA_VULKAN|LIBGL_DRIVERS_PATH|GBM_BACKENDS_PATH' \
  "$PREFIX/libexec/mango-termux/runtime.env"
grep -aq mango-egl-kopper \
  "$PREFIX/libexec/mango-termux/rootfs-libs/libEGL_mesa.so.0" && echo "patched private libEGL: yes"
ls -l "$PREFIX/libexec/mango-termux/vulkan/icd.d/"
cat "$PREFIX/libexec/mango-termux/vulkan/icd.d/freedreno_icd.aarch64.json"
```

`runtime.env` records `NOCTALIA_ROOTFS`, `NOCTALIA_LOADER`, `NOCTALIA_RPATH`, `NOCTALIA_NATIVE_BIN`,
`NOCTALIA_ASSETS_DIR`, `NOCTALIA_EGL_LIB`, `NOCTALIA_EGL_MANIFEST`, `NOCTALIA_EGL_DIR`,
`NOCTALIA_LIBGL_DRIVERS`, `NOCTALIA_GBM_BACKENDS`, `NOCTALIA_VULKAN_DIR`,
`NOCTALIA_VULKAN_FREEDRENO`, `NOCTALIA_VULKAN_LVP`, `NOCTALIA_HAS_QT`, `NOCTALIA_GPU_MODEL`,
`NOCTALIA_LOW_END_GPU`, `NOCTALIA_KGSL`, `NOCTALIA_DRIVER_KGSL`, `NOCTALIA_HWA`,
`NOCTALIA_SOFTWARE_FALLBACK`, `TU_DEBUG`, and `MESA_VK_WSI_PRESENT_MODE`.

```bash
cat "$PREFIX/libexec/mango-termux/runtime.env"
```

On Adreno 4xx/5xx/6xx (including Adreno 610) the installer writes
`~/.config/mango/low-end-gpu.conf` with `blur=0`, `blur_layer=0`, `blur_optimized=1`, and a single
blur pass, then appends `source_optional=./low-end-gpu.conf` to `config.conf`. This removes the
multi-pass backdrop blur that dominates frame time on fill-rate limited parts. Set
`NOCTALIA_SKIP_GPU_TUNING=1` to opt out, or `NOCTALIA_GPU_MODEL=Adreno610` to force the low-end path
for testing. `run-mango.sh` performs the same detection (`MANGO_GPU_MODEL`, `MANGO_LOW_END_GPU`) and
prints a one-line GPU summary at startup.

For an older or alternative Qt build (`NOCTALIA_HAS_QT=1`) the launcher also exports `QML2_IMPORT_PATH`,
`QML_IMPORT_PATH`, `QT_PLUGIN_PATH`, `QT_QPA_PLATFORM_PLUGIN_PATH`, `QML_DISK_CACHE_PATH`, and
`QT_LOGGING_RULES`. Native too are
`TERM=xterm-256color` when unset or `dumb`, `TERMINFO=$PREFIX/share/terminfo`, and
`FONTCONFIG_PATH="$PREFIX/etc/fonts"` when present.

## 6. MangoWM Integration

MangoWM sets `MANGO_INSTANCE_SIGNATURE` to its IPC Unix socket, `$XDG_RUNTIME_DIR/mango-<pid>.sock`, in
`src/ipc/ipc.c`.

- The launcher preserves the inherited value, so Noctalia detects Mango and uses its native `mango-ipc`
  workspace backend through `mmsg`. A missing or unusable signature logs
  `Mango detected but MANGO_INSTANCE_SIGNATURE socket IPC is missing or unusable` and falls back to
  `ext-workspace`.
- `mics.conf` has one autostart line, `exec=sh -c 'sleep 0.2 && exec noctalia'`; the installer and
  `mango-integrate` ensure `config.conf` contains `source=./mics.conf` and `env.conf` contains
  `env=TERMINAL,noctalia-terminal`. The edits are idempotent and also run for pre-existing configs.
  No `noctalia msg` keybindings are installed by default;
  add optional bindings to `config.conf` or a sourced `binds.conf` if desired. `noctalia msg ...` and
  `mmsg` are native clients that need no D-Bus, and `mmsg get version` proves liveness.
- `mango-integrate` accepts `--quiet`, `--check`, `--no-firefox`, `--no-terminals`, and `-h`/`--help`;
  `--check` is read-only and exits nonzero on missing wrappers or patched desktop entries.
- Bars use layer-shell and `reserve_space = true` keeps tiled titlebars visible; top and bottom bars take
  no keyboard focus, while overlay launchers may. `run-mango.sh --restart` and `mango-termux --restart`
  refresh integrations and kill leftover Noctalia; `MANGO_SKIP_INTEGRATIONS=1` skips that refresh.

```bash
ls -l "$PREFIX/tmp"/mango-*.sock
MANGO_INSTANCE_SIGNATURE="$(ls "$PREFIX/tmp"/mango-*.sock | head -1)" \
  mmsg get version
grep -n 'source=.*mics.conf' "$HOME/.config/mango/config.conf"
grep -n 'noctalia msg' "$HOME/.config/mango/config.conf" \
  "$HOME/.config/mango/binds.conf" 2>/dev/null || true
```

## 7. Child Applications

Child isolation is handled by `noctalia-exec`.

- It sources `$PREFIX/tmp/mango-session.env`, but live values win for `WAYLAND_DISPLAY`, `DISPLAY`,
  `XDG_RUNTIME_DIR`, `DBUS_SESSION_BUS_ADDRESS`, `MANGO_INSTANCE_SIGNATURE`, `XCURSOR_THEME`, and
  `XCURSOR_SIZE`.
- It sets native Termux identity (`PREFIX`, `HOME`, `TMPDIR`, `PATH`, `SHELL`, `XDG_*`, `TERMINAL`, `TERM`)
  and drops rootfs, glibc, and Noctalia private variables: `__EGL_VENDOR_LIBRARY_DIRS`,
  `LIBGL_DRIVERS_PATH`, rootfs `GBM_BACKENDS_PATH`, `QML*`, `QT_*`, `MESA_SHADER_CACHE_*`, `NOCTALIA_*`,
  `LD_PRELOAD`, and foreign IM and XKB variables. `XDG_DATA_DIRS` stays `$PREFIX/share`, so no rootfs
  applications, icons, or GSchemas reach children. It ends with `exec "$@"`.
- It restores native XKB and rebuilds KGSL and Turnip paths only from real Termux files under
  `$PREFIX/opt/mesa-kgsl` or `$PREFIX`, setting `MESA_LOADER_DRIVER_OVERRIDE=kgsl`,
  `GALLIUM_DRIVER=kgsl`, a native `LIBGL_DRIVERS_PATH`, and a native Vulkan ICD when present.
- `noctalia-terminal` is required because `runInTerminal` invokes `$TERMINAL`; it routes through
  `noctalia-exec` and prefers `$PREFIX/bin/foot`, then `kitty`, then `ghostty`. `kitty` and `ghostty` are
  X11 builds and need nested Xwayland, while `foot` is Wayland-native; with none installed it fails with
  `noctalia-terminal: no supported terminal found in $PREFIX/bin`. Install `foot` for the default path:
  `apt install foot`. `mango-integrate` restores direct terminal desktop entries, patches Firefox to
  `$PREFIX/bin/mango-firefox`, and writes terminal configs.

```bash
grep -H '^Exec=' "$PREFIX/share/applications/foot.desktop" \
  "$PREFIX/share/applications/kitty.desktop" \
  "$PREFIX/share/applications/com.mitchellh.ghostty.desktop" \
  "$PREFIX/share/applications/firefox.desktop"
command -v foot kitty ghostty firefox fish
```

## 8. Verification

- `./install-noctalia-termux.sh --check` prints `OK:` and `FAIL:` lines and checks the system Termux
  loader (and the private copy when present), Mesa Zink, a usable Vulkan ICD, the private glibc
  Vulkan ICD manifests (`freedreno`/`lvp`), the rootfs EGL, the patched `libEGL` marker, the private
  patched `libEGL`/EGL manifest, the rootfs `libstdc++`, private
  links, asset links, Vulkan ICD when present, `libxml2.so.2`, launchers and byte identity,
  `noctalia-exec`, native-only `XDG_DATA_DIRS`, `runtime.env`, the `mics.conf` autostart source, and
  `mango-integrate --check`. It also reports the GPU model, `/dev/kgsl-3d0`, KGSL support in the
  private Turnip, the private ICD target, `TU_DEBUG`/`MESA_VK_WSI_PRESENT_MODE`, `NOCTALIA_HWA`, and
  runs `mango-gpu-probe --check` when it is installed.
- Missing `libdisplay-info.so.2` or `libvulkan_freedreno.so` in the rootfs is reported as an optional
  warning, not a failure: Noctalia uses EGL, and `noctalia-exec` supplies native Vulkan to children.
- `mango-integrate --check` is read-only and exits nonzero on missing wrappers or patched entries.
  The separate `./install-noctalia-termux.sh --check` reports missing `patchelf` as
  `FAIL: patchelf not found (patched fallback unavailable)`; direct loader mode still works without it.
- `"$PREFIX/bin/noctalia" --version` reports the installed version without a running session, while
  `pgrep -af` should show one native process, `noctalia` or `noctalia-native`, and no `proot` process.
- `noctalia --diagnose` works without a running compositor: it prints the effective glibc runtime
  (rootfs, native binary, renderer, present mode, loader, EGL, Vulkan ICD, GPU/KGSL/HWA flags) and
  runs the GPU probe. Noctalia writes its detailed log to `$HOME/.cache/noctalia/noctalia.log`; the
  wrapper prints the last lines on a non-zero exit.
- `mango-gpu-probe` (installed by the installer) prints the GPU model, KGSL state, ICD path and target,
  KGSL support, the active Mesa driver variables, and the real `GL_RENDERER`. `mango-gpu-probe --check`
  exits nonzero when `/dev/kgsl-3d0` exists but the renderer is software (`llvmpipe`/`swrast`).
- Autostart is present when `mics.conf` contains one `exec=... noctalia` line, `config.conf` contains
  `source=./mics.conf`, and `env.conf` contains `env=TERMINAL,noctalia-terminal`.
- In Termux:X11, the Noctalia bar or panel appears and `noctalia msg panel-toggle launcher` toggles the
  launcher. If it does not, verify the process inherited `MANGO_INSTANCE_SIGNATURE`.
- The compositor log shows the hardware renderer, for example
  `renderer="zink Vulkan 1.4(Turnip Adreno (TM) 735 (MESA_TURNIP))"`. There must be no `llvmpipe`.
  The log is `$PREFIX/tmp/mango-session.log`; `$PREFIX/tmp` is volatile and may be cleared when
  Android sleeps.
- `Waiting for Termux:X11 to resize to full screen ...` is printed by `run-mango.sh` while it waits
  for the Android app to finish resizing the X11 output. It is normal for a few seconds. If it never
  finishes, open the Termux:X11 app, make sure it is in full-screen mode, and run
  `mango-termux --restart`.

```bash
./install-noctalia-termux.sh --check
mango-integrate --check
"$PREFIX/bin/noctalia" --version
pgrep -af '/usr/bin/noctalia|libexec/mango-termux/noctalia-native'
ls -l "$PREFIX/glibc/lib/assets" "$PREFIX/glibc/share/noctalia/assets"
grep -a 'zink Vulkan' "$PREFIX/tmp/mango-session.log" | tail -1
grep -a 'llvmpipe' "$PREFIX/tmp/mango-session.log" || echo "no llvmpipe"
mango-gpu-probe --check
noctalia --diagnose
grep -nE 'exec=.*noctalia' "$HOME/.config/mango/mics.conf"
grep -n 'source=.*mics.conf' "$HOME/.config/mango/config.conf"
grep -n '^env=TERMINAL,noctalia-terminal$' "$HOME/.config/mango/env.conf"
```

## 9. Troubleshooting

- `fatal: eglInitialize failed` or `eglGetDisplay failed`: the wrapper prints the private libEGL,
  EGL manifest, Vulkan ICD, and repair commands. Verify that `NOCTALIA_EGL_LIB` exists and contains
  `mango-egl-kopper`, then rerun `./install-noctalia-termux.sh --force --no-integrate`. If
  `VK_ICD_FILENAMES` points under `$PREFIX/share/vulkan/icd.d`, it is a Bionic manifest; the wrapper
  rejects it and falls back to the private glibc ICD. If no Turnip ICD is present, the wrapper selects
  the private `lvp_icd` and a software fallback with a warning.
- `FAIL: no usable Noctalia rootfs found` means no tree passed validation: provide `--rootfs`, set
  `NOCTALIA_ROOTFS`, or let the automatic bootstrap run.
- `FAIL: rootfs is not usable` and `FAIL: NOCTALIA_ROOTFS is not usable` mean a required rootfs file is
  missing.
- `FAIL: Termux loader missing` or `Termux glibc loader not found` means the system loader is absent;
  install it with `apt install glibc-repo && apt update && apt install glibc-runner` and rerun the
  installer. If `glibc-runner` is already installed, update this repository: the old installer
  checked the private copy before creating it; the current installer checks
  `$PREFIX/glibc/lib/ld-linux-aarch64.so.1` first and then copies it into
  `$PREFIX/libexec/mango-termux/termux-glibc-libs/`.
- `rootfs Turnip has no KGSL support` or `private Turnip lacks KGSL support` means the selected
  driver was built for DRM only. The installer normally builds a KGSL-capable Turnip with
  `termux-compat/build-arch-turnip.sh`; run it manually if the automatic build was skipped
  (`NOCTALIA_SKIP_KGSL_BUILD=1`) or failed. Verify with
  `strings "$PREFIX/libexec/mango-termux/rootfs-libs/libvulkan_freedreno.so" | grep kgsl`, then rerun
  the installer. Never point `VK_ICD_FILENAMES` at the Bionic `$PREFIX/share/vulkan/icd.d` manifest.
- `graphics stack is incomplete` means Termux Mesa/Turnip or the rootfs Mesa is missing; install
  Termux packages with
  `apt install x11-repo tur-repo && apt update && apt install mesa mesa-vulkan-icd-freedreno mesa-vulkan-icd-swrast mesa-zink vulkan-tools`
  (the installer skips `mesa-zink` when it would replace `mesa`), and the rootfs Mesa with
  `proot-distro login archlinuxarm -- pacman -S mesa vulkan-freedreno vulkan-swrast vulkan-tools`.
- `warning: /dev/kgsl-3d0 is present but HWA is not active` or `HWA: software rendering` means the
  private Turnip was not KGSL-capable or the ICD points at `lvp`. Run `mango-gpu-probe --check`; fix
  the KGSL Turnip first, then rerun `./install-noctalia-termux.sh --force --no-integrate`.
- Adreno 610/6xx stutters or drops frames: keep `blur=0` in `~/.config/mango/low-end-gpu.conf` (the
  installer writes it automatically). Do not enable multi-pass blur on a fill-rate limited part; use
  `NOCTALIA_SKIP_GPU_TUNING=1` only if you intentionally want the heavier config.
- `FAIL: private link missing`, `FAIL: runtime env missing or stale`, a missing launcher, or partial
  private runtime and EGL/GBM errors call for a rerun, optionally with `--force`; never create a global
  `libxml2.so.2`. Launcher errors `missing runtime env`, `installed rootfs is not usable`,
  `Termux glibc loader not found`, and `NOCTALIA_ROOTFS=... does not match installed rootfs` mean the same.
- `fatal: could not locate library assets: fonts/noctalia-tabler.ttf and fonts/tabler.json are required`
  means the asset links are missing or stale. Rerun `./install-noctalia-termux.sh`; verify that
  `$PREFIX/glibc/lib/assets` and `$PREFIX/glibc/share/noctalia/assets` point to
  `$ROOTFS/usr/share/noctalia/assets`. Noctalia 5.6 ignores `NOCTALIA_ASSETS_DIR` for this lookup.
- `noctalia` prints nothing and exits or hangs: Noctalia logs to
  `$HOME/.cache/noctalia/noctalia.log`. Run `noctalia --diagnose` to see the resolved Wayland
  socket/renderer/loader, and check the log. The wrapper prints an error and the log tail when the
  process exits non-zero; if it says "another instance is already running", use `noctalia msg ...` or
  restart the session.
- `error: Wayland socket not found`: `mango` is not running, or `WAYLAND_DISPLAY` points at a stale
  display. Start `mango-termux`, or use the socket shown by `ls "$PREFIX/tmp"/wayland-*`.
- Noctalia does not autostart: the installer or `mango-integrate` must leave one `exec=... noctalia`
  line in `mics.conf`, `source=./mics.conf` in `config.conf`, and `env=TERMINAL,noctalia-terminal` in
  `env.conf`; `--check` reports a missing source. Rerun the installer or `mango-integrate`; both are
  idempotent and repair pre-existing configs.
- No `noctalia msg` keybindings work: they are not installed by default. Add optional bindings to
  `config.conf` or a sourced `binds.conf` if wanted.
- `--check` warnings for `libdisplay-info.so.2` or `libvulkan_freedreno.so` are non-fatal: Noctalia uses
  EGL, and `noctalia-exec` supplies native Vulkan to children. The installer uses globs for Mesa, LLVM,
  and ICU libraries, so rootfs package updates do not require editing it.
- Noctalia is black or transparent: verify that the custom `wlroots-termux` is installed, that
  `termux-compat/install-egl-kopper.sh` installed the patched `libEGL` (the binary must contain the
  `mango-egl-kopper` marker), and that `runtime.env` contains `MESA_VK_WSI_DEBUG=sw`. Then run
  `mango-termux --restart`. A `swrast`/`llvmpipe` renderer in `$PREFIX/tmp/mango-session.log` means
  the patched EGL or the Zink environment was not applied.
- A 4K Noctalia wallpaper (`3840x2160`) can starve the output swapchain, especially with an animated
  wallpaper or continuous damage. The custom `wlroots-termux` raises `WLR_SWAPCHAIN_CAP` from 4 to 8
  and recycles stuck slots, so `No free output buffer slot` should not appear. If it does, verify
  that the custom wlroots is installed and keep the wallpaper lightweight:
  - use a static (non-animated) wallpaper scaled to the output resolution;
  - keep `blur=1 blur_optimized=1 blur_params_num_passes <= 2` in `$HOME/.config/mango/config.conf`;
  - avoid Noctalia animations and live wallpapers on 4K;
  - after changing the wallpaper, run `mango-termux --restart` so MangoWM recreates the output
    swapchain at the correct size.
- Roll back the Noctalia graphics changes: `apt install --reinstall wlroots` restores the stock
  Termux wlroots. To restore the original rootfs `libEGL`, copy
  `$ROOTFS/root/libEGL_mesa.so.0.0.0.orig` back to
  `$ROOTFS/usr/lib/libEGL_mesa.so.0.0.0`. Do this only if you are removing Noctalia; MangoWM alone
  needs neither change.
- `noctalia: another instance is already running` means the instance lock is held: use `noctalia msg ...`
  or restart the session; `mango-ipc` and `msg` are not blocked by it.
- `noctalia-terminal: no supported terminal found in $PREFIX/bin` means no `foot`, `kitty`, or `ghostty`
  is installed; install one and rerun the installer if the wrapper is missing.
- Children that load rootfs EGL or Mesa, or fail with glibc errors, were not launched through
  `noctalia-exec`; verify `launch_apps_custom_command = "noctalia-exec $CMD"` and run `mango-integrate`.
- If Noctalia logs the missing-signature message, it started without a usable inherited signature; launch
  it from MangoWM autostart or export the live socket with
  `MANGO_INSTANCE_SIGNATURE="$(ls "$PREFIX/tmp"/mango-*.sock | head -1)"`. A remaining `/root/` warning is
  fixed by `mango-integrate`, which copies wallpapers to `$HOME/Walls` and rewrites paths with `.mango-bak`
  backups; keep the rootfs.
- Xwayland `fatal IO error 25` or a disappearing `:1` means keeping the default `MANGO_XWAYLAND_GLAMOR=0`
  wrapper and restarting; `=1` opts back into DRI3 and glamor and may crash.

```bash
./install-noctalia-termux.sh --check
mango-integrate --check
pid=$(pgrep -f '/usr/bin/noctalia|libexec/mango-termux/noctalia-native' | head -1)
tr '\0' '\n' < "/proc/$pid/environ" | grep -E 'MANGO_INSTANCE_SIGNATURE|XKB_CONFIG_ROOT|TERMINAL'
```

## 10. Update and Reset

- Update rootfs packages with `proot-distro login archlinuxarm -- pacman -Syu --noconfirm`, the only
  remaining `proot-distro` use, then rerun the installer; it refreshes the private libraries, asset
  links, `runtime.env`, the launchers, and the integration. The installer uses globs for Mesa, LLVM, and
  ICU libraries, so rootfs package updates do not require editing the script. `mango-termux --restart`
  starts a fresh native session and clears leftover Noctalia.
- Reset config and state by moving `$HOME/.config/noctalia` and `$HOME/.local/state/noctalia` to `.bak`
  paths, then restart; keep `$HOME/Walls` unless it is explicitly meant to be removed.
- Remove Noctalia and its graphics overrides: delete `$HOME/.config/mango/mics.conf` (or remove the
  `source=./mics.conf` line from `config.conf`), run `apt install --reinstall wlroots`, optionally
  restore the rootfs `libEGL` from `$ROOTFS/root/libEGL_mesa.so.0.0.0.orig`, and run
  `mango-termux --restart`. MangoWM keeps working without Noctalia.

```bash
proot-distro login archlinuxarm -- pacman -Syu --noconfirm
./install-noctalia-termux.sh
mango-termux --restart
```
