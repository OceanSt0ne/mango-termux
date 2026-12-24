[English](PROGRESS.md) | [Русский](PROGRESS_ru.md)

# Mango Termux — Progress and Handoff

| Field | Value |
|---|---|
| Last updated | 2026-12-24 |
| Code baseline | `main` at `6d6c0de`; documentation set added on top |
| Reference environment | Android 16 / SDK 36, `aarch64`, Qualcomm `pineapple`, Adreno 735, `/dev/kgsl-3d0` present |
| Related documents | [SPECS.md](SPECS.md), [TODO.md](TODO.md), [README.md](README.md) |
| Russian version | [PROGRESS_ru.md](PROGRESS_ru.md) |

Status labels: **verified** = command executed and output observed in this
session; **implemented (inferred)** = present in code/history but not re-tested
live in this pass; **pending** = not checked/recorded yet; **blocked** = waiting
on a decision or dependency.

## Snapshot

- `main` contains the Termux port at MangoWM `0.19.11` with KGSL/Turnip + Zink
  HWA, KGSL glamor Xwayland, native Noctalia integration helpers, Steam Termux
  fixups, and idempotent setup/update helper wiring.
- The latest code changes are the Steam Termux fixups (`ea8f4bc`) and the
  pressure-vessel bypass/SLR glibc shim/root-shim fix (`6d6c0de`); both are in
  `origin/main`.
- Current installation profile: `MANGO_X11_CMD=termux-x11-extra`,
  `MANGO_WITH_NOCTALIA=0`, `MANGO_WITH_PATCHES=1`, `MANGO_DRIVER=freedreno`.
- Noctalia is currently disabled in the profile; MangoWM works independently.
- The documentation handoff set (`SPECS`, `TODO`, `PROGRESS` EN/RU) is being
  added in this pass; README links are updated alongside it.

## Subsystem status

| Subsystem | Status | Evidence / notes | Next action |
|---|---|---|---|
| MangoWM compositor (`0.19.11`) | **implemented (inferred)**; version/CLI verified | `mango-termux --version` prints `mango-termux 0.19.11`, installed `mango` reports `0.19.11(ea8f4bc)`; `mango -p` exits 0 | Run a fresh live desktop/restart smoke and capture logs on Android 16 |
| Native client HWA env / persistent wrappers | **implemented (inferred)**; CLI check verified | `mango-termux --gpu-probe --check` exits 0: Adreno 735 KGSL=yes, `GL_RENDERER: zink Vulkan 1.4(Turnip Adreno (TM) 735)`, `HWA: hardware rendering active`; wrappers code in `client-env.sh`/`setup-hwa-wrappers.sh` | Live-test Godot/Blender/Gecko wrappers; verify no software fallback |
| KGSL Mesa / patched Xwayland | **implemented (inferred)**; install check verified | `build-xwayland-kgsl.sh --check` → `Xwayland 24.1.15 (KGSL) is up to date`; `$PREFIX/opt/mesa-kgsl` and `$PREFIX/opt/xwayland-kgsl` exist | Live 3D X11 + rollback smoke (`XW-01`); test no-KGSL fallback |
| Setup/update scripts | **implemented (inferred)**; syntax verified | All shell scripts pass `bash -n`; `meson install -C build` succeeded during Steam fix validation | Fresh `setup.sh --yes`, `--from-profile`, repeated run, and `update.sh` smoke (`SETUP-01`/`02`) |
| Steam / Proton / SLR fixups | **verified** for static/helper behavior; **pending** real game launch | See evidence log: 0 bad AArch64 interpreters, both `pressure-vessel-* --help` exit 0, helper idempotent, game env and bypass verified | Launch Isaac (250900) + another game end-to-end (`STEAM-01`) |
| Noctalia (optional) | **pending / currently disabled** | Profile has `MANGO_WITH_NOCTALIA=0`; `mango-termux --doctor` reports `Noctalia: disabled`; installer/runtime code exists | Optional `install-noctalia-termux.sh --check` and live smoke on a device that wants Noctalia (`NOCT-01`) |
| Audio / cava-mpd | **implemented (inferred)** | `session-audio.sh`, `setup-cava-mpd.sh`, `cava-mango` present; not re-tested live this pass | Run `AUDIO-01` on device |
| Configuration tools | **implemented (inferred)** | `fix-mango-config.sh`, default configs, docs exist; `mango -p` verified on current config | Run migration/dry-run check if config changes are needed |
| Non-Adreno GPU parity | **pending / gap** | Owner target is equal GPU support; current README and implementation are Adreno/KGSL-only | Implement/plan `GPU-01`; reconcile docs (`DOC-03`) |
| Documentation/specs | **verified (structure)**; content ongoing | Six bilingual handoff files added and linked from README; 90 relative Markdown links checked with 0 missing; heading parity matches for all three EN/RU pairs | Keep updated after each smoke; rerun link/parity checks before docs commits |

