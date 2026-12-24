[English](SPECS.md) | [Русский](SPECS_ru.md)

# Mango Termux — Спецификация проекта

| Поле | Значение |
|---|---|
| Статус | Активна |
| Базовая версия | `main` на `6d6c0de` (код); этот комплект документации поддерживается отдельно |
| Версия порта | MangoWM `0.19.11` |
| Цель | Нативный порт MangoWM для Termux/Android с опциональной Noctalia, аппаратным ускорением и поддержкой Steam/игр |
| Связанные документы | [TODO_ru.md](TODO_ru.md), [PROGRESS_ru.md](PROGRESS_ru.md), [README_ru.md](README_ru.md) |
| Английская версия | [SPECS.md](SPECS.md) |

Нормативные слова: **MUST** (должен), **MUST NOT** (не должен), **SHOULD**
(следует), **MAY** (может).

## 1. Назначение и область действия

`mango-termux` превращает установку Termux на Android в работоспособный
Wayland-десктоп без PRoot во время работы. Проект также предоставляет
воспроизводимый установщик, аппаратное ускорение для поддерживаемого
GPU-стека, опциональную нативную оболочку Noctalia и исправления
совместимости, необходимые для запуска Steam/Proton и Linux-игр.

Эта спецификация — общий контракт для следующего сопровождающего или
AI-агента. Она описывает предполагаемый продукт, границы подсистем, интерфейсы,
инварианты и критерии приёмки. Текущий статус реализации и доказательства
находятся в [PROGRESS_ru.md](PROGRESS_ru.md); открытые задачи и приоритеты —
в [TODO_ru.md](TODO_ru.md).

## 2. Цели

У проекта пять основных целей:

- **G1 — Wayland-десктоп в Termux.** Предоставить нативную сессию MangoWM внутри
  Termux:X11 с вложенной Wayland-сессией, вложенным Xwayland, рабочим вводом/
  выводом и лаунчером `mango-termux`.
- **G2 — Игры и Steam/Proton.** Обеспечить корректный запуск и рендеринг Steam,
  SteamLinuxRuntime, Proton, Box64 и Linux-игр в целевом окружении Android/
  Termux с минимальными ручными правками для каждой игры или без них.
- **G3 — Аппаратное ускорение.** Обеспечить рабочее HWA на Adreno/KGSL
  (Turnip + Zink, KGSL glamor Xwayland при наличии) и изолировать окружения
  графики композитора, нативных клиентов и Noctalia друг от друга.
- **G4 — Установка и обновление.** Предоставить повторяемый, идемпотентный и
  устойчивый к ошибкам процесс установки и обновления для пользователей и
  разработчиков.
- **G5 — Цель по паритету GPU.** Долгосрочная цель владельца — равная поддержка
  других GPU, а не только Adreno/KGSL. Текущий код и README всё ещё
  ориентированы на Adreno/KGSL; поддержка не-Adreno — явный пробел реализации,
  отслеживаемый в [TODO_ru.md](TODO_ru.md).

## 3. Целевое окружение

Проект MUST работать в следующем базовом окружении:

- **ОС:** Android 15/16 на `aarch64` Termux. Текущее эталонное тестовое
  устройство работает на Android 16 (SDK 36). Для live-smoke доступны несколько
  Android-устройств/версий; каждый зафиксированный результат MUST указывать
  версию Android, устройство, GPU/SoC и наличие `/dev/kgsl-3d0`.
- **Среда выполнения:** обычный Termux, без root и без модификаций системного
  раздела.
- **Графический стек:** Termux:X11 как внешний X11-хост; MangoWM использует
  X11-backend wlroots и создаёт вложенную Wayland-сессию с вложенным Xwayland
  для X11-приложений.
- **GPU:** Adreno/KGSL — текущая эталонная реализация. Mali/Panfrost и другие
  GPU входят в цель паритета, но пока не подтверждены текущей реализацией
  этой спецификации.
