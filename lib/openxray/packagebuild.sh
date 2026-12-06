# shellcheck shell=sh disable=SC2034
# Build a native package from the upstream xray-16 sources.
#
# The package is installed with the system package manager afterwards, so the
# engine is visible to zypper/apk/pacman/apt and is removed like any other
# package.  This file only describes the build; package installation lives in
# packages.sh.

PACKAGE_BUILD_ROOT=${XDG_CACHE_HOME:-$HOME/.cache}/openxray/package-build
PACKAGE_BUILD_FILE=''
PACKAGE_BUILD_FORMAT=''

packagebuild_supported() {
    case "${PKG_FORMAT:-unknown}" in
        deb)
            case "${PKG_MANAGER:-none}" in
                apt|apt-get|dpkg) ;;
                *) return 1 ;;
            esac
            ;;
        rpm)
            case "${PKG_MANAGER:-none}" in
                dnf|yum|zypper|rpm) ;;
                *) return 1 ;;
            esac
            ;;
        pkg.tar.zst)
            [ "${PKG_MANAGER:-none}" = "pacman" ] || return 1
            ;;
        apk)
            [ "${PKG_MANAGER:-none}" = "apk" ] || return 1
            ;;
        *)
            return 1
            ;;
    esac
    # Immutable and read-only systems cannot accept a local package file.
    [ "${IMMUTABLE_SYSTEM:-0}" = "1" ] && return 1
    # Installing the built package needs root through a known helper.
    case "${PRIV_HELPER:-none}" in
        none|'') return 1 ;;
    esac
    return 0
}

packagebuild_tools_ready() {
    case "${PKG_FORMAT:-}" in
        deb)
            oxr_have dpkg-deb && oxr_have dpkg-shlibdeps && \
                oxr_have file && oxr_have cmake
            ;;
        rpm)
            oxr_have rpmbuild && oxr_have file && oxr_have cmake
            ;;
        pkg.tar.zst)
            oxr_have makepkg && oxr_have fakeroot && oxr_have cmake
            ;;
        apk)
            oxr_have abuild && oxr_have cmake
            ;;
        *)
            return 1
            ;;
    esac
}

packagebuild_version() {
    _pbv_version=''
    if [ -f "${OPENXRAY_SOURCE_DIR:-}/CMakeLists.txt" ]; then
        _pbv_version=$(sed -n \
            's/^[[:space:]]*VERSION[[:space:]]*\([0-9][0-9.]*\).*/\1/p' \
            "$OPENXRAY_SOURCE_DIR/CMakeLists.txt" | sed -n '1p')
        _pbv_version=${_pbv_version%.}
    fi
    [ -n "$_pbv_version" ] || _pbv_version='1.6.02'
    printf '%s\n' "$_pbv_version"
}

packagebuild_arch_arch() {
    case "${ARCH_FAMILY:-x86_64}" in
        x86_64) printf 'x86_64\n' ;;
        aarch64) printf 'aarch64\n' ;;
        x86) printf 'i686\n' ;;
        arm) printf 'armv7h\n' ;;
        ppc64le) printf 'ppc64le\n' ;;
        riscv64) printf 'riscv64\n' ;;
        *)
            oxr_error "Неизвестная архитектура для пакета Arch: ${ARCH_FAMILY:-unknown}."
            return 1
            ;;
    esac
}

packagebuild_alpine_arch() {
    case "${ARCH_FAMILY:-x86_64}" in
        x86_64) printf 'x86_64\n' ;;
        aarch64) printf 'aarch64\n' ;;
        x86) printf 'x86\n' ;;
        arm) printf 'armv7\n' ;;
        ppc64le) printf 'ppc64le\n' ;;
        riscv64) printf 'riscv64\n' ;;
        *)
            oxr_error "Неизвестная архитектура для пакета Alpine: ${ARCH_FAMILY:-unknown}."
            return 1
            ;;
    esac
}

