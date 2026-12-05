#!/bin/bash
# -*- ENCODING: UTF-8 -*-

# Capa GUI (Paso 1): primitivas YAD en gui/common.sh.
# Los wrappers msg/msg_2/msg_4/progress/yad_kill/check_err delegan allí
# y preservan nombre, argumentos, stdout/stderr y códigos de retorno.
if [ -n "${DS:-}" ] && [ -r "$DS/gui/common.sh" ]; then
    # shellcheck source=/dev/null
    source "$DS/gui/common.sh"
fi

function internet() {
    if curl -v www.google.com 2>&1 |grep -m1 "HTTP/1.1" >/dev/null 2>&1; then :
    else zenity --info \
    --text="$(gettext "No network connection\nPlease connect to a network, then try again.")  " & exit 1
    fi
}

function msg() {
    gui_msg "$@"
}

function msg_2() {
    gui_msg_2 "$@"
}

function msg_4() {
    gui_msg_4 "$@"
}

function progress() {
    gui_progress "$@"
}

export numer='^[0-9]+$'

function cdb () {
    db="${1}"
    ta="${3}"
    co="$(sed "s|'|''|g" <<< "${4}")"
    va="$(sed "s|'|''|g" <<< "${5}")"
    if [ $2 = 1 ]; then # read
        sqlite3 "$db" "select ${co} from ${ta};"
    elif [ $2 = 2 ]; then # insert
        sqlite3 "$db" "insert into ${ta} (${co}) values ('${va}');"
    elif [ $2 = 3 ]; then # mod
        sqlite3 "$db" "update $ta set ${co}='${va}';"
    elif [ $2 = 4 ]; then # delete
        sqlite3 "$db" "delete from ${ta} where ${co}='${va}';"
    elif [ $2 = 5 ]; then # select all
        sqlite3 "$db" "select * FROM ${ta};" |sed 's/|/\n/g'
    elif [ $2 = 6 ]; then # delet all
        sqlite3 "$db" "delete from '${ta}';"
    elif [ $2 = 7 ]; then # mod especific
        sqlite3 "$db" "pragma busy_timeout=200;\
        update '${ta}' set list='${co}' where list='${va}';"
    elif [ $2 = 8 ]; then # read especific
        sqlite3 "$db" "select list from '${ta}' where list is '${va}';"
    fi
}

function tpc_db() {
    ta="${2}"
    co="$(sed "s|'|''|g" <<< "${3:-}")"
    va="$(sed "s|'|''|g" <<< "${4:-}")"
    
    if [ $1 = 1 ]; then # read
        sqlite3 "$DC_tlt/tpc" "select ${co} from '${ta}';"
    elif [ $1 = 2 ]; then # insert
        sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=500; \
        insert into ${ta} (${co}) values ('${va}');"
    elif [ $1 = 3 ]; then # mod
        sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=300;\
        update ${ta} set ${co}='${va}';"
    elif [ $1 = 4 ]; then # delete specific
        sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=500; \
        delete from ${ta} where ${co}='${va}';"
    elif [ $1 = 5 ]; then # select all
        sqlite3 "$DC_tlt/tpc" "select * FROM '${ta}';" |tr -s '|' '\n'
    elif [ $1 = 6 ]; then # delet all
        sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=2000;\
        delete from '${ta}';"
    elif [ $1 = 7 ]; then # mod specific
        sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=500;\
        update '${ta}' set list='${co}' where list='${va}';"
    elif [ $1 = 8 ]; then # insert fast
        sqlite3 "$DC_tlt/tpc" \
        "insert into ${ta} (${co}) values ('${va}');"
    elif [ $1 = 9 ]; then # mod fast
        sqlite3 "$DC_tlt/tpc" "update ${ta} set ${co}='${va}';"
    elif [ $1 = 10 ]; then # select specific, first record
        sqlite3 "$DC_tlt/tpc" "select ${co} from '${ta}' asc limit 1;" |tr -s '|' '\n'
        
    elif [ $1 = 21 ]; then # mod Data col
        sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=500; \
        insert into ${ta} (${co}) values ('${va}');"
        
    elif [ $1 = 22 ]; then # delete Data col
        sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=500; \
        insert into ${ta} (${co}) values ('${va}');"
    fi
}

function data_insert() {
    local _trgt="${1}" _srce="${2}" _exmp="${3}" _defn="${4}" _note="${5}"
    local _wrds="${6}" _grmr="${7}" _tags="${8}" _mark="${9}" _refr="${10}"
    local _imag="${11}" _link="${12}" _cdid="${13}" _type="${14}"
    _trgt="${_trgt//\'/\'\'}"  _srce="${_srce//\'/\'\'}"
    _exmp="${_exmp//\'/\'\'}"  _defn="${_defn//\'/\'\'}"
    _note="${_note//\'/\'\'}"  _wrds="${_wrds//\'/\'\'}"
    _grmr="${_grmr//\'/\'\'}"  _tags="${_tags//\'/\'\'}"
    _mark="${_mark//\'/\'\'}"  _refr="${_refr//\'/\'\'}"
    _imag="${_imag//\'/\'\'}"  _link="${_link//\'/\'\'}"
    _cdid="${_cdid//\'/\'\'}"  _type="${_type//\'/\'\'}"
    sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=500;
    INSERT INTO Data (trgt,srce,exmp,defn,note,wrds,grmr,tags,mark,refr,imag,link,cdid,type)
    VALUES ('${_trgt}','${_srce}','${_exmp}','${_defn}','${_note}','${_wrds}','${_grmr}','${_tags}','${_mark}','${_refr}','${_imag}','${_link}','${_cdid}','${_type}');"
}

