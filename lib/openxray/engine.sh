# shellcheck shell=sh disable=SC2034
# Engine discovery, ABI checks and installation orchestration.
#
# Two installation routes exist:
#   package - a prebuilt native package for the detected distribution
#   source  - a build from the upstream xray-16 sources, packaged natively
#             when possible and installed into a user prefix otherwise
#
# AUR, Nix, PPA and third-party repositories are deliberately not used.

ENGINE_BIN=${ENGINE_BIN:-}
ENGINE_DATA_DIR=${ENGINE_DATA_DIR:-}
ENGINE_LD_LIBRARY_PATH=${ENGINE_LD_LIBRARY_PATH:-}
ENGINE_PREFIX=${ENGINE_PREFIX:-}
ENGINE_KIND=${ENGINE_KIND:-native}
ENGINE_METHOD=${ENGINE_METHOD:-auto}
ENGINE_PROVIDER=${ENGINE_PROVIDER:-}
ENGINE_INSTALL_METHOD=${ENGINE_INSTALL_METHOD:-}
ENGINE_PACKAGE=${ENGINE_PACKAGE:-}
ENGINE_BUILD_DIR=${ENGINE_BUILD_DIR:-}
ENGINE_SOURCE_DIR=${ENGINE_SOURCE_DIR:-}
ENGINE_ELF=${ENGINE_ELF:-0}
ENGINE_ABI_OK=${ENGINE_ABI_OK:-1}
ENGINE_MISSING_LIBS=${ENGINE_MISSING_LIBS:-}
ENGINE_INSTALLED_BY_US=${ENGINE_INSTALLED_BY_US:-0}
ENGINE_UNINSTALL_HINT=${ENGINE_UNINSTALL_HINT:-}
ENGINE_REBOOT_REQUIRED=${ENGINE_REBOOT_REQUIRED:-0}

engine_known_paths() {
    printf '%s\n' \
        "$HOME/.local/opt/openxray/bin/xr_3da" \
        "$HOME/.local/bin/xr_3da" \
        "/usr/local/bin/xr_3da" \
        "/usr/local/games/xr_3da" \
        "/usr/bin/xr_3da" \
        "/usr/games/xr_3da" \
        "/opt/openxray/bin/xr_3da"
}