packagebuild_strip_desktop_assets() {
    # packagebuild_strip_desktop_assets BUILD_DIR
    # Upstream installs one desktop entry and a set of icons per game.  They
    # launch xr_3da directly and cannot work without the resource root, so the
    # packages must not ship them: setup installs one neutral launcher entry.
    _pbsda_file=$1/misc/cmake_install.cmake
    [ -f "$_pbsda_file" ] || return 0
    _pbsda_tmp="$_pbsda_file.tmp.$$"
    if ! awk '
        /openxray_(cop|cs|soc)\.(desktop|png)/ {
            print "# stripped by openxray-install: " $0
            next
        }
        { print }
    ' "$_pbsda_file" > "$_pbsda_tmp"; then
        rm -f -- "$_pbsda_tmp" 2>/dev/null || true
        return 1
    fi
    if ! mv -f -- "$_pbsda_tmp" "$_pbsda_file"; then
        rm -f -- "$_pbsda_tmp" 2>/dev/null || true
        return 1
    fi
    return 0
}

packagebuild_find_asset() {
    # packagebuild_find_asset DIR PATTERN
    _pbfa_dir=$1
    _pbfa_pattern=$2
    _pbfa_found=$(find "$_pbfa_dir" -maxdepth 1 -type f \
        -name "$_pbfa_pattern" 2>/dev/null | sed -n '1p')
    [ -n "$_pbfa_found" ] || return 1
    printf '%s\n' "$_pbfa_found"
}

packagebuild_clean_assets() {
    # Remove old packages so a failed build can never install a stale asset.
    _pbca_dir=$1
    _pbca_pattern=$2
    find "$_pbca_dir" -maxdepth 1 -type f -name "$_pbca_pattern" \
        -exec rm -f -- {} + 2>/dev/null || true
}

packagebuild_cmake_package() {
    # packagebuild_cmake_package GENERATOR ASSET_EXTENSION
    _pbcp_generator=$1
    _pbcp_extension=$2
    _pbcp_dir="$PACKAGE_BUILD_ROOT/cmake-$PKG_FORMAT"
    _pbcp_libdir=$(platform_libdir)
    _pbcp_rpath="\$ORIGIN/../$_pbcp_libdir"

    oxr_mkdir_p "$_pbcp_dir" || return 1

    oxr_info "Конфигурирую пакетную сборку ($_pbcp_generator)..."
    oxr_run cmake -S "$OPENXRAY_SOURCE_DIR" -B "$_pbcp_dir" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/usr \
        -DCMAKE_INSTALL_LIBDIR="$_pbcp_libdir" \
        -DCMAKE_INSTALL_RPATH="$_pbcp_rpath" \
        -DUSE_LTO=OFF \
        -DMEMORY_ALLOCATOR=standard \
        -DCPACK_GENERATOR="$_pbcp_generator" \
        -DCPACK_PACKAGE_NAME=openxray \
        -DCPACK_DEBIAN_PACKAGE_NAME=openxray \
        -DCPACK_DEBIAN_FILE_NAME=DEB-DEFAULT \
        -DCPACK_RPM_PACKAGE_NAME=openxray \
        -DCPACK_RPM_FILE_NAME=RPM-DEFAULT \
        -DCPACK_PACKAGE_CONTACT='OpenXRay Team <openxray@yahoo.com>' \
        -DCPACK_DEBIAN_PACKAGE_MAINTAINER='OpenXRay Team <openxray@yahoo.com>' \
        -DCPACK_DEBIAN_PACKAGE_SECTION=games \
        -DCPACK_DEBIAN_PACKAGE_SHLIBDEPS=ON \
        -DCPACK_RPM_PACKAGE_LICENSE='GSC Game World proprietary' \
        -DCPACK_RPM_PACKAGE_GROUP='Amusements/Games' \
        -DCPACK_RPM_PACKAGE_AUTOREQ=ON \
        -DCPACK_RPM_PACKAGE_AUTOPROV=ON || {
        oxr_error "Конфигурация пакетной сборки не удалась."
        return "$EX_DEPENDENCY"
    }

    if ! packagebuild_strip_desktop_assets "$_pbcp_dir"; then
        oxr_error "Не удалось исключить игровые ярлыки из пакета."
        return "$EX_ENGINE"
    fi

    oxr_info "Собираю OpenXRay для пакета (${OPENXRAY_JOBS} потоков)..."
    oxr_run cmake --build "$_pbcp_dir" --parallel "$OPENXRAY_JOBS" || {
        oxr_error "Сборка OpenXRay не удалась."
        return "$EX_ENGINE"
    }

    oxr_info "Создаю пакет через CPack..."
    packagebuild_clean_assets "$_pbcp_dir" "*.$_pbcp_extension"
    if ! packagebuild_strip_desktop_assets "$_pbcp_dir"; then
        oxr_error "Не удалось исключить игровые ярлыки из пакета."
        return "$EX_ENGINE"
    fi
    oxr_run cmake --build "$_pbcp_dir" --target package || {
        oxr_error "CPack не смог создать пакет."
        return "$EX_ENGINE"
    }

    _pbcp_file=$(packagebuild_find_asset "$_pbcp_dir" "*.$_pbcp_extension") || {
        oxr_error "Пакет не найден в $_pbcp_dir."
        return "$EX_ENGINE"
    }
    PACKAGE_BUILD_FILE=$_pbcp_file
    PACKAGE_BUILD_FORMAT=$PKG_FORMAT
    return 0
}

