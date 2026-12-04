[English](README.md) | [Русский](README_ru.md)

# Mango Wayland Compositor for Termux

> Native Termux/Android port of [mango](https://github.com/mangowm/mango) 0.18.5, running inside Termux:X11 without PRoot. Qualcomm Adreno only.
> The session uses a private KGSL Mesa `.deb` stack: use at your own risk and back up your data first.

## Table of Contents

- [1. Overview](#1-overview)
- [2. Requirements](#2-requirements)
- [3. Build](#3-build)
- [4. Quick Start](#4-quick-start)
- [5. Launcher and Environment](#5-launcher-and-environment)
- [6. Configuration](#6-configuration)
- [7. Rendering and GPU](#7-rendering-and-gpu)
- [8. Native Noctalia](#8-native-noctalia)
- [9. Integrations and Helper Scripts](#9-integrations-and-helper-scripts)
- [10. Troubleshooting](#10-troubleshooting)
- [11. Documentation](#11-documentation)

## 1. Overview

Mango is a Wayland compositor. This repository is its native Termux/Android port, based on wlroots 0.20. It is a regular Termux program, not a PRoot wrapper.

Architecture:

- Termux:X11 owns the Android surface and display.
- Mango is an X11 client of Termux:X11, uses the wlroots X11 backend, and creates a nested Wayland session.
- The default compositor path is Mesa Zink on Freedreno Vulkan (Turnip).
- Session clients default to the private Freedreno/KGSL Mesa 27 stack.
- Alternative paths are Android EGL/AHardwareBuffer (`ahb`) and software rendering (`pixman`).
- Nested Xwayland is created for X11 applications and normally uses display `:1`.

Limitations:

- Adreno only. MediaTek, Exynos, Tensor and other SoCs are unsupported.
- Termux:X11 has no DRI3, so AHB frames are copied through SHM. Expect copy overhead.
- The default Xwayland server is a stable no-glamor server with indirect GLX, not a DRI3 server.
- High `vkmark` numbers measure GPU submission throughput, not display refresh.
- The private KGSL Mesa stack comes from pinned third-party `.deb` packages and is installed outside the stock Termux Mesa tree.

## 2. Requirements

- Android arm64 device with a Qualcomm Adreno GPU.
- Termux, the Termux:X11 app, and the `termux-x11-nightly` package.
- No PRoot, systemd, udev, libinput, or DRM/KMS is required.
- Bundled `scenefx` 0.5 sources are pre-patched; scenefx is not available as a Termux package.
- `wlroots` 0.20 is required for MangoWM. The stock Termux package is enough for MangoWM and for `build-termux.sh`.
- Private KGSL Mesa 27 is optional, but required for hardware GL in session clients.
- Native Noctalia 5.6.x is fully optional and is installed separately, on top of MangoWM. It additionally needs:
  - the custom [wlroots-termux](https://github.com/OceanSt0ne/wlroots-termux) fork (swapchain cap 8,
    X11 buffer release without DRI3, 8-bit `wl_shm`, wider Xwayland range);
  - the patched Mesa `libEGL` installed by `termux-compat/install-egl-kopper.sh` (prebuilt
    `termux-compat/prebuilt/libEGL_mesa_kopper.prebuilt`, patch
    `termux-compat/patches/mesa-wayland-kopper-zink.patch`);
  - `glibc-runner` (the Termux glibc loader), `proot-distro` for rootfs bootstrap and package
    updates, and a terminal such as `foot` for `runInTerminal`.

Install the build dependencies:

```bash
apt install x11-repo tur-repo
apt update
apt install termux-x11-nightly
apt install clang pkg-config ninja patchelf git python-pip \
  wlroots libwayland libwayland-protocols libxkbcommon libpixman \
  libdrm libxcb xcb-util-wm xcb-util-renderutil xwayland \
  libglvnd-dev mesa mesa-dev mesa-vulkan-icd-freedreno \
  littlecms vulkan-loader pcre2 pango cjson libandroid-wordexp \
  dpkg curl
python -m pip install meson
```

For native Noctalia, also install the loader, rootfs helper, and recommended terminal:

```bash
apt install glibc-repo proot-distro foot
apt update
apt install glibc-runner
```

`mesa-dev` provides `gbm.h`; missing it is a common build error.

## 3. Build

The supported path is `./build-termux.sh`. The script:

- checks native tools and pkg-config dependencies;
- applies or reverts the bundled `scenefx` patch from `termux-compat/scenefx-termux.patch`;
- builds scenefx and mango as release with `-O3`;
- installs into `$PREFIX`;
- creates `$PREFIX/lib/mango-termux/` with the AHB binary and private `libwlroots-0.20.so` / `libscenefx-0.5.so`, patched to Android EGL/GLES;
- creates `~/.config/mango/config.conf` and `config.toml` only if absent, enabling visible effects for new configs;
- installs the private Freedreno/KGSL Mesa 27 stack when `/dev/kgsl-3d0` exists;
- runs `mango-integrate`, installs the Firefox wrapper, and installs the native Noctalia launcher when a usable rootfs is found.

Noctalia is optional. `build-termux.sh` may install a Noctalia launcher when it finds a usable rootfs,
but the full Noctalia stack requires the separate `./install-noctalia-termux.sh` step, the custom
wlroots-termux, and the patched `libEGL` (see section 8 and
[TERMUX_NOCTALIA.md](TERMUX_NOCTALIA.md)). MangoWM alone works on the stock wlroots package.

Build-time variables:

- `PREFIX` — Termux prefix; default `/data/data/com.termux/files/usr`.
- `SCENEFX_DIR` — alternative scenefx source tree.
- `MANGO_SKIP_KGSL=1` — skip the private Mesa 27 stack.
- `MANGO_SKIP_INTEGRATIONS=1` — skip `mango-integrate`.
- `MANGO_SKIP_FIREFOX_FIX=1` — skip the Firefox WebGL wrapper.

```bash
./build-termux.sh
MANGO_SKIP_KGSL=1 ./build-termux.sh
MANGO_SKIP_INTEGRATIONS=1 ./build-termux.sh
MANGO_SKIP_FIREFOX_FIX=1 ./build-termux.sh
```

Verify the installation:

- `mango -v` reports version 0.18.5.
- Installed commands include `mango`, `mango-termux`, `mango-x11-check`, `mango-integrate`, `noctalia`, `mango-noctalia`, `noctalia-exec`, `noctalia-terminal`, `mango-firefox`, and `mango-gpu-run`.
- After source changes, run `./build-termux.sh` again and restart the session.

## 4. Quick Start

This is the complete path from a fresh Termux installation to a running MangoWM session. Run the
commands in Termux one block at a time; do not type the comments.

### 4.1 Prepare Termux

1. Install the Termux app and the Termux:X11 app. Use the F-Droid builds (the Play Store versions are
   outdated). Open Termux:X11 at least once.
2. Open Termux and install Git, which is needed to clone the repository:

   ```bash
   pkg update -y
   pkg install -y git
   ```

3. Install the build dependencies and the X11 packages (the full explanation is in section 2):

   ```bash
   apt install -y x11-repo tur-repo
   apt update
   apt install -y termux-x11-nightly clang pkg-config ninja patchelf python-pip \
     wlroots libwayland libwayland-protocols libxkbcommon libpixman \
     libdrm libxcb xcb-util-wm xcb-util-renderutil xwayland \
     libglvnd-dev mesa mesa-dev mesa-vulkan-icd-freedreno \
     littlecms vulkan-loader pcre2 pango cjson libandroid-wordexp dpkg curl
   python -m pip install meson
   ```

### 4.2 Clone and build MangoWM

```bash
git clone https://github.com/OceanSt0ne/mango-termux.git ~/mango-termux
cd ~/mango-termux
bash ./build-termux.sh
```

If the repository already exists, skip `git clone` and start with `cd ~/mango-termux`.

`build-termux.sh` installs MangoWM into `$PREFIX`, builds scenefx and Mango, installs the private
KGSL stack when `/dev/kgsl-3d0` exists, and runs the integrations. It never overwrites existing
configs; visible effects are enabled only in newly created ones.

### 4.3 Start MangoWM

Open the Termux:X11 app first, then run:

```bash
mango-termux
```

The first run creates the configs and may install the KGSL stack and integrations. The launcher
prints `Waiting for Termux:X11 to resize to full screen ...` while it waits for the Android app to
resize the X11 output; a few seconds is normal. If it does not finish, bring Termux:X11 to full
screen and run:

```bash
mango-termux --restart
```

To restart a running session at any time:

```bash
mango-termux --restart
```

Other renderers, only if needed:

```bash
MANGO_TERMUX_RENDERER=ahb mango-termux
MANGO_TERMUX_RENDERER=pixman mango-termux
```

Verify that the compositor uses hardware rendering:

```bash
grep -a 'zink Vulkan' "$PREFIX/tmp/mango-session.log" | tail -1
grep -a 'llvmpipe' "$PREFIX/tmp/mango-session.log" || echo "no llvmpipe"
```

A line with `zink Vulkan ... Turnip` is expected; `llvmpipe` must not appear.

### 4.4 Optional: install Noctalia

Skip this step if you only need MangoWM. MangoWM works on the stock Termux `wlroots`; Noctalia
additionally needs the custom wlroots-termux and the patched `libEGL`.

1. Install the extra packages:

   ```bash
   apt install -y glibc-repo proot-distro foot
   apt update
   apt install -y glibc-runner
   ```

2. Clone and build the custom wlroots-termux:

   ```bash
   git clone https://github.com/OceanSt0ne/wlroots-termux.git ~/wlroots-termux
   cd ~/wlroots-termux
   ./build-termux.sh
   ```

   The script configures, builds, and installs wlroots, and works around the Android
   `EACCES` on `/data/data/com.termux/files/lib`.

   If the repository already exists, skip `git clone` and start with `cd ~/wlroots-termux`.

3. Return to the MangoWM repository and install Noctalia:

   ```bash
   cd ~/mango-termux
   bash ./install-noctalia-termux.sh
   mango-termux --restart
   ```

   The installer runs `termux-compat/install-egl-kopper.sh` automatically, installs the patched
   `libEGL` into the Arch rootfs, and writes `MESA_VK_WSI_DEBUG=sw` into `runtime.env`.

See section 8 and [TERMUX_NOCTALIA.md](TERMUX_NOCTALIA.md) for details, verification, and rollback.

### 4.5 2K displays

On 2K displays, enable window blur only with the optimized path and no more than two passes. The
mobile 2K defaults from `assets/config.conf` are `blur=1`, `blur_optimized=1`,
`blur_params_num_passes = 2`, `blur_params_radius = 4`; more passes or layer blur cause FPS drops on
Adreno 735 (see section 10).

If the session does not appear, check the Termux:X11 app and the launcher log at
`$PREFIX/tmp/termux-x11.log`.

## 5. Launcher and Environment

`mango-termux` is the installed copy of `run-mango.sh`. It:

- sets `PREFIX`, `TMPDIR`, `XDG_RUNTIME_DIR`, a native `SHELL`, and `TERMINAL`;
- exports native XKB defaults: `XKB_CONFIG_ROOT=$PREFIX/share/X11/xkb`, `XKB_DEFAULT_LAYOUT=us,ru`, `XKB_DEFAULT_OPTIONS=grp:win_space_toggle`, `XKB_DEFAULT_RULES=evdev`, and `XKB_DEFAULT_MODEL=pc105`;
- writes `$PREFIX/tmp/mango-session.env` for Noctalia children;
- removes stale `wayland-*` sockets and locks;
- starts or reuses Termux:X11;
- configures the stable Xwayland wrapper;
- selects the renderer and binary;
- runs `mango-integrate` unless skipped;
- reuses a running Mango instance through `MANGO_INSTANCE_SIGNATURE` unless `--restart` is used.

| Variable | Default | Purpose |
| --- | --- | --- |
| `MANGO_BACKEND` | `x11` | `x11`, `wayland`, or `headless` |
| `MANGO_X11_DISPLAY` | `$DISPLAY` or `:0` | Termux:X11 display |
| `MANGO_BIN` | auto | Override the Mango binary |
| `MANGO_TERMUX_RENDERER` | `turnip` | `turnip`, `ahb`, or `pixman` |
| `MANGO_TERMUX_GPU` | auto | Compatibility alias: `1`/`ahb`, `0`/pixman, `turnip`/`zink` |
| `MANGO_RESTART` | `0` | Stop a running Mango before starting |
| `MANGO_XWAYLAND_GLAMOR` | `0` | `1` opts into the DRI3/glamor Xwayland server |
| `MANGO_X11_INPUT_PREFS` | `touchMode:1` | Termux:X11 input preferences: trackpad mode keeps pointer input relative; empty skips |
| `WLR_XWAYLAND` | auto | Override the Xwayland binary |
| `XDG_RUNTIME_DIR` | `$PREFIX/tmp` | Wayland/X11 runtime directory |
| `NOCTALIA_ROOTFS` | auto | Rootfs used by the native Noctalia installer |
| `MESA_SHADER_CACHE_DIR` | `$HOME/.cache/mesa_shader_cache_noctalia` | Mesa shader cache directory used by `mango-noctalia` |
| `MESA_SHADER_CACHE_MAX_SIZE` | `268435456` (256 MB) | Maximum Mesa shader cache size in bytes |
| `MANGO_NO_DMABUF` | `0` | Boolean: `0/false/no/off` keeps `zwp_linux_dmabuf_v1`; truthy disables it |
| `WLR_SHM_8BIT_ONLY` | `1` | Restrict `wl_shm` to 8-bit `ARGB8888`/`XRGB8888` |
| `MESA_VK_WSI_DEBUG` | `sw` in Noctalia `runtime.env` | Mesa Vulkan WSI presentation override |

`run-mango.sh` always exports `MANGO_NO_DMABUF=0` and `WLR_SHM_8BIT_ONLY=1` for the compositor
session. Noctalia's `runtime.env` sets `MESA_VK_WSI_DEBUG=sw`; it affects only Noctalia and its
children, not the compositor.

`TERMINAL` and the `XKB_*` defaults are set automatically; override them only when necessary.

`mango-noctalia` exports `MESA_SHADER_CACHE_DIR` and `MESA_SHADER_CACHE_MAX_SIZE` for Noctalia children and unsets `MESA_SHADER_CACHE_DISABLE`, `MESA_GLSL_CACHE_DISABLE`, and `MESA_GLSL_VERSION_OVERRIDE` so the Mesa shader cache stays enabled in the Noctalia rootfs.

`noctalia` validates `WAYLAND_DISPLAY` and the Wayland socket before starting. It auto-detects a
single `wayland-*` socket when the variable is unset or stale, refuses a second GUI instance, and on
a non-zero exit prints the status plus the last lines of `$HOME/.cache/noctalia/noctalia.log`.
`noctalia --diagnose` prints the resolved socket, renderer, loader, rootfs, and native binary;
`NOCTALIA_VERBOSE=1` prints the same block before a normal launch.

```bash
MANGO_X11_DISPLAY=:1 mango-termux
MANGO_TERMUX_RENDERER=ahb mango-termux
MANGO_XWAYLAND_GLAMOR=1 mango-termux
WLR_XWAYLAND=/path/to/Xwayland mango-termux
mango-termux --restart -s foot
```

Extra arguments are passed to Mango itself.

## 6. Configuration

Mango searches for a config in this order:

1. `$HOME/.config/mango/config.conf`
2. `$HOME/.config/mango/config.toml`
3. `$PREFIX/etc/mango/config.conf`
4. `$PREFIX/etc/mango/config.toml`

`config.conf` and `config.toml` are alternative formats; `config.conf` is the installed default on Termux. Modular configs are supported with `source=./file.conf`; common split files are `binds.conf`, `env.conf`, `input.conf`, `mics.conf`, `monitors.conf`, `windows.conf`, `animations.conf`, `layouts.conf`, and `tags.conf`.

To change the resolution of the Termux:X11 output, add a `monitor_rule` line to
`$HOME/.config/mango/monitors.conf` (or `config.conf`). The nested X11 output is usually named
`X11-<number>`, so match it by regex:

```ini
monitor_rule=name:X11-.*,width:<value>,height:<value>,refresh:<value>,x:<value>,y:<value>,scale:<value>,custom:<value>
```

For example, a 2712x1220 output at 60 Hz with scale 1 and normal (non-custom) mode:

```ini
monitor_rule=name:X11-.*,width:2712,height:1220,refresh:60,x:0,y:0,scale:1,custom:0
```

Then reload with `Super+R` or restart the session with `mango-termux --restart`. `custom:1` asks for
a custom mode and is not supported by every output; if the screen goes black, set `custom:0`.

X11 applications with their own decorations (frameless CSD), including Electron/Chromium apps such
as Artcraft/WordCraft, are kept inside the usable area below the top bar. A fullscreen window cannot
be shrunk by a late `ConfigureRequest`, and a window that only claims fullscreen without covering
the monitor is not promoted above the bar. With `xwayland_ignore_scale=1` X11 buffers render 1:1 in
physical pixels (sharp, but a 960 px window stays 960 physical pixels);
`xwayland_ignore_scale=0` (the default) scales X11 windows with the monitor instead.

Reload the shipped default with `Super+R`. User configs may remap it. The mobile 2K profile enables window blur and floating-window shadows, but keeps full-screen layer blur and layer shadows disabled:

```ini
blur=1
blur_layer=0
blur_optimized=1
blur_params_num_passes = 2
blur_params_radius = 4
shadows = 1
layer_shadows = 0
shadow_only_floating = 1
shadows_size = 8
shadows_blur = 10
border_radius=12

layer_animations = 0
animation_duration_move = 300
animation_duration_open = 250
animation_duration_tag = 250
animation_duration_close = 250
```

Effects require the GPU path (`mango-termux`), not software `pixman`. The build script writes this profile only when `$HOME/.config/mango/config.conf` does not exist yet; existing configs are never overwritten, so apply these values manually and reload with `Super+R` (or restart the session with `mango-termux --restart`) if window animations still stutter. On 2K displays the shortened animation durations and `layer_animations = 0` reduce overdraw together with `blur_params_num_passes <= 2`.

Default keybindings from the shipped `assets/config.conf`:

- `Super+R` — reload config.
- `Super+M` — quit Mango.
- `Alt+Q` — close focused window.
- `Alt+Return` — launch `foot`.
- `Alt+Space` — launch `rofi -show drun`.
- `Super+Tab` — focus next window.
- `Alt+Tab` — toggle jump.
- `Alt+F` — toggle fullscreen.

User configs and `binds.conf` may override these defaults. Validate or migrate a config with:

```bash
mango -p
mango -p -c "$HOME/.config/mango/config.conf"
./termux-compat/fix-mango-config.sh --dry-run
./termux-compat/fix-mango-config.sh
```

`fix-mango-config.sh` accepts `-n`/`--dry-run`, `--no-validate`, an optional positional `CONFIG_DIR`, and `-h`/`--help`. It creates timestamped backups.

## 7. Rendering and GPU

Default `turnip` mode:

- Mango itself renders through Mesa Zink on Freedreno Vulkan/Turnip.
- Child clients get the native KGSL Mesa 27 environment, not global Zink.
- The private root is `$PREFIX/opt/mesa-kgsl` when `lib/dri/kgsl_dri.so` exists; otherwise stock `$PREFIX` is used if it has the KGSL driver.
- The launcher sets `LD_LIBRARY_PATH`, `LIBGL_DRIVERS_PATH`, `GBM_BACKENDS_PATH`, `MESA_LOADER_DRIVER_OVERRIDE=kgsl`, `GALLIUM_DRIVER=kgsl`, `__EGL_VENDOR_LIBRARY_FILENAMES`, `VK_DRIVER_FILES`, and `VK_ICD_FILENAMES` as applicable.
- If KGSL is missing, the launcher warns and clients may fall back to llvmpipe.

`ahb` mode uses `$PREFIX/lib/mango-termux/mango` with Android system EGL/GLES and AHardwareBuffer support. It has no DRI3 and uses the bundled private `libwlroots-0.20.so` and `libscenefx-0.5.so`. Select it with `MANGO_TERMUX_RENDERER=ahb` or `MANGO_TERMUX_GPU=1`.

`pixman` mode is software rendering with the normal Mesa binary; select it with `MANGO_TERMUX_RENDERER=pixman` or `MANGO_TERMUX_GPU=0`.

The private KGSL stack is installed by `termux-compat/install-freedreno-kgsl.sh`. It uses the pinned lfdevs release `freedreno-27.0.0-devel-20261025-r2`, verifies SHA-256, backs up an old tree as `mesa-kgsl.bak.<timestamp>`, and does not replace stock Termux Mesa.

AHB caveat: Termux:X11 presents through SHM copies, so AHB removes GPU and driver limits but does not eliminate the copy to the Android surface.

### 7.1 Noctalia graphics stack (Adreno / KGSL / Turnip / Zink)

Noctalia uses the Arch rootfs Mesa with Zink on Freedreno Vulkan (Turnip). On this Android device
`/dev/dri/renderD128` is not accessible, so Mesa's Wayland EGL cannot initialize the DRM path and
stock Mesa falls back to `swrast`, which presents through `wl_shm` and never shows Zink's image:
Noctalia becomes black or transparent.

- `termux-compat/install-egl-kopper.sh` installs a patched `libEGL` into the rootfs
  (`$NOCTALIA_ROOTFS/usr/lib/libEGL_mesa.so.0.0.0`, original backup
  `$NOCTALIA_ROOTFS/root/libEGL_mesa.so.0.0.0.orig`). The patch keeps `driver_name="zink"` and
  enables kopper in the Wayland swrast fallback, so Zink presents through Vulkan WSI.
- The installer also copies the patched lib to
  `$PREFIX/libexec/mango-termux/rootfs-libs/libEGL_mesa.so.0` and points
  `NOCTALIA_EGL_MANIFEST`/`__EGL_VENDOR_LIBRARY_FILENAMES` at the private manifest, so the glibc
  process never loads an unpatched rootfs or stock `libEGL_mesa`.
- The installer copies a **KGSL-capable** glibc `libvulkan_freedreno.so` and `libvulkan_lvp.so`
  into `rootfs-libs` and writes private `vulkan/icd.d` manifests. `VK_ICD_FILENAMES`/`VK_DRIVER_FILES`
  point there, never to `$PREFIX/share/vulkan/icd.d` (Bionic); `LIBGL_DRIVERS_PATH`/
  `GBM_BACKENDS_PATH` point to the private `rootfs-libs/dri`/`rootfs-libs/gbm`.
- Driver selection on `/dev/kgsl-3d0`: prefer
  `$PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_freedreno.so`, then the rootfs driver, then build one
  with `termux-compat/build-arch-turnip.sh` (`-Dfreedreno-kmds=msm,kgsl`,
  `NOCTALIA_SKIP_KGSL_BUILD=1` skips). A DRM-only rootfs Turnip is never used silently on a KGSL
  device; the selected file is copied over any symlink, `RPATH`/`RUNPATH` is patched with
  `env -u LD_LIBRARY_PATH patchelf`, and the private ICD is rewritten to the copy.
- If no KGSL-capable Turnip exists, the wrapper selects the private `lvp_icd` with
  `LIBGL_ALWAYS_SOFTWARE=1` and a loud warning; `NOCTALIA_HWA=0`, `NOCTALIA_KGSL=1`, and
  `NOCTALIA_DRIVER_KGSL=0` expose the degradation. The installer best-effort installs
  `vulkan-swrast` in the rootfs (`NOCTALIA_SKIP_ROOTFS_PACKAGES=1` skips it). On an EGL failure it
  prints the private libEGL, manifest, ICD JSON/target `.so`, and repair commands;
  `NOCTALIA_EGL_DEBUG=1` adds Mesa EGL debug.
- Termux packages are installed automatically: `apt update`, `x11-repo`/`tur-repo`, then `mesa`,
  `mesa-vulkan-icd-freedreno`, `mesa-vulkan-icd-swrast`, and `vulkan-tools`
  (`NOCTALIA_SKIP_DEPS=1` skips). `mesa-zink` is skipped by default because it conflicts with `mesa`
  and points `zink_dri.so` at `kms_swrast`; force it with `NOCTALIA_USE_MESA_ZINK=1` only where it
  does not replace `mesa`. The rootfs gets
  `pacman -Sy --noconfirm --needed mesa vulkan-freedreno vulkan-swrast vulkan-tools` plus
  `mesa-utils` (`NOCTALIA_SKIP_ROOTFS_PACKAGES=1` skips).
- Kopper's native Vulkan WSI path crashes on KGSL Turnip (`SIGBUS` in
  `vkCreateWaylandSurfaceKHR`/`vkCreateSwapchainKHR`). `MESA_VK_WSI_DEBUG=sw` selects Mesa's software
  WSI *presentation* path: rendering stays on Zink/Turnip on the GPU, and only the final image is
  copied to `wl_shm`. It does not enable `llvmpipe`/`softpipe`.
- `runtime.env` sets `MESA_LOADER_DRIVER_OVERRIDE=zink`, `GALLIUM_DRIVER=zink`,
  `TU_DEBUG=noconform` on Adreno 6xx/5xx/4xx and `TU_DEBUG=noconform,sysmem` on Adreno 7xx,
  `MESA_VK_WSI_PRESENT_MODE=fifo` (`NOCTALIA_PRESENT_MODE=mailbox` overrides), `LIBGL_ALWAYS_SOFTWARE=0`,
  and `MESA_VK_WSI_DEBUG=sw`. `NOCTALIA_TU_DEBUG` overrides `TU_DEBUG`.
- On Adreno 4xx/5xx/6xx (including Adreno 610) the installer writes
  `~/.config/mango/low-end-gpu.conf` with `blur=0`, `blur_layer=0`, `blur_optimized=1`, and a single
  blur pass, then appends `source_optional=./low-end-gpu.conf` to `config.conf`
  (`NOCTALIA_SKIP_GPU_TUNING=1` opts out; `NOCTALIA_GPU_MODEL=Adreno610` forces the low-end path).
- `mango-gpu-probe` prints the GPU model, KGSL state, ICD target, KGSL support, Mesa variables, and
  the real `GL_RENDERER`; `mango-gpu-probe --check` exits nonzero when KGSL is present but the
  renderer is software. `noctalia --diagnose` works without a running compositor and runs the probe.
- The compositor itself uses the native bionic KGSL stack; `MANGO_NO_DMABUF=0` and
  `WLR_SHM_8BIT_ONLY=1` are compositor-session variables, not Noctalia variables.
- The custom `wlroots-termux` fork is required for a stable output swapchain; see section 8.

The prebuilt `libEGL` links against the exact rootfs Mesa `libgallium-*`. If a rootfs Mesa update
changes that soname, the installer reports a version mismatch; rebuild
`termux-compat/prebuilt/libEGL_mesa_kopper.prebuilt` or pin the matching rootfs Mesa.

Rendering performance:

- Optimized blur (`blur_optimized=1`) caches the wallpaper texture and re-renders it only on partial damage. Window open animations keep blur strength constant (`wlr_scene_blur_set_strength(c->blur, 1.0f)`) and fade with alpha only, so the optimized blur is not invalidated per frame.
- Each blur `fx_framebuffer` holds a persistent `wlr_texture` cache; textures are destroyed only when the buffer changes or the framebuffer is freed, removing `wlr_texture_destroy`/`fx_texture_from_buffer` from the hot path.
- Pointer lock in nested X11 (commits `37fa059`, `95fd8d4`) confirms pointer warp before recentering the host pointer and stops camera spin in locked-pointer games.

Xwayland:

- The default wrapper is `$PREFIX/tmp/mango-xwayland`. It sets `XWAYLAND_NO_GLAMOR=1` and `LIBGL_DRI3_DISABLE=1`, then execs `Xwayland +iglx -shm`.
- `MANGO_XWAYLAND_GLAMOR=1` opts into DRI3/glamor and clears those limits.
- `WLR_XWAYLAND` overrides the real server.
- X11 apps usually see `DISPLAY=:1`; the outer Termux:X11 root is `:0`.

## 8. Native Noctalia

Noctalia is optional. MangoWM is installed and works on its own (section 3); skip this section unless
you want the Noctalia shell. MangoWM alone works on the stock Termux `wlroots` and does not need the
patched `libEGL`.

Install MangoWM first and verify that `mango-termux` opens a desktop. Then install the custom
[wlroots-termux](https://github.com/OceanSt0ne/wlroots-termux) fork:

```bash
git clone https://github.com/OceanSt0ne/wlroots-termux.git ~/wlroots-termux
cd ~/wlroots-termux
./build-termux.sh
```

`build-termux.sh` runs `meson setup`, `ninja`, and `ninja install`; it temporarily handles the
Android permission issue on `/data/data/com.termux/files/lib`.

The fork raises `WLR_SWAPCHAIN_CAP` from 4 to 8, releases X11 buffers immediately when DRI3 is
unavailable, restricts `wl_shm` to 8-bit formats, and widens the Xwayland display range. Stock
wlroots is enough for MangoWM alone; roll back with `apt install --reinstall wlroots`.

Then run the Noctalia installer:

```bash
./install-noctalia-termux.sh
mango-termux --restart
```

The installer also runs `termux-compat/install-egl-kopper.sh`, which installs the patched prebuilt
`libEGL` (`termux-compat/prebuilt/libEGL_mesa_kopper.prebuilt`, source patch
`termux-compat/patches/mesa-wayland-kopper-zink.patch`), and writes `MESA_VK_WSI_DEBUG=sw` into
`runtime.env`. To restore the original rootfs `libEGL`, copy
`$NOCTALIA_ROOTFS/root/libEGL_mesa.so.0.0.0.orig` back to
`$NOCTALIA_ROOTFS/usr/lib/libEGL_mesa.so.0.0.0`.

Noctalia 5.6.x runs natively in Termux with the Termux glibc loader. The Arch rootfs supplies the Noctalia binary, runtime libraries, and assets. Noctalia 5.6 is not a Qt/QML application; PRoot is used only for optional rootfs bootstrap and package setup, never at runtime.

Rootfs discovery order:

1. `--rootfs PATH`
2. `NOCTALIA_ROOTFS`
3. `$PREFIX/var/lib/proot-distro/installed-rootfs/*`
4. `$PREFIX/var/lib/proot-distro/containers/*/rootfs`

The installer requires `glibc-runner` and exits with a `glibc-repo`/`glibc-runner` installation hint when the system loader is missing. It bootstraps the `menci/archlinuxarm` image and Noctalia when no usable rootfs exists (network required); `--no-bootstrap` makes that an error. It:

- builds a private runtime under `$PREFIX/libexec/mango-termux`;
- copies required rootfs libraries into `rootfs-libs`;
- checks `$PREFIX/glibc/lib/ld-linux-aarch64.so.1` (from `glibc-runner`) and copies it into
  `$PREFIX/libexec/mango-termux/termux-glibc-libs/`; the check uses the system copy, so a fresh
  install works before the private directory exists;
- creates a patched fallback cache with `patchelf` when possible;
- writes `runtime.env`;
- installs the patched rootfs `libEGL` via `termux-compat/install-egl-kopper.sh` and writes
  `MESA_VK_WSI_DEBUG=sw` into `runtime.env`;
- links `$ROOTFS/usr/share/noctalia/assets` to `$PREFIX/glibc/lib/assets`, `$PREFIX/glibc/share/noctalia/assets`, and the private runtime equivalents; Noctalia 5.6 resolves its bundle relative to the loader, so these links are required;
- creates `mics.conf` with `exec=sh -c 'sleep 0.2 && exec noctalia'`, ensures `config.conf` contains
  `source=./mics.conf`, and sets `env=TERMINAL,noctalia-terminal` in `env.conf`; this is idempotent
  and also repairs pre-existing configs;
- installs the `noctalia` and `mango-noctalia` launchers;
- installs `noctalia-exec` and `noctalia-terminal`;
- clears foreign IM/XKB variables and restores native XKB paths for children.

Before rebuilding the private runtime, the installer auto-installs the Termux HWA packages (`mesa`,
`mesa-vulkan-icd-freedreno`, `mesa-vulkan-icd-swrast`, `vulkan-tools`) and the rootfs packages
(`mesa`, `vulkan-freedreno`, `vulkan-swrast`, `vulkan-tools`, `mesa-utils`). On `/dev/kgsl-3d0` it
selects a KGSL-capable glibc Turnip, copies it over any symlink, and patches its RPATH. If neither the
native nor rootfs driver supports KGSL, it builds one with `termux-compat/build-arch-turnip.sh`
(`NOCTALIA_SKIP_KGSL_BUILD=1` skips). If no KGSL Turnip can be produced, it falls back to the private
`lvp_icd` with a loud warning. It also installs and verifies the patched `libEGL` marker
(`mango-egl-kopper`).

```bash
./install-noctalia-termux.sh
./install-noctalia-termux.sh --rootfs /path/to/rootfs
./install-noctalia-termux.sh --check
./install-noctalia-termux.sh --force --no-integrate
```

Installer flags: `--rootfs PATH`, `--force`, `--check`, `--no-integrate`, `--bootstrap-rootfs`, `--no-bootstrap`, `--quiet`, and `-h`/`--help`. `--check` is read-only and also verifies the asset links and the `mics.conf` autostart source; `--force` rebuilds the private runtime.

`noctalia-exec` rebuilds a clean native Termux child environment. It keeps the Wayland/X11 socket, D-Bus, XDG runtime, cursor, and KGSL/Turnip overrides; drops rootfs EGL/Mesa paths and inherited `GTK_IM_MODULE`, `QT_IM_MODULE`, `SDL_IM_MODULE`, `GLFW_IM_MODULE`, `XMODIFIERS`, `INPUT_METHOD`, and `XKB_*`; and resolves `TERMINAL` to an installed terminal.

`noctalia-terminal` is used because Noctalia `runInTerminal` calls `$TERMINAL` directly. It routes through `noctalia-exec` and prefers Wayland-native `foot`, then `kitty`, then `ghostty`. Install `foot` for the default path.

Noctalia settings for this port:

- `launch_apps_custom_command = "noctalia-exec $CMD"`;
- `reserve_space = true` for the top and bottom bars so client titlebars are not drawn underneath them;
- overlay launchers may take keyboard focus; top and bottom layer bars must not steal focus from clients;
- no `noctalia msg` keybindings are installed by default; add optional bindings in `config.conf` or a sourced `binds.conf` if desired.

The `mango-noctalia` launcher keeps the Mesa shader cache enabled for Noctalia and its children: it exports `MESA_SHADER_CACHE_DIR=$HOME/.cache/mesa_shader_cache_noctalia` and `MESA_SHADER_CACHE_MAX_SIZE=268435456` (256 MB), and unsets `MESA_SHADER_CACHE_DISABLE`, `MESA_GLSL_CACHE_DISABLE`, and `MESA_GLSL_VERSION_OVERRIDE`.

The graphics stack is described in section 7.1: the patched `libEGL` keeps Zink/kopper, and
`MESA_VK_WSI_DEBUG=sw` avoids the KGSL Turnip WSI `SIGBUS` while keeping GPU rendering. Verify with
`grep -a 'zink Vulkan' "$PREFIX/tmp/mango-session.log"`; there must be no `llvmpipe`. The launcher
prints `Waiting for Termux:X11 to resize to full screen ...` while the Android app resizes the
output; wait a few seconds, and if it never finishes, bring Termux:X11 to full screen and run
`mango-termux --restart`.

After changes, run `mango-integrate --check` and `mango-termux --restart`.

## 9. Integrations and Helper Scripts

`mango-integrate` is idempotent and normally runs from the build or launcher. It restores terminal desktop entries, patches Firefox entries and the launcher, maintains native Noctalia launchers and `env.conf` (`TERMINAL=noctalia-terminal`), ensures `mics.conf` is sourced from `config.conf`, and creates safe shell defaults. Backups end in `.mango-bak`.

Flags: `--quiet`, `--check`, `--no-firefox`, `--no-terminals`, and `-h`/`--help`.

Helper scripts:

- `termux-compat/install-freedreno-kgsl.sh` — private Mesa 27 KGSL stack.
- `termux-compat/install-firefox-webgl.sh` — Firefox WebGL wrapper; supports `--check`; can be skipped with `MANGO_SKIP_FIREFOX_FIX=1`.
- `termux-compat/install-benchmark-fixes.sh` — native glmark2 wrappers and glibc vkmark/assimp/Turnip fixes.
- `termux-compat/build-arch-turnip.sh` — builds a KGSL-capable Turnip inside the Arch rootfs
  (`-Dfreedreno-kmds=msm,kgsl`); the installer runs it automatically when `/dev/kgsl-3d0` is present
  and no KGSL driver exists. Also used for vkmark.
- `termux-compat/gpu-probe` — read-only GPU/ICD/renderer probe, installed as `mango-gpu-probe`;
  `--check` exits nonzero when KGSL is present but the renderer is software.
- `termux-compat/fix-mango-config.sh` — config key migration.
- `termux-compat/install-egl-kopper.sh` — installs the patched rootfs `libEGL` for Noctalia
  (kopper/Zink presentation); idempotent, supports `--force`.
- `termux-compat/prebuilt/libEGL_mesa_kopper.prebuilt` — prebuilt patched `libEGL`.
- `termux-compat/patches/mesa-wayland-kopper-zink.patch` — source patch for the `libEGL` change.
- `termux-compat/scenefx-termux.patch` — bundled scenefx AHB/Termux patch.
- `termux-compat/mango-*`, `termux-compat/noctalia-*` — installed launchers and helpers.

```bash
mango-integrate
mango-integrate --check
mango-integrate --no-firefox --quiet
./termux-compat/install-egl-kopper.sh "$NOCTALIA_ROOTFS"
mango-gpu-probe --check
apt install glmark2 libjpeg-turbo patchelf binutils
./termux-compat/install-benchmark-fixes.sh
./termux-compat/build-arch-turnip.sh
glmark2
glmark2-es2
grun --shell vkmark
```

The benchmark group is optional. `build-arch-turnip.sh` also runs automatically from the installer when KGSL needs a driver, and `install-benchmark-fixes.sh` is not required for normal sessions.

## 10. Troubleshooting

```bash
echo "DISPLAY=$DISPLAY WAYLAND_DISPLAY=$WAYLAND_DISPLAY"
mango -v
mango-termux --restart -d
glxinfo -B 2>/dev/null | grep -E 'OpenGL renderer|OpenGL version'
vulkaninfo --summary 2>/dev/null | grep -E 'deviceName|driverName'
```

Common issues:

- `gbm.h` missing: `apt install mesa-dev`.
- Termux:X11 not reachable: open the app, run `mango-x11-check`, and read `$PREFIX/tmp/termux-x11.log`.
- llvmpipe or no effects: install the KGSL stack, verify `$PREFIX/opt/mesa-kgsl/lib/dri/kgsl_dri.so`, then run `mango-termux --restart`.
- Noctalia is black or transparent: verify the custom wlroots-termux, the patched `libEGL` marker
  (`grep -aq mango-egl-kopper "$NOCTALIA_ROOTFS/usr/lib/libEGL_mesa.so.0.0.0"`), and
  `MESA_VK_WSI_DEBUG=sw` in `runtime.env`; then run `mango-termux --restart`. A `swrast`/`llvmpipe`
  renderer in `$PREFIX/tmp/mango-session.log` means the patched EGL or Zink environment was not applied.
- `No free output buffer slot` with a large wallpaper: install the custom wlroots-termux (cap 8) and
  use a static wallpaper scaled to the output.
- `Waiting for Termux:X11 to resize to full screen ...` does not finish: bring the Termux:X11 app to
  full screen and run `mango-termux --restart`.
- Rollback Noctalia graphics changes: `apt install --reinstall wlroots`; restore the rootfs `libEGL`
  from `$NOCTALIA_ROOTFS/root/libEGL_mesa.so.0.0.0.orig` if needed. MangoWM alone needs neither.
- FPS drop when opening windows: blur re-renders at high pass counts. Use the mobile 2K default `blur=1 blur_optimized=1 blur_params_num_passes=2` (`blur_params_radius = 4`), or disable blur entirely with `blur=0` / `blur_layer=0` and reload with `Super+R`.
- Nested Xwayland dies or an X11 GL client aborts: keep `MANGO_XWAYLAND_GLAMOR=0` (default) and do not force glamor.
- 3D games with a locked cursor (Minecraft/LWJGL/GLFW) spin, snap to ±90°, or stop rotating at the screen edge: keep Termux:X11 in trackpad mode with `MANGO_X11_INPUT_PREFS=touchMode:1` (the default) and restart with `mango-termux --restart`. While the cursor is locked, MangoWM recenters the host pointer automatically, so rotation is unlimited. `touchMode` values 2 and 3 send absolute touch coordinates and break pointer lock. Inspect or override the live values with `termux-x11-preference list` and `termux-x11-preference touchMode:1`. Pointer-warp confirmation before recentering (`37fa059`) and the pointer-lock camera-spin fix on nested X11 (`95fd8d4`) are included in this port.
- An X11 app opens on the outer `:0`: make sure it inherits `DISPLAY=:1` from the Mango session, and rebuild with Xwayland enabled.
- Firefox WebGL fails: run `mango-integrate`, then `termux-compat/install-firefox-webgl.sh`, and restart the session.
- Noctalia has no rootfs: use `--bootstrap-rootfs` or `--rootfs`; validate with `--check`; `patchelf` is needed for the fallback binary.
- `FAIL: Termux loader missing` or `Termux glibc loader not found`: install the loader with
  `apt install glibc-repo && apt update && apt install glibc-runner`, then rerun the installer. If
  `glibc-runner` is already installed but the error persists, update this repository: the installer
  checks `$PREFIX/glibc/lib/ld-linux-aarch64.so.1` first and copies it to
  `$PREFIX/libexec/mango-termux/termux-glibc-libs/`.
- `rootfs Turnip has no KGSL support` or `private Turnip lacks KGSL support`: run
  `termux-compat/build-arch-turnip.sh` (it builds Turnip with `/dev/kgsl-3d0` support); the installer
  normally does this automatically unless `NOCTALIA_SKIP_KGSL_BUILD=1`. Verify with
  `strings "$PREFIX/libexec/mango-termux/rootfs-libs/libvulkan_freedreno.so" | grep kgsl`, then rerun
  the installer. Otherwise Noctalia may be black or use `llvmpipe`.
- `graphics stack is incomplete`: install Termux Mesa/Turnip with
  `apt install x11-repo tur-repo && apt update && apt install mesa mesa-vulkan-icd-freedreno mesa-vulkan-icd-swrast mesa-zink vulkan-tools`
  (the installer skips `mesa-zink` when it would replace `mesa`), and Mesa in the rootfs with
  `proot-distro login archlinuxarm -- pacman -S mesa vulkan-freedreno vulkan-swrast vulkan-tools`.
- `warning: /dev/kgsl-3d0 is present but HWA is not active` or `HWA: software rendering`: run
  `mango-gpu-probe --check`, fix the KGSL Turnip, then rerun
  `./install-noctalia-termux.sh --force --no-integrate`.
- `fatal: could not locate library assets`: rerun `./install-noctalia-termux.sh`; verify that `$PREFIX/glibc/lib/assets` and `$PREFIX/glibc/share/noctalia/assets` point to `$ROOTFS/usr/share/noctalia/assets`. Noctalia 5.6 ignores `NOCTALIA_ASSETS_DIR` for this lookup.
- `fatal: eglInitialize failed` or `eglGetDisplay failed`: the wrapper prints the private libEGL,
  EGL manifest, Vulkan ICD JSON/target `.so`, and repair commands. Verify that `NOCTALIA_EGL_LIB`
  contains `mango-egl-kopper`, then rerun `./install-noctalia-termux.sh --force --no-integrate`.
  If `VK_ICD_FILENAMES` points under `$PREFIX/share/vulkan/icd.d`, it is a Bionic manifest; the
  wrapper rejects it and falls back to the private glibc ICD. Without a Turnip ICD the wrapper uses
  the private `lvp_icd` with a software fallback warning.
- `noctalia` prints nothing and exits or hangs: Noctalia logs to `$HOME/.cache/noctalia/noctalia.log`.
  Run `noctalia --diagnose` and check the log. The wrapper prints an error plus the log tail on a
  non-zero exit; "another instance is already running" means use `noctalia msg ...` or restart the
  session.
- `error: Wayland socket not found`: start `mango-termux`, or use a socket from
  `ls "$PREFIX/tmp"/wayland-*` via `WAYLAND_DISPLAY=... noctalia`.
- Noctalia does not autostart: the installer or `mango-integrate` must leave one `exec=... noctalia`
  line in `mics.conf`, `source=./mics.conf` in `config.conf`, and `env=TERMINAL,noctalia-terminal` in
  `env.conf`; `--check` reports a missing source. Rerun either tool; both repair existing configs.
- No `noctalia msg` keybindings work: they are not installed by default. Add optional bindings manually if wanted.
- `--check` warnings for `libdisplay-info.so.2` or `libvulkan_freedreno.so` are non-fatal: Noctalia uses EGL, and `noctalia-exec` supplies native Vulkan to children.
- Desktop application shortcuts or IME are broken: launch through `noctalia-exec`, keep the native `XKB_CONFIG_ROOT`, and do not inherit rootfs IM variables.
- `vkmark` shows thousands of FPS: that is GPU submission throughput, not Termux:X11 refresh; judge smoothness visually.

Rebuild and restart with `./build-termux.sh && mango-termux --restart`.

## 11. Documentation

- [README.md](README.md) / [README_ru.md](README_ru.md) — current bilingual overview.
- [TERMUX_NOCTALIA.md](TERMUX_NOCTALIA.md) / [TERMUX_NOCTALIA_ru.md](TERMUX_NOCTALIA_ru.md) — detailed native Noctalia setup, runtime, verification, and troubleshooting guide; the installer remains canonical.
- [docs/](docs/index.md) — upstream MangoWM configuration documentation: bindings, configuration, visuals, window management, and patches.
- [wlroots-termux](https://github.com/OceanSt0ne/wlroots-termux) — the fork required by Noctalia;
  MangoWM alone works on stock Termux `wlroots`.
- Upstream project: [mangowm/mango](https://github.com/mangowm/mango)
- License: see [LICENSE](LICENSE).