engine_resolve() {
    # Resolve an executable path, including profile symlinks.
    _er_candidate=$1
    [ -n "$_er_candidate" ] || return 1
    case "$_er_candidate" in
        */*)
            [ -f "$_er_candidate" ] || [ -L "$_er_candidate" ] || return 1
            _er_candidate=$(oxr_abs_path "$_er_candidate")
            ;;
    esac
    _er_resolved=$(oxr_real_path "$_er_candidate" 2>/dev/null || printf '%s' "$_er_candidate")
    [ -f "$_er_resolved" ] && [ -x "$_er_resolved" ] || return 1
    printf '%s\n' "$_er_resolved"
}

engine_find_system_binary() {
    # Prefer system locations so a stale user-prefix build cannot shadow a
    # package that was just installed.
    for _efsb_path in \
        /usr/bin/xr_3da \
        /usr/games/xr_3da \
        /usr/local/bin/xr_3da \
        /usr/local/games/xr_3da \
        /opt/openxray/bin/xr_3da
    do
        if [ -x "$_efsb_path" ]; then
            engine_resolve "$_efsb_path" && return 0
        fi
    done
    _efsb_path=$(command -v xr_3da 2>/dev/null || true)
    if [ -n "$_efsb_path" ]; then
        engine_resolve "$_efsb_path" && return 0
    fi
    return 1
}

engine_find_existing() {
    if [ -n "${ENGINE_BIN_OVERRIDE:-}" ]; then
        engine_resolve "$ENGINE_BIN_OVERRIDE" && return 0
    fi
    if [ -n "${OPENXRAY_ENGINE:-}" ]; then
        engine_resolve "$OPENXRAY_ENGINE" && return 0
    fi
    if [ -n "${ENGINE_BIN:-}" ]; then
        engine_resolve "$ENGINE_BIN" && return 0
    fi
    _efe_path=$(command -v xr_3da 2>/dev/null || true)
    if [ -n "$_efe_path" ]; then
        engine_resolve "$_efe_path" && return 0
    fi
    while IFS= read -r _efe_known; do
        [ -n "$_efe_known" ] || continue
        engine_resolve "$_efe_known" && return 0
    done <<EOF
$(engine_known_paths)
EOF
    return 1
}

engine_prefix_from_bin() {
    _epb_bin=$1
    _epb_dir=$(oxr_dirname "$_epb_bin")
    case "$_epb_dir" in
        */bin|*/bin/*) printf '%s\n' "$(oxr_dirname "$_epb_dir")" ;;
        *) printf '%s\n' "$_epb_dir" ;;
    esac
}

engine_data_dir_for() {
    _edd_bin=$1
    _edd_prefix=$(engine_prefix_from_bin "$_edd_bin")
    _edd_real_bin=$(oxr_real_path "$_edd_bin" 2>/dev/null || printf '%s' "$_edd_bin")
    _edd_real_prefix=$(engine_prefix_from_bin "$_edd_real_bin")
    for _edd_candidate in \
        "$_edd_prefix/share/openxray" \
        "$_edd_real_prefix/share/openxray" \
        "$_edd_prefix/share/xray-16" \
        "$_edd_real_prefix/share/xray-16" \
        "/usr/share/openxray" \
        "/usr/local/share/openxray" \
        "$HOME/.local/share/openxray"
    do
        if [ -r "$_edd_candidate/fsgame.ltx" ]; then
            printf '%s\n' "$_edd_candidate"
            return 0
        fi
    done
    return 1
}

engine_lib_dirs_for() {
    # Print a colon-separated LD_LIBRARY_PATH value.  Empty means the system
    # linker or RPATH already knows where the libraries are.
    _eld_bin=$1
    _eld_data=${2:-}
    _eld_prefix=$(engine_prefix_from_bin "$_eld_bin")
    _eld_real_bin=$(oxr_real_path "$_eld_bin" 2>/dev/null || printf '%s' "$_eld_bin")
    _eld_real_prefix=$(engine_prefix_from_bin "$_eld_real_bin")
    _eld_out=''

    case "$_eld_prefix" in
        /usr|/usr/local|/nix/store/*) return 0 ;;
    esac

    for _eld_dir in \
        "$_eld_prefix/lib" \
        "$_eld_prefix/lib64" \
        "$_eld_prefix/lib/x86_64-linux-gnu" \
        "$_eld_prefix/lib/aarch64-linux-gnu" \
        "$_eld_real_prefix/lib" \
        "$_eld_real_prefix/lib64" \
        "$_eld_real_prefix/lib/x86_64-linux-gnu" \
        "$_eld_real_prefix/lib/aarch64-linux-gnu"
    do
        [ -d "$_eld_dir" ] || continue
        if [ -n "$(find "$_eld_dir" -maxdepth 1 -type f \( -name 'xrEngine.so*' -o -name 'xrCore.so*' \) 2>/dev/null | sed -n '1p')" ]; then
            case ":$_eld_out:" in
                *":$_eld_dir:"*) ;;
                *) if [ -z "$_eld_out" ]; then _eld_out=$_eld_dir; else _eld_out="$_eld_out:$_eld_dir"; fi ;;
            esac
        fi
    done

    if [ -z "$_eld_out" ] && [ -n "$_eld_data" ]; then
        _eld_found=$(find "$(oxr_dirname "$_eld_data")" -maxdepth 4 -type f -name 'xrEngine.so*' 2>/dev/null | sed -n '1p')
        if [ -n "$_eld_found" ]; then
            _eld_out=$(oxr_dirname "$_eld_found")
        fi
    fi
    printf '%s\n' "$_eld_out"
}

engine_elf_machine_matches() {
    _eem_machine=$1
    case "$ARCH_FAMILY:$_eem_machine" in
        x86_64:*X86-64*) return 0 ;;
        x86:*Intel\ 80386*|x86:*Intel\ 80486*) return 0 ;;
        aarch64:*AArch64*) return 0 ;;
        arm:*ARM*) return 0 ;;
        ppc64le:*PowerPC64*) return 0 ;;
        e2k:*E2K*|e2k:*Elbrus*) return 0 ;;
        riscv64:*RISC-V*) return 0 ;;
        *) return 1 ;;
    esac
}

engine_glibc_compare() {
    # returns 0 when $1 >= $2
    awk -v a="$1" -v b="$2" 'BEGIN {
        na = split(a, A, ".");
        nb = split(b, B, ".");
        n = (na > nb ? na : nb);
        for (i = 1; i <= n; i++) {
            if ((A[i] + 0) > (B[i] + 0)) exit 0;
            if ((A[i] + 0) < (B[i] + 0)) exit 1;
        }
        exit 0;
    }'
}

engine_probe() {
    # Inspect a native engine binary.  Wrapper scripts are accepted.
    _ep_bin=$1
    ENGINE_ELF=0
    ENGINE_ABI_OK=1
    ENGINE_MISSING_LIBS=''

    if [ ! -f "$_ep_bin" ] || [ ! -x "$_ep_bin" ]; then
        oxr_error "Движок не найден или не исполняемый: $_ep_bin"
        return "$EX_ENGINE"
    fi

    _ep_magic=$(head -c 4 < "$_ep_bin" 2>/dev/null | od -An -tx1 2>/dev/null | tr -d ' \n')
    if [ "$_ep_magic" != "7f454c46" ]; then
        oxr_debug "Движок не является ELF-файлом (обёртка/скрипт): $_ep_bin"
        return 0
    fi
    ENGINE_ELF=1

    if command -v readelf >/dev/null 2>&1; then
        _ep_header=$(LC_ALL=C readelf -h -- "$_ep_bin" 2>/dev/null || true)
        _ep_machine=$(printf '%s\n' "$_ep_header" | sed -n 's/^[[:space:]]*Machine:[[:space:]]*//p' | sed 's/[[:space:]]*$//')
        _ep_class=$(printf '%s\n' "$_ep_header" | sed -n 's/^[[:space:]]*Class:[[:space:]]*//p' | sed 's/[[:space:]]*$//')
        if [ -n "$_ep_machine" ] && ! engine_elf_machine_matches "$_ep_machine"; then
            oxr_error "Архитектура движка ($_ep_machine) не совпадает с системой ($ARCH)."
            ENGINE_ABI_OK=0
        fi
        case "$ARCH_BITS:$_ep_class" in
            64:*ELF64*) ;;
            32:*ELF32*) ;;
            *:*) oxr_warn "Класс ELF ($_ep_class) не совпадает с разрядностью системы ($ARCH_BITS)." ;;
        esac

        _ep_interp=$(LC_ALL=C readelf -l -- "$_ep_bin" 2>/dev/null | sed -n 's/.*interpreter: \(.*\)/\1/p' | sed -n '1p')
        case "$LIBC:$_ep_interp" in
            musl:*ld-linux*)
                oxr_error "Бинарник собран под glibc, а система использует musl. Нужна сборка под musl."
                ENGINE_ABI_OK=0
                ;;
            glibc:*ld-musl*)
                oxr_error "Бинарник собран под musl, а система использует glibc."
                ENGINE_ABI_OK=0
                ;;
        esac

        _ep_max_glibc=$(LC_ALL=C readelf -V -- "$_ep_bin" 2>/dev/null | \
            sed -n 's/.*Name: GLIBC_\([0-9][0-9.]*\).*/\1/p' | \
            awk -F. '{ if ($1 > max1 || ($1 == max1 && $2 > max2) || ($1 == max1 && $2 == max2 && $3 > max3)) { max1=$1; max2=$2; max3=$3 } } END { if (max1 != "") printf "%s.%s.%s\n", max1, max2+0, max3+0 }')
        _ep_max_glibc=$(printf '%s' "$_ep_max_glibc" | sed 's/\.0$//')
        if [ -n "$_ep_max_glibc" ] && [ "$LIBC" = "glibc" ] && [ -n "$LIBC_VERSION" ]; then
            if ! engine_glibc_compare "$LIBC_VERSION" "$_ep_max_glibc"; then
                oxr_error "Движок требует glibc $_ep_max_glibc, в системе $LIBC_VERSION. Нужна сборка под эту систему."
                ENGINE_ABI_OK=0
            else
                oxr_debug "glibc: требуется $_ep_max_glibc, доступно $LIBC_VERSION"
            fi
        fi
    else
        oxr_warn "readelf не найден: проверка архитектуры и glibc ограничена."
    fi

    if command -v ldd >/dev/null 2>&1; then
        _ep_ld_path=${ENGINE_LD_LIBRARY_PATH:-}
        if [ -n "${LD_LIBRARY_PATH:-}" ]; then
            if [ -n "$_ep_ld_path" ]; then
                _ep_ld_path="$_ep_ld_path:$LD_LIBRARY_PATH"
            else
                _ep_ld_path=$LD_LIBRARY_PATH
            fi
        fi
        _ep_ldd=$(LC_ALL=C LD_LIBRARY_PATH="$_ep_ld_path" ldd -- "$_ep_bin" 2>&1 || true)
        _ep_missing=$(printf '%s\n' "$_ep_ldd" | sed -n 's/.*not found.*/&/p')
        if [ -n "$_ep_missing" ]; then
            ENGINE_MISSING_LIBS=$_ep_missing
            oxr_error "Не найдены разделяемые библиотеки:"
            printf '%s\n' "$_ep_missing" >&2
            oxr_error "Установите соответствующие пакеты или укажите LD_LIBRARY_PATH."
            ENGINE_ABI_OK=0
        fi
    fi

    [ "$ENGINE_ABI_OK" = "1" ]
}