## What works / what does not

### Verified in this pass

- Shell syntax for `setup.sh`, `update.sh`, `build-termux.sh`, `run-mango.sh`,
  `install-noctalia-termux.sh`, `termux-compat/*.sh`, `noctalia-exec`,
  `noctalia-terminal`, `cava-mango`: all `bash -n` OK.
- `mango -p`: exit 0.
- `mango-termux --version`: `mango-termux 0.19.11`, binary `mango 0.19.11(ea8f4bc)`.
- `mango-termux --doctor`: exit 0; `X11 backend command: termux-x11-extra`,
  `Renderer: turnip`, `Driver: freedreno`, `Noctalia: disabled`.
- `mango-termux --gpu-probe --check`: exit 0; hardware rendering active with
  Adreno 735, KGSL=yes, `zink Vulkan 1.4(Turnip Adreno (TM) 735)`.
- `build-xwayland-kgsl.sh --check`: installed KGSL Xwayland 24.1.15 is current.
- `meson compile -C build` and `meson install -C build`: successful during the
  Steam fix validation (exit 0); installed helper/prebuilt artifacts match the
  repository copies.
- Steam helper is idempotent: two consecutive installed-helper runs produced
  identical hashes (`run1=0 run2=0`, `IDEMPOTENT_OK`).
- Both SteamLinuxRuntime directories have zero remaining AArch64 ELFs with
  PT_INTERP `/lib/ld-linux-aarch64.so.1`:
  - `SteamLinuxRuntime_4-arm64`: 1114 AArch64 ELFs, `bad=0`, `patched=340`
  - `SteamLinuxRuntime_4`: 49 AArch64 ELFs, `bad=0`, `patched=28`
- `pressure-vessel-wrap --help` and `pressure-vessel-unruntime --help` exit 0
  for both `SteamLinuxRuntime_4-arm64` and `SteamLinuxRuntime_4` when invoked
  with `env -u LD_PRELOAD` (non-fatal home-directory warning only).
- `steam-launch-wrapper` exports the game Mesa/KGSL/Zink/Turnip/Vulkan
  variables, `PRESSURE_VESSEL_NO_BWRAP=1`, and strips
  `/no/such/gameoverlayrenderer.so` from the child environment.
- SLR `_v2-entry-point` bypass exits 0, executes the target command directly,
  and writes `pressure_vessel_bypass=1` to the wrapper log.
- `PRESSURE_VESSEL_NO_BWRAP=1` is present in `$PREFIX/bin/steam`,
  `run-steam-tgcompat.sh`, and `steam-launch-wrapper`.
- Documentation structure check: 90 relative Markdown links across the six new
  docs and README pairs, 0 missing; heading structure matches for
  SPECS/TODO/PROGRESS EN/RU pairs.

### Pending / not yet verified

- Real end-to-end launch of The Binding of Isaac: Rebirth (AppID `250900`) and
  another game after the fix; logs must be captured (`STEAM-01`).
- Fresh `setup.sh` and `update.sh` end-to-end runs on a clean/current device
  (`SETUP-01`, `SETUP-02`); avoid running `update.sh` with uncommitted docs
  because it resets tracked files to origin.
- Live MangoWM desktop start/restart/log checks in this documentation pass;
  only version/doctor/gpu-probe/config checks were run.
- Live 3D X11 and rollback smoke (`XW-01`), HWA wrappers (`HWA-01`), audio
  (`AUDIO-01`), Noctalia (`NOCT-01`).
- Non-Adreno GPU parity implementation/testing (`GPU-01`); current README still
  says Adreno only.