- **Опциональные компоненты:** Noctalia (Arch rootfs используется только как
  источник бинарников/библиотек), cava/mpd для аудиовизуализации, исправления
  совместимости Steam/Proton и вспомогательные инструменты/бенчмарки.
- **Опциональные пакеты хоста:** `glibc-runner`, `proot-distro` (только для
  начальной загрузки rootfs/обновления пакетов), форк `wlroots-termux` для
  Noctalia и стандартные пакеты Termux для базового композитора.

## 4. Вне области действия и ограничения

- **Без root и системных модификаций.** Проект MUST NOT требовать root,
  Magisk, кастомную прошивку, доступную на запись `/system` или системные
  патчи.
- **Без PRoot для работы MangoWM.** MangoWM и его путь запуска MUST работать как
  обычные процессы Termux. Rootfs может использоваться только как источник
  бинарников, библиотек и ассетов для Noctalia.
- **Не жертвовать данными и конфигурацией пользователя.** Установщики и
  обновляторы MUST сохранять пользовательскую конфигурацию, MUST делать
  однократную резервную копию при изменении пользовательских файлов и MUST быть
  безопасными для многократного запуска.
- **Мягкая деградация опциональных функций.** Отсутствие опциональных
  компонентов (Noctalia, аудиодемона, Steam, инструментов бенчмарков,
  GPU-функции) SHOULD приводить к предупреждению и оставлять базовый композитор
  работоспособным.
- **Без ложных заявлений.** Опубликованное поведение и числа MUST исходить из
  закоммиченного кода/тестов или записанных live-наблюдений. Непроверенное
  состояние MUST помечаться как `inferred` или `pending`.
- **Паритет документации.** У каждого поддерживаемого документа верхнего уровня
  есть английская и русская версии; обе MUST описывать одинаковую структуру и
  факты.
- **Гигиена публичного репозитория.** Не коммитить секреты, локальные пути
  машины, детали приватной инфраструктуры и персональные данные.

## 5. Архитектура

В общем виде:

```text
Android / Termux (aarch64, Bionic + опциональный glibc-стек)
└── Termux:X11 (внешняя Android-поверхность / X11-дисплей)
    └── mango (X11-клиент Termux:X11; X11-backend wlroots)
        ├── вложенная Wayland-сессия (симлинки mango-wlcompat в XDG_RUNTIME_DIR)
        │   ├── нативные Wayland-клиенты Termux (Zink/Turnip, HWA-обёртки)
        │   ├── опциональная нативная Noctalia (glibc loader + приватный runtime.env)
        │   └── вложенный Xwayland (:1 или следующий свободный дисплей)
        │       └── X11-приложения / Godot / Blender / UI Steam / игры
        └── помощники сессии: аудио, HWA-окружение, обёртки, конфиг, логи
```

Steam и Proton — пользовательские клиенты/приложения, запускаемые из сессии.
Исправления Steam Termux патчат установленные файлы Steam/Proton/
SteamLinuxRuntime на месте и направляют запуск игр через Termux-обёртку
`steam-launch-wrapper` без опоры на pressure-vessel/bwrap на Android.

### 5.1 Карта компонентов

