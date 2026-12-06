# shellcheck shell=sh disable=SC2034
# Build OpenXRay from the upstream xray-16 sources.
#
# This is used with --build or after the user agrees to it when no prebuilt
# package is available.  When native packaging is possible the engine becomes
# a system package; otherwise it is installed into a user prefix.  Game
# resources and saves are never touched here.

OPENXRAY_SOURCE_URL=${OPENXRAY_SOURCE_URL:-https://github.com/OpenXRay/xray-16.git}
OPENXRAY_TAG=${OPENXRAY_TAG:-2921-january-2025-rc1}

source_defaults() {
    OPENXRAY_SOURCE_DIR=${OPENXRAY_SOURCE_DIR:-$HOME/.local/src/openxray}
    OPENXRAY_BUILD_DIR=${OPENXRAY_BUILD_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/openxray/build}
    OPENXRAY_PREFIX=${OPENXRAY_PREFIX:-$HOME/.local/opt/openxray}
}

source_engine_binary() {
    source_defaults
    for _seb_path in \
        "$OPENXRAY_PREFIX/bin/xr_3da" \
        "$OPENXRAY_PREFIX/games/xr_3da"
    do
        if [ -x "$_seb_path" ]; then
            engine_resolve "$_seb_path" && return 0
        fi
    done
    return 1
}

source_toolchain_ready() {
    command -v git >/dev/null 2>&1 && \
    command -v cmake >/dev/null 2>&1 && \
    command -v make >/dev/null 2>&1 && \
    { command -v cc >/dev/null 2>&1 || command -v gcc >/dev/null 2>&1; }
}

source_deps_packages() {
    case "${PKG_MANAGER:-none}" in
        apt-get|apt)
            printf '%s\n' 'build-essential cmake git pkg-config dpkg-dev file libsdl2-dev libopenal-dev libogg-dev libvorbis-dev libtheora-dev liblzo2-dev libjpeg-dev'
            ;;
        dnf|yum)
            printf '%s\n' 'gcc gcc-c++ make cmake git rpm-build pkgconf-pkg-config file SDL2-devel openal-soft-devel libogg-devel libvorbis-devel libtheora-devel lzo-devel libjpeg-turbo-devel'
            ;;
        zypper)
            printf '%s\n' 'gcc gcc-c++ make cmake git rpm-build pkg-config file libSDL2-devel openal-soft-devel libogg-devel libvorbis-devel libtheora-devel lzo-devel libjpeg-turbo-devel'
            ;;
        pacman)
            printf '%s\n' 'base-devel fakeroot cmake git pkgconf sdl2 openal libogg libvorbis libtheora lzo libjpeg-turbo'
            ;;
        apk)
            printf '%s\n' 'build-base cmake git abuild linux-headers pkgconf sdl2-dev openal-soft-dev libogg-dev libvorbis-dev libtheora-dev lzo-dev libjpeg-turbo-dev'
            ;;
        emerge)
            printf '%s\n' 'sys-devel/gcc sys-devel/make dev-util/cmake dev-util/pkgconf dev-vcs/git media-libs/libsdl2 media-libs/openal media-libs/libogg media-libs/libvorbis media-libs/libtheora dev-libs/lzo media-libs/libjpeg-turbo'
            ;;
        *)
            return 1
            ;;
    esac
}

