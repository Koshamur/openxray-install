# shellcheck shell=sh
# Persistent state.  The file is intentionally line-oriented instead of being
# sourced as shell code: paths may contain spaces, quotes, '$' and '!'.
#
# Format:
#   key=value
#   key=value
#
# Repeated keys are allowed and are used for lists (resource links, files).

state_file() {
    printf '%s\n' "$(oxr_state_path)"
}

state_init() {
    [ "${DRY_RUN:-0}" = "1" ] && return 0
    oxr_mkdir_p "$OXR_STATE_DIR" || return 1
    if [ ! -f "$(state_file)" ]; then
        : > "$(state_file)"
        chmod 600 "$(state_file)" 2>/dev/null || true
    fi
}

state_exists() {
    [ -f "$(state_file)" ]
}

state_get() {
    _st_key=$1
    _st_default=${2:-}
    _st_file=$(state_file)
    [ -f "$_st_file" ] || { printf '%s\n' "$_st_default"; return 1; }
    _st_value=$(awk -v k="$_st_key=" 'index($0, k) == 1 { print substr($0, length(k) + 1); exit }' "$_st_file")
    if [ -z "$_st_value" ]; then
        printf '%s\n' "$_st_default"
        return 1
    fi
    printf '%s\n' "$_st_value"
}

state_get_all() {
    _st_key=$1
    _st_file=$(state_file)
    [ -f "$_st_file" ] || return 0
    awk -v k="$_st_key=" 'index($0, k) == 1 { print substr($0, length(k) + 1) }' "$_st_file"
}

state_has() {
    _st_key=$1
    _st_value=$2
    _st_file=$(state_file)
    [ -f "$_st_file" ] || return 1
    awk -v line="$_st_key=$_st_value" '$0 == line { found = 1 } END { exit(found ? 0 : 1) }' "$_st_file"
}

state_set() {
    _st_key=$1
    _st_value=$2
    [ "${DRY_RUN:-0}" = "1" ] && return 0
    state_init || return 1
    _st_file=$(state_file)
    _st_tmp="$_st_file.tmp.$$"
    if [ -f "$_st_file" ]; then
        awk -v k="$_st_key=" 'index($0, k) != 1' "$_st_file" > "$_st_tmp" || return 1
    else
        : > "$_st_tmp" || return 1
    fi
    printf '%s=%s\n' "$_st_key" "$_st_value" >> "$_st_tmp" || return 1
    chmod 600 "$_st_tmp" 2>/dev/null || true
    mv -f -- "$_st_tmp" "$_st_file"
}

state_add() {
    _st_key=$1
    _st_value=$2
    [ "${DRY_RUN:-0}" = "1" ] && return 0
    if state_has "$_st_key" "$_st_value"; then
        return 0
    fi
    state_init || return 1
    printf '%s=%s\n' "$_st_key" "$_st_value" >> "$(state_file)" || return 1
    chmod 600 "$(state_file)" 2>/dev/null || true
}

state_del() {
    _st_key=$1
    [ "${DRY_RUN:-0}" = "1" ] && return 0
    [ -f "$(state_file)" ] || return 0
    _st_file=$(state_file)
    _st_tmp="$_st_file.tmp.$$"
    awk -v k="$_st_key=" 'index($0, k) != 1' "$_st_file" > "$_st_tmp" || return 1
    mv -f -- "$_st_tmp" "$_st_file"
}

state_del_value() {
    _st_key=$1
    _st_value=$2
    [ "${DRY_RUN:-0}" = "1" ] && return 0
    [ -f "$(state_file)" ] || return 0
    _st_file=$(state_file)
    _st_tmp="$_st_file.tmp.$$"
    awk -v line="$_st_key=$_st_value" '$0 != line' "$_st_file" > "$_st_tmp" || return 1
    mv -f -- "$_st_tmp" "$_st_file"
}

state_dump() {
    _st_file=$(state_file)
    [ -f "$_st_file" ] || return 1
    sed -n 'p' "$_st_file"
}
