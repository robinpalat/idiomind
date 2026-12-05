#!/bin/bash
# -*- ENCODING: UTF-8 -*-

source /usr/share/idiomind/default/c.conf
source $DS/default/sets.cfg
sz=(440 470)
source "$DS/ifs/cmns.sh"
source "$DS/practice/consolidation.sh"
source "$DS/practice/term_practice.sh"
source "$DS/practice/practice_d_ui.sh"
export -f tpc_db
date_week=$(date +%W |sed 's/^0*//')

if [[ -n "$1" ]]; then
    tpc="$1"
    DM_tlt="$DM_tl/$1"
    DC_tlt="$DM_tlt/.conf"
    stts=$(< "${DC_tlt}/stts")
    tpcdb="$DC_tlt/tpc"
fi
dir_practice="${DC_tlt}/practice"
dir_practices="$DS/practice"
check_dir "$DC_s/logs"
Level="$(cdb "${cfgdb}" 1 opts level)"
case "$Level" in
    0|1) ;;
    *) Level=1 ;;
esac
declare -A prcts=( ['a']='Flashcards' ['b']='Multiple-choice' \
['c']='Recognize Pronunciation' ['d']='Images' ['e']='Listen and Writing Sentences')

if [ -f "${DC_tlt}/slng_err" ]; then
    _iso="$(sed -n 1p "${DC_tlt}/slng_err")"
    for _d in "${!slangs[@]}"; do
        if [ "${slangs[$_d]}" = "$_iso" ]; then slng="$_d"; break; fi
    done
    unset _d _iso
elif [ -f "${DC_tlt}/translations/active" ]; then
    act=$(sed -n 1p "${DC_tlt}/translations/active")
    [ -n "$act" ] && slng="$act"
fi
export -f f_lock

# MP3 realmente accesible para play.sh play_word. Replica las rutas que usa
# el reproductor; no se basa en metadatos ni en el registro de la nota.
has_mp3() {
    local trgt="$1" cdid="$2" w="${1,,}"
    [ -n "${cdid}" ] || return 1
    [ -f "$DT/${cdid}.mp3" ] && return 0
    [ -f "${DM_tlt}/${cdid}.mp3" ] && return 0
    [ -f "$DT/${trgt}.mp3" ] && return 0
    [ -f "${DM_tlt}/${trgt}.mp3" ] && return 0
    [ -f "${DM_tls}/audio/${w}.mp3" ] && return 0
    return 1
}
export -f has_mp3

# Filtra la lista de candidatos de la práctica C contra el MP3 real.
# Solo se basa en la disponibilidad del archivo, no en metadatos.
practice_c_filter_tmp() {
    local list="$1" out="$2" _keep="$DT/c.keep" _trgt _cdid _line
    [ -s "$list" ] || return 0
    : > "$_keep"
    while read -r _trgt; do
        [ -n "$_trgt" ] || continue
        _cdid=""
        while IFS= read -r _line; do
            case "${_line}" in
                *"trgt{${_trgt}}"*)
                    _cdid="${_line#*cdid\{}"
                    _cdid="${_cdid%%\}*}"
                    ;;
            esac
        done < "${list_data}"
        if has_mp3 "$_trgt" "$_cdid"; then
            echo "$_trgt" >> "$_keep"
        elif [ "${3:-}" != "count" ]; then
            echo "$_trgt" >> "${dir_practice}/c.no_audio"
        fi
    done < "$list"
    mv -f "$_keep" "$out"
}

# Canonical practice progress -> numbered icon (images/practice/N.png).
# 1..20 are progress bands; 21 is the completed check. Keep this as the only
# mapping used by score()/stats() so both cannot drift.
function practice_progress_icon() {
    local value="${1:-0}" n=1 c=1
    case "${value}" in ''|*[!0-9]*) value=0 ;; esac
    while [ "${n}" -le 21 ]; do
        if [ "${n}" -eq 21 ]; then
            printf '20'
            return 0
        elif [ "${value}" -le "${c}" ]; then
            printf '%s' "${n}"
            return 0
        fi
        c=$((c + 5))
        n=$((n + 1))
    done
    printf '1'
}

# Count the notes in a C candidate list that have a real MP3, without
# mutating the list. This keeps count_seccion_active_practice aligned with the
# filtered candidate set.
function practice_c_eligible_count() {
    local list="$1" out _n
    [ -f "$list" ] || { printf '0'; return; }
    out="$DT/c.eligible.$$"
    practice_c_filter_tmp "$list" "$out" count >/dev/null 2>&1 || :
    _n="$(grep -Ecv '#|^$' "$out" 2>/dev/null)"
    case "${_n}" in ''|*[!0-9]*) _n=0 ;; esac
    rm -f "$out"
    printf '%s' "${_n}"
}

# Reconcile the session-side practice files with SQLite's canonical Learning
# membership. .0/.1/.2/.3 are session state; notes no longer in Learning are
# removed. .l is derived from the unique .1 lines, and a completed .lock is
# kept only when the section is actually complete (or .0 was removed on
# completion). Every write is atomic and a second run is a no-op.
practice_sync_session_files() {
    local p="$1" tmp _l_valid=0 _l_file=0 _section=0 _learned=0 _line
    local _dest
    [ -f "./${p}.0" ] || :
    if [ -f "$DT/.learn_members.$$" ]; then
        rm -f "$DT/.learn_members.$$"
    fi
    printf '%s
' "${list_learn:-}" | sed '/^$/d' | sort -u > "$DT/.learn_members.$$"
    if [ -f "./${p}.0" ]; then
        tmp="$DT/${p}.sync.$$"
        awk 'NR==FNR{ if($0!="") keep[$0]=1; next } ($0 in keep)'             "$DT/.learn_members.$$" "./${p}.0" > "$tmp" 2>/dev/null || : > "$tmp"
        if cmp -s "./${p}.0" "$tmp"; then
            rm -f "$tmp"
        else
            mv -f "$tmp" "./${p}.0"
        fi
    fi
    rm -f "$DT/.learn_members.$$"

    if [ -f "./${p}.1" ]; then
        _l_file="$(sed 's/^[[:space:]]*//;s/[[:space:]]*$//' "./${p}.1" 2>/dev/null             | sed '/^$/d' | sort -u | wc -l | tr -d ' ')"
        case "${_l_file}" in ''|*[!0-9]*) _l_file=0 ;; esac
    fi
    if [ -f "./${p}.l" ]; then
        _l_valid="$(sed -n '1p' "./${p}.l" 2>/dev/null)"
        case "${_l_valid}" in ''|*[!0-9]*) _l_valid=0 ;; esac
    fi
    # Do not create progress for a session that never ran. If .l exists, its
    # value is repaired from the current .1 set; a missing .l is left absent.
    if [ -f "./${p}.l" ] && [ "$_l_valid" != "$_l_file" ]; then
        printf '%s\n' "$_l_file" > "./${p}.l"
    fi

    if [ -f "./${p}.lock" ] && ! grep -q 'wait' "./${p}.lock" 2>/dev/null; then
        if [ -f "./${p}.0" ]; then
            _section="$(grep -Ecv '#|^$' "./${p}.0" 2>/dev/null)"
            case "${_section}" in ''|*[!0-9]*) _section=0 ;; esac
            _learned="$(sed -n '1p' "./${p}.l" 2>/dev/null)"
            case "${_learned}" in ''|*[!0-9]*) _learned="$_l_file" ;; esac
            if [ "$_section" -gt 0 ] && [ "$_learned" -lt "$_section" ]; then
                rm -f "./${p}.lock"
            fi
        fi
    fi
}

# If a practice was interrupted after writing .session_results/.1/.2/.3 but
# before/while SQLite/logs were updated, replay the existing idempotent
# persistence step. No new session id or evidence is invented: the rows keep
# the session id already present in .session_results.
practice_recover_saved_stats() {
    [ -f "./.session_results" ] || return 0
    save_score >/dev/null 2>&1 || :
    return 0
}

# Distinct R1-known names in the cycle file .1.
function practice_r1_unique_count() { # $1=practice letter
    local p="$1" n=0
    if [ -f "./${p}.1" ]; then
        n="$(sed 's/^[[:space:]]*//;s/[[:space:]]*$//' "./${p}.1" 2>/dev/null             | sed '/^$/d' | sort -u | wc -l | tr -d ' ')"
        case "${n}" in ''|*[!0-9]*) n=0 ;; esac
    fi
    printf '%s' "${n}"
}

# R1-known set for the current practice cycle. .1 is the cycle file: unlike
# .session_results it survives session restarts and contains only R1-known
# items. A completed lock invalidates the visible counter.
function practice_cycle_r1_count() { # $1=practice letter
    local p="$1"
    if [ -f "./${p}.lock" ] && ! grep -q 'wait' "./${p}.lock" 2>/dev/null; then
        return 0
    fi
    practice_r1_unique_count "$p"
}

