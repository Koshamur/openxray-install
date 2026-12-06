# shellcheck shell=sh disable=SC2034
# Prebuilt engine packages and native package-manager integration.
#
# Links to the packages live in openxray-packages.tsv next to this file.
# The installer detects the system and picks the matching row by itself.
#
# Manifest format (tab-separated, one package per line):
#
#   id<TAB>version<TAB>arch<TAB>format<TAB>file<TAB>sha256<TAB>package
#
# id      distribution ID, ID_LIKE token, family (debian, fedora, suse,
#         arch, alpine) or "any"
# version VERSION_ID, codename, "rolling" or "*"
# arch    uname -m family, amd64/arm64 alias or "*"
# format  deb, rpm, pkg.tar.zst, apk
# file    full package URL or a path relative to this manifest
# sha256  checksum of the asset; "-" disables verification
# package installed package name used by the system package manager

PACKAGE_CACHE_DIR=${XDG_CACHE_HOME:-$HOME/.cache}/openxray/packages

PACKAGE_MANIFEST=''
PACKAGE_MANIFEST_BASE=''
PACKAGE_FILE=''
PACKAGE_FILE_NAME=''
PACKAGE_FILE_SHA256=''
PACKAGE_URL=''
PACKAGE_ASSET_FORMAT=''
PACKAGE_NAME='openxray'

package_manifest_path() {
    for _pmp_path in \
        "${OXR_LIB_DIR:+$OXR_LIB_DIR/openxray-packages.tsv}" \
        "$HOME/.local/share/openxray/lib/openxray/openxray-packages.tsv" \
        "/usr/local/share/openxray/lib/openxray/openxray-packages.tsv" \
        "/usr/share/openxray/lib/openxray/openxray-packages.tsv"
    do
        [ -n "$_pmp_path" ] || continue
        if [ -r "$_pmp_path" ]; then
            printf '%s\n' "$_pmp_path"
            return 0
        fi
    done
    return 1
}

package_cache_init() {
    if [ -z "${XDG_CACHE_HOME:-}" ]; then
        XDG_CACHE_HOME="$HOME/.cache"
    fi
    PACKAGE_CACHE_DIR=${PACKAGE_CACHE_DIR:-$XDG_CACHE_HOME/openxray/packages}
    mkdir -p -- "$PACKAGE_CACHE_DIR" || {
        oxr_error "Не удалось создать кэш пакетов: $PACKAGE_CACHE_DIR"
        return 1
    }
    chmod 700 "$PACKAGE_CACHE_DIR" 2>/dev/null || true
}

package_download() {
    # package_download URL DEST
    _pd_url=$1
    _pd_dst=$2
    case "$_pd_url" in
        file://*)
            _pd_src=${_pd_url#file://}
            cp -f -- "$_pd_src" "$_pd_dst" 2>/dev/null || return 1
            ;;
        http://*|https://*)
            if command -v curl >/dev/null 2>&1; then
                curl -fL --retry 2 --connect-timeout 15 \
                    -o "$_pd_dst" "$_pd_url" || return 1
            elif command -v wget >/dev/null 2>&1; then
                wget -q -O "$_pd_dst" "$_pd_url" || return 1
            else
                oxr_error "Для скачивания пакетов нужен curl или wget."
                return 1
            fi
            ;;
        *)
            oxr_error "Неподдерживаемый URL пакета: $_pd_url"
            return 1
            ;;
    esac
    [ -s "$_pd_dst" ]
}

package_hash() {
    _ph_file=$1
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum -- "$_ph_file" | awk '{ print $1 }'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 -- "$_ph_file" | awk '{ print $1 }'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 -- "$_ph_file" | awk '{ print $NF }'
    else
        return 1
    fi
}

