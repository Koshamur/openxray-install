# shellcheck shell=sh disable=SC2034
# Game resource discovery and non-destructive placement.
#
# OpenXRay expects the licensed game directories here:
#   $XDG_DATA_HOME/GSC Game World/S.T.A.L.K.E.R. - Call of Pripyat/
#   $XDG_DATA_HOME/GSC Game World/S.T.A.L.K.E.R. - Clear Sky/
#
# The installer never downloads game data.  It only links or copies a
# directory that the user already owns.

REQUIRED_DIRS='levels localization mp patches resources'

resources_game_init() {
    case "${GAME:-cop}" in
        cop)
            GAME='cop'
            GAME_DIR='S.T.A.L.K.E.R. - Call of Pripyat'
            GAME_TITLE='S.T.A.L.K.E.R.: Call of Pripyat'
            GAME_SHORT='CoP'
            GAME_ENGINE_ARGS=''
            GAME_STEAM_NAMES='Stalker Call of Pripyat|S.T.A.L.K.E.R. Call of Pripyat|S.T.A.L.K.E.R.: Call of Pripyat'
            GAME_GOG_NAMES='S.T.A.L.K.E.R. Call of Pripyat|S.T.A.L.K.E.R.: Call of Pripyat|S.T.A.L.K.E.R. - Call of Pripyat'
            GAME_SEARCH_EXCLUDE='clear sky|clearsky|чистое небо'
            ;;
        cs)
            GAME='cs'
            GAME_DIR='S.T.A.L.K.E.R. - Clear Sky'
            GAME_TITLE='S.T.A.L.K.E.R.: Clear Sky'
            GAME_SHORT='CS'
            GAME_ENGINE_ARGS='-cs'
            GAME_STEAM_NAMES='Stalker Clear Sky|S.T.A.L.K.E.R. Clear Sky|S.T.A.L.K.E.R.: Clear Sky'
            GAME_GOG_NAMES='S.T.A.L.K.E.R. Clear Sky|S.T.A.L.K.E.R.: Clear Sky|S.T.A.L.K.E.R. - Clear Sky'
            GAME_SEARCH_EXCLUDE='call of pripyat|call_of_pripyat|callofpripyat|зов припяти'
            ;;
        soc)
            oxr_die "OpenXRay пока не поддерживает Shadow of Chernobyl как готовую игру. Используйте --game cop или --game cs." "$EX_PLATFORM"
            ;;
        *)
            oxr_die "Неизвестная игра '$GAME'. Допустимо: cop, cs." "$EX_USAGE"
            ;;
    esac
}

resources_default_root() {
    printf '%s\n' "$XDG_DATA_HOME/GSC Game World/$GAME_DIR"
}

resources_target_root() {
    if [ -n "${RESOURCE_ROOT_OVERRIDE:-}" ]; then
        printf '%s\n' "$RESOURCE_ROOT_OVERRIDE"
    elif [ -n "${RESOURCE_ROOT:-}" ]; then
        printf '%s\n' "$RESOURCE_ROOT"
    else
        resources_default_root
    fi
}

resources_find_ci_entry() {
    # Find a top-level entry in ROOT whose name matches NAME ignoring case.
    # Prefers the exact lowercase spelling.
    _rfc_root=$1
    _rfc_name=$2
    [ -d "$_rfc_root" ] || return 1

    if [ -e "$_rfc_root/$_rfc_name" ] || [ -L "$_rfc_root/$_rfc_name" ]; then
        printf '%s\n' "$_rfc_root/$_rfc_name"
        return 0
    fi

    _rfc_found=''
    for _rfc_entry in "$_rfc_root"/*; do
        [ -e "$_rfc_entry" ] || [ -L "$_rfc_entry" ] || continue
        _rfc_base=${_rfc_entry##*/}
        _rfc_lower=$(printf '%s' "$_rfc_base" | tr '[:upper:]' '[:lower:]')
        if [ "$_rfc_lower" = "$_rfc_name" ]; then
            if [ -n "$_rfc_found" ]; then
                oxr_warn "Найдено несколько вариантов '$_rfc_name' в $_rfc_root; использую $_rfc_entry"
            fi
            _rfc_found=$_rfc_entry
        fi
    done
    [ -n "$_rfc_found" ] || return 1
    printf '%s\n' "$_rfc_found"
}

resources_validate_dir() {
    # Validate a *source* directory.  Case-insensitive directory names are
    # accepted because GOG/Windows media often ship "Levels" or "Localization".
    RES_MISSING=''
    _rvd_root=$1
    if [ ! -d "$_rvd_root" ]; then
        RES_MISSING=$REQUIRED_DIRS
        return 1
    fi
    for _rvd_name in $REQUIRED_DIRS; do
        _rvd_entry=$(resources_find_ci_entry "$_rvd_root" "$_rvd_name" 2>/dev/null || true)
        if [ -z "$_rvd_entry" ] || [ ! -d "$_rvd_entry" ]; then
            RES_MISSING="$RES_MISSING $_rvd_name"
        fi
    done
    RES_MISSING=$(oxr_trim "$RES_MISSING")
    [ -z "$RES_MISSING" ]
}

resources_validate_target() {
    # Validate the destination.  The engine's virtual filesystem is
    # case-sensitive on Linux, so the top-level names must be lowercase.
    RES_MISSING=''
    RES_UPPERCASE=''
    _rvt_root=$1
    if [ ! -d "$_rvt_root" ]; then
        RES_MISSING=$REQUIRED_DIRS
        return 1
    fi
    for _rvt_name in $REQUIRED_DIRS; do
        if [ ! -d "$_rvt_root/$_rvt_name" ]; then
            RES_MISSING="$RES_MISSING $_rvt_name"
            if resources_find_ci_entry "$_rvt_root" "$_rvt_name" >/dev/null 2>&1; then
                RES_UPPERCASE="$RES_UPPERCASE $_rvt_name"
            fi
        fi
    done
    RES_MISSING=$(oxr_trim "$RES_MISSING")
    RES_UPPERCASE=$(oxr_trim "$RES_UPPERCASE")
    [ -z "$RES_MISSING" ]
}