function data_update() {
    local _trgt="${1}" _srce="${2}" _exmp="${3}" _defn="${4}" _note="${5}"
    local _wrds="${6}" _grmr="${7}" _tags="${8}" _mark="${9}" _refr="${10}"
    local _imag="${11}" _link="${12}" _cdid="${13}" _type="${14}"
    # Optional 15th argument: the name that currently exists in Data before a
    # rename. The edit flow changes the data-file line before calling this
    # function, so locating the row by the new name silently updates 0 rows.
    local _old="${15:-${1}}"
    _trgt="${_trgt//\'/\'\'}"  _srce="${_srce//\'/\'\'}"
    _exmp="${_exmp//\'/\'\'}"  _defn="${_defn//\'/\'\'}"
    _note="${_note//\'/\'\'}"  _wrds="${_wrds//\'/\'\'}"
    _grmr="${_grmr//\'/\'\'}"  _tags="${_tags//\'/\'\'}"
    _mark="${_mark//\'/\'\'}"  _refr="${_refr//\'/\'\'}"
    _imag="${_imag//\'/\'\'}"  _link="${_link//\'/\'\'}"
    _cdid="${_cdid//\'/\'\'}"  _type="${_type//\'/\'\'}"
    _old="${_old//\'/\'\'}"
    sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=500;
    UPDATE Data SET trgt='${_trgt}',srce='${_srce}',exmp='${_exmp}',defn='${_defn}',
    note='${_note}',wrds='${_wrds}',grmr='${_grmr}',tags='${_tags}',
    mark='${_mark}',refr='${_refr}',imag='${_imag}',link='${_link}',
    cdid='${_cdid}',type='${_type}'
    WHERE trgt='${_old}';"
}

function data_delete() {
    local _trgt="${1}"
    _trgt="${_trgt//\'/\'\'}"
    sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=500;
    DELETE FROM Data WHERE trgt='${_trgt}';"
}

# Marca/desmarca la nota cuyo trgt se indica: conmuta el campo mark{} del
# registro en data, la tabla Data y la tabla marks (la misma lista que usan
# Play y colorize para el negrita). Compartida por el diálogo de edición
# (mngr.sh edit_item) y el visor terminal. Imprime TRUE|FALSE (nuevo estado).
function toggle_note_mark() {
    local _trgt="${1}" _cur _new _pos
    [ -n "${_trgt}" ] || return 1
    # _cur es el valor crudo del campo (puede ser vacío: mark{})
    _cur="$(grep -F -m 1 "trgt{${_trgt}}" "${DC_tlt}/data" |sed 's/}/}\n/g' \
        |grep -oP '(?<=mark{).*(?=})')"
    if [ "${_cur}" = TRUE ]; then _new=FALSE; else _new=TRUE; fi
    _pos="$(grep -Fon -m 1 "trgt{${_trgt}}" "${DC_tlt}/data" \
        |sed -n 's/^\([0-9]*\)[:].*/\1/p')"
    if [[ "${_pos}" =~ ^[0-9]+$ ]]; then
        sed -i "${_pos}s|mark{${_cur}}|mark{${_new}}|" "${DC_tlt}/data"
    fi
    if [ "${_new}" = TRUE ]; then
        grep -Fxq -- "${_trgt}" <(tpc_db 5 marks) || tpc_db 2 marks list "${_trgt}"
    else
        # la columna es 'list' (como en el insert); el llamado histórico
        # omitía la columna y no borraba nada
        tpc_db 4 marks list "${_trgt}"
    fi
    sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=500;
    UPDATE Data SET mark='${_new}' WHERE trgt='${_trgt//\'/\'\'}';" >/dev/null 2>&1
    printf '%s' "${_new}"
}

# marks sólo guarda nombres: no puede representar dos homónimas por separado.
# Data.mark conserva el estado individual; esta función deja la fila de marks
# como agregado del nombre: existe una vez si alguna fila Data con ese nombre
# está marcada, y no existe si ninguna lo está. No cambia otras notas.
note_mark_sync_name() { # $1=sqlite db $2=name
    local _db="${1}" _name="${2}" _name_sql _marked
    [ -n "${_db}" ] && [ -f "${_db}" ] || return 1
    [ -n "${_name}" ] || return 0
    [ "$(sqlite3 "${_db}" "select count(*) from sqlite_master where type='table' and name='marks';" 2>/dev/null)" = 1 ] || return 1
    _name_sql="${_name//\'/\'\'}"
    _marked="$(sqlite3 "${_db}" \
        "select count(*) from Data where trgt='${_name_sql}' and mark='TRUE';" 2>/dev/null)"
    case "${_marked}" in ''|*[!0-9]*) return 1 ;; esac
    sqlite3 "${_db}" "pragma busy_timeout=500;
        delete from marks where list='${_name_sql}';" >/dev/null 2>&1 || return 1
    if [ "${_marked}" -gt 0 ]; then
        sqlite3 "${_db}" "pragma busy_timeout=500;
            insert into marks (list) values ('${_name_sql}');" >/dev/null 2>&1 || return 1
    fi
    return 0
}

