[English](PROGRESS.md) | [Русский](PROGRESS_ru.md)

# Mango Termux — Прогресс и передача контекста

| Поле | Значение |
|---|---|
| Обновлено | 2026-12-24 |
| Базовая версия кода | `main` на `6d6c0de`; комплект документации добавлен поверх |
| Эталонное окружение | Android 16 / SDK 36, `aarch64`, Qualcomm `pineapple`, Adreno 735, `/dev/kgsl-3d0` присутствует |
| Связанные документы | [SPECS_ru.md](SPECS_ru.md), [TODO_ru.md](TODO_ru.md), [README_ru.md](README_ru.md) |
| Английская версия | [PROGRESS.md](PROGRESS.md) |

Статусы: **verified** — команда выполнена и вывод наблюдался в этой сессии;
**implemented (inferred)** — есть в коде/истории, но не перепроверено live в
этом проходе; **pending** — ещё не проверено/не записано; **blocked** — ожидает
решения или зависимости.

## Снимок состояния

- В `main` находится порт Termux на MangoWM `0.19.11` с HWA KGSL/Turnip + Zink,
  KGSL glamor Xwayland, помощниками нативной Noctalia, исправлениями Steam
  Termux и идемпотентной интеграцией помощников в setup/update.
- Последние изменения кода — исправления Steam Termux (`ea8f4bc`) и обход
  pressure-vessel/SLR glibc shim/root-shim (`6d6c0de`); оба коммита в
  `origin/main`.
- Текущий профиль установки: `MANGO_X11_CMD=termux-x11-extra`,
  `MANGO_WITH_NOCTALIA=0`, `MANGO_WITH_PATCHES=1`, `MANGO_DRIVER=freedreno`.
- Noctalia сейчас отключена в профиле; MangoWM работает независимо от неё.
- Комплект документации для передачи контекста (`SPECS`, `TODO`, `PROGRESS`
  EN/RU) добавляется в этом проходе; ссылки в README обновляются вместе с ним.

## Статус подсистем

| Подсистема | Статус | Доказательства / примечания | Следующее действие |
|---|---|---|---|
| Композитор MangoWM (`0.19.11`) | **implemented (inferred)**; версия/CLI проверены | `mango-termux --version` печатает `mango-termux 0.19.11`, установленный `mango` сообщает `0.19.11(ea8f4bc)`; `mango -p` завершается с кодом 0 | Провести свежий live-smoke рабочего стола/перезапуска и сохранить логи на Android 16 |
| Нативное клиентское HWA-окружение / постоянные обёртки | **implemented (inferred)**; CLI-проверка выполнена | `mango-termux --gpu-probe --check` выходит с кодом 0: Adreno 735 KGSL=yes, `GL_RENDERER: zink Vulkan 1.4(Turnip Adreno (TM) 735)`, `HWA: hardware rendering active`; код обёрток в `client-env.sh`/`setup-hwa-wrappers.sh` | Live-проверить обёртки Godot/Blender/Gecko; убедиться в отсутствии программного fallback |
| KGSL Mesa / патченный Xwayland | **implemented (inferred)**; проверка установки выполнена | `build-xwayland-kgsl.sh --check` → `Xwayland 24.1.15 (KGSL) is up to date`; `$PREFIX/opt/mesa-kgsl` и `$PREFIX/opt/xwayland-kgsl` существуют | Live-smoke 3D X11 + откат (`XW-01`); проверить fallback без KGSL |
| Скрипты setup/update | **implemented (inferred)**; синтаксис проверен | Все shell-скрипты проходят `bash -n`; `meson install -C build` успешно выполнен при проверке исправлений Steam | Свежий smoke `setup.sh --yes`, `--from-profile`, повторного запуска и `update.sh` (`SETUP-01`/`02`) |
| Исправления Steam / Proton / SLR | **verified** для статики/помощника; **pending** реальный запуск игры | См. журнал доказательств: 0 плохих AArch64-интерпретаторов, оба `pressure-vessel-* --help` с кодом 0, помощник идемпотентен, игровое окружение и обход проверены | Запустить Isaac (250900) + другую игру end-to-end (`STEAM-01`) |
| Noctalia (опционально) | **pending / сейчас отключена** | В профиле `MANGO_WITH_NOCTALIA=0`; `mango-termux --doctor` сообщает `Noctalia: disabled`; код установщика/runtime есть | Опционально выполнить `install-noctalia-termux.sh --check` и live-smoke на устройстве, где нужна Noctalia (`NOCT-01`) |
| Аудио / cava-mpd | **implemented (inferred)** | Присутствуют `session-audio.sh`, `setup-cava-mpd.sh`, `cava-mango`; live-проверка в этом проходе не выполнялась | Выполнить `AUDIO-01` на устройстве |
| Инструменты конфигурации | **implemented (inferred)** | Есть `fix-mango-config.sh`, конфиги по умолчанию и документация; `mango -p` проверен на текущем конфиге | Запустить проверку миграции/dry-run при необходимости изменения конфига |
| Паритет не-Adreno GPU | **pending / пробел** | Цель владельца — равная поддержка GPU; текущие README и реализация только Adreno/KGSL | Спланировать/реализовать `GPU-01`; согласовать документацию (`DOC-03`) |
| Документация/спецификации | **verified (структура)**; наполнение продолжается | Добавлены шесть двуязычных handoff-файлов и ссылки из README; проверено 90 относительных Markdown-ссылок, 0 отсутствует; заголовки всех трёх пар EN/RU совпадают | Обновлять после каждого smoke; перепроверять ссылки/паритет перед коммитами документации |