packagebuild_arch_package() {
    _pbap_dir="$PACKAGE_BUILD_ROOT/arch"
    _pbap_version=$(packagebuild_version)
    _pbap_arch=$(packagebuild_arch_arch) || return "$EX_PLATFORM"

    oxr_mkdir_p "$_pbap_dir" || return 1
    cat > "$_pbap_dir/PKGBUILD" <<EOF
pkgname=openxray
pkgver=$_pbap_version
pkgrel=1
pkgdesc="OpenXRay engine for S.T.A.L.K.E.R."
arch=('$_pbap_arch')
url="https://github.com/OpenXRay/xray-16"
license=('custom')
options=('!lto' '!debug')
depends=('sdl2' 'openal' 'libogg' 'libvorbis' 'libtheora' 'lzo' 'libjpeg-turbo' 'libglvnd')
makedepends=('cmake')
source=()
sha256sums=()

build() {
    cmake -S "$OPENXRAY_SOURCE_DIR" -B "\$srcdir/build" \\
        -DCMAKE_BUILD_TYPE=Release \\
        -DCMAKE_INSTALL_PREFIX=/usr \\
        -DCMAKE_INSTALL_LIBDIR=lib \\
        -DCMAKE_INSTALL_RPATH='\$ORIGIN/../lib' \\
        -DUSE_LTO=OFF \\
        -DMEMORY_ALLOCATOR=standard
    cmake --build "\$srcdir/build" --parallel "\${OPENXRAY_JOBS:-2}"
}

package() {
    DESTDIR="\$pkgdir" cmake --build "\$srcdir/build" --target install
    rm -f "\$pkgdir/usr/share/applications/openxray_cop.desktop" \\
          "\$pkgdir/usr/share/applications/openxray_cs.desktop" \\
          "\$pkgdir/usr/share/applications/openxray_soc.desktop"
    find "\$pkgdir/usr/share/icons" "\$pkgdir/usr/share/pixmaps" \\
        -type f -name 'openxray_*.png' -delete 2>/dev/null || true
}
EOF

    oxr_info "Собираю пакет makepkg..."
    packagebuild_clean_assets "$_pbap_dir" '*.pkg.tar.*'
    (
        cd "$_pbap_dir" || exit 1
        export PKGDEST="$_pbap_dir"
        oxr_run makepkg --noconfirm --force
    ) || {
        oxr_error "makepkg не смог создать пакет."
        return "$EX_ENGINE"
    }

    _pbap_file=$(packagebuild_find_asset "$_pbap_dir" '*.pkg.tar.*') || {
        oxr_error "Пакет makepkg не найден в $_pbap_dir."
        return "$EX_ENGINE"
    }
    PACKAGE_BUILD_FILE=$_pbap_file
    PACKAGE_BUILD_FORMAT='pkg.tar.zst'
    return 0
}