# Rebuild Learning/Learned without destroying demonstrated identities.
#
# The current schema has no persistent occurrence id. This function therefore:
# - validates existing Learning/Learned rows as name groups against Data/data;
# - keeps table and rowid untouched when the group is consistent;
# - refuses to change anything if a state row is orphan, a name group does not
#   match Data, or Data/data is inconsistent;
# - adds a state row only for a unique Data row with no previous state;
# - never touches Learned_origin, Learned_pending, Practice_evidence or marks.
#
# For one state row per name, the existing note_data_rowid resolver is still
# used. For a group of homonyms it validates the group counts (state rows vs
# Data rows) and preserves every row unchanged; it does not invent an
# occurrence mapping.
#
# Result globals:
#   REBUILD_LEARNING_RESULT  nochange|completed|ambiguous|inconsistent|error
#   REBUILD_LEARNING_MESSAGE
# Returns 0 for nochange/completed, 1 for an identity abort, 2 for SQL error.
function rebuild_learning_lists() {
    local data_file="$1"
    local db_file="$2"
    local mast="$3"
    local conf data schema entry line sid rid name did origin sql _tmp _rc _pos _text
    local _has_line=0 _additions=0
    local -A _state_counts=() _data_counts=()
    local -a _lrows=() _rrows=() _drows=()
    REBUILD_LEARNING_RESULT=""
    REBUILD_LEARNING_MESSAGE=""

    [ -f "$data_file" ] || {
        REBUILD_LEARNING_RESULT="missing"
        REBUILD_LEARNING_MESSAGE="data file is unavailable"
        return 1
    }
    [ -f "$db_file" ] || {
        REBUILD_LEARNING_RESULT="missing"
        REBUILD_LEARNING_MESSAGE="topic database is unavailable"
        return 1
    }
    conf="$(dirname "$db_file")"
    data="$conf/data"
    local DC_tlt="$conf"

    # Explicit topic-wide transitions retain the historical "all notes" result.
    # These are used only by mark_to_learn/mark_as_learned callers after they
    # have intentionally changed origin/evidence. Ordinary rebuild calls are
    # safe/reconciling and never use this branch.
    if [ "${4:-}" = "force-learning" ] || [ "${4:-}" = "force-learned" ]; then
        local _force_table=learning _force_name _force_sql
        [ "${4:-}" = "force-learned" ] && _force_table=learnt
        _force_sql=$'BEGIN;\nDELETE FROM learning;\nDELETE FROM learnt;\n'
        while IFS= read -r line || [ -n "$line" ]; do
            _force_name="$(sed -n 's/.*trgt{\([^}]*\)}.*/\1/p' <<< "$line")"
            [ -n "$_force_name" ] || continue
            _force_sql+="INSERT INTO ${_force_table} (list) VALUES ('${_force_name//\'/\'\'}');"
            _force_sql+=$'\n'
        done < "$data_file"
        _force_sql+=$'COMMIT;\n'
        printf '%s' "$_force_sql" | sqlite3 -bail "$db_file" >/dev/null 2>&1
        if [ $? -ne 0 ]; then
            REBUILD_LEARNING_RESULT="error"
            REBUILD_LEARNING_MESSAGE="topic-wide transition failed"
            return 2
        fi
        REBUILD_LEARNING_RESULT="completed"
        REBUILD_LEARNING_MESSAGE="topic-wide transition to ${_force_table}"
        return 0
    fi
    local NOTE_IDENTITY_STATUS NOTE_DATA_LINE_STATUS
    declare -F note_data_line_from_rowid >/dev/null 2>&1 && _has_line=1
    schema="$(sqlite3 "$db_file" "select count(*) from pragma_table_info('Data') where name in ('srce','exmp','defn','note','wrds','grmr','tags','mark','refr','imag','link','cdid','type');" 2>/dev/null)"
    [ "${schema:-0}" = 13 ] || schema=0

    mapfile -t _lrows < <(sqlite3 -separator $'\t' "$db_file" "select rowid,list from learning order by rowid;" 2>/dev/null)
    mapfile -t _rrows < <(sqlite3 -separator $'\t' "$db_file" "select rowid,list from learnt order by rowid;" 2>/dev/null)
    mapfile -t _drows < <(sqlite3 -separator $'\t' "$db_file" "select rowid,trgt from Data order by rowid;" 2>/dev/null)

    for entry in "${_lrows[@]}" "${_rrows[@]}"; do
        [ -n "$entry" ] || continue
        name="${entry#*$'\t'}"
        if [ -z "$name" ]; then
            REBUILD_LEARNING_RESULT="inconsistent"
            REBUILD_LEARNING_MESSAGE="state row without a name"
            return 1
        fi
        _state_counts["$name"]=$(( ${_state_counts["$name"]:-0} + 1 ))
    done
    for entry in "${_drows[@]}"; do
        [ -n "$entry" ] || continue
        name="${entry#*$'\t'}"
        _data_counts["$name"]=$(( ${_data_counts["$name"]:-0} + 1 ))
    done

    # A state name must have the same number of Data occurrences. This detects
    # orphan state rows and state/Data loss without assuming a rowid mapping.
    for name in "${!_state_counts[@]}"; do
        if [ "${_data_counts[$name]:-0}" != "${_state_counts[$name]}" ]; then
            REBUILD_LEARNING_RESULT="inconsistent"
            REBUILD_LEARNING_MESSAGE="state/Data count mismatch for ${name}"
            return 1
        fi
    done

    # Validate every Data row against data and keep existing rowids untouched.
    for entry in "${_drows[@]}"; do
        [ -n "$entry" ] || continue
        did="${entry%%$'\t'*}"; name="${entry#*$'\t'}"
        if [ "$schema" = 13 ]; then
            if [ "$_has_line" != 1 ]; then
                REBUILD_LEARNING_RESULT="inconsistent"
                REBUILD_LEARNING_MESSAGE="data-line resolver is unavailable"
                return 1
            fi
            _pos="$(note_data_line_from_rowid "$did" 2>/dev/null)"
            _rc=$?
            if [ "$_rc" -ne 0 ] || ! [[ "$_pos" =~ ^[0-9]+$ ]]; then
                REBUILD_LEARNING_RESULT="inconsistent"
                REBUILD_LEARNING_MESSAGE="Data/data correspondence is ambiguous for ${name}"
                return 1
            fi
            _text="$(sed -n "${_pos}p" "$data" 2>/dev/null)"
            if ! declare -F _note_line_matches_data_row >/dev/null 2>&1 || \
               ! _note_line_matches_data_row "$_text" "$did"; then
                REBUILD_LEARNING_RESULT="inconsistent"
                REBUILD_LEARNING_MESSAGE="Data/data correspondence is inconsistent for ${name}"
                return 1
            fi
        fi
    done

    # Unique state name: preserve row/list and confirm via existing resolver.
    # Multi-homonym groups are preserved by count; no individual assignment is
    # invented and no metadata is touched.
    for entry in "${_lrows[@]}"; do
        [ -n "$entry" ] || continue
        sid="${entry%%$'\t'*}"; name="${entry#*$'\t'}"
        if [ "${_state_counts[$name]}" -eq 1 ]; then
            did="$(note_data_rowid 1 "$sid" 2>/dev/null)"
            _rc=$?
            if [ "$_rc" -ne 0 ] || ! [[ "$did" =~ ^[0-9]+$ ]]; then
                REBUILD_LEARNING_RESULT="inconsistent"
                REBUILD_LEARNING_MESSAGE="Learning row ${sid} has ambiguous or missing Data identity"
                return 1
            fi
        fi
    done
    for entry in "${_rrows[@]}"; do
        [ -n "$entry" ] || continue
        rid="${entry%%$'\t'*}"; name="${entry#*$'\t'}"
        if [ "${_state_counts[$name]}" -eq 1 ]; then
            did="$(note_data_rowid 2 "$rid" 2>/dev/null)"
            _rc=$?
            if [ "$_rc" -ne 0 ] || ! [[ "$did" =~ ^[0-9]+$ ]]; then
                REBUILD_LEARNING_RESULT="inconsistent"
                REBUILD_LEARNING_MESSAGE="Learned row ${rid} has ambiguous or missing Data identity"
                return 1
            fi
        fi
    done

    # Data names with no state: only a unique name can be incorporated.
    # Homonym groups without state are ambiguous and are not guessed.
    sql=$'BEGIN;\n'
    for entry in "${_drows[@]}"; do
        [ -n "$entry" ] || continue
        did="${entry%%$'\t'*}"; name="${entry#*$'\t'}"
        [ "${_state_counts[$name]:-0}" -eq 0 ] || continue
        if [ "${_data_counts[$name]:-0}" -ne 1 ]; then
            REBUILD_LEARNING_RESULT="ambiguous"
            REBUILD_LEARNING_MESSAGE="Data name ${name} has no state and multiple occurrences"
            return 1
        fi
        origin="$(sqlite3 "$db_file" "select origin from Learned_origin where note='${name//\'/\'\'}';" 2>/dev/null)"
        if [ "$mast" = "TRUE" ] && [ -z "$origin" ]; then
            sql+="INSERT INTO learning (list) VALUES ('${name//\'/\'\'}');"
            sql+=$'\n'
        else
            sql+="INSERT INTO learnt (list) VALUES ('${name//\'/\'\'}');"
            sql+=$'\n'
        fi
        _additions=$((_additions+1))
    done

    if [ "$_additions" -eq 0 ]; then
        REBUILD_LEARNING_RESULT="nochange"
        REBUILD_LEARNING_MESSAGE=""
        return 0
    fi
    sql+="COMMIT;"
    sql+=$'\n'
    printf '%s' "$sql" | sqlite3 -bail "$db_file" >/dev/null 2>&1
    if [ $? -ne 0 ]; then
        REBUILD_LEARNING_RESULT="error"
        REBUILD_LEARNING_MESSAGE="transaction failed; no changes were committed"
        return 2
    fi
    REBUILD_LEARNING_RESULT="completed"
    REBUILD_LEARNING_MESSAGE="added ${_additions} state row(s)"
    return 0
}