source_install_deps() {
    if [ "${SKIP_DEPS:-0}" = "1" ]; then
        oxr_debug "Установка зависимостей сборки пропущена (SKIP_DEPS=1)."
        return 0
    fi

    _sid_packages=$(source_deps_packages) || {
        oxr_warn "Пакетный менеджер не найден; установите зависимости сборки вручную."
        return 1
    }

    case "${PKG_MANAGER:-none}" in
        apt-get)
            # shellcheck disable=SC2086
            oxr_run_priv apt-get install -y --no-install-recommends $_sid_packages
            ;;
        apt)
            # shellcheck disable=SC2086
            oxr_run_priv apt install -y --no-install-recommends $_sid_packages
            ;;
        dnf)
            # shellcheck disable=SC2086
            oxr_run_priv dnf install -y $_sid_packages
            ;;
        yum)
            # shellcheck disable=SC2086
            oxr_run_priv yum install -y $_sid_packages
            ;;
        zypper)
            # shellcheck disable=SC2086
            oxr_run_priv zypper --non-interactive --no-confirm \
                install $_sid_packages
            ;;
        pacman)
            # shellcheck disable=SC2086
            oxr_run_priv pacman -S --needed --noconfirm $_sid_packages
            ;;
        apk)
            # shellcheck disable=SC2086
            oxr_run_priv apk add $_sid_packages
            ;;
        emerge)
            # shellcheck disable=SC2086
            oxr_run_priv emerge --ask=n --noreplace $_sid_packages
            ;;
        rpm-ostree)
            oxr_error "На immutable-системе зависимости сборки нельзя поставить в текущий образ."
            oxr_error "Установите их через rpm-ostree, перезагрузитесь и повторите:"
            oxr_error "  sudo rpm-ostree install $_sid_packages"
            return "$EX_DEPENDENCY"
            ;;
        nix|nix-env)
            oxr_error "Для сборки на NixOS нужны зависимости из nixpkgs."
            oxr_error "Запустите setup внутри оболочки с git, cmake, gcc, SDL2,"
            oxr_error "OpenAL, libogg, libvorbis, libtheora, lzo и libjpeg."
            return "$EX_DEPENDENCY"
            ;;
        *)
            oxr_warn "Автоматическая установка зависимостей недоступна."
            return 1
            ;;
    esac
}

source_prepare_checkout() {
    source_defaults
    _spc_src=$OPENXRAY_SOURCE_DIR

    if [ -d "$_spc_src/.git" ]; then
        oxr_info "Использую существующий git-клон: $_spc_src"
        if [ -n "$OPENXRAY_TAG" ]; then
            _spc_current=$(git -C "$_spc_src" describe --tags --exact-match 2>/dev/null || true)
            if [ "$_spc_current" != "$OPENXRAY_TAG" ]; then
                if [ -n "$(git -C "$_spc_src" status --porcelain 2>/dev/null | sed -n '1p')" ]; then
                    oxr_warn "В $_spc_src есть локальные изменения; собираю текущее состояние."
                else
                    oxr_info "Переключаю $_spc_src на тег $OPENXRAY_TAG..."
                    if ! oxr_run git -C "$_spc_src" fetch --tags --depth 1 origin; then
                        oxr_run git -C "$_spc_src" fetch --tags origin || return 1
                    fi
                    oxr_run git -C "$_spc_src" checkout --detach "$OPENXRAY_TAG" || return 1
                    oxr_run git -C "$_spc_src" submodule update --init --recursive --depth 1 || return 1
                fi
            fi
        fi
        return 0
    fi

    if [ -d "$_spc_src" ]; then
        if [ -f "$_spc_src/CMakeLists.txt" ]; then
            oxr_info "Использую исходники без git: $_spc_src"
            return 0
        fi
        oxr_error "Каталог $_spc_src существует, но не похож на исходники OpenXRay."
        return "$EX_CONFLICT"
    fi

    _spc_parent=$(oxr_dirname "$_spc_src")
    oxr_mkdir_p "$_spc_parent" || return 1
    _spc_stage="$_spc_parent/.openxray-src.$$"
    if [ -e "$_spc_stage" ]; then
        oxr_error "Временный каталог уже существует: $_spc_stage"
        return "$EX_CONFLICT"
    fi
    oxr_info "Клонирую OpenXRay $OPENXRAY_TAG в $_spc_src..."
    if ! oxr_run env GIT_TERMINAL_PROMPT=0 git clone \
        --recursive --depth 1 --shallow-submodules \
        --branch "$OPENXRAY_TAG" "$OPENXRAY_SOURCE_URL" "$_spc_stage"; then
        rm -rf -- "$_spc_stage" 2>/dev/null || true
        oxr_error "Не удалось клонировать исходники OpenXRay."
        return "$EX_DEPENDENCY"
    fi
    if [ "${DRY_RUN:-0}" = "1" ]; then
        return 0
    fi
    if ! mv -- "$_spc_stage" "$_spc_src"; then
        rm -rf -- "$_spc_stage" 2>/dev/null || true
        return 1
    fi
    return 0
}