# Recompute a practice icon from its current progress files. The cached
# .1... .5 values are never trusted as the sole source of a completed/partial
# state: .lock (completed), .l (learned count) and .0 (section size) are the
# practice state sources available today.
function practice_refresh_icon() { # $1=practice letter $2=icon index
    local p="$1" idx="$2" learned=0 section=0 value=0
    if [ -f "./${p}.lock" ] && ! grep -q 'wait' "./${p}.lock" 2>/dev/null; then
        echo 21 > "./.${idx}"
        return 0
    fi
    if [ -f "./${p}.l" ]; then
        learned="$(sed -n '1p' "./${p}.l" 2>/dev/null)"
        case "${learned}" in ''|*[!0-9]*) learned=0 ;; esac
    fi
    # .l can be absent after an interruption; the cycle file .1 is still the
    # source of R1-known items, so derive the visual progress from it.
    if [ ! -f "./${p}.l" ] || [ "${learned:-0}" -eq 0 ]; then
        learned="$(practice_r1_unique_count "$p")"
    fi
    if [ -f "./${p}.0" ]; then
        if [ "$p" = "c" ]; then
            section="$(practice_c_eligible_count "./${p}.0")"
        else
            section="$(grep -Ecv '#|^$' "./${p}.0" 2>/dev/null)"
        fi
    fi
    case "${section}" in ''|*[!0-9]*) section=0 ;; esac
    [ "${section}" -le 0 ] && section=1
    value=$((100 * learned / section))
    [ "${value}" -gt 100 ] && value=100
    practice_progress_icon "${value}" > "./.${idx}"
}

# stats for icons (kept for compatibility; score() calls it)
function stats() {
    practice_progress_icon "${v:-0}" > ".${icon}"
}

function scoreschk() {
    if [[ ${group} = 1 ]]; then
        decide_group
        if [ $ret = 1 ]; then
            practices $active_practice
        elif [ $ret = 0 ]; then
            if [[ "$(grep -Ecv '#|^$' < "${dir_practice}/$active_practice.group")" = 0 ]]; then
                export group=0; score
            else
                _log $active_practice
                save_score
                practices $active_practice
            fi
        fi
    else
        score
    fi
}

