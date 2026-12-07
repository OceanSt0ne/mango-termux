[English](TERMUX_NOCTALIA.md) | [Русский](TERMUX_NOCTALIA_ru.md)

# Нативная Noctalia в Termux и MangoWM

Проект: [README.md](README.md) | [README_ru.md](README_ru.md)

## Содержание

- [1. Обзор](#1-обзор)
- [2. Требования](#2-требования)
- [3. Установка](#3-установка)
- [4. Нативный лаунчер](#4-нативный-лаунчер)
- [5. Окружение выполнения](#5-окружение-выполнения)
- [6. Интеграция с MangoWM](#6-интеграция-с-mangowm)
- [7. Дочерние приложения](#7-дочерние-приложения)
- [8. Проверка](#8-проверка)
- [9. Устранение неполадок](#9-устранение-неполадок)
- [10. Обновление и сброс](#10-обновление-и-сброс)

## 1. Обзор

Noctalia 5.6.x — обычный Wayland-клиент вложенного композитора MangoWM внутри Termux:X11. Второй композитор не запускается.

Noctalia полностью опциональна. MangoWM устанавливается и работает отдельно
(см. [README_ru.md](README_ru.md)); самому MangoWM не нужны это руководство,
форк `wlroots-termux` или патченный `libEGL`. Устанавливайте Noctalia, только
если нужна эта оболочка.

- Noctalia работает нативно: лаунчер запускает ELF-файл rootfs через glibc-загрузчик Termux, поэтому во время работы нет процессов `proot` или `proot-distro`, а процессы rootfs не запускают Noctalia.
- Arch Linux ARM rootfs служит только источником бинарника, библиотек и ресурсов. `proot-distro` применяется только для необязательного bootstrap rootfs и обновления пакетов.
- Noctalia 5.6 не является Qt/QML-приложением: сборка использует GLib, Pango и Cairo, а условные Qt/QML-переменные остаются неактивными.
- Канонический установщик — `install-noctalia-termux.sh`: он один раз находит rootfs, собирает приватное окружение в `$PREFIX/libexec/mango-termux` и устанавливает лаунчеры и обёртки.
- Настройки лежат в `$HOME/.local/state/noctalia/settings.toml` с запасным путём `$HOME/.config/noctalia/settings.toml`; MangoWM читает `$HOME/.config/mango/`.

## 2. Требования

- Рабочая сессия Termux и MangoWM в Termux:X11 со стеком Adreno Mesa из этого проекта. `proot-distro` и сеть нужны только для bootstrap rootfs и обновления пакетов.
- Кастомный форк [wlroots-termux](https://github.com/OceanSt0ne/wlroots-termux) (wlroots 0.20.2). Он увеличивает swapchain X11 (`WLR_SWAPCHAIN_CAP` 4 → 8), немедленно освобождает буферы при отсутствии DRI3, ограничивает `wl_shm` 8-битными форматами и расширяет диапазон дисплеев Xwayland. Стокового `wlroots` из Termux достаточно для одного MangoWM, но Noctalia без этих патчей может терять или истощать буферы вывода. Откат: `apt install --reinstall wlroots`.
- Патченный Mesa `libEGL` из `termux-compat/install-egl-kopper.sh` (бинарник `termux-compat/prebuilt/libEGL_mesa_kopper.prebuilt`, исходный патч `termux-compat/patches/mesa-wayland-kopper-zink.patch`). Установщик запускает помощник автоматически; он ставит библиотеку в rootfs Arch и сохраняет оригинал в `$ROOTFS/root/libEGL_mesa.so.0.0.0.orig`.
- `MESA_VK_WSI_DEBUG=sw` в `$PREFIX/libexec/mango-termux/runtime.env`, а также `MANGO_NO_DMABUF=0`, `WLR_SHM_8BIT_ONLY=1` и `GDK_DEBUG=gl-no-dmabuf`, которые экспортирует `run-mango.sh` (см. раздел 5.1).
- Пригодный rootfs с файлами `usr/bin/noctalia`, `lib/ld-linux-aarch64.so.1`, `usr/lib/libstdc++.so.6` и `usr/share/noctalia/assets`; все четыре обязательны.
- Загрузчик glibc Termux по пути `$PREFIX/glibc/lib/ld-linux-aarch64.so.1`, который предоставляет пакет `glibc-runner` (`apt install glibc-repo && apt update && apt install glibc-runner`). Установщик сначала проверяет системный загрузчик, а затем копирует его в `$PREFIX/libexec/mango-termux/termux-glibc-libs/`; отсутствие приватной копии ошибкой не считается. Если системного загрузчика нет, установщик завершается с `Termux glibc loader missing ...`; `--check` сообщает `FAIL: Termux loader missing`. `patchelf` необязателен: прямому режиму не нужен патченный бинарник.
- Termux `mesa` (аппаратный Zink) и Vulkan ICD `mesa-vulkan-icd-freedreno`/`mesa-vulkan-icd-swrast`, а также `vulkan-tools`. Установщик выполняет `apt update`, при необходимости ставит `x11-repo`/`tur-repo`, затем ставит пакеты HWA; `NOCTALIA_SKIP_DEPS=1` отключает автоустановку. `mesa-zink` по умолчанию не ставится на текущем Termux: он конфликтует с `mesa` и указывает `zink_dri.so` на `kms_swrast` (программный рендер). Принудительно включить его можно через `NOCTALIA_USE_MESA_ZINK=1` только на старых сборках Termux, где он не заменяет `mesa`.
- Установщик также выполняет `pacman -Sy --noconfirm --needed mesa vulkan-freedreno vulkan-swrast vulkan-tools` внутри rootfs Arch (плюс `mesa-utils` для `eglinfo`); `NOCTALIA_SKIP_ROOTFS_PACKAGES=1` отключает этот шаг. Ошибки пакетов считаются предупреждениями, а не фатальными.
- При наличии `/dev/kgsl-3d0` установщик выбирает glibc Turnip с поддержкой KGSL: сначала `$PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_freedreno.so`, затем драйвер rootfs; если ни один не поддерживает KGSL, запускается `termux-compat/build-arch-turnip.sh` (`NOCTALIA_SKIP_KGSL_BUILD=1` отключает сборку).
- Терминал для `noctalia-terminal`: рекомендуется `foot`, запасные варианты — `kitty` и `ghostty`. Без него `runInTerminal` в Noctalia завершается с `noctalia-terminal: no supported terminal found in $PREFIX/bin`.
- D-Bus необязателен. Отсутствие сессионной шины не фатально; если `DBUS_SESSION_BUS_ADDRESS` не задан, а `dbus-run-session` доступен, обычный запуск перезапускается в нативной сессионной шине Termux.

## 3. Установка

Noctalia ставится поверх уже работающей сессии MangoWM. Не начинайте с Noctalia:
сначала убедитесь, что `mango-termux` сам открывает рабочий стол.

### 3.1 Сначала установите MangoWM

```bash
cd ~/mango-termux
./build-termux.sh     # базовый композитор; стокового wlroots из Termux достаточно
mango-termux          # проверьте, что сессия запускается и появляется рабочий стол
```

`build-termux.sh` может поставить лаунчер Noctalia, если найдёт подходящий
rootfs, но это не заменяет установку кастомного wlroots и патченного `libEGL`.

### 3.2 Установите кастомный wlroots-termux

```bash
git clone https://github.com/OceanSt0ne/wlroots-termux.git ~/wlroots-termux
cd ~/wlroots-termux
./build-termux.sh
```

`build-termux.sh` настраивает, собирает и устанавливает форк, а также временно обходит
Android `EACCES` на `/data/data/com.termux/files/lib`.

Точный список зависимостей и устранение неполадок — в
[README wlroots-termux](https://github.com/OceanSt0ne/wlroots-termux#readme).
Установка заменяет файлы пакета `wlroots` из Termux; вернуть стоковый пакет
можно командой `apt install --reinstall wlroots`.

### 3.3 Установите Noctalia

Поиск выполняется один раз, при установке: `--rootfs PATH`, `NOCTALIA_ROOTFS`, `$PREFIX/var/lib/proot-distro/installed-rootfs/*`, затем `$PREFIX/var/lib/proot-distro/containers/*/rootfs`.

- Если пригодного rootfs нет и явного переопределения нет, установщик разворачивает образ `menci/archlinuxarm` через `proot-distro`, затем выполняет `pacman -Syu --noconfirm` и `pacman -S --needed --noconfirm noctalia`.
- Явный `--rootfs` или `NOCTALIA_ROOTFS` при непригодном дереве сразу завершается ошибкой и не запускает bootstrap; `--no-bootstrap` превращает отсутствие rootfs в ошибку, а `--bootstrap-rootfs` явно запрашивает bootstrap. `--check` только читает файлы и дополнительно проверяет ссылки на ресурсы и подключение автозапуска `mics.conf`; `--force` пересобирает приватное окружение без удаления rootfs, `--no-integrate` пропускает интеграцию, `--quiet` сокращает вывод.
- Установщик создаёт `$PREFIX/libexec/mango-termux` с `rootfs-libs/`, `egl_vendor.d/50_mesa.json`, `vulkan/icd.d/freedreno_icd.aarch64.json`, `runtime.env` и необязательным патченным `noctalia-native`; он связывает `$ROOTFS/usr/share/noctalia/assets` с `$PREFIX/glibc/lib/assets`, `$PREFIX/glibc/share/noctalia/assets`, `$PREFIX/libexec/mango-termux/assets` и `$PREFIX/libexec/mango-termux/share/noctalia/assets`. Noctalia 5.6 ищет ресурсы относительно загрузчика, поэтому эти ссылки обязательны. Затем установщик ставит `noctalia` и побайтово идентичный `mango-noctalia`, а также `noctalia-exec` и `noctalia-terminal`.
- Затем он устанавливает launcher'ы и запускает `mango-integrate`, переносит конфигурацию, состояние, данные и обои, переписывает пути `/root/`, задаёт `exec=sh -c 'sleep 0.2 && exec noctalia'` в `mics.conf`, `source=./mics.conf` в `config.conf` и `env=TERMINAL,noctalia-terminal` в `env.conf`, выставляет `launch_apps_custom_command = "noctalia-exec $CMD"` и `reserve_space = true`, а также прогревает кэши. Изменения идемпотентны и применяются даже к уже существующим `config.conf`, `mics.conf` и `env.conf` базовой установки MangoWM.

```bash
./install-noctalia-termux.sh
./install-noctalia-termux.sh --check
./install-noctalia-termux.sh --bootstrap-rootfs
./install-noctalia-termux.sh --rootfs /path/to/rootfs
./install-noctalia-termux.sh --force --no-integrate
mango-termux --restart
```

## 4. Нативный лаунчер

`$PREFIX/bin/noctalia` и `$PREFIX/bin/mango-noctalia` создаются установщиком и побайтово совпадают; старый лаунчер один раз сохраняется как `.proot-bak` или `.mango-bak`.

- Перед запуском лаунчер проверяет `WAYLAND_DISPLAY` и Unix-сокет. Если переменная не задана или устарела, он автоматически выбирает единственный сокет `wayland-*`; если сокетов нет — завершается с понятной ошибкой, а не молча.
- Повторный GUI-запуск отклоняется, если присутствует IPC-сокет Noctalia и запущен процесс Noctalia; сообщение подсказывает `noctalia msg` или перезапуск сессии.
- Noctalia запускается как дочерний процесс под контролем лаунчера. При ненулевом коде возврата лаунчер печатает статус и последние 20 строк `$XDG_CACHE_HOME/noctalia/noctalia.log` (обычно `$HOME/.cache/noctalia/noctalia.log`).
- `noctalia --diagnose` печатает найденный Wayland-сокет, рендерер, загрузчик, rootfs и нативный бинарник. `NOCTALIA_VERBOSE=1` печатает тот же блок перед обычным запуском.

- Лаунчер задаёт нативные `PREFIX`, `HOME`, `SHELL` (fish, запасной bash), `TMPDIR`, `XDG_RUNTIME_DIR=$PREFIX/tmp` и `PATH=$PREFIX/bin:/system/bin:/system/xbin`.
- При чтении `$PREFIX/tmp/mango-session.env` он сохраняет унаследованные `WAYLAND_DISPLAY`, `DISPLAY` и `MANGO_INSTANCE_SIGNATURE`, а затем восстанавливает их.
- Он загружает `$PREFIX/libexec/mango-termux/runtime.env`; отсутствующий или устаревший runtime, непригодный rootfs или отличающийся явный `NOCTALIA_ROOTFS` приводят к остановке с требованием перезапустить установщик.
- Прямой режим включён по умолчанию (`NOCTALIA_DIRECT_LOADER=1`) и выполняет команду ниже; при `NOCTALIA_DIRECT_LOADER=0` используется патченный `$NOCTALIA_NATIVE_BIN`, если он существует.
- Ни один запуск не сканирует rootfs и не пересоздаёт символические ссылки. Запуск без аргументов берёт `flock`; `msg`, `--version` и `--help` обходят и блокировку, и повторный запуск через D-Bus под защитой `NOCTALIA_DBUS_WRAPPED=1`.

```bash
exec "$NOCTALIA_LOADER" --library-path "$NOCTALIA_RPATH" \
  "$NOCTALIA_ROOTFS/usr/bin/noctalia" "$@"
```

## 5. Окружение выполнения

Лаунчер очищает унаследованные `LD_*`, `PROOT_*`, переопределения Mesa, EGL и Vulkan из rootfs, пути Qt/QML, переменные IM и переопределения XKB, после чего выставляет нативные значения.

- Пути XDG нативные: состояние и данные лежат в `$HOME`, `XDG_DATA_DIRS` равен только `$PREFIX/share`, а `XDG_CONFIG_DIRS` — `$PREFIX/etc/xdg`. `MESA_SHADER_CACHE_DIR` указывает на `mesa_shader_cache_noctalia` в `$HOME/.cache`, а `MESA_SHADER_CACHE_MAX_SIZE` равен `256M`; унаследованные `MESA_SHADER_CACHE_DISABLE`, `MESA_GLSL_CACHE_DISABLE` и `MESA_GLSL_VERSION_OVERRIDE` снимаются, чтобы кэш оставался активным.
- Графика остаётся приватной: `__EGL_VENDOR_LIBRARY_DIRS`/`__EGL_VENDOR_LIBRARY_FILENAMES` указывают на `$PREFIX/libexec/mango-termux/egl_vendor.d`, `LIBGL_DRIVERS_PATH`/`GBM_BACKENDS_PATH` — на приватные `rootfs-libs/dri`/`gbm`, а `VK_ICD_FILENAMES`/`VK_DRIVER_FILES` — на приватный `vulkan/icd.d/freedreno_icd.aarch64.json` (или `lvp_icd`). `noctalia-exec` по-прежнему собирает нативный Bionic Vulkan ICD для дочерних процессов только из нативных файлов Termux.
- Noctalia 5.6 ищет ресурсы относительно glibc-загрузчика, а не по `NOCTALIA_ASSETS_DIR`. Установщик связывает `$ROOTFS/usr/share/noctalia/assets` с `$PREFIX/glibc/lib/assets`, `$PREFIX/glibc/share/noctalia/assets` и аналогичными путями приватной среды. `runtime.env` по-прежнему записывает `NOCTALIA_ASSETS_DIR` для совместимости, но бинарник использует именно ссылки.
- XKB нативный: `XKB_CONFIG_ROOT="$PREFIX/share/X11/xkb"` со значениями по умолчанию `XKB_DEFAULT_LAYOUT=us,ru`, `XKB_DEFAULT_OPTIONS=grp:win_space_toggle`, `XKB_DEFAULT_RULES=evdev` и `XKB_DEFAULT_MODEL=pc105`; приоритет остаётся за `input.conf` в MangoWM.
- `TERMINAL` сохраняет существующее исполняемое значение; иначе лаунчер пробует `$PREFIX/bin/noctalia-terminal`, затем `foot`, `kitty`, `ghostty`, `alacritty`, `wezterm` и `xterm`. `run-mango.sh` также по умолчанию выбирает `$PREFIX/bin/noctalia-terminal`.
- Qt и QML неактивны для Noctalia 5.6 (`NOCTALIA_HAS_QT=0`): бинарник основан на GLib/Pango/Cairo и не линкуется с `libQt6`, поэтому `QML2_IMPORT_PATH`, `QT_PLUGIN_PATH` и `QML_DISK_CACHE_PATH` не выставляются. Лаунчер сохраняет условный экспорт Qt/QML только для старых или альтернативных Qt-сборок, обнаруженных при установке.

### 5.1 Графический стек (Adreno / KGSL / Turnip / Zink)

На этом Android-устройстве `/dev/dri/renderD128` недоступен, поэтому Wayland EGL Mesa не может
инициализировать DRM-путь. Стоковая Mesa переходит в резервный `swrast`, который показывает кадр
через `wl_shm` и не выводит изображение, отрендеренное Zink, — слой Noctalia получается чёрным или
прозрачным.

- `termux-compat/install-egl-kopper.sh` устанавливает патченный `libEGL` в rootfs Arch по пути
  `$ROOTFS/usr/lib/libEGL_mesa.so.0.0.0` (оригинал сохраняется в
  `$ROOTFS/root/libEGL_mesa.so.0.0.0.orig`). Патч оставляет `driver_name="zink"` и включает
  kopper в резервном Wayland-пути, поэтому изображение Zink выводится через Vulkan WSI, а не через
  копию `swrast`.
- Нативный Vulkan WSI kopper падает на KGSL Turnip (`SIGBUS` внутри
  `vkCreateWaylandSurfaceKHR`/`vkCreateSwapchainKHR`). `MESA_VK_WSI_DEBUG=sw` выбирает программный
  путь *вывода* Mesa: рендеринг по-прежнему идёт через Zink/Turnip на GPU Adreno, а в `wl_shm`
  копируется только финальное изображение. Это не включает `llvmpipe`/`softpipe`.
- Поэтому `runtime.env` содержит `MESA_LOADER_DRIVER_OVERRIDE=zink`, `GALLIUM_DRIVER=zink`,
  `TU_DEBUG=noconform` на Adreno 6xx/5xx/4xx и `TU_DEBUG=noconform,sysmem` на Adreno 7xx,
  `MESA_VK_WSI_PRESENT_MODE=fifo` (переопределяется через `NOCTALIA_PRESENT_MODE=mailbox`),
  `LIBGL_ALWAYS_SOFTWARE=0` и `MESA_VK_WSI_DEBUG=sw`. Сам композитор использует нативный
  bionic-стек KGSL, и эти переменные на него не влияют. `NOCTALIA_TU_DEBUG` переопределяет
  `TU_DEBUG` для экспериментов.
- `run-mango.sh` экспортирует `MANGO_NO_DMABUF=0` (boolean: `0/false/no/off` оставляет
  `zwp_linux_dmabuf_v1`, истинное значение отключает его) и `WLR_SHM_8BIT_ONLY=1` (ограничивает
  `wl_shm` форматами `ARGB8888`/`XRGB8888`, чтобы Mesa выбрала 8-битный конфиг вместо 10-битного).
- `run-mango.sh` также добавляет `gl-no-dmabuf` в `GDK_DEBUG` и `dmabuf` в `GDK_DISABLE`, чтобы
  GTK4-приложения не шли по пути импорта dmabuf в KGSL (`MESA: error: fd_bo_dmabuf ...`, `failed to
  import dmabuf`). Установите `MANGO_GTK_NO_DMABUF=0`, чтобы вернуть обычное зондирование GTK.
  Ghostty 1.4 перезаписывает обе переменные при старте, поэтому может один раз залогировать
  fallback перед переходом на CPU.

Установщик проверяет системный загрузчик (`$PREFIX/glibc/lib/ld-linux-aarch64.so.1`) и копирует
его в `$PREFIX/libexec/mango-termux/termux-glibc-libs/` вместе со ссылками на базовые библиотеки
glibc. Кроме того, он копирует патченный prebuilt в
`$PREFIX/libexec/mango-termux/rootfs-libs/libEGL_mesa.so.0`, пишет
`$PREFIX/libexec/mango-termux/egl_vendor.d/50_mesa.json` и задаёт
`NOCTALIA_EGL_LIB`/`NOCTALIA_EGL_MANIFEST` в `runtime.env`. Враппер экспортирует
`__EGL_VENDOR_LIBRARY_FILENAMES` из этого приватного манифеста, поэтому glibc-процесс никогда не
загружает непатченный `libEGL_mesa` из rootfs или стока (это и вызывает
`fatal: eglInitialize failed`).

Установщик копирует **KGSL-совместимый** glibc `libvulkan_freedreno.so` и glibc
`libvulkan_lvp.so` в `$PREFIX/libexec/mango-termux/rootfs-libs/`, создаёт приватные манифесты
`$PREFIX/libexec/mango-termux/vulkan/icd.d/freedreno_icd.aarch64.json` и
`lvp_icd.aarch64.json` и задаёт `VK_ICD_FILENAMES`/`VK_DRIVER_FILES` на приватный Freedreno.
Он никогда не указывает на `$PREFIX/share/vulkan/icd.d`: Bionic-манифесты Termux не загружаются
glibc Mesa/Zink. `LIBGL_DRIVERS_PATH`/`GBM_BACKENDS_PATH` также указывают на
`rootfs-libs/dri`/`rootfs-libs/gbm`; драйвер Mesa из rootfs имеет приоритет, потому что совпадает
с патченным `libEGL`, а нативное дерево glibc Mesa поставляет недостающие файлы.

Выбор драйвера на устройстве с KGSL (`/dev/kgsl-3d0`):

1. Предпочитается `$PREFIX/glibc/opt/mesa-kgsl/lib/libvulkan_freedreno.so`, если в нём есть
   поддержка KGSL.
2. Иначе проверяется `$ROOTFS/usr/lib/libvulkan_freedreno.so`.
3. Если ни один не поддерживает KGSL, запускается `termux-compat/build-arch-turnip.sh`, который
   собирает драйвер в rootfs с `-Dfreedreno-kmds=msm,kgsl` (`NOCTALIA_SKIP_KGSL_BUILD=1` отключает
   сборку).
4. Выбранный файл копируется поверх приватного драйвера (симлинк сначала удаляется), `RPATH`/`RUNPATH`
   патчится через `env -u LD_LIBRARY_PATH patchelf`, а приватный ICD переписывается на копию.

DRM-only Turnip из rootfs никогда не используется молча на устройстве с KGSL. Установщик
best-effort ставит `vulkan-swrast` в rootfs для glibc `lvp_icd`
(`NOCTALIA_SKIP_ROOTFS_PACKAGES=1` отключает). Если KGSL-совместимого Turnip нет, `runtime.env`
выбирает `lvp_icd` и ставит `LIBGL_ALWAYS_SOFTWARE=1`/`MESA_LOADER_DRIVER_OVERRIDE=llvmpipe` с
громким предупреждением, чтобы Noctalia всё равно запускалась. Деградацию видно по
`NOCTALIA_HWA=0`, `NOCTALIA_KGSL=1`, `NOCTALIA_DRIVER_KGSL=0`; `mango-gpu-probe --check`
завершается с ненулевым кодом. При ошибке инициализации EGL враппер печатает пути EGL/Vulkan,
наличие маркера `mango-egl-kopper`, ICD JSON/целевой `.so` и команды починки.
`NOCTALIA_EGL_DEBUG=1` включает EGL debug.

Prebuilt-`libEGL` линкуется с точным именем `libgallium-*` из rootfs; если обновление Mesa меняет
soname, установщик сообщает о несовпадении версии. Пересоберите prebuilt или закрепите
соответствующую версию Mesa.

Проверка:

```bash
grep -E 'MESA_VK_WSI_DEBUG|MESA_LOADER_DRIVER_OVERRIDE|GALLIUM_DRIVER|VK_ICD_FILENAMES|NOCTALIA_VULKAN|LIBGL_DRIVERS_PATH|GBM_BACKENDS_PATH' \
  "$PREFIX/libexec/mango-termux/runtime.env"
grep -aq mango-egl-kopper \
  "$PREFIX/libexec/mango-termux/rootfs-libs/libEGL_mesa.so.0" && echo "patched private libEGL: yes"
ls -l "$PREFIX/libexec/mango-termux/vulkan/icd.d/"
cat "$PREFIX/libexec/mango-termux/vulkan/icd.d/freedreno_icd.aarch64.json"
```

`runtime.env` содержит `NOCTALIA_ROOTFS`, `NOCTALIA_LOADER`, `NOCTALIA_RPATH`, `NOCTALIA_NATIVE_BIN`, `NOCTALIA_ASSETS_DIR`, `NOCTALIA_EGL_LIB`, `NOCTALIA_EGL_MANIFEST`, `NOCTALIA_EGL_DIR`, `NOCTALIA_LIBGL_DRIVERS`, `NOCTALIA_GBM_BACKENDS`, `NOCTALIA_VULKAN_DIR`, `NOCTALIA_VULKAN_FREEDRENO`, `NOCTALIA_VULKAN_LVP`, `NOCTALIA_HAS_QT`, `NOCTALIA_GPU_MODEL`, `NOCTALIA_LOW_END_GPU`, `NOCTALIA_KGSL`, `NOCTALIA_DRIVER_KGSL`, `NOCTALIA_HWA`, `NOCTALIA_SOFTWARE_FALLBACK`, `TU_DEBUG` и `MESA_VK_WSI_PRESENT_MODE`.

```bash
cat "$PREFIX/libexec/mango-termux/runtime.env"
```

На Adreno 4xx/5xx/6xx (включая Adreno 610) установщик пишет
`~/.config/mango/low-end-gpu.conf` с `blur=0`, `blur_layer=0`, `blur_optimized=1` и одним проходом
blur, затем добавляет `source_optional=./low-end-gpu.conf` в `config.conf`. Это убирает
многопроходный blur, который на слабых по fill-rate GPU занимает большую часть кадра.
`NOCTALIA_SKIP_GPU_TUNING=1` отключает тюнинг, `NOCTALIA_GPU_MODEL=Adreno610` принудительно
включает low-end режим для теста. `run-mango.sh` выполняет ту же детекцию (`MANGO_GPU_MODEL`,
`MANGO_LOW_END_GPU`) и печатает строку с GPU при старте.

Для старой или альтернативной Qt-сборки (`NOCTALIA_HAS_QT=1`) лаунчер также экспортирует `QML2_IMPORT_PATH`, `QML_IMPORT_PATH`, `QT_PLUGIN_PATH`, `QT_QPA_PLATFORM_PLUGIN_PATH`, `QML_DISK_CACHE_PATH` и `QT_LOGGING_RULES`. Нативными также являются `TERM=xterm-256color`, если переменная не задана или равна `dumb`, `TERMINFO=$PREFIX/share/terminfo` и `FONTCONFIG_PATH="$PREFIX/etc/fonts"` при наличии каталога.

## 6. Интеграция с MangoWM

MangoWM записывает `MANGO_INSTANCE_SIGNATURE` с путём к своему IPC-сокету `$XDG_RUNTIME_DIR/mango-<pid>.sock` в `src/ipc/ipc.c`.

- Лаунчер сохраняет унаследованное значение, поэтому Noctalia определяет Mango и использует нативный workspace-бэкенд `mango-ipc` через `mmsg`. Если подпись отсутствует или непригодна, в лог пишется `Mango detected but MANGO_INSTANCE_SIGNATURE socket IPC is missing or unusable`, после чего используется `ext-workspace`.
- В `mics.conf` есть одна строка автозапуска `exec=sh -c 'sleep 0.2 && exec noctalia'`; установщик и `mango-integrate` обеспечивают наличие `source=./mics.conf` в `config.conf` и `env=TERMINAL,noctalia-terminal` в `env.conf`. Изменения идемпотентны и применяются к уже существующим конфигам. Биндинги `noctalia msg` по умолчанию не устанавливаются; при необходимости добавьте их в `config.conf` или подключаемый `binds.conf`. `noctalia msg ...` и `mmsg` — нативные клиенты, которым не нужен D-Bus, а `mmsg get version` проверяет живость IPC.
- `mango-integrate` принимает `--quiet`, `--check`, `--no-firefox`, `--no-terminals` и `-h`/`--help`; `--check` только читает файлы и завершается с ненулевым кодом при отсутствии обёрток или патченных элементов рабочего стола.
- Панели используют layer-shell, а `reserve_space = true` не даёт заголовкам тайловых окон скрываться под ними; верхние и нижние панели не забирают фокус клавиатуры, а оверлейные лаунчеры могут. `run-mango.sh --restart` и `mango-termux --restart` обновляют интеграцию и завершают оставшуюся Noctalia; `MANGO_SKIP_INTEGRATIONS=1` пропускает обновление интеграции.

```bash
ls -l "$PREFIX/tmp"/mango-*.sock
MANGO_INSTANCE_SIGNATURE="$(ls "$PREFIX/tmp"/mango-*.sock | head -1)" \
  mmsg get version
grep -n 'source=.*mics.conf' "$HOME/.config/mango/config.conf"
grep -n 'noctalia msg' "$HOME/.config/mango/config.conf" \
  "$HOME/.config/mango/binds.conf" 2>/dev/null || true
```

## 7. Дочерние приложения

Изоляцией дочерних процессов управляет `noctalia-exec`.

- Она читает `$PREFIX/tmp/mango-session.env`, но приоритет отдаёт живым значениям `WAYLAND_DISPLAY`, `DISPLAY`, `XDG_RUNTIME_DIR`, `DBUS_SESSION_BUS_ADDRESS`, `MANGO_INSTANCE_SIGNATURE`, `XCURSOR_THEME` и `XCURSOR_SIZE`.
- Она выставляет нативную идентичность Termux (`PREFIX`, `HOME`, `TMPDIR`, `PATH`, `SHELL`, `XDG_*`, `TERMINAL`, `TERM`) и удаляет переменные rootfs, glibc и приватного окружения Noctalia: `__EGL_VENDOR_LIBRARY_DIRS`, `LIBGL_DRIVERS_PATH`, `GBM_BACKENDS_PATH` из rootfs, `QML*`, `QT_*`, `MESA_SHADER_CACHE_*`, `NOCTALIA_*`, `LD_PRELOAD`, а также чужие переменные IM и XKB. `XDG_DATA_DIRS` остаётся `$PREFIX/share`, поэтому приложения, иконки и GSchemas из rootfs к детям не попадают. Обёртка завершается вызовом `exec "$@"`.
- Она восстанавливает нативный XKB и собирает пути KGSL и Turnip только из реальных файлов Termux в `$PREFIX/opt/mesa-kgsl` или `$PREFIX`, выставляя `MESA_LOADER_DRIVER_OVERRIDE=kgsl`, `GALLIUM_DRIVER=kgsl`, нативный `LIBGL_DRIVERS_PATH` и нативный Vulkan ICD при наличии.
- `noctalia-terminal` нужен потому, что `runInTerminal` вызывает `$TERMINAL` напрямую; обёртка работает через `noctalia-exec` и предпочитает `$PREFIX/bin/foot`, затем `kitty`, затем `ghostty`. `kitty` и `ghostty` — сборки X11 и требуют вложенного Xwayland, а `foot` нативный для Wayland; без них обёртка завершается с `noctalia-terminal: no supported terminal found in $PREFIX/bin`. Для пути по умолчанию установите `foot`: `apt install foot`. `mango-integrate` возвращает прямым записям терминалов исходный вид, направляет Firefox на `$PREFIX/bin/mango-firefox` и создаёт конфиги терминалов.

```bash
grep -H '^Exec=' "$PREFIX/share/applications/foot.desktop" \
  "$PREFIX/share/applications/kitty.desktop" \
  "$PREFIX/share/applications/com.mitchellh.ghostty.desktop" \
  "$PREFIX/share/applications/firefox.desktop"
command -v foot kitty ghostty firefox fish
```

## 8. Проверка

- `./install-noctalia-termux.sh --check` печатает строки `OK:` и `FAIL:` и проверяет системный загрузчик Termux (и приватную копию, если она есть), Mesa Zink, рабочий Vulkan ICD, приватные glibc Vulkan ICD-манифесты (`freedreno`/`lvp`), EGL в rootfs, маркер патченного `libEGL`, приватный патченный `libEGL`/EGL-манифест, `libstdc++` в rootfs, приватные ссылки, ссылки на ресурсы, манифест EGL, Vulkan ICD при наличии, `libxml2.so.2`, лаунчеры и их побайтовую идентичность, `noctalia-exec`, нативный `XDG_DATA_DIRS`, `runtime.env`, подключение автозапуска `mics.conf` и `mango-integrate --check`. Также выводится модель GPU, `/dev/kgsl-3d0`, поддержка KGSL в приватном Turnip, цель приватного ICD, `TU_DEBUG`/`MESA_VK_WSI_PRESENT_MODE`, `NOCTALIA_HWA`, и запускается `mango-gpu-probe --check`, если он установлен.
- Отсутствие `libdisplay-info.so.2` или `libvulkan_freedreno.so` в rootfs выводится как необязательное предупреждение, а не ошибка: Noctalia использует EGL, а `noctalia-exec` передаёт дочерним процессам нативный Vulkan.
- `mango-integrate --check` только читает файлы и завершается с ненулевым кодом при отсутствии обёрток или патченных записей. Отдельная проверка `./install-noctalia-termux.sh --check` сообщает об отсутствии `patchelf` как `FAIL: patchelf not found (patched fallback unavailable)`; прямой режим работает и без него.
- `"$PREFIX/bin/noctalia" --version` печатает установленную версию без запущенной сессии, а `pgrep -af` должен показывать один нативный процесс `noctalia` или `noctalia-native` и не показывать `proot`.
- `noctalia --diagnose` работает без запущенного композитора: печатает эффективное glibc-окружение (rootfs, нативный бинарник, рендерер, режим вывода, загрузчик, EGL, Vulkan ICD, флаги GPU/KGSL/HWA) и запускает GPU-пробу. Подробный лог Noctalia — `$HOME/.cache/noctalia/noctalia.log`; при ненулевом коде возврата лаунчер печатает его последние строки.
- `mango-gpu-probe` (ставится установщиком) печатает модель GPU, состояние KGSL, путь и цель ICD, поддержку KGSL, активные переменные Mesa и реальный `GL_RENDERER`. `mango-gpu-probe --check` завершается с ненулевым кодом, если `/dev/kgsl-3d0` есть, а рендерер программный (`llvmpipe`/`swrast`).
- Автозапуск настроен, если в `mics.conf` есть одна строка `exec=... noctalia`, в `config.conf` — `source=./mics.conf`, а в `env.conf` — `env=TERMINAL,noctalia-terminal`.
- В Termux:X11 появляется панель Noctalia, а `noctalia msg panel-toggle launcher` переключает лаунчер. Если этого не происходит, проверьте, что процесс унаследовал `MANGO_INSTANCE_SIGNATURE`.
- В логе композитора виден аппаратный рендерер, например `renderer="zink Vulkan 1.4(Turnip Adreno (TM) 735 (MESA_TURNIP))"`. `llvmpipe` быть не должно. Лог — `$PREFIX/tmp/mango-session.log`; каталог `$PREFIX/tmp` энергозависим и может очищаться при уходе Android в сон.
- `Waiting for Termux:X11 to resize to full screen ...` печатает `run-mango.sh`, пока ждёт, когда приложение Android закончит менять размер X11-вывода. Это нормально в течение нескольких секунд. Если ожидание не заканчивается, откройте Termux:X11, включите полноэкранный режим и выполните `mango-termux --restart`.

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

## 9. Устранение неполадок

- `fatal: eglInitialize failed` или `eglGetDisplay failed`: враппер печатает приватный libEGL, EGL-манифест, ICD JSON/целевой `.so` и команды починки. Проверьте, что `NOCTALIA_EGL_LIB` содержит `mango-egl-kopper`, и повторите `./install-noctalia-termux.sh --force --no-integrate`. Если `VK_ICD_FILENAMES` указывает под `$PREFIX/share/vulkan/icd.d`, это Bionic-манифест; враппер отвергает его и берёт приватный glibc ICD. Без Turnip ICD враппер использует приватный `lvp_icd` с программным fallback.
- `FAIL: no usable Noctalia rootfs found` означает, что ни одно дерево не прошло проверку: укажите `--rootfs`, задайте `NOCTALIA_ROOTFS` или разрешите автоматический bootstrap.
- `FAIL: rootfs is not usable` и `FAIL: NOCTALIA_ROOTFS is not usable` означают отсутствие обязательного файла rootfs.
- `FAIL: Termux loader missing` или `Termux glibc loader not found` означают отсутствие системного загрузчика; установите его командой `apt install glibc-repo && apt update && apt install glibc-runner` и повторите установщик. Если `glibc-runner` уже установлен, обновите репозиторий: старый установщик проверял приватную копию до её создания; текущий сначала проверяет `$PREFIX/glibc/lib/ld-linux-aarch64.so.1`, а затем копирует его в `$PREFIX/libexec/mango-termux/termux-glibc-libs/`.
- `rootfs Turnip has no KGSL support` или `private Turnip lacks KGSL support` означают, что выбранный драйвер собран только для DRM. Обычно установщик сам собирает KGSL-совместимый Turnip через `termux-compat/build-arch-turnip.sh`; запустите его вручную, если автосборка была пропущена (`NOCTALIA_SKIP_KGSL_BUILD=1`) или завершилась ошибкой. Проверьте `strings "$PREFIX/libexec/mango-termux/rootfs-libs/libvulkan_freedreno.so" | grep kgsl` и повторите установщик. Никогда не указывайте `VK_ICD_FILENAMES` на Bionic-манифест `$PREFIX/share/vulkan/icd.d`.
- `graphics stack is incomplete` означает, что не хватает Termux Mesa/Turnip или Mesa в rootfs; установите пакеты Termux командой `apt install x11-repo tur-repo && apt update && apt install mesa mesa-vulkan-icd-freedreno mesa-vulkan-icd-swrast mesa-zink vulkan-tools` (установщик пропускает `mesa-zink`, если он заменяет `mesa`), а Mesa в rootfs — командой `proot-distro login archlinuxarm -- pacman -S mesa vulkan-freedreno vulkan-swrast vulkan-tools`.
- `warning: /dev/kgsl-3d0 is present but HWA is not active` или `HWA: software rendering` означают, что приватный Turnip не поддерживает KGSL либо ICD указывает на `lvp`. Запустите `mango-gpu-probe --check`, сначала исправьте KGSL Turnip, затем повторите `./install-noctalia-termux.sh --force --no-integrate`.
- Adreno 610/6xx тормозит или пропускает кадры: оставьте `blur=0` в `~/.config/mango/low-end-gpu.conf` (установщик создаёт его автоматически). Не включайте многопроходный blur на слабом по fill-rate GPU; `NOCTALIA_SKIP_GPU_TUNING=1` используйте только если осознанно хотите более тяжёлый конфиг.
- `FAIL: private link missing`, `FAIL: runtime env missing or stale`, отсутствующий лаунчер, неполное приватное окружение и ошибки EGL/GBM требуют повторного запуска установщика, при необходимости с `--force`; глобальную ссылку `libxml2.so.2` создавать нельзя. Ошибки лаунчера `missing runtime env`, `installed rootfs is not usable`, `Termux glibc loader not found` и `NOCTALIA_ROOTFS=... does not match installed rootfs` означают то же самое.
- `fatal: could not locate library assets: fonts/noctalia-tabler.ttf and fonts/tabler.json are required` означает отсутствующие или устаревшие ссылки на ресурсы. Повторно запустите `./install-noctalia-termux.sh`; проверьте, что `$PREFIX/glibc/lib/assets` и `$PREFIX/glibc/share/noctalia/assets` указывают на `$ROOTFS/usr/share/noctalia/assets`. Для этого поиска Noctalia 5.6 игнорирует `NOCTALIA_ASSETS_DIR`.
- `noctalia` ничего не печатает и завершается или висит: Noctalia пишет лог в `$HOME/.cache/noctalia/noctalia.log`. Запустите `noctalia --diagnose`, чтобы увидеть Wayland-сокет, рендерер и загрузчик, и проверьте лог. При ненулевом коде возврата лаунчер печатает ошибку и хвост лога; если написано «another instance is already running», используйте `noctalia msg ...` или перезапустите сессию.
- `error: Wayland socket not found`: `mango` не запущен или `WAYLAND_DISPLAY` указывает на устаревший дисплей. Запустите `mango-termux` или используйте сокет из `ls "$PREFIX/tmp"/wayland-*`.
- Noctalia не запускается автоматически: установщик или `mango-integrate` должны оставить одну строку `exec=... noctalia` в `mics.conf`, `source=./mics.conf` в `config.conf` и `env=TERMINAL,noctalia-terminal` в `env.conf`; `--check` сообщает об отсутствующем подключении. Повторите установщик или `mango-integrate`; они идемпотентны и исправляют существующие конфиги.
- Биндинги `noctalia msg` не работают: по умолчанию они не устанавливаются. Добавьте их в `config.conf` или подключаемый `binds.conf` при необходимости.
- Предупреждения `--check` о `libdisplay-info.so.2` или `libvulkan_freedreno.so` не фатальны: Noctalia использует EGL, а `noctalia-exec` передаёт дочерним процессам нативный Vulkan. Установщик использует glob-шаблоны для библиотек Mesa, LLVM и ICU, поэтому обновление пакетов rootfs не требует правки скрипта.
- Noctalia чёрная или прозрачная: проверьте, что установлен кастомный `wlroots-termux`, что `termux-compat/install-egl-kopper.sh` поставил патченный `libEGL` (в бинарнике должен быть маркер `mango-egl-kopper`) и что в `runtime.env` есть `MESA_VK_WSI_DEBUG=sw`. Затем выполните `mango-termux --restart`. Рендерер `swrast`/`llvmpipe` в `$PREFIX/tmp/mango-session.log` означает, что патченный EGL или окружение Zink не применились.
- 4K-обои Noctalia (`3840x2160`) могут истощить swapchain вывода, особенно с анимированными обоями или непрерывным ущербом. Кастомный `wlroots-termux` поднимает `WLR_SWAPCHAIN_CAP` с 4 до 8 и переиспользует зависшие слоты, поэтому `No free output buffer slot` появляться не должно. Если сообщение всё же есть, проверьте установку кастомного wlroots и облегчите обои:
  - используйте статические (не анимированные) обои, масштабированные под разрешение экрана;
  - оставьте `blur=1 blur_optimized=1 blur_params_num_passes <= 2` в `$HOME/.config/mango/config.conf`;
  - избегайте анимаций и живых обоев в Noctalia при 4K;
  - после смены обоев выполните `mango-termux --restart`, чтобы MangoWM пересоздал swapchain вывода нужного размера.
- Откат графических изменений Noctalia: `apt install --reinstall wlroots` возвращает стоковый wlroots Termux. Чтобы вернуть исходный `libEGL` rootfs, скопируйте `$ROOTFS/root/libEGL_mesa.so.0.0.0.orig` обратно в `$ROOTFS/usr/lib/libEGL_mesa.so.0.0.0`. Делайте это только при удалении Noctalia; самому MangoWM ни то, ни другое не нужно.
- `noctalia: another instance is already running` означает, что занята блокировка запуска без аргументов: используйте `noctalia msg ...` или перезапустите сессию; `mango-ipc` и `msg` этой блокировкой не ограничены.
- `noctalia-terminal: no supported terminal found in $PREFIX/bin` означает, что не установлены `foot`, `kitty` или `ghostty`; установите один из них и перезапустите установщик, если обёртка отсутствует.
- Если дочернее приложение загружает EGL или Mesa из rootfs либо падает с ошибками glibc, оно запущено не через `noctalia-exec`: проверьте `launch_apps_custom_command = "noctalia-exec $CMD"` и выполните `mango-integrate`.
- Если Noctalia пишет в лог сообщение об отсутствии подписи, она запущена без пригодного унаследованного значения: запустите её из автозапуска MangoWM или экспортируйте живой сокет командой `MANGO_INSTANCE_SIGNATURE="$(ls "$PREFIX/tmp"/mango-*.sock | head -1)"`. Оставшееся предупреждение `/root/` исправляет `mango-integrate`: он копирует обои в `$HOME/Walls` и переписывает пути с резервными копиями `.mango-bak`; rootfs удалять не нужно.
- Ошибка Xwayland `fatal IO error 25` или исчезновение `:1` означают, что нужно сохранить значение по умолчанию `MANGO_XWAYLAND_GLAMOR=0` и перезапустить сессию; `1` снова включает DRI3 и glamor и может вернуть падения.

```bash
./install-noctalia-termux.sh --check
mango-integrate --check
pid=$(pgrep -f '/usr/bin/noctalia|libexec/mango-termux/noctalia-native' | head -1)
tr '\0' '\n' < "/proc/$pid/environ" | grep -E 'MANGO_INSTANCE_SIGNATURE|XKB_CONFIG_ROOT|TERMINAL'
```

## 10. Обновление и сброс

- Пакеты rootfs обновляются командой `proot-distro login archlinuxarm -- pacman -Syu --noconfirm` — это единственное оставшееся применение `proot-distro`; затем повторно запустите установщик, который обновляет приватные библиотеки, ссылки на ресурсы, `runtime.env`, лаунчеры и интеграцию. Установщик использует glob-шаблоны для библиотек Mesa, LLVM и ICU, поэтому обновление пакетов rootfs не требует правки скрипта. `mango-termux --restart` запускает новую нативную сессию и завершает оставшуюся Noctalia.
- Для сброса конфигурации и состояния перенесите `$HOME/.config/noctalia` и `$HOME/.local/state/noctalia` в пути с суффиксом `.bak` и перезапустите сессию; `$HOME/Walls` сохраняется, если его не нужно удалять явно.
- Удаление Noctalia и её графических переопределений: удалите `$HOME/.config/mango/mics.conf` (или строку `source=./mics.conf` из `config.conf`), выполните `apt install --reinstall wlroots`, при необходимости восстановите `libEGL` rootfs из `$ROOTFS/root/libEGL_mesa.so.0.0.0.orig` и перезапустите `mango-termux --restart`. MangoWM продолжит работать без Noctalia.

```bash
proot-distro login archlinuxarm -- pacman -Syu --noconfirm
./install-noctalia-termux.sh
mango-termux --restart
```