## Что работает / что не работает

### Проверено в этом проходе

- Синтаксис shell для `setup.sh`, `update.sh`, `build-termux.sh`, `run-mango.sh`,
  `install-noctalia-termux.sh`, `termux-compat/*.sh`, `noctalia-exec`,
  `noctalia-terminal`, `cava-mango`: все `bash -n` OK.
- `mango -p`: код 0.
- `mango-termux --version`: `mango-termux 0.19.11`, бинарник `mango 0.19.11(ea8f4bc)`.
- `mango-termux --doctor`: код 0; `X11 backend command: termux-x11-extra`,
  `Renderer: turnip`, `Driver: freedreno`, `Noctalia: disabled`.
- `mango-termux --gpu-probe --check`: код 0; аппаратный рендеринг активен на
  Adreno 735, KGSL=yes, `zink Vulkan 1.4(Turnip Adreno (TM) 735)`.
- `build-xwayland-kgsl.sh --check`: установленный KGSL Xwayland 24.1.15 актуален.
- `meson compile -C build` и `meson install -C build`: успешно при проверке
  исправлений Steam (код 0); установленные помощник/предсобранные артефакты
  совпадают с копиями репозитория.
- Помощник Steam идемпотентен: два последовательных запуска установленного
  помощника дали одинаковые хеши (`run1=0 run2=0`, `IDEMPOTENT_OK`).
- В обоих каталогах SteamLinuxRuntime не осталось AArch64 ELF с PT_INTERP
  `/lib/ld-linux-aarch64.so.1`:
  - `SteamLinuxRuntime_4-arm64`: 1114 AArch64 ELF, `bad=0`, `patched=340`
  - `SteamLinuxRuntime_4`: 49 AArch64 ELF, `bad=0`, `patched=28`
- `pressure-vessel-wrap --help` и `pressure-vessel-unruntime --help` завершаются
  с кодом 0 для обоих `SteamLinuxRuntime_4-arm64` и `SteamLinuxRuntime_4` при
  запуске с `env -u LD_PRELOAD` (только нефатальное предупреждение о домашнем
  каталоге).
- `steam-launch-wrapper` экспортирует игровые переменные Mesa/KGSL/Zink/Turnip/
  Vulkan, `PRESSURE_VESSEL_NO_BWRAP=1` и удаляет
  `/no/such/gameoverlayrenderer.so` из окружения дочернего процесса.
- Обход `_v2-entry-point` SLR завершается с кодом 0, напрямую запускает целевую
  команду и пишет `pressure_vessel_bypass=1` в лог обёртки.
- `PRESSURE_VESSEL_NO_BWRAP=1` присутствует в `$PREFIX/bin/steam`,
  `run-steam-tgcompat.sh` и `steam-launch-wrapper`.
- Проверка структуры документации: 90 относительных Markdown-ссылок в шести
  новых документах и парах README, 0 отсутствует; структура заголовков
  SPECS/TODO/PROGRESS EN/RU совпадает.

### Ожидает / ещё не проверено

- Реальный end-to-end запуск The Binding of Isaac: Rebirth (AppID `250900`) и
  ещё одной игры после исправления; нужно сохранить логи (`STEAM-01`).
- Свежие end-to-end запуски `setup.sh` и `update.sh` на чистом/текущем
  устройстве (`SETUP-01`, `SETUP-02`); не запускать `update.sh` с
  незакоммиченными документами, так как он сбрасывает отслеживаемые файлы к
  origin.
