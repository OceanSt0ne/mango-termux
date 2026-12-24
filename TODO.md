[English](TODO.md) | [Русский](TODO_ru.md)

# Mango Termux — TODO / Roadmap

| Field | Value |
|---|---|
| Baseline | `main` at `6d6c0de` (code baseline) |
| Last updated | 2026-12-24 |
| Related documents | [SPECS.md](SPECS.md), [PROGRESS.md](PROGRESS.md), [README.md](README.md) |
| Russian version | [TODO_ru.md](TODO_ru.md) |

Legend: `[ ]` open, `[~]` in progress / partially verified, `[x]` done,
`[!]` blocked. Priorities: **P0** critical for the next milestone, **P1**
important, **P2** later/quality.

Every closed task must have a matching evidence entry in
[PROGRESS.md](PROGRESS.md): exact commands, device/Android context, and key
output. Anything not tested live must be marked `inferred` or `pending`.

## Milestones

| ID | Milestone | Status | Exit criteria |
|---|---|---|---|
| M1 | Stable setup/update | `[~]` | Fresh and repeated `setup.sh`/`update.sh` runs are idempotent, preserve user data, and are verified on device |
| M2 | Games without manual fixups | `[~]` | Steam/Proton/SLR/Box64 launch games from the Termux session with no manual per-game patching; real game launch evidence recorded |
| M3 | HWA/Xwayland by default (including GPU parity) | `[~]` | Adreno/KGSL path verified live by default; rollback works; non-Adreno GPU parity plan/implementation is in place and tested where hardware is available |
| M4 | Documentation and reproducibility | `[~]` | README, TERMUX_NOCTALIA, SPECS, TODO, PROGRESS are bilingual, linked, current, and backed by repeatable checks |

## Start here next session

1. Read [SPECS.md](SPECS.md) and [PROGRESS.md](PROGRESS.md); check `git status`
   and confirm the owner's branch/push policy if it is not stated.
2. Run the live smoke items that are still pending: real Steam game launch
   (`STEAM-01`), HWA/Xwayland 3D smoke (`XW-01`), and fresh profile/update smoke
   (`SETUP-01`, `SETUP-02`).
3. Record every command/result in `PROGRESS.md` / `PROGRESS_ru.md`, update this
   file, and keep EN/RU parity.

## P0 — Next milestone work

### Installation and update

- [ ] **SETUP-01** — Verify clean and repeatable installation with
  `bash setup.sh --yes`, `bash setup.sh --from-profile --no-deps`, and a second
  repeated run on the current device. Record profile contents, exit codes, and
  any warnings. Acceptance: base session installs without root; second run
  produces no content/mode drift; failures are actionable.
- [ ] **SETUP-02** — Verify `update.sh` and `update.sh --no-deps` on clean,
  dirty, and untracked worktrees (prefer a disposable clone/worktree). Confirm
  the warning before `git reset --hard`, rebuild, profile reapplication, and
  helper refresh. Document that tracked local changes are reset.
- [ ] **SETUP-03** — Audit `setup.sh`/`update.sh` install paths for all private
  helpers and prebuilt shims (`client-env.sh`, `setup-hwa-wrappers.sh`,
  `build-xwayland-kgsl.sh` + patch, Steam helper + both shim sources/prebuilt
  files, audio helpers, wrappers). Acceptance: fresh install and update install
  identical layouts/modes; optional files warn rather than abort.

### Steam / Proton / games

- [ ] **STEAM-01** — Launch The Binding of Isaac: Rebirth (AppID `250900`) and
  at least one other Proton/Vulkan game end-to-end from the MangoWM session.
  Confirm: no `pressure-vessel-unruntime` / `pressure-vessel-wrap: not found`
  failure; no `MESA-LOADER` / `MESA-EGL: failed to create dri2 screen` errors on
  the native game path; game overlay paths are cleaned from `LD_PRELOAD`.
  Acceptance: captured logs and observed game window/rendering on device.
- [ ] **STEAM-02** — Capture real Steam launch logs after the fix and decide
  whether the one-time glibc warning from a nonexistent `LD_PRELOAD` on the
  wrapper interpreter is acceptable. If it is noisy in real launches, implement
  a sanitizing static launcher or equivalent and re-run `STEAM-01`.
- [ ] **STEAM-03** — Re-run SLR fixups after a Steam runtime update and on a
  clean checkout: check both `SteamLinuxRuntime_4-arm64` and
  `SteamLinuxRuntime_4` have zero AArch64 binaries with PT_INTERP
  `/lib/ld-linux-aarch64.so.1`; `pressure-vessel-wrap --help` and
  `pressure-vessel-unruntime --help` exit 0 (with `env -u LD_PRELOAD` where
  needed); repeated helper runs are hash-idempotent.

### HWA / Xwayland

- [ ] **GPU-01** — Plan and implement the owner's equal-GPU-support target:
  identify all Adreno/KGSL-specific guards and hardcoded paths, introduce
  detection/abstraction for non-Adreno GPUs (at least document Panfrost/Mali
  requirements), and update README/SPECS/TODO. Acceptance: supported GPU
  matrix is explicit; at least one non-Adreno path is designed/tested where
  hardware allows; no regression on Adreno.