resources_has_db_archives() {
    _rhd_dir=$1
    [ -d "$_rhd_dir" ] || return 1
    for _rhd_file in "$_rhd_dir"/*.db "$_rhd_dir"/*.DB; do
        [ -f "$_rhd_file" ] && return 0
    done
    return 1
}

resources_language_dirs() {
    _rld_dir=$1
    [ -d "$_rld_dir" ] || return 1
    for _rld_sub in "$_rld_dir"/*; do
        [ -d "$_rld_sub" ] || continue
        if resources_has_db_archives "$_rld_sub"; then
            printf '%s\n' "${_rld_sub##*/}"
        fi
    done
}

resources_find_language_case() {
    _rfl_dir=$1
    _rfl_want=$2
    [ -d "$_rfl_dir" ] || return 1
    _rfl_want_lower=$(printf '%s' "$_rfl_want" | tr '[:upper:]' '[:lower:]')
    for _rfl_sub in "$_rfl_dir"/*; do
        [ -d "$_rfl_sub" ] || continue
        _rfl_base=${_rfl_sub##*/}
        _rfl_lower=$(printf '%s' "$_rfl_base" | tr '[:upper:]' '[:lower:]')
        if [ "$_rfl_lower" = "$_rfl_want_lower" ]; then
            printf '%s\n' "$_rfl_sub"
            return 0
        fi
    done
    return 1
}

resources_language_candidates() {
    # Language directory names used by retail/GOG releases (En, Ru, Ge, ...)
    # and by other repacks (eng, russian, ...).
    case "$1" in
        en) printf '%s\n' en eng english ;;
        ru) printf '%s\n' ru rus russian ;;
        de) printf '%s\n' de ge ger german deutsch ;;
        fr) printf '%s\n' fr fra fre french francais ;;
        it) printf '%s\n' it ita italian italiano ;;
        es) printf '%s\n' es spa spanish espanol ;;
        pl) printf '%s\n' pl pol polish polski ;;
        *) printf '%s\n' "$1" ;;
    esac
}

resources_pick_language() {
    # Pick a localization language subdirectory for GOG-style layouts where
    # localization/En/*.db must become localization/*.db.
    _rpl_loc=$1
    if [ -n "${PREFERRED_LANGUAGE:-}" ]; then
        _rpl_pref=$(printf '%s' "$PREFERRED_LANGUAGE" | tr '[:upper:]' '[:lower:]')
        while IFS= read -r _rpl_try; do
            [ -n "$_rpl_try" ] || continue
            _rpl_found=$(resources_find_language_case "$_rpl_loc" "$_rpl_try") || true
            if [ -n "$_rpl_found" ] && resources_has_db_archives "$_rpl_found"; then
                printf '%s\n' "$_rpl_found"
                return 0
            fi
        done <<EOF
$(resources_language_candidates "$_rpl_pref")
EOF
        oxr_error "Запрошенный язык '${PREFERRED_LANGUAGE}' не найден в $_rpl_loc."
        return 1
    fi

    while IFS= read -r _rpl_try; do
        [ -n "$_rpl_try" ] || continue
        _rpl_found=$(resources_find_language_case "$_rpl_loc" "$_rpl_try") || true
        if [ -n "$_rpl_found" ] && resources_has_db_archives "$_rpl_found"; then
            printf '%s\n' "$_rpl_found"
            return 0
        fi
    done <<EOF
en
eng
english
ru
rus
russian
EOF
    for _rpl_sub in "$_rpl_loc"/*; do
        [ -d "$_rpl_sub" ] || continue
        if resources_has_db_archives "$_rpl_sub"; then
            printf '%s\n' "$_rpl_sub"
            return 0
        fi
    done
    return 1
}

resources_target_language_dir() {
    # When a managed localization/ already contains .db files, find the
    # language directory they came from so a rerun only fills missing files
    # instead of mixing languages.
    _rtl_src=$1
    _rtl_dst=$2
    [ -d "$_rtl_src" ] && [ -d "$_rtl_dst" ] || return 1
    for _rtl_sub in "$_rtl_src"/*; do
        [ -d "$_rtl_sub" ] || continue
        for _rtl_file in "$_rtl_sub"/*.db "$_rtl_sub"/*.DB; do
            [ -f "$_rtl_file" ] || continue
            _rtl_base=$(printf '%s' "${_rtl_file##*/}" | tr '[:upper:]' '[:lower:]')
            if [ -e "$_rtl_dst/$_rtl_base" ]; then
                printf '%s\n' "$_rtl_sub"
                return 0
            fi
        done
    done
    return 1
}

resources_steam_roots() {
    for _rsr_root in \
        "$HOME/.steam/steam" \
        "$HOME/.local/share/Steam" \
        "$HOME/.var/app/com.valvesoftware.Steam/data/Steam" \
        "$HOME/.var/app/com.valvesoftware.Steam/.local/share/Steam" \
        "$HOME/snap/steam/common/.local/share/Steam"
    do
        [ -d "$_rsr_root/steamapps" ] && printf '%s\n' "$_rsr_root"
    done
}

resources_game_names() {
    # Print one game directory name per line.  $1 is "steam" or "gog".
    case "$1" in
        steam) _rgn_names=$GAME_STEAM_NAMES ;;
        gog) _rgn_names=$GAME_GOG_NAMES ;;
        *) return 1 ;;
    esac
    printf '%s\n' "$_rgn_names" | tr '|' '\n'
}

resources_steam_common_dirs() {
    _rsc_seen=''
    while IFS= read -r _rsc_root; do
        [ -n "$_rsc_root" ] || continue
        _rsc_common="$_rsc_root/steamapps/common"
        if [ -d "$_rsc_common" ]; then
            case "$_rsc_seen" in
                *"|$_rsc_common|"*) ;;
                *) _rsc_seen="$_rsc_seen|$_rsc_common|"; printf '%s\n' "$_rsc_common" ;;
            esac
        fi
        for _rsc_vdf in "$_rsc_root/steamapps/libraryfolders.vdf" "$_rsc_root/config/libraryfolders.vdf"; do
            [ -f "$_rsc_vdf" ] || continue
            while IFS= read -r _rsc_lib; do
                [ -n "$_rsc_lib" ] || continue
                _rsc_lib=$(printf '%s' "$_rsc_lib" | sed 's/\\\\/\//g')
                _rsc_common="$_rsc_lib/steamapps/common"
                if [ -d "$_rsc_common" ]; then
                    case "$_rsc_seen" in
                        *"|$_rsc_common|"*) ;;
                        *) _rsc_seen="$_rsc_seen|$_rsc_common|"; printf '%s\n' "$_rsc_common" ;;
                    esac
                fi
            done <<RSC_LIBS