source_default_jobs() {
    # A parallel C++ build can need several GiB per compiler process.  Cap the
    # default by available RAM so a first run does not get OOM-killed on a
    # desktop with many cores but comparatively little memory.
    _sdj_jobs=$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf '2')
    _sdj_mem_gib=0
    if [ -r /proc/meminfo ]; then
        _sdj_mem_gib=$(awk '/^MemTotal:/ { printf "%d", $2 / 1048576 }' \
            /proc/meminfo 2>/dev/null || printf '0')
    fi
    case "$_sdj_jobs" in ''|*[!0-9]*|0) _sdj_jobs=2 ;; esac
    case "$_sdj_mem_gib" in ''|*[!0-9]*) _sdj_mem_gib=0 ;; esac
    if [ "$_sdj_mem_gib" -gt 0 ]; then
        _sdj_mem_jobs=$((_sdj_mem_gib / 4))
        [ "$_sdj_mem_jobs" -ge 1 ] || _sdj_mem_jobs=1
        [ "$_sdj_mem_jobs" -lt "$_sdj_jobs" ] && _sdj_jobs=$_sdj_mem_jobs
    fi
    printf '%s\n' "$_sdj_jobs"
}

source_install() {
    source_defaults

    if ! source_toolchain_ready; then
        oxr_info "Устанавливаю зависимости сборки..."
        if ! source_install_deps; then
            oxr_warn "Не удалось установить все зависимости автоматически."
        fi
    fi

    if ! source_toolchain_ready; then
        oxr_error "Для сборки нужны git, cmake, make и компилятор C/C++."
        oxr_error "Установите их и повторите: setup --build"
        return "$EX_DEPENDENCY"
    fi

    source_prepare_checkout || return $?

    if [ -z "${OPENXRAY_JOBS:-}" ]; then
        OPENXRAY_JOBS=$(source_default_jobs)
    fi
    case "$OPENXRAY_JOBS" in
        ''|*[!0-9]*|0) OPENXRAY_JOBS=2 ;;
    esac

    if packagebuild_supported; then
        if packagebuild_build; then
            if packagebuild_install; then
                return 0
            fi
            oxr_warn "Собранный пакет не установлен; перехожу к локальной сборке."
        else
            oxr_warn "Нативный пакет не собран; устанавливаю движок локально."
        fi
    else
        oxr_info "Нативная упаковка для этой системы недоступна; собираю движок локально."
    fi

    oxr_info "Конфигурирую сборку в $OPENXRAY_BUILD_DIR..."
    oxr_run cmake -S "$OPENXRAY_SOURCE_DIR" -B "$OPENXRAY_BUILD_DIR" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$OPENXRAY_PREFIX" \
        -DCMAKE_INSTALL_LIBDIR=lib \
        -DCMAKE_INSTALL_RPATH="\$ORIGIN/../lib;\$ORIGIN/../lib64" \
        -DUSE_LTO=OFF \
        -DMEMORY_ALLOCATOR=standard || {
        oxr_error "Конфигурация CMake не удалась. Смотрите вывод выше."
        return "$EX_DEPENDENCY"
    }

    oxr_info "Собираю OpenXRay (${OPENXRAY_JOBS} потоков). Это может занять 10-40 минут..."
    oxr_run cmake --build "$OPENXRAY_BUILD_DIR" --parallel "$OPENXRAY_JOBS" || {
        oxr_error "Сборка OpenXRay не удалась."
        return "$EX_ENGINE"
    }

    oxr_info "Устанавливаю движок в $OPENXRAY_PREFIX..."
    oxr_run cmake --build "$OPENXRAY_BUILD_DIR" --target install || {
        oxr_error "Установка движка не удалась."
        return "$EX_ENGINE"
    }

    if [ "${DRY_RUN:-0}" = "1" ]; then
        ENGINE_BIN="$OPENXRAY_PREFIX/bin/xr_3da"
        ENGINE_PREFIX=$OPENXRAY_PREFIX
        ENGINE_DATA_DIR="$OPENXRAY_PREFIX/share/openxray"
        ENGINE_LD_LIBRARY_PATH=''
        ENGINE_KIND='native'
        ENGINE_PROVIDER='source'
        ENGINE_INSTALL_METHOD='source'
        ENGINE_PACKAGE="source:$OPENXRAY_TAG"
        ENGINE_BUILD_DIR=$OPENXRAY_BUILD_DIR
        ENGINE_SOURCE_DIR=$OPENXRAY_SOURCE_DIR
        ENGINE_INSTALLED_BY_US=1
        ENGINE_REBOOT_REQUIRED=0
        ENGINE_UNINSTALL_HINT="cmake --build '$OPENXRAY_BUILD_DIR' --target uninstall"
        return 0
    fi

    _si_bin=$(source_engine_binary) || {
        oxr_error "Сборка завершилась, но xr_3da не найден в $OPENXRAY_PREFIX."
        return "$EX_ENGINE"
    }
    ENGINE_BIN=$_si_bin
    ENGINE_PREFIX=$OPENXRAY_PREFIX
    ENGINE_DATA_DIR=$(engine_data_dir_for "$_si_bin" || true)
    ENGINE_LD_LIBRARY_PATH=$(engine_lib_dirs_for "$_si_bin" "$ENGINE_DATA_DIR")
    ENGINE_KIND='native'
    ENGINE_PROVIDER='source'
    ENGINE_INSTALL_METHOD='source'
    ENGINE_PACKAGE="source:$OPENXRAY_TAG"
    ENGINE_BUILD_DIR=$OPENXRAY_BUILD_DIR
    ENGINE_SOURCE_DIR=$OPENXRAY_SOURCE_DIR
    ENGINE_INSTALLED_BY_US=1
    ENGINE_REBOOT_REQUIRED=0
    ENGINE_UNINSTALL_HINT="cmake --build '$OPENXRAY_BUILD_DIR' --target uninstall"

    if [ -z "$ENGINE_DATA_DIR" ] || [ ! -r "$ENGINE_DATA_DIR/fsgame.ltx" ]; then
        oxr_warn "Не найден fsgame.ltx в каталоге данных движка (${ENGINE_DATA_DIR:-неизвестно})."
    fi
    engine_probe "$ENGINE_BIN" || {
        oxr_error "Собранный движок несовместим с этой системой."
        return "$EX_ABI"
    }
    return 0
}

