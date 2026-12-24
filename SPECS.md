[English](SPECS.md) | [Русский](SPECS_ru.md)

# Mango Termux — Project Specification

| Field | Value |
|---|---|
| Status | Active |
| Baseline | `main` at `6d6c0de` (code); this documentation set is maintained separately |
| Port version | MangoWM `0.19.11` |
| Target | Native Termux/Android port of MangoWM with optional Noctalia, hardware acceleration, and Steam/game support |
| Related documents | [TODO.md](TODO.md), [PROGRESS.md](PROGRESS.md), [README.md](README.md) |
| Russian version | [SPECS_ru.md](SPECS_ru.md) |

Normative words: **MUST**, **MUST NOT**, **SHOULD**, **MAY**.

## 1. Purpose and Scope

`mango-termux` turns a Termux installation on Android into a usable Wayland
desktop without PRoot at runtime. It also provides a reproducible installer,
hardware acceleration for the supported GPU stack, an optional native Noctalia
shell, and the compatibility fixups required to run Steam/Proton and Linux
games.

This specification is the shared contract for the next maintainer or AI agent.
It describes the intended product, subsystem boundaries, interfaces, invariants,
and acceptance criteria. Current implementation status and evidence belong in
[PROGRESS.md](PROGRESS.md); open work and priorities belong in
[TODO.md](TODO.md).

## 2. Goals

The project has five primary goals:

- **G1 — Wayland desktop in Termux.** Provide a native MangoWM session hosted
  inside Termux:X11, with a nested Wayland session, nested Xwayland, usable
  input/output handling, and the `mango-termux` launcher.
- **G2 — Games and Steam/Proton.** Make Steam, SteamLinuxRuntime, Proton, Box64
  and Linux games launch and render correctly on the target Android/Termux
  environment, with minimal or no manual per-game fixups.
- **G3 — Hardware acceleration.** Provide working HWA on Adreno/KGSL
  (Turnip + Zink, KGSL glamor Xwayland where available) and keep native
  clients, the compositor, and Noctalia isolated from each other's graphics
  environments.
- **G4 — Installation and update.** Provide a repeatable, idempotent,
  fail-soft installation and update flow for users and developers.
- **G5 — GPU parity target.** The owner's long-term target is equal support for
  other GPUs, not only Adreno/KGSL. Current code and the README are still
  Adreno/KGSL-oriented; non-Adreno support is an explicit implementation gap
  tracked in [TODO.md](TODO.md).

## 3. Target Environment

The project MUST work in this baseline environment:

- **OS:** Android 15/16 on `aarch64` Termux. The current reference test device
  runs Android 16 (SDK 36). Multiple Android devices/versions are available for
  live smoke, and each recorded result MUST name the Android version, device,
  GPU/SoC, and whether `/dev/kgsl-3d0` exists.
- **Runtime:** ordinary Termux, no root and no system partition modifications.
- **Display stack:** Termux:X11 as the outer X11 host; MangoWM uses the wlroots
  X11 backend and creates a nested Wayland session with a nested Xwayland
  server for X11 applications.
- **GPU:** Adreno/KGSL is the current reference implementation. Mali/Panfrost
  and other GPUs are in scope for the GPU parity goal, but are not yet verified
  by this specification's current implementation.
- **Optional components:** Noctalia (Arch rootfs used as a binary/library source
  only), cava/mpd audio visualization, Steam/Proton compatibility fixups, and
  benchmark/tooling helpers.
- **Optional host packages:** `glibc-runner`, `proot-distro` (only for rootfs
  bootstrap/package updates), `wlroots-termux` fork for Noctalia, and stock
  Termux packages for the base compositor.

## 4. Non-Goals and Constraints

- **No root or system modification.** The project MUST NOT require root,
  Magisk, a custom ROM, writable `/system`, or system-level patching.