| Компонент | Ключевые пути | Ответственность |
|---|---|---|
| Ядро композитора | `src/`, `include/`, `meson.build`, `scenefx/` | Порт MangoWM 0.19.11, рендеринг, IPC, раскладки, конфиг |
| Лаунчер/сессия | `run-mango.sh` → `$PREFIX/bin/mango-termux` | Настройка сессии, restart/doctor/GPU probe, выбор Xwayland, изоляция окружения |
| Нативное HWA-окружение | `termux-compat/client-env.sh`, `setup-hwa-wrappers.sh` | Общее окружение клиентов и постоянные обёртки в `$PREFIX/libexec/mango-termux/hwa-bin` |
| KGSL-стек Mesa | `termux-compat/install-freedreno-kgsl.sh` | Изолированный стек Mesa/Turnip в `$PREFIX/opt/mesa-kgsl` |
| Патченный Xwayland | `termux-compat/build-xwayland-kgsl.sh`, `patches/xwayland-kgsl.patch` | Bionic Xwayland 24.1.15 с KGSL glamor/DRI3/GLX |
| Noctalia | `install-noctalia-termux.sh`, `termux-compat/noctalia-exec`, `noctalia-terminal`, `install-egl-kopper.sh`, `build-arch-turnip.sh` | Опциональная нативная оболочка, использующая Arch rootfs как источник |
| Аудио | `termux-compat/session-audio.sh`, `setup-cava-mpd.sh`, `cava-mango` | Единый PulseAudio сессии и интеграция cava/mpd |
| Исправления Steam/игр | `termux-compat/steam-termux-fixups.sh`, `steam-openat2-shim.c`, `steam-pv-root-shim.c`, `prebuilt/*` | Правки ELF/RPATH SLR, обход pressure-vessel/root-shim, игровое окружение, очистка `LD_PRELOAD` |
| Установка/обновление | `setup.sh`, `update.sh`, `build-termux.sh`, `meson.build` | Зависимости, профиль, сборка/установка, обновление интеграций |
| Документация | `README*.md`, `TERMUX_NOCTALIA*.md`, `SPECS*.md`, `TODO*.md`, `PROGRESS*.md`, `docs/` | Пользовательский обзор, подробные руководства, контракт/статус/handoff |

## 6. Требования к подсистемам

### 6.1 Композитор и запуск сессии

- `mango-termux` MUST запускать MangoWM внутри Termux:X11, экспортировать
  согласованное окружение сессии и создавать вложенный Wayland-сокет.
- Он MUST поддерживать `--help`, `--version`, `--doctor`/`--info`,
  `--gpu-probe` (вариант `--check`), `--restart` и проброс поддерживаемых
  опций MangoWM (`-d`, `-c`, `-s`, `-r`, `-p`). Неизвестные опции MUST
  отклоняться до настройки X11/сессии.
- Внешний дисплей Termux:X11 MUST NOT переиспользоваться или очищаться как
  вложенный Xwayland-дисплей. Xwayland MUST резервировать внешний дисплей и
  удалять устаревшие вложенные дисплеи.
- Размер вывода MUST следовать размеру хоста Android/Termux:X11; изменение
  размера из-за IME/клавиатуры SHOULD корректировать видимую рабочую область,
  не заставляя клиентов перестраивать состояние вывода.
- Перезапуск MUST корректно останавливать старую сессию и сохранять
  диагностику работоспособной при сбое опциональных утилит (например,
  `xdpyinfo`).
- Композитор MUST NOT требовать root или PRoot и MUST хранить нативную
  конфигурацию сессии в `$HOME/.config/mango/` или стандартных путях Termux.

### 6.2 Рендеринг, HWA и Xwayland

- Путь Adreno по умолчанию MUST использовать Turnip/Zink (`freedreno`), а не
  llvmpipe/программный рендеринг. `llvmpipe` на обычном аппаратном пути —
  регрессия.
- Приватный KGSL-стек Mesa композитора (`$PREFIX/opt/mesa-kgsl`) MUST быть
  ограничен композитором/сессией там, где это требуется, и MUST NOT допускать
  утечку путей glibc/Noctalia в нативные Bionic-клиенты.
- Нативные клиенты получают единое окружение из `client-env.sh`: Zink/Turnip,
  без `LIBGL_ALWAYS_SOFTWARE`, `MESA_VK_WSI_DEBUG=sw` по умолчанию для
  стабильности X11 Vulkan и Bionic Freedreno ICD (не rootfs и не lvp/swrast
  манифесты). `MANGO_CLIENT_TU_DEBUG` MAY переопределять `TU_DEBUG`.
- При наличии `/dev/kgsl-3d0` патченный KGSL glamor Xwayland MUST выбираться по
  умолчанию, если он установлен, предоставляя X11-клиентам DRI3, Present и
  GLX. `MANGO_XWAYLAND_GLAMOR=0` MUST откатывать на стоковый no-glamor сервер с
  отключёнными indirect GLX/DRI3. `MANGO_XWAYLAND_GLAMOR=1` MUST явно запрашивать
  патченный сервер.
