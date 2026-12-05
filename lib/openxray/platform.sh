# shellcheck shell=sh disable=SC2034
# Platform detection.  The installer deliberately keys most decisions off
# available commands and writable paths, not just /etc/os-release.

platform_read_os_release() {
    OS_ID=''
    OS_ID_LIKE=''
    OS_NAME=''
    OS_PRETTY_NAME=''
    OS_VERSION_ID=''
    OS_VERSION_CODENAME=''
    OS_UBUNTU_CODENAME=''
    OS_DEBIAN_CODENAME=''

    # OPENXRAY_OS_RELEASE exists so the test suite can exercise distro
    # detection without modifying /etc/os-release.
    _pr_file=${OPENXRAY_OS_RELEASE:-/etc/os-release}
    if [ ! -r "$_pr_file" ] && [ -z "${OPENXRAY_OS_RELEASE:-}" ]; then
        _pr_file='/usr/lib/os-release'
    fi
    [ -r "$_pr_file" ] || return 0

    while IFS='=' read -r _pr_key _pr_value; do
        case "$_pr_key" in
            ''|\#*) continue ;;
        esac
        _pr_value=$(printf '%s' "$_pr_value" | tr -d '\r')
        case "$_pr_value" in
            \"*\") _pr_value=${_pr_value#\"}; _pr_value=${_pr_value%\"} ;;
            \'*\') _pr_value=${_pr_value#\'}; _pr_value=${_pr_value%\'} ;;
        esac
        case "$_pr_key" in
            ID) OS_ID=$_pr_value ;;
            ID_LIKE) OS_ID_LIKE=$_pr_value ;;
            NAME) OS_NAME=$_pr_value ;;
            PRETTY_NAME) OS_PRETTY_NAME=$_pr_value ;;
            VERSION_ID) OS_VERSION_ID=$_pr_value ;;
            VERSION_CODENAME) OS_VERSION_CODENAME=$_pr_value ;;
            UBUNTU_CODENAME) OS_UBUNTU_CODENAME=$_pr_value ;;
            DEBIAN_CODENAME) OS_DEBIAN_CODENAME=$_pr_value ;;
        esac
    done < "$_pr_file"

    [ -n "$OS_ID" ] || OS_ID='unknown'
    [ -n "$OS_PRETTY_NAME" ] || OS_PRETTY_NAME=${OS_NAME:-$OS_ID}
}

platform_detect_arch() {
    ARCH=$(uname -m 2>/dev/null || printf 'unknown')
    ARCH_BITS=$(getconf LONG_BIT 2>/dev/null || printf '?')
    case "$ARCH" in
        x86_64|amd64) ARCH_FAMILY='x86_64' ;;
        i386|i486|i586|i686) ARCH_FAMILY='x86' ;;
        aarch64|arm64) ARCH_FAMILY='aarch64' ;;
        armv7*|armv6*|arm) ARCH_FAMILY='arm' ;;
        ppc64le|ppc64) ARCH_FAMILY='ppc64le' ;;
        e2k) ARCH_FAMILY='e2k' ;;
        riscv64) ARCH_FAMILY='riscv64' ;;
        *) ARCH_FAMILY=$ARCH ;;
    esac
}

platform_detect_libc() {
    LIBC='unknown'
    LIBC_VERSION=''

    if command -v getconf >/dev/null 2>&1; then
        _pl_glibc=$(getconf GNU_LIBC_VERSION 2>/dev/null || true)
        case "$_pl_glibc" in
            *glibc*|*GNU*)
                LIBC='glibc'
                LIBC_VERSION=$(printf '%s\n' "$_pl_glibc" | awk '{print $NF}')
                ;;
        esac
    fi

    if [ "$LIBC" = "unknown" ]; then
        for _pl_musl in /lib/ld-musl-*.so.1 /lib64/ld-musl-*.so.1; do
            if [ -e "$_pl_musl" ]; then
                LIBC='musl'
                break
            fi
        done
    fi

    if [ "$LIBC" = "musl" ] && [ -z "$LIBC_VERSION" ]; then
        _pl_musl_ver=$(ldd --version 2>&1 | sed -n '1s/.*musl libc.*version \([0-9][0-9.]*\).*/\1/p')
        [ -n "$_pl_musl_ver" ] && LIBC_VERSION=$_pl_musl_ver
    fi

    if [ "$LIBC" = "unknown" ] && ldd --version 2>&1 | grep -qi 'musl'; then
        LIBC='musl'
    fi
}