- **No PRoot runtime for MangoWM.** MangoWM and its launch path MUST run as
  ordinary Termux processes. A rootfs may be used only as a source of binaries,
  libraries, and assets for Noctalia.
- **Do not sacrifice user data or configuration.** Installers/updaters MUST
  preserve user configuration, MUST make a one-time backup where they modify
  user files, and MUST be safe to run repeatedly.
- **Fail soft for optional features.** Missing optional components (Noctalia,
  audio daemon, Steam, benchmark tools, a GPU feature) SHOULD produce a warning
  and leave the base compositor usable.
- **No false claims.** Published behavior and numbers MUST come from committed
  code/tests or recorded live observations. Unverified state MUST be labelled
  `inferred` or `pending`.
- **Document parity.** Every maintained top-level document has an English and a
  Russian version; both MUST describe the same structure and facts.
- **Public repository hygiene.** Do not commit secrets, local machine paths,
  private infrastructure details, or personal data.

## 5. Architecture

At a high level:

```text
Android / Termux (aarch64, Bionic + optional glibc stack)
└── Termux:X11 (outer Android surface / X11 display)
    └── mango (X11 client of Termux:X11; wlroots X11 backend)
        ├── nested Wayland session (mango-wlcompat symlinks in XDG_RUNTIME_DIR)
        │   ├── native Termux Wayland clients (Zink/Turnip, HWA wrappers)
        │   ├── optional native Noctalia (glibc loader + private runtime.env)
        │   └── nested Xwayland (:1 or next free display)
        │       └── X11 apps / Godot / Blender / Steam UI / games
        └── session helpers: audio, HWA env, wrappers, config, logs
```

Steam and Proton are user-space clients/applications launched from the session.
The Steam Termux fixups patch the installed Steam/Proton/SteamLinuxRuntime files
in place and route game launches through the Termux `steam-launch-wrapper`
without relying on pressure-vessel/bwrap on Android.

### 5.1 Component map

| Component | Key paths | Responsibility |
|---|---|---|
| Compositor core | `src/`, `include/`, `meson.build`, `scenefx/` | MangoWM 0.19.11 port, rendering, IPC, layouts, config |
| Launcher/session | `run-mango.sh` → `$PREFIX/bin/mango-termux` | Session setup, restart/doctor/GPU probe, Xwayland selection, env isolation |
| Native HWA environment | `termux-compat/client-env.sh`, `setup-hwa-wrappers.sh` | Shared client env and persistent wrappers under `$PREFIX/libexec/mango-termux/hwa-bin` |
| KGSL Mesa stack | `termux-compat/install-freedreno-kgsl.sh` | Isolated `$PREFIX/opt/mesa-kgsl` Mesa/Turnip stack |
| Patched Xwayland | `termux-compat/build-xwayland-kgsl.sh`, `patches/xwayland-kgsl.patch` | Bionic Xwayland 24.1.15 with KGSL glamor/DRI3/GLX |
| Noctalia | `install-noctalia-termux.sh`, `termux-compat/noctalia-exec`, `noctalia-terminal`, `install-egl-kopper.sh`, `build-arch-turnip.sh` | Optional native shell using an Arch rootfs as a source |
| Audio | `termux-compat/session-audio.sh`, `setup-cava-mpd.sh`, `cava-mango` | Single PulseAudio session and cava/mpd integration |
| Steam/game fixups | `termux-compat/steam-termux-fixups.sh`, `steam-openat2-shim.c`, `steam-pv-root-shim.c`, `prebuilt/*` | SLR ELF/RPATH fixes, pressure-vessel bypass/root shim, game env, `LD_PRELOAD` cleanup |
| Install/update | `setup.sh`, `update.sh`, `build-termux.sh`, `meson.build` | Dependencies, profile, build/install, integration refresh |
| Documentation | `README*.md`, `TERMUX_NOCTALIA*.md`, `SPECS*.md`, `TODO*.md`, `PROGRESS*.md`, `docs/` | User overview, detailed guides, handoff/contract/status |

