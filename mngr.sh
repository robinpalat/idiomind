#!/bin/bash
# -*- ENCODING: UTF-8 -*-

[ -z "$DM" ] && source /usr/share/idiomind/default/c.conf
source "$DS/ifs/cmns.sh"
[ -r "$DS/ifs/grmr.sh" ] && source "$DS/ifs/grmr.sh"
source "$DS/ifs/rename_txn.sh"
source "$DS/default/sets.cfg"
# GUI del editor (ECT 4A/4C): antes vía include manager (hoy reserva vacía).
if [ -n "${DS:-}" ] && [ -r "$DS/gui/edit.sh" ]; then
    # shellcheck source=/dev/null
    source "$DS/gui/edit.sh"
fi
lgt=${tlangs[$tlng]}
lgs=${slangs[$slng]}
export lgt lgs

mkmn() {
    f_lock 1 "$DT/mn_lk"
    cleanups "$DM_tl/images" "$DM_tl/.conf"
    dirimg='/usr/share/idiomind/images'
    index="$DM_tl/.share/index"; > "$index"
    while read -r tpc; do
        dir="$DM_tl/${tpc}/.conf"; unset stts
        [ ! -d "${dir}" ] && mkdir -p "${dir}"
        if [ ! -e "$dir/stts" ]; then
            stts=13; echo ${stts} > "$dir/stts"
        else
            stts=$(sed -n 1p "${dir}/stts")
            ! [[ ${stts} =~ $numer ]] && stts=13
        fi
        echo -e "$dirimg/img.${stts}.png\n${tpc}" >> "$index"
    done < <(cd ~ && cd "$DM_tl"; find ./ -maxdepth 1 -mtime -80 -type d \
    -not -path '*/\.*' -exec ls -tNd {} + |sed 's|\./||g;/^$/d'; \
    find ./ -maxdepth 1 -mtime +79 -type d -not -path '*/\.*' \
    -exec ls -tNd {} + |sed 's|\./||g;/^$/d')
    [[ "$2" = 1 ]] && (source "$DS/ifs/stats.sh"; coll_tpc_stats 0) &
    f_lock 3 "$DT/mn_lk"; exit 0
}

