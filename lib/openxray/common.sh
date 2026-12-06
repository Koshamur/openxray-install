# shellcheck shell=sh disable=SC2034
# Common helpers for setup. POSIX sh only.
#
# Nothing in this file may assume bash, arrays, [[ ]], local, or GNU-only
# command line options.  The installer is expected to run under dash,
# busybox ash, ksh and bash.

# ---------------------------------------------------------------------------
# Exit codes.  These are part of the public interface.
# ---------------------------------------------------------------------------
EX_OK=0
EX_ERROR=1
EX_USAGE=2
EX_PLATFORM=3
EX_RESOURCES=4
EX_ENGINE=5
EX_PERMISSION=6
EX_DEPENDENCY=7
EX_ABI=8
EX_CONFLICT=9
EX_NOT_READY=10

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------
OXR_LOG_ENABLED=${OXR_LOG_ENABLED:-0}
OXR_VERBOSE=${OXR_VERBOSE:-0}
OXR_LOG_FILE=${OXR_LOG_FILE:-}
OXR_STATE_DIR=${OXR_STATE_DIR:-}
OXR_COLOR=${OXR_COLOR:-auto}

oxr_color_init() {
    _oxr_color_auto=0
    if [ "$OXR_COLOR" = "always" ]; then
        _oxr_color_auto=1
    elif [ "$OXR_COLOR" = "never" ]; then
        _oxr_color_auto=0
    elif [ -t 2 ] && [ "${NO_COLOR:-}" = "" ] && [ "${TERM:-}" != "dumb" ]; then
        _oxr_color_auto=1
    fi

    if [ "$_oxr_color_auto" = "1" ]; then
        C_RESET=$(printf '\033[0m')
        C_BOLD=$(printf '\033[1m')
        C_DIM=$(printf '\033[2m')
        C_RED=$(printf '\033[31m')
        C_GREEN=$(printf '\033[32m')
        C_YELLOW=$(printf '\033[33m')
        C_BLUE=$(printf '\033[34m')
        C_CYAN=$(printf '\033[36m')
    else
        C_RESET=''
        C_BOLD=''
        C_DIM=''
        C_RED=''
        C_GREEN=''
        C_YELLOW=''
        C_BLUE=''
        C_CYAN=''
    fi
}

oxr_log_init() {
    OXR_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/openxray"
    OXR_LOG_FILE="$OXR_STATE_DIR/install.log"

    if [ "${DRY_RUN:-0}" = "1" ]; then
        OXR_LOG_ENABLED=0
        return 0
    fi

    if ! mkdir -p -- "$OXR_STATE_DIR" 2>/dev/null; then
        OXR_LOG_ENABLED=0
        return 0
    fi
    chmod 700 "$OXR_STATE_DIR" 2>/dev/null || true

    # Keep the log bounded without requiring logrotate.
    if [ -f "$OXR_LOG_FILE" ]; then
        _oxr_log_size=$(wc -c < "$OXR_LOG_FILE" 2>/dev/null | tr -d ' ')
        case "$_oxr_log_size" in
            ''|*[!0-9]*) _oxr_log_size=0 ;;
        esac
        if [ "$_oxr_log_size" -gt 1048576 ]; then
            mv -f -- "$OXR_LOG_FILE" "$OXR_LOG_FILE.1" 2>/dev/null || true
        fi
    fi
    : >> "$OXR_LOG_FILE" 2>/dev/null || true
    OXR_LOG_ENABLED=1
    oxr_log "INFO" "setup started (pid $$)"
}

oxr_log() {
    _oxr_level=$1
    shift
    _oxr_message=$*
    _oxr_stamp=$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || printf 'unknown-time')
    if [ "$OXR_LOG_ENABLED" = "1" ] && [ -n "$OXR_LOG_FILE" ]; then
        printf '%s [%s] %s\n' "$_oxr_stamp" "$_oxr_level" "$_oxr_message" \
            >> "$OXR_LOG_FILE" 2>/dev/null || true
    fi
    # Console output is produced by oxr_info/oxr_warn/oxr_error and oxr_debug.
    # This function only persists the same message to the log file.
}

oxr_debug() {
    if [ "$OXR_VERBOSE" = "1" ]; then
        printf '%s[debug]%s %s\n' "$C_DIM" "$C_RESET" "$*" >&2
    fi
    oxr_log "DEBUG" "$*"
}

oxr_info() {
    printf '%s==>%s %s\n' "$C_BLUE" "$C_RESET" "$*"
    oxr_log "INFO" "$*"
}

oxr_ok() {
    printf '%s  ok%s %s\n' "$C_GREEN" "$C_RESET" "$*"
    oxr_log "OK" "$*"
}