## 6. Subsystem Requirements

### 6.1 Compositor and session launch

- `mango-termux` MUST start MangoWM inside Termux:X11, export a coherent
  session environment, and create a nested Wayland socket.
- It MUST support `--help`, `--version`, `--doctor`/`--info`, `--gpu-probe`
  (`--check` variant), `--restart`, and pass-through of supported MangoWM
  options (`-d`, `-c`, `-s`, `-r`, `-p`). Unknown options MUST be rejected
  before X11/session setup.
- The outer Termux:X11 display MUST NOT be reused or cleaned as the nested
  Xwayland display. Xwayland MUST reserve the outer display and remove stale
  nested displays.
- Output size MUST follow the Android/Termux:X11 host size; IME/keyboard
  resizes SHOULD adjust the visible work area without forcing clients to
  rebuild output state.
- Restart MUST stop the old session cleanly and keep diagnostics usable when
  optional tools (for example `xdpyinfo`) fail.
- The compositor MUST NOT require root or PRoot and MUST keep native session
  configuration in `$HOME/.config/mango/` or Termux default paths.

### 6.2 Rendering, HWA, and Xwayland

- The default Adreno path MUST use Turnip/Zink (`freedreno`) rather than
  llvmpipe/software rendering. `llvmpipe` on the normal hardware path is a
  regression.
- The compositor's private KGSL Mesa stack (`$PREFIX/opt/mesa-kgsl`) MUST stay
  scoped to the compositor/session where required and MUST NOT leak glibc/Noctalia
  runtime paths into native Bionic clients.
- Native clients receive the unified environment from `client-env.sh`:
  Zink/Turnip, no `LIBGL_ALWAYS_SOFTWARE`, `MESA_VK_WSI_DEBUG=sw` default for
  X11 Vulkan stability, and the Bionic Freedreno ICD (not rootfs or lvp/swrast
  manifests). `MANGO_CLIENT_TU_DEBUG` MAY override `TU_DEBUG`.
- On `/dev/kgsl-3d0`, the patched KGSL glamor Xwayland server MUST be selected
  by default when installed, exposing DRI3, Present, and GLX to X11 clients.
  `MANGO_XWAYLAND_GLAMOR=0` MUST roll back to the stock no-glamor server with
  indirect GLX/DRI3 disabled. `MANGO_XWAYLAND_GLAMOR=1` MUST explicitly request
  the patched server.
- Indirect GLX MUST NOT be enabled (`LIBGL_ALWAYS_INDIRECT=1` /
  `MESA_GLX_FORCE_INDIRECT=1`), because it reproduces the `X connection to :1
  broken` failure.
- Persistent HWA wrappers under `$PREFIX/libexec/mango-termux/hwa-bin` MUST
  preserve explicit user flags and MUST NOT overwrite system binaries in
  `$PREFIX/bin` or user config under `$HOME/.config`.
- **GPU parity (target):** non-Adreno/other-GPU support MUST be added without
  breaking Adreno/KGSL. The implementation SHOULD avoid hardcoding KGSL as the
  only GPU path and MUST document verified devices/limitations.

### 6.3 Setup and update

- `setup.sh` MUST support interactive setup, `--yes`, `--no-deps`,
  `--from-profile` (optionally `--with-deps`), and `--quiet`. It MUST install
  dependencies when permitted, build/install MangoWM, persist the selected
  profile in `$PREFIX/etc/mango-termux/install.env`, and apply integrations.
- `update.sh` MUST fetch/reset the current branch to its origin, rebuild via
  `build-termux.sh`, install via Meson, reapply the saved profile, and refresh
  optional helpers even when `setup.sh` is skipped. `--no-deps` MUST skip
  system package updates. It MUST warn about local uncommitted changes before
  resetting tracked files.
- All helper installers and fixups MUST be idempotent: repeated runs MUST NOT
  change file hashes/modes or rewrite identical content when nothing changed.