- Live-запуск/перезапуск рабочего стола MangoWM и проверка логов в этом проходе
  документации; выполнялись только проверки версии/doctor/gpu-probe/конфига.
- Live-smoke 3D X11 и отката (`XW-01`), HWA-обёрток (`HWA-01`), аудио
  (`AUDIO-01`), Noctalia (`NOCT-01`).
- Реализация/проверка паритета не-Adreno GPU (`GPU-01`); текущий README всё ещё
  говорит только про Adreno.
- Записи матрицы нескольких устройств Android 15/16 (`DOC-02`).

## Журнал доказательств (2026-12-24)

Команды показаны с переменными `$PREFIX`/`$HOME`/`$C` вместо локальных путей.
Неизменённая базовая версия кода: `main @ 6d6c0de`.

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

$ $PREFIX/libexec/mango-termux/steam-termux-fixups.sh --quiet --launch  # дважды
run1=0 run2=0
IDEMPOTENT_OK

$ python3 (подсчёт AArch64 ELF PT_INTERP в обоих каталогах SLR)
SteamLinuxRuntime_4-arm64 aarch64_elf 1114 bad 0 patched_tgcompat 340
SteamLinuxRuntime_4 aarch64_elf 49 bad 0 patched_tgcompat 28

$ env -u LD_PRELOAD <SLR pressure-vessel-wrap|pressure-vessel-unruntime> --help
все четыре команды: rc=0, первая строка "Usage:"
наблюдалось нефатальное предупреждение:
  W: Cannot open current home directory "...": Unable to open "/data": No such file or directory

$ env LD_PRELOAD=/no/such/gameoverlayrenderer.so \
    $HOME/.local/share/steam-arm64-termux/steam-sdkarm64/steam-launch-wrapper -- $PREFIX/bin/env
rc=0
окружение ребёнка содержит: PRESSURE_VESSEL_NO_BWRAP=1, MESA_LOADER_DRIVER_OVERRIDE=zink,
GALLIUM_DRIVER=zink, TU_DEBUG=noconform, LIBGL_DRIVERS_PATH=.../lib/dri,
GBM_BACKENDS_PATH=.../lib/gbm, VK_ICD_FILENAMES/VK_DRIVER_FILES=...freedreno_icd...
LD_PRELOAD ребёнка: отсутствует

$ STEAM_COMPAT_DATA_PATH=<tmp> \
    steam-launch-wrapper -- <SLR>/_v2-entry-point --verb=waitforexitandrun -- $PREFIX/bin/env
rc=0
pressure_vessel_bypass=1  (записано в steam-launch-wrapper-termux.log)