engine_set_from_binary() {
    # engine_set_from_binary BINARY METHOD PACKAGE INSTALLED_BY_US
    _esfb_in=$1
    _esfb_method=$2
    _esfb_package=$3
    _esfb_by_us=$4

    _esfb_bin=$(engine_resolve "$_esfb_in") || {
        oxr_error "Исполняемый xr_3da не найден: $_esfb_in"
        return "$EX_ENGINE"
    }

    ENGINE_BIN=$_esfb_bin
    ENGINE_PREFIX=$(engine_prefix_from_bin "$_esfb_bin")
    ENGINE_DATA_DIR=$(engine_data_dir_for "$_esfb_bin" || true)
    ENGINE_LD_LIBRARY_PATH=$(engine_lib_dirs_for "$_esfb_bin" "$ENGINE_DATA_DIR")
    ENGINE_KIND='native'
    ENGINE_PROVIDER='package'
    case "$_esfb_method" in
        source*) ENGINE_PROVIDER='source' ;;
    esac
    ENGINE_INSTALL_METHOD=$_esfb_method
    ENGINE_PACKAGE=$_esfb_package
    ENGINE_INSTALLED_BY_US=$_esfb_by_us
    ENGINE_REBOOT_REQUIRED=0

    if [ -z "$ENGINE_DATA_DIR" ] || [ ! -r "$ENGINE_DATA_DIR/fsgame.ltx" ]; then
        oxr_warn "Не найден fsgame.ltx в каталоге данных движка (${ENGINE_DATA_DIR:-неизвестно})."
    fi

    engine_probe "$ENGINE_BIN" || {
        oxr_error "Движок установлен, но несовместим с этой системой."
        return "$EX_ABI"
    }
    return 0
}