- Indirect GLX MUST NOT включаться (`LIBGL_ALWAYS_INDIRECT=1` /
  `MESA_GLX_FORCE_INDIRECT=1`), так как это воспроизводит ошибку
  `X connection to :1 broken`.
- Постоянные HWA-обёртки в `$PREFIX/libexec/mango-termux/hwa-bin` MUST сохранять
  явные пользовательские флаги и MUST NOT перезаписывать системные бинарники в
  `$PREFIX/bin` или пользовательский конфиг в `$HOME/.config`.
- **Паритет GPU (цель):** поддержка других GPU/не-Adreno MUST добавляться без
  поломки Adreno/KGSL. Реализация SHOULD избегать жёсткой привязки к KGSL как
  единственному GPU-пути и MUST документировать проверенные устройства/
  ограничения.

### 6.3 Установка и обновление

- `setup.sh` MUST поддерживать интерактивную установку, `--yes`, `--no-deps`,
  `--from-profile` (опционально `--with-deps`) и `--quiet`. Он MUST устанавливать
  зависимости, когда это разрешено, собирать/устанавливать MangoWM, сохранять
  выбранный профиль в `$PREFIX/etc/mango-termux/install.env` и применять
  интеграции.
- `update.sh` MUST получать/сбрасывать текущую ветку к её origin, пересобирать
  через `build-termux.sh`, устанавливать через Meson, повторно применять
  сохранённый профиль и обновлять опциональные помощники, даже если `setup.sh`
  пропущен. `--no-deps` MUST пропускать обновление системных пакетов. Он MUST
  предупреждать о локальных незакоммиченных изменениях перед сбросом
  отслеживаемых файлов.
- Все вспомогательные установщики и исправления MUST быть идемпотентными:
  повторные запуски MUST NOT менять хеши/права файлов или перезаписывать
  идентичное содержимое, когда ничего не изменилось.
- Резервные копии изменённых пользовательских файлов MUST создаваться один раз
  и не перезаписываться молча. Отсутствие опциональных утилит MUST приводить к
  предупреждению, а не к аварийному завершению рабочей установки.
- Предсобранные shim'ы/библиотеки MUST устанавливаться вместе с исходниками
  (для аудита и пересборки) и MUST иметь ожидаемые права исполняемых файлов/
  библиотек.

### 6.4 Режим Steam, Proton и Linux-игр

- Помощник исправлений Steam MUST запускаться при старте сессии/обновлении/
  запуске игры и быть идемпотентным.
- Все AArch64 ELF-бинарники в `SteamLinuxRuntime_4-arm64` и
  `SteamLinuxRuntime_4` с PT_INTERP `/lib/ld-linux-aarch64.so.1` MUST быть
  пропатчены на tgcompat-glibc loader Termux, а RPATH MUST включать
  `$STEAM_ROOT/steam-linux-libs`, `$STEAM_ROOT/tgcompat-glibc/current/lib` и
  `$PREFIX/glibc/lib` с сохранением существующих записей RPATH.
- `pressure-vessel-wrap --help` и `pressure-vessel-unruntime --help` MUST
  завершаться с кодом 0 для обоих каталогов runtime. Нефатальное предупреждение
  о домашнем каталоге допустимо; фатальные ошибки loader/bwrap — нет.
- Запуск игр MUST обходить pressure-vessel на Android:
  `steam-launch-wrapper` определяет путь `SteamLinuxRuntime*/_v2-entry-point`,
  пропускает аргументы обёртки до `--`, записывает `pressure_vessel_bypass=1` и
  напрямую `exec`-ит реальную команду. `PRESSURE_VESSEL_NO_BWRAP=1` MUST
  экспортироваться в лаунчере Steam, `run-steam-tgcompat.sh` и обёртке запуска
  игр.