- [ ] **XW-01** — Live-verify patched KGSL glamor/DRI3/GLX Xwayland with a 3D
  X11 application and a native Wayland client on the current device; test
  `MANGO_XWAYLAND_GLAMOR=0` rollback and check for `X connection to :1 broken`.
  Acceptance: 3D X11 app gets hardware renderer, rollback works, logs recorded.
- [ ] **GPU-02** — Verify Adreno generation matrix (4xx/5xx/6xx/7xx):
  `TU_DEBUG` defaults, low-end config, private Turnip/KGSL ICD selection, no
  `llvmpipe` on the normal path. Acceptance: device/GPU results table in
  `PROGRESS.md`.

## P1 — Important follow-up

### Installation, HWA, and desktop

- [ ] **SETUP-04** — Add/execute repeatable static smoke checks for shell
  syntax, helper idempotence, prebuilt/source presence, and `meson install`
  output; document exact commands in README/PROGRESS.
- [ ] **HWA-01** — Verify persistent HWA wrappers (`godot`, `blender`,
  `zen-browser`/`firefox`, terminal/menu PATH) on the current device: explicit
  user flags preserved, `$PREFIX/bin` untouched, user config untouched.
- [ ] **HWA-02** — Verify X11 Vulkan WSI behavior with `MESA_VK_WSI_DEBUG=sw`
  and the patched Xwayland; document stability/performance trade-off and any
  fallback/override policy.
- [ ] **GPU-03** — Verify `/dev/kgsl-3d0`-absent and `MANGO_XWAYLAND_GLAMOR=0`
  fallback paths: stock Xwayland, no indirect GLX, Godot/Blender behavior, and
  clear diagnostics.
- [ ] **NOCT-01** — On a device where Noctalia is wanted, run
  `./install-noctalia-termux.sh --check`, verify patched kopper `libEGL`,
  native runtime launcher, rootfs/glibc isolation, and live session smoke.
  Verify MangoWM still works with Noctalia absent.
- [ ] **AUDIO-01** — Verify `session-audio.sh` reuse/fail-soft behavior and
  `setup-cava-mpd.sh` idempotence on the current device.

### Documentation and reproducibility

- [ ] **DOC-01** — Keep README/README_ru, TERMUX_NOCTALIA/TERMUX_NOCTALIA_ru,
  and SPECS/TODO/PROGRESS EN/RU pairs in structural and factual parity; update
  README links and commands whenever behavior changes.
- [ ] **DOC-02** — Record a real device matrix in PROGRESS (Android version,
  SDK, device/SoC, GPU, `/dev/kgsl-3d0`, session/result) for all tested
  devices, including Android 15/16 coverage.
- [ ] **DOC-03** — Clarify/document the current Adreno-only README statement
  against the owner's equal-GPU target, and update both languages once
  `GPU-01` defines the support matrix.

## P2 — Later / quality

- [ ] **CLEAN-01** — Consolidate duplicated environment logic where safe
  (without breaking the helper fallbacks used by installed standalone wrappers)
  and document the single source of truth.
- [ ] **TEST-01** — Evaluate adding a lightweight local smoke script for
  non-GPU checks (syntax, helper idempotence, SLR interpreter count, pressure
  vessel help, wrapper env/bypass); keep heavy game/desktop tests manual.
- [ ] **PERF-01** — Measure and document HWA/Xwayland/game performance and
  startup stability on the reference device; do not publish estimates.
- [ ] **BENCH-01** — Verify benchmark helper tooling (`install-benchmark-fixes.sh`,
  native glmark2/vkmark) if it remains supported, or mark it experimental with
  exact setup requirements.

## Backlog / open questions for the owner

- [ ] Confirm the final definition of "equal GPU support": equal feature set on
  all GPUs, or Adreno as reference plus documented best-effort support? The
  current specification targets equal support; implementation is still
  Adreno/KGSL-only.
- [ ] Decide when to push documentation/code directly to `main` versus waiting
  for owner testing; confirm before commit/push whenever not stated.
- [ ] Decide whether the external `LD_PRELOAD` wrapper-interpreter warning
  needs a static-launcher fix or is acceptable outside the game process.
- [ ] Confirm the target device list for Android 15/16 and non-Adreno live
  testing.

## Done (recent)

- [x] **STEAM-00** — Idempotent Steam Termux fixups helper with openat2 shim,
  game env, `LD_PRELOAD` cleanup, and SLR ELF/RPATH patch (`ea8f4bc`, `6d6c0de`).
- [x] **STEAM-00A** — Pressure-vessel root shim, `_v2-entry-point` bypass, and
  `PRESSURE_VESSEL_NO_BWRAP=1` integration; verified `--help` exit 0 and zero
  bad AArch64 interpreters (`6d6c0de`).
- [x] **XW-00** — KGSL glamor/DRI3 Xwayland builder integrated into
  setup/update/session and enabled by default with rollback (`1a41c55`,
  `0acd6f0`).
- [x] **HWA-00** — Unified native client HWA environment, persistent wrappers,
  and software-fallback refusal (`94aafb2`, `0ce8791`, `74f551e`, `89eac95`).
- [x] **DOC-00** — Created initial bilingual SPECS/TODO/PROGRESS handoff
  documents (this change).