packagebuild_alpine_package() {
    _pbaap_dir="$PACKAGE_BUILD_ROOT/alpine"
    _pbaap_version=$(packagebuild_version)
    _pbaap_arch=$(packagebuild_alpine_arch) || return "$EX_PLATFORM"
    _pbaap_src=$(oxr_basename "$OPENXRAY_SOURCE_DIR")
    _pbaap_tar="openxray-$_pbaap_version.tar.gz"

    oxr_mkdir_p "$_pbaap_dir" || return 1
    rm -rf -- "$_pbaap_dir/repo" "$_pbaap_dir/src" "$_pbaap_dir/pkg" \
        2>/dev/null || true

    oxr_info "Готовлю исходники для abuild..."
    if ! tar -czf "$_pbaap_dir/$_pbaap_tar" \
        --exclude='.git' --exclude='build' \
        -C "$(oxr_dirname "$OPENXRAY_SOURCE_DIR")" "$_pbaap_src"; then
        oxr_error "Не удалось создать архив исходников для abuild."
        return "$EX_ENGINE"
    fi
    _pbaap_sha=$(sha512sum "$_pbaap_dir/$_pbaap_tar" | awk '{print $1}') || {
        oxr_error "Не удалось вычислить SHA512 архива исходников."
        return "$EX_DEPENDENCY"
    }

    cat > "$_pbaap_dir/APKBUILD" <<EOF
pkgname=openxray
pkgver=$_pbaap_version
pkgrel=0
pkgdesc="OpenXRay engine for S.T.A.L.K.E.R."
url="https://github.com/OpenXRay/xray-16"
arch="$_pbaap_arch"
license="custom"
depends="sdl2 openal-soft-libs libogg libvorbis libtheora lzo libjpeg-turbo"
makedepends="cmake make gcc linux-headers pkgconf sdl2-dev openal-soft-dev libogg-dev libvorbis-dev libtheora-dev lzo-dev libjpeg-turbo-dev"
source="$_pbaap_tar"
sha512sums="$_pbaap_sha  $_pbaap_tar"

build() {
    cmake -S "\$srcdir/$_pbaap_src" -B "\$srcdir/build" \\
        -DCMAKE_BUILD_TYPE=Release \\
        -DCMAKE_INSTALL_PREFIX=/usr \\
        -DCMAKE_INSTALL_LIBDIR=lib \\
        -DCMAKE_INSTALL_RPATH='\$ORIGIN/../lib' \\
        -DUSE_LTO=OFF \\
        -DMEMORY_ALLOCATOR=standard
    cmake --build "\$srcdir/build" --parallel "\${OPENXRAY_JOBS:-2}"
}

package() {
    DESTDIR="\$pkgdir" cmake --build "\$srcdir/build" --target install
    rm -f "\$pkgdir/usr/share/applications/openxray_cop.desktop" \\
          "\$pkgdir/usr/share/applications/openxray_cs.desktop" \\
          "\$pkgdir/usr/share/applications/openxray_soc.desktop"
    find "\$pkgdir/usr/share/icons" "\$pkgdir/usr/share/pixmaps" \\
        -type f -name 'openxray_*.png' -delete 2>/dev/null || true
}
EOF

    if ! ls "$HOME"/.abuild/*.rsa >/dev/null 2>&1; then
        oxr_info "Создаю ключ abuild для локального пакета..."
        oxr_run abuild-keygen -a -n >/dev/null 2>&1 || true
    fi

    oxr_info "Собираю пакет abuild..."
    packagebuild_clean_assets "$_pbaap_dir" '*.apk'
    rm -rf -- "$_pbaap_dir/repo" 2>/dev/null || true
    _pbaap_rc=0
    (
        cd "$_pbaap_dir" || exit 1
        export REPODEST="$_pbaap_dir/repo"
        # Dependencies were installed above, so skip abuild's own apk-based
        # dependency resolution: it needs root and would re-enter the package
        # manager.  The APKBUILD still declares depends/makedepends for the
        # resulting package.  -F is only needed in containers where
        # OPENXRAY_ALLOW_ROOT=1 is used.
        if [ "$(id -u 2>/dev/null)" = "0" ]; then
            oxr_run abuild -F -d
        else
            oxr_run abuild -d
        fi
    ) || _pbaap_rc=$?

    _pbaap_file=$(find "$_pbaap_dir/repo" -type f -name '*.apk' 2>/dev/null | sed -n '1p')
    if [ -z "$_pbaap_file" ]; then
        oxr_error "abuild не смог создать пакет."
        return "$EX_ENGINE"
    fi
    if [ "$_pbaap_rc" -ne 0 ]; then
        # abuild also refreshes the local repository index after building.
        # That step verifies package signatures against /etc/apk/keys and
        # fails when the generated key is not installed there.  The package
        # itself is complete; setup installs it directly with
        # `apk add --allow-untrusted`, so the index is not needed.
        oxr_warn "abuild не обновил локальный индекс; использую собранный пакет."
    fi
    PACKAGE_BUILD_FILE=$_pbaap_file
    PACKAGE_BUILD_FORMAT='apk'
    return 0
}

packagebuild_build() {
    PACKAGE_BUILD_FILE=''
    PACKAGE_BUILD_FORMAT=''

    if [ -z "${OPENXRAY_JOBS:-}" ] && command -v source_default_jobs >/dev/null 2>&1; then
        OPENXRAY_JOBS=$(source_default_jobs)
    fi
    case "${OPENXRAY_JOBS:-}" in
        ''|*[!0-9]*|0) OPENXRAY_JOBS=2 ;;
    esac
    export OPENXRAY_JOBS

    packagebuild_supported || return 1

    if ! packagebuild_tools_ready; then
        oxr_info "Устанавливаю инструменты сборки пакета..."
        source_install_deps || true
    fi
    if ! packagebuild_tools_ready; then
        oxr_warn "Инструменты сборки пакета для ${PKG_FORMAT} не найдены."
        return 1
    fi
    if [ -z "${OPENXRAY_SOURCE_DIR:-}" ] || \
       [ ! -f "$OPENXRAY_SOURCE_DIR/CMakeLists.txt" ]; then
        oxr_warn "Исходники OpenXRay не подготовлены для сборки пакета."
        return 1
    fi

    case "$PKG_FORMAT" in
        deb)
            packagebuild_cmake_package DEB deb
            ;;
        rpm)
            packagebuild_cmake_package RPM rpm
            ;;
        pkg.tar.zst)
            packagebuild_arch_package
            ;;
        apk)
            packagebuild_alpine_package
            ;;
        *)
            return 1
            ;;
    esac || return 1

    [ -n "$PACKAGE_BUILD_FILE" ] && [ -f "$PACKAGE_BUILD_FILE" ] || return 1
    oxr_ok "Собран пакет: $PACKAGE_BUILD_FILE"
    return 0
}

packagebuild_install() {
    [ -n "$PACKAGE_BUILD_FILE" ] && [ -f "$PACKAGE_BUILD_FILE" ] || {
        oxr_error "Файл собранного пакета не найден."
        return "$EX_ENGINE"
    }
    PACKAGE_NAME='openxray'
    PACKAGE_FILE=$PACKAGE_BUILD_FILE
    PACKAGE_ASSET_FORMAT=$PACKAGE_BUILD_FORMAT
    PACKAGE_FILE_SHA256=''

    oxr_info "Устанавливаю собранный пакет через ${PKG_MANAGER:-пакетный менеджер}:"
    oxr_info "  $PACKAGE_BUILD_FILE"
    package_install_file "$PACKAGE_BUILD_FILE" "$PACKAGE_BUILD_FORMAT" || return $?
    engine_register_package
}
