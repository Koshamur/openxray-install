#!/bin/sh
# shellcheck shell=sh
# Install the OpenXRay setup tools (not the game engine or game data).
#
# The engine itself is installed by setup, so that game resources, saves and
# the engine can be managed independently.

set -u

TOOL_VERSION='1.0.0'

info() { printf '==> %s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$1" >&2; exit "${2:-1}"; }

usage() {
    cat <<'EOF'
install.sh - установка инструментов OpenXRay (установщик и лаунчер)

Использование:
  ./install.sh [--uninstall]

Опции:
  --uninstall      удалить инструменты, установленные этим скриптом
  -h, --help       эта справка
  --version        версия инструментов

Инструменты ставятся в ~/.local.
Этот скрипт ставит только setup и launcher.
Движок ставится отдельно: setup
Игровые ресурсы не скачиваются и не распространяются.
EOF
}

# ---------------------------------------------------------------------------
# Locations
# ---------------------------------------------------------------------------
SCRIPT_DIR=$(CDPATH='' cd -P -- "$(dirname -- "$0")" 2>/dev/null && pwd -P) || \
    die "не удалось определить каталог проекта."

[ -f "$SCRIPT_DIR/bin/setup" ] || \
    die "не найден $SCRIPT_DIR/bin/setup; запустите install.sh из каталога проекта."

TOOLS_DIR="$HOME/.local"
UNINSTALL=0

while [ $# -gt 0 ]; do
    case "$1" in
        --uninstall)
            UNINSTALL=1; shift ;;
        --version)
            printf 'openxray tools %s\n' "$TOOL_VERSION"
            exit 0 ;;
        -h|--help)
            usage
            exit 0 ;;
        *)
            die "неизвестная опция: $1 (см. --help)." 2 ;;
    esac
done

# ---------------------------------------------------------------------------
# Location
# ---------------------------------------------------------------------------
path_writable() {
    _pw_path=$1
    if [ -e "$_pw_path" ]; then
        [ -w "$_pw_path" ]
        return
    fi
    while [ ! -e "$_pw_path" ]; do
        case "$_pw_path" in
            /*/*) _pw_path=${_pw_path%/*} ;;
            *) _pw_path='/' ;;
        esac
    done
    [ -w "$_pw_path" ]
}

if ! path_writable "$TOOLS_DIR"; then
    die "нет прав на запись в $TOOLS_DIR." 6
fi

run() {
    "$@"
}

install_file() {
    # install_file SOURCE DEST MODE
    # Copy via a temporary file in the destination directory so an existing
    # symlink can never redirect the write outside the prefix.
    _if_src=$1
    _if_dst=$2
    _if_mode=$3
    _if_tmp="$_if_dst.tmp.$$"
    if ! run cp -f -- "$_if_src" "$_if_tmp"; then
        run rm -f -- "$_if_tmp" 2>/dev/null || true
        return 1
    fi
    if ! run chmod "$_if_mode" "$_if_tmp"; then
        run rm -f -- "$_if_tmp" 2>/dev/null || true
        return 1
    fi
    run mv -f -- "$_if_tmp" "$_if_dst"
}

MANIFEST_REL='share/openxray/install-manifest.txt'
MANIFEST="$TOOLS_DIR/$MANIFEST_REL"
MANIFEST_TMP=''

cleanup_tmp() {
    [ -n "$MANIFEST_TMP" ] && rm -f -- "$MANIFEST_TMP" 2>/dev/null
    MANIFEST_TMP=''
}
trap 'cleanup_tmp' 0
trap 'exit 130' INT
trap 'exit 143' TERM

manifest_has() {
    _mh_rel=$1
    [ -f "$MANIFEST" ] || return 1
    grep -Fqx -- "$_mh_rel" "$MANIFEST" 2>/dev/null
}

# ---------------------------------------------------------------------------
# Uninstall tools
# ---------------------------------------------------------------------------
do_uninstall() {
    if [ ! -f "$MANIFEST" ]; then
        warn "манифест не найден: $MANIFEST"
        warn "Инструменты не устанавливались этим скриптом."
        return 0
    fi

    info "Удаляю инструменты OpenXRay из $TOOLS_DIR..."
    _du_failed=0
    while IFS= read -r _rel; do
        [ -n "$_rel" ] || continue
        case "$_rel" in
            \#*) continue ;;
            /*|*..*) warn "пропускаю подозрительный путь в манифесте: $_rel"; continue ;;
        esac
        _file="$TOOLS_DIR/$_rel"
        if [ -L "$_file" ] || [ -f "$_file" ]; then
            if ! run rm -f -- "$_file"; then
                warn "не удалось удалить $_file"
                _du_failed=1
            fi
        elif [ -d "$_file" ]; then
            warn "пропускаю каталог из манифеста: $_file"
        fi
    done < "$MANIFEST"

    if [ "$_du_failed" = "1" ]; then
        printf '%s\n' "error: не все файлы удалены; манифест сохранён для повторной попытки." >&2
        return 1
    fi

    run rm -f -- "$MANIFEST" || {
        warn "не удалось удалить манифест $MANIFEST"
        return 1
    }

    for _rel in \
        share/openxray/lib/openxray/providers \
        share/openxray/lib/openxray \
        share/openxray/lib \
        share/openxray \
        share/doc/openxray \
        share/licenses/openxray
    do
        run rmdir -- "$TOOLS_DIR/$_rel" 2>/dev/null || true
    done

    info "Инструменты удалены."
    printf '%s\n' "Движок, ресурсы игры и сохранения не тронуты."
    printf '%s\n' "Движок и ссылки удаляются командой setup --uninstall до удаления инструментов."
    return 0
}

if [ "$UNINSTALL" = "1" ]; then
    do_uninstall
    exit $?
fi

# ---------------------------------------------------------------------------
# Install tools
# ---------------------------------------------------------------------------
# Table format: source-relative-path|installed-relative-path|mode
FILES=''
FILES="$FILES
bin/setup|bin/setup|755
bin/launcher|bin/launcher|755"

for _lib in common.sh state.sh platform.sh resources.sh engine.sh integration.sh packages.sh source.sh packagebuild.sh; do
    FILES="$FILES
lib/openxray/$_lib|share/openxray/lib/openxray/$_lib|644"
done

FILES="$FILES
lib/openxray/openxray-packages.tsv|share/openxray/lib/openxray/openxray-packages.tsv|644
share/openxray/openxray.svg|share/openxray/openxray.svg|644"

if [ -f "$SCRIPT_DIR/README.md" ]; then
    FILES="$FILES
README.md|share/doc/openxray/README.md|644"
fi
if [ -f "$SCRIPT_DIR/LICENSE" ]; then
    FILES="$FILES
LICENSE|share/licenses/openxray/LICENSE|644"
fi
for _doc in "$SCRIPT_DIR"/docs/*.md; do
    [ -f "$_doc" ] || continue
    _base=${_doc##*/}
    FILES="$FILES