$(awk -F'"' '/"path"/ { print $4 }' "$_rsc_vdf" 2>/dev/null || true)
RSC_LIBS
        done
    done <<RSC_ROOTS
$(resources_steam_roots)
RSC_ROOTS
}

resources_mount_roots() {
    _rmr_seen=''
    for _rmr_parent in "/media/${USER:-$(id -un 2>/dev/null)}" "/run/media/${USER:-$(id -un 2>/dev/null)}" /mnt; do
        [ -d "$_rmr_parent" ] || continue
        for _rmr_dir in "$_rmr_parent"/*; do
            [ -d "$_rmr_dir" ] || continue
            case "$_rmr_seen" in
                *"|$_rmr_dir|"*) continue ;;
            esac
            _rmr_seen="$_rmr_seen|$_rmr_dir|"
            printf '%s\n' "$_rmr_dir"
        done
    done
}

resources_candidate_paths() {
    # Emit every plausible licensed-copy location, most likely first.
    while IFS= read -r _rcp_name; do
        [ -n "$_rcp_name" ] || continue
        for _rcp_root in "$HOME/.steam/steam/steamapps/common" \
                          "$HOME/.local/share/Steam/steamapps/common" \
                          "$HOME/.var/app/com.valvesoftware.Steam/data/Steam/steamapps/common"; do
            [ -d "$_rcp_root/$_rcp_name" ] && printf '%s\n' "$_rcp_root/$_rcp_name"
        done
    done <<RCP_STEAM
$(resources_game_names steam)
RCP_STEAM

    while IFS= read -r _rcp_common; do
        [ -n "$_rcp_common" ] || continue
        while IFS= read -r _rcp_name; do
            [ -n "$_rcp_name" ] || continue
            [ -d "$_rcp_common/$_rcp_name" ] && printf '%s\n' "$_rcp_common/$_rcp_name"
        done <<RCP_NAMES
$(resources_game_names steam)
RCP_NAMES
    done <<RCP_COMMONS
$(resources_steam_common_dirs)
RCP_COMMONS

    while IFS= read -r _rcp_name; do
        [ -n "$_rcp_name" ] || continue
        for _rcp_root in "$HOME/GOG Games" "$HOME/Games" "$HOME/.local/share/GOG Games" \
                          "$HOME/.wine/drive_c/GOG Games" \
                          "$HOME/.wine/drive_c/Program Files (x86)/GOG Galaxy/Games" \
                          "$HOME/.wine/drive_c/Program Files/GOG.com"; do
            [ -d "$_rcp_root/$_rcp_name" ] && printf '%s\n' "$_rcp_root/$_rcp_name"
        done
    done <<RCP_GOG
$(resources_game_names gog)
RCP_GOG

    while IFS= read -r _rcp_mount; do
        [ -n "$_rcp_mount" ] || continue
        for _rcp_sub in "$_rcp_mount" "$_rcp_mount/Games" "$_rcp_mount/SteamLibrary/steamapps/common"; do
            [ -d "$_rcp_sub" ] || continue
            while IFS= read -r _rcp_name; do
                [ -n "$_rcp_name" ] || continue
                [ -d "$_rcp_sub/$_rcp_name" ] && printf '%s\n' "$_rcp_sub/$_rcp_name"
            done <<RCP_MOUNT_NAMES
$(resources_game_names gog)
$(resources_game_names steam)
RCP_MOUNT_NAMES
        done
    done <<RCP_MOUNTS
$(resources_mount_roots)
RCP_MOUNTS
}

resources_path_is_other_game() {
    # Reject a recursively found root that clearly belongs to the other game.
    # Exact candidate names already identify the game; this guard is needed for
    # generic folders such as "game/" inside a "Clear Sky" anthology.
    _rpio_path=$(printf '%s' "$1" | tr '[:upper:]' '[:lower:]')
    [ -n "${GAME_SEARCH_EXCLUDE:-}" ] || return 1
    while IFS= read -r _rpio_pattern; do
        [ -n "$_rpio_pattern" ] || continue
        case "$_rpio_path" in
            *"$_rpio_pattern"*) return 0 ;;
        esac
    done <<EOF
$(printf '%s\n' "$GAME_SEARCH_EXCLUDE" | tr '|' '\n')
EOF
    return 1
}

resources_search_tree() {
    # Find game roots by structure, not by exact directory name.  This handles
    # version suffixes ("... v1.6.02") and GOG/anthology layouts where the
    # actual root is nested (".../Clear Sky/game").
    _rst_root=$1
    [ -d "$_rst_root" ] || return 1
    find "$_rst_root" -maxdepth "${RES_SEARCH_DEPTH:-5}" -type d -iname levels -print 2>/dev/null |
    while IFS= read -r _rst_levels; do
        _rst_game=${_rst_levels%/*}
        [ -n "$_rst_game" ] || continue
        resources_path_is_other_game "$_rst_game" && continue
        if resources_validate_dir "$_rst_game" >/dev/null 2>&1; then
            printf '%s\n' "$_rst_game"
        fi
    done
}

resources_search_roots() {
    _rsro_seen=''
    for _rsro_root in \
        "$HOME/Downloads" \
        "$HOME/Desktop" \
        "$HOME/Documents" \
        "$HOME/GOG Games" \
        "$HOME/Games" \
        "$HOME/.local/share/GOG Games" \
        "$HOME/.wine/drive_c/GOG Games" \
        "$HOME/.wine/drive_c/Program Files (x86)/GOG Galaxy/Games" \
        "$HOME/.wine/drive_c/Program Files/GOG.com"
    do
        [ -d "$_rsro_root" ] || continue
        _rsro_real=$(oxr_real_path "$_rsro_root" 2>/dev/null || printf '%s' "$_rsro_root")
        case "$_rsro_seen" in
            *"|$_rsro_real|"*) continue ;;
        esac
        _rsro_seen="$_rsro_seen|$_rsro_real|"
        printf '%s\n' "$_rsro_root"
    done

    while IFS= read -r _rsro_root; do
        [ -n "$_rsro_root" ] || continue
        _rsro_real=$(oxr_real_path "$_rsro_root" 2>/dev/null || printf '%s' "$_rsro_root")
        case "$_rsro_seen" in
            *"|$_rsro_real|"*) continue ;;
        esac
        _rsro_seen="$_rsro_seen|$_rsro_real|"
        printf '%s\n' "$_rsro_root"
    done <<EOF
$(resources_steam_common_dirs)
EOF

    while IFS= read -r _rsro_root; do
        [ -n "$_rsro_root" ] || continue
        _rsro_real=$(oxr_real_path "$_rsro_root" 2>/dev/null || printf '%s' "$_rsro_root")
        case "$_rsro_seen" in
            *"|$_rsro_real|"*) continue ;;
        esac
        _rsro_seen="$_rsro_seen|$_rsro_real|"
        printf '%s\n' "$_rsro_root"
    done <<EOF
$(resources_mount_roots)
EOF
}

resources_search_candidate_paths() {
    while IFS= read -r _rscp_root; do
        [ -n "$_rscp_root" ] || continue
        resources_search_tree "$_rscp_root"
    done <<EOF
$(resources_search_roots)
EOF
}

resources_discover() {
    # Prints unique valid source roots.  Returns 1 when nothing was found.
    _rdis_found=0
    _rdis_seen=''
    _rdis_list=''
    [ -n "${RES_SOURCE_OVERRIDE:-}" ] && _rdis_list="${RES_SOURCE_OVERRIDE}
"
    _rdis_list="$_rdis_list$(resources_candidate_paths)"
    _rdis_list="$_rdis_list
$HOME/Downloads/GSC Game World/$GAME_DIR
$HOME/Downloads/$GAME_DIR
$HOME/.local/share/GSC Game World/$GAME_DIR
$(resources_target_root)
$(resources_search_candidate_paths)"

    while IFS= read -r _rdis_path; do
        [ -n "$_rdis_path" ] || continue
        [ -d "$_rdis_path" ] || continue
        _rdis_path=$(oxr_real_path "$_rdis_path" 2>/dev/null || printf '%s' "$_rdis_path")
        case "$_rdis_seen" in
            *"|$_rdis_path|"*) continue ;;
        esac
        _rdis_seen="$_rdis_seen|$_rdis_path|"
        if resources_validate_dir "$_rdis_path" >/dev/null 2>&1; then
            printf '%s\n' "$_rdis_path"
            _rdis_found=1
        fi
    done <<EOF
$_rdis_list
EOF
    [ "$_rdis_found" = "1" ]
}

resources_record_link() {
    # Remember a correct symlink that already existed, so a later --uninstall
    # can still remove it after state was lost (for example after an
    # interrupted run or manual state cleanup).
    _rrl_dst=$1
    _rrl_src=$2
    if ! state_has resource_link "$_rrl_dst"; then
        state_add resource_link "$_rrl_dst"
        state_add resource_link_src "$_rrl_dst	$_rrl_src"
    fi
}

resources_install_one() {
    # $1 source, $2 destination, $3 label
    _rio_src=$1
    _rio_dst=$2
    _rio_label=$3

    if [ -L "$_rio_dst" ]; then
        if oxr_same_path "$_rio_dst" "$_rio_src"; then
            oxr_debug "$_rio_label: ссылка уже корректна: $_rio_dst"
            resources_record_link "$_rio_dst" "$_rio_src"
            return 0
        fi
        if [ ! -e "$_rio_dst" ] && { state_has resource_link "$_rio_dst" || [ "${REPLACE_LINKS:-0}" = "1" ]; }; then
            oxr_info "$_rio_label: заменяю повреждённую управляемую ссылку $_rio_dst"
            oxr_remove_file "$_rio_dst" || return 1
        elif [ "${REPLACE_LINKS:-0}" = "1" ]; then
            oxr_info "$_rio_label: заменяю управляемую ссылку $_rio_dst"
            oxr_remove_file "$_rio_dst" || return 1
        else
            oxr_warn "$_rio_label: $_rio_dst уже является ссылкой на другой каталог. Оставляю без изменений."
            oxr_warn "  Текущая цель: $(readlink -- "$_rio_dst" 2>/dev/null || printf '?')"
            oxr_warn "  Чтобы заменить её, удалите ссылку вручную и запустите установщик снова."
            return 2
        fi
    elif [ -d "$_rio_dst" ]; then
        _rio_count=$(oxr_count_files "$_rio_dst")
        if [ "$_rio_count" -gt 0 ]; then
            oxr_debug "$_rio_label: существующий каталог сохранён: $_rio_dst ($_rio_count файлов)"
            return 0
        fi
        oxr_warn "$_rio_label: $_rio_dst существует, но пуст. Не перезаписываю пользовательский каталог."
        return 2
    elif [ -e "$_rio_dst" ]; then
        oxr_warn "$_rio_label: $_rio_dst существует и не является каталогом или ссылкой."
        return 2
    fi

    if [ "${RES_MODE:-symlink}" = "copy" ]; then
        resources_copy_one "$_rio_src" "$_rio_dst" "$_rio_label"
        return $?
    fi

    oxr_create_symlink "$_rio_src" "$_rio_dst"
    _rio_rc=$?
    case "$_rio_rc" in
        0)
            oxr_ok "$_rio_label: $_rio_dst -> $_rio_src"
            state_add resource_link "$_rio_dst"
            state_add resource_link_src "$_rio_dst	$_rio_src"
            return 0
            ;;
        1)
            oxr_warn "$_rio_label: не удалось создать ссылку, путь уже занят."
            return 2
            ;;
        *)
            oxr_warn "$_rio_label: файловая система не поддерживает симлинки."
            if [ "${AUTO_COPY_ON_LINK_FAIL:-1}" = "1" ] || oxr_confirm "Скопировать каталог вместо ссылки?" yes; then
                resources_copy_one "$_rio_src" "$_rio_dst" "$_rio_label"
                return $?
            fi
            oxr_error "$_rio_label: скопируйте данные вручную."
            return 1
            ;;
    esac
}

resources_copy_one() {
    _rco_src=$1
    _rco_dst=$2
    _rco_label=$3
    if [ -e "$_rco_dst" ] || [ -L "$_rco_dst" ]; then
        oxr_warn "$_rco_label: $_rco_dst уже существует; копирование не выполняется."
        return 2
    fi
    if [ "${DRY_RUN:-0}" = "1" ]; then
        printf '%s[dry-run]%s cp -R -- %s %s\n' "$C_CYAN" "$C_RESET" \
            "$(oxr_quote_arg "$_rco_src")" "$(oxr_quote_arg "$_rco_dst")"
        return 0
    fi
    _rco_stage="$_rco_dst.oxr-tmp.$$"
    if [ -e "$_rco_stage" ] || [ -L "$_rco_stage" ]; then
        oxr_error "$_rco_label: временный путь уже существует: $_rco_stage"
        return "$EX_CONFLICT"
    fi
    if ! cp -R -- "$_rco_src" "$_rco_stage"; then
        oxr_error "$_rco_label: не удалось скопировать $_rco_src"
        if [ -e "$_rco_stage" ]; then
            rm -rf -- "$_rco_stage" 2>/dev/null || true
        fi
        return 1
    fi
    if ! mv -- "$_rco_stage" "$_rco_dst"; then
        oxr_error "$_rco_label: не удалось переименовать $_rco_stage в $_rco_dst"
        rm -rf -- "$_rco_stage" 2>/dev/null || true
        return 1
    fi
    oxr_ok "$_rco_label: скопировано в $_rco_dst"
    # Deliberately do not record a copy for uninstall: it is licensed game
    # data and deleting it would be destructive.
    return 0
}

resources_dir_has_entries() {
    _rdhe_dir=$1
    [ -d "$_rdhe_dir" ] || return 1
    for _rdhe_entry in "$_rdhe_dir"/*; do
        if [ -e "$_rdhe_entry" ] || [ -L "$_rdhe_entry" ]; then
            return 0
        fi
    done
    return 1
}

resources_copy_file() {
    _rcf_src=$1
    _rcf_dst=$2
    _rcf_label=$3
    if [ -e "$_rcf_dst" ] || [ -L "$_rcf_dst" ]; then
        return 2
    fi
    if [ "${DRY_RUN:-0}" = "1" ]; then
        printf '%s[dry-run]%s cp -- %s %s\n' "$C_CYAN" "$C_RESET" \
            "$(oxr_quote_arg "$_rcf_src")" "$(oxr_quote_arg "$_rcf_dst")"
        return 0
    fi
    oxr_mkdir_p "$(oxr_dirname "$_rcf_dst")" || return 1
    _rcf_stage="$_rcf_dst.oxr-tmp.$$"
    if cp -f -- "$_rcf_src" "$_rcf_stage" && mv -f -- "$_rcf_stage" "$_rcf_dst"; then
        oxr_ok "$_rcf_label: скопирован $(oxr_basename "$_rcf_dst")"
        return 0
    fi
    rm -f -- "$_rcf_stage" 2>/dev/null || true
    return 1
}

resources_install_file() {
    # Link/copy one file.  Existing regular files are preserved.
    _rifile_src=$1
    _rifile_dst=$2
    _rifile_label=$3

    if [ -L "$_rifile_dst" ]; then
        if oxr_same_path "$_rifile_dst" "$_rifile_src"; then
            resources_record_link "$_rifile_dst" "$_rifile_src"
            return 0
        fi
        if [ "${REPLACE_LINKS:-0}" = "1" ]; then
            oxr_info "$_rifile_label: заменяю ссылку $_rifile_dst на $_rifile_src"
            oxr_remove_file "$_rifile_dst" || return 1
        elif [ ! -e "$_rifile_dst" ] && state_has resource_link "$_rifile_dst"; then
            oxr_remove_file "$_rifile_dst" || return 1
        else
            oxr_warn "$_rifile_label: $_rifile_dst уже указывает в другое место; оставляю."
            oxr_warn "  Чтобы заменить её, удалите ссылку вручную и запустите установщик снова."
            return 2
        fi
    elif [ -e "$_rifile_dst" ]; then
        oxr_debug "$_rifile_label: существующий файл сохранён: $_rifile_dst"
        return 2
    fi

    if [ "${RES_MODE:-symlink}" = "copy" ]; then
        resources_copy_file "$_rifile_src" "$_rifile_dst" "$_rifile_label"
        return $?
    fi

    oxr_mkdir_p "$(oxr_dirname "$_rifile_dst")" || return 1
    if oxr_create_symlink "$_rifile_src" "$_rifile_dst"; then
        state_add resource_link "$_rifile_dst"
        state_add resource_link_src "$_rifile_dst	$_rifile_src"
        return 0
    fi
    oxr_warn "$_rifile_label: не удалось создать ссылку на $_rifile_src"
    if [ "${AUTO_COPY_ON_LINK_FAIL:-1}" = "1" ] || oxr_confirm "Скопировать файл вместо ссылки?" yes; then
        resources_copy_file "$_rifile_src" "$_rifile_dst" "$_rifile_label"
        return $?
    fi
    return 1
}

resources_fill_localization() {
    _rfl_lang=$1
    _rfl_dst=$2
    _rfl_added=0
    _rfl_present=0
    _rfl_failed=0

    for _rfl_file in "$_rfl_lang"/*; do
        [ -f "$_rfl_file" ] || continue
        _rfl_base=$(printf '%s' "${_rfl_file##*/}" | tr '[:upper:]' '[:lower:]')
        _rfl_target="$_rfl_dst/$_rfl_base"
        resources_install_file "$_rfl_file" "$_rfl_target" "localization"
        case $? in
            0) _rfl_added=$((_rfl_added + 1)) ;;
            2) _rfl_present=$((_rfl_present + 1)) ;;
            *) _rfl_failed=1 ;;
        esac
    done

    oxr_debug "localization: добавлено $_rfl_added, уже было $_rfl_present"
    [ "$_rfl_failed" = "0" ] || return 1
    if [ "${DRY_RUN:-0}" = "1" ]; then
        # The destination was not created; success means "would be added".
        [ $((_rfl_added + _rfl_present)) -gt 0 ]
        return
    fi
    resources_has_db_archives "$_rfl_dst"
}