- Backups of user-modified files MUST be created once, not overwritten
  silently. Missing optional tools MUST warn rather than abort a working
  installation.
- Prebuilt shims/libraries MUST be installed with their source (for audit and
  rebuild) and MUST have the expected executable/library modes.

### 6.4 Steam, Proton, and Linux game mode

- The Steam fixup helper MUST be runnable at session/update/launch time and be
  idempotent.
- All AArch64 ELF binaries under `SteamLinuxRuntime_4-arm64` and
  `SteamLinuxRuntime_4` whose PT_INTERP is `/lib/ld-linux-aarch64.so.1` MUST
  be patched to the Termux tgcompat-glibc loader, with RPATH including
  `$STEAM_ROOT/steam-linux-libs`, `$STEAM_ROOT/tgcompat-glibc/current/lib`,
  and `$PREFIX/glibc/lib` while preserving existing RPATH entries.
- `pressure-vessel-wrap --help` and `pressure-vessel-unruntime --help` MUST
  complete with exit code 0 for both runtime directories. A non-fatal warning
  about the home directory is acceptable; fatal loader/bwrap errors are not.
- Game launches MUST bypass pressure-vessel on Android:
  `steam-launch-wrapper` detects a `SteamLinuxRuntime*/_v2-entry-point` path,
  skips its wrapper arguments up to `--`, records `pressure_vessel_bypass=1`,
  and `exec`s the real command directly. `PRESSURE_VESSEL_NO_BWRAP=1` MUST be
  exported in the Steam launcher, `run-steam-tgcompat.sh`, and the game launch
  wrapper.
- Game-only Mesa/KGSL environment MUST be set for games in
  `steam-launch-wrapper`: `$PREFIX/opt/mesa-kgsl/lib` in `LD_LIBRARY_PATH`,
  `LIBGL_DRIVERS_PATH=$PREFIX/opt/mesa-kgsl/lib/dri`,
  `GBM_BACKENDS_PATH=$PREFIX/opt/mesa-kgsl/lib/gbm`,
  `MESA_LOADER_DRIVER_OVERRIDE=zink`, `GALLIUM_DRIVER=zink`,
  `TU_DEBUG=noconform`, and Freedreno ICD paths in `VK_ICD_FILENAMES` and
  `VK_DRIVER_FILES` (with fallback to `$PREFIX/share/vulkan/icd.d`).
- `steamwebhelper` MUST NOT receive the game-only KGSL/Zink overlay; it keeps
  its own isolated startup environment.
- `LD_PRELOAD` passed to the game MUST have `gameoverlayrenderer.so` entries
  and nonexistent paths removed before exec; if nothing remains, `LD_PRELOAD`
  MUST be unset.
- The `/proc/self/root` mapping shim and openat2 shim MUST be installed next to
  the Steam libraries and added only where required; repeated runs MUST NOT add
  duplicate `NEEDED` entries.

### 6.5 Optional native Noctalia

- Noctalia MUST remain optional; MangoWM MUST work without it and without the
  `wlroots-termux` fork or patched `libEGL`.
- Noctalia MUST run natively through the Termux glibc loader; the Arch rootfs
  MUST be a binary/library/asset source, not a runtime PRoot container.
- The installer MUST validate the rootfs and glibc loader, install the patched
  Mesa `libEGL` (kopper/Zink), select or build a KGSL-capable Turnip, write
  `runtime.env`, install launchers/asset links, and integrate `mics.conf`,
  `config.conf`, and `env.conf` idempotently.
- Noctalia's glibc rootfs env (`NOCTALIA_*`, rootfs EGL/Vulkan/GBM paths) MUST
  NOT leak into native Termux clients or the compositor; `noctalia-exec` MUST
  rebuild a clean native environment for children.

### 6.6 Audio and visualization

- `session-audio.sh` MUST keep one PulseAudio daemon and a monitor source
  available for the session, reuse an existing daemon, and fail soft.