docs/$_base|share/doc/openxray/$_base|644"
done

# Preflight: do not clobber files that this installer does not own.
CONFLICTS=''
while IFS='|' read -r _src_rel _rel _mode; do
    [ -n "$_src_rel" ] || continue
    _dst="$TOOLS_DIR/$_rel"
    _src="$SCRIPT_DIR/$_src_rel"
    [ -f "$_src" ] || die "отсутствует файл проекта: $_src" 1
    if [ -e "$_dst" ] || [ -L "$_dst" ]; then
        if manifest_has "$_rel"; then
            continue
        fi
        if [ -f "$_dst" ] && cmp -s "$_src" "$_dst"; then
            continue
        fi
        CONFLICTS="$CONFLICTS $_rel"
    fi
done <<EOF
$FILES
EOF

if [ -n "$CONFLICTS" ]; then
    warn "эти файлы уже существуют и не были установлены этим скриптом:"
    printf '%s\n' "$CONFLICTS" | tr ' ' '\n' | sed '/^$/d; s|^|  |' >&2
    die "удалите перечисленные файлы вручную и повторите установку." 9
fi

MANIFEST_TMP=$(mktemp "${TMPDIR:-/tmp}/openxray-manifest.XXXXXX") || \
    die "не удалось создать временный файл манифеста." 1

# The temporary manifest holds the complete new file list.  Build it before
# installing so stale entries from an older release can be identified.
{
    printf '%s\n' '# openxray tools manifest v1' '#'
    while IFS='|' read -r _src_rel _rel _mode; do
        [ -n "$_src_rel" ] || continue
        printf '%s\n' "$_rel"
    done <<EOF
$FILES
EOF
} > "$MANIFEST_TMP" || die "не удалось записать манифест." 1

# Remove files that were managed by an older release but no longer belong to
# the tool set (for example providers that were deleted from the project).
# Only entries recorded in the old manifest are considered.
if [ -f "$MANIFEST" ]; then
    while IFS= read -r _old_rel; do
        [ -n "$_old_rel" ] || continue
        case "$_old_rel" in
            \#*) continue ;;
            /*|*..*) warn "пропускаю подозрительный путь в старом манифесте: $_old_rel"; continue ;;
        esac
        if grep -Fqx -- "$_old_rel" "$MANIFEST_TMP" 2>/dev/null; then
            continue
        fi
        _old_file="$TOOLS_DIR/$_old_rel"
        if [ -L "$_old_file" ] || [ -f "$_old_file" ]; then
            printf '  - %s (устаревший)\n' "$_old_rel"
            run rm -f -- "$_old_file" || warn "не удалось удалить устаревший $_old_file"
        fi
    done < "$MANIFEST"
fi

info "Устанавливаю инструменты в $TOOLS_DIR..."
for _dir in bin share/openxray/lib/openxray share/doc/openxray share/licenses/openxray; do
    run mkdir -p -- "$TOOLS_DIR/$_dir" || die "не удалось создать $TOOLS_DIR/$_dir" 1
done

while IFS='|' read -r _src_rel _rel _mode; do
    [ -n "$_src_rel" ] || continue
    _src="$SCRIPT_DIR/$_src_rel"
    _dst="$TOOLS_DIR/$_rel"
    if [ -f "$_dst" ] && cmp -s "$_src" "$_dst"; then
        printf '  = %s\n' "$_rel"
        continue
    fi
    run mkdir -p -- "$(dirname -- "$_dst")" || die "не удалось создать каталог для $_rel" 1
    install_file "$_src" "$_dst" "$_mode" || die "не удалось установить $_rel" 1
    printf '  + %s\n' "$_rel"
done <<EOF
$FILES
EOF

run mkdir -p -- "$(dirname -- "$MANIFEST")" || die "не удалось создать каталог манифеста." 1
install_file "$MANIFEST_TMP" "$MANIFEST" 644 || die "не удалось установить манифест." 1
cleanup_tmp

info "Готово."
printf '\n'
printf 'Установщик : %s\n' "$TOOLS_DIR/bin/setup"
printf 'Лаунчер    : %s\n' "$TOOLS_DIR/bin/launcher"
printf 'Далее      : %s\n' "$TOOLS_DIR/bin/setup"
case ":$PATH:" in
    *":$TOOLS_DIR/bin:"*) ;;
    *) printf 'PATH       : добавьте %s в PATH, чтобы работали команды setup/launcher.\n' "$TOOLS_DIR/bin" ;;
esac