package_verify_file() {
    # package_verify_file FILE EXPECTED_SHA256
    _pvf_file=$1
    _pvf_want=$2
    [ -f "$_pvf_file" ] || return 1
    case "$_pvf_want" in
        ''|'-')
            oxr_warn "Для пакета нет SHA256; проверка целостности пропущена."
            return 0
            ;;
    esac
    _pvf_got=$(package_hash "$_pvf_file" 2>/dev/null || true)
    if [ -z "$_pvf_got" ]; then
        oxr_error "Не удалось вычислить SHA256 для $_pvf_file."
        return 1
    fi
    _pvf_want=$(printf '%s' "$_pvf_want" | tr '[:upper:]' '[:lower:]')
    _pvf_got=$(printf '%s' "$_pvf_got" | tr '[:upper:]' '[:lower:]')
    if [ "$_pvf_got" != "$_pvf_want" ]; then
        oxr_error "SHA256 не совпадает для $_pvf_file"
        oxr_error "  ожидалось: $_pvf_want"
        oxr_error "  получено:  $_pvf_got"
        return 1
    fi
    return 0
}

package_normalize_format() {
    case "$1" in
        deb|debian) printf 'deb\n' ;;
        rpm|redhat) printf 'rpm\n' ;;
        pacman|pkg.tar.*) printf 'pkg.tar.zst\n' ;;
        apk|alpine) printf 'apk\n' ;;
        *) printf '%s\n' "$1" ;;
    esac
}

package_arch_matches() {
    _pam_arch=$1
    case "$_pam_arch" in
        '*'|'any') return 0 ;;
    esac
    case "${ARCH_FAMILY:-}:$_pam_arch" in
        x86_64:x86_64|x86_64:amd64) return 0 ;;
        aarch64:aarch64|aarch64:arm64) return 0 ;;
        x86:i386|x86:i486|x86:i586|x86:i686|x86:x86) return 0 ;;
        arm:arm|arm:armv7|arm:armv7l|arm:armhf) return 0 ;;
        ppc64le:ppc64le) return 0 ;;
        e2k:e2k) return 0 ;;
        riscv64:riscv64) return 0 ;;
    esac
    return 1
}

package_distro_id_score() {
    _pdis_id=$1
    if [ "$_pdis_id" = "${OS_ID:-}" ]; then
        printf '100\n'
        return 0
    fi
    case " ${OS_ID_LIKE:-} " in
        *" $_pdis_id "*) printf '80\n'; return 0 ;;
    esac
    # Vendor prefixes such as "opensuse" match "opensuse-tumbleweed".
    case "${OS_ID:-}" in
        "$_pdis_id"-*|"$_pdis_id".*) printf '90\n'; return 0 ;;
    esac
    if [ "$_pdis_id" = "${DISTRO_FAMILY:-}" ]; then
        printf '60\n'
        return 0
    fi
    [ "$_pdis_id" = "any" ] && printf '10\n'
}

package_distro_version_score() {
    _pdvs_version=$1
    case "$_pdvs_version" in
        '*'|'any') printf '5\n'; return 0 ;;
        rolling)
            # A rolling row is a lower-priority match for the whole family,
            # including derivatives such as Omarchy or Manjaro that publish
            # their own VERSION_ID.
            printf '15\n'
            return 0
            ;;
    esac
    for _pdvs_value in \
        "${OS_VERSION_ID:-}" \
        "${OS_VERSION_CODENAME:-}" \
        "${OS_UBUNTU_CODENAME:-}" \
        "${OS_DEBIAN_CODENAME:-}"
    do
        if [ -n "$_pdvs_value" ] && [ "$_pdvs_version" = "$_pdvs_value" ]; then
            printf '30\n'
            return 0
        fi
    done

    # A package built for 3.21 also fits 3.21.3; an exact match above still
    # wins.  Only VERSION_ID is prefix-matched, never codenames.
    if [ -n "${OS_VERSION_ID:-}" ]; then
        case "$OS_VERSION_ID" in
            "$_pdvs_version".*|"$_pdvs_version"-*)
                printf '25\n'
                return 0
                ;;
        esac
    fi
    return 1
}

package_distro_arch_score() {
    case "$1" in
        '*'|'any') printf '2\n' ;;
        *) package_arch_matches "$1" && printf '10\n' ;;
    esac
}