resources_record_existing_localization() {
    # State can be lost after an interrupted run or manual cleanup.  Record
    # .db links that point back into the selected source so a later uninstall
    # can still remove exactly those links (regular user files are never
    # recorded).
    _rel_src=$(oxr_real_path "$1" 2>/dev/null || printf '%s' "$1")
    _rel_dst=$2
    [ -d "$_rel_dst" ] || return 0
    for _rel_file in "$_rel_dst"/*.db; do
        [ -L "$_rel_file" ] || continue
        _rel_target=$(oxr_real_path "$_rel_file" 2>/dev/null || true)
        case "$_rel_target" in
            "$_rel_src"/*) resources_record_link "$_rel_file" "$_rel_target" ;;
        esac
    done
    return 0
}

resources_install_localization() {
    _ril_src=$1
    _ril_dst=$2
    _ril_managed=0
    _ril_same=0
    oxr_same_path "$_ril_src" "$_ril_dst" && _ril_same=1
    if state_has resource_dir "$_ril_dst" || state_has resource_link "$_ril_dst"; then
        _ril_managed=1
    fi

    if [ -L "$_ril_dst" ]; then
        if [ -d "$_ril_dst" ]; then
            if ! resources_has_db_archives "$_ril_dst"; then
                oxr_warn "localization: $_ril_dst указывает на каталог без .db-архивов; не трогаю."
                return 2
            fi
            if [ "$_ril_managed" = "1" ]; then
                resources_install_one "$_ril_src" "$_ril_dst" "localization"
                return $?
            fi
            oxr_debug "localization: используется существующая ссылка $_ril_dst"
            resources_record_link "$_ril_dst" "$_ril_src"
            return 0
        fi
        # Broken or foreign symlink: resources_install_one decides safely.
        resources_install_one "$_ril_src" "$_ril_dst" "localization"
        return $?
    fi

    if [ -d "$_ril_dst" ]; then
        if ! resources_has_db_archives "$_ril_dst"; then
            # A GOG-style localization/En layout must be flattened into
            # localization/*.db.  When source and destination are the same
            # directory this is still safe: only new symlinks are added.
            if [ "$_ril_same" != "1" ] && [ "$_ril_managed" != "1" ]; then
                oxr_warn "localization: $_ril_dst уже существует без .db-архивов; не трогаю."
                return 2
            fi
        elif [ "$_ril_managed" != "1" ]; then
            if [ "$_ril_same" != "1" ]; then
                oxr_debug "localization: существующий пользовательский каталог сохранён: $_ril_dst"
                resources_record_existing_localization "$_ril_src" "$_ril_dst"
            fi
            return 0
        fi

        if resources_has_db_archives "$_ril_src"; then
            _ril_lang=$_ril_src
        else
            _ril_lang=$(resources_target_language_dir "$_ril_src" "$_ril_dst") || true
            if [ -z "$_ril_lang" ]; then
                if resources_has_db_archives "$_ril_dst"; then
                    oxr_debug "localization: не удалось определить язык уже подключённых архивов; оставляю как есть."
                    return 0
                fi
                _ril_lang=$(resources_pick_language "$_ril_src") || {
                    oxr_error "localization: не найден каталог языка с .db-архивами в $_ril_src"
                    return 1
                }
            fi
        fi
    else
        if resources_has_db_archives "$_ril_src"; then
            resources_install_one "$_ril_src" "$_ril_dst" "localization"
            return $?
        fi
        _ril_lang=$(resources_pick_language "$_ril_src") || {
            oxr_error "localization: не найден каталог языка с .db-архивами в $_ril_src"
            return 1
        }
        oxr_info "localization: выбран язык $(oxr_basename "$_ril_lang")"
        oxr_mkdir_p "$_ril_dst" || return 1
        state_add resource_dir "$_ril_dst"
    fi

    if ! resources_fill_localization "$_ril_lang" "$_ril_dst"; then
        oxr_error "localization: не удалось подключить .db-архивы из $_ril_lang."
        return 1
    fi
    oxr_ok "localization: архивы подключены в $_ril_dst"
    return 0
}

resources_install_fsgame() {
    _rif_target=$1
    _rif_data=$2
    _rif_source=${3:-}

    _rif_file=''
    if [ -n "$_rif_data" ] && [ -r "$_rif_data/fsgame.ltx" ]; then
        _rif_file="$_rif_data/fsgame.ltx"
    elif [ -n "$_rif_source" ] && [ -r "$_rif_source/fsgame.ltx" ]; then
        _rif_file="$_rif_source/fsgame.ltx"
    fi

    if [ -z "$_rif_file" ]; then
        if [ "${ENGINE_REBOOT_REQUIRED:-0}" = "1" ]; then
            oxr_info "fsgame.ltx появится после перезагрузки вместе с пакетом движка."
            return 0
        fi
        if [ -n "$_rif_data" ]; then
            oxr_error "fsgame.ltx не найден в каталоге данных движка ($_rif_data); проверьте установку движка."
        else
            oxr_error "fsgame.ltx не найден: каталог данных движка не определён, игра не запустится."
        fi
        return 1
    fi

    _rif_dst="$_rif_target/fsgame.ltx"
    _rif_need_link=0
    if [ -L "$_rif_dst" ]; then
        if oxr_same_path "$_rif_dst" "$_rif_file"; then
            oxr_debug "fsgame: ссылка уже корректна."
            state_has fsgame_link "$_rif_dst" || state_add fsgame_link "$_rif_dst"
        elif [ ! -e "$_rif_dst" ] && state_has fsgame_link "$_rif_dst"; then
            oxr_info "fsgame: заменяю повреждённую ссылку $_rif_dst"
            oxr_remove_file "$_rif_dst" || return 1
            _rif_need_link=1
        else
            oxr_error "fsgame: $_rif_dst уже указывает на другой файл; игра не увидит данные движка."
            oxr_error "Удалите эту ссылку вручную и повторите setup."
            return 1
        fi
    elif [ -f "$_rif_dst" ]; then
        if grep -q "\$game_data\$" "$_rif_dst" 2>/dev/null; then
            oxr_debug "fsgame: используется существующий файл $_rif_dst"
        else
            oxr_error "fsgame: существующий $_rif_dst не похож на fsgame.ltx; не перезаписываю."
            oxr_error "Удалите его вручную и повторите setup."
            return 1
        fi
    elif [ -e "$_rif_dst" ]; then
        oxr_error "fsgame: $_rif_dst занят не файлом и не ссылкой; не трогаю."
        return 1
    else
        _rif_need_link=1
    fi
    if [ "$_rif_need_link" = "1" ]; then
        if oxr_create_symlink "$_rif_file" "$_rif_dst"; then
            oxr_ok "fsgame.ltx: ссылка на $_rif_file"
            state_add fsgame_link "$_rif_dst"
        else
            oxr_error "fsgame: не удалось создать ссылку $_rif_dst"
            return 1
        fi
    fi

    _rif_shader_src="$_rif_data/gamedata/shaders/gl"
    if [ -d "$_rif_shader_src" ]; then
        _rif_shader_dst="$_rif_target/gamedata/shaders/gl"
        _rif_shader_need=0
        if [ -L "$_rif_shader_dst" ]; then
            if oxr_same_path "$_rif_shader_dst" "$_rif_shader_src"; then
                oxr_debug "shaders: ссылка уже корректна."
                state_has shader_link "$_rif_shader_dst" || state_add shader_link "$_rif_shader_dst"
            elif [ ! -e "$_rif_shader_dst" ] && state_has shader_link "$_rif_shader_dst"; then
                oxr_info "shaders: заменяю повреждённую ссылку $_rif_shader_dst"
                oxr_remove_file "$_rif_shader_dst" || return 1
                _rif_shader_need=1
            else
                oxr_warn "shaders: $_rif_shader_dst уже указывает в другое место; оставляю."
            fi
        elif [ -d "$_rif_shader_dst" ]; then
            oxr_debug "shaders: $_rif_shader_dst уже существует."
        elif [ -e "$_rif_shader_dst" ]; then
            oxr_warn "shaders: $_rif_shader_dst занят; не трогаю."
        else
            _rif_shader_need=1
        fi
        if [ "$_rif_shader_need" = "1" ]; then
            _rif_gamedata_existed=0
            _rif_shaders_existed=0
            [ -d "$_rif_target/gamedata" ] && _rif_gamedata_existed=1
            [ -d "$_rif_target/gamedata/shaders" ] && _rif_shaders_existed=1
            oxr_mkdir_p "$_rif_target/gamedata/shaders" || return 1
            [ "$_rif_gamedata_existed" = "1" ] || state_add resource_dir "$_rif_target/gamedata"
            [ "$_rif_shaders_existed" = "1" ] || state_add resource_dir "$_rif_target/gamedata/shaders"
            if oxr_create_symlink "$_rif_shader_src" "$_rif_shader_dst"; then
                oxr_ok "shaders: подключены GL-шейдеры движка"
                state_add shader_link "$_rif_shader_dst"
            else
                oxr_error "shaders: не удалось создать ссылку $_rif_shader_dst"
                return 1
            fi
        fi
    fi
    return 0
}

resources_verify() {
    _rv_target=$1
    _rv_ok=1
    if ! resources_validate_target "$_rv_target"; then
        oxr_warn "В каталоге ресурсов отсутствуют: $RES_MISSING"
        _rv_ok=0
    fi
    if [ -d "$_rv_target/localization" ] && ! resources_has_db_archives "$_rv_target/localization"; then
        oxr_warn "localization: в $_rv_target/localization нет .db-файлов; движок не увидит локализацию."
        _rv_lang_count=$(resources_language_dirs "$_rv_target/localization" | wc -l | tr -d ' ')
        if [ "$_rv_lang_count" -gt 0 ]; then
            oxr_warn "localization: найдены только подкаталоги языков; движок ожидает .db-файлы прямо в localization/."
        fi
        _rv_ok=0
    fi
    if [ -f "$_rv_target/fsgame.ltx" ] || [ -L "$_rv_target/fsgame.ltx" ]; then
        if [ -r "$_rv_target/fsgame.ltx" ]; then
            oxr_debug "fsgame.ltx присутствует."
        else
            oxr_warn "fsgame.ltx недоступен для чтения: $_rv_target/fsgame.ltx"
            _rv_ok=0
        fi
    elif [ "${ENGINE_REBOOT_REQUIRED:-0}" = "1" ]; then
        oxr_info "fsgame.ltx появится после перезагрузки вместе с пакетом движка."
    else
        oxr_warn "fsgame.ltx отсутствует в $_rv_target; движок не запустится."
        _rv_ok=0
    fi
    for _rv_bad in $RES_UPPERCASE; do
        oxr_warn "В каталоге ресурсов есть '$_rv_bad' в неправильном регистре; нужен нижний регистр."
    done
    [ "$_rv_ok" = "1" ]
}

resources_install_all() {
    _ria_source=$1
    _ria_target=$2
    _ria_missing=''
    _ria_conflicts=0

    oxr_mkdir_p "$_ria_target" || return "$EX_PERMISSION"

    if [ -n "$_ria_source" ]; then
        if ! resources_validate_dir "$_ria_source"; then
            if [ "${ALLOW_INCOMPLETE_RESOURCES:-0}" = "1" ] && [ -d "$_ria_source" ]; then
                oxr_warn "Каталог ресурсов неполный (нет:$RES_MISSING), но разрешён режим неполных ресурсов."
            else
                oxr_error "Каталог ресурсов неполный: отсутствуют $RES_MISSING"
                oxr_error "Укажите каталог, содержащий levels, localization, mp, patches, resources."
                return "$EX_RESOURCES"
            fi
        fi
        if oxr_same_path "$_ria_source" "$_ria_target"; then
            oxr_info "Источник и каталог назначения совпадают; проверяю регистр имён."
        else
            oxr_info "Источник ресурсов: $_ria_source"
        fi
        for _ria_name in $REQUIRED_DIRS; do
            _ria_src=$(resources_find_ci_entry "$_ria_source" "$_ria_name") || {
                if [ "${ALLOW_INCOMPLETE_RESOURCES:-0}" = "1" ]; then
                    oxr_warn "$_ria_name: не найден в источнике, пропускаю."
                    continue
                fi
                _ria_missing="$_ria_missing $_ria_name"
                continue
            }
            _ria_dst="$_ria_target/$_ria_name"
            if [ -L "$_ria_dst" ] && oxr_same_path "$_ria_dst" "$_ria_src"; then
                # The link survived, but state may have been removed earlier.
                # Record it again.
                resources_record_link "$_ria_dst" "$_ria_src"
                continue
            fi
            if oxr_same_path "$_ria_src" "$_ria_dst"; then
                if [ "$_ria_name" = "localization" ] && \
                   ! resources_has_db_archives "$_ria_dst"; then
                    # Flatten GOG-style localization/En/*.db in place.
                    resources_install_localization "$_ria_src" "$_ria_dst"
                    _ria_rc=$?
                    [ "$_ria_rc" -eq 0 ] || _ria_conflicts=$((_ria_conflicts + 1))
                else
                    oxr_debug "$_ria_name: уже на месте."
                fi
                continue
            fi
            if [ "$_ria_name" = "localization" ]; then
                resources_install_localization "$_ria_src" "$_ria_dst"
                _ria_rc=$?
            else
                resources_install_one "$_ria_src" "$_ria_dst" "$_ria_name"
                _ria_rc=$?
            fi
            [ "$_ria_rc" -eq 0 ] || _ria_conflicts=$((_ria_conflicts + 1))
        done
    else
        oxr_info "Источник ресурсов не указан; проверяю уже подготовленный каталог."
    fi

    if [ -n "$_ria_missing" ]; then
        oxr_error "Не удалось подключить обязательные каталоги:$(printf '%s' "$_ria_missing" | sed 's/^/ /')"
        return "$EX_RESOURCES"
    fi

    if ! resources_install_fsgame "$_ria_target" "${ENGINE_DATA_DIR:-}" "$_ria_source"; then
        oxr_error "Не удалось подключить fsgame.ltx; игра не запустится."
        return "$EX_RESOURCES"
    fi

    if [ "$_ria_conflicts" -gt 0 ]; then
        oxr_error "При подключении ресурсов есть конфликты: $_ria_conflicts."
        oxr_error "Устраните предупреждения выше и повторите setup."
        return "$EX_RESOURCES"
    fi

    if [ "${DRY_RUN:-0}" = "1" ]; then
        state_set resource_root "$_ria_target"
        state_set resource_source "$_ria_source"
        state_set resource_mode "${RES_MODE:-symlink}"
        return 0
    fi

    if ! resources_verify "$_ria_target"; then
        if [ "${ALLOW_INCOMPLETE_RESOURCES:-0}" = "1" ]; then
            oxr_warn "Ресурсы неполные, но разрешён режим неполных ресурсов."
        else
            oxr_error "Каталог ресурсов ещё не готов. Игра не запустится, пока не хватает обязательных каталогов."
            return "$EX_RESOURCES"
        fi
    fi

    state_set resource_root "$_ria_target"
    state_set resource_source "$_ria_source"
    state_set resource_mode "${RES_MODE:-symlink}"
    return 0
}

resources_saves_path() {
    printf '%s/_appdata_/savedgames\n' "$(resources_target_root)"
}

resources_user_config_path() {
    printf '%s/_appdata_/user.ltx\n' "$(resources_target_root)"
}

resources_show_state() {
    _rss_target=$(resources_target_root)
    printf 'Игра         : %s\n' "$GAME_TITLE"
    printf 'Ресурсы      : %s\n' "$_rss_target"
    printf 'Сохранения   : %s\n' "$_rss_target/_appdata_/savedgames"
    printf 'Конфиг игры  : %s\n' "$_rss_target/_appdata_/user.ltx"
    if [ -d "$_rss_target" ]; then
        if resources_validate_target "$_rss_target"; then
            printf 'Состояние    : готово\n'
        else
            printf 'Состояние    : не хватает:%s\n' "$RES_MISSING"
        fi
        _rss_saves=$(oxr_count_files "$_rss_target/_appdata_/savedgames")
        printf 'Файлов saved : %s\n' "$_rss_saves"
    else
        printf 'Состояние    : каталог ещё не создан\n'
    fi
}

resources_cleanup_records() {
    # resources_cleanup_records KEY ROOT
    _rcr_key=$1
    _rcr_root=$2
    [ -n "${OXR_TMP_DIR:-}" ] || oxr_tmp_init
    _rcr_file="$OXR_TMP_DIR/cleanup.$_rcr_key.$$"
    # Process deepest paths first: a parent directory can only become empty
    # after its children have been removed.  State files store plain paths;
    # tabs are not valid in the supported XDG locations.
    state_get_all "$_rcr_key" 2>/dev/null | \
        awk '{ line = $0; n = gsub("/", "/", line); printf "%06d\t%s\n", 999999 - n, $0 }' | \
        sort -n | cut -f2- > "$_rcr_file" || true
    while IFS= read -r _rcr_path; do
        [ -n "$_rcr_path" ] || continue
        if ! oxr_path_under "$_rcr_path" "$_rcr_root" 0; then
            oxr_warn "Пропускаю запись вне каталога ресурсов: $_rcr_path"
            continue
        fi
        if [ "$_rcr_key" = "resource_dir" ]; then
            if [ -d "$_rcr_path" ] && [ ! -L "$_rcr_path" ]; then
                oxr_rmdir_if_empty "$_rcr_path" || _rcl_failed=1
            fi
        elif [ -L "$_rcr_path" ]; then
            if ! oxr_remove_file "$_rcr_path"; then
                _rcl_failed=1
                # Keep the record so a retry can remove the link.
                continue
            fi
        elif [ -e "$_rcr_path" ]; then
            oxr_warn "Не удаляю реальный объект (не ссылку): $_rcr_path"
        fi
        state_del_value "$_rcr_key" "$_rcr_path" || _rcl_failed=1
    done < "$_rcr_file"
    rm -f -- "$_rcr_file" 2>/dev/null || true
}

resources_cleanup_engine_links() {
    # Remove only artifacts that came from the engine (fsgame.ltx, GL shaders
    # and the gamedata directories created for them).  Used when the engine is
    # uninstalled but the user asked to keep the game resource links.
    _rcel_root=${1:-}
    if [ -z "$_rcel_root" ]; then
        _rcel_root=$(state_get resource_root '')
    fi
    [ -n "$_rcel_root" ] || return 0
    _rcl_failed=0
    resources_cleanup_records fsgame_link "$_rcel_root"
    resources_cleanup_records shader_link "$_rcel_root"
    resources_cleanup_records resource_dir "$_rcel_root"
    # Parent directories of the shader link may be left empty even when they
    # predate this installation and were therefore not recorded in state.
    oxr_rmdir_if_empty "$_rcel_root/gamedata/shaders"
    oxr_rmdir_if_empty "$_rcel_root/gamedata"
    return "$_rcl_failed"
}

resources_cleanup_links() {
    _rcl_root=${1:-}
    _rcl_failed=0
    if [ -z "$_rcl_root" ]; then
        _rcl_root=$(state_get resource_root '')
    fi
    if [ -z "$_rcl_root" ]; then
        oxr_warn "Не знаю каталог ресурсов; ссылки не удаляю."
        return 1
    fi

    resources_cleanup_records resource_link "$_rcl_root"
    resources_cleanup_records fsgame_link "$_rcl_root"
    resources_cleanup_records shader_link "$_rcl_root"
    # Only empty directories created by us are removed.  _appdata_ is never
    # recorded here, so saves and user.ltx are always preserved.
    resources_cleanup_records resource_dir "$_rcl_root"
    # shader_link's parents may be unrecorded after state loss; rmdir only
    # succeeds when they are empty.
    oxr_rmdir_if_empty "$_rcl_root/gamedata/shaders"
    oxr_rmdir_if_empty "$_rcl_root/gamedata"
    return "$_rcl_failed"
}