- Игровое окружение Mesa/KGSL MUST задаваться для игр в `steam-launch-wrapper`:
  `$PREFIX/opt/mesa-kgsl/lib` в `LD_LIBRARY_PATH`,
  `LIBGL_DRIVERS_PATH=$PREFIX/opt/mesa-kgsl/lib/dri`,
  `GBM_BACKENDS_PATH=$PREFIX/opt/mesa-kgsl/lib/gbm`,
  `MESA_LOADER_DRIVER_OVERRIDE=zink`, `GALLIUM_DRIVER=zink`,
  `TU_DEBUG=noconform` и пути Freedreno ICD в `VK_ICD_FILENAMES` и
  `VK_DRIVER_FILES` (с запасным вариантом `$PREFIX/share/vulkan/icd.d`).
- `steamwebhelper` MUST NOT получать игровое KGSL/Zink-окружение; у него
  сохраняется собственное изолированное окружение запуска.
- Из `LD_PRELOAD`, передаваемого игре, MUST удаляться записи
  `gameoverlayrenderer.so` и несуществующие пути перед exec; если ничего не
  осталось, `LD_PRELOAD` MUST быть снят.
- Shim отображения `/proc/self/root` и openat2 shim MUST устанавливаться рядом с
  библиотеками Steam и добавляться только туда, где нужны; повторные запуски
  MUST NOT дублировать записи `NEEDED`.

### 6.5 Опциональная нативная Noctalia

- Noctalia MUST оставаться опциональной; MangoWM MUST работать без неё, без
  форка `wlroots-termux` и без патченного `libEGL`.
- Noctalia MUST работать нативно через glibc loader Termux; Arch rootfs MUST
  быть источником бинарников/библиотек/ассетов, а не runtime-контейнером PRoot.
- Установщик MUST проверять rootfs и glibc loader, устанавливать патченный
  Mesa `libEGL` (kopper/Zink), выбирать или собирать KGSL-совместимый Turnip,
  записывать `runtime.env`, устанавливать лаунчеры/ссылки на ассеты и
  идемпотентно интегрировать `mics.conf`, `config.conf` и `env.conf`.
- glibc-окружение rootfs Noctalia (`NOCTALIA_*`, пути rootfs EGL/Vulkan/GBM)
  MUST NOT попадать в нативные клиенты Termux или композитор; `noctalia-exec`
  MUST строить чистое нативное окружение для дочерних процессов.

### 6.6 Аудио и визуализация

- `session-audio.sh` MUST поддерживать один демон PulseAudio и источник monitor
  для сессии, переиспользовать существующий демон и мягко деградировать при
  ошибках.
- `setup-cava-mpd.sh` MUST идемпотентно настраивать FIFO mpd, FIFO-вход cava,
  fallback на PulseAudio monitor и обёртку `cava-mango`; он MUST NOT запускать/
  останавливать пользовательские сервисы и MUST завершаться с кодом 0, если
  опциональные пакеты отсутствуют.

### 6.7 Конфигурация и совместимость

- Порядок поиска конфигурации Mango MUST оставаться таким:
  `$HOME/.config/mango/config.conf`, `$HOME/.config/mango/config.toml`,
  `$PREFIX/etc/mango/config.conf`, `$PREFIX/etc/mango/config.toml`.
- `fix-mango-config.sh` MUST мигрировать устаревшие ключи/привязки с резервной
  копией, поддерживать dry-run и проверять через `mango -p`, если проверка явно
  не отключена.
- Возможности upstream MangoWM 0.19.11 (включая Workspace Overview) MUST
  оставаться доступными, если несовместимость с Termux явно не документирована.

### 6.8 Документация и передача контекста

- У `SPECS.md`, `TODO.md` и `PROGRESS.md` MUST быть парные версии `*_ru.md` с
  эквивалентной структурой и фактами.
- `README.md` / `README_ru.md` MUST ссылаться на эти документы и оставаться в
  соответствии с пользовательскими командами.
- Каждое изменение MUST обновлять `PROGRESS.md` (и `TODO.md` при изменении
  области работ) с точными командами/результатами либо помечать пункт как
  `pending`/`inferred`.

## 7. Контракты и интерфейсы

