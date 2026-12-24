[English](README.md) | [Русский](README_ru.md)

# Mango Wayland Compositor for Termux

> Native Termux/Android port of [mango](https://github.com/mangowm/mango) 0.19.11, running inside Termux:X11 without PRoot. Qualcomm Adreno only.
> The session uses a private KGSL Mesa stack (Turnip + Zink on Adreno); back up your data before installing.

## Table of Contents

- [1. Overview](#1-overview)
- [2. Install](#2-install)
- [3. Launch and Update](#3-launch-and-update)
- [4. Rendering and GPU](#4-rendering-and-gpu)
- [5. Native Noctalia](#5-native-noctalia)
- [6. Configuration](#6-configuration)
- [7. Troubleshooting](#7-troubleshooting)
- [8. Showcase](#8-showcase)
- [9. Documentation](#9-documentation)
- [10. Contributors](#10-contributors)

## 1. Overview

Mango is a Wayland compositor. This repository is its native Termux/Android port, based on wlroots 0.20. It is a regular Termux program, not a PRoot wrapper.

Architecture:

- Termux:X11 owns the Android surface and display.
- Mango is an X11 client of Termux:X11, uses the wlroots X11 backend, and creates a nested Wayland session.
- The default compositor path is Mesa Zink on Freedreno Vulkan (Turnip).
- Session clients use the private Freedreno/KGSL Mesa stack.
- Alternative paths are Android EGL/AHardwareBuffer (`ahb`) and software rendering (`pixman`).
- Nested Xwayland is provided for X11 applications.

The port tracks upstream MangoWM 0.19.11. New upstream features are included,
notably the **Workspace Overview** (`toggleworkspaceoverview`), which renders
each tag as an offscreen workspace preview and lets you drag windows between
workspaces.

Limitations:

- Adreno (Freedreno / Turnip + Zink) is supported; MediaTek, Exynos, Tensor and other SoCs are unsupported. Mali (Panfrost) support is in development (soon).
- Termux:X11 has no DRI3, so AHB frames are copied through SHM.
- On devices with `/dev/kgsl-3d0`, the default Xwayland server is a patched Bionic build with glamor, DRI3/Present/GLX and KGSL GBM/EGL. Without `/dev/kgsl-3d0`, or with `MANGO_XWAYLAND_GLAMOR=0`, the stable no-glamor fallback with direct GLX/DRI3 disabled is used.

## 2. Install

```bash
apt update && apt install git -y
git clone https://github.com/OceanSt0ne/mango-termux.git
cd mango-termux
bash setup.sh
```

`setup.sh` is a single interactive installer. It:

1. Installs the Termux build dependencies automatically (`apt update`, `x11-repo`/`tur-repo`, then the build packages).
2. Lets you pick the X11 server (`termux-x11` or `termux-x11-extra` when installed), whether to install the Noctalia shell, whether to install desktop integrations, and the graphics driver (`freedreno` for Adreno/Turnip+Zink; `panfrost` is planned but not yet available).
3. Builds and installs MangoWM, builds the patched KGSL glamor/DRI3 Xwayland when `/dev/kgsl-3d0` exists, optionally installs Noctalia, applies integrations, and saves a profile to `$PREFIX/etc/mango-termux/setup.conf`.
4. Removes the legacy per-tool commands (`mango-integrate`, `mango-firefox`, `mango-noctalia`, `mango-gpu-run`, …); `mango-termux` is the only launcher you need.

Run it from Termux. Use `bash setup.sh --yes` for a non-interactive install with defaults, or `bash setup.sh --no-deps` to skip package installation.

### Audio: cava and mpd

`mango-termux` starts or reuses a single PulseAudio instance for the session, and exports and persists `PULSE_SERVER` and `PULSE_RUNTIME_PATH` so that every audio client shares one server.

To wire `cava` to `mpd`, run:

```bash
bash termux-compat/setup-cava-mpd.sh
```

The idempotent script writes an `mpd` FIFO output to `~/.config/mpd/mpd.conf` (`$PREFIX/tmp/mpd.fifo`), sets `cava` to `method = fifo` in `~/.config/cava/config`, and writes a PulseAudio fallback to `~/.config/cava/config.pulse` (`method = pulse`, `source = auto`). It also installs the `cava-mango` wrapper, which uses the FIFO when it exists and otherwise falls back to the Pulse monitor. Rerun it after changing the `mpd` or `cava` config; it is safe to run repeatedly.

## 3. Launch and Update

Start the session:

```bash
mango-termux
```

Open the Termux:X11 app first. To restart a running session:

```bash
mango-termux --restart
```

To update to the latest version and rebuild:

```bash
bash update.sh
```

`update.sh` pulls from `origin/main`, rebuilds MangoWM with Meson/Ninja, reinstalls the `mango-termux` launcher, refreshes the patched KGSL Xwayland when `/dev/kgsl-3d0` exists, and reapplies the saved setup profile (Noctalia and integrations if they were installed).

Use `mango-termux --gpu-probe [--check]` to inspect the detected GPU, ICD and real GL renderer.

## 4. Rendering and GPU

On devices with `/dev/kgsl-3d0` (Adreno), the installer configures hardware rendering:

- `freedreno` (Turnip + Zink) is the driver; `TU_DEBUG` is set per GPU generation (`noconform` for Adreno 6xx/5xx/4xx, `noconform,sysmem` for Adreno 7xx) and `MESA_VK_WSI_PRESENT_MODE=fifo`.
- The private glibc Vulkan ICD is pinned to `$PREFIX/libexec/mango-termux/vulkan/icd.d/freedreno_icd.aarch64.json`; Bionic `$PREFIX/share/vulkan/icd.d` is never used by the glibc stack.
- On Adreno 4xx/5xx/6xx (including Adreno 610) the installer writes `~/.config/mango/low-end-gpu.conf` with blur disabled/lowered and sources it after `windows.conf`.
- If a KGSL-capable Turnip is unavailable, the installer falls back to the private `lvp_icd` with a loud warning (`NOCTALIA_HWA=0`); Noctalia still starts.

Verify hardware rendering:

```bash
mango-termux --gpu-probe --check
grep -a 'zink Vulkan' "$PREFIX/tmp/mango-session.log" | tail -1
grep -a 'llvmpipe' "$PREFIX/tmp/mango-session.log" || echo "no llvmpipe"
```

A line with `zink Vulkan ... Turnip` is expected; `llvmpipe` must not appear on the normal Adreno path.

### 3D, Xwayland, and hardware-accelerated X11 (Godot, Blender, Steam)

When `/dev/kgsl-3d0` exists, `setup.sh`, `update.sh`, and session start build and use the patched Bionic Xwayland (`termux-compat/build-xwayland-kgsl.sh`, installed to `$PREFIX/opt/xwayland-kgsl/bin/{Xwayland,Xwayland.real}`). It enables glamor with the KGSL GBM/EGL path on Bionic Mesa 27 (Zink/Turnip). The Xwayland server itself exposes DRI3, Present, and GLX, and `/dev/kgsl-3d0` is reached through `DRI3Open`. X11 applications that query X11/GLX/DRI3 (for example Extreme Tux Racer) therefore get hardware acceleration automatically, without per-app flag wrappers or manual patches. Steam's own installed launcher still explicitly passes `-cef-disable-gpu`/`--disable-gpu` and pins `GALLIUM_DRIVER=llvmpipe`/SwiftShader for its UI; that launch configuration is intentionally left untouched, while Steam's Proton/Vulkan games use Turnip directly. `mango-termux` auto-enables this KGSL glamor Xwayland by default when `/dev/kgsl-3d0` and the wrapper exist.

Rollback: `MANGO_XWAYLAND_GLAMOR=0 mango-termux --restart` restores the stock no-glamor Xwayland (`XWAYLAND_NO_GLAMOR=1`, `+iglx -shm` wrapper, `LIBGL_DRI3_DISABLE=1`) for troubleshooting. `MANGO_XWAYLAND_GLAMOR=1` explicitly selects the glamor/DRI3 server. With the stock fallback there is no DRI3 and direct GLX is off, so Godot can run as a native Wayland client on Zink and Blender stays on X11 with Vulkan; both remain managed clients and the Xwayland PID stays stable.

Do not enable indirect GLX (`LIBGL_ALWAYS_INDIRECT=1`/`MESA_GLX_FORCE_INDIRECT=1`). In testing it reproduced the disconnect and killed Xwayland with `X connection to :1 broken`.

The compositor's private KGSL/Zink Mesa stack (`MESA_LOADER_DRIVER_OVERRIDE=kgsl`, `GALLIUM_DRIVER=kgsl`, `LD_LIBRARY_PATH`, `LIBGL_DRIVERS_PATH`, `GBM_BACKENDS_PATH` under `$PREFIX/opt/mesa-kgsl`, and `__EGL_VENDOR_LIBRARY_FILENAMES`) stays scoped to the compositor and is not written to `$PREFIX/tmp/mango-session.env`, and Noctalia's glibc rootfs is isolated from the native Bionic Vulkan ICD. When `/dev/kgsl-3d0` exists, the unified client HWA environment from `termux-compat/client-env.sh` (installed to `$PREFIX/libexec/mango-termux/client-env.sh`) is active by default. It exports `GALLIUM_DRIVER=zink`, `MESA_LOADER_DRIVER_OVERRIDE=zink`, `TU_DEBUG=noconform`, `LIBGL_DRI3_DISABLE=1`, `MESA_GL_VERSION_OVERRIDE=4.5`, `MESA_GLSL_VERSION_OVERRIDE=450`, `LIBGL_ALWAYS_SOFTWARE=0`, `LIBGL_DRIVERS_PATH=$PREFIX/lib/dri`, `LD_LIBRARY_PATH=$XDG_RUNTIME_DIR/mango-wlcompat` (versioned Wayland soname symlinks), `MESA_VK_WSI_DEBUG=sw` (software WSI for X11 Vulkan presentation only), and the Bionic Turnip `VK_DRIVER_FILES`/`VK_ICD_FILENAMES=$PREFIX/share/vulkan/icd.d/freedreno_icd.aarch64.json`; llvmpipe is never selected. Set `MANGO_CLIENT_TU_DEBUG` to override `TU_DEBUG` for clients.

With the patched Xwayland, X11 GLX/DRI3 works without wrappers. `termux-compat/setup-hwa-wrappers.sh` still generates persistent wrappers in `$PREFIX/libexec/mango-termux/hwa-bin` during setup, update, and session start for native Wayland selection and backend flags. That directory is prepended to `PATH` for terminal and Noctalia menu launches without overwriting system packages in `$PREFIX/bin`; wrappers are generated only for installed binaries, user flags are preserved, no manual patches or flags are needed, and user configs under `~/.config` are untouched:

- `godot`/`godot4`: adds `--rendering-driver vulkan` and, when a Wayland socket exists, the Wayland display driver, unless the user passed an explicit `--rendering-driver`/`--display-driver` or `--headless`.
- `blender`/`blender-5.2` (with a `blender` alias when only `blender-5.2` is installed): hardware GPU path safe on Xwayland (existing backend-flag logic) with the full Zink/OpenGL 4.5 environment.
- `zen-browser`/`firefox`: `MOZ_ENABLE_WAYLAND=1`, `MOZ_WEBRENDER=1`, `GDK_DEBUG=gl-no-dmabuf`.

Noctalia launches and its terminal get the same `PATH` through `noctalia-exec`, which honors the zink pin and does not re-apply KGSL.

Godot's Wayland backend resolves `libwayland-client.so.0` and `libwayland-cursor.so.0` through the versioned symlinks in `$XDG_RUNTIME_DIR/mango-wlcompat` (Termux ships unversioned `.so` files, and the glibc rootfs copies are incompatible with bionic). This `blender-5.2` build only initializes the X11 GHOST backend, so it stays on X11 and uses Turnip Vulkan; `env -u DISPLAY` does not give it Wayland.

For X11 Vulkan, clients still default to the software WSI: the session env sets `MESA_VK_WSI_DEBUG=sw`, and `MANGO_XWAYLAND_SOFTWARE_WSI=1` also exports it at session start. DRI3/GLX is hardware-accelerated through the patched Xwayland, while this WSI default remains for X11 Vulkan stability unless tested otherwise; it improves stability but costs performance.

## 5. Native Noctalia

Noctalia is optional. MangoWM works on its own; install Noctalia only if you want the shell.

During setup, answer "Yes" to Noctalia at Step 2. The installer then:

- installs the Arch rootfs (bootstraps `menci/archlinuxarm` when none is found) and the Noctalia package;
- installs the patched Mesa `libEGL` (kopper/Zink presentation) into the rootfs and the private runtime;
- selects a KGSL-capable Turnip (building one with `termux-compat/build-arch-turnip.sh` when needed);
- writes `runtime.env`, creates the `noctalia` launcher, and configures autostart (`mics.conf` sourced from `config.conf`, `TERMINAL=noctalia-terminal`).

Start Noctalia inside a running MangoWM session (it autostarts) or with `noctalia`. Diagnose without a compositor using `noctalia --diagnose`.

See [TERMUX_NOCTALIA.md](TERMUX_NOCTALIA.md) for the detailed Noctalia setup, runtime, verification, and troubleshooting guide.

## 6. Configuration

Mango searches for a config in this order:

1. `$HOME/.config/mango/config.conf`
2. `$HOME/.config/mango/config.toml`
3. `$PREFIX/etc/mango/config.conf`
4. `$PREFIX/etc/mango/config.toml`

`config.conf` is the installed default on Termux. Modular configs are supported with `source=./file.conf` (for example `source=./mics.conf` for Noctalia autostart).

The Termux:X11 output is sized automatically from the host root window, so a
`monitor_rule` is not required. Use `monitor_rule` only when you want to
override an output setting, for example its scale or refresh rate:

```ini
monitor_rule=name:X11-1,scale:1.5
monitor_rule=name:X11-1,width:1920,height:1080,refresh:60,scale:1
```

The output keeps tracking the host root window while the session runs. Mango
creates the nested output at the full Android display size and, when
Termux:X11's `Reseed` option is enabled, opening or closing the Android IME
(or the extra keys bar) shrinks or grows the X screen. Mango then re-arranges
windows into the visible area without changing the output mode, so clients do
not rebuild output state while the keyboard animates.

Reload with `Super+R` or restart with `mango-termux --restart`. Default keybindings include `Super+R` (reload), `Super+M` (quit), `Alt+Q` (close), `Alt+Return` (terminal), `Alt+F` (fullscreen), and `Super+Tab` (Workspace Overview). The default Workspace Overview binding is `bind=SUPER,Tab,toggleworkspaceoverview,all`; see [docs/window-management/overview.md](docs/window-management/overview.md).

Validate or migrate a config with:

```bash
mango -p
./termux-compat/fix-mango-config.sh
```

## 7. Troubleshooting

```bash
echo "DISPLAY=$DISPLAY WAYLAND_DISPLAY=$WAYLAND_DISPLAY"
mango -v
mango-termux --restart -d
mango-termux --gpu-probe --check
```

Common issues:

- `gbm.h` missing: `apt install mesa-dev`.
- Termux:X11 not reachable: open the Termux:X11 app and read `$PREFIX/tmp/termux-x11.log`.
- llvmpipe or no effects: install the KGSL stack, verify `$PREFIX/opt/mesa-kgsl/lib/dri/kgsl_dri.so`, then run `mango-termux --restart`.
- `Waiting for Termux:X11 to resize to full screen ...` does not finish: bring Termux:X11 to full screen and run `mango-termux --restart`.
- Noctalia is black or transparent: verify the custom wlroots-termux fork, the patched `libEGL` marker (`mango-egl-kopper`), and `MESA_VK_WSI_DEBUG=sw` in `runtime.env`; then run `mango-termux --restart`.
- `X connection to :1 broken` / fatal IO 25: if the patched glamor/KGSL Xwayland has issues on your device, roll back with `MANGO_XWAYLAND_GLAMOR=0 mango-termux --restart` (stock no-glamor Xwayland with `XWAYLAND_NO_GLAMOR=1`, `LIBGL_DRI3_DISABLE=1`, `+iglx -shm`); do not enable indirect GLX, which reproduces the disconnect.
- No cava bars: check `pactl list short sinks`, rerun `bash termux-compat/setup-cava-mpd.sh`, and start `cava-mango` instead of plain `cava`.
- No KGSL-capable Turnip: run `termux-compat/build-arch-turnip.sh`, then `bash setup.sh --from-profile`.
- `Termux glibc loader not found`: `apt install glibc-repo && apt update && apt install glibc-runner`.

## 8. Showcase

Demonstration videos of MangoWM running on Termux (Adreno GPU, Turnip + Zink hardware rendering):

- [Screenrecorder-2026-11-18](showcase/Screenrecorder-2026-11-18-20-45-14-762.mp4)
- [VID_20261120_202547](showcase/VID_20261120_202547.mp4)
- [VID_20261204_160743](showcase/VID_20261204_160743.mp4)

## 9. Documentation

- [README.md](README.md) / [README_ru.md](README_ru.md) — current bilingual overview.
- [SPECS.md](SPECS.md) / [SPECS_ru.md](SPECS_ru.md) — project specification, contracts, invariants, and acceptance criteria.
- [TODO.md](TODO.md) / [TODO_ru.md](TODO_ru.md) — roadmap, priorities, milestones, and open tasks for the next session.
- [PROGRESS.md](PROGRESS.md) / [PROGRESS_ru.md](PROGRESS_ru.md) — verified status, evidence log, blockers, and session handoff.
- [TERMUX_NOCTALIA.md](TERMUX_NOCTALIA.md) / [TERMUX_NOCTALIA_ru.md](TERMUX_NOCTALIA_ru.md) — detailed native Noctalia guide.
- [docs/](docs/index.md) — upstream MangoWM configuration documentation.
- [wlroots-termux](https://github.com/OceanSt0ne/wlroots-termux) — the fork required by Noctalia; MangoWM alone works on stock Termux `wlroots`.
- Upstream project: [mangowm/mango](https://github.com/mangowm/mango)
- License: see [LICENSE](LICENSE).

## 10. Contributors

Thanks to everyone who helped make the Termux port work:

- **[@OceanSt0ne](https://github.com/OceanSt0ne)** — Termux port, packaging,
  KGSL/Turnip + Zink rendering, Noctalia integration, and maintenance.
- **[@GeneralKaos666](https://github.com/GeneralKaos666)** — Noctalia Termux
  install repairs, X11 output sizing, and the XWayland floating/fullscreen
  fixes.

See the repository history for the complete list of contributions.