source_uninstall() {
    # Use the prefix and build directory recorded by setup.  Environment
    # variables are accepted only when explicitly provided by the user.
    _su_prefix=${ENGINE_PREFIX:-}
    if [ -z "$_su_prefix" ] && [ "${PREFIX_EXPLICIT:-0}" = "1" ]; then
        _su_prefix=${OPENXRAY_PREFIX:-}
    fi
    _su_build=${ENGINE_BUILD_DIR:-}
    if [ -z "$_su_build" ] && [ "${BUILD_DIR_EXPLICIT:-0}" = "1" ]; then
        _su_build=${OPENXRAY_BUILD_DIR:-}
    fi

    if [ -z "$_su_prefix" ]; then
        oxr_error "Неизвестен каталог установки движка; удаление отменено."
        return 1
    fi

    _su_prefix=$(oxr_abs_path "$_su_prefix")
    _su_prefix=$(oxr_canonical_dir "$_su_prefix")
    while [ "${_su_prefix%/}" != "$_su_prefix" ] && [ "$_su_prefix" != "/" ]; do
        _su_prefix=${_su_prefix%/}
    done
    _su_home=$(oxr_canonical_dir "$HOME")
    while [ "${_su_home%/}" != "$_su_home" ] && [ "$_su_home" != "/" ]; do
        _su_home=${_su_home%/}
    done
    if [ -z "$_su_home" ] || [ "$_su_home" = "/" ]; then
        oxr_error "Не удалось определить домашний каталог; удаление отменено."
        return 1
    fi

    case "$_su_prefix" in
        ''|'/'|"$_su_home"|*'/../'*|*/..|*'/./'*|*/.|*'//'*)
            oxr_error "Небезопасный prefix для удаления: '${_su_prefix}'."
            return 1
            ;;
    esac
    for _su_system in /usr /bin /sbin /lib /lib64 /lib32 /etc /var /boot \
        /dev /proc /sys /run /opt /srv /root
    do
        case "$_su_prefix" in
            "$_su_system"|"$_su_system"/*)
                oxr_error "Отказываюсь удалять движок из системного каталога: $_su_prefix"
                oxr_error "Удалите его вручную, если он действительно установлен туда."
                return 1
                ;;
        esac
    done
    if ! oxr_path_under "$_su_prefix" "$_su_home"; then
        oxr_error "Автоматическое удаление разрешено только для prefix внутри $_su_home."
        oxr_error "Текущий prefix: $_su_prefix"
        return 1
    fi
    for _su_base in "$_su_home/.local" "$_su_home/.local/opt" "$_su_home/.local/share" \
        "$_su_home/.local/state" "$_su_home/.local/bin" "$_su_home/.config" "$_su_home/.cache"
    do
        if [ "$_su_prefix" = "$_su_base" ]; then
            oxr_error "Отказываюсь удалять стандартный пользовательский каталог: $_su_prefix"
            return 1
        fi
    done

    if [ -z "$_su_build" ]; then
        oxr_error "Неизвестен каталог сборки движка; удаление отменено."
        return 1
    fi
    _su_build=$(oxr_abs_path "$_su_build")
    _su_manifest="$_su_build/install_manifest.txt"
    if [ ! -f "$_su_manifest" ]; then
        oxr_error "Не найден install_manifest.txt: $_su_manifest"
        oxr_error "Удалите движок вручную: rm -rf '$_su_prefix' (только если он создан setup)."
        return 1
    fi

    oxr_info "Удаляю файлы движка по install_manifest.txt..."
    _su_seen=0
    _su_failed=0
    while IFS= read -r _su_file; do
        [ -n "$_su_file" ] || continue
        _su_seen=$((_su_seen + 1))
        case "$_su_file" in
            /*) ;;
            *)
                oxr_warn "Пропускаю относительный путь в манифесте: $_su_file"
                _su_failed=1
                continue
                ;;
        esac
        case "$_su_file" in
            *'/../'*|*/..|*'/./'*|*/.|*'//'*)
                oxr_warn "Пропускаю подозрительный путь в манифесте: $_su_file"
                _su_failed=1
                continue
                ;;
        esac
        if ! oxr_path_under "$_su_file" "$_su_prefix"; then
            oxr_warn "Пропускаю путь вне prefix: $_su_file"
            _su_failed=1
            continue
        fi
        if [ -d "$_su_file" ] && [ ! -L "$_su_file" ]; then
            oxr_debug "Пропускаю каталог из манифеста: $_su_file"
            continue
        fi
        oxr_remove_file "$_su_file" || {
            oxr_warn "Не удалось удалить: $_su_file"
            _su_failed=1
        }
    done < "$_su_manifest"

    if [ "$_su_seen" -eq 0 ]; then
        oxr_error "Манифест установки пуст: $_su_manifest"
        return 1
    fi
    if [ "${DRY_RUN:-0}" != "1" ]; then
        find "$_su_prefix" -depth -type d -empty -exec rmdir -- {} \; \
            2>/dev/null || true
    fi
    [ "$_su_failed" -eq 0 ] || return 1
    return 0
}