### 7.1 Пользовательские команды

| Команда | Контракт |
|---|---|
| `mango-termux` | Запуск сессии MangoWM внутри Termux:X11 |
| `mango-termux --restart` | Перезапуск работающей сессии |
| `mango-termux --doctor` / `--info` | Вывод диагностики окружения без запуска сессии |
| `mango-termux --gpu-probe [--check]` | Проверка GPU/ICD/реального GL-рендерера; `--check` падает при программном рендерере |
| `mango-termux --version` | Вывод версии обёртки, установленного бинарника Mango и версии |
| `bash setup.sh [--yes] [--no-deps] [--from-profile] [--with-deps] [--quiet]` | Установка/обновление и сохранение профиля |
| `bash update.sh [--no-deps]` | Fetch, пересборка, переустановка, повторное применение профиля |
| `mango -p` | Проверка конфигурации Mango |
| `bash termux-compat/fix-mango-config.sh [--dry-run]` | Миграция старого конфига с резервной копией |
| `bash termux-compat/build-xwayland-kgsl.sh [--check] [--force]` | Сборка/проверка/установка патченного KGSL Xwayland |
| `bash termux-compat/install-freedreno-kgsl.sh [--check] [--force]` | Установка/проверка приватного KGSL-стека Mesa |
| `bash termux-compat/setup-cava-mpd.sh [--quiet]` | Настройка интеграции mpd/cava |
| `./install-noctalia-termux.sh [--check] [--rootfs PATH]` | Опциональная установка/проверка Noctalia |
| `noctalia [--diagnose]` | Запуск или диагностика нативной Noctalia |
| `$PREFIX/libexec/mango-termux/steam-termux-fixups.sh [--quiet] [--launch]` | Идемпотентное применение/обновление исправлений Steam Termux |

### 7.2 Важные пути

| Путь | Назначение |
|---|---|
| `$PREFIX/bin/mango-termux` | Установленный единый пользовательский лаунчер |
| `$PREFIX/bin/mango`, `mmsg`, `mangonag` | Бинарники композитора, IPC и уведомлений |
| `$PREFIX/etc/mango-termux/install.env` | Основной сохранённый профиль установки |
| `$PREFIX/etc/mango-termux/setup.conf` | Устаревший fallback профиля |
| `$PREFIX/libexec/mango-termux/` | Приватные помощники, shim'ы, обёртки, runtime-данные |
| `$PREFIX/libexec/mango-termux/hwa-bin/` | Сгенерированные постоянные HWA-обёртки клиентов |
| `$PREFIX/libexec/mango-termux/steam-termux-fixups.sh` | Установленный помощник исправлений Steam |
| `$PREFIX/opt/mesa-kgsl/` | Приватный стек Mesa/Turnip для Adreno/KGSL |
| `$PREFIX/opt/xwayland-kgsl/bin/Xwayland` | Патченная KGSL glamor Xwayland-обёртка |
| `$PREFIX/opt/xwayland-kgsl/stamp` | Штамп актуальности сборки/патча |
| `$PREFIX/tmp/mango-session.env` | Экспортированное окружение сессии для клиентов |
| `$PREFIX/tmp/mango-session.log` | Лог сессии |
| `$PREFIX/tmp/termux-x11.log` | Лог Termux:X11 |
| `$XDG_RUNTIME_DIR/mango-wlcompat/` | Симлинки совместимости версий soname Wayland |
| `$PREFIX/glibc/` | Runtime/loader glibc Termux |
| `$PREFIX/libexec/mango-termux/vulkan/icd.d/` | Приватные glibc Vulkan ICD-манифесты Noctalia |
| `$PREFIX/share/vulkan/icd.d/` | Нативные Bionic Vulkan ICD-манифесты |
| `$HOME/.local/share/steam-arm64-termux/` | Корень Steam Termux, используемый исправлениями |
| `$HOME/.config/mango/` | Пользовательская конфигурация Mango |

### 7.3 Переменные окружения