package_select_from_manifest() {
    # Sets PACKAGE_FILE_NAME, PACKAGE_FILE_SHA256, PACKAGE_NAME and
    # PACKAGE_ASSET_FORMAT.  Returns 1 when no compatible row exists.
    _psm_manifest=$1
    _psm_best_score=-1
    _psm_best_file=''
    _psm_best_sha=''
    _psm_best_name=''
    _psm_best_format=''
    PACKAGE_NAME='openxray'

    [ -r "$_psm_manifest" ] || return 1

    _psm_tab=$(printf '\t')
    while IFS="$_psm_tab" read -r _psm_id _psm_version _psm_arch _psm_format \
        _psm_file _psm_sha _psm_name _psm_rest
    do
        [ -n "$_psm_id" ] || continue
        case "$_psm_id" in
            \#*|id) continue ;;
        esac
        _psm_id=$(printf '%s' "$_psm_id" | tr -d '\r')
        _psm_version=$(printf '%s' "$_psm_version" | tr -d '\r')
        _psm_arch=$(printf '%s' "$_psm_arch" | tr -d '\r')
        _psm_format=$(printf '%s' "$_psm_format" | tr -d '\r')
        _psm_file=$(printf '%s' "$_psm_file" | tr -d '\r')
        _psm_sha=$(printf '%s' "$_psm_sha" | tr -d '\r')
        _psm_name=$(printf '%s' "$_psm_name" | tr -d '\r')

        [ -n "$_psm_file" ] || continue
        _psm_format=$(package_normalize_format "$_psm_format")
        [ "$_psm_format" = "${PKG_FORMAT:-unknown}" ] || continue

        _psm_id_score=$(package_distro_id_score "$_psm_id" || true)
        [ -n "$_psm_id_score" ] || continue
        _psm_ver_score=$(package_distro_version_score "$_psm_version" || true)
        [ -n "$_psm_ver_score" ] || continue
        _psm_arch_score=$(package_distro_arch_score "$_psm_arch" || true)
        [ -n "$_psm_arch_score" ] || continue

        _psm_score=$((_psm_id_score + _psm_ver_score + _psm_arch_score))
        if [ "$_psm_score" -gt "$_psm_best_score" ]; then
            _psm_best_score=$_psm_score
            _psm_best_file=$_psm_file
            _psm_best_sha=$_psm_sha
            _psm_best_name=$_psm_name
            _psm_best_format=$_psm_format
        fi
    done < "$_psm_manifest"

    [ -n "$_psm_best_file" ] || return 1
    PACKAGE_FILE_NAME=$_psm_best_file
    PACKAGE_FILE_SHA256=$_psm_best_sha
    PACKAGE_ASSET_FORMAT=$_psm_best_format
    [ -n "$_psm_best_name" ] && PACKAGE_NAME=$_psm_best_name
    return 0
}

package_manifest_load() {
    # Sets PACKAGE_MANIFEST and PACKAGE_MANIFEST_BASE.  The manifest is part
    # of the project, so no network access or cache is needed for it.
    _pml_path=$(package_manifest_path) || return 1
    PACKAGE_MANIFEST=$_pml_path
    PACKAGE_MANIFEST_BASE="file://$(CDPATH='' cd -P -- "$(oxr_dirname "$_pml_path")" 2>/dev/null && pwd -P)"
    return 0
}

