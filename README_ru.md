[English](README.md) | [Русский](README_ru.md)

# Mango Wayland Compositor для Termux

> Нативный порт [mango](https://github.com/mangowm/mango) 0.19.11 для Termux/Android, запускающийся внутри Termux:X11 без PRoot. Только Qualcomm Adreno.
> Сессия использует приватный стек KGSL Mesa (Turnip + Zink на Adreno); перед установкой сделайте резервную копию данных.

## Содержание

- [1. Обзор](#1-обзор)
- [2. Установка](#2-установка)
- [3. Запуск и обновление](#3-запуск-и-обновление)
- [4. Рендеринг и GPU](#4-рендеринг-и-gpu)
- [5. Нативная Noctalia](#5-нативная-noctalia)
- [6. Конфигурация](#6-конфигурация)
- [7. Устранение неполадок](#7-устранение-неполадок)
- [8. Showcase](#8-showcase)
- [9. Документация](#9-документация)
- [10. Участники](#10-участники)

## 1. Обзор

Mango — Wayland-композитор. Этот репозиторий — его нативный порт на Termux/Android, основанный на wlroots 0.20. Это обычная программа Termux, а не обёртка PRoot.

Архитектура:

- Termux:X11 владеет поверхностью и дисплеем Android.
- Mango — клиент X11 для Termux:X11, использует X11-бэкенд wlroots и создаёт вложенную Wayland-сессию.
- Путь композитора по умолчанию: Mesa Zink поверх Freedreno Vulkan (Turnip).
- Клиенты сессии используют приватный стек Freedreno/KGSL Mesa.
- Альтернативные пути: Android EGL/AHardwareBuffer (`ahb`) и программный рендеринг (`pixman`).
- Для X11-приложений предоставляется вложенный Xwayland.

Порт отслеживает upstream MangoWM 0.19.11. Новые возможности upstream включены,
в частности **Workspace Overview** (`toggleworkspaceoverview`): каждый тег
отображается как превью отдельного рабочего пространства, а окна можно
перетаскивать между пространствами.

Ограничения:

- Только Adreno. MediaTek, Exynos, Tensor и другие SoC не поддерживаются.
- В Termux:X11 нет DRI3, кадры AHB копируются через SHM.
- На устройствах с `/dev/kgsl-3d0` сервер Xwayland по умолчанию — патченная Bionic-сборка с glamor, DRI3/Present/GLX и KGSL GBM/EGL. Без `/dev/kgsl-3d0` или с `MANGO_XWAYLAND_GLAMOR=0` используется стабильный запасной вариант без glamor с отключёнными прямым GLX/DRI3.

## 2. Установка

```bash
apt update && apt install git -y
git clone https://github.com/OceanSt0ne/mango-termux.git
cd mango-termux
bash setup.sh
```

`setup.sh` — единственный интерактивный установщик с текстовым меню (TUI). Он:

1. Автоматически устанавливает зависимости Termux (`apt update`, `x11-repo`/`tur-repo`, затем пакеты сборки).
2. Предлагает выбрать сервер X11 (`termux-x11` или `termux-x11-extra`, если установлен), установить ли оболочку Noctalia, установить ли дополнительные патчи/интеграции, какой графический драйвер использовать (`freedreno` для Adreno/Turnip+Zink; `panfrost` запланирован, но пока недоступен).
3. Собирает и устанавливает MangoWM, при наличии `/dev/kgsl-3d0` собирает патченный KGSL Xwayland с glamor/DRI3, по желанию устанавливает Noctalia, применяет интеграции и сохраняет профиль в `$PREFIX/etc/mango-termux/install.env`.
4. Удаляет устаревшие отдельные команды (`mango-integrate`, `mango-firefox`, `mango-noctalia`, `mango-gpu-run` и т.д.); `mango-termux` — единственный запускающий бинарник, который вам нужен.

Запускайте из Termux. Используйте `bash setup.sh --yes` для неинтерактивной установки с настройками по умолчанию, или `bash setup.sh --no-deps`, чтобы пропустить установку пакетов.

### Аудио: cava и mpd

`mango-termux` запускает или переиспользует один экземпляр PulseAudio для сессии и экспортирует и сохраняет `PULSE_SERVER` и `PULSE_RUNTIME_PATH`, поэтому все аудиоклиенты используют один сервер.

Чтобы связать `cava` с `mpd`, выполните:

```bash
bash termux-compat/setup-cava-mpd.sh
```

Идемпотентный скрипт записывает выходной FIFO `mpd` в `~/.config/mpd/mpd.conf` (`$PREFIX/tmp/mpd.fifo`), устанавливает для `cava` `method = fifo` в `~/.config/cava/config` и пишет запасной вариант PulseAudio в `~/.config/cava/config.pulse` (`method = pulse`, `source = auto`). Он также устанавливает обёртку `cava-mango`, которая использует FIFO, если он существует, иначе переключается на монитор Pulse. Запускайте скрипт повторно после изменения конфигурации `mpd` или `cava`; его можно запускать многократно.

## 3. Запуск и обновление

Запустите сессию:

```bash
mango-termux
```

Сначала откройте приложение Termux:X11. Чтобы перезапустить работающую сессию:

```bash
mango-termux --restart
```

Чтобы обновиться до последней версии и пересобрать:

```bash
cd ~/mango-termux
bash update.sh
```

`update.sh` забирает изменения из `origin/main`, пересобирает MangoWM через Meson/Ninja, переустанавливает лаунчер `mango-termux`, обновляет патченный KGSL Xwayland при наличии `/dev/kgsl-3d0` и повторно применяет сохранённый профиль установки (Noctalia и интеграции, если они были установлены).

Используйте `mango-termux --gpu-probe [--check]` для проверки обнаруженного GPU, ICD и реального GL-рендерера.

## 4. Рендеринг и GPU

На устройствах с `/dev/kgsl-3d0` (Adreno) установщик настраивает аппаратный рендеринг:

- `freedreno` (Turnip + Zink) — драйвер; `TU_DEBUG` подбирается под поколение GPU (`noconform` для Adreno 6xx/5xx/4xx, `noconform,sysmem` для Adreno 7xx), `MESA_VK_WSI_PRESENT_MODE=fifo`.
- Приватный glibc Vulkan ICD закреплён на `$PREFIX/libexec/mango-termux/vulkan/icd.d/freedreno_icd.aarch64.json`; Bionic `$PREFIX/share/vulkan/icd.d` никогда не используется стеком glibc.
- На Adreno 4xx/5xx/6xx (включая Adreno 610) установщик пишет `~/.config/mango/low-end-gpu.conf` с отключённым/сниженным размытием и подключает его после `windows.conf`.
- Если совместимый с KGSL Turnip недоступен, установщик откатывается к приватному `lvp_icd` с громким предупреждением (`NOCTALIA_HWA=0`); Noctalia всё равно запускается.

Проверьте аппаратный рендеринг:

```bash
mango-termux --gpu-probe --check
grep -a 'zink Vulkan' "$PREFIX/tmp/mango-session.log" | tail -1
grep -a 'llvmpipe' "$PREFIX/tmp/mango-session.log" || echo "no llvmpipe"
```

Ожидается строка `zink Vulkan ... Turnip`; `llvmpipe` не должен появляться на обычном пути Adreno.

### 3D, Xwayland и аппаратно-ускоренный X11 (Godot, Blender, Steam)

При наличии `/dev/kgsl-3d0` команды `setup.sh`, `update.sh` и старт сессии собирают и используют патченный Bionic Xwayland (`termux-compat/build-xwayland-kgsl.sh`, устанавливается в `$PREFIX/opt/xwayland-kgsl/bin/{Xwayland,Xwayland.real}`). Он включает glamor с путём KGSL GBM/EGL на Bionic Mesa 27 (Zink/Turnip). Сам сервер Xwayland предоставляет DRI3, Present и GLX, а `/dev/kgsl-3d0` используется через `DRI3Open`. Поэтому X11-приложения, которые сами запрашивают X11/GLX/DRI3 (например, Extreme Tux Racer), получают аппаратное ускорение автоматически, без обёрток с флагами для отдельных приложений и ручных патчей. Собственный установленный лаунчер Steam по-прежнему явно передаёт `-cef-disable-gpu`/`--disable-gpu` и фиксирует `GALLIUM_DRIVER=llvmpipe`/SwiftShader для своего интерфейса; эта конфигурация запуска намеренно не изменялась, а игры Steam через Proton/Vulkan используют Turnip напрямую. `mango-termux` автоматически включает этот KGSL glamor Xwayland по умолчанию, когда существует `/dev/kgsl-3d0` и обёртка.

Откат: `MANGO_XWAYLAND_GLAMOR=0 mango-termux --restart` возвращает стоковый Xwayland без glamor (`XWAYLAND_NO_GLAMOR=1`, обёртка `+iglx -shm`, `LIBGL_DRI3_DISABLE=1`) для диагностики. `MANGO_XWAYLAND_GLAMOR=1` явно выбирает сервер с glamor/DRI3. В стоковом запасном варианте нет DRI3 и прямое GLX отключено, поэтому Godot может работать как нативный клиент Wayland на Zink, а Blender остаётся на X11 с Vulkan; оба остаются управляемыми клиентами, а PID Xwayland стабилен.

Не включайте косвенный GLX (`LIBGL_ALWAYS_INDIRECT=1`/`MESA_GLX_FORCE_INDIRECT=1`). В тестах он воспроизводил разрыв соединения и убивал Xwayland с ошибкой `X connection to :1 broken`.

Приватный стек KGSL/Zink Mesa композитора (`MESA_LOADER_DRIVER_OVERRIDE=kgsl`, `GALLIUM_DRIVER=kgsl`, `LD_LIBRARY_PATH`, `LIBGL_DRIVERS_PATH`, `GBM_BACKENDS_PATH` в `$PREFIX/opt/mesa-kgsl` и `__EGL_VENDOR_LIBRARY_FILENAMES`) ограничен композитором и не пишется в `$PREFIX/tmp/mango-session.env`, а glibc-rootfs Noctalia изолирован от нативного Bionic Vulkan ICD. При наличии `/dev/kgsl-3d0` единое окружение клиентского HWA из `termux-compat/client-env.sh` (устанавливается в `$PREFIX/libexec/mango-termux/client-env.sh`) активно по умолчанию. Оно экспортирует `GALLIUM_DRIVER=zink`, `MESA_LOADER_DRIVER_OVERRIDE=zink`, `TU_DEBUG=noconform`, `LIBGL_DRI3_DISABLE=1`, `MESA_GL_VERSION_OVERRIDE=4.5`, `MESA_GLSL_VERSION_OVERRIDE=450`, `LIBGL_ALWAYS_SOFTWARE=0`, `LIBGL_DRIVERS_PATH=$PREFIX/lib/dri`, `LD_LIBRARY_PATH=$XDG_RUNTIME_DIR/mango-wlcompat` (версионированные символические ссылки на soname Wayland), `MESA_VK_WSI_DEBUG=sw` (программный WSI только для презентации Vulkan на X11) и Bionic Turnip `VK_DRIVER_FILES`/`VK_ICD_FILENAMES=$PREFIX/share/vulkan/icd.d/freedreno_icd.aarch64.json`; llvmpipe никогда не выбирается. Задайте `MANGO_CLIENT_TU_DEBUG`, чтобы переопределить `TU_DEBUG` для клиентов.

С патченным Xwayland X11 GLX/DRI3 работает без обёрток. `termux-compat/setup-hwa-wrappers.sh` по-прежнему создаёт постоянные обёртки в `$PREFIX/libexec/mango-termux/hwa-bin` при установке, обновлении и старте сессии для выбора нативного Wayland и флагов бэкенда. Этот каталог добавляется в начало `PATH` для запусков из терминала и меню Noctalia без перезаписи системных пакетов в `$PREFIX/bin`; обёртки создаются только для установленных бинарников, пользовательские флаги сохраняются, ручные патчи и флаги не нужны, а пользовательские конфигурации в `~/.config` не затрагиваются:

- `godot`/`godot4`: добавляет `--rendering-driver vulkan` и, при наличии сокета Wayland, Wayland display driver, если пользователь не передал явные `--rendering-driver`/`--display-driver` или `--headless`.
- `blender`/`blender-5.2` (с алиасом `blender`, если установлен только `blender-5.2`): аппаратный путь GPU, безопасный на Xwayland (существующая логика флагов бэкенда), с полным окружением Zink/OpenGL 4.5.
- `zen-browser`/`firefox`: `MOZ_ENABLE_WAYLAND=1`, `MOZ_WEBRENDER=1`, `GDK_DEBUG=gl-no-dmabuf`.

Запуски из Noctalia и его терминала получают тот же `PATH` через `noctalia-exec`, который соблюдает закрепление zink и не применяет KGSL повторно.

Бэкенд Wayland в Godot находит `libwayland-client.so.0` и `libwayland-cursor.so.0` через версионированные символические ссылки в `$XDG_RUNTIME_DIR/mango-wlcompat` (Termux поставляет неверсионированные `.so`, а копии из glibc-rootfs несовместимы с bionic). Эта сборка `blender-5.2` инициализирует только бэкенд X11 GHOST, поэтому остаётся на X11 и использует Turnip Vulkan; `env -u DISPLAY` не даёт ей Wayland.

Для Vulkan на X11 клиенты по-прежнему используют программный WSI по умолчанию: файл окружения сессии задаёт `MESA_VK_WSI_DEBUG=sw`, а `MANGO_XWAYLAND_SOFTWARE_WSI=1` также экспортирует его при старте сессии. DRI3/GLX аппаратно ускорен через патченный Xwayland, тогда как этот WSI по умолчанию сохранён для стабильности Vulkan на X11, пока не проверено обратное; он повышает стабильность, но снижает производительность.

## 5. Нативная Noctalia

Noctalia опциональна. MangoWM работает отдельно; устанавливайте Noctalia только если нужна оболочка.

Во время установки ответьте "Да" на вопрос о Noctalia на шаге 2. Установщик затем:

- устанавливает Arch rootfs (разворачивает `menci/archlinuxarm`, если rootfs не найден) и пакет Noctalia;
- устанавливает патченный Mesa `libEGL` (kopper/Zink-presentation) в rootfs и приватную среду;
- выбирает Turnip с поддержкой KGSL (при необходимости собирает один через `termux-compat/build-arch-turnip.sh`);
- пишет `runtime.env`, создаёт лаунчер `noctalia` и настраивает автозапуск (`mics.conf` подключается из `config.conf`, `TERMINAL=noctalia-terminal`).

Запускайте Noctalia внутри работающей сессии MangoWM (автозапуск) или командой `noctalia`. Диагностика без композитора: `noctalia --diagnose`.

Подробности — в [TERMUX_NOCTALIA_ru.md](TERMUX_NOCTALIA_ru.md).

## 6. Конфигурация

Mango ищет конфигурацию в следующем порядке:

1. `$HOME/.config/mango/config.conf`
2. `$HOME/.config/mango/config.toml`
3. `$PREFIX/etc/mango/config.conf`
4. `$PREFIX/etc/mango/config.toml`

`config.conf` — установленный по умолчанию на Termux. Поддерживаются модульные конфигурации с `source=./file.conf` (например, `source=./mics.conf` для автозапуска Noctalia).

Вывод Termux:X11 автоматически подстраивается под корневое окно хоста, поэтому
`monitor_rule` не обязателен. Используйте его только для переопределения
параметров вывода, например масштаба или частоты обновления:

```ini
monitor_rule=name:X11-1,scale:1.5
monitor_rule=name:X11-1,width:1920,height:1080,refresh:60,scale:1
```

Перечитывайте через `Super+R` или перезапускайте `mango-termux --restart`. Горячие клавиши по умолчанию: `Super+R` (перечитать), `Super+M` (выйти), `Alt+Q` (закрыть), `Alt+Return` (терминал), `Alt+F` (полноэкранный режим) и `Super+Tab` (Workspace Overview). Биндинг Workspace Overview по умолчанию: `bind=SUPER,Tab,toggleworkspaceoverview,all`; см. [docs/window-management/overview.md](docs/window-management/overview.md).

Проверьте или мигрируйте конфигурацию:

```bash
mango -p
./termux-compat/fix-mango-config.sh
```

## 7. Устранение неполадок

```bash
echo "DISPLAY=$DISPLAY WAYLAND_DISPLAY=$WAYLAND_DISPLAY"
mango -v
mango-termux --restart -d
mango-termux --gpu-probe --check
```

Распространённые проблемы:

- `gbm.h` отсутствует: `apt install mesa-dev`.
- Termux:X11 недоступен: откройте приложение Termux:X11 и прочитайте `$PREFIX/tmp/termux-x11.log`.
- llvmpipe или отсутствие эффектов: установите стек KGSL, проверьте `$PREFIX/opt/mesa-kgsl/lib/dri/kgsl_dri.so`, затем выполните `mango-termux --restart`.
- `Waiting for Termux:X11 to resize to full screen ...` не завершается: откройте Termux:X11 на весь экран и выполните `mango-termux --restart`.
- Noctalia чёрная или прозрачная: проверьте кастомный форк wlroots-termux, маркер патченного `libEGL` (`mango-egl-kopper`) и `MESA_VK_WSI_DEBUG=sw` в `runtime.env`; затем `mango-termux --restart`.
- `X connection to :1 broken` / fatal IO 25: если патченный glamor/KGSL Xwayland вызывает проблемы на вашем устройстве, откатитесь командой `MANGO_XWAYLAND_GLAMOR=0 mango-termux --restart` (стоковый Xwayland без glamor с `XWAYLAND_NO_GLAMOR=1`, `LIBGL_DRI3_DISABLE=1`, `+iglx -shm`); не включайте косвенный GLX — он воспроизводит разрыв.
- Нет полос cava: проверьте `pactl list short sinks`, повторно выполните `bash termux-compat/setup-cava-mpd.sh` и запускайте `cava-mango` вместо обычной `cava`.
- Нет Turnip с поддержкой KGSL: выполните `termux-compat/build-arch-turnip.sh`, затем `bash setup.sh --from-profile`.
- `Termux glibc loader not found`: `apt install glibc-repo && apt update && apt install glibc-runner`.

## 8. Showcase

Демонстрационные видео MangoWM на Termux (Adreno GPU, Turnip + Zink аппаратный рендеринг):

- [Screenrecorder-2026-11-18](showcase/Screenrecorder-2026-11-18-20-45-14-762.mp4)
- [VID_20261120_202547](showcase/VID_20261120_202547.mp4)
- [VID_20261204_160743](showcase/VID_20261204_160743.mp4)

## 9. Документация

- [README.md](README.md) / [README_ru.md](README_ru.md) — актуальный двуязычный обзор.
- [SPECS.md](SPECS.md) / [SPECS_ru.md](SPECS_ru.md) — спецификация проекта, контракты, инварианты и критерии приёмки.
- [TODO.md](TODO.md) / [TODO_ru.md](TODO_ru.md) — дорожная карта, приоритеты, milestone и открытые задачи для следующей сессии.
- [PROGRESS.md](PROGRESS.md) / [PROGRESS_ru.md](PROGRESS_ru.md) — проверенный статус, журнал доказательств, блокеры и передача контекста.
- [TERMUX_NOCTALIA.md](TERMUX_NOCTALIA.md) / [TERMUX_NOCTALIA_ru.md](TERMUX_NOCTALIA_ru.md) — подробное руководство по настройке, работе, проверке и устранению неполадок нативной Noctalia.
- [docs/](docs/index.md) — документация MangoWM по конфигурации: привязки клавиш, параметры, визуальные эффекты, управление окнами, патчи.
- [wlroots-termux](https://github.com/OceanSt0ne/wlroots-termux) — форк, нужный Noctalia; сам MangoWM работает на стоковом `wlroots` из Termux.
- Upstream-проект: [mangowm/mango](https://github.com/mangowm/mango)
- Лицензия: см. [LICENSE](LICENSE).

## 10. Участники

Спасибо всем, кто помог сделать порт для Termux рабочим:

- **[@OceanSt0ne](https://github.com/OceanSt0ne)** — порт Termux, упаковка,
  рендеринг KGSL/Turnip + Zink, интеграция Noctalia и поддержка проекта.
- **[@GeneralKaos666](https://github.com/GeneralKaos666)** — исправления
  установки Noctalia в Termux, подгонка размера вывода X11 и исправления
  плавающих/полноэкранных окон XWayland.

Полный список вкладов смотрите в истории репозитория.