_delete_item_row_apply() { # topic name data_rowid list state_rowid
    local _topic="${1}" _trgt="${2}" _did="${3}" _list="${4}" _sid="${5}"
    local _cdid _trgt_sql _mark _line _others _tbl _left
    [[ "${_did}" =~ ^[0-9]+$ ]] || return 1
    if declare -F note_data_rowid >/dev/null 2>&1; then
        local _resolved
        _resolved="$(note_data_rowid "${_list}" "${_sid}" 2>/dev/null)"
        if [ $? -ne 0 ] || [ "${_resolved}" != "${_did}" ]; then
            note_identity_abort
            return 1
        fi
    fi
    f_lock 1 "$DT/ps_lk"
    DM_tlt="$DM_tl/${_topic}"; DC_tlt="$DM_tl/${_topic}/.conf"
    tpcdb="$DC_tlt/tpc"; export DM_tlt DC_tlt tpcdb
    _trgt_sql="$(sqlite3 "$tpcdb" "select trgt from Data where rowid=${_did};" 2>/dev/null)"
    [ -n "${_trgt_sql}" ] || { f_lock 3 "$DT/ps_lk"; return 1; }
    [ -n "${_trgt}" ] || _trgt="${_trgt_sql}"
    _cdid="$(sqlite3 "$tpcdb" "select cdid from Data where rowid=${_did};" 2>/dev/null)"
    _mark="$(sqlite3 "$tpcdb" "select mark from Data where rowid=${_did};" 2>/dev/null)"
    _others="$(sqlite3 "$tpcdb" \
        "select count(*) from Data where trgt='${_trgt_sql//\'/\'\'}' and rowid<>${_did};" \
        2>/dev/null)"
    case "${_others}" in ''|*[!0-9]*) _others=0 ;; esac
    _line="$(note_data_line_from_rowid "${_did}" 2>/dev/null)"

    if [[ "${_line}" =~ ^[0-9]+$ ]]; then
        sed -i "${_line}d" "${DC_tlt}/data"
    fi
    data_delete_row "${_did}" >/dev/null 2>&1 || :

    # Fila de estado seleccionada (sólo una).
    case "${_list}" in 1) _tbl=learning ;; 2) _tbl=learnt ;; *) _tbl="" ;; esac
    if [ -n "${_tbl}" ] && [[ "${_sid}" =~ ^[0-9]+$ ]]; then
        sqlite3 "$tpcdb" "delete from ${_tbl} where rowid=${_sid};" 2>/dev/null || :
    else
        for _tbl in learning learnt; do
            sqlite3 "$tpcdb" "delete from ${_tbl} where rowid=(select rowid from ${_tbl} where list='${_trgt_sql//\'/\'\'}' limit 1);" 2>/dev/null || :
            [ "$(sqlite3 "$tpcdb" "select count(*) from ${_tbl} where list='${_trgt_sql//\'/\'\'}';" 2>/dev/null)" != "$(sqlite3 "$tpcdb" "select count(*) from ${_tbl} where list='${_trgt_sql//\'/\'\'}';" 2>/dev/null)" ] || :
        done
    fi
    # words/sentences: una sola fila del tipo correspondiente.
    local _ty; _ty="$(sqlite3 "$tpcdb" "select type from Data where rowid=${_did};" 2>/dev/null)"
    if [ "${_ty}" = 1 ]; then
        sqlite3 "$tpcdb" "delete from words where rowid=(select rowid from words where list='${_trgt_sql//\'/\'\'}' limit 1);" 2>/dev/null || :
    elif [ "${_ty}" = 2 ]; then
        sqlite3 "$tpcdb" "delete from sentences where rowid=(select rowid from sentences where list='${_trgt_sql//\'/\'\'}' limit 1);" 2>/dev/null || :
    fi
    # marks: si la seleccionada estaba marcada, retirar una sola marca; si era
    # la última homónima, limpiar todas las marcas del nombre.
    if [ "${_mark}" = TRUE ]; then
        if [ "${_others}" -eq 0 ]; then
            sqlite3 "$tpcdb" "delete from marks where list='${_trgt_sql//\'/\'\'}';" 2>/dev/null || :
        else
            sqlite3 "$tpcdb" "delete from marks where rowid=(select rowid from marks where list='${_trgt_sql//\'/\'\'}' limit 1);" 2>/dev/null || :
        fi
    fi

    # Metadatos de práctica por nombre: sólo si no quedan homónimas.
    if [ "${_others}" -eq 0 ]; then
        if [ -d "${DC_tlt}/practice" ]; then
            local _cwd; _cwd="$(pwd)"
            cd "$HOME" && cd "${DC_tlt}/practice" || :
            while read -r _f; do
                if grep -Fxq "${_trgt}" "${_f}"; then
                    grep -vxF "${_trgt}" "${_f}" > ./rm.tmp || :
                    sed '/^$/d' ./rm.tmp > "${_f}"
                fi
            done < <(ls ./* 2>/dev/null)
            rm -f ./*.tmp 2>/dev/null || :
            cd "${_cwd}" 2>/dev/null || cd /
        fi
        if [ -r "${DS:-}/practice/consolidation.sh" ]; then
            source "${DS:-}/practice/consolidation.sh"
            practice_schema_ensure "${tpcdb}" >/dev/null 2>&1 || :
            practice_evidence_invalidate "${tpcdb}" "${_trgt}" >/dev/null 2>&1 || :
            practice_origin_delete "${tpcdb}" "${_trgt}" >/dev/null 2>&1 || :
        fi
    fi

    # Recursos locales: audio por cdid único; imagen sólo si no queda ninguna
    # nota con el mismo nombre (la imagen local está indexada por nombre).
    if [ -n "${_cdid}" ] && \
       [ "$(sqlite3 "$tpcdb" "select count(*) from Data where cdid='${_cdid//\'/\'\'}';" 2>/dev/null)" = 0 ]; then
        cleanups "${DM_tlt}/${_cdid}.mp3"
    fi
    _left="$(sqlite3 "$tpcdb" "select count(*) from Data where lower(trgt)=lower('${_trgt_sql//\'/\'\'}');" 2>/dev/null)"
    if [ "${_left:-0}" = 0 ] 2>/dev/null; then
        cleanups "${DM_tlt}/images/${_trgt_sql,,}.jpg"
    fi
    cleanups "${DC_tlt}/lst"
    "$DS/ifs/tls.sh" colorize 1 &
    f_lock 3 "$DT/ps_lk" &
    return 0
}

delete_item_ok() {
    local _topic _trgt _did="" _list="" _sid=""
    if [ "$#" -ge 5 ]; then
        _topic="${1}"; _trgt="${2}"; _did="${3}"; _list="${4}"; _sid="${5}"
    elif [ "$#" -ge 3 ]; then
        _topic="${2}"; _trgt="${3}"
    else
        _topic="${1}"; _trgt="${2}"
    fi
    if [[ "${_did}" =~ ^[0-9]+$ ]]; then
        _delete_item_row_apply "${_topic}" "${_trgt}" "${_did}" "${_list}" "${_sid}"
        return $?
    fi
    if [ "$(sqlite3 "$DM_tl/${_topic}/.conf/tpc" "select count(*) from Data where trgt='${_trgt//\'/\'\'}';" 2>/dev/null)" -gt 1 ]; then
        note_identity_abort
        return 1
    fi
    f_lock 1 "$DT/ps_lk"
    trgt="${_trgt}"; DM_tlt="$DM_tl/${_topic}"; DC_tlt="$DM_tl/${_topic}/.conf"
    item="$(grep -F -m 1 "trgt{${trgt}}" "$DC_tlt/data" |sed 's/}/}\n/g')"
    cdid=$(grep -oP '(?<=cdid{).*(?=})' <<< "${item}")

    if [ -n "${trgt}" ]; then
        cleanups "${DM_tlt}/$cdid.mp3" "${DM_tlt}/images/${trgt,,}.jpg"
        
        sed -i "/trgt{${trgt}}/d" "${DC_tlt}/data"
        
        if [ -d "${DC_tlt}/practice" ]; then
            cd ~ && cd "${DC_tlt}/practice"
            while read -r file_pr; do
                if grep -Fxq "${trgt}" "${file_pr}"; then
                    grep -vxF "${trgt}" "${file_pr}" > ./rm.tmp
                    sed '/^$/d' ./rm.tmp > "${file_pr}"
                fi
            done < <(ls ./*)
            rm ./*.tmp; cd /
        fi
        
        tas=('learning' 'learnt' 'words' 'sentences' 'marks')
        for ta in "${tas[@]}"; do
            tpc_db 4 $ta list "${trgt}"
        done
        data_delete "${trgt}"
        if [ -r "${DS:-}/practice/consolidation.sh" ]; then
            source "${DS:-}/practice/consolidation.sh"
            practice_schema_ensure "${DC_tlt}/tpc" >/dev/null 2>&1 || :
            practice_evidence_invalidate "${DC_tlt}/tpc" "${trgt}" >/dev/null 2>&1 || :
            practice_origin_delete "${DC_tlt}/tpc" "${trgt}" >/dev/null 2>&1 || :
        fi
        cleanups "${DC_tlt}/lst"
    fi
    if [[ $(wc -l < "${DC_tlt}/data") -lt 200 ]] && [ -f "${DC_tlt}/lk" ]; then
        cleanups "${DC_tlt}/lk"
    fi
    "$DS/ifs/tls.sh" colorize 1 &
    f_lock 3 "$DT/ps_lk" & exit 1
}

delete_item() {
    local _topic="${2}" _did="${3:-}" _list="${4:-}" _sid="${5:-}"
    if [[ "${_did}" =~ ^[0-9]+$ ]]; then
        msg_2 "$(gettext "Are you sure you want to delete this item?")\n" \
        edit-delete "$(gettext "Yes")" "$(gettext "Cancel")" "$(gettext "Confirm")"
        ret="$?"
        if [ $ret -eq 0 ]; then
            (sleep 0.1 && kill -9 $(pgrep -f "yad --form ")) 2>/dev/null || :
            _delete_item_row_apply "${_topic}" "${trgt}" "${_did}" "${_list}" "${_sid}"
        fi
        return 0
    fi
    f_lock 1 "$DT/ps_lk"
    DM_tlt="$DM_tl/${2}"; DC_tlt="$DM_tl/${2}/.conf"
    if [ "$(sqlite3 "$DC_tlt/tpc" "select count(*) from Data where trgt='${trgt//\'/\'\'}';" 2>/dev/null)" -gt 1 ]; then
        f_lock 3 "$DT/ps_lk"
        note_identity_abort
        return 1
    fi
    
    if [ -n "${trgt}" ]; then
        msg_2 "$(gettext "Are you sure you want to delete this item?")\n" \
        edit-delete "$(gettext "Yes")" "$(gettext "Cancel")" "$(gettext "Confirm")"
        ret="$?"
        
        if [ $ret -eq 0 ]; then
            (sleep 0.1 && kill -9 $(pgrep -f "yad --form "))
            
            cleanups "${DM_tlt}/$cdid.mp3" "${DM_tlt}/images/${trgt,,}.jpg"
            sed -i "/trgt{${trgt}}/d" "${DC_tlt}/data"
            
            if [ -d "${DC_tlt}/practice" ]; then
                cd ~ && cd "${DC_tlt}/practice"
                while read file_pr; do
                    if grep -Fxq "${trgt}" "${file_pr}"; then
                        grep -vxF "${trgt}" "${file_pr}" > ./rm.tmp
                        sed '/^$/d' ./rm.tmp > "${file_pr}"; fi
                done < <(ls ./*)
                rm ./*.tmp; cd /
            fi

            tas=('learning' 'learnt' 'words' 'sentences' 'marks')
            for ta in "${tas[@]}"; do
                tpc_db 4 $ta list "${trgt}"
            done
            data_delete "${trgt}"
            if [ -r "${DS:-}/practice/consolidation.sh" ]; then
                source "${DS:-}/practice/consolidation.sh"
                practice_schema_ensure "${DC_tlt}/tpc" >/dev/null 2>&1 || :
                practice_evidence_invalidate "${DC_tlt}/tpc" "${trgt}" >/dev/null 2>&1 || :
                practice_origin_delete "${DC_tlt}/tpc" "${trgt}" >/dev/null 2>&1 || :
            fi

            if [[ $(wc -l < "${DC_tlt}/data") -lt 200 ]] \
            && [ -e "${DC_tlt}/lk" ]; then
                rm -f "${DC_tlt}/lk"; fi
            if [ -e "${DC_tlt}/feeds" ]; then
                echo "${trgt}" >> "${DC_tlt}/exclude"
            fi
            
            "$DS/ifs/tls.sh" colorize 1 &
        fi
    fi
    f_lock 3 "$DT/ps_lk" & return 0
}

note_data_replace_grmr() { # $1=archivo $2=línea $3=valor viejo $4=valor nuevo
    local _file="${1}" _pos="${2}" _old="${3}" _new="${4}" _tmp
    [[ "${_pos}" =~ ^[0-9]+$ ]] || return 1
    _tmp="${_file}.grmr.$$"
    awk -v pos="${_pos}" -v old="${_old}" -v val="${_new}" '
        NR == pos {
            tag = "grmr{"
            i = index($0, tag)
            if (i > 0) {
                start = i + length(tag)
                rest = substr($0, start)
                j = index(rest, "}")
                if (j > 0 && substr(rest, 1, j - 1) == old) {
                    $0 = substr($0, 1, i - 1) tag val "}" substr(rest, j + 1)
                }
            }
        }
        { print }
    ' "${_file}" > "${_tmp}" || { rm -f "${_tmp}"; return 1; }
    mv -f "${_tmp}" "${_file}"
}

note_grmr_rename() { # $1=grmr $2=nombre antiguo $3=nombre nuevo
    local _g="${1}" _old="${2}" _new="${3}" _ore _nrep
    [ -n "${_g}" ] || { printf '%s' "${_g}"; return 0; }
    # El GRMR numérico no contiene palabras: no se reescribe al renombrar.
    if declare -F grmr_is_numeric >/dev/null 2>&1 && grmr_is_numeric "${_g}"; then
        printf '%s' "${_g}"
        return 0
    fi
    if [ "${_g}" = "${_old}" ]; then
        printf '%s' "${_new}"
        return 0
    fi
    _ore="$(printf '%s' "${_old}" | sed 's/[][\.^$*+?(){}|#]/\\&/g')"
    _nrep="$(printf '%s' "${_new}" | sed 's/[\\&#]/\\&/g')"
    printf '%s' "${_g}" | sed "s#\([^[:alnum:]_]\|^\)${_ore}\([^[:alnum:]_]\|$\)#\\1${_nrep}\\2#g"
}

note_identity_abort() {
    [ "${IDIOMIND_NONINTERACTIVE:-0}" = 1 ] && return 0
    msg "$(gettext "Cannot identify this note unambiguously. No changes were made.")\n" \
        dialog-warning "$(gettext "Information")" &
}

edit_item() {
    [ -z ${2} ] || [ -z ${3} ] && exit 1
    rename_txn_recover_topic "$DC_tlt" "$DM_tlt" >/dev/null 2>&1 || :
    list=${2}; item_pos=${3}; text_missing=${4}
    item_state_id="${5:-}"; item_data_id="${6:-}"
    if [ ${list} = 1 ]; then
        index_1="$(tpc_db 5 learning)"
        index_2="$(tpc_db 5 learnt)"
        [ ${item_pos} -lt 1 ] && item_pos=${cfg1}
    elif [ ${list} = 2 ]; then
        index_1="$(tpc_db 5 learnt)"
        index_2="$(tpc_db 5 learning)"
        [ ${item_pos} -lt 1 ] && item_pos=${cfg2}
    fi
    if [ -z "${item_state_id}" ] && declare -F note_state_rowid >/dev/null 2>&1; then
        item_state_id="$(note_state_rowid "${list}" "${item_pos}" 2>/dev/null)"
    fi
    if declare -F note_data_rowid >/dev/null 2>&1; then
        if [ -z "${item_state_id}" ]; then
            note_identity_abort
            exit 1
        fi
        _resolved_did="$(note_data_rowid "${list}" "${item_state_id}" 2>/dev/null)"
        _resolved_rc=$?
        if [ "${_resolved_rc}" -ne 0 ] || ! [[ "${_resolved_did}" =~ ^[0-9]+$ ]]; then
            note_identity_abort
            exit 1
        fi
        if [[ "${item_data_id}" =~ ^[0-9]+$ ]] && [ "${item_data_id}" != "${_resolved_did}" ]; then
            note_identity_abort
            exit 1
        fi
        item_data_id="${_resolved_did}"
    fi
    if [[ "${item_data_id}" =~ ^[0-9]+$ ]]; then
        item_trgt="$(sqlite3 "$tpcdb" "select trgt from Data where rowid=${item_data_id};" 2>/dev/null)"
    fi
    [ -n "${item_trgt}" ] || item_trgt="$(sed -n ${item_pos}p <<< "${index_1}")"
    if [[ "${item_data_id}" =~ ^[0-9]+$ ]] && \
       declare -F note_data_line_from_rowid >/dev/null 2>&1; then
        edit_pos="$(note_data_line_from_rowid "${item_data_id}" 2>/dev/null)"
        if ! [[ "${edit_pos}" =~ ${numer} ]]; then
            note_identity_abort
            exit 1
        fi
    else
        edit_pos=$(grep -Fon -m 1 "trgt{${item_trgt}}" "${DC_tlt}/data" |sed -n 's/^\([0-9]*\)[:].*/\1/p')
        if ! [[ ${edit_pos} =~ ${numer} ]]; then
            edit_pos="$(awk 'match($0,v){print NR; exit}' v="trgt{${item_trgt}}" "${DC_tlt}/data")"
        fi
    fi
    export item_state_id item_data_id
    if ! [[ ${edit_pos} =~ ${numer} ]]; then $DS/vwr.sh ${list} "${trgt}" 1 & exit; fi
    get_item "$(sed -n ${edit_pos}p "${DC_tlt}/data")"

    [ -z "${cdid}" ] && cdid=""
    export query="$(sed "s/'/ /g" <<< "${trgt}")"
    mod_index=0; tomodify=0; colorize_run=0; transl_mark=0
    if ((stts>=1 && stts<=10)); then

    tpcs="$(cdb "${shrdb}" 5 topics)"
    tpcs="$(grep -vFx "${tpe}" <<< "$tpcs" |tr "\\n" '!' |sed 's/\!*$//g')"
    export tpc_list="${tpc}!${tpcs}"
    fi
    _del_ids=""
    [[ "${item_data_id}" =~ ^[0-9]+$ ]] && _del_ids=" ${item_data_id} ${list}"
    [[ "${item_state_id}" =~ ^[0-9]+$ ]] && _del_ids="${_del_ids} ${item_state_id}"
    export cmd_delete="$DS/mngr.sh delete_item \"${tpc}\"${_del_ids}" \
    cmd_image="$DS/ifs/tls.sh set_image "\"${tpc}\"" ${cdid}" \
    cmd_def="'$DS/ifs/tls.sh' 'find_def' "\"${trgt}\""" \
    cmd_trad="'$DS/ifs/tls.sh' 'find_trad' "\"${trgt}\"""

    [ -z "${item}" ] && exit 1
    if [ ${text_missing} != 0 ]; then
        type=${text_missing}
    fi
    temp="...."
    if [[ "${srce}" = "${temp}" ]]; then
        if [ -e "$DT/${trgt}.edit" ]; then
            msg_4 "$(gettext "Please wait until the current process is finished.")" \
            "face-worried" "$(gettext "OK")" "$(gettext "Stop")" \
            "$(gettext "Wait")" "$DT/${trgt}.edit"
            if [ $? = 1 ]; then
                srce=""; transl_mark=1; rm -f "$DT/${trgt}.edit"
            else 
                $DS/vwr.sh ${list} "${trgt}" ${item_pos} & exit 1
            fi
        else
            srce=""; transl_mark=1
        fi
    fi
    if [ -e "${DM_tlt}/$cdid.mp3" ]; then
        audf="${DM_tlt}/$cdid.mp3"
    else
        audf="${DM_tls}/audio/${trgt,,}.mp3"
    fi
    if [ ${type} = 1 ]; then
        edit_dlg1="$(gui_edit_word)"
    elif [ ${type} = 2 ]; then
        edit_dlg2="$(gui_edit_sentence)"
    fi
    ret=$?
        if [ -z "${edit_dlg1}" ] && [ -z "${edit_dlg2}" ]; then
            item_pos=$((item_pos-1))
        fi
        if [ ${ret} -eq 0 ] || [ ${ret} -eq 2 ]; then
        
            include "$DS/ifs/extensions/add"
            dlaud=$(cdb ${cfgdb} 1 opts dlaud) 

            if [ ${type} = 1 ]; then
                edit_dlg="${edit_dlg1}"
                trgt_mod="$(clean_9 "$(cut -d "|" -f1 <<< "${edit_dlg}")")"
                srce_mod="$(clean_9 "$(cut -d "|" -f2 <<< "${edit_dlg}")")"
                exmp_mod="$(clean_2 "$(cut -d "|" -f5 <<< "${edit_dlg}")")"
                defn_mod="$(clean_2 "$(cut -d "|" -f6 <<< "${edit_dlg}")")"
                note_mod="$(clean_2 "$(cut -d "|" -f11 <<< "${edit_dlg}")")"
                tpc_mod="$(cut -d "|" -f3 <<< "${edit_dlg}")"
                audf_mod="$(cut -d "|" -f9 <<< "${edit_dlg}")"
                mark_mod="$(cut -d "|" -f10 <<< "${edit_dlg}")"
                type_mod="$(cut -d "|" -f12 <<< "${edit_dlg}")"
                [ "${type_mod}" = TRUE ] && type_mod=2 || type_mod=1
                case "${tpc_mod}" in ''|'(null)') tpc_mod="${tpc}" ;; esac
                grmr_mod="${grmr}"
                wrds_mod="${wrds}"
            elif [ ${type} = 2 ]; then
                edit_dlg="${edit_dlg2}"
                trgt_mod="$(clean_2 "$(cut -d "|" -f3 <<< "${edit_dlg}")")"
                srce_mod="$(clean_2 "$(cut -d "|" -f4 <<< "${edit_dlg}")")"
                note_mod="$(clean_2 "$(cut -d "|" -f5 <<< "${edit_dlg}")")"
                audf_mod="$(cut -d "|" -f8 <<< "${edit_dlg}")"
                tpc_mod="$(cut -d "|" -f7 <<< "${edit_dlg}")"
                case "${tpc_mod}" in ''|'(null)') tpc_mod="${tpc}" ;; esac
                mark_mod="$(cut -d "|" -f1 <<< "${edit_dlg}")"
                type_mod="$(cut -d "|" -f2 <<< "${edit_dlg}")"
                exmp_mod="${exmp}"
                defn_mod="${defn}"
                grmr_mod="${grmr}"
                wrds_mod="${wrds}"
                [ "${type_mod}" = TRUE ] && type_mod=1
                [ "${type_mod}" = FALSE ] && type_mod=2
                [ -z "${type_mod}" ] && type_mod=2
            fi
            if [ "${trgt_mod}" != "${trgt}" ] && [ ! -z "${trgt_mod##+([[:space:]])}" ]; then
                trgt_mod="$(sed -e 's|/|\/|g' <<< "$trgt_mod")"
                if [ ${text_missing} != 0 ]; then trgt="${item_trgt}"; fi
                if ! rename_txn_begin "$DC_tlt" "$DM_tlt" "$trgt" "$trgt_mod" "$type" "$cdid" \
                    "${item_data_id}" "${list}" "${item_state_id}"; then
                    echo "rename: could not create recovery snapshot" >&2
                    exit 1
                fi
                if [[ "${item_data_id}" =~ ^[0-9]+$ ]] && \
                   [[ "${item_state_id}" =~ ^[0-9]+$ ]]; then
                    if ! index_edit_row "${tpc}" "${list}" "${item_state_id}" \
                        "${item_data_id}" "${type}" "${type_mod}"; then
                        rename_txn_rollback "$DC_tlt" "$DM_tlt" >/dev/null 2>&1 || :
                        echo "rename: could not update the selected typed list" >&2
                        exit 1
                    fi
                else
                    index edit "${tpc}"
                fi
                sed -i "${edit_pos}s|trgt{${trgt}}|trgt{${trgt_mod}}|;
                ${edit_pos}s|srce{${srce}}|srce{$temp}|g" "${DC_tlt}/data"
                grmr_mod="$(note_grmr_rename "${grmr}" "${trgt}" "${trgt_mod}")"
                grmr_rename_mod="${grmr_mod}"
                mod_index=1; colorize_run=1; tomodify=1
            fi
            if [ "${mark}" != "${mark_mod}" ]; then
                # La marca se aplica por identidad dentro de la transacción;
                # no se vuelve a localizar la nota por el nombre antiguo.
                colorize_run=1; tomodify=1
            fi
            [[ "${transl_mark}" = 1 ]] && srce="$temp"
            [ "${type}" != "${type_mod}" ] && tomodify=1
            [ "${srce}" != "${srce_mod}" ] && tomodify=1
            [ "${exmp}" != "${exmp_mod}" ] && tomodify=1
            [ "${defn}" != "${defn_mod}" ] && tomodify=1
            [ "${note}" != "${note_mod}" ] && tomodify=1
            [ "${mark}" != "${mark_mod}" ] && tomodify=1
            [ "${audf}" != "${audf_mod}" ] && tomodify=1
            [ "${tpc}" != "${tpc_mod}" ] && tomodify=1 && item_pos=$((item_pos+1))

            if [ ${tomodify} = 1 ]; then
            txn_old="${trgt}"; txn_new="${trgt_mod}"
            translation_failed=0
            
            ( trap 'rc=$?; if [ "${rc}" -ne 0 ]; then rename_txn_rollback "$DC_tlt" "$DM_tlt"; fi' EXIT
              trap 'exit 1' HUP INT TERM
              if [ ${mod_index} = 1 ]; then
                    DT_r=$(mktemp -d "$DT/XXXXXX"); > "$DT/${trgt_mod}.edit"
                    
                    if [ ${type_mod} = 1 ]; then
                        srce_mod="$(clean_9 "$(translate "${trgt_mod}" $lgt $lgs)")"
                        if [ -n "${srce_mod}" ]; then
                            audio="${trgt_mod,,}"
                            [[ ${dlaud} = TRUE ]] && tts_word "${audio}" "$DT_r"
                        else
                            srce_mod="${srce}"
                            translation_failed=1
                        fi
                        srce="$temp"
                    elif [ ${type_mod} = 2 ]; then
                        srce_mod="$(clean_2 "$(translate "${trgt_mod}" $lgt $lgs)")"
                        if [ -n "${srce_mod}" ]; then
                            db="$DS/default/dicts/$lgt"
                            export DT_r; sentence_p 2
                            [[ ${dlaud} = TRUE ]] && fetch_audio "${aw}" "${bw}"
                            # D5: conservar las etiquetas de grmr existentes y
                            # actualizar sólo la referencia al nombre; sentence_p
                            # sigue actualizando wrds, pero no reemplaza grmr.
                            grmr_mod="${grmr_rename_mod:-${grmr_mod}}"
                        else
                            srce_mod="${srce}"
                            translation_failed=1
                        fi
                        srce="$temp"
                    fi
                fi
                # El cdid de una nota existente no se recalcula: solo se
                # genera cuando falta (notas heredadas sin identificador).
                if [ -n "${cdid}" ]; then
                    cdid_mod="${cdid}"
                else
                    cdid_mod="$(set_name_file ${type_mod} "${trgt_mod}" "${srce_mod}" \
                    "${exmp_mod}" "${defn_mod}" "${note_mod}" "${wrds_mod}" "${grmr_mod}")"
                fi
                if [ "${tpc}" = "${tpc_mod}" ]; then
                    rename_txn_track_media "$DM_tlt" "$DM_tlt/$cdid_mod.mp3" || exit 1
                    rename_txn_track_media "$DM_tlt" "$DM_tlt/images/${trgt_mod,,}.jpg" || exit 1
                fi
                if [ "${tpc}" != "${tpc_mod}" ]; then
                    if [ "${audf}" != "${audf_mod}" ]; then
                        if [ ${type_mod} = 1 ]; then
                            rename_txn_track_media "$DM_tlt" "${DM_tls}/audio/${trgt_mod,,}.mp3" || exit 1
                            cp -f "${audf_mod}" "${DM_tls}/audio/${trgt_mod,,}.mp3"
                        elif [ ${type_mod} = 2 ]; then
                            cp -f "${audf_mod}" "$DM_tl/${tpc_mod}/$cdid_mod.mp3"; fi
                    else
                        if [ ${type_mod} = 2 ]; then
                            [ -e "${DM_tlt}/$cdid.mp3" ] && \
                            mv -f "${DM_tlt}/$cdid.mp3" "$DM_tl/${tpc_mod}/$cdid_mod.mp3"
                        elif [ ${type_mod} = 1 ]; then
                            [ -e "${DM_tlt}/$cdid.mp3" ] && \
                            mv -f "${DM_tlt}/$cdid.mp3" "$DM_tl/${tpc_mod}/$cdid_mod.mp3"; fi
                    fi
                    [ -e "${DM_tlt}/images/${trgt,,}.jpg" ] && \
                    mv -f "${DM_tlt}/images/${trgt,,}.jpg" \
                    "$DM_tl/${tpc_mod}/images/${trgt_mod,,}.jpg"
                    if [[ "${item_data_id}" =~ ^[0-9]+$ ]] && \
                       [[ "${item_state_id}" =~ ^[0-9]+$ ]]; then
                        "$DS/mngr.sh" delete_item_ok "${tpc}" "${trgt}" \
                            "${item_data_id}" "${list}" "${item_state_id}" || exit 1
                    else
                        "$DS/mngr.sh" delete_item_ok "${tpc}" "${trgt}" || exit 1
                    fi
                    trgt="${trgt_mod}"; srce="${srce_mod}"; tpe="${tpc_mod}"
                    exmp="${exmp_mod}"; defn="${defn_mod}"; note="${note_mod}"
                    wrds="${wrds_mod}"; grmr="${grmr_mod}";
                    mark="${mark_mod}"; link="${link_mod}"; cdid="${cdid_mod}"
                    imag="${imag_mod:-${imag}}"; refr="${refr:-}"; tags="${tags:-}"
                    index ${type_mod}; unset type trgt srce exmp defn note wrds grmr mark cdid
                elif [ "${tpc}" = "${tpc_mod}" ]; then
                    cfg0="${DC_tlt}/data"
                    if ! [[ "${item_data_id}" =~ ^[0-9]+$ ]]; then
                        edit_pos=$(grep -Fon -m 1 "trgt{${trgt_mod}}" "${cfg0}" |sed -n 's/^\([0-9]*\)[:].*/\1/p')
                        if ! [[ ${edit_pos} =~ ${numer} ]]; then 
                            edit_pos="$(awk 'match($0,v){print NR; exit}' v="trgt{${trgt_mod}}" "${cfg0}")"
                            if ! [[ ${edit_pos} =~ ${numer} ]]; then $DS/vwr.sh ${list} "${trgt}" 1 & exit; fi
                        fi
                    fi
                    sed -i "${edit_pos}s|type{$type}|type{$type_mod}|;
                    ${edit_pos}s|srce{$srce}|srce{$srce_mod}|;
                    ${edit_pos}s|exmp{$exmp}|exmp{$exmp_mod}|;
                    ${edit_pos}s|defn{$defn}|defn{$defn_mod}|;
                    ${edit_pos}s|note{$note}|note{$note_mod}|;
                    ${edit_pos}s|wrds{$wrds}|wrds{$wrds_mod}|;
                    ${edit_pos}s|mark{$mark}|mark{$mark_mod}|;
                    ${edit_pos}s|cdid{$cdid}|cdid{$cdid_mod}|g" "${cfg0}"
                    if [ "${grmr}" != "${grmr_mod}" ]; then
                        note_data_replace_grmr "${cfg0}" "${edit_pos}" "${grmr}" "${grmr_mod}" || exit 1
                    fi
                    # trgt is still the pre-rename name here. Pass it as the
                    # locator so Data is updated before the old row disappears.
                    if [[ "${item_data_id}" =~ ^[0-9]+$ ]] && \
                       declare -F data_update_row >/dev/null 2>&1; then
                        data_update_row "${item_data_id}" "${trgt_mod}" "${srce_mod}" \
                        "${exmp_mod}" "${defn_mod}" "${note_mod}" "${wrds_mod}" \
                        "${grmr_mod}" "${tags}" "${mark_mod}" "${refr}" "${imag}" \
                        "${link}" "${cdid_mod}" "${type_mod}"
                    else
                        data_update "${trgt_mod}" "${srce_mod}" "${exmp_mod}" "${defn_mod}" \
                        "${note_mod}" "${wrds_mod}" "${grmr_mod}" "${tags}" "${mark_mod}" \
                        "${refr}" "${imag}" "${link}" "${cdid_mod}" "${type_mod}" "${trgt}"
                    fi
                    
                    if [ "${audf}" != "${audf_mod}" ]; then
                        if [ ${type_mod} = 1 ]; then
                            rename_txn_track_media "$DM_tlt" "${DM_tls}/audio/${trgt_mod,,}.mp3" || exit 1
                            cp -f "${audf_mod}" "${DM_tls}/audio/${trgt_mod,,}.mp3"
                        elif [ ${type_mod} = 2 ]; then
                            [ -e "${DM_tlt}/$cdid.mp3" ] && rm "${DM_tlt}/$cdid.mp3"
                            cp -f "${audf_mod}" "${DM_tlt}/$cdid_mod.mp3"; fi
                    else
                        if [ ${type_mod} = 2 ]; then
                            [ -e "${DM_tlt}/$cdid.mp3" ] && \
                            mv -f "${DM_tlt}/$cdid.mp3" "${DM_tlt}/$cdid_mod.mp3"
                        elif [ ${type_mod} = 1 ]; then
                            [ -e "${DM_tlt}/$cdid.mp3" ] && \
                            mv -f "${DM_tlt}/$cdid.mp3" "${DM_tlt}/$cdid_mod.mp3"; fi
                    fi
                fi
                if [ ${type} != ${type_mod} ] && [ "${tpc}" = "${tpc_mod}" ] && \
                   [ "${mod_index}" -eq 0 ]; then
                    if [[ "${item_data_id}" =~ ^[0-9]+$ ]]; then
                        index_edit_type_row "${tpc}" "${item_data_id}" \
                            "${trgt}" "${trgt_mod}" "${type}" "${type_mod}" \
                            "${item_state_id}" || exit 1
                    else
                        if [ ${type_mod} = 1 ]; then
                            tpc_db 4 sentences list "${trgt_mod}"
                            tpc_db 2 words list "${trgt_mod}"
                        elif [ ${type_mod} = 2 ]; then
                            tpc_db 4 words list "${trgt_mod}"
                            tpc_db 2 sentences list "${trgt_mod}"
                        fi
                    fi
                fi

                # marks es un agregado por nombre; Data.mark conserva el
                # estado individual. Reconciliar sólo los nombres afectados,
                # dentro de la transacción de renombrado si existe.
                if [ "${tpc}" = "${tpc_mod}" ]; then
                    note_mark_sync_name "${DC_tlt}/tpc" "${txn_old}" || exit 1
                fi
                note_mark_sync_name "${DC_tlt}/tpc" "${txn_new}" || exit 1

                if [ -e "${DM_tlt}/images/${trgt,,}.jpg" ]; then
                    _old_other_img="$(sqlite3 "$tpcdb" "select count(*) from Data where trgt='${trgt//\'/\'\'}' and rowid<>${item_data_id:-0};" 2>/dev/null)"
                    if [ "${_old_other_img:-0}" -gt 0 ] 2>/dev/null; then
                        cp -f "${DM_tlt}/images/${trgt,,}.jpg" \
                            "${DM_tlt}/images/${trgt_mod,,}.jpg"
                    else
                        mv -f "${DM_tlt}/images/${trgt,,}.jpg" \
                            "${DM_tlt}/images/${trgt_mod,,}.jpg"
                    fi
                fi
                cleanups "$DT_r" "$DT/${trgt_mod}.edit"
                if [ ${mod_index} = 1 ]; then
                    if [[ "${item_data_id}" =~ ^[0-9]+$ ]] && \
                       declare -F rename_txn_validate_row >/dev/null 2>&1; then
                        rename_txn_validate_row "$DC_tlt" "$DM_tlt" "$txn_old" "$txn_new" \
                            "${item_data_id}" "${list}" "${item_state_id}" || exit 1
                    else
                        rename_txn_validate "$DC_tlt" "$DM_tlt" "$txn_old" "$txn_new" || exit 1
                    fi
                    rename_txn_commit "$DM_tlt" || exit 1
                fi
                if [ "${translation_failed}" = 1 ] && command -v notify-send >/dev/null 2>&1; then
                    notify-send -i idiomind "$(gettext "Idiomind")" \
                    "$(gettext "There was a problem with the translation; some items were not translated correctly.")" \
                    -t 8000 >/dev/null 2>&1 &
                fi
                trap - EXIT
            ) &
            
                if [ "$defn" != "$defn_mod" ]; then
                    if [ -n "${defn_mod}" ]; then
                        sqlite3 ${tlngdb} \
                        "update Words set Definition='${defn_mod}'\
                         where Word='${trgt}';"
                    fi
                fi
                if [ "$exmp" != "$exmp_mod" ]; then
                    if [ -n "${exmp_mod}" ]; then
                        sqlite3 ${tlngdb} \
                        "update Words set Example='${exmp_mod}'\
                         where Word='${trgt}';"
                    fi
                fi
            fi

            if [ ${type} != ${type_mod} ] && [ ${type_mod} = 1 ]; then
                colorize_run=1
                ( img_word "${trgt}" "${srce}" ) fi &
                
            if [ ${colorize_run} = 1 ]; then 
                sleep 2 && "$DS/ifs/tls.sh" colorize 1 &
            fi

            if [ $ret -eq 2 ]; then $DS/mngr.sh edit ${list} $((item_pos+1)) &
            elif [ $ret -eq 0 ]; then 
                [ ${tomodify} = 1 ] && [ $ret -eq 0 ] && sleep 0.2
                $DS/vwr.sh ${list} "${trgt}" ${item_pos} & 
            fi
        else
            "$DS/vwr.sh" ${list} "${trgt}" ${item_pos} &
        fi
        exit 0
        
} >/dev/null 2>&1