engine_register_package() {
    # Registers a package that the system package manager has just installed.
    if [ "${PKG_MANAGER:-}" = "rpm-ostree" ]; then
        _erp_bin=$(engine_find_system_binary 2>/dev/null || true)
        if [ -z "$_erp_bin" ]; then
            oxr_info "Пакет добавлен в следующий образ rpm-ostree."
            oxr_info "После перезагрузки движок появится в /usr/bin/xr_3da."
            ENGINE_BIN='/usr/bin/xr_3da'
            ENGINE_PREFIX='/usr'
            ENGINE_DATA_DIR='/usr/share/openxray'
            ENGINE_LD_LIBRARY_PATH=''
            ENGINE_KIND='native'
            ENGINE_PROVIDER='package'
            ENGINE_INSTALL_METHOD="package:${PKG_MANAGER}"
            ENGINE_PACKAGE=$PACKAGE_NAME
            ENGINE_INSTALLED_BY_US=1
            ENGINE_UNINSTALL_HINT=''
            ENGINE_REBOOT_REQUIRED=1
            return 0
        fi
    fi

    _erp_bin=$(engine_find_system_binary 2>/dev/null || true)
    [ -n "$_erp_bin" ] || {
        oxr_error "Пакет установлен, но xr_3da не найден в системе."
        oxr_error "Проверьте содержимое пакета: ${PACKAGE_FILE:-неизвестно}"
        return "$EX_ENGINE"
    }
    engine_set_from_binary "$_erp_bin" "package:${PKG_MANAGER:-unknown}" \
        "$PACKAGE_NAME" 1 || return $?
    ENGINE_UNINSTALL_HINT=''
    return 0
}