function score() {
    rm ./*.tmp
    # Consolidación idempotente de las conocidas R1 de esta sesión en el
    # acumulado persistente (.1). El marcador evita dobles callbacks.
    practice_session_r1_consolidate "${dir_practice:-$PWD}" "${active_practice:-}"
    [ ! -f ./$active_practice.l ] && touch ./$active_practice.l
    if [[ $(($(< ./$active_practice.l)+count_easy)) -ge ${count_seccion_active_practice} ]] && \
    [[ ${count_seccion_active_practice} -gt 0 ]]; then
		cleanups ./$active_practice.0
		> ./$active_practice.2; > ./$active_practice.3
        _log $active_practice; play "$dir_practices/all.mp3" >/dev/null 2>&1 &
        echo "1p.$tpc.p1" >> "$log"
        date "+%a %d %B" > ./$active_practice.lock
        [ -f ./$active_practice.df ] && rm ./$active_practice.df
        save_score 0
        echo 21 > .${icon}
        strt 1
    else
        _l_prev="$(sed -n '1p' "./$active_practice.l" 2>/dev/null)"
        case "${_l_prev}" in ''|*[!0-9]*) _l_prev=0 ;; esac
        if [ "$_l_prev" -gt 0 ]; then
            echo $((_l_prev + count_easy)) > ./$active_practice.l
        else
            # Interrupted cycle: .1 already contains the accumulated R1 set.
            practice_r1_unique_count "$active_practice" > ./$active_practice.l
        fi
        _log $active_practice
        s=$(< ./$active_practice.l)
        if [ -z "$count_seccion_active_practice" ] || [ "$count_seccion_active_practice" -eq 0 ]; then
            count_seccion_active_practice=1
        fi
        v=$((100*s/count_seccion_active_practice))
        practice_progress_icon "${v}" > "./.${icon}"
        save_score 1
        stats
        strt 2
    fi
}

function save_score() {
    local pdir="${dir_practice:-$PWD}"
    [ -d "$pdir" ] || pdir="$PWD"
    local data="${list_data:-${DC_tlt:-}/data}"
    local db="${tpcdb:-${DC_tlt:-}/tpc}"
    local sid="${PD_SESSION_ID:-save-$(date +%s%N)}"
    [ -d "$pdir" ] || return 1
    practice_evidence_ensure "$db" "$pdir" 2>/dev/null || :
    practice_update_logs "$pdir" "$data" "$db" "$sid" || :
    rm -f "$pdir/rm.tmp" 2>/dev/null || :
}

# Etapa 6: espejo de instantáneas w1/s1 al master log ($DC_s/log), fuente
# del auto-marcado en update_lists. Dedup intra-instantánea; append
# idempotente por línea exacta (una misma sesión repetida no infla el
# conteo de apariciones). El log semanal ($log) sigue recibiendo cada
# escritura sin dedup (lo consume coll_items_stats, Etapa 5).
function _snap() { # $1=etiqueta w1|s1 $2=instantánea $3=tag_stts
    local tag="${1}" src="${2}" stts_tag="${3}" line
    local mlog="$DC_s/log"
    [ -f "$src" ] || return 0
    line="${tag}.$(awk '!_u[$0]++' "$src" | tr -s '\n' '|').${tag}.<${stts_tag}>"
    case "$line" in *..*) return 0 ;; esac # mismo filtro sed '/\.\./d'
    printf '%s\n' "$line" >> "$log"
    [ -f "$mlog" ] || touch "$mlog"
    grep -Fxq -- "$line" "$mlog" 2>/dev/null || printf '%s\n' "$line" >> "$mlog"
}

# just for stats
function _log() {
    local tag_stts="${stts}"
    if [ "${tag_stts}" = "0" ] && [ -f "${DC_tlt}/stts.bk" ]; then
        tag_stts="$(sed -n 1p "${DC_tlt}/stts.bk")"
        case "${tag_stts}" in ''|*[!0-9]*) tag_stts=0 ;; esac
    fi

    if [ ${1} != 'e' ]; then

        _snap w1 "./${1}.1" "${tag_stts}"
        if [ -f ./${1}.2 ]; then
            if [ -f ./${1}.3 ]; then
                lg2="$(grep -Fvxf ./${1}.3 < ./${1}.2)"
                [ -n "${lg2}" ] && erw="${t2} </span> " || erw=""
                lg3="$(< ./${1}.3)"
                echo "w2.$(tr -s '\n' '|' <<< "${lg2}").w2.<${tag_stts}>" |sed '/\.\./d' >> "$log"
                echo "w3.$(tr -s '\n' '|' <<< "${lg3}").w3.<${tag_stts}>" |sed '/\.\./d' >> "$log"
                i2="${t2}$(echo "${lg2}" |head -n8 |sed -e ':a;N;$!ba;s/\n/  /g')</span>"
                i3="${t3}$(echo "${lg3}" |head -n8 |sed -e ':a;N;$!ba;s/\n/  /g')</span>"
                echo -n "${i2}${erw}${i3}" > ./${1}.df
            else
                lg2="$(< ./${1}.2)"
                echo "w2.$(tr -s '\n' '|' <<< "${lg2}").w2.<${tag_stts}>" |sed '/\.\./d' >> "$log"
                i2="$t2$(echo "${lg2}" |head -n16 |sed -e ':a;N;$!ba;s/\n/  /g') </span>"
                echo -n "${i2}" > ./${1}.df
            fi
        elif [ -f ./${1}.3 ]; then
            lg3="$(< ./${1}.3)"
            echo "w3.$(tr -s '\n' '|' <<< "${lg3}").w3.<${tag_stts}>" |sed '/\.\./d' >> "$log"
            i3="$t3$(head -n16 <<< "${lg3}") |sed -e ':a;N;$!ba;s/\n/  /g')</span>"
            echo -n "${i3}" > ./${1}.df
        fi

    elif [ ${1} = 'e' ]; then
        # s1/s2/s3 (oraciones): s1 se espeja al master vía _snap (Etapa 6,
        # consumidor: update_lists, umbral ≥1 aparición). s2/s3 siguen solo
        # en el log semanal para coll_items_stats; ningún parser los lee
        # (legado documentado Etapa 4 §3.2).
        _snap s1 "./${1}.1" "${tag_stts}"
        if [ -f ./${1}.2 ]; then
            echo "s2.$(tr -s '\n' '|' < ./${1}.2).s2.<${tag_stts}>" |sed '/\.\./d' >> "$log"
        fi
        if [ -f ./${1}.3 ]; then
            echo "s3.$(tr -s '\n' '|' < ./${1}.3).s3.<${tag_stts}>" |sed '/\.\./d' >> "$log"
        fi
    fi
}

# practice A
function practice_a() {
	
    fonts() {
        _item="$(grep -F -m 1 "trgt{${item}}" "${list_data}" |sed 's/}/}\n/g')"
        if [[ ${lang_question} != 1 ]]; then
        
            trgt="${item}"
            srce="$(grep -oP '(?<=srce{).*(?=})' <<< "${_item}")"

            if [ -z "${srce##+([[:space:]])}" ]; then # busca traduccion en en tpc data file 
				srce="$(grep -o -m 1 "_${trgt}_[^_]*_"  "$list_data" |awk -F '_' '{print $3}' |head -n 1)"
            fi

            if [ -z "${srce##+([[:space:]])}" ]; then # busca traduccion en en share db 
				srce="$(sqlite3 ${tlngdb} "select "${slng^}" from Words where Word is '${trgt^}' limit 1;")"
            fi
        else
            srce="${item}"
            trgt="$(grep -oP '(?<=srce{).*(?=})' <<< "${_item}")"
            
            if [ -z "${trgt##+([[:space:]])}" ]; then # busca traduccion en en tpc data file 
				trgt="$(grep -o -m 1 "_${trgt}_[^_]*_"  "$list_data" |awk -F '_' '{print $3}' |head -n 1)"
            fi

            if [ -z "${trgt##+([[:space:]])}" ]; then # busca traduccion en en share db 
				trgt="$(sqlite3 ${tlngdb} "select "${slng^}" from Words where Word is '${srce^}' limit 1;")"
            fi
        fi
        
        trgt_f_c=$((38-${#trgt}))
        trgt_f_a=$((18-${#trgt}))
        srce_f_a=$((38-${#srce}))
        [ ${trgt_f_c} -lt 12 ] && trgt_f_c=12
        [ ${trgt_f_a} -lt 12 ] && trgt_f_a=12
        [ ${srce_f_a} -lt 12 ] && srce_f_a=12

        if [ $step -eq 2 ]; then 
			question="\n<span color='#E5801D' font_desc='Arial Bold ${trgt_f_c}'>${trgt}</span>"
			answer1="\n<span color='#E5801D' font_desc='Arial Bold ${trgt_f_a}'>${trgt}</span>\n"
        elif [ $step -eq 3 ];then
			question="\n<span color='#D11B5D' font_desc='Arial Bold ${trgt_f_c}'>${trgt}</span>"
			answer1="\n<span color='#D11B5D' font_desc='Arial Bold ${trgt_f_a}'>${trgt}</span>\n"
        else
			question="\n<span font_desc='Arial Bold ${trgt_f_c}'>${trgt}</span>"
			answer1="\n<span font_desc='Arial Bold ${trgt_f_a}'>${trgt}</span>\n"
        fi
        
        answer2="<span font_desc='Arial ${srce_f_a}'><i>${srce}</i></span>"
    }

    question() {
        ui_card_question "${question}"
    }
    
    answer() {
        ui_card_answer "${answer1}" "${answer2}"
    }

    if ! [ -t 1 ]; then
        local exstate
        exstate="$(tp_state_file)"
        rm -f "${exstate}"
        if tp_open_terminal "$(gettext "Flashcards")" \
            env HOME="${HOME}" bash "$DS/practice/strt.sh" "$tpc" exercise a; then
            if tp_wait_state "${exstate}" && tp_state_read "${exstate}"; then
                export count_easy count_hard count_learn step
                if [ "${tp_phase}" = "done" ]; then
                    export count_hard count_learn
                    scoreschk
                else
                    score && return
                fi
                return
            fi
        fi
        strt 0
        return
    fi

    while read -r item; do
        fonts; question
        if [ $? = 1 ]; then
            export count_hard count_learn
            break & score && return
        else
            answer
            ans=$?
            if [ ${ans} = 2 ]; then
                echo "${item}" >> a.1
                practice_mark_easy "${item}" a
                count_easy=$((count_easy+1))
            elif [ ${ans} = 3 ]; then
                echo "${item}" >> a.2
                count_learn=$((count_learn+1))
            fi
        fi
    done < ./a.tmp
    
    if [ ! -f ./a.2 ]; then
        export count_hard count_learn; scoreschk
    else
        step=2
        while read -r item; do
            fonts; question
            if [ $? = 1 ]; then
                export count_hard count_learn
                break & score && return
            else
                answer
                ans=$?
                if [ ${ans} = 3 ]; then
                    count_learn=$((count_learn-1))
                    count_hard=$((count_hard+1))
                    echo "${item}" >> a.3
                fi
            fi
        done < ./a.2
     fi

     if [ ! -f ./a.3 ]; then
        export count_hard count_learn; scoreschk
    else
        step=3
        while read -r item; do
            fonts; question
            if [ $? = 1 ]; then
                export count_hard count_learn
                break & score && return
            else
                answer
                echo "${item}" >> a.3.tmp
            fi
        done < ./a.3
        
        mv -f a.3.tmp a.3
        export count_hard count_learn; scoreschk
    fi
}

# practice B
function practice_b(){
    snd="$dir_practices/no.mp3"
    fonts() {
        _item="$(grep -F -m 1 "trgt{${item}}" "${list_data}" |sed 's/}/}\n/g')"
        if [[ ${lang_question} != 1 ]]; then
        
            trgt="${item}"
            srce=$(grep -oP '(?<=srce{).*(?=})' <<< "${_item}")
            
            if [ -z "${srce##+([[:space:]])}" ]; then # busca traduccion en en tpc data file 
				srce="$(grep -o -m 1 "_${trgt}_[^_]*_"  "$list_data" |awk -F '_' '{print $3}' |head -n 1)"
            fi
            
            if [ -z "${srce##+([[:space:]])}" ]; then
				srce="$(sqlite3 ${tlngdb} "select "${slng^}" from Words where Word is '${trgt^}' limit 1;")"
            fi
            
            ras=$(sort -Ru b.srces |grep -Ev "$srce" |head -${P})
            tmp="$(echo -e "$ras\n$srce" |sort -Ru |sed '/^$/d')"
            srce_s=$((35-${#trgt}));  [ ${srce_s} -lt 12 ] && srce_s=12
            question="\n<span font_desc='Arial ${srce_s}'><b>${trgt}</b></span>\n\n"
            if [ $step -eq 2 ]; then 
					question="\n<span color='#E5801D' font_desc='Arial ${srce_s}'><b>${trgt}</b></span>\n\n"
				elif [ $step -eq 3 ];then
					question="\n<span color='#D11B5D' font_desc='Arial ${srce_s}'><b>${trgt}</b></span>\n\n"
				else
					question="\n<span font_desc='Arial ${srce_s}'><b>${trgt}</b></span>\n\n"
			fi
        else
            srce="${item}"
            trgt=$(grep -oP '(?<=srce{).*(?=})' <<< "${_item}")
            
            if [ -z "${trgt##+([[:space:]])}" ]; then # busca traduccion en en tpc data file 
				trgt="$(grep -o -m 1 "_${trgt}_[^_]*_"  "$list_data" |awk -F '_' '{print $3}' |head -n 1)"
            fi
            
            if [ -z "${trgt##+([[:space:]])}" ]; then
				trgt="$(sqlite3 ${tlngdb} "select "${slng^}" from Words where Word is '${srce^}' limit 1;")"
            fi
            
            ras=$(sort -Ru <<< "${list_words}" |grep -Ev "$srce" |head -${P})
            tmp="$(echo -e "$ras\n$srce" |sort -Ru |sed '/^$/d')"
            srce_s=$((35-${#trgt})); [ ${srce_s} -lt 12 ] && srce_s=12
            if [ $step -eq 2 ]; then 
				question="\n<span color='#E5801D' font_desc='Arial ${srce_s}'><b>${trgt}</b></span>\n\n"
				elif [ $step -eq 3 ];then
					question="\n<span color='#D11B5D' font_desc='Arial ${srce_s}'><b>${trgt}</b></span>\n\n"
				else
					question="\n<span font_desc='Arial ${srce_s}'><b>${trgt}</b></span>\n\n"
			fi
        fi
    }
    
    mchoise() {
        dlg="$(ui_select_list "${question}" "${tmp}")"
    }

    if ! [ -t 1 ]; then
        if tp_practice_launch b "$(gettext "Multiple-choice")"; then
            return
        fi
        strt 0
        return
    fi

    P=4; s=11
    while read -r item; do
        fonts; mchoise; ret=$?
        if [ $ret = 0 ]; then
            if grep -o "$srce" <<< "${dlg}"; then
                echo "${item}" >> b.1
                practice_mark_easy "${item}" b
                count_easy=$((count_easy+1))
            else
                (play "$snd" >/dev/null 2>&1 & echo "${item}" >> b.2)
                count_learn=$((count_learn+1))
            fi
        elif [ $ret = 1 ]; then
            export count_hard count_learn
            break & score && return
        fi
    done < ./b.tmp
    
    if [ ! -f ./b.2 ]; then
        export count_hard count_learn; scoreschk
    else
        step=2; P=2; s=12
        while read -r item; do
            fonts; mchoise
            if [ $? = 0 ]; then
                if grep -o "$srce" <<< "${dlg}"; then
                    :
                else
                    play "$snd" >/dev/null 2>&1 &
                    count_learn=$((count_learn-1))
                    count_hard=$((count_hard+1))
                    echo "${item}" >> b.3
                fi
            elif [ $? = 1 ]; then
                export count_hard count_learn
                break & score && return
            fi
        done < ./b.2
    fi
    
    if [ ! -f ./b.3 ]; then
        export count_hard count_learn; scoreschk
    else
        step=3; P=2; s=12
        while read -r item; do
            fonts; mchoise
            if [ $? = 0 ]; then
                if grep -o "$srce" <<< "${dlg}"; then
                    echo "${item}" >> b.3.tmp
                else
                    play "$snd" >/dev/null 2>&1 &
                    echo "${item}" >> b.3.tmp
                fi
            elif [ $? = 1 ]; then
                export count_hard count_learn
                break & score && return
            fi
        done < ./b.3

		mv -f b.3.tmp b.3
        export count_hard count_learn; scoreschk
    fi
}

# practice C
function practice_c() {

    fonts() {
        item="$(grep -F -m 1 "trgt{${trgt}}" "${list_data}" |sed 's/}/}\n/g')"
        cdid="$(grep -oP '(?<=cdid{).*(?=})' <<< "${item}")"
        if [[ ${lang_question} != 1 ]]; then
            if [[ $p = 2 ]]; then
                if grep -o -E 'Japanese|Chinese|Russian' <<< ${tlng}; then
                    lst="${trgt:0:1} ${trgt:5:5}"
                else
                    lst=$(echo "${trgt,,}" |awk '$1=$1' FS= OFS=" " |tr aeiouy '.')
                fi
            elif [[ $p = 1 ]]; then
                if grep -o -E 'Japanese|Chinese|Russian' <<< ${tlng}; then
                    lst="${trgt:0:1} ${trgt:5:5}"
                else
                    lst=$(echo "${trgt^}" |sed "s|[a-z]|"\ \."|g")
                fi
            fi
        else
            local trgt="$(grep -oP '(?<=srce{).*(?=})' <<< "${item}")"
            lst="<span color='#757575'>${trgt}</span>"
        fi
        s=$((30-${#trgt}));  [ ${s} -lt 12 ] && s=12
        
        if [ $step -eq 2 ]; then 
			lquestion="\n<span color='#E5801D' font_desc='Verdana ${s}'><b>${lst}</b></span>\n\n"
		elif [ $step -eq 3 ];then
			lquestion="\n<span color='#D11B5D' font_desc='Verdana ${s}'><b>${lst}</b></span>\n\n"
		else
			lquestion="\n<span color='#989898' font_desc='Verdana ${s}'><b>${lst}</b></span>\n\n"
		fi
    }

    question() {
        # Si el MP3 desapareció tras generar la lista, no se reproduce eSpeak:
        # se registra el incidente y se excluye el ítem de la sesión.
        if ! has_mp3 "${trgt}" "${cdid}"; then
            echo "${trgt}" >> ./c.no_audio
            return 4
        fi
        ui_recognize_card "${lst}" "$DS/play.sh" play_word "${trgt}" "${cdid}"
    }

    if ! [ -t 1 ]; then
        if tp_practice_launch c "$(gettext "Recognize Pronunciation")"; then
            return
        fi
        strt 0
        return
    fi

    p=1
    while read -r trgt; do
        fonts; question
        ans=$?
        if [ ${ans} = 4 ]; then
            continue
        elif [ ${ans} = 2 ]; then
            echo "${trgt}" >> c.1
            practice_mark_easy "${trgt}" c
            count_easy=$((count_easy+1))
        elif [ ${ans} = 3 ]; then
            echo "${trgt}" >> c.2
            count_learn=$((count_learn+1))
        elif [ ${ans} = 1 ]; then
            export count_hard count_learn
            break & score && return
        fi
    done < ./c.tmp
    
    if [ ! -f ./c.2 ]; then
        export count_hard count_learn; scoreschk
    else
        step=2; p=2
        while read -r trgt; do
            fonts; question
            ans=$?
            if [ ${ans} = 4 ]; then
                continue
            elif [ ${ans} = 3 ]; then
                count_learn=$((count_learn-1))
                count_hard=$((count_hard+1))
                echo "${trgt}" >> c.3
            elif [ ${ans} = 1 ]; then
                export count_hard count_learn
                break & score && return
            fi
        done < ./c.2
    fi
    
    if [ ! -f ./c.3 ]; then
        export count_hard count_learn; scoreschk
    else
        step=3; p=2
        while read -r trgt; do
            fonts; question
            ans=$?
            if [ ${ans} = 4 ]; then
                continue
            elif [ ${ans} = 2 ] || [ ${ans} = 3 ]; then
                echo "${trgt}" >> c.3.tmp
            elif [ ${ans} = 1 ]; then
                export count_hard count_learn
                break & score && return
            fi
        done < ./c.3
        
        mv -f c.3.tmp c.3
        export count_hard count_learn; scoreschk
    fi
    
}

# practice D
function practice_d() {

    fonts() {
        [ -f "$DM_tlt/images/${item,,}.jpg" ] && \
        img="$DM_tlt/images/${item,,}.jpg" || \
        img="$DM_tls/images/${item,,}-1.jpg"
        _item="$(grep -F -m 1 "trgt{${item}}" "${list_data}" |sed 's/}/}\n/g')"
        if [[ ${lang_question} != 1 ]]; then
        
            trgt="${item}"
            srce=$(grep -oP '(?<=srce{).*(?=})' <<< "${_item}")
            
	        if [ -z "${srce##+([[:space:]])}" ]; then # busca traduccion en en tpc data file 
				srce="$(grep -o -m 1 "_${trgt}_[^_]*_"  "$list_data" |awk -F '_' '{print $3}' |head -n 1)"
            fi
            
            if [ -z "${srce##+([[:space:]])}" ]; then
				srce="$(sqlite3 ${tlngdb} "select "${slng^}" from Words where Word is '${trgt^}' limit 1;")"
            fi
        else
            srce="${item}"
            trgt=$(grep -oP '(?<=srce{).*(?=})' <<< "${_item}")
            
            if [ -z "${trgt##+([[:space:]])}" ]; then # busca traduccion en en tpc data file 
				trgt="$(grep -o -m 1 "_${trgt}_[^_]*_"  "$list_data" |awk -F '_' '{print $3}' |head -n 1)"
            fi
            
            if [ -z "${trgt##+([[:space:]])}" ]; then
				trgt="$(sqlite3 ${tlngdb} "select "${slng^}" from Words where Word is '${srce^}' limit 1;")"
            fi
        fi
        
        [ ! -f "$img" ] && img="$DS/images/imgmiss.jpg"
        cuest="<span font_desc='Arial Bold 12'> ${trgt} </span>\n"
        
        if [ $step -eq 2 ]; then 
			cuest="<span color='#E5801D' font_desc='Arial Bold 12'> ${trgt} </span>\n"
			aswer="<span color='#E5801D' font_desc='Arial Bold 12'> ${trgt}</span> <i>/ ${srce}</i> \n"
		elif [ $step -eq 3 ];then
			cuest="<span color='#D11B5D' font_desc='Arial Bold 12'> ${trgt} </span>\n"
			aswer="<span color='#D11B5D' font_desc='Arial Bold 12'> ${trgt}</span> <i>/ ${srce}</i> \n"
		else
			cuest="<span font_desc='Arial Bold 12'> ${trgt} </span>\n"
			aswer="<span font_desc='Arial Bold 12'> ${trgt}</span> <i>/ ${srce}</i> \n"
		fi
    }

    pd_ui_item() {
        fonts
        pd_ui_update "$img" "$cuest" || return 1
        local ev ans=""
        while :; do
            ev="$(pd_ui_wait)" || { PD_ANS=""; return 2; }
            [ "$ev" = "close" ] && return 2
            [ "$ev" = "reveal" ] && break
        done
        pd_ui_update "$img" "$aswer" || return 1
        while :; do
            ev="$(pd_ui_wait)" || { PD_ANS=""; return 2; }
            [ "$ev" = "yes" ] && { ans=2; break; }
            [ "$ev" = "no" ] && { ans=3; break; }
            [ "$ev" = "close" ] && { PD_ANS=""; return 2; }
        done
        PD_ANS="$ans"
        return 0
    }

    pd_ui_open || return 1
    while read -r item; do
        pd_ui_item; rc=$?
        [ $rc = 2 ] && { pd_ui_close; export count_hard count_learn; score; return; }
        [ $rc = 1 ] && break
        ans="$PD_ANS"
        [ -z "$ans" ] && continue
        if [ ${ans} = 2 ]; then
            echo "${item}" >> d.1
            practice_mark_easy "${item}" d
            count_easy=$((count_easy+1))
        elif [ ${ans} = 3 ]; then
            echo "${item}" >> d.2
            count_learn=$((count_learn+1))
        fi
    done < ./d.tmp
    pd_ui_close

    if [ ! -f ./d.2 ]; then
        export count_hard count_learn; scoreschk
    else
        step=2
        pd_ui_open || return 1
        while read -r item; do
            pd_ui_item; rc=$?
            [ $rc = 2 ] && { pd_ui_close; export count_hard count_learn; score; return; }
            [ $rc = 1 ] && break
            ans="$PD_ANS"
            [ -z "$ans" ] && continue
            if [ ${ans} = 3 ]; then
                count_learn=$((count_learn-1))
                count_hard=$((count_hard+1))
                echo "${item}" >> d.3
            fi
        done < ./d.2
        pd_ui_close
    fi

    if [ ! -f ./d.3 ]; then
        export count_hard count_learn; scoreschk
    else
        step=3
        pd_ui_open || return 1
        while read -r item; do
            pd_ui_item; rc=$?
            [ $rc = 2 ] && { pd_ui_close; export count_hard count_learn; score; return; }
            [ $rc = 1 ] && break
            ans="$PD_ANS"
            [ -z "$ans" ] && continue
            echo "${item}" >> d.3.tmp
        done < ./d.3
        pd_ui_close
        mv -f d.3.tmp d.3
        export count_hard count_learn; scoreschk
    fi
}

# practice E
function practice_e() {
    TP_AUDIO_PIDFILE="${dir_practice}/.e.apids"
    rm -f "${TP_AUDIO_PIDFILE}"

    dlg_question() {
        local dot_dim=$'\033[38;5;242m' dot_rst=$'\033[0m'
        if [[ ${lang_question} != 1 ]]; then
            if grep -o -E 'Japanese|Chinese|Russian' <<< ${tlng}; then
                hint=" "
            else
                hint="$(echo "$@" |tr -d "',.;?!¿¡()" |tr -d '"' \
                |awk '{print tolower($0)}' \
                |sed 's/\b\(.\)/\u\1/g' |sed 's/ /      /g' \
                |sed "s|[a-z]|\.|g" \
                |sed 's|\.|\ .|g' \
                |sed 's/^\s*./\U&\E/g' \
                |sed "s|\.|${dot_dim}.${dot_rst}|g")"
            fi
        else
            hint="$@"
        fi
        text="<small><small>$(gettext "Listen and then try to write this sentence")</small></small>\n\n<span color='#818181' font_desc='Verdana Bold 13'>$hint</span>\n"
        
        entry="$(ui_write_sentence "${text}" "$DS/play.sh" play_sentence "${cdid}")"
    }
        
    check() {
        sz=$((sz+3))
        ui_check_result "${check_trgt_label^}" "${green_words}" "${porcent_match_label} ${hits}" \
            "$DS/play.sh" play_sentence "${cdid}"
    }
    
    get_text() {
        trgt=$(echo "${1}" |sed 's/^ *//;s/ *$//')
        check_trgt="$(echo "${trgt}" |awk '{print tolower($0)}')"
    }

    _clean() {
        sed 's/ /\n/g' \
        | sed 's/,//;s/\!//;s/\?//;s/¿//;s/\¡//;s/(//;s/)//;s/"//g' \
        | sed 's/\-//;s/\[//;s/\]//;s/\.//;s/\://;s/\|//;s/)//;s/"//g' \
        | tr -d '|“”&:!'
    }

    result() {
        if [[ $(wc -w <<< "$check_trgt") -gt 6 ]]; then
            out=$(awk '{print tolower($0)}' <<< "${entry}" |_clean |grep -v '^.$')
            in=$(awk '{print tolower($0)}' <<< "${check_trgt}" |_clean |grep -v '^.$')
        else
            out=$(awk '{print tolower($0)}' <<< "${entry}" |_clean)
            in=$(awk '{print tolower($0)}' <<< "${check_trgt}" |_clean)
        fi
        echo "${check_trgt}" > ./check_trgt.tmp; touch ./words.tmp
        tr -s '[:space:]' '\n' < check_trgt.tmp > ./all_words.tmp # prepara para listar las palabras para practicar individualmente
        
        for line in $(sed 's/ /\n/g' <<< "$out"); do
            if grep -Fxq "${line}" <<< "$in"; then
                sed -i "s/"${line}"/<b>"${line}"<\/b>/g" ./check_trgt.tmp # TODO
                [ -n "${line}" ] && echo "<span color='#3A9000'><b>${line^}</b></span>  " >> ./words.tmp
                [ -n "${line}" ] && echo "${line}" >> ./mtch.tmp
            else
                [ -n "${line}" ] && echo "<span color='#984245'><b>${line^}</b></span>  " >> ./words.tmp
            fi
        done
        
        green_words=$(tr '\n' ' ' < ./words.tmp)
        sed 's/ /\n/g' < ./check_trgt.tmp > ./all.tmp
        touch ./mtch.tmp
        val1=$(wc -l < ./mtch.tmp)
        val2=$(wc -l < ./all.tmp)
        porcent_match=$((100*val1/val2))
        
        # lista las palabras para practicar individualmente
        if [ ${porcent_match} -ge 10 ]; then
			vrbl="$(grep -xvf ./mtch.tmp ./all_words.tmp)"
			echo "${vrbl}" |tr -d '.' \
			|tr -d '*)(,;"“”:' |tr -s '_&|{}[]' ' ' \
			|sed 's/,//;s/\?//;s/\¿//;s/;//g;s/\!//;s/\¡//g' \
			|sed 's/\]//;s/\[//;s/<[^>]*>//g' |sed "s/'$//;s/^'//" \
			|sed 's/-$//;s/^-//;s/"//g' \
			|sed 's/^ *//; s/ *$//; /^$/d; s/^\(.\)/\U\1/; /^.$/d' \
			|sed 's/ \+/ /g' |sed -e ':a;N;$!ba;s/\n/\n/g' >> ./0.s
        fi

        if [ ${porcent_match} -ge 90 ]; then
            echo "${trgt}" >> ./e.1
            practice_mark_easy "${trgt}" e
            export count_easy=$((count_easy+1))
            color="#3AB452"
        elif [ ${porcent_match} -ge 50 ]; then
            echo "${trgt}" >> ./e.2
             export count_learn=$((count_learn+1))
            color="#E5801D"
        else
            [ -n "$entry" ] && echo "${trgt}" >> ./e.3
            [ -n "$entry" ] && export count_hard=$((count_hard+1))
            color="#D11B5D"
        fi
        porcent_match_label="<b>$porcent_match%</b>"
        check_trgt_label="$(< ./check_trgt.tmp)"
        rm ./check_trgt.tmp
        }
    
    if ! [ -t 1 ]; then
        if tp_practice_launch e "$(gettext "Listen and Writing Sentences")"; then
            return
        fi
        strt 0
        return
    fi

    cleanups ./0.s
    step=2
    while read -r trgt; do
        pos=$(grep -Fon -m 1 "trgt{${trgt}}" "${list_data}" |sed -n 's/^\([0-9]*\)[:].*/\1/p')
        item=$(sed -n ${pos}p "${list_data}" |sed 's/}/}\n/g')
        if [[ ${lang_question} = 1 ]]; then
            push=$(grep -oP '(?<=srce{).*(?=})' <<< "${item}")
        else 
            push="${trgt}"
        fi
        cdid=$(grep -oP '(?<=cdid{).*(?=})' <<< "${item}")
        export trgt
        get_text "${trgt}"
        cmd_play="$DS/play.sh play_sentence ${cdid}"
        ( sleep 0.5 && "$DS/play.sh" play_sentence ${cdid} ) &
        tp_audio_track "$!"

        dlg_question "${push}"
        ret=$?
        if [ $ret = 1 ]; then
            break &
            if [ -f "${dir_practice}/0.s" ]; then
			    msg_2 "$(gettext "There are selected words from the sentence practice that can be added to the word practices.")\n" dialog-information "$(gettext "No add")" "$(gettext "Add these words")"
			     if [ $? = 0 ]; then
					cleanups "${dir_practice}/0.s"
				 else 
					count_tmp=$(wc -l < "${dir_practice}/0.s")
					notify-send "Idiomind - $(gettext "Notice")" "$count_tmp $(gettext "new words have been added for practice in new sections")" -i info
				fi
		    fi
            tp_audio_stop
            export count_hard count_learn
            score && return
        else
            tp_audio_stop
            result "${trgt}"
            check "${trgt}"
            ret=$?
            rm -f ./mtch.tmp ./words.tmp
            if [ $ret = 1 ]; then
                break &
                tp_audio_stop

                export count_hard count_learn
                score && return
            elif [ $ret -eq 2 ]; then
                tp_audio_stop
            fi
        fi
    done < ./e.tmp

    export count_hard count_learn
    scoreschk
}