platform_detect_privilege() {
    USER_UID=$(id -u 2>/dev/null || printf '1000')
    PRIV_HELPER='none'
    if [ "$USER_UID" = "0" ]; then
        PRIV_HELPER='root'
    elif command -v sudo >/dev/null 2>&1; then
        PRIV_HELPER='sudo'
    elif command -v doas >/dev/null 2>&1; then
        PRIV_HELPER='doas'
    elif command -v pkexec >/dev/null 2>&1; then
        PRIV_HELPER='pkexec'
    fi
}

platform_detect_writability() {
    USR_WRITABLE=0
    [ -w /usr ] && USR_WRITABLE=1

    # A read/write test on /usr is not acceptable.  findmnt gives a reliable
    # answer on systems that use a read-only rootfs or composefs.
    if command -v findmnt >/dev/null 2>&1; then
        _pl_mount_opts=$(findmnt -no OPTIONS /usr 2>/dev/null || true)
        case ",$_pl_mount_opts," in
            *,ro,*) USR_WRITABLE=0 ;;
            *,rw,*) [ -w /usr ] && USR_WRITABLE=1 ;;
        esac
    fi

    READONLY_USR=0
    [ "$USR_WRITABLE" = "0" ] && READONLY_USR=1

    IMMUTABLE_SYSTEM=0
    [ -e /run/ostree-booted ] && IMMUTABLE_SYSTEM=1
    [ -e /run/steam-os-booted ] && IMMUTABLE_SYSTEM=1
    case "$OS_ID" in
        steamos|bazzite|silverblue|kinoite|fedora-silverblue|fedora-kinoite|endless|bluefin|aurora|ublue-os*)
            [ "$READONLY_USR" = "1" ] && IMMUTABLE_SYSTEM=1
            ;;
    esac
}

platform_distro_family() {
    # Collapse derivatives into the package family used by release assets.
    DISTRO_FAMILY='unknown'
    for _pdf_id in $OS_ID $OS_ID_LIKE; do
        case "$_pdf_id" in
            debian|ubuntu|linuxmint|pop|pop-os|elementary|neon|zorin|kali|raspbian|devuan|mx|deepin|pureos|trisquel|parrot)
                DISTRO_FAMILY='debian'; return 0 ;;
            fedora|rhel|centos|rocky|almalinux|ol|oraclelinux|nobara|ultramarine)
                DISTRO_FAMILY='fedora'; return 0 ;;
            opensuse*|suse*|sles|sled)
                DISTRO_FAMILY='suse'; return 0 ;;
            arch|archlinux|manjaro|endeavouros|omarchy|garuda|artix|arcolinux|cachyos)
                DISTRO_FAMILY='arch'; return 0 ;;
            alpine|postmarketos)
                DISTRO_FAMILY='alpine'; return 0 ;;
            gentoo|funtoo|calculate)
                DISTRO_FAMILY='gentoo'; return 0 ;;
            nixos)
                DISTRO_FAMILY='nix'; return 0 ;;
        esac
    done
    return 0
}