package_resolve_url() {
    # package_resolve_url URL_OR_RELATIVE
    _pru_value=$1
    case "$_pru_value" in
        file://*|http://*|https://*)
            printf '%s\n' "$_pru_value"
            ;;
        /*)
            printf 'file://%s\n' "$_pru_value"
            ;;
        *)
            if [ -z "$PACKAGE_MANIFEST_BASE" ]; then
                return 1
            fi
            printf '%s/%s\n' "${PACKAGE_MANIFEST_BASE%/}" "$_pru_value"
            ;;
    esac
}

package_prepare() {
    # Chooses and downloads/caches a package.  Sets PACKAGE_FILE.
    package_cache_init || return 1

    if ! package_manifest_load; then
        oxr_debug "Список готовых пакетов не найден; используется сборка из исходников."
        return 1
    fi
    if ! package_select_from_manifest "$PACKAGE_MANIFEST"; then
        if [ "${ARCH_FAMILY:-x86_64}" != "x86_64" ]; then
            oxr_info "Для архитектуры ${ARCH_FAMILY:-unknown} готового пакета нет; доступна сборка: setup --build."
        fi
        oxr_debug "Для ${OS_PRETTY_NAME:-системы} нет готового пакета OpenXRay."
        oxr_debug "  дистрибутив: ${OS_ID:-unknown} ${OS_VERSION_ID:-}"
        oxr_debug "  архитектура: ${ARCH_FAMILY:-unknown}"
        oxr_debug "  формат:      ${PKG_FORMAT:-unknown}"
        return 1
    fi

    PACKAGE_URL=$(package_resolve_url "$PACKAGE_FILE_NAME") || {
        oxr_error "Не удалось определить адрес пакета: $PACKAGE_FILE_NAME"
        return 1
    }
    PACKAGE_FILE_NAME=${PACKAGE_URL##*/}
    PACKAGE_FILE_NAME=${PACKAGE_FILE_NAME%%\?*}
    case "$PACKAGE_FILE_NAME" in
        ''|*..*)
            oxr_error "Недопустимое имя пакета: $PACKAGE_FILE_NAME"
            return 1
            ;;
    esac

    PACKAGE_FILE="$PACKAGE_CACHE_DIR/$PACKAGE_FILE_NAME"
    mkdir -p -- "$(dirname -- "$PACKAGE_FILE")" || return 1

    if [ -f "$PACKAGE_FILE" ] && \
       package_verify_file "$PACKAGE_FILE" "$PACKAGE_FILE_SHA256" 2>/dev/null; then
        oxr_debug "Использую кэшированный пакет: $PACKAGE_FILE"
        return 0
    fi

    _pp_tmp="$PACKAGE_FILE.part.$$"
    rm -f -- "$_pp_tmp" 2>/dev/null || true
    oxr_info "Скачиваю пакет движка: $PACKAGE_FILE_NAME"
    if ! package_download "$PACKAGE_URL" "$_pp_tmp"; then
        rm -f -- "$_pp_tmp" 2>/dev/null || true
        oxr_error "Не удалось скачать пакет: $PACKAGE_URL"
        return 1
    fi
    if ! package_verify_file "$_pp_tmp" "$PACKAGE_FILE_SHA256"; then
        rm -f -- "$_pp_tmp" 2>/dev/null || true
        return 1
    fi
    mv -f -- "$_pp_tmp" "$PACKAGE_FILE" || {
        rm -f -- "$_pp_tmp" 2>/dev/null || true
        return 1
    }
    return 0
}

package_install_deb() {
    case "${PKG_MANAGER:-none}" in
        apt-get)
            oxr_run_priv apt-get install -y --no-install-recommends "$PACKAGE_FILE"
            ;;
        apt)
            oxr_run_priv apt install -y --no-install-recommends "$PACKAGE_FILE"
            ;;
        dpkg)
            _pid_rc=0
            oxr_run_priv dpkg -i "$PACKAGE_FILE" || _pid_rc=$?
            if command -v apt-get >/dev/null 2>&1; then
                # dpkg -i leaves the package unconfigured when a dependency is
                # missing; apt-get -f installs those dependencies and finishes
                # configuration.  Run it even when dpkg returned an error.
                oxr_info "Проверяю и исправляю зависимости пакета..."
                oxr_run_priv apt-get install -y -f || _pid_rc=$?
            elif [ "$_pid_rc" -ne 0 ]; then
                oxr_error "dpkg не смог установить пакет, а apt-get недоступен для исправления зависимостей."
                return "$_pid_rc"
            fi
            if command -v dpkg-query >/dev/null 2>&1; then
                _pid_name=${PACKAGE_NAME:-openxray}
                _pid_state=$(dpkg-query -W -f='${Status}' "$_pid_name" 2>/dev/null || true)
                case "$_pid_state" in
                    *"install ok installed"*) return 0 ;;
                esac
                oxr_error "Пакет $_pid_name не перешёл в состояние 'installed'."
                return 1
            fi
            return "$_pid_rc"
            ;;
        *)
            if command -v apt-get >/dev/null 2>&1; then
                oxr_run_priv apt-get install -y --no-install-recommends "$PACKAGE_FILE"
            elif command -v dpkg >/dev/null 2>&1; then
                oxr_run_priv dpkg -i "$PACKAGE_FILE"
            else
                oxr_error "Для .deb нужен apt или dpkg."
                return 1
            fi
            ;;
    esac
}