edit_list_cmds() {
    if grep -o -E 'ja|zh-cn|ru' <<< "${lgt}"; then c=c; else c=w; fi
    direc="$DM_tl/${2}/.conf"
    if [ -e "$DT/transl_batch_out" ]; then
        msg_4 "$(gettext "Please wait until the current process is finished.")" \
        "face-worried" "$(gettext "OK")" "$(gettext "Stop")" \
        "$(gettext "Wait")" "$DT/transl_batch_out"
        ret=$?
        if [ $ret -eq 1 ]; then 
            cleanups "$DT/transl_batch_out"
        else
            return 1
        fi
    fi
    if [ $1 -eq 0 ] || [ $1 -eq 2 ] || [ $1 -eq 4 ]; then
        if [ $1 -eq 0 ]; then 
            cmd=cat && invrt_msg=FALSE
        elif [ $1 -eq 2 ]; then 
            cmd=tac && invrt_msg=TRUE
            mv -f "$DT/list_input" "$DT/list_output"
        elif [ $1 -eq 4 ]; then
            cmd=cat && invrt_msg=FALSE
            mv -f "$DT/list_input" "$DT/list_output"
        fi
        
        include "$DS/ifs/extensions/add"
        dlaud=$(cdb ${cfgdb} 1 opts dlaud) 
        n=1; f_lock 1 "$DT/el_lk"
        
        learn="$(tpc_db 5 learning)"; leart="$(tpc_db 5 learnt)"
        tpc_db 6 'learning'; tpc_db 6 'learnt'; tpc_db 6 'words'; tpc_db 6 'sentences'
        
        $cmd "$DT/list_output" |sed '/^$/d;/(null)/d' |while read -r trgt; do
            if grep -F -m 1 "trgt{${trgt}}" "${direc}/data"; then
                item="$(grep -F -m 1 "trgt{${trgt}}" "${direc}/data" |sed 's/}/}\n/g')"
                get_item "${item}"
                if [ $1 -eq 4 ]; then
                    [ $(wc -$c <<< "${trgt}") -lt 5 ] && type=1
                fi

                if [ ${type} = 1 ]; then
                    tpc_db 8 words list "$trgt"
                elif [ ${type} = 2 ]; then
                    tpc_db 8 sentences list "$trgt"
                fi
                if grep -Fxo "${trgt}" <<< "${leart}"; then
                    tpc_db 8 learnt list "$trgt"
                fi
                if grep -Fxo "${trgt}" <<< "${learn}"; then
                    tpc_db 8 learning list "$trgt"
                fi
            else
                unset_item
                if [[ $(wc -$c <<< "${trgt}") = 1 ]]; then
                    tpc_db 8 words list "$trgt"; type=1
                else 
                    tpc_db 8 sentences list "$trgt"; type=2
                fi
                tpc_db 8 learning list "$trgt"
                temp="...."; grmr="${trgt}"; srce="${temp}"
                echo "${trgt}" >> "$DT/items_to_add"
            fi
            
            eval newline="$(sed -n 2p "$DS/default/vars")"
            echo "${newline}" >> "$DT/new_data"
            let n++
        done

        mv -f "$DT/new_data" "${direc}/data"

        if [ -d "$DM_tl/${2}" ] && [ $(wc -l < "${direc}/data") -ge 1 ]; then
            while read -r fname; do
                cdid=$(basename "${fname}" |sed "s/\(.*\).\{4\}/\1/" |tr -d '.')
                if ! grep "${cdid}" "${direc}/data"; then
                    cleanups "${fname}"
                fi
            done < <(find "$DM_tl/${2}"/*.mp3)
            while read -r fname; do
                trgt=$(basename "${fname}" |sed "s/\(.*\).\{4\}/\1/" |tr -d '.')
                if ! grep "trgt{${trgt^}}" "${direc}/data"; then
                    cleanups "${fname}"
                fi
            done < <(find "$DM_tl/${2}/images"/*.jpg)
        fi
        if [[ "$(echo "${learnt}${learn}" |wc -l)" -lt 1 ]]; then
        > "${direc}/data"; fi
        "$DS/ifs/tls.sh" colorize 1
        f_lock 3 "$DT/el_lk"
        if [ -e "$DT/items_to_add" ]; then
            invrt_msg=FALSE
            export DT_r=$(mktemp -d "$DT/XXXXXX")
            temp="...."
            
            while read -r trgt; do
                pos=$(grep -Fon -m 1 "trgt{${trgt}}" "${direc}/data" \
                |sed -n 's/^\([0-9]*\)[:].*/\1/p')
                if ! [[ ${pos} =~ ${numer} ]]; then
                    pos="$(awk 'match($0,v){print NR; exit}' v="trgt{${trgt}}" "${direc}/data")"
                fi
                item="$(sed -n ${pos}p "${direc}/data" |sed 's/}/}\n/g')"
                type=$(grep -oP '(?<=type{).*(?=})' <<< "${item}")
                cdid=$(grep -oP '(?<=cdid{).*(?=})' <<< "${item}")
                trgt_mod="${trgt}"; grmr="${trgt}"; srce="$temp"
                > "$DT/${trgt}.edit"
                
                if [ ${type} = 1 ]; then
                    srce_mod="$(clean_9 "$(translate "${trgt}" $lgt $lgs)")"
                    [ -z "${srce_mod}" ] && internet
                    audio="${trgt,,}"
                    [[ ${dlaud} = TRUE ]] && tts_word "${audio}" "$DT_r"
                
                elif [ ${type} = 2 ]; then
                    srce_mod="$(clean_2 "$(translate "${trgt}" $lgt $lgs)")"
                    [ -z "${srce_mod}" ] && internet
                    db="$DS/default/dicts/$lgt"
                    export DT_r; sentence_p 2
                    [[ ${dlaud} = TRUE ]] && fetch_audio "${aw}" "${bw}"
                fi
                if [ -n "${cdid}" ]; then
                    cdid_mod="${cdid}"
                else
                    cdid_mod="$(set_name_file ${type} "${trgt}" "${srce_mod}" \
                    "${exmp}" "${defn}" "${note}" "${wrds_mod}" "${grmr_mod}")"
                fi
                
                if [ ${type} = 2 ] && [ ${dlaud} = TRUE ]; then cd "$DT_r"
                tts_sentence "${trgt}" "$DT_r" "${DM_tlt}/$cdid_mod.mp3"; fi
                
                sed -i "${pos}s|srce{$srce}|srce{$srce_mod}|;
                ${pos}s|wrds{$wrds}|wrds{$wrds_mod}|;
                ${pos}s|grmr{$trgt}|grmr{$grmr_mod}|;
                ${pos}s|cdid{$cdid}|cdid{$cdid_mod}|g" "${direc}/data"
                cleanups "$DT/${trgt}.edit"
            done < "$DT/items_to_add"
        fi
    fi
    cleanups "$DT/list_output" "$DT/list_input" \
    "$DT/items_to_add" "$DT_r" "$DT/act_restfile" "$DT/edit_list_more"
    idiomind tasks
    return 1
    
} >/dev/null 2>&1


edit_list_more() {
    gui_edit_backups "$@"
} >/dev/null 2>&1


edit_list_dlg() {
    direc="$DM_tl/${2}/.conf"
    
    if [ -e "$DT/items_to_add" ] || [ -e "$DT/el_lk" ]; then
        if [ -e "$DT/items_to_add" ]; then
            msg_4 "$(gettext "Please wait until the current process is finished.")" \
            "face-worried" "$(gettext "OK")" "$(gettext "Stop")" \
            "$(gettext "Wait")" "$DT/items_to_add"
            ret=$?
        elif [ -e "$DT/el_lk" ]; then
            msg_4 "$(gettext "Please wait until the current process is finished.")" \
            "face-worried" "$(gettext "OK")" "$(gettext "Stop")" \
            "$(gettext "Wait")" "$DT/el_lk"
            ret=$?
        fi
        if [ $ret -eq 1 ]; then 
            cleanups "$DT/items_to_add" "$DT/el_lk"
        else 
            return 1
        fi
    fi
    if [ -e "$DC_s/elist_first_run" ]; then 
        "$DS/ifs/tls.sh" first_run edit_list &
    fi
    cleanups "$DT/list_output"; > "$DT/list_input"
    
    lns=$(cat "${direc}/data" |wc -l)
    (n=1; echo "#"; cat "${direc}/data" | while read -r item_; do
        item="$(sed 's/}/}\n/g' <<< "${item_}")"
        trgt="$(grep -oP '(?<=trgt{).*(?=})' <<< "${item}")"
        [ -n "${trgt}" ] && echo "${trgt}" >> "$DT/list_input"
        let n++; echo $((100*n/lns-1))
    done ) | gui_edit_progress "progress"

    gui_edit_list < "$DT/list_input" > "$DT/list_output"
    ret=$?
    if [ $ret = 0 ]; then
        edit_list_cmds 0 "${tpc}"
    elif [ $ret = 2 ]; then
        $DS/ifs/tls.sh transl_batch
    else
        if [ ! -e "$DT/edit_list_more" ]; then
            cleanups "$DT/list_input" "$DT/list_output"
        fi
    fi
}


restart_topic() {
		
	 msg_2 "<b>\"$tpc\"</b>\n\n$(gettext "Are you sure you want to restart topic status?")\n" \
	 view-refresh "$(gettext "Yes")" "$(gettext "Cancel")" "$(gettext "Confirm")"
  
	if [ $? = 0 ]; then

		yad_kill "yad --editable --list"  "yad --notebook"
		"$DS/stop.sh" 5
		echo 1 > "${DC_tlt}/stts"
		tpc_db 6 'reviews'; tpc_db 6 'learnt'; tpc_db 6 'learning'
		if [ -r "${DS:-}/practice/consolidation.sh" ]; then
			source "${DS:-}/practice/consolidation.sh"
			practice_schema_ensure "${tpcdb}" >/dev/null 2>&1 || :
			sqlite3 "${tpcdb}" "pragma busy_timeout=500;
			delete from Practice_evidence;
			delete from Learned_origin;
			delete from Learned_pending;" >/dev/null 2>&1 || :
		fi
		sqlite3 "${tpcdb}" "pragma busy_timeout=2000; insert into reviews (date1) values ('');"
		
		while read -r item_; do
			item="$(sed 's/}/}\n/g' <<< "${item_}")"
			trgt="$(grep -oP '(?<=trgt{).*(?=})' <<< "${item}")"
			if [ -n "${trgt}" ]; then
				tpc_db 2 learning list "${trgt}"
			fi
		done < "${DC_tlt}/data"
		tpc_db 3 config repass 0
		for n in {1..10}; do
			sqlite3 "${shrdb}" "delete from T${n} where list=\"${tpc}\";"
		done
		"$DS/mngr.sh" mkmn 1
		cleanups "$DT/edit_list_more" "${DC_tlt}/practice"
		"$DS/ifs/tls.sh" colorize 0
		"$DS/ifs/extensions/start/update_tasks.sh" >/dev/null 2>&1 || :
		idiomind topic
	fi

} >/dev/null 2>&1


delete_topic() {
    if [ -z "${tpc}" ]; then exit 1; fi
    if [ "${tpc}" != "${2}" ]; then
        msg "$(gettext "Sorry, this topic is currently not active.")\n " \
        dialog-information "$(gettext "Information")" & exit
    fi
    msg_2 "$(gettext "Are you sure you want to delete this topic?")\n" \
    edit-delete "$(gettext "Yes")" "$(gettext "Cancel")" "$(gettext "Confirm")"
    ret="$?"
    if [ ${ret} -eq 0 ]; then
        f_lock 1 "$DT/rm_lk"
        if [ -f "$DT/n_s_pr" ]; then
            if [ "$(sed -n 1p "$DT/n_s_pr")" = "${tpc}" ]; then
            "$DS/stop.sh" 5; fi
        fi
        if [ -e "$DT/playlck" ]; then
            if [ "$(sed -n 1p "$DT/playlck")" = "${tpc}" ]; then 
            "$DS/stop.sh" 2; fi
        fi
        cleanups "$DM/backup/${tpc}.bk" "$DT/tpe"
        if [ -d "$DM_tl/${tpc}" ]; then cleanups "$DM_tl/${tpc}"; fi
        if [ -d "$DM_tl/${tpc}" ]; then sleep 0.5
            msg "$(gettext "Could not remove the directory:")\n$DM_tl/${tpc}\n$(gettext "You must manually remove it.")" \
            dialog-information "$(gettext "Information")"
        fi
        > "$DC_s/tpc"
        
        for n in {1..10}; do 
            cdb "${shrdb}" 4 T${n} list "${tpc}"
        done
        cdb "${shrdb}" 4 topics list "${tpc}"
        idiomind tasks
        
        yad_kill "yad --editable --list" "yad --text-info " \
        "yad --form " "yad --notebook "
        "$DS/mngr.sh" mkmn 1 &
    fi
    f_lock 3 "$DT/rm_lk" & exit 1
}


rename_topic() {
    source "$DS/ifs/extensions/add/add.sh"
    listt="$(cd ~ && cd "$DM_tl"; find ./ -maxdepth 1 -type d \
    ! -path "./.share"  |sed 's|\./||g'|sed '/^$/d')"
    name="$(clean_3 "${2}")"
    
    if grep -Fxo "${name}" < <(ls "$DS/addons/"); then name="${name} (1)"; fi
    chck="$(grep -Fxo "${name}" <<< "${listt}" |wc -l)"
    
    if [ ! -d "$DM_tl/${tpc}" ]; then exit 1; fi
  
    if [ -e "$DT/n_s_pr" ] && [ "$(sed -n 1p "$DT/n_s_pr")" = "${tpc}" ]; then
        msg "$(gettext "Unable to rename at this time. Please try later ")\n" \
        dialog-warning "$(gettext "Information")" & exit 1
    fi
    if [ -e "$DT/playlck" ] && [ "$(sed -n 1p "$DT/playlck")" = "${tpc}" ]; then
        msg "$(gettext "Unable to rename at this time. Please try later ")\n" \
        dialog-warning "$(gettext "Information")" & exit 1
    fi
    if [ ${#name} -gt 55 ]; then
        msg "$(gettext "Sorry, the new name is too long.")\n" \
        dialog-information "$(gettext "Information")" & exit 1
    fi
    if [ ${chck} -ge 1 ]; then
        for i in {1..50}; do
        chck=$(grep -Fxo "${name} ($i)" <<< "${listt}")
        [ -z "${chck}" ] && break; done
        name="${name} ($i)"
    fi
    if [ -n "${name##+([[:space:]])}" ]; then
        f_lock 1 "$DT/rm_lk"
        mv -f "$DM_tl/${tpc}" "$DM_tl/${name}"
        export DC_tlt="$DM_tl/${name}/.conf"
        tpc_db 3 id name "${name}"
        echo "${name}" > "$DC_s/tpc"
        echo "${name}" > "$DT/tpe"

        for n in {1..10}; do 
            cdb "${shrdb}" 7 T${n} "${name}" "${tpc}"
        done
        cdb "${shrdb}" 7 topics "${name}" "${tpc}"
        idiomind tasks
        
        check_list
        cleanups "$DM_tl/${tpc}" "$DM/backup/${tpc}.bk"
        f_lock 3 "$DT/rm_lk"
        "$DS/mngr.sh" mkmn 0 & exit 1
    fi
}


mark_to_learn_topic() {
	
    [ ! -s "${DC_tlt}/data" ] && exit 1
    if [[ "${3}" != 0 ]]; then
        if [ "${tpc}" != "${2}" ]; then
            msg "$(gettext "Sorry, this topic is currently not active.")\n " \
            dialog-information "$(gettext "Information")" & exit
        fi
    fi
    
    export lns=$(cat "${DC_tlt}/data" |wc -l)
    stts=$(sed -n 1p "${DC_tlt}/stts")
    ! [[ ${stts} =~ ${numer} ]] && stts=1
	count_date_reviews="$(tpc_db 5 reviews |grep -c '[^[:space:]]')"
	
    calculate_review "${tpc}"

    local _rebuild_mode="force-learning"
    if [[ $count_date_reviews -ge 9 ]]; then
        # Un topic que ya alcanzó el criterio de dominio no se reabre.
        # Se consolida en stts=2 y todas las notas quedan en learnt.
        echo 2 > "${DC_tlt}/stts"
        _rebuild_mode="force-learned"
    elif [ $((stts%2)) = 0 ]; then
        echo 6 > "${DC_tlt}/stts"
    else
        echo 5 > "${DC_tlt}/stts"
    fi
    
    if [[ ${3} = 1 ]]; then
        yad_kill "yad --form " "yad --multi-progress " \
        "yad --editable --list" "yad --text-info " "yad --notebook "
    fi
    
    tpc_db 9 config repass ${count_date_reviews}
    export data="${DC_tlt}/data" tpcdb

    if [ -r "${DS:-}/practice/consolidation.sh" ]; then
        source "${DS:-}/practice/consolidation.sh"
        practice_schema_ensure "$tpcdb" >/dev/null 2>&1 || :
        sqlite3 "$tpcdb" "pragma busy_timeout=500;
        delete from Learned_origin;
        delete from Learned_pending;
        update Practice_evidence set active=0;" >/dev/null 2>&1 || :
    fi

    if ! rebuild_learning_lists "$DC_tlt/data" "$tpcdb" "TRUE" "$_rebuild_mode"; then
        printf 'rebuild_learning_lists: %s: %s\n' "${REBUILD_LEARNING_RESULT:-error}" "${REBUILD_LEARNING_MESSAGE:-}" >&2
    fi

    if [ -e "${DC_tlt}/lk" ]; then rm "${DC_tlt}/lk"; fi
    touch "${DM_tlt}"
    ( sleep 1; mv -f "${DC_tlt}/note.bk" "${DC_tlt}/note" ) &
    "$DS/ifs/tls.sh" colorize 1
    "$DS/mngr.sh" mkmn 1 &
    
    for n in {1..10}; do
        sqlite3 ${shrdb} "delete from T${n} where list=\"${tpc}\";"
    done
    idiomind tasks
}

mark_as_learned_topic() {
	
    if [[ "${3}" != 0 ]]; then
        if [ "${tpc}" != "${2}" ]; then
			msg "$(gettext "Sorry, this topic is currently not active.")\n " \
			dialog-information "$(gettext "Information")" & exit
		fi
    fi
    
    [ ! -s "${DC_tlt}/data" ] && exit 1
    stts=$(sed -n 1p "${DC_tlt}/stts")
    ! [[ ${stts} =~ ${numer} ]] && stts=1

    if [ $stts = 1 ] || [ $stts = 5 ] || [ $stts = 6 ]; then

        calculate_review "${tpc}"
        date_current=$(date +%m/%d/%Y)
        count_date_reviews="$(tpc_db 5 reviews |grep -c '[^[:space:]]')"
        ! [[ ${count_date_reviews} =~ ${numer} ]] && count_date_reviews=0


        if [ ${count_date_reviews} -gt 0 ]; then
           
            if [ ${count_date_reviews} -eq 3 ] && [ $((stts%2)) = 1 ]; then # cambiar de fresh to familiar tpc
                stts=$((stts+1))
            fi

			if [ ${count_date_reviews} -gt 8 ]; then
				tpc_db 9 reviews date9 ${date_current}
				echo 2 > "${DC_tlt}/stts"
				mast=FALSE
			else
				mast=FALSE
				count_date_reviews=$((count_date_reviews+1))
				tpc_db 9 reviews date${count_date_reviews} ${date_current}
				
				if [[ $((stts%2)) = 0 ]]; then
					echo 4 > "${DC_tlt}/stts"
				else
					echo 3 > "${DC_tlt}/stts"
				fi
			fi
        else
            tpc_db 9 reviews date1 ${date_current}
            echo 3 > "${DC_tlt}/stts"
        fi
        
        if [ -d "${DC_tlt}/practice" ]; then
            (cd ~ && cd "${DC_tlt}/practice"; rm ./.*; rm ./*
            touch ./log1 ./log2 ./log3)
        fi
    fi

    if [[ ${3} = 1 ]]; then
        yad_kill "yad --form " "yad --editable --list" \
        "yad --text-info " "yad --notebook "
    fi

    export data="${DC_tlt}/data" tpcdb mast

    if [ -r "${DS:-}/practice/consolidation.sh" ]; then
        source "${DS:-}/practice/consolidation.sh"
        practice_schema_ensure "$tpcdb" >/dev/null 2>&1 || :
        sqlite3 "$tpcdb" "pragma busy_timeout=500;
        insert or replace into Learned_origin (note,origin,updated)
        select note,'manual','$(date +%F)' from Learned_pending where origin='manual';
        insert or ignore into Learned_origin (note,origin,updated)
        select trgt,'manual','$(date +%F)' from Data
        where not exists (select 1 from Learned_origin o where o.note=Data.trgt);
        delete from Learned_pending;
        update Practice_evidence set active=0;" >/dev/null 2>&1 || :
    fi

    if ! rebuild_learning_lists "$DC_tlt/data" "$tpcdb" "$mast" "force-learned"; then
        printf 'rebuild_learning_lists: %s: %s\n' "${REBUILD_LEARNING_RESULT:-error}" "${REBUILD_LEARNING_MESSAGE:-}" >&2
    fi
   
    cp -f "${DC_tlt}/note" "${DC_tlt}/note.bk"
    "$DS/mngr.sh" mkmn 1 &
    ( sleep 1; mv -f "${DC_tlt}/note.bk" "${DC_tlt}/note" ) &
    ( sleep 1; "$DS/ifs/tls.sh" colorize 0 ) &
    
    for n in {1..10}; do 
        sqlite3 ${shrdb} "delete from T${n} where list=\"${tpc}\";"
    done
    
    idiomind tasks
}

mark_as_learned_topic_ok() {
    tpc="${2}"
    DM_tlt="$DM_tl/${tpc}"
    DC_tlt="$DM_tl/${tpc}/.conf"
    
    [ ! -s "${DC_tlt}/data" ] && exit 1
    stts=$(sed -n 1p "${DC_tlt}/stts")
    ! [[ ${stts} =~ ${numer} ]] && stts=1

    if [ $stts = 1 ] || [ $stts = 5 ] || [ $stts = 6 ]; then
    
        calculate_review "${tpc}"
        date_current=$(date +%m/%d/%Y)
        count_date_reviews="$(tpc_db 5 reviews |grep -c '[^[:space:]]')"
        ! [[ ${count_date_reviews} =~ ${numer} ]] && count_date_reviews=0
        
        if [ ${count_date_reviews} -gt 0 ]; then
        
            if [ ${count_date_reviews} -eq 3 ] && [ $((stts%2)) = 1 ]; then # cambiar de fresh to familiar tpc
                stts=$((stts+1))
            fi

            if [ ${count_date_reviews} -gt 8 ]; then
				tpc_db 9 reviews date9 ${date_current}
				echo 2 > "${DC_tlt}/stts"
				mast=FALSE
			else
				mast=FALSE
				count_date_reviews=$((count_date_reviews+1))
                tpc_db 9 reviews date${count_date_reviews} ${date_current}
                
                if [[ $((stts%2)) = 0 ]]; then
					echo 4 > "${DC_tlt}/stts"
				else
					echo 3 > "${DC_tlt}/stts"
				fi
            fi
        else
            tpc_db 9 reviews date1 ${date_current}
            echo 3 > "${DC_tlt}/stts"
        fi
        
        if [ -d "${DC_tlt}/practice" ]; then
            (cd ~ && cd "${DC_tlt}/practice"; rm ./.*; rm ./*
            touch ./log1 ./log2 ./log3)
        fi
    fi

    export data="${DC_tlt}/data" tpcdb mast

    if [ -r "${DS:-}/practice/consolidation.sh" ]; then
        source "${DS:-}/practice/consolidation.sh"
        practice_schema_ensure "$tpcdb" >/dev/null 2>&1 || :
        sqlite3 "$tpcdb" "pragma busy_timeout=500;
        insert or replace into Learned_origin (note,origin,updated)
        select note,'manual','$(date +%F)' from Learned_pending where origin='manual';
        insert or ignore into Learned_origin (note,origin,updated)
        select trgt,'auto','$(date +%F)' from Data
        where not exists (select 1 from Learned_origin o where o.note=Data.trgt);
        delete from Learned_pending;
        update Practice_evidence set active=0;" >/dev/null 2>&1 || :
    fi

    if ! rebuild_learning_lists "$DC_tlt/data" "$tpcdb" "$mast" "force-learned"; then
        printf 'rebuild_learning_lists: %s: %s\n' "${REBUILD_LEARNING_RESULT:-error}" "${REBUILD_LEARNING_MESSAGE:-}" >&2
    fi

    cp -f "${DC_tlt}/note" "${DC_tlt}/note.bk"
    ( sleep 1; mv -f "${DC_tlt}/note.bk" "${DC_tlt}/note" ) &
    
    for n in {1..10}; do 
        sqlite3 ${shrdb} "delete from T${n} where list=\"${tpc}\";"
    done
    
    idiomind tasks
}

case "$1" in
    mkmn)
    mkmn "$@" ;;
    delete_item_ok)
    delete_item_ok "$@" ;;
    delete_item)
    delete_item "$@" ;;
    edit)
    edit_item "$@" ;;
    edit_list)
    edit_list_dlg "$@" ;;
    edit_list_cmds)
    edit_list_cmds "$@" ;;
    edit_list_more)
    edit_list_more ;;
    restart-topic)
    restart_topic "$@" ;;
    edit_feeds)
    edit_feeds "$@" ;;
    colorize)
    colorize "$@" ;;
    delete_topic)
    delete_topic "$@" ;;
    rename_topic)
    rename_topic "$@" ;;
    mark_as_learned)
    mark_as_learned_topic "$@" ;;
    mark_as_learned_ok)
    mark_as_learned_topic_ok "$@" ;;
    mark_to_learn)
    mark_to_learn_topic "$@" ;;
esac