function get_notes() {

    if grep -o -E 'a|b|c' <<< $active_practice; then
        > "${dir_practice}/$active_practice.0"
        if [[ $(wc -l <<< "${list_sents}") -gt 0 ]]; then
            grep -Fvx "${list_sents}" <<< "${list_learn}" > "$DT/$active_practice.0"
            sed '/^$/d' < "$DT/$active_practice.0" > "${dir_practice}/$active_practice.0"
            rm -f "$DT/$active_practice.0"
        else
            sed '/^$/d' <<< "${list_learn}" > "${dir_practice}/$active_practice.0"
        fi

        if [ "$1" = "restart" ] && [ -f "${dir_practice}/0.s" ]; then # si hay palabras no aprendidas desde el test de oraciones
            sort -u < "${dir_practice}/0.s" >> "${dir_practice}/$active_practice.0"
            count_tmp=$(wc -l < "${dir_practice}/0.s")
            notify-send "Idiomind - $(gettext "Notice")" "$count_tmp $(gettext "Selected words from the sentence test have been added to this practice.")" -i info
        fi

        if [ $active_practice = b ]; then
            if [ ! -f "${dir_practice}/b.srces" ]; then
            (echo "#"
            while read -r word; do
                item="$(grep -F -m 1 "trgt{${word}}" "${list_data}" |sed 's/}/}\n/g')"
                grep -oP '(?<=srce{).*(?=})' <<< "${item}" >> "${dir_practice}/b.srces"
            done <<< "${list_words}") | yad --progress \
            --undecorated --pulsate --auto-close \
            --skip-taskbar --center --no-buttons
            fi
            #TODO
            if [ -f "${dir_practice}/0.s" ]; then # buscar srces para palabras de las oraciones
               while read -r word; do
                    :
                done < "${dir_practice}/0.s"
            fi
        fi
        
    elif [ $active_practice = d ]; then
        > "$DT/images"
        if [[ $(wc -l <<< "${list_sents}") -gt 0 ]]; then
            grep -Fxv "${list_sents}" <<< "${list_learn}" > "$DT/images"
        else
            echo "${list_learn}" > "$DT/images"
        fi
        > "${dir_practice}/$active_practice.0"
    
        (echo "#"
        while read -r itm; do
        _item="$(grep -F -m 1 "trgt{${itm}}" "${list_data}" |sed 's/}/}\n/g')"
        if [ -f "$DM_tls/images/${itm,,}-1.jpg" ] || [ -f "$DM_tlt/images/${itm,,}.jpg" ]; then
            [ -n "${itm}" ] && echo "${itm}" >> "${dir_practice}/$active_practice.0"
        fi
        done < "$DT/images") | yad --progress \
        --undecorated --pulsate --auto-close \
        --skip-taskbar --center --no-buttons
        cleanups "$DT/images"
        
    elif [ $active_practice = e ]; then
        if [[ $(grep -c '[^[:space:]]' <<< "${list_words}") -gt 0 ]]; then
            grep -Fxv "${list_words}" <<< "${list_learn}" > "$DT/slist"
            sed '/^$/d' < "$DT/slist" > "${dir_practice}/$active_practice.0.tmp"
            rm -f "$DT/slist"
        else
            sed '/^$/d' <<< "${list_learn}" > "${dir_practice}/$active_practice.0.tmp"
        fi
         inf=0
         if [ -s "${dir_practice}/$active_practice.0.tmp" ]; then

             while read -r itm; do 
             
                if [ ${Level} = 0 ]; then # selecciona solo oraciones cortas (learning level beginner))
                    if [ $(wc -w <<< "$itm") -le ${sentence_words_level0} ]; then
                        echo "$itm" >> "${dir_practice}/$active_practice.0"
                    else
                        inf=1
                    fi
                elif [ ${Level} = 1 ]; then
                    echo "$itm" >> "${dir_practice}/$active_practice.0"
                fi

            done < "${dir_practice}/$active_practice.0.tmp"
            cleanups "${dir_practice}/$active_practice.0.tmp"
        else 
            touch "${dir_practice}/$active_practice.0"
        fi
        
        if [ ${inf} = 1 ]; then
            notify-send "Idiomind - $(gettext "Listen and Writing Sentences")" "$(gettext "Some sentences were set aside because they are too complex for your learning level.")" -i info
        fi
    fi
}