- `setup-cava-mpd.sh` MUST idempotently configure the mpd FIFO, cava FIFO
  input, PulseAudio monitor fallback, and `cava-mango` wrapper; it MUST NOT
  start/stop user services and MUST exit 0 when optional packages are absent.

### 6.7 Configuration and compatibility

- Mango config lookup order MUST remain:
  `$HOME/.config/mango/config.conf`, `$HOME/.config/mango/config.toml`,
  `$PREFIX/etc/mango/config.conf`, `$PREFIX/etc/mango/config.toml`.
- `fix-mango-config.sh` MUST migrate legacy keys/bindings with a backup, support
  dry-run, and validate with `mango -p` unless validation is explicitly skipped.
- Upstream MangoWM 0.19.11 features (including Workspace Overview) MUST remain
  available unless a Termux-specific incompatibility is documented.

### 6.8 Documentation and handoff

- `SPECS.md`, `TODO.md`, and `PROGRESS.md` MUST have matching `*_ru.md`
  versions with equivalent structure and facts.
- `README.md` / `README_ru.md` MUST link to these documents and stay in sync
  with user-facing commands.
- Every change MUST update `PROGRESS.md` (and `TODO.md` when scope changes)
  with exact commands/results or mark the item `pending`/`inferred`.

## 7. Contracts and Interfaces

### 7.1 User-facing commands

| Command | Contract |
|---|---|
| `mango-termux` | Start MangoWM session inside Termux:X11 |
| `mango-termux --restart` | Restart running session |
| `mango-termux --doctor` / `--info` | Print environment diagnostics without starting a session |
| `mango-termux --gpu-probe [--check]` | Inspect detected GPU/ICD/real GL renderer; `--check` fails on software renderer |
| `mango-termux --version` | Print wrapper, installed Mango binary, and version |
| `bash setup.sh [--yes] [--no-deps] [--from-profile] [--with-deps] [--quiet]` | Install/update and save profile |
| `bash update.sh [--no-deps]` | Fetch, rebuild, reinstall, reapply profile |
| `mango -p` | Validate Mango config |
| `bash termux-compat/fix-mango-config.sh [--dry-run]` | Migrate legacy config with backup |
| `bash termux-compat/build-xwayland-kgsl.sh [--check] [--force]` | Build/verify/install patched KGSL Xwayland |
| `bash termux-compat/install-freedreno-kgsl.sh [--check] [--force]` | Install/verify private KGSL Mesa stack |
| `bash termux-compat/setup-cava-mpd.sh [--quiet]` | Configure mpd/cava integration |
| `./install-noctalia-termux.sh [--check] [--rootfs PATH]` | Optional Noctalia setup/verification |
| `noctalia [--diagnose]` | Start or diagnose native Noctalia |
| `$PREFIX/libexec/mango-termux/steam-termux-fixups.sh [--quiet] [--launch]` | Apply/refresh Steam Termux fixups idempotently |

### 7.2 Important paths