| Переменная | Назначение / область |
|---|---|
| `PREFIX` | Префикс Termux; по умолчанию `/data/data/com.termux/files/usr` |
| `XDG_RUNTIME_DIR` | Каталог runtime/сокетов; при необходимости по умолчанию `$PREFIX/tmp` |
| `MANGO_BACKEND` | `x11` (по умолчанию), `wayland` или `headless` |
| `MANGO_X11_DISPLAY` | Внешний дисплей Termux:X11 (по умолчанию `$DISPLAY` или `:0`) |
| `MANGO_BIN` | Явное переопределение бинарника Mango |
| `MANGO_TERMUX_RENDERER` | `turnip` (по умолчанию), `ahb` или `pixman` |
| `MANGO_TERMUX_GPU` | Совместимый алиас: `1`=ahb, `0`=pixman, `turnip`/`zink`=turnip |
| `MANGO_XWAYLAND_GLAMOR` | `auto` по умолчанию; `1` — принудительно патченный KGSL Xwayland; `0` — откат |
| `MANGO_X11_INPUT_PREFS` | Настройки ввода Termux:X11 (по умолчанию `touchMode:1`) |
| `MANGO_GTK_NO_DMABUF` | По умолчанию `1`; добавляет защиты `gl-no-dmabuf`/`dmabuf` для KGSL |
| `MANGO_RESTART` | `1` — остановить работающую сессию перед запуском |
| `MANGO_CLIENT_TU_DEBUG` | Переопределяет `TU_DEBUG` клиентов (по умолчанию `noconform`) |
| `MANGO_X11_CMD` | Сохранённая команда X11-сервера (`termux-x11` или `termux-x11-extra`) |
| `MANGO_WITH_NOCTALIA`, `MANGO_WITH_PATCHES`, `MANGO_DRIVER` | Сохранённые выборы профиля установки |
| `PRESSURE_VESSEL_NO_BWRAP` | Устанавливается в `1` для дерева процессов Steam/игр |
| `MESA_LOADER_DRIVER_OVERRIDE`, `GALLIUM_DRIVER`, `TU_DEBUG` | Выбор HWA для игр/нужного стека; не допускать утечки rootfs/software-пинов |
| `LD_LIBRARY_PATH`, `LIBGL_DRIVERS_PATH`, `GBM_BACKENDS_PATH`, `VK_ICD_FILENAMES`, `VK_DRIVER_FILES` | Ограничены соответствующим стеком; игровая обёртка использует KGSL-значения |
| `NOCTALIA_*` | Приватны для лаунчера rootfs Noctalia; никогда не передаются нативным клиентам |

### 7.4 Инварианты

1. **Без root и модификаций системы.**
2. **Ни один процесс PRoot не запускает композитор или runtime Noctalia.**
3. **Идемпотентность исправлений:** повторный запуск не меняет содержимое/права.
4. **Изоляция:** пути Noctalia/glibc/rootfs никогда не попадают в нативные
   Bionic-клиенты; игровое KGSL-окружение не попадает в `steamwebhelper`.
5. **Без программного fallback на обычном HWA-пути:** `llvmpipe`/
   `LIBGL_ALWAYS_SOFTWARE` не должны выбираться; программный рендеринг — только
   явный/запасной путь.
6. **Без indirect GLX** на пути KGSL Xwayland.
7. **Данные пользователя сохраняются:** однократные резервные копии; без
   разрушительной перезаписи конфига без backup.
8. **Fail toward the original:** преобразование/исправление, которое не может
   разобрать или установить файл, оставляет оригинал и предупреждает.
9. **Опциональные функции мягко деградируют.**
10. **Двуязычный паритет и дисциплина доказательств** для документации.

## 8. Проверка и приёмка

Задача считается выполненной только после статических проверок и применимого
live-smoke на текущем наборе устройств. Доказательства MUST фиксироваться в
[PROGRESS_ru.md](PROGRESS_ru.md) с точными командами и ключевым выводом; всё,
что не запускалось, MUST помечаться как `inferred` или `pending`.

### 8.1 Обязательные проверки по типу изменения