function lock() {
    if [ -f "${dir_practice}/$active_practice.lock" ]; then
        local lock="${dir_practice}/$active_practice.lock"
        if ! grep 'wait' <<< "$(< "${lock}")"; then
            text_dlg="<b>$(gettext "Practice Completed")</b>\\n$(< "${lock}")"
            msg_2 "$text_dlg" \
            "$DS/images/practice/21.png" "$(gettext "Restart")" "$(gettext "OK")" "$(gettext "Practice Completed")"
            ret=$?
        else
            if [ $(grep -o "wait"=\"[^\"]* "${lock}" |grep -o '[^"]*$') != $(date +%d) ]; then
                rm "${lock}" & strt 0
            else
                msg_2 "$(gettext "Consider waiting a while before resuming to practice some notes") \n" \
                dialog-information "$(gettext "OK")" "$(gettext "Practice")"
                ret=$?
                [ $ret = 0 ] && ret=4
                [ $ret = 1 ] && ret=5
            fi
        fi

        if [ $ret -eq 0 ]; then # restart
            cleanups "${lock}" ./$active_practice.0 ./$active_practice.1 \
            ./$active_practice.2 ./$active_practice.3 ./$active_practice.srces \
            ./$active_practice ./$active_practice.df
            echo 1 > ./.${icon}; echo 0 > ./$active_practice.l
            get_notes restart && strt 0
        elif [ $ret -eq 4 ]; then
            cleanups "${lock}"
            strt 0
            
        elif [ $ret -eq 1 ]; then
			strt 0
        fi

    fi
}

function decide_group() {
    [ -f ./$active_practice.l ] && count_learnt=$(($(< ./$active_practice.l)+count_easy)) || count_learnt=${count_easy}
    precount_easy=$((count_learnt+count_easy)); left=$((count_seccion_active_practice-count_learnt))
    if [[ ${count_easy} = 10 ]]; then
        cleanups ./$active_practice.df; export plus$active_practice=""
    fi
    
    info="$(gettext "Left")  <b><big>$left</big></b>    $(gettext "Learned")  <b><big>$count_learnt</big></b>    $(gettext "I know it")  <b><big>$count_easy</big></b>    $(gettext "Learning")  <b><big>$count_learn</big></b>    $(gettext "Difficult")  <b><big>$count_hard</big></b>"
    
    optns=$(yad --form --title="$(gettext "Learning Mode")" \
    --window-icon=$DS/images/logo.png \
    --always-print-result \
    --skip-taskbar  --fixed --buttons-layout=spread \
    --align=center --text-align=center --center --on-top \
    --text="${info}" "" \
    --width=450 --height=120 --borders=12 \
    --button="$(gettext "Again")!view-refresh!$(gettext "Go back to practice the above notes")":1 \
    --button="$(gettext "Continue")!go-next!$(gettext "Practice the next group")":0); ret="$?"
    
    if [ $ret -eq 0 ]; then
        grep -Fxvf "${dir_practice}/$active_practice.1" "${dir_practice}/$active_practice.group" \
        |sed '/^$/d' > "${dir_practice}/$active_practice.tmp"
        mv -f "${dir_practice}/$active_practice.tmp" "${dir_practice}/$active_practice.group"
        head -n ${split} "${dir_practice}/$active_practice.group" > "${dir_practice}/$active_practice.tmp"
        sed '/^$/d' "${dir_practice}/$active_practice.1" \
        |awk '!a[$0]++' |wc -l > "${dir_practice}/$active_practice.l"
    elif [ $ret -eq 1 ]; then
        head -n ${split} "${dir_practice}/$active_practice.group" > "${dir_practice}/$active_practice.tmp"
        # Repetir un grupo no elimina el R1 ya conocido del ciclo. .1 only
        # changes by adding new R1 answers or by an explicit cycle restart.
        sed '/^$/d' "${dir_practice}/$active_practice.1" \
        |awk '!a[$0]++' |wc -l > "${dir_practice}/$active_practice.l"
        export count_easy=0 count_hard=0 count_learn=0 step=1
    elif [ $ret -gt 1 ]; then
        score && strt
    fi
}

function practices() {

    log="$DC_s/logs/$date_week.log"
    if [ "${PRACTICE_NEW_SESSION:-0}" = "1" ] || [ -z "${PD_SESSION_ID:-}" ] || [ "${PD_SESSION_PRACTICE:-}" != "$active_practice" ]; then
        practice_session_new "${dir_practice}" "$active_practice"
        PRACTICE_NEW_SESSION=0
    fi
    if [ -f "$log" ]; then
        export count_check_tasks1="$(grep "1p.$tpc.p1" "$log" 2>/dev/null | wc -l)"
    else
        export count_check_tasks1=0
    fi
    list_data="$DC_tlt/data"
    list_sents="$(tpc_db 5 sentences)"
    list_words="$(tpc_db 5 words)"
    list_learn="$(tpc_db 5 learning)"
    hits="$(gettext "hits")"
    touch "${dir_practice}/log1" "${dir_practice}/log2" "${dir_practice}/log3"
    export count_easy=0 count_hard=0 count_learn=0 step=1
    group=""; split=""; lang_question=""

	export count_seccion_active_practice=$(grep -Ecv '#|^$' "${dir_practice}/$active_practice.0")
    if [ ! -f "${dir_practice}/$active_practice" ] && [[ ${count_seccion_active_practice} -gt 0 ]]; then # establecer las opciones de la practica activa si esta contiene notas
		optns=$(yad --form --title="$(gettext "Starting")" \
		--always-print-result \
		--window-icon=$DS/images/logo.png \
		--skip-taskbar --buttons-layout=spread \
		--align=center --center --on-top \
		--width=420 --height=120 --borders=10 \
		--field=" $(gettext "Learning mode, practice in sets of 10 notes")":CHK "" \
		--field=" ":LBL "" \
		--field=" $(gettext "Choose the challenge language:")\n":LBL "" \
		--button="      $(gettext "$slng")      !!$(gettext "Questions in") $(gettext "$slng") / $(gettext "Answers in") $(gettext "$tlng")":3 \
		--button="      $(gettext "$tlng")      !!$(gettext "Questions in") $(gettext "$tlng") / $(gettext "Answers in") $(gettext "$slng")":2); ret="$?"
		
		if [ $ret = 3 ] || [ $ret = 2 ]; then
			if grep 'TRUE' <<< "${optns}"; then group=1; split=10; fi
			if [ $ret = 3 ]; then lang_question=1; else lang_question=0; fi
			echo -e "$group|$split|$lang_question" > $active_practice
		else
			strt & exit
		fi
    fi
    optns="$(< "${dir_practice}/$active_practice")"
    group="$(cut -d "|" -f1 <<< "${optns}")"
    split="$(cut -d "|" -f2 <<< "${optns}")"
    lang_question="$(cut -d "|" -f3 <<< "${optns}")"

    if [ $active_practice = a ]; then icon=1; title_act_pract="- $(gettext "Flashcards")"
    elif [ $active_practice = b ]; then icon=2; title_act_pract="- $(gettext "Multiple-choice")"
    elif [ $active_practice = c ]; then icon=3; title_act_pract="- $(gettext "Recognize Pronunciation")"
    elif [ $active_practice = d ]; then icon=4; title_act_pract="- $(gettext "Images")"
    elif [ $active_practice = e ]; then icon=5; title_act_pract="- $(gettext "Listen and Writing Sentences")"
    else exit; fi
    lock
    
    if [ -f "${dir_practice}/$active_practice.0" ] && [ -f "${dir_practice}/$active_practice.1" ]; then

        if [[ ${group} = 1 ]]; then
            head -n ${split} "${dir_practice}/$active_practice.group" \
            |grep -Fxvf "${dir_practice}/$active_practice.1" \
            |sed '/^$/d' > "${dir_practice}/$active_practice.tmp"
        else
            grep -Fxvf "${dir_practice}/$active_practice.1" "${dir_practice}/$active_practice.0" \
            |sed '/^$/d' > "${dir_practice}/$active_practice.tmp"
        fi
        
        if [[ "$(grep -Ecv '#|^$' < "${dir_practice}/$active_practice.tmp")" = 0 ]]; then
            if [[ ${group} = 1 ]]; then 
                export count_easy=0; decide_group
            else 
                lock
            fi
        fi
    else
        if [[ ${group} = 1 ]]; then
            head -n ${split} "${dir_practice}/$active_practice.0" > "${dir_practice}/$active_practice.tmp"
            cp -f "${dir_practice}/$active_practice.0" "${dir_practice}/$active_practice.group"
        else
            cp -f "${dir_practice}/$active_practice.0" "${dir_practice}/$active_practice.tmp"
        fi
        export count_seccion_active_practice=$(grep -Ecv '#|^$' "${dir_practice}/$active_practice.0")
    fi

    # La práctica C solo admite notas con MP3 válido: se filtra la lista de
    # candidatos contra el archivo real antes de generar las preguntas.
    if [ "$active_practice" = "c" ]; then
        practice_c_filter_tmp "${dir_practice}/$active_practice.tmp" \
            "${dir_practice}/$active_practice.tmp"
        count_seccion_active_practice="$(practice_c_eligible_count "${dir_practice}/$active_practice.0")"
    fi

    if [[ ${count_seccion_active_practice} -lt 1 ]]; then
    
		touch "${dir_practice}/$active_practice.0"
		
        if [ "$(grep -Ecv '#|^$' <<< "${list_learn}")" -lt 1 ]; then
            msg "$(gettext "There are not enough notes to practice.") \n" \
            dialog-information " " "$(gettext "OK")"
        elif grep -o -E 'a|b|c|d' <<< $active_practice; then
            msg "$(gettext "There are not enough words for this practice in the \"Learning\" list"). \n" \
            dialog-information " " "$(gettext "OK")"
        elif grep -o 'e' <<< $active_practice; then
            msg "$(gettext "There are not enough sentences for this practice in the \"Learning\" list"). \n" \
            dialog-information " " "$(gettext "OK")"
        fi
        strt 0
    else
        cleanups "${dir_practice}/$active_practice.2" "${dir_practice}/$active_practice.3"
        img_no="$DS/images/nou.png"
        img_yes="$DS/images/yes.png"
        echo "0p.$tpc.p0" >> "$log"
        practice_$active_practice
    fi
}