$ getprop ro.build.version.release; getprop ro.build.version.sdk; uname -m
16
36
aarch64
/dev/kgsl-3d0 присутствует
```

Известная особенность: при запуске `steam-launch-wrapper` с намеренно
несуществующим внешним `LD_PRELOAD` интерпретатор glibc-bash выводит одну
строку `ld.so ... cannot be preloaded ... ignored` **до** старта скрипта;
окружение ребёнка/игры всё равно очищается. Это отслеживается в `STEAM-02` для
решения (статический очищающий лаунчер или допустимое однократное
предупреждение обёртки). Кроме того, прямой `pressure-vessel-wrap --help` из
Termux-shell, экспортирующего Bionic `LD_PRELOAD`, падает до старта бинарника;
для прямой проверки используйте `env -u LD_PRELOAD`. Сам
`pressure-vessel-unruntime` обрабатывает окружение самостоятельно.

## Хронология

| Дата | Коммит(ы) | Изменение |
|---|---|---|
| 2026-12-06 | `e105209`, `aca8fbb`, `7ff087a` | Отключение dmabuf-пробинга GTK4/ошибок KGSL, обработка флагов лаунчера до настройки сессии |
| 2026-12-07 | `4f674ee` | Запуск приложений ArtCraft внутри сессии |
| 2026-12-11 | `8bc0cbc`, `afa5357`, `2ea37be`, `e0ecaa9`, `ec4f8df` | Стабильность surface/GLX Xwayland, аудио сессии/документация cava-mpd, следование IME/изменение размера и плавающие окна |
| 2026-12-13 | `2143feb`, `ab2937b` | Совместимость Godot/Blender с software-GL, возврат HWA Turnip/Zink для 3D-клиентов |
| 2026-12-14 | `f632f2d`, `4d97a9b` | Резервирование внешнего дисплея и очистка вложенных Xwayland; перезапуск при сбое `xdpyinfo` |
| 2026-12-16 | `677825f`, `8ea83bf` | Fallback Android 16 `wm size`, clamp вывода X11/IME resize (merge) |
| 2026-12-18 | `da83849`, `8dd59fc`, `74f551e`, `94aafb2`, `0ce8791`, `89eac95` | Сохранение переопределений окружения, отключение EGL-модификаторов на KGSL, отказ от программного GL fallback, единое нативное клиентское HWA-окружение, постоянные обёртки, хуки setup/update/документация |
| 2026-12-20 | `1a41c55`, `0acd6f0` | Сборщик KGSL glamor/DRI3 Xwayland и включение по умолчанию с откатом |
| 2026-12-21 | `ea8f4bc`, `6d6c0de` | Идемпотентные исправления Steam Termux; обход pressure-vessel, патч загрузчика/RPATH SLR, root/openat2 shim, игровое окружение/очистка `LD_PRELOAD`; запушено в `main` |
| 2026-12-24 | проход документации | Добавлен двуязычный комплект SPECS/TODO/PROGRESS и ссылки из README |

## Блокеры, риски и необходимые решения

- **Реальный запуск игры всё ещё ожидается.** Статические проверки/помощник
  проходят, но нужно запустить Isaac и ещё одну игру, чтобы подтвердить
  исчезновение исходных ошибок Mesa/pressure-vessel в реальной игре.
- **Паритет GPU — пробел спецификации/реализации.** Владелец хочет равную
  поддержку GPU; текущий код, аппаратные проверки и README ориентированы только
  на Adreno/KGSL. Нужно определить точное определение паритета и
  реализовать/согласовать документацию (`GPU-01`, `DOC-03`).
- **Предупреждение внешнего `LD_PRELOAD` обёртки.** Решить, важно ли одно
  glibc-предупреждение до старта скрипта в реальных логах; если да — добавить
  статический очищающий лаунчер (`STEAM-02`).
- **Узкое live-покрытие.** Текущее эталонное устройство — Android 16 Adreno 735;
  результаты на нескольких устройствах Android 15/16 и не-Adreno пока не
  записаны (`DOC-02`, `GPU-01`).
- **Noctalia отключена в текущем профиле.** Опциональный runtime/rootfs
  реализован, но в этом проходе не перепроверен; тестировать при необходимости
  (`NOCT-01`).
- **`update.sh` сбрасывает отслеживаемые файлы** к `origin/<branch>`; перед
  запуском нужно закоммитить или спрятать локальные изменения. Текущие
  документы нужно закоммитить/запушить или сохранить перед smoke обновления.
- **Политика git/push:** владелец просил уточнять, если предпочтение по
  контролю версий не указано; подтверждать ожидания по ветке/push перед
  будущими коммитами/push.

## Рекомендуемые следующие шаги

1. Закоммитить/проиндексировать документацию по предпочтению владельца;
   подтвердить политику push.
2. Выполнить `STEAM-01`: запустить The Binding of Isaac + другую игру из MangoWM
   и записать логи/версии сборки.
3. Выполнить live-smoke `XW-01` и `HWA-01`; записать откат
   `MANGO_XWAYLAND_GLAMOR=0` и убедиться в отсутствии `llvmpipe`.
4. Проверить `SETUP-01`/`SETUP-02` в одноразовом checkout/worktree и записать
   коды выхода, состояние профиля и идемпотентность.
5. Начать проектирование паритета GPU (`GPU-01`); обновить README/SPECS/TODO
   после решения по матрице поддержки.
6. Обновлять этот файл (и русскую копию) каждыми новыми командами/результатами;
   синхронизировать статусы `TODO`.

## Чек-лист передачи сессии

- [ ] Прочитать `SPECS` и `TODO` на удобном языке.
- [ ] Проверить `git status --short --branch` и `git log --oneline -10`.
- [ ] Подтвердить политику коммита/push, если владелец её ещё не указал.
- [ ] Выбрать следующий P0-пункт из `TODO.md` и выполнить применимый live-smoke.
- [ ] Записать команды, контекст устройства/Android, ключевой вывод и пометки
  `pending`/`inferred` в оба файла `PROGRESS.md` и `PROGRESS_ru.md`.
- [ ] Сохранить паритет структуры и фактов EN/RU перед завершением сессии.