- **Изменения shell/помощников:** `bash -n` для изменённых скриптов;
  `git diff --check`; проверка идемпотентности повторным запуском (хеши
  содержимого/прав стабильны).
- **Изменения сборки/установки:** `meson compile -C build`,
  `meson install -C build`, `mango-termux --version`,
  `build-xwayland-kgsl.sh --check` при необходимости.
- **Изменения композитора/конфигурации:** `mango -p`; live-запуск/перезапуск
  сессии на текущем Android-устройстве; проверка логов
  (`$PREFIX/tmp/mango-session.log`, `$PREFIX/tmp/termux-x11.log`); убедиться в
  отсутствии `llvmpipe` на обычном пути Adreno.
- **Изменения HWA/Xwayland:** live-smoke 3D X11-приложения и нативного
  Wayland-клиента; `mango-termux --gpu-probe --check`; проверка отката
  `MANGO_XWAYLAND_GLAMOR=0`; проверка отсутствия `X connection to :1 broken`.
- **Изменения Steam/игр:** подсчёт интерпретаторов SLR; `pressure-vessel-wrap`
  и `pressure-vessel-unruntime` `--help` с кодом 0 (используйте
  `env -u LD_PRELOAD` в Termux-shell, который экспортирует Bionic preload);
  идемпотентность помощника; тесты окружения обёртки и обхода; **реальный запуск
  игры** на устройстве с сохранением логов.
- **Изменения Noctalia:** `install-noctalia-termux.sh --check`, `noctalia
  --diagnose`, live-smoke сессии, проверка изоляции окружения нативных дочерних
  процессов.
- **Изменения аудио/конфига:** запуск соответствующего помощника + live-smoke /
  `mango -p`.
- **Изменения документации:** проверка паритета EN/RU, относительных ссылок и
  соответствия команд коду.

### 8.2 Эталонная матрица тестовых устройств

| Устройство/SoC | Android / SDK | GPU / путь | Статус | Доказательства |
|---|---|---|---|---|
| Qualcomm `pineapple` (`aarch64`) | Android 16 / SDK 36 | Adreno, `/dev/kgsl-3d0` присутствует | Текущее эталонное устройство; частичный smoke | См. [PROGRESS_ru.md](PROGRESS_ru.md) |
| Другие устройства Android 15/16 | 15/16 | TBD (включая не-Adreno) | Ожидает live-smoke | Пока не зафиксировано |

### 8.3 Критерии готовности (Definition of Done)

- Требования спецификации, затронутые изменением, выполнены.
- Применимые статические проверки и live-smoke проходят на текущем устройстве;
  сбои и ограничения честно записаны.
- `PROGRESS.md` и `PROGRESS_ru.md` обновлены с датой, командами, выводом/
  доказательствами и пометками `pending`/`inferred`, где применимо.
- `TODO.md` и `TODO_ru.md` обновлены (закрытые/открытые задачи и приоритеты).
- Пользовательская документация/README обновлены на обоих языках при изменении
  поведения.
- Коммит ограничен задачей, файлы добавлены явно, соблюдён git-процесс ниже.

## 9. Git и процесс работы в сессиях

- Работать в `main` или отдельной ветке по ситуации; не делать force-push и не
  переписывать общую историю.
- Перед коммитом/push проверить `git status` и diff. Использовать ограниченные
  conventional-коммиты (например `fix(termux): ...`, `feat(steam): ...`,
  `docs: ...`) и добавлять файлы явно, никогда не индексировать посторонние
  файлы массово.
- Владелец может попросить пушить сразу или предпочесть сначала протестировать.
  **Если ветка/политика push явно не указана, уточнить это перед коммитом/push.**
- Генерируемые/предсобранные файлы должны попадать в тот же коммит, что и их
  исходники и записи установки в помощниках.
- При продолжении в новой сессии: прочитать `SPECS`, `TODO` и `PROGRESS` (EN или
  RU), проверить `git status`/`git log`, выполнить ожидающий live-smoke из
  `TODO.md`, затем обновить три документа свежими доказательствами.