oxr_warn() {
    printf '%s[warning]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2
    oxr_log "WARN" "$*"
}

oxr_error() {
    printf '%s[error]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2
    oxr_log "ERROR" "$*"
}

oxr_die() {
    _oxr_code=${2:-$EX_ERROR}
    oxr_error "$1"
    exit "$_oxr_code"
}

oxr_usage_error() {
    oxr_error "$1"
    exit "$EX_USAGE"
}

# ---------------------------------------------------------------------------
# Small utilities
# ---------------------------------------------------------------------------
oxr_have() {
    command -v "$1" >/dev/null 2>&1
}

oxr_trim() {
    # Usage: var=$(oxr_trim "$var")
    printf '%s' "$1" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//'
}

oxr_basename() {
    # Portable basename replacement. Handles trailing slashes.
    _oxr_bn_path=$1
    while [ "${_oxr_bn_path%/}" != "$_oxr_bn_path" ] && [ "$_oxr_bn_path" != "/" ]; do
        _oxr_bn_path=${_oxr_bn_path%/}
    done
    printf '%s\n' "${_oxr_bn_path##*/}"
}

oxr_dirname() {
    _oxr_dn_path=$1
    while [ "${_oxr_dn_path%/}" != "$_oxr_dn_path" ] && [ "$_oxr_dn_path" != "/" ]; do
        _oxr_dn_path=${_oxr_dn_path%/}
    done
    case "$_oxr_dn_path" in
        */*) printf '%s\n' "${_oxr_dn_path%/*}" ;;
        *) printf '.\n' ;;
    esac
}

oxr_abs_path() {
    # Make a path absolute without readlink -f. The final component may be a
    # symlink; callers that need a fully resolved path use oxr_real_path.
    case "$1" in
        /*) printf '%s\n' "$1" ;;
        *) printf '%s/%s\n' "$(pwd -P)" "$1" ;;
    esac
}

oxr_canonical_dir() {
    # Resolve an existing directory portably.
    _oxr_cd_path=$1
    if [ -d "$_oxr_cd_path" ]; then
        (CDPATH='' cd -P -- "$_oxr_cd_path" 2>/dev/null && pwd -P)
    else
        printf '%s\n' "$_oxr_cd_path"
    fi
}

oxr_real_path() {
    # Follow symlinks for an existing path. This intentionally does not use
    # readlink -f, which is absent on several BSDs and busybox builds.
    _oxr_rp_path=$1
    _oxr_rp_hops=0
    while [ -L "$_oxr_rp_path" ]; do
        _oxr_rp_hops=$((_oxr_rp_hops + 1))
        if [ "$_oxr_rp_hops" -gt 40 ]; then
            printf '%s\n' "$_oxr_rp_path"
            return 1
        fi
        _oxr_rp_target=$(readlink -- "$_oxr_rp_path" 2>/dev/null) || break
        case "$_oxr_rp_target" in
            /*) _oxr_rp_path=$_oxr_rp_target ;;
            *) _oxr_rp_path="$(oxr_dirname "$_oxr_rp_path")/$_oxr_rp_target" ;;
        esac
    done
    if [ -d "$_oxr_rp_path" ]; then
        (CDPATH='' cd -P -- "$_oxr_rp_path" 2>/dev/null && pwd -P)
    elif [ -e "$_oxr_rp_path" ]; then
        _oxr_rp_dir=$(oxr_dirname "$_oxr_rp_path")
        _oxr_rp_base=$(oxr_basename "$_oxr_rp_path")
        if [ -d "$_oxr_rp_dir" ]; then
            printf '%s/%s\n' "$(CDPATH='' cd -P -- "$_oxr_rp_dir" 2>/dev/null && pwd -P)" "$_oxr_rp_base"
        else
            printf '%s\n' "$_oxr_rp_path"
        fi
    else
        printf '%s\n' "$_oxr_rp_path"
    fi
}

oxr_path_under() {
    # True when $1 is strictly inside $2 (or equal when $3 is "equal").
    _oxr_pu_child=$1
    _oxr_pu_parent=$2
    _oxr_pu_equal=${3:-0}
    case "$_oxr_pu_parent" in
        /) _oxr_pu_parent='' ;;
        *) while [ "${_oxr_pu_parent%/}" != "$_oxr_pu_parent" ]; do
               _oxr_pu_parent=${_oxr_pu_parent%/}
           done ;;
    esac
    if [ "$_oxr_pu_equal" = "1" ] && [ "$_oxr_pu_child" = "$_oxr_pu_parent" ]; then
        return 0
    fi
    case "$_oxr_pu_child" in
        "$_oxr_pu_parent"/*) return 0 ;;
        *) return 1 ;;
    esac
}

oxr_same_path() {
    # Compare two paths, resolving symlinks when both exist.
    _oxr_sp_a=$1
    _oxr_sp_b=$2
    if [ -e "$_oxr_sp_a" ] || [ -L "$_oxr_sp_a" ]; then
        _oxr_sp_a=$(oxr_real_path "$_oxr_sp_a" 2>/dev/null || printf '%s' "$_oxr_sp_a")
    fi
    if [ -e "$_oxr_sp_b" ] || [ -L "$_oxr_sp_b" ]; then
        _oxr_sp_b=$(oxr_real_path "$_oxr_sp_b" 2>/dev/null || printf '%s' "$_oxr_sp_b")
    fi
    [ "$_oxr_sp_a" = "$_oxr_sp_b" ]
}

oxr_quote_arg() {
    # Quote one argument for display and for safe shell-ish log lines.
    _oxr_qa_arg=$1
    case "$_oxr_qa_arg" in
        *[!A-Za-z0-9_./:=+@%-]*|'')
            _oxr_qa_escaped=$(printf '%s' "$_oxr_qa_arg" | sed "s/'/'\\\\''/g")
            printf "'%s'" "$_oxr_qa_escaped"
            ;;
        *) printf '%s' "$_oxr_qa_arg" ;;
    esac
}

oxr_cmd_string() {
    # Display a command with arguments without eval.
    _oxr_cs_out=''
    for _oxr_cs_arg in "$@"; do
        _oxr_cs_q=$(oxr_quote_arg "$_oxr_cs_arg")
        if [ -z "$_oxr_cs_out" ]; then
            _oxr_cs_out=$_oxr_cs_q
        else
            _oxr_cs_out="$_oxr_cs_out $_oxr_cs_q"
        fi
    done
    printf '%s\n' "$_oxr_cs_out"
}

oxr_run() {
    if [ "${DRY_RUN:-0}" = "1" ]; then
        printf '%s[dry-run]%s %s\n' "$C_CYAN" "$C_RESET" "$(oxr_cmd_string "$@")"
        oxr_log "DRYRUN" "$(oxr_cmd_string "$@")"
        return 0
    fi
    oxr_log "EXEC" "$(oxr_cmd_string "$@")"
    if [ "$OXR_VERBOSE" = "1" ]; then
        printf '%s[exec]%s %s\n' "$C_DIM" "$C_RESET" "$(oxr_cmd_string "$@")" >&2
    fi
    "$@"
}

oxr_run_quiet() {
    # Run a command without flooding the terminal.  Its output is kept in a
    # temporary log and shown only when the command fails (for example CMake's
    # uninstall target prints thousands of policy warnings on success).
    if [ "${DRY_RUN:-0}" = "1" ]; then
        oxr_run "$@"
        return 0
    fi
    oxr_tmp_init
    _orq_log="$OXR_TMP_DIR/run.$$.log"
    oxr_log "EXEC" "$(oxr_cmd_string "$@")"
    "$@" > "$_orq_log" 2>&1
    _orq_rc=$?
    if [ "$_orq_rc" -eq 0 ]; then
        rm -f -- "$_orq_log" 2>/dev/null || true
        return 0
    fi
    oxr_warn "Команда завершилась с кодом $_orq_rc; последние строки вывода:"
    tail -n 20 "$_orq_log" >&2 2>/dev/null || true
    rm -f -- "$_orq_log" 2>/dev/null || true
    return "$_orq_rc"
}

oxr_run_priv() {
    case "${PRIV_HELPER:-none}" in
        root)
            oxr_run "$@"
            ;;
        sudo)
            oxr_run sudo -- "$@"
            ;;
        doas)
            oxr_run doas -- "$@"
            ;;
        pkexec)
            oxr_run pkexec "$@"
            ;;
        *)
            oxr_error "Для этого действия нужны права root, но sudo/doas/pkexec не найдены."
            return "$EX_PERMISSION"
            ;;
    esac
}

oxr_can_priv() {
    [ "${PRIV_HELPER:-none}" != "none" ]
}

oxr_confirm() {
    # $1 = question, $2 = default (yes|no)
    _oxr_cf_question=$1
    _oxr_cf_default=${2:-no}
    if [ "${ASSUME_YES:-0}" = "1" ]; then
        return 0
    fi
    if [ ! -t 0 ]; then
        return 1
    fi
    if [ "$_oxr_cf_default" = "yes" ]; then
        _oxr_cf_hint='[Y/n]'
    else
        _oxr_cf_hint='[y/N]'
    fi
    printf '%s %s ' "$_oxr_cf_question" "$_oxr_cf_hint" >&2
    IFS= read -r _oxr_cf_answer || _oxr_cf_answer=''
    case "$_oxr_cf_answer" in
        y|Y|yes|YES|Yes) return 0 ;;
        n|N|no|NO|No) return 1 ;;
        '') [ "$_oxr_cf_default" = "yes" ] ;;
        *) return 1 ;;
    esac
}

oxr_mkdir_p() {
    [ -d "$1" ] && return 0
    if [ "${DRY_RUN:-0}" = "1" ]; then
        printf '%s[dry-run]%s mkdir -p -- %s\n' "$C_CYAN" "$C_RESET" "$(oxr_quote_arg "$1")"
        return 0
    fi
    mkdir -p -- "$1"
}

oxr_write_file() {
    # oxr_write_file PATH CONTENT
    _oxr_wf_path=$1
    _oxr_wf_content=$2
    _oxr_wf_dir=$(oxr_dirname "$_oxr_wf_path")
    oxr_mkdir_p "$_oxr_wf_dir" || return 1
    if [ "${DRY_RUN:-0}" = "1" ]; then
        printf '%s[dry-run]%s write %s\n' "$C_CYAN" "$C_RESET" "$(oxr_quote_arg "$_oxr_wf_path")"
        return 0
    fi
    _oxr_wf_tmp="$_oxr_wf_path.tmp.$$"
    printf '%s\n' "$_oxr_wf_content" > "$_oxr_wf_tmp" || return 1
    mv -f -- "$_oxr_wf_tmp" "$_oxr_wf_path" || return 1
}

oxr_append_line() {
    _oxr_al_path=$1
    _oxr_al_line=$2
    if [ "${DRY_RUN:-0}" = "1" ]; then
        printf '%s[dry-run]%s append %s to %s\n' "$C_CYAN" "$C_RESET" \
            "$(oxr_quote_arg "$_oxr_al_line")" "$(oxr_quote_arg "$_oxr_al_path")"
        return 0
    fi
    printf '%s\n' "$_oxr_al_line" >> "$_oxr_al_path"
}

oxr_remove_file() {
    # Remove a regular file or a symlink (never a directory).
    _oxr_rf_path=$1
    if [ ! -e "$_oxr_rf_path" ] && [ ! -L "$_oxr_rf_path" ]; then
        return 0
    fi
    if [ -d "$_oxr_rf_path" ] && [ ! -L "$_oxr_rf_path" ]; then
        oxr_warn "Отказываюсь удалять каталог как файл: $_oxr_rf_path"
        return 1
    fi
    if [ "${DRY_RUN:-0}" = "1" ]; then
        printf '%s[dry-run]%s rm -f -- %s\n' "$C_CYAN" "$C_RESET" "$(oxr_quote_arg "$_oxr_rf_path")"
        return 0
    fi
    rm -f -- "$_oxr_rf_path"
}

oxr_rmdir_if_empty() {
    _oxr_rd_path=$1
    [ -d "$_oxr_rd_path" ] || return 0
    if [ "${DRY_RUN:-0}" = "1" ]; then
        printf '%s[dry-run]%s rmdir -- %s (if empty)\n' "$C_CYAN" "$C_RESET" "$(oxr_quote_arg "$_oxr_rd_path")"
        return 0
    fi
    rmdir -- "$_oxr_rd_path" 2>/dev/null || true
}

oxr_create_symlink() {
    # Create a symlink only when the destination does not exist. Returns:
    # 0 created/already correct, 1 exists (caller decides), 2 failed.
    _oxr_cs_src=$1
    _oxr_cs_dst=$2
    if [ -L "$_oxr_cs_dst" ]; then
        if oxr_same_path "$_oxr_cs_dst" "$_oxr_cs_src"; then
            return 0
        fi
        return 1
    fi
    if [ -e "$_oxr_cs_dst" ]; then
        return 1
    fi
    if [ "${DRY_RUN:-0}" = "1" ]; then
        printf '%s[dry-run]%s ln -s -- %s %s\n' "$C_CYAN" "$C_RESET" \
            "$(oxr_quote_arg "$_oxr_cs_src")" "$(oxr_quote_arg "$_oxr_cs_dst")"
        return 0
    fi
    if ln -s -- "$_oxr_cs_src" "$_oxr_cs_dst" 2>/dev/null; then
        return 0
    fi
    # Broken or partial link left by an interrupted run.
    if [ -L "$_oxr_cs_dst" ]; then
        rm -f -- "$_oxr_cs_dst" 2>/dev/null || true
        ln -s -- "$_oxr_cs_src" "$_oxr_cs_dst" 2>/dev/null && return 0
    fi
    return 2
}

oxr_count_files() {
    # Count regular files below a directory without relying on GNU find.
    _oxr_cf_dir=$1
    [ -d "$_oxr_cf_dir" ] || { printf '0\n'; return; }
    find "$_oxr_cf_dir" -type f 2>/dev/null | wc -l | tr -d ' '
}

oxr_first_file() {
    _oxr_ff_dir=$1
    [ -d "$_oxr_ff_dir" ] || return 1
    find "$_oxr_ff_dir" -type f 2>/dev/null | sed -n '1p'
}

oxr_human_bytes() {
    _oxr_hb=$1
    case "$_oxr_hb" in
        ''|*[!0-9]*) printf '?\n'; return ;;
    esac
    if [ "$_oxr_hb" -ge 1073741824 ]; then
        printf '%s GiB\n' "$((_oxr_hb / 1073741824))"
    elif [ "$_oxr_hb" -ge 1048576 ]; then
        printf '%s MiB\n' "$((_oxr_hb / 1048576))"
    elif [ "$_oxr_hb" -ge 1024 ]; then
        printf '%s KiB\n' "$((_oxr_hb / 1024))"
    else
        printf '%s B\n' "$_oxr_hb"
    fi
}

# ---------------------------------------------------------------------------
# State helpers.  State and config files are generated by this project and
# are therefore trusted, shell-quoted key=value files.
# ---------------------------------------------------------------------------
oxr_sh_quote() {
    _oxr_sq_value=$1
    _oxr_sq_escaped=$(printf '%s' "$_oxr_sq_value" | sed "s/'/'\\\\''/g")
    printf "'%s'" "$_oxr_sq_escaped"
}

oxr_state_path() {
    printf '%s/state\n' "$OXR_STATE_DIR"
}

oxr_config_dir() {
    printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/openxray"
}

oxr_config_path() {
    printf '%s/config\n' "$(oxr_config_dir)"
}

oxr_config_load() {
    _oxr_cl_file=$(oxr_config_path)
    [ -f "$_oxr_cl_file" ] || return 1
    # shellcheck disable=SC1090
    . "$_oxr_cl_file"
    return 0
}

# ---------------------------------------------------------------------------
# Lock and temporary directory
# ---------------------------------------------------------------------------
oxr_lock_acquire() {
    [ "${DRY_RUN:-0}" = "1" ] && return 0
    OXR_LOCK_DIR="$OXR_STATE_DIR/lock"
    if ! mkdir -- "$OXR_LOCK_DIR" 2>/dev/null; then
        if [ ! -d "$OXR_LOCK_DIR" ]; then
            oxr_error "Не удалось создать каталог блокировки: $OXR_LOCK_DIR"
            oxr_error "Проверьте права на $OXR_STATE_DIR."
            exit "$EX_PERMISSION"
        fi
        _oxr_lock_pid=''
        [ -f "$OXR_LOCK_DIR/pid" ] && _oxr_lock_pid=$(cat "$OXR_LOCK_DIR/pid" 2>/dev/null || true)
        oxr_die "Другой экземпляр setup уже работает${_oxr_lock_pid:+ (pid $_oxr_lock_pid)}. Удалите $OXR_LOCK_DIR, если это не так." "$EX_ERROR"
    fi
    printf '%s\n' "$$" > "$OXR_LOCK_DIR/pid"
    OXR_LOCK_HELD=1
}

oxr_lock_release() {
    if [ "${OXR_LOCK_HELD:-0}" = "1" ] && [ -n "${OXR_LOCK_DIR:-}" ]; then
        rm -f -- "$OXR_LOCK_DIR/pid" 2>/dev/null || true
        rmdir -- "$OXR_LOCK_DIR" 2>/dev/null || true
        OXR_LOCK_HELD=0
    fi
}

oxr_tmp_init() {
    [ -n "${OXR_TMP_DIR:-}" ] && [ -d "$OXR_TMP_DIR" ] && return 0
    OXR_TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/openxray.XXXXXX") || \
        oxr_die "Не удалось создать временный каталог." "$EX_ERROR"
}

oxr_tmp_cleanup() {
    if [ -n "${OXR_TMP_DIR:-}" ] && [ -d "$OXR_TMP_DIR" ]; then
        rm -rf -- "$OXR_TMP_DIR" 2>/dev/null || true
    fi
    OXR_TMP_DIR=''
}

oxr_on_exit() {
    oxr_lock_release
    oxr_tmp_cleanup
}