- Multiple Android 15/16 device matrix entries (`DOC-02`).

## Evidence log (2026-12-24)

Commands are shown with `$PREFIX`/`$HOME`/`$C` variables rather than local
paths. Unchanged code baseline: `main @ 6d6c0de`.

```text
$ bash -n setup.sh update.sh build-termux.sh run-mango.sh \
    install-noctalia-termux.sh termux-compat/*.sh \
    termux-compat/noctalia-exec termux-compat/noctalia-terminal \
    termux-compat/cava-mango
ALL_SHELL_SYNTAX_OK

$ mango -p
rc=0

$ mango-termux --version
mango-termux 0.19.11
mango binary: $PREFIX/bin/mango
mango 0.19.11(ea8f4bc)

$ mango-termux --gpu-probe --check
rc=0
GPU: Adreno735 (KGSL=yes, low-end=no)
MESA_LOADER_DRIVER_OVERRIDE=zink GALLIUM_DRIVER=zink
TU_DEBUG=noconform,sysmem MESA_VK_WSI_DEBUG=sw MESA_VK_WSI_PRESENT_MODE=fifo
GL_RENDERER: zink Vulkan 1.4(Turnip Adreno (TM) 735 (MESA_TURNIP))
HWA: hardware rendering active (zink Vulkan 1.4(Turnip Adreno (TM) 735 (MESA_TURNIP)))

$ $PREFIX/libexec/mango-termux/build-xwayland-kgsl.sh --check
Xwayland 24.1.15 (KGSL) is up to date: $PREFIX/opt/xwayland-kgsl/bin/Xwayland

$ $PREFIX/libexec/mango-termux/steam-termux-fixups.sh --quiet --launch  # twice
run1=0 run2=0
IDEMPOTENT_OK

$ python3 (scan AArch64 ELF PT_INTERP under both SLR dirs)
SteamLinuxRuntime_4-arm64 aarch64_elf 1114 bad 0 patched_tgcompat 340
SteamLinuxRuntime_4 aarch64_elf 49 bad 0 patched_tgcompat 28

$ env -u LD_PRELOAD <SLR pressure-vessel-wrap|pressure-vessel-unruntime> --help
all four commands: rc=0, first line "Usage:"
warning observed (non-fatal):
  W: Cannot open current home directory "...": Unable to open "/data": No such file or directory

$ env LD_PRELOAD=/no/such/gameoverlayrenderer.so \
    $HOME/.local/share/steam-arm64-termux/steam-sdkarm64/steam-launch-wrapper -- $PREFIX/bin/env
rc=0
child env includes: PRESSURE_VESSEL_NO_BWRAP=1, MESA_LOADER_DRIVER_OVERRIDE=zink,
GALLIUM_DRIVER=zink, TU_DEBUG=noconform, LIBGL_DRIVERS_PATH=.../lib/dri,
GBM_BACKENDS_PATH=.../lib/gbm, VK_ICD_FILENAMES/VK_DRIVER_FILES=...freedreno_icd...
child LD_PRELOAD: absent

$ STEAM_COMPAT_DATA_PATH=<tmp> \
    steam-launch-wrapper -- <SLR>/_v2-entry-point --verb=waitforexitandrun -- $PREFIX/bin/env
rc=0
pressure_vessel_bypass=1  (written to steam-launch-wrapper-termux.log)

$ getprop ro.build.version.release; getprop ro.build.version.sdk; uname -m
16
36
aarch64
/dev/kgsl-3d0 present
```

Known caveat observed: invoking `steam-launch-wrapper` with a deliberately
nonexistent external `LD_PRELOAD` makes the glibc-bash interpreter emit one
`ld.so ... cannot be preloaded ... ignored` line **before** the script starts;
the child/game environment is still cleaned. This is tracked in `STEAM-02` for
a decision (static sanitizing launcher vs acceptable one-time wrapper warning).
Also, a direct `pressure-vessel-wrap --help` from a Termux shell that exports
Bionic `LD_PRELOAD` fails before the binary starts; use `env -u LD_PRELOAD` for
that direct check. `pressure-vessel-unruntime` handles the environment itself.

## Chronology