engine_install_package() {
    package_install || return $?
    engine_register_package
}

engine_offer_source_build() {
    if [ "${BUILD_FROM_SOURCE:-0}" = "1" ]; then
        return 0
    fi
    oxr_warn "Готовый пакет для этой системы не установлен."
    if [ ! -t 0 ] || [ "${ASSUME_YES:-0}" = "1" ]; then
        oxr_error "Можно собрать пакет движка из исходников xray-16:"
        oxr_error "  setup --build"
        return 1
    fi
    printf '%s' "Собрать пакет движка из исходников xray-16? [y/N]: " >&2
    IFS= read -r _eosb_answer || _eosb_answer=''
    case "$_eosb_answer" in
        y|Y|yes|YES|да|ДА|д|Д) return 0 ;;
        *) return 1 ;;
    esac
}

engine_install() {
    # OPENXRAY_ENGINE points at an already installed binary.
    if [ -z "${ENGINE_BIN_OVERRIDE:-}" ] && [ -n "${OPENXRAY_ENGINE:-}" ]; then
        ENGINE_BIN_OVERRIDE=$OPENXRAY_ENGINE
    fi
    if [ -n "${ENGINE_BIN_OVERRIDE:-}" ]; then
        oxr_info "Использую указанный движок: $ENGINE_BIN_OVERRIDE"
        _ei_input=$ENGINE_BIN_OVERRIDE
        _ei_bin=$(engine_resolve "$_ei_input") || \
            oxr_die "Указанный движок не найден или не исполняемый: $_ei_input" "$EX_ENGINE"
        ENGINE_BIN=$_ei_bin
        ENGINE_PREFIX=$(engine_prefix_from_bin "$_ei_bin")
        ENGINE_DATA_DIR=$(engine_data_dir_for "$_ei_input" || \
            engine_data_dir_for "$_ei_bin" || true)
        ENGINE_LD_LIBRARY_PATH=$(engine_lib_dirs_for "$_ei_input" "$ENGINE_DATA_DIR")
        ENGINE_KIND='native'
        ENGINE_PROVIDER='manual'
        ENGINE_INSTALL_METHOD='preinstalled'
        ENGINE_INSTALLED_BY_US=0
        ENGINE_REBOOT_REQUIRED=0
        engine_probe "$ENGINE_BIN" || \
            oxr_die "Движок несовместим с этой системой." "$EX_ABI"
        return 0
    fi

    if [ "${REINSTALL_ENGINE:-0}" != "1" ] && \
       [ "${BUILD_FROM_SOURCE:-0}" != "1" ] && \
       [ "${ENGINE_REBOOT_REQUIRED:-0}" = "1" ]; then
        if [ -n "${ENGINE_BIN:-}" ] && [ -x "$ENGINE_BIN" ]; then
            # The reboot already happened: re-register the engine so the
            # pending flag is cleared and its ABI is checked again.
            if engine_set_from_binary "$ENGINE_BIN" \
                "${ENGINE_INSTALL_METHOD:-package}" \
                "${ENGINE_PACKAGE:-}" "${ENGINE_INSTALLED_BY_US:-1}"; then
                oxr_info "Движок доступен после перезагрузки: $ENGINE_BIN"
                return 0
            fi
            oxr_warn "Не удалось проверить движок после перезагрузки; повторяю установку."
        else
            oxr_info "Пакет движка уже установлен; перезагрузите систему: ${ENGINE_BIN:-/usr/bin/xr_3da}"
            return 0
        fi
    fi

    if [ "${REINSTALL_ENGINE:-0}" != "1" ] && \
       [ "${BUILD_FROM_SOURCE:-0}" != "1" ] && \
       [ -n "${ENGINE_BIN:-}" ] && [ -x "$ENGINE_BIN" ]; then
        if engine_set_from_binary "$ENGINE_BIN" "${ENGINE_INSTALL_METHOD:-existing}" \
            "${ENGINE_PACKAGE:-}" "${ENGINE_INSTALLED_BY_US:-0}"; then
            oxr_info "Движок уже установлен: $ENGINE_BIN"
            return 0
        fi
    fi

    case "${ENGINE_METHOD:-auto}" in
        source)
            source_install
            return $?
            ;;
        auto) ;;
        *)
            oxr_die "Неизвестный способ установки '$ENGINE_METHOD'. Допустимо: auto, source." "$EX_USAGE"
            ;;
    esac

    _ei_package_ok=0
    if engine_install_package; then
        _ei_package_ok=1
    else
        oxr_debug "Готовый пакет не установлен."
    fi
    [ "$_ei_package_ok" = "1" ] && return 0

    if engine_offer_source_build; then
        source_install
        _ei_source_rc=$?
        [ "$_ei_source_rc" -eq 0 ] || exit "$_ei_source_rc"
        return 0
    fi

    oxr_error "Движок не установлен."
    oxr_error "Варианты:"
    oxr_error "  • соберите пакет движка из исходников: setup --build;"
    oxr_error "  • или задайте OPENXRAY_ENGINE=/путь/к/xr_3da."
    exit "$EX_ENGINE"
}