package_install_rpm() {
    case "${PKG_MANAGER:-none}" in
        dnf)
            oxr_run_priv dnf install -y "$PACKAGE_FILE"
            ;;
        yum)
            oxr_run_priv yum install -y "$PACKAGE_FILE"
            ;;
        zypper)
            oxr_run_priv zypper --non-interactive --no-confirm \
                install --allow-unsigned-rpm "$PACKAGE_FILE"
            ;;
        rpm-ostree)
            oxr_info "rpm-ostree установит пакет в следующий образ; потребуется перезагрузка."
            oxr_run_priv rpm-ostree install "$PACKAGE_FILE"
            ;;
        rpm)
            oxr_run_priv rpm -Uvh "$PACKAGE_FILE"
            ;;
        *)
            if command -v dnf >/dev/null 2>&1; then
                oxr_run_priv dnf install -y "$PACKAGE_FILE"
            elif command -v zypper >/dev/null 2>&1; then
                oxr_run_priv zypper --non-interactive --no-confirm \
                    install --allow-unsigned-rpm "$PACKAGE_FILE"
            elif command -v rpm >/dev/null 2>&1; then
                oxr_run_priv rpm -Uvh "$PACKAGE_FILE"
            else
                oxr_error "Для .rpm нужен dnf, zypper, rpm-ostree или rpm."
                return 1
            fi
            ;;
    esac
}

package_install_file() {
    # package_install_file FILE FORMAT
    _pif_file=$1
    _pif_format=${2:-${PKG_FORMAT:-}}
    [ -f "$_pif_file" ] || {
        oxr_error "Файл пакета не найден: $_pif_file"
        return 1
    }
    PACKAGE_FILE=$_pif_file
    PACKAGE_ASSET_FORMAT=$_pif_format

    oxr_info "Устанавливаю пакет через ${PKG_MANAGER:-пакетный менеджер}: $PACKAGE_FILE"
    case "$_pif_format" in
        deb) package_install_deb ;;
        rpm) package_install_rpm ;;
        pkg.tar.zst)
            oxr_run_priv pacman -U --noconfirm "$PACKAGE_FILE"
            ;;
        apk)
            oxr_run_priv apk add --allow-untrusted "$PACKAGE_FILE"
            ;;
        *)
            oxr_error "Установка формата ${_pif_format:-unknown} не поддерживается."
            return 1
            ;;
    esac
}

package_install() {
    package_prepare || return 1
    package_install_file "$PACKAGE_FILE" "$PKG_FORMAT"
}

package_uninstall() {
    _pu_name=${1:-${ENGINE_PACKAGE:-$PACKAGE_NAME}}
    [ -n "$_pu_name" ] || _pu_name='openxray'
    oxr_info "Удаляю системный пакет $_pu_name..."
    case "${PKG_FORMAT:-}" in
        deb)
            if command -v apt-get >/dev/null 2>&1; then
                oxr_run_priv apt-get remove -y "$_pu_name"
            elif command -v apt >/dev/null 2>&1; then
                oxr_run_priv apt remove -y "$_pu_name"
            elif command -v dpkg >/dev/null 2>&1; then
                oxr_run_priv dpkg -r "$_pu_name"
            else
                oxr_error "Для удаления .deb нужен apt или dpkg."
                return 1
            fi
            ;;
        rpm)
            if command -v rpm-ostree >/dev/null 2>&1 && \
               [ "${PKG_MANAGER:-}" = "rpm-ostree" ]; then
                oxr_run_priv rpm-ostree uninstall "$_pu_name"
            elif command -v dnf >/dev/null 2>&1; then
                oxr_run_priv dnf remove -y "$_pu_name"
            elif command -v zypper >/dev/null 2>&1; then
                oxr_run_priv zypper --non-interactive --no-confirm remove "$_pu_name"
            elif command -v rpm >/dev/null 2>&1; then
                oxr_run_priv rpm -e "$_pu_name"
            else
                oxr_error "Для удаления .rpm нужен dnf, zypper или rpm."
                return 1
            fi
            ;;
        pkg.tar.zst)
            oxr_run_priv pacman -R --noconfirm "$_pu_name"
            ;;
        apk)
            oxr_run_priv apk del "$_pu_name"
            ;;
        *)
            oxr_error "Удаление формата ${PKG_FORMAT:-unknown} не поддерживается."
            return 1
            ;;
    esac
}