| Path | Meaning |
|---|---|
| `$PREFIX/bin/mango-termux` | Installed single user-facing launcher |
| `$PREFIX/bin/mango`, `mmsg`, `mangonag` | Compositor and IPC/notification binaries |
| `$PREFIX/etc/mango-termux/install.env` | Primary saved setup profile |
| `$PREFIX/etc/mango-termux/setup.conf` | Legacy profile fallback |
| `$PREFIX/libexec/mango-termux/` | Private helpers, shims, wrappers, runtime data |
| `$PREFIX/libexec/mango-termux/hwa-bin/` | Generated persistent HWA client wrappers |
| `$PREFIX/libexec/mango-termux/steam-termux-fixups.sh` | Installed Steam fixup helper |
| `$PREFIX/opt/mesa-kgsl/` | Private Adreno/KGSL Mesa/Turnip stack |
| `$PREFIX/opt/xwayland-kgsl/bin/Xwayland` | Patched KGSL glamor Xwayland wrapper |
| `$PREFIX/opt/xwayland-kgsl/stamp` | Build/patch freshness stamp |
| `$PREFIX/tmp/mango-session.env` | Exported session environment for clients |
| `$PREFIX/tmp/mango-session.log` | Session log |
| `$PREFIX/tmp/termux-x11.log` | Termux:X11 log |
| `$XDG_RUNTIME_DIR/mango-wlcompat/` | Versioned Wayland soname compatibility symlinks |
| `$PREFIX/glibc/` | Termux glibc runtime/loader |
| `$PREFIX/libexec/mango-termux/vulkan/icd.d/` | Noctalia/private glibc Vulkan ICD manifests |
| `$PREFIX/share/vulkan/icd.d/` | Native Bionic Vulkan ICD manifests |
| `$HOME/.local/share/steam-arm64-termux/` | Steam Termux root used by the fixups |
| `$HOME/.config/mango/` | User Mango configuration |

### 7.3 Environment variables

| Variable | Meaning / scope |
|---|---|
| `PREFIX` | Termux prefix; defaults to `/data/data/com.termux/files/usr` |
| `XDG_RUNTIME_DIR` | Runtime/socket directory; defaults to `$PREFIX/tmp` when needed |
| `MANGO_BACKEND` | `x11` (default), `wayland`, or `headless` |
| `MANGO_X11_DISPLAY` | Outer Termux:X11 display (default `$DISPLAY` or `:0`) |
| `MANGO_BIN` | Explicit Mango binary override |
| `MANGO_TERMUX_RENDERER` | `turnip` (default), `ahb`, or `pixman` |
| `MANGO_TERMUX_GPU` | Compatibility alias: `1`=ahb, `0`=pixman, `turnip`/`zink`=turnip |
| `MANGO_XWAYLAND_GLAMOR` | `auto` default; `1` forces patched KGSL Xwayland; `0` rollback |
| `MANGO_X11_INPUT_PREFS` | Termux:X11 input preferences (default `touchMode:1`) |
| `MANGO_GTK_NO_DMABUF` | Default `1`; appends `gl-no-dmabuf`/`dmabuf` guards for KGSL |
| `MANGO_RESTART` | `1` stops a running session before launching |
| `MANGO_CLIENT_TU_DEBUG` | Overrides client `TU_DEBUG` (default `noconform`) |
| `MANGO_X11_CMD` | Saved X11 server command (`termux-x11` or `termux-x11-extra`) |
| `MANGO_WITH_NOCTALIA`, `MANGO_WITH_PATCHES`, `MANGO_DRIVER` | Saved setup profile selections |
| `PRESSURE_VESSEL_NO_BWRAP` | Set to `1` for Steam/game process trees |
| `MESA_LOADER_DRIVER_OVERRIDE`, `GALLIUM_DRIVER`, `TU_DEBUG` | Game-only/appropriate HWA selection; never leak rootfs/software pins |
| `LD_LIBRARY_PATH`, `LIBGL_DRIVERS_PATH`, `GBM_BACKENDS_PATH`, `VK_ICD_FILENAMES`, `VK_DRIVER_FILES` | Scoped to the matching stack; game wrapper uses KGSL values |
| `NOCTALIA_*` | Private to Noctalia rootfs launcher; never propagated to native clients |

### 7.4 Invariants

1. **Rootless, no system modifications.**
2. **No PRoot process runs the compositor or Noctalia runtime.**
3. **Idempotent fixups:** second run produces no content/mode drift.
4. **Isolation:** Noctalia/glibc/rootfs paths never leak into native Bionic
   clients; game-only KGSL env never leaks into `steamwebhelper`.
5. **No software fallback on the normal HWA path:** `llvmpipe`/`LIBGL_ALWAYS_SOFTWARE`
   must not be selected; software rendering is only an explicit/fallback path.