platform_detect_pm() {
    PM_AVAILABLE=''
    for _pl_pm in apt-get apt dpkg dnf yum zypper rpm-ostree rpm pacman apk emerge portageq nix nix-env; do
        if command -v "$_pl_pm" >/dev/null 2>&1; then
            PM_AVAILABLE="$PM_AVAILABLE $_pl_pm"
        fi
    done
    PM_AVAILABLE=$(oxr_trim "$PM_AVAILABLE")

    platform_distro_family
    PKG_FORMAT='unknown'
    PKG_MANAGER='none'

    case "$DISTRO_FAMILY" in
        debian)
            PKG_FORMAT='deb'
            if command -v apt-get >/dev/null 2>&1; then
                PKG_MANAGER='apt-get'
            elif command -v apt >/dev/null 2>&1; then
                PKG_MANAGER='apt'
            elif command -v dpkg >/dev/null 2>&1; then
                PKG_MANAGER='dpkg'
            fi
            ;;
        fedora)
            PKG_FORMAT='rpm'
            if command -v rpm-ostree >/dev/null 2>&1 && [ "$IMMUTABLE_SYSTEM" = "1" ]; then
                PKG_MANAGER='rpm-ostree'
            elif command -v dnf >/dev/null 2>&1; then
                PKG_MANAGER='dnf'
            elif command -v yum >/dev/null 2>&1; then
                PKG_MANAGER='yum'
            elif command -v rpm >/dev/null 2>&1; then
                PKG_MANAGER='rpm'
            fi
            ;;
        suse)
            PKG_FORMAT='rpm'
            if command -v zypper >/dev/null 2>&1; then
                PKG_MANAGER='zypper'
            elif command -v rpm >/dev/null 2>&1; then
                PKG_MANAGER='rpm'
            fi
            ;;
        arch)
            PKG_FORMAT='pkg.tar.zst'
            command -v pacman >/dev/null 2>&1 && PKG_MANAGER='pacman'
            ;;
        alpine)
            PKG_FORMAT='apk'
            command -v apk >/dev/null 2>&1 && PKG_MANAGER='apk'
            ;;
        gentoo)
            # Gentoo is source-based; there is no release binary package.
            command -v emerge >/dev/null 2>&1 && PKG_MANAGER='emerge'
            ;;
        nix)
            # NixOS installs from nixpkgs, not from a distro package file.
            if command -v nix >/dev/null 2>&1; then
                PKG_MANAGER='nix'
            elif command -v nix-env >/dev/null 2>&1; then
                PKG_MANAGER='nix-env'
            fi
            ;;
    esac

    # Fallback for unrecognised derivatives: infer from the manager present.
    if [ "$DISTRO_FAMILY" = "unknown" ]; then
        if command -v apt-get >/dev/null 2>&1 || command -v dpkg >/dev/null 2>&1; then
            DISTRO_FAMILY='debian'; PKG_FORMAT='deb'
            command -v apt-get >/dev/null 2>&1 && PKG_MANAGER='apt-get' || PKG_MANAGER='dpkg'
        elif command -v dnf >/dev/null 2>&1 || command -v rpm-ostree >/dev/null 2>&1; then
            DISTRO_FAMILY='fedora'; PKG_FORMAT='rpm'
            command -v dnf >/dev/null 2>&1 && PKG_MANAGER='dnf' || PKG_MANAGER='rpm-ostree'
        elif command -v zypper >/dev/null 2>&1; then
            DISTRO_FAMILY='suse'; PKG_FORMAT='rpm'; PKG_MANAGER='zypper'
        elif command -v rpm >/dev/null 2>&1; then
            DISTRO_FAMILY='fedora'; PKG_FORMAT='rpm'; PKG_MANAGER='rpm'
        elif command -v pacman >/dev/null 2>&1; then
            DISTRO_FAMILY='arch'; PKG_FORMAT='pkg.tar.zst'; PKG_MANAGER='pacman'
        elif command -v apk >/dev/null 2>&1; then
            DISTRO_FAMILY='alpine'; PKG_FORMAT='apk'; PKG_MANAGER='apk'
        elif command -v emerge >/dev/null 2>&1; then
            DISTRO_FAMILY='gentoo'; PKG_MANAGER='emerge'
        elif command -v nix >/dev/null 2>&1 || command -v nix-env >/dev/null 2>&1; then
            DISTRO_FAMILY='nix'
            command -v nix >/dev/null 2>&1 && PKG_MANAGER='nix' || PKG_MANAGER='nix-env'
        fi
    fi

    # Image-based Fedora systems accept RPMs through rpm-ostree, not dnf.
    if [ "$IMMUTABLE_SYSTEM" = "1" ] && [ "$DISTRO_FAMILY" = "fedora" ] && \
       command -v rpm-ostree >/dev/null 2>&1; then
        PKG_MANAGER='rpm-ostree'
    fi

    # A release package can only be installed by a binary package manager.
    case "$PKG_MANAGER" in
        apt-get|apt|dpkg|dnf|yum|rpm-ostree|rpm|zypper|pacman|apk) ;;
        *) PKG_FORMAT='unknown' ;;
    esac
}