engine_uninstall() {
    case "${ENGINE_INSTALL_METHOD:-}" in
        source*)
            source_uninstall
            ;;
        package*)
            package_uninstall "${ENGINE_PACKAGE:-openxray}"
            ;;
        preinstalled|'')
            oxr_warn "Движок установлен не этим скриптом; оставляю его."
            return 0
            ;;
        *)
            oxr_warn "Неизвестный способ установки движка: $ENGINE_INSTALL_METHOD"
            oxr_warn "Удалите движок вручную."
            return 1
            ;;
    esac
}

engine_show_summary() {
    printf 'Движок       : %s\n' "${ENGINE_BIN:-<не найден>}"
    printf 'Способ       : %s\n' "${ENGINE_INSTALL_METHOD:-unknown}"
    if [ -n "${ENGINE_DATA_DIR:-}" ]; then
        printf 'Данные       : %s\n' "$ENGINE_DATA_DIR"
    else
        printf 'Данные       : <не найден>\n'
    fi
    if [ -n "${ENGINE_LD_LIBRARY_PATH:-}" ]; then
        printf 'LD_LIBRARY   : %s\n' "$ENGINE_LD_LIBRARY_PATH"
    fi
    if [ -n "${ENGINE_PREFIX:-}" ]; then
        printf 'Prefix       : %s\n' "$ENGINE_PREFIX"
    fi
    if [ "${ENGINE_REBOOT_REQUIRED:-0}" = "1" ]; then
        printf 'Перезагрузка : требуется (rpm-ostree)\n'
    elif [ "${DRY_RUN:-0}" = "1" ]; then
        printf 'ABI          : не проверялся (dry-run)\n'
    elif [ "$ENGINE_ELF" = "1" ]; then
        if [ "${ENGINE_ABI_OK:-1}" = "1" ]; then
            printf 'ABI          : ELF, проверен\n'
        else
            printf 'ABI          : ELF, есть проблемы (см. сообщения выше)\n'
        fi
    else
        printf 'ABI          : не применяется (не ELF)\n'
    fi
}