function strt() {
	
	touch "${DM_tlt}"
    check_dir "${dir_practice}"
    cd ~ && cd "${dir_practice}"
    label_pra=$(gettext "Flashcards")
	label_prb=$(gettext "Multiple-choice")
	label_prc=$(gettext "Recognize Pronunciation")
	label_prd=$(gettext "Images")
	label_pre=$(gettext "Listen and Writing Sentences")

    : "${count_hard:=0}" "${step:=1}" "${count_learn:=0}" "${group:=0}"
    [[ ${count_hard} -lt 0 ]] 2>/dev/null && count_hard=0
    if [[ ${step} -gt 1 ]] 2>/dev/null && [[ ${count_learn} -ge 1 ]] 2>/dev/null && \
    [[ ${count_hard} = 0 ]] && [[ ${group} != 1 ]] && [ -n "${active_practice:-}" ]; then
        echo -e "wait=\"$(date +%d)\"" > "./${active_practice}.lock"
    fi
    
    list_data="$DC_tlt/data"
	list_sents="$(tpc_db 5 sentences)"
	list_words="$(tpc_db 5 words)"
	list_learn="$(tpc_db 5 learning)"
    count_a=0; count_b=0; count_c=0; count_d=0; count_e=0
    
     
    
    practice_recover_saved_stats
    i=1
    _pra_set="${active_practice+set}"; _pra_prev="${active_practice-}"
    for practice in a b c d e; do
        practice_sync_session_files "$practice"
        if [ ! -s "./$practice.0" ]; then
			active_practice=${practice}; get_notes start
		fi
        if [ -f ./$practice.1 ]; then
			declare label_count_${practice}="<i>( $(($(wc -l < ./$practice.0) - $(wc -l < ./$practice.1))) )</i>"
		elif [ -f ./$practice.0 ]; then
			declare label_count_${practice}="<i>( $(($(wc -l < ./$practice.0))) )</i>"
		else
			declare label_count_${practice}=""
        fi
        if [ -f ./$practice.lock ] && ! grep -o "wait" < ./$practice.lock; then
			declare label_count_${practice}=""
		fi
		if [ -f ./${practice}.df ]; then
            declare plus${practice}=" /  $(< ./${practice}.df)"
        else 
            unset plus${practice}
        fi
        practice_refresh_icon "$practice" "$i"
        ((i=i+1))
    done
    if [ -n "${_pra_set}" ]; then active_practice="${_pra_prev}"; else unset active_practice; fi
    unset _pra_set _pra_prev

    
    include "$DS/ifs/extensions/practice"
    if [ -n "${active_practice:-}" ] && [ -f "./${active_practice}.0" ]; then
        count_active_practice="$(wc -l < "./${active_practice}.0")"
    else
        count_active_practice=0
    fi
   
    if [[ "${1}" = 1 ]] || [[ "${1}" = 2 ]]; then
    	if [ "${active_practice:-}" = "a" ] ; then
			label_pra="<b>*  $(gettext "Flashcards")</b>"
		elif [ "${active_practice:-}" = "b" ] ; then
			label_prb="<b>*  $(gettext "Multiple-choice")</b>"
		elif [ "${active_practice:-}" = "c" ] ; then
			label_prc="<b>*  $(gettext "Recognize Pronunciation")</b>"
		elif [ "${active_practice:-}" = "d" ] ; then
			label_prd="<b>*  $(gettext "Images")</b>"
		elif [ "${active_practice:-}" = "e" ] ; then
			label_pre="<b>*  $(gettext "Listen and Writing Sentences")</b>"
		fi
	fi

    practice_evidence_ensure "${tpcdb:-}" "${dir_practice}" 2>/dev/null || :
    practice_logs_normalize "${dir_practice}" 2>/dev/null || :
    global_easy="$(practice_log_count "${dir_practice}/log1")"
    global_learn="$(practice_log_count "${dir_practice}/log2")"
    global_hard="$(practice_log_count "${dir_practice}/log3")"
    global_learnt="$(practice_learnt_count "${tpcdb:-}")"
    # R1 del panel: acumulado persistente por modalidad. Verde y vacío si la
    # práctica ya está completada (practice_cycle_r1_count devuelve vacío).
    _practice_r1_green() {
        [ -n "${1:-}" ] && printf "<span color='#4C8C12'>%s</span>" "$1"
    }
    r1_a="$(_practice_r1_green "$(practice_cycle_r1_count a)")"
    r1_b="$(_practice_r1_green "$(practice_cycle_r1_count b)")"
    r1_c="$(_practice_r1_green "$(practice_cycle_r1_count c)")"
    r1_d="$(_practice_r1_green "$(practice_cycle_r1_count d)")"
    r1_e="$(_practice_r1_green "$(practice_cycle_r1_count e)")"

    if [[ "${1}" = 1 ]]; then

        if [ -n "${icon:-}" ]; then
            declare congr${icon}="<span font_desc='Arial Bold 12'>  —  $(gettext "Test completed") </span>"
            echo 21 > ".${icon}"
        fi
		info="<span font_desc='Arial Bold  11'>$(gettext "Congratulations!")</span>\n<b><small>$(gettext "Learning")</small> <b>${global_learn}</b>    <small>$(gettext "Difficult")</small> <b>${global_hard}</b>    <small>$(gettext "Learned")</small> <b>${global_learnt}</b></b>"
        [ -n "${active_practice:-}" ] && export plus$active_practice=""
        [ -n "${active_practice:-}" ] && declare label_count_${active_practice}=""
        count_seccion_active_practice=""

    else

		info=" <b><small>$(gettext "Learning")</small> <b>${global_learn}</b>    <small>$(gettext "Difficult")</small> <b>${global_hard}</b>    <small>$(gettext "Learned")</small> <b>${global_learnt}</b></b>  "
		if [ "${1}" = 2 ] && [ -n "${active_practice:-}" ]; then
			declare label_count_${active_practice}=""
		fi
    fi

    active_practice="$(yad --list --title="$(gettext "Practice ") - $tpc" \
    --text="${info}" \
    --class=Idiomind --name=Idiomind \
    --print-column=1 --separator="" \
    --window-icon=$DS/images/logo.png \
    --buttons-layout=edge --image-on-top --center \
    --on-top --text-align=center \
    --no-headers --expand-column=3 --hide-column=1 \
    --width=${sz[0]} --height=${sz[1]} --borders=10 \
    --ellipsize=end --wrap-width=200 --ellipsize-cols=1 \
    --column="Action" --column="Pick":IMG --column="Label" --column="R1":TXT \
    "a" "$DS/images/practice/$(< ./.1).png" "$label_count_a $label_pra$congr1" "${r1_a}"  \
    "b" "$DS/images/practice/$(< ./.2).png" "$label_count_b $label_prb$congr2" "${r1_b}" \
    "c" "$DS/images/practice/$(< ./.3).png" "$label_count_c $label_prc$congr3" "${r1_c}" \
    "d" "$DS/images/practice/$(< ./.4).png" "$label_count_d $label_prd$congr4" "${r1_d}" \
    "e" "$DS/images/practice/$(< ./.5).png" "$label_count_e $label_pre$congr5" "${r1_e}" \
    --button="$(gettext "Restart")":3 \
    --button="$(gettext "Start")":0)"
    ret=$?
    unset info info1 info2 info3 info4 info5 title_act_pract \
    congr1 congr2 congr3 congr4 congr5
    
    if [ $ret -eq 0 ]; then # start a selected practice
        if [ -z "$active_practice" ]; then
            msg " $(gettext "You must choose a practice.")\n" dialog-information
            strt 0
        else
            PRACTICE_NEW_SESSION=1
            practices $active_practice
        fi
        
    elif [ $ret -eq 3 ]; then # restar all practices
        unset pr
        if [ -d "${dir_practice}" ]; then
            cd ~ && cd "${dir_practice}"/
            find . -exec rm {} \;
            touch ./log1 ./log2 ./log3
        fi

        strt 0
        
    else # exit (save data)
        if [ "${1}" = 2 ]; then
            if [[ -z "$(cdb ${shrdb} 8 T8 list "${tpc}")" ]]; then
                cdb ${shrdb} 2 T8 list "${tpc}"
            fi
        elif [ "${1}" = 1 ]; then
            cdb ${shrdb} 4 T8 list "${tpc}"
        fi &
        # idiomind tasks
        : "${count_check_tasks1:=0}"
        if [ -n "${log:-}" ] && [ -f "$log" ]; then
            count_check_tasks2="$(grep "1p.$tpc.p1" "$log" 2>/dev/null | wc -l)"
        else
            count_check_tasks2=0
        fi
        count_check_tasks2="${count_check_tasks2//[[:space:]]/}"
        count_check_tasks1="${count_check_tasks1//[[:space:]]/}"
        : "${count_check_tasks2:=0}" "${count_check_tasks1:=0}"
        if [ "$count_check_tasks2" -gt "$count_check_tasks1" ] 2>/dev/null; then
			if [ -f "$DT/tasks" ]; then
				grep -vxE "$(gettext "To Practice:") $tpc|$(gettext "Back to Practice:") $tpc|$(gettext "Resume Practice:") $tpc" "$DT/tasks" 2>/dev/null >> "$DT/tasks.tmp"
				sed '/^$/d' "$DT/tasks.tmp" > "$DT/tasks"
				rm -f "$DT/tasks.tmp"
			fi
		fi

        "$DS/ifs/tls.sh" colorize 1 & exit 0
    fi
}

if [ "${2}" = "exercise" ] && { [ "${3}" = "a" ] || [ "${3}" = "b" ] || [ "${3}" = "c" ] || [ "${3}" = "e" ]; }; then
    active_practice="${3}"
    check_dir "${dir_practice}"
    cd "${dir_practice}" || exit 1
    if [ -z "${PD_SESSION_ID:-}" ] || [ "${PD_SESSION_PRACTICE:-}" != "$active_practice" ]; then
        practice_session_new "${dir_practice}" "$active_practice"
    fi
    list_data="$DC_tlt/data"
    list_words="$(tpc_db 5 words)"
    hits="$(gettext "hits")"
    if [ -f "${dir_practice}/${3}" ]; then
        optns="$(< "${dir_practice}/${3}")"
        group="$(cut -d "|" -f1 <<< "${optns}")"
        split="$(cut -d "|" -f2 <<< "${optns}")"
        lang_question="$(cut -d "|" -f3 <<< "${optns}")"
    fi
    count_easy=0
    count_hard=0
    count_learn=0
    count_easy2=0
    count_learn2=0
    count_easy3=0
    count_learn3=0
    step=1
    tp_exercise_run "practice_${3}"
    exit $?
else
    strt 0 & exit
fi