6. **No indirect GLX** on the KGSL Xwayland path.
7. **User data preserved:** one-time backups; no destructive overwrites of
   config without backup.
8. **Fail toward the original:** a transform/fixup that cannot parse or
   install leaves the original file in place and warns.
9. **Optional features fail soft.**
10. **Bilingual parity and evidence discipline** for docs.

## 8. Verification and Acceptance

A task is complete only when both static checks and the applicable live smoke
have been run on the current device set. The evidence MUST be recorded in
[PROGRESS.md](PROGRESS.md) with exact commands and key output; anything not run
MUST be marked `inferred` or `pending`.

### 8.1 Required checks by change type

- **Shell/helper changes:** `bash -n` on changed scripts; `git diff --check`;
  repeated run idempotence check (content/mode hashes stable).
- **Build/install changes:** `meson compile -C build`, `meson install -C build`,
  `mango-termux --version`, `build-xwayland-kgsl.sh --check` when applicable.
- **Compositor/config changes:** `mango -p`; live session start/restart on the
  current Android device; check logs (`$PREFIX/tmp/mango-session.log`,
  `$PREFIX/tmp/termux-x11.log`); verify no `llvmpipe` on normal Adreno path.
- **HWA/Xwayland changes:** live 3D X11 app and native Wayland client smoke;
  `mango-termux --gpu-probe --check`; test `MANGO_XWAYLAND_GLAMOR=0` rollback;
  check for `X connection to :1 broken`.
- **Steam/game changes:** SLR interpreter count; `pressure-vessel-wrap` and
  `pressure-vessel-unruntime` `--help` exit 0 (use `env -u LD_PRELOAD` in a
  Termux shell that exports the Bionic preload); helper idempotence; wrapper
  env and bypass tests; **real game launch** on device with logs captured.
- **Noctalia changes:** `install-noctalia-termux.sh --check`, `noctalia
  --diagnose`, live session smoke, native child env isolation check.
- **Audio/config changes:** relevant helper run + live smoke / `mango -p`.
- **Docs changes:** check EN/RU parity, relative links, and that commands match
  code.

### 8.2 Reference test device matrix

| Device/SoC | Android / SDK | GPU / path | Status | Evidence |
|---|---|---|---|---|
| Qualcomm `pineapple` (`aarch64`) | Android 16 / SDK 36 | Adreno, `/dev/kgsl-3d0` present | Current reference device; partial smoke | See [PROGRESS.md](PROGRESS.md) |
| Other Android 15/16 devices | 15/16 | TBD (including non-Adreno) | Pending live smoke | Not recorded yet |

### 8.3 Definition of Done

- Requirements in this specification affected by the change are met.
- Applicable static checks and live smoke pass on the current device; failures
  and limitations are recorded honestly.
- `PROGRESS.md` and `PROGRESS_ru.md` updated with date, commands, output/evidence,
  and `pending`/`inferred` markers where applicable.
- `TODO.md` and `TODO_ru.md` updated (closed/opened tasks and priorities).
- User-facing docs/README updated in both languages when behavior changes.
- Commit is scoped, staged explicitly, and follows the git workflow below.

## 9. Git and Session Workflow

- Work on `main` or a feature branch as appropriate; do not force-push or rewrite
  shared history.
- Before commit/push, check `git status` and the diff. Use scoped conventional
  commits (for example `fix(termux): ...`, `feat(steam): ...`, `docs: ...`) and
  stage files explicitly, never blanket-stage unrelated files.
- The owner may ask for immediate push or prefer to test first. **If the branch/push
  expectation is not explicitly stated, confirm it before committing/pushing.**
- Keep generated/prebuilt files in the same commit as their source and helper
  install entries.
- When continuing in a new session: read `SPECS`, `TODO`, and `PROGRESS` (EN or
  RU), inspect `git status`/`git log`, run the pending live smoke from
  `TODO.md`, then update the three documents with fresh evidence.