| Date | Commit(s) | Change |
|---|---|---|
| 2026-12-06 | `e105209`, `aca8fbb`, `7ff087a` | Disable GTK4 dmabuf probing/KGSL errors, handle launcher flags before session setup |
| 2026-12-07 | `4f674ee` | Launch ArtCraft applications inside the session |
| 2026-12-11 | `8bc0cbc`, `afa5357`, `2ea37be`, `e0ecaa9`, `ec4f8df` | Xwayland surface/GLX stability, session audio/cava-mpd docs, IME follow/resize and floating windows |
| 2026-12-13 | `2143feb`, `ab2937b` | Godot/Blender software-GL compatibility, restore Turnip/Zink HWA for 3D clients |
| 2026-12-14 | `f632f2d`, `4d97a9b` | Reserve outer display and clean nested Xwayland; keep restart alive on `xdpyinfo` failure |
| 2026-12-16 | `677825f`, `8ea83bf` | Android 16 `wm size` fallback, X11 output clamp/IME resize merge |
| 2026-12-18 | `da83849`, `8dd59fc`, `74f551e`, `94aafb2`, `0ce8791`, `89eac95` | Preserve env overrides, disable EGL modifiers on KGSL, refuse software GL fallback, unified native client HWA env, persistent wrappers, setup/update hooks/docs |
| 2026-12-20 | `1a41c55`, `0acd6f0` | KGSL glamor/DRI3 Xwayland builder and default enablement with rollback |
| 2026-12-21 | `ea8f4bc`, `6d6c0de` | Idempotent Steam Termux fixups; pressure-vessel bypass, SLR glibc loader/RPATH patch, root/openat2 shims, game env/`LD_PRELOAD` cleanup; pushed to `main` |
| 2026-12-24 | docs pass | Added bilingual SPECS/TODO/PROGRESS handoff set and linked from README |

## Blockers, risks, and decisions needed

- **Real game smoke is still pending.** Static/helper checks pass, but Isaac and
  another game must be launched to confirm the original Mesa/pressure-vessel
  runtime errors are gone in actual play.
- **GPU parity is a spec/implementation gap.** The owner wants equal GPU
  support; current code, hardware guards, and README are Adreno/KGSL-only.
  Decide the precise parity definition and implement/reconcile docs (`GPU-01`,
  `DOC-03`).
- **Wrapper external `LD_PRELOAD` warning.** Decide whether one glibc warning
  before the wrapper script matters in real logs; if yes, add a static
  sanitizing launcher (`STEAM-02`).
- **Live test coverage is narrow.** Current reference device is Android 16
  Adreno 735; Android 15/16 multi-device and non-Adreno results are not recorded
  yet (`DOC-02`, `GPU-01`).
- **Noctalia disabled in current profile.** Optional runtime/rootfs path is
  implemented but not re-verified this pass; test when needed (`NOCT-01`).
- **`update.sh` resets tracked files** to `origin/<branch>`; commit or stash
  local changes first. The current docs must be committed/pushed or preserved
  before update smoke.
- **Git/push policy:** owner asked to ask when version-control preference is
  unspecified; confirm branch/push expectations before future commits/pushes.

## Recommended next steps

1. Commit/stage documentation per owner preference; confirm push policy.
2. Run `STEAM-01`: launch The Binding of Isaac + another game from MangoWM and
   record logs/build versions.
3. Run `XW-01` and `HWA-01` live smoke; record `MANGO_XWAYLAND_GLAMOR=0`
   rollback and verify no `llvmpipe`.
4. Test `SETUP-01`/`SETUP-02` in a disposable checkout/worktree and record
   exit codes, profile state, and idempotence.
5. Start `GPU-01` GPU-parity design; update README/SPECS/TODO once support
   matrix is decided.
6. Update this file (and Russian twin) with every new command/result; keep
   `TODO` statuses in sync.

## Session handoff checklist

- [ ] Read `SPECS` and `TODO` in your preferred language.
- [ ] Check `git status --short --branch` and `git log --oneline -10`.
- [ ] Confirm push/commit policy if not already stated by the owner.
- [ ] Pick the next P0 item from `TODO.md` and run the applicable live smoke.
- [ ] Record commands, device/Android context, key output, and `pending`/
  `inferred` labels in both `PROGRESS.md` and `PROGRESS_ru.md`.
- [ ] Keep EN/RU structure and facts in parity before finishing the session.