platform_detect_xdg() {
    : "${HOME:=$(getent passwd "$(id -u)" 2>/dev/null | awk -F: '{print $6}')}"
    [ -n "${HOME:-}" ] || oxr_die "HOME не задан, невозможно определить пользовательские каталоги." "$EX_PLATFORM"

    _pl_xdg() {
        _pl_xdg_value=$1
        _pl_xdg_default=$2
        if [ -z "$_pl_xdg_value" ]; then
            printf '%s\n' "$_pl_xdg_default"
        else
            case "$_pl_xdg_value" in
                /*) printf '%s\n' "$_pl_xdg_value" ;;
                '~') printf '%s\n' "$HOME" ;;
                \~/*) printf '%s\n' "$HOME/${_pl_xdg_value#\~/}" ;;
                *) printf '%s/%s\n' "$HOME" "$_pl_xdg_value" ;;
            esac
        fi
    }

    XDG_DATA_HOME=$(_pl_xdg "${XDG_DATA_HOME:-}" "$HOME/.local/share")
    XDG_CONFIG_HOME=$(_pl_xdg "${XDG_CONFIG_HOME:-}" "$HOME/.config")
    XDG_STATE_HOME=$(_pl_xdg "${XDG_STATE_HOME:-}" "$HOME/.local/state")
    XDG_CACHE_HOME=$(_pl_xdg "${XDG_CACHE_HOME:-}" "$HOME/.cache")
    XDG_BIN_HOME=$(_pl_xdg "${XDG_BIN_HOME:-}" "$HOME/.local/bin")

    export XDG_DATA_HOME XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_BIN_HOME
    OXR_STATE_DIR="$XDG_STATE_HOME/openxray"
}

platform_detect_display() {
    DISPLAY_AVAILABLE=0
    [ -n "${DISPLAY:-}" ] && DISPLAY_AVAILABLE=1
    [ -n "${WAYLAND_DISPLAY:-}" ] && DISPLAY_AVAILABLE=1
    SESSION_TYPE=${XDG_SESSION_TYPE:-unknown}
}

platform_detect() {
    platform_read_os_release
    platform_detect_arch
    platform_detect_libc
    platform_detect_privilege
    platform_detect_writability
    platform_detect_pm
    platform_detect_xdg
    platform_detect_display
    OXR_STATE_DIR="$XDG_STATE_HOME/openxray"
}

platform_libdir() {
    # CMake install libdir preference.  The launcher probes the resulting
    # directory, so this is only a packaging convention.
    case "$OS_ID" in
        fedora|rhel|centos|rocky|almalinux|opensuse*|suse*|sles)
            printf 'lib64\n'
            ;;
        *)
            case "$OS_ID_LIKE" in
                *fedora*|*rhel*|*suse*) printf 'lib64\n' ;;
                *) printf 'lib\n' ;;
            esac
            ;;
    esac
}

platform_summary() {
    printf 'Дистрибутив : %s\n' "$OS_PRETTY_NAME"
    printf 'ID          : %s%s\n' "$OS_ID" "${OS_ID_LIKE:+ (like: $OS_ID_LIKE)}"
    printf 'Версия      : %s\n' "${OS_VERSION_ID:-rolling/unknown}"
    printf 'Семейство   : %s\n' "$DISTRO_FAMILY"
    printf 'Архитектура : %s (%s бит)\n' "$ARCH" "$ARCH_BITS"
    printf 'libc        : %s%s\n' "$LIBC" "${LIBC_VERSION:+ $LIBC_VERSION}"
    printf 'Пакеты      :%s\n' "${PM_AVAILABLE:+ $PM_AVAILABLE}"
    printf 'Формат      : %s\n' "$PKG_FORMAT"
    printf 'Менеджер    : %s\n' "$PKG_MANAGER"
    printf 'Права       : %s (uid %s)\n' "$PRIV_HELPER" "$USER_UID"
    printf '/usr        : %s\n' "$([ "$READONLY_USR" = "1" ] && printf 'read-only/immutable' || printf 'writable')"
    printf 'XDG data    : %s\n' "$XDG_DATA_HOME"
    printf 'XDG config  : %s\n' "$XDG_CONFIG_HOME"
    printf 'XDG state   : %s\n' "$XDG_STATE_HOME"
    printf 'XDG cache   : %s\n' "$XDG_CACHE_HOME"
    printf 'Графика     : %s\n' "$([ "$DISPLAY_AVAILABLE" = "1" ] && printf 'сессия обнаружена' || printf 'DISPLAY/WAYLAND_DISPLAY не заданы')"
}

platform_require_linux() {
    [ "$(uname -s 2>/dev/null)" = "Linux" ] || \
        oxr_die "Этот установщик поддерживает только Linux." "$EX_PLATFORM"
}

platform_supported_arch() {
    case "$ARCH_FAMILY" in
        x86_64|aarch64|x86|arm|ppc64le|e2k|riscv64) return 0 ;;
        *) return 1 ;;
    esac
}

platform_is_immutable() {
    [ "${IMMUTABLE_SYSTEM:-0}" = "1" ]
}