function nmfile() {
    echo -n "${1}" |md5sum |rev |cut -c 4- |rev
}

function set_name_file() {
    cdid="trgt{$2}srce{$3}exmp{$4}defn{$5}note{$6}wrds{$7}grmr{$8}tags{}mark{}link{}cdid{}type{$1}"
    echo -n "${cdid}" |md5sum |rev |cut -c 4- |rev
}

function include() {
    if [[ -d "${1}" ]]; then
        local f; for f in "${1}"/*; do source "${f}"; done
    fi
}

function yad_kill() {
    gui_yad_kill "$@"
}

#TODO
function f_lock() {
    brk=0
    if [ $1 = 0 ] || [ $1 = 1 ]; then
        while [ ${brk} -le 20 ]; do
            if [ ! -f "${2}" ]; then 
                [ $1 = 1 ] && touch "${2}"
                break
            elif [ -f "${2}" -a ${brk} = 1 ]; then
                msg "$(gettext "Please wait until the current process is finished")...\n" \
                dialog-information 
            elif [ -f "${2}" ]; then
                sleep 1; fi
            let brk++
        done
    elif [ $1 = 3 ]; then
        if [ -f "$2" ]; then rm -f "$2"; fi
    fi
}

function check_index1() {
    for i in "${@}"; do
        if [ -n "$(sort -n < "${i}" |uniq -dc)" ]; then
            awk '!array_temp[$0]++' < "${i}" > "$DT/tmp"
            sed '/^$/d' "$DT/tmp" > "${i}"; rm -f "$DT/tmp"
        fi
        if grep '^$' "${i}"; then sed -i '/^$/d' "${i}"; fi
    done
}

function check_list() {
    export topics="$(cd ~ && cd "$DM_tl"; find ./ -maxdepth 1 -mtime -80 -type d \
    -not -path '*/\.*' -exec ls -tNd {} + |sed 's|\./||g;/^$/d')" \
    addons="$(ls -1a "$DS/addons/")" db="$DM_tls/data/config"

    if [ -e "$db" ]; then
        if ls -tNd "$DM_tl"/*/ 1> /dev/null 2>&1; then

            {
                printf 'BEGIN TRANSACTION;\n'
                printf 'DELETE FROM topics;\n'

                while IFS= read -r tpc; do
                    [ -n "$tpc" ] || continue

                    if ! grep -Fxq "$tpc" <<< "$addons"; then
                        tpc="${tpc//\'/\'\'}"
                        printf "INSERT INTO topics (list) VALUES ('%s');\n" "$tpc"
                    fi
                done <<< "$topics"

                printf 'COMMIT;\n'

            } | sqlite3 -bail "$db"

        fi
    fi
}

function check_dir() {
    dret=0
    for _dir in "$@"; do
        if [ ! -d "${_dir}" ]; then mkdir -p "${_dir}"; dret=1; fi
    done
    return $dret
}

function check_file() {
    fret=0
    for _fil in "$@"; do
        if [ ! -e "${_fil}" ]; then > "${_fil}"; fret=1; fi
    done
    return $fret
}

function cleanups() {
    local _cwd _target
    _cwd=$(pwd -P 2>/dev/null) || {
        cd "${HOME:-/}" 2>/dev/null || cd /
        _cwd=$(pwd -P 2>/dev/null)
    }
    for _fl in "$@"; do
        if [ -d "${_fl}" ]; then
            _target=$(readlink -f -- "${_fl}" 2>/dev/null)
            if [ -n "${_cwd}" ] && [ -n "${_target}" ] && {
                [ "${_cwd}" = "${_target}" ] || [[ "${_cwd}" == "${_target}"/* ]]
            }; then
                cd "${HOME:-/}" 2>/dev/null || cd /
                _cwd=$(pwd -P 2>/dev/null)
            fi
            rm -fr "${_fl}"
        elif [ -e "${_fl}" ]; then
            rm -f "${_fl}"
        fi
    done
}

function get_item() {
    export item="$(sed 's/}/}\n/g' <<< "${1}")"
    export type="$(grep -oP '(?<=type{).*(?=})' <<< "${item}")" \
    trgt="$(grep -oP '(?<=trgt{).*(?=})' <<< "${item}")" \
    srce="$(grep -oP '(?<=srce{).*(?=})' <<< "${item}")" \
    exmp="$(grep -oP '(?<=exmp{).*(?=})' <<< "${item}")" \
    defn="$(grep -oP '(?<=defn{).*(?=})' <<< "${item}")" \
    note="$(grep -oP '(?<=note{).*(?=})' <<< "${item}")" \
    wrds="$(grep -oP '(?<=wrds{).*(?=})' <<< "${item}")" \
    grmr="$(grep -oP '(?<=grmr{).*(?=})' <<< "${item}")" \
    mark="$(grep -oP '(?<=mark{).*(?=})' <<< "${item}")" \
    link="$(grep -oP '(?<=link{).*(?=})' <<< "${item}")" \
    tags="$(grep -oP '(?<=tags{).*(?=})' <<< "${item}")" \
    refr="$(grep -oP '(?<=refr{).*(?=})' <<< "${item}")" \
    imag="$(grep -oP '(?<=imag{).*(?=})' <<< "${item}")" \
    imgr="$(grep -oP '(?<=imgr{).*(?=})' <<< "${item}")" \
    cdid="$(grep -oP '(?<=cdid{).*(?=})' <<< "${item}")"
}

function unset_item() {
    srce=""; exmp=""; defn=""; note=""; wrds=""
    grmr=""; tags=""; mark=""; link=""; cdid=""
    export srce exmp defn note wrds
    export grmr tags mark link cdid
}

function check_err() {
    gui_check_err "$@"
}


# Clasificación canónica de topics mostrada en la UI (Fresh/Familiar/Mastered).
# Fresh: 0-3 revisiones; Familiar: 4-8; Mastered: stts=2 o >=9 revisiones.
# Los estados 0/12 son inactivos; 11/13/14 no son topics clasificables.
function topic_level_from_values() {
    local stts="$1" count="$2"
    case "$stts" in ''|*[!0-9]*) printf 'unclassified'; return 0 ;; esac
    case "$stts" in 0|12) printf 'inactive'; return 0 ;; esac
    if [ "$stts" -lt 1 ] || [ "$stts" -gt 10 ]; then
        printf 'unclassified'; return 0
    fi
    case "$count" in ''|*[!0-9]*) count=0 ;; esac
    [ "$count" -gt 9 ] && count=9
    if [ "$stts" = 2 ] || [ "$count" -ge 9 ]; then
        printf 'mastered'
    elif [ "$count" -ge 4 ]; then
        printf 'familiar'
    else
        printf 'fresh'
    fi
}

# Clasifica un topic leyendo sus fuentes autoritativas: .conf/stts y reviews.
function topic_level() {
    local topic="$1" base="${2:-$DM_tl}" dir stts count
    [ -n "$topic" ] && [ -n "$base" ] || { printf 'unclassified'; return 0; }
    dir="$base/$topic/.conf"
    stts="$(sed -n '1p' "$dir/stts" 2>/dev/null)"
    case "$stts" in ''|*[!0-9]*) printf 'unclassified'; return 0 ;; esac
    case "$stts" in 0|12) printf 'inactive'; return 0 ;; esac
    if [ "$stts" -lt 1 ] || [ "$stts" -gt 10 ]; then
        printf 'unclassified'; return 0
    fi
    count="$(sqlite3 "$dir/tpc" "select * from reviews;" 2>/dev/null \
        | tr '|' '\n' | grep -c '[^[:space:]]')"
    [ -n "$count" ] || count=0
    topic_level_from_values "$stts" "$count"
}

# Calcula el estado temporal de revisión de un topic.
#
# Contrato:
#   - count_date_reviews = número de fechas de revisión válidas y compactadas.
#   - date_review        = última fecha válida (MM/DD/YYYY).
#   - TM                 = días completos transcurridos desde date_review.
#   - days_to_review     = duración del intervalo actual (notice[count]).
#   - days_remaining     = días que faltan para la próxima revisión.
#   - days_to_review_porcent = 100 * TM / days_to_review.
#
# Repara fechas inválidas, huecos y valores fuera de rango sin abortar el
# proceso. No cambia el modelo de intervalos ni el criterio de dominio.
# Devuelve "nuevo_stts tabla_T" para el estado de revisión y porcentaje dados.
# Tabla vacía = sin tarea. No escribe nada; sólo aplica la regla de promoción.
function review_promotion_for_state() {
    local stts="${1:-}" percent="${2:-0}" new_stts=""
    case "$stts" in ''|*[!0-9]*) return 1 ;; esac
    case "$percent" in ''|*[!0-9]*) percent=0 ;; esac
    case "$stts" in
        3|4)
            if [ "$percent" -ge 100 ]; then
                new_stts=$((stts + 4))
                printf '%s T1\n' "$new_stts"
            fi
            ;;
        7|8)
            if [ "$percent" -ge 150 ]; then
                new_stts=$((stts + 2))
                printf '%s T2\n' "$new_stts"
            else
                printf '%s T3\n' "$stts"
            fi
            ;;
        9|10)
            printf '%s T4\n' "$stts"
            ;;
    esac
}

# T7: un topic 5/6 cuyo .conf lleva más de 20 días sin actividad.
# $1 = fecha de mtime YYYY-MM-DD; $2 = hoy YYYYMMDD.
function review_finalize_due() {
    local datedir="${1:-}" tdate="${2:-}" cdate
    [ -n "$datedir" ] && [ -n "$tdate" ] || return 1
    case "$tdate" in ''|*[!0-9]*) return 1 ;; esac
    cdate="$(date -d "${datedir} 12:00:00" +%Y%m%d 2>/dev/null)" || return 1
    case "$cdate" in ''|*[!0-9]*) return 1 ;; esac
    [ $((tdate - cdate)) -gt 20 ]
}

function calculate_review() {
    source "$DS/default/sets.cfg"
    export DC_tlt="$DM_tl/${1}/.conf"

    count_date_reviews=0
    TM=0
    days_to_review=0
    days_remaining=0
    days_to_review_porcent=0
    date_review=""
    export count_date_reviews TM days_to_review days_remaining \
        days_to_review_porcent date_review

    local _today_epoch _raw _i _d _epoch _idx _interval _row_id
    local -a _fields=() _raw_dates=() _good=()
    local _raw_nonempty=0 _compact=0

    # El centinela final conserva los campos vacíos intermedios y finales.
    _raw="$(sqlite3 "$DC_tlt/tpc" \
        "select date1,date2,date3,date4,date5,date6,date7,date8,date9,date10,'__END__' from reviews limit 1;" \
        2>/dev/null)"
    _row_id="$(sqlite3 "$DC_tlt/tpc" "select min(rowid) from reviews;" 2>/dev/null)"
    case "$_row_id" in ''|*[!0-9]*) _row_id="" ;; esac
    if [ -n "$_raw" ]; then
        IFS='|' read -r -a _fields <<< "$_raw"
        for _i in {0..9}; do
            _raw_dates+=("${_fields[$_i]:-}")
            [ -n "${_fields[$_i]:-}" ] && _raw_nonempty=$((_raw_nonempty + 1))
        done
    fi

    # Conserva únicamente fechas con forma y calendario válidos.
    for _d in "${_raw_dates[@]}"; do
        [ -n "$_d" ] || continue
        [[ "$_d" =~ ^[0-9]{2}/[0-9]{2}/[0-9]{4}$ ]] || { _compact=1; continue; }
        _epoch="$(date -d "${_d} 12:00:00" +%s 2>/dev/null)" || { _compact=1; continue; }
        [ -n "$_epoch" ] || { _compact=1; continue; }
        _good+=("$_d")
    done

    # Detecta huecos: cada fecha no vacía debe ocupar su posición original.
    for _i in {0..9}; do
        _d="${_raw_dates[$_i]:-}"
        [ -n "$_d" ] || continue
        [ "$_d" = "${_good[$_i]:-}" ] || _compact=1
    done
    [ "${#_good[@]}" -ne "$_raw_nonempty" ] && _compact=1

    # Sin fechas válidas: si había datos corruptos, el ciclo empieza hoy.
    # Si la fila está vacía, el topic simplemente no tiene revisiones aún.
    if [ "${#_good[@]}" -eq 0 ]; then
        if [ "$_raw_nonempty" -gt 0 ]; then
            _d="$(date +%m/%d/%Y)"
            if [ -n "$_row_id" ]; then
                sqlite3 -bail "$DC_tlt/tpc" \
                    "update reviews set date1='${_d//\'/\'\'}', date2='', date3='', date4='', date5='', date6='', date7='', date8='', date9='', date10='' where rowid=${_row_id};" \
                    >/dev/null 2>&1 || :
            else
                tpc_db 6 reviews >/dev/null 2>&1 || :
                tpc_db 8 reviews date1 "$_d" >/dev/null 2>&1 || :
            fi
            _good=("$_d")
            _compact=0
        else
            return 0
        fi
    fi

    # Compacta en date1..dateN cuando había huecos o fechas inválidas.
    if [ "$_compact" = 1 ] && [ -n "$_row_id" ]; then
        local _n="${#_good[@]}" _v _set=""
        for _i in {1..10}; do
            _v=""
            [ "$_i" -le "$_n" ] && _v="${_good[$((_i - 1))]}"
            _v="${_v//\'/\'\'}"
            _set+="date${_i}='${_v}',"
        done
        _set="${_set%,}"
        sqlite3 -bail "$DC_tlt/tpc" \
            "update reviews set ${_set} where rowid=${_row_id};" \
            >/dev/null 2>&1 || :
    fi

    count_date_reviews="${#_good[@]}"
    date_review="${_good[$((count_date_reviews - 1))]}"
    _today_epoch="$(date -d "today 12:00:00" +%s 2>/dev/null)"
    _epoch="$(date -d "${date_review} 12:00:00" +%s 2>/dev/null)"
    case "$_today_epoch" in ''|*[!0-9]*) return 1 ;; esac
    case "$_epoch" in ''|*[!0-9]*) return 1 ;; esac

    # Redondeo al día más cercano: absorbe DST y fechas futuras.
    local _diff=$((_today_epoch - _epoch))
    [ "$_diff" -lt 0 ] && _diff=0
    TM=$(( (_diff + 43200) / 86400 ))

    _idx="$count_date_reviews"
    [ "$_idx" -gt 9 ] && _idx=9
    _interval="${notice[$_idx]:-0}"
    case "$_interval" in ''|*[!0-9]*|0) return 1 ;; esac

    days_to_review="$_interval"
    days_remaining=$((days_to_review - TM))
    [ "${days_remaining}" -lt 0 ] && days_remaining=0
    days_to_review_porcent=$((100 * TM / days_to_review))

    export count_date_reviews TM days_to_review days_remaining \
        days_to_review_porcent date_review

    return "${days_to_review_porcent}"
}

# --- Identidad de fila para notas homónimas (D1-D3) ------------------------
# No introduce UID ni cambia el esquema: usa el rowid ya existente de la
# tabla de estado seleccionada (learning/learnt) y lo corresponde con una fila
# de Data. La correspondencia se resuelve por nombre y orden de rowid de las
# filas de estado (learning/learnt) frente al orden de Data. Data y data se
# mantienen alineados por la posición derivada del rowid de Data; nunca se
# asume directamente que rowid == línea de data.

note_state_rowid() { # $1=list(1|2) $2=pos
    local _list="${1}" _pos="${2}" _tbl
    case "${_list}" in
        1) _tbl=learning ;;
        2) _tbl=learnt ;;
        *) return 1 ;;
    esac
    [[ "${_pos}" =~ ^[0-9]+$ ]] && [ "${_pos}" -ge 1 ] || return 1
    sqlite3 "$DC_tlt/tpc" \
        "select rowid from ${_tbl} order by rowid limit 1 offset $((_pos-1));" \
        2>/dev/null
}

_note_line_matches_data_row() { # $1=line $2=Data rowid
    local _line="$1" _did="$2" _k _v _needle
    [[ "${_did}" =~ ^[0-9]+$ ]] || return 1
    for _k in trgt srce exmp defn note wrds grmr tags mark refr imag link cdid type; do
        _v="$(sqlite3 "$DC_tlt/tpc" "select ${_k} from Data where rowid=${_did};" 2>/dev/null)"
        printf -v _needle '%s{%s}' "${_k}" "${_v}"
        grep -Fq -- "${_needle}" <<< "${_line}" || return 1
    done
    return 0
}

note_data_rowid() { # $1=list(1|2) $2=state rowid
    # Resolución estricta: identidad exacta o eliminación inequívoca.
    # No se elige "la primera libre" cuando hay más de una ocurrencia posible.
    local _list="${1}" _sid="${2}" _tbl _name _name_sql _did _result=""
    local -a _dids=() _lids=() _rids=() _used=()
    local -A _map=()
    local _rid _pick _unassigned_l=0 _unused=0 _k
    NOTE_IDENTITY_STATUS=""
    case "${_list}" in
        1) _tbl=learning ;;
        2) _tbl=learnt ;;
        *) NOTE_IDENTITY_STATUS=missing; return 1 ;;
    esac
    [[ "${_sid}" =~ ^[0-9]+$ ]] || { NOTE_IDENTITY_STATUS=missing; return 1; }
    _name="$(sqlite3 "$DC_tlt/tpc" "select list from ${_tbl} where rowid=${_sid};" 2>/dev/null)"
    [ -n "${_name}" ] || { NOTE_IDENTITY_STATUS=missing; return 1; }
    _name_sql="${_name//\'/\'\'}"
    mapfile -t _dids < <(sqlite3 "$DC_tlt/tpc" \
        "select rowid from Data where trgt='${_name_sql}' order by rowid;" 2>/dev/null)
    [ "${#_dids[@]}" -gt 0 ] || { NOTE_IDENTITY_STATUS=missing; return 1; }
    mapfile -t _lids < <(sqlite3 "$DC_tlt/tpc" \
        "select rowid from learning where list='${_name_sql}' order by rowid;" 2>/dev/null)
    mapfile -t _rids < <(sqlite3 "$DC_tlt/tpc" \
        "select rowid from learnt where list='${_name_sql}' order by rowid;" 2>/dev/null)

    # Inconsistencia estructural: huérfanas o faltantes.
    if [ $(( ${#_lids[@]} + ${#_rids[@]} )) -ne "${#_dids[@]}" ]; then
        NOTE_IDENTITY_STATUS=inconsistent
        return 3
    fi

    # Con varias ocurrencias, Data y data deben conservar la misma secuencia.
    if [ "${#_dids[@]}" -gt 1 ]; then
        local _p _line
        for _did in "${_dids[@]}"; do
            _p="$(sqlite3 "$DC_tlt/tpc" "select count(*) from Data where rowid<=${_did};" 2>/dev/null)"
            _line="$(sed -n "${_p}p" "${DC_tlt}/data" 2>/dev/null)"
            if ! _note_line_matches_data_row "${_line}" "${_did}"; then
                NOTE_IDENTITY_STATUS=inconsistent
                return 3
            fi
        done
    fi

    # Coincidencia exacta para Learning (su rowid de alta suele ser el de Data).
    for _rid in "${_lids[@]}"; do
        for _did in "${_dids[@]}"; do
            [ -z "${_used[$_did]:-}" ] || continue
            if [ "${_did}" = "${_rid}" ]; then
                _used["${_did}"]=1
                _map["L:${_rid}"]="${_did}"
                break
            fi
        done
    done

    if [ "${_list}" = 1 ]; then
        if [ -n "${_map[L:${_sid}]:-}" ]; then
            NOTE_IDENTITY_STATUS=ok
            printf '%s' "${_map[L:${_sid}]}"
            return 0
        fi
        # Caso inequívoco por nombre único.
        if [ "${#_lids[@]}" -eq 1 ] && [ "${#_rids[@]}" -eq 0 ] && [ "${#_dids[@]}" -eq 1 ]; then
            NOTE_IDENTITY_STATUS=ok
            printf '%s' "${_dids[0]}"
            return 0
        fi
        # Eliminación inequívoca: sólo queda una fila Learning y una Data.
        for _rid in "${_lids[@]}"; do
            [ -n "${_map[L:${_rid}]:-}" ] || _unassigned_l=$((_unassigned_l+1))
        done
        for _did in "${_dids[@]}"; do
            [ -z "${_used[$_did]:-}" ] && _unused=$((_unused+1))
        done
        if [ "${#_rids[@]}" -eq 0 ] && [ "${_unassigned_l}" -eq 1 ] && [ "${_unused}" -eq 1 ]; then
            for _did in "${_dids[@]}"; do
                [ -z "${_used[$_did]:-}" ] && _result="${_did}"
            done
            NOTE_IDENTITY_STATUS=ok
            printf '%s' "${_result}"
            return 0
        fi
        NOTE_IDENTITY_STATUS=ambiguous
        return 2
    fi

    # Learned: sólo se resuelve si todas las Learning tienen identidad exacta y
    # queda exactamente una fila Data para una fila Learned.
    for _rid in "${_lids[@]}"; do
        [ -n "${_map[L:${_rid}]:-}" ] || { NOTE_IDENTITY_STATUS=ambiguous; return 2; }
    done
    for _did in "${_dids[@]}"; do
        [ -z "${_used[$_did]:-}" ] && _result="${_did}"
        [ -z "${_used[$_did]:-}" ] && _unused=$((_unused+1))
    done
    if [ "${#_rids[@]}" -eq 1 ] && [ "${_unused}" -eq 1 ]; then
        NOTE_IDENTITY_STATUS=ok
        printf '%s' "${_result}"
        return 0
    fi
    NOTE_IDENTITY_STATUS=ambiguous
    return 2
}

note_data_line_from_rowid() { # $1=Data rowid
    local _did="${1}" _trgt _cdid _pos _line _dup _n
    local -a _cand=() _matched=()
    NOTE_DATA_LINE_STATUS=""
    [[ "${_did}" =~ ^[0-9]+$ ]] || { NOTE_DATA_LINE_STATUS=missing; return 1; }
    _trgt="$(sqlite3 "$DC_tlt/tpc" "select trgt from Data where rowid=${_did};" 2>/dev/null)"
    _cdid="$(sqlite3 "$DC_tlt/tpc" "select cdid from Data where rowid=${_did};" 2>/dev/null)"
    [ -n "${_trgt}" ] || { NOTE_DATA_LINE_STATUS=missing; return 1; }
    _dup="$(sqlite3 "$DC_tlt/tpc" \
        "select count(*) from Data where trgt='${_trgt//\'/\'\'}' and cdid='${_cdid//\'/\'\'}';" \
        2>/dev/null)"
    case "${_dup}" in ''|*[!0-9]*) _dup=1 ;; esac
    if [ "${_dup}" -gt 1 ]; then
        NOTE_DATA_LINE_STATUS=ambiguous
        return 2
    fi
    _pos="$(sqlite3 "$DC_tlt/tpc" "select count(*) from Data where rowid<=${_did};" 2>/dev/null)"
    _line="$(sed -n "${_pos}p" "${DC_tlt}/data" 2>/dev/null)"
    [ -n "${_line}" ] || _line="$(sed -n "${_pos}p" "${DC_tlt}/data" 2>/dev/null)"
    if _note_line_matches_data_row "${_line}" "${_did}"; then
        NOTE_DATA_LINE_STATUS=ok
        printf '%s\n' "${_pos}"
        return 0
    fi
    # Recuperación alternativa: sólo un candidato demostrable.
    mapfile -t _cand < <(grep -Fn -- "trgt{${_trgt}}" "${DC_tlt}/data" 2>/dev/null | cut -d: -f1)
    for _n in "${_cand[@]}"; do
        _line="$(sed -n "${_n}p" "${DC_tlt}/data" 2>/dev/null)"
        [ -n "${_cdid}" ] && ! grep -Fq -- "cdid{${_cdid}}" <<< "${_line}" && continue
        _note_line_matches_data_row "${_line}" "${_did}" && _matched+=("${_n}")
    done
    if [ "${#_matched[@]}" -eq 1 ]; then
        NOTE_DATA_LINE_STATUS=ok
        printf '%s\n' "${_matched[0]}"
        return 0
    fi
    if [ "${#_matched[@]}" -gt 1 ]; then
        NOTE_DATA_LINE_STATUS=ambiguous
        return 2
    fi
    # Último recurso: un único candidato por trgt+cdid (cdid ya verificado único).
    _n=0
    for _c in "${_cand[@]}"; do
        _line="$(sed -n "${_c}p" "${DC_tlt}/data" 2>/dev/null)"
        [ -z "${_cdid}" ] || grep -Fq -- "cdid{${_cdid}}" <<< "${_line}" || continue
        _n=$((_n+1)); _result="${_c}"
    done
    if [ "${_n}" -eq 1 ]; then
        NOTE_DATA_LINE_STATUS=ok
        printf '%s\n' "${_result}"
        return 0
    fi
    if [ "${_n}" -gt 1 ]; then NOTE_DATA_LINE_STATUS=ambiguous; return 2; fi
    NOTE_DATA_LINE_STATUS=inconsistent
    return 3
}

data_update_row() { # $1=Data rowid, resto = mismos argumentos que data_update
    local _rid="${1}"; shift
    local _trgt="${1}" _srce="${2}" _exmp="${3}" _defn="${4}" _note="${5}"
    local _wrds="${6}" _grmr="${7}" _tags="${8}" _mark="${9}" _refr="${10}"
    local _imag="${11}" _link="${12}" _cdid="${13}" _type="${14}"
    [[ "${_rid}" =~ ^[0-9]+$ ]] || return 1
    [ "$(sqlite3 "$DC_tlt/tpc" "select count(*) from Data where rowid=${_rid};" 2>/dev/null)" = 1 ] || return 1
    _trgt="${_trgt//\'/\'\'}"  _srce="${_srce//\'/\'\'}"
    _exmp="${_exmp//\'/\'\'}"  _defn="${_defn//\'/\'\'}"
    _note="${_note//\'/\'\'}"  _wrds="${_wrds//\'/\'\'}"
    _grmr="${_grmr//\'/\'\'}"  _tags="${_tags//\'/\'\'}"
    _mark="${_mark//\'/\'\'}"  _refr="${_refr//\'/\'\'}"
    _imag="${_imag//\'/\'\'}"  _link="${_link//\'/\'\'}"
    _cdid="${_cdid//\'/\'\'}"  _type="${_type//\'/\'\'}"
    sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=500;
    UPDATE Data SET trgt='${_trgt}',srce='${_srce}',exmp='${_exmp}',defn='${_defn}',
    note='${_note}',wrds='${_wrds}',grmr='${_grmr}',tags='${_tags}',
    mark='${_mark}',refr='${_refr}',imag='${_imag}',link='${_link}',
    cdid='${_cdid}',type='${_type}'
    WHERE rowid=${_rid};"
}

data_delete_row() { # $1=Data rowid
    local _rid="${1}"
    [[ "${_rid}" =~ ^[0-9]+$ ]] || return 1
    [ "$(sqlite3 "$DC_tlt/tpc" "select count(*) from Data where rowid=${_rid};" 2>/dev/null)" = 1 ] || return 1
    sqlite3 "$DC_tlt/tpc" "pragma busy_timeout=500; DELETE FROM Data WHERE rowid=${_rid};"
}
