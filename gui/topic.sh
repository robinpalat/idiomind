#!/bin/bash
# -*- ENCODING: UTF-8 -*-
#


if [ -z "${__GUI_COMMON_SH:-}" ] && [ -n "${DS:-}" ] && [ -r "$DS/gui/common.sh" ]; then
    # shellcheck source=/dev/null
    source "$DS/gui/common.sh"
fi

if [ -z "${__GUI_VWR_TERM_SH:-}" ] && [ -n "${DS:-}" ] && [ -r "$DS/gui/vwr_term.sh" ]; then
    # shellcheck source=/dev/null
    source "$DS/gui/vwr_term.sh"
fi


function vwr() {
    local vwr_state_id="" vwr_data_id=""

    # YAD añade todas las columnas de la fila al dclick-action. La cuarta
    # columna oculta es id:<rowid> de la tabla de estado seleccionada.
    if [[ "${4:-}" =~ ^id:([0-9]+)$ ]]; then
        vwr_state_id="${BASH_REMATCH[1]}"
    fi

    if [ -f "${DC_tlt}/slng_err" ]; then
        yad --title="Idiomind" --class=Idiomind --name=Idiomind \
        --text="$(gettext "This topic has no source in your language.")\n" \
        --window-icon=$DS/images/logo.png --center --on-top --fixed \
        --width=420 --borders=12 \
        --button="$(gettext "Automatic translation")":0 \
        --button="$(gettext "Close")":1
        if [ $? -eq 0 ]; then
            "$DS/ifs/tls.sh" translate
            if [ -f "${DC_tlt}/slng_err" ]; then
                return 1
            fi
        else
            return 1
        fi
    fi
    vwr_resolve "${1}" "${2}" "${3}" "${vwr_state_id}"

    vwr_term_view "${1}"
    ret=$?
        if ps -A | pgrep -f 'play'; then killall play & fi
        if [ ${ret} -eq 4 ]; then
            vwr_do_edit ${1} ${index_pos} ${text_missing} "${vwr_state_id}" "${vwr_data_id}" &
        elif [ ${ret} -eq 2 ]; then
            ff=$((index_pos+1))
            vwr_spawn ${1} "" ${ff} &
        elif [ ${ret} -eq 3 ]; then
            pp=$((index_pos-1))
            if [ ${pp} -ge 1 ]; then
                vwr_spawn ${1} "" ${pp} &
            fi
        elif [ ${ret} -eq 5 ]; then
            vwr_words_edit "${wrds}" &
            exit 1
        else
            if ps -A | pgrep -f 'play'; then killall play & fi
            exit 1
        fi
    return
} >/dev/null 2>&1

export -f vwr vwr_resolve vwr_term_view vwr_term_open vwr_do_edit vwr_spawn vwr_words_edit

topic_language_notice() {
    local topic_slng active_trans effective_slng
    topic_slng="$(tpc_db 1 id slng)"
    active_trans="$(sed -n 1p "${DC_tlt}/translations/active" 2>/dev/null)"
    effective_slng="${active_trans:-$topic_slng}"
    if [ -n "$effective_slng" ] && [ "$effective_slng" != "$slng" ]; then
        printf '%s\n%s\n' \
            "<big><span color='#A83D00'>⚠</span></big> $(gettext "Native languages do not match.")\n\n"
    fi
}

# Injects the learning-table position (NR) as an extra line after each
# displayed Name, turning 3-line groups (name, chk, tip) into 4-line
# groups (name, pos, chk, tip). pos is resolved by exact unique match
# against the table snapshot in $ls1, so it stays correct even if the
# displayed order differs from the table order; unknown names fall back
# to the display counter. Feeds the hidden POS column whose value
# yad appends to --dclick-action, so vwr() receives it as numeric $3.
#
# Both the snapshot and the stream are sanitized first: a title or source
# containing '|', CR or a literal newline would otherwise shift the
# following cells (and could make a title land on a YAD attribute column).
add_pos_col() {
    local _map
    if [ -n "${ls1_rows:-}" ]; then
        _map="$ls1_rows"
    else
        # Compatibilidad con llamadas antiguas que solo tienen ls1: POS
        # sigue funcionando; la columna ID queda vacía y no se persiste.
        _map="$(printf '%s\n' "${ls1}" | sed 's/^/\t/')"
    fi
    awk -v sep=$'\t' '
        function clean(s) {
            gsub(/[[:cntrl:]]/, " ", s)
            gsub(/\|/, " ", s)
            return s
        }
        function key(s) {
            k=s
            gsub(/<[^>]*>/, "", k)
            return k
        }
        NR==FNR {
            if ($0 == "") next
            n=split($0, a, sep)
            id=a[1]; nm=a[2]
            for (i=3; i<=n; i++) nm=nm sep a[i]
            k=key(clean(nm))
            occ[k]++
            posmap[k,occ[k]]=FNR
            idmap[k,occ[k]]=((id == "") ? "" : "id:" id)
            next
        }
        { s=clean($0); f=(FNR-1)%3
          if (f==0) { nm=s; c++; k=key(nm) } else if (f==1) { ck=s }
          else {
              used[k]++
              p=posmap[k,used[k]]; id=idmap[k,used[k]]
              if (p == "") p=c
              print nm; print p; print id; print ck; print s
          }
        }' <(printf '%s\n' "$_map") -
}

# La lista Learned representa el estado Learned en verde, independientemente
# de si la promoción fue automática o manual.
learnt_list_feed() {
    [ -n "${ls2}" ] || return 0
    if [ -n "${ls2_rows:-}" ]; then
        local _id _nm _n=0
        while IFS=$'\t' read -r _id _nm; do
            [ -n "${_id}" ] || continue
            _n=$((_n+1))
            _nm="$(printf '%s' "${_nm}" | tr '\r\n\t|' '    ' | tr -d '\000-\010\013\014\016-\037')"
            printf '<span color="#4C8C12">%s</span>\n%s\nid:%s\n' "${_nm}" "${_n}" "${_id}"
        done <<< "${ls2_rows}"
        return 0
    fi
    printf '%s\n' "$ls2" | awk '{
        s=$0
        gsub(/[[:cntrl:]]/, " ", s)
        gsub(/\|/, " ", s)
        print "<span color=\"#4C8C12\">" s "</span>\n"NR
    }'
}

# YAD returns 252 when the dialog is closed through the window manager
# button (or Esc). main.sh interprets 2 as "apply the marked notes", so
# remap the close event to that code without adding a visible button.
# The caller must pass the notebook's exit code as $1, captured
# immediately after "wait", before running any other command (e.g. kill
# of the watchdog): any intervening command overwrites $? and the
# remapping would be lost. Without an argument, falls back to $?.
yad_close_code() {
    local ret=${1:-$?}
    [ "$ret" -eq 252 ] && ret=2
    return "$ret"
}

# Aviso acotado al usuario cuando el cierre no permite aplicar las casillas.
# No se usa un diálogo modal: el notebook ya se cerró y no debe bloquear.
list_notify() {
    command -v notify-send >/dev/null 2>&1 || return 0
    [ -n "${DISPLAY:-}" ] || return 0
    [ "${IDIOMIND_NONINTERACTIVE:-0}" = 1 ] && return 0
    notify-send -i idiomind "Idiomind" "$1" -t 8000 >/dev/null 2>&1 &
}

# A plugged list only serializes its result when it receives SIGUSR1. The
# notebook sends that signal when one of its buttons is pressed, but not
# when the window is closed with the X button, so the checkbox state would
# be lost and apply would find an empty cnf1.
#
# Do NOT poll SIGUSR1 at high frequency: on YAD 0.40/GTK 3.24 every dump is
# retained by the process (measured ~30 KB per dump for 200 rows) and
# overlapping dumps also interleave their output, corrupting cnf1. Ask for
# a dump once at start, then only while the user is interacting (the
# --select-action helper touches the activity file) plus a slow safety net.
# The awk keeps only the last value of each row. cnf1 therefore holds the
# last *dumped* selection: a checkbox change that does not trigger
# --select-action (a click on an already selected row) followed by an
# immediate WM close can still be one dump behind. YAD 0.40 offers no
# close hook that guarantees a final serialization.
yad_list_print() {
    local tmpfifo pidfile actfile syncfile errfile awkpid ypid pollpid
    tmpfifo="$DT/.yad_list_print_$$"
    pidfile="$tmpfifo.pid"
    actfile="$tmpfifo.act"
    syncfile="$tmpfifo.synced"
    errfile="$DT/ylp_$$.err"
    rm -f "$tmpfifo" "$pidfile" "$actfile" "$syncfile"
    mkfifo "$tmpfifo" 2>/dev/null || return 1
    # Abrimos ambos extremos (fd8) para que el lector no se bloquee si YAD
    # falla antes de escribir. fd9 es solo lectura para awk; fd8 se cierra
    # tras "wait ypid" para que awk reciba EOF y vuelque cnf1.
    exec 8<>"$tmpfifo" 2>/dev/null || return 1
    exec 9<"$tmpfifo" 2>/dev/null || { exec 8>&- 2>/dev/null; return 1; }
    # Cap a log left by a previous session; a repeated YAD warning must not
    # grow without bound.
    if [ -f "$errfile" ] && \
       [ "$(stat -c %s "$errfile" 2>/dev/null || echo 0)" -gt 262144 ]; then
        tail -n 200 "$errfile" > "$errfile.cap" 2>/dev/null && \
            mv -f "$errfile.cap" "$errfile"
    fi
    # Persist only id|chk. POS feeds vwr() through --dclick-action; ID is
    # the stable SQLite rowid and TIP is the tooltip. The marker written at
    # END lets notebook_1 distinguish a completed serialization from a
    # producer that died or produced malformed rows.
    awk -F'|' -v syncfile="$syncfile" '
        function emit(k) { print a[k] }
        {
            if ($0 ~ /^[[:space:]]*$/) next
            id=""; chk=""
            for (i=2; i<=NF; i++) {
                if ($i == "TRUE" || $i == "FALSE") { chk=$i; break }
            }
            if (NF >= 3 && $3 ~ /^id:[0-9]+$/) id=$3
            else if (NF >= 2 && ($2 == "TRUE" || $2 == "FALSE")) id=$1
            else if (NF >= 3 && ($3 == "TRUE" || $3 == "FALSE")) id=$1
            # Formatos antiguos: nombre|CHK y nombre|POS|CHK|TIP.
            if (id != "" && chk != "") { a[id]=id "|" chk "|"; valid++ }
            else bad++
        }
        END {
            n=0
            for (k in a) { emit(k); n++ }
            if (bad > 0) printf "bad %d %d\n", n, bad > syncfile
            else printf "ok %d 0\n", n > syncfile
        }' <&9 8>&- &
    awkpid=$!
    exec 9<&- 2>/dev/null
    yad "$@" > "$tmpfifo" 2>>"$errfile" 8>&- &
    ypid=$!
    printf '%s\n' "$ypid" > "$pidfile"
    date +%s > "$actfile"
    (
        dumps=0 maxdumps="${IDIOMIND_YAD_LIST_MAX_DUMPS:-3000}"
        countfile="$tmpfifo.count"
        sleep 1
        count="$(sed -n 1p "$countfile" 2>/dev/null)"
        case "$count" in ''|*[!0-9]*) count=0 ;; esac
        kill -USR1 "$ypid" 2>/dev/null
        printf '%s\n' "$((count + 1))" > "$countfile" 2>/dev/null
        dumps=1
        capped=0
        last_signal="$(date +%s)"
        while kill -0 "$ypid" 2>/dev/null; do
            sleep "${IDIOMIND_YAD_LIST_POLL:-5}"
            now="$(date +%s)"
            count="$(sed -n 1p "$countfile" 2>/dev/null)"
            case "$count" in ''|*[!0-9]*) count=0 ;; esac
            if [ "$count" -ge "$maxdumps" ]; then
                # El techo frena las ráfagas, pero no debe dejar la lista
                # permanentemente obsoleta: tras alcanzarlo solo quedan los
                # volcados lentos de seguridad (5 min por defecto).
                if [ "$capped" -eq 0 ]; then
                    printf '%s dumps=%s limite alcanzado; solo volcados lentos cada %ss\n' \
                        "$(date +%H:%M:%S)" "$dumps" \
                        "${IDIOMIND_YAD_LIST_IDLE_CAPPED:-300}" \
                        >> "$tmpfifo.health" 2>/dev/null
                    capped=1
                fi
                [ $((now - last_signal)) -ge "${IDIOMIND_YAD_LIST_IDLE_CAPPED:-300}" ] \
                    || continue
            else
                last="$(sed -n 1p "$actfile" 2>/dev/null)"
                case "$last" in ''|*[!0-9]*) last=0 ;; esac
                # Actividad reciente -> 5 s. Sin actividad se mantiene una red
                # de seguridad lenta (30 s) que cubre un clic sobre una casilla
                # de una fila ya seleccionada, donde YAD no emite
                # --select-action.
                if [ $((now - last)) -le "${IDIOMIND_YAD_LIST_ACTIVE:-30}" ]; then
                    :
                elif [ $((now - last_signal)) -ge "${IDIOMIND_YAD_LIST_IDLE:-30}" ]; then
                    :
                else
                    continue
                fi
            fi
            kill -USR1 "$ypid" 2>/dev/null
            printf '%s\n' "$((count + 1))" > "$countfile" 2>/dev/null
            last_signal="$now"
            dumps=$((dumps + 1))
            if [ $((dumps % 100)) -eq 0 ]; then
                rss="$(awk '/VmRSS/{print $2}' "/proc/$ypid/status" 2>/dev/null)"
                printf '%s dumps=%s rss_kb=%s\n' \
                    "$(date +%H:%M:%S)" "$dumps" "${rss:-?}" \
                    > "$tmpfifo.health" 2>/dev/null
                # Un aviso repetido no puede hacer crecer el .err sin límite.
                [ "$(stat -c %s "$errfile" 2>/dev/null || echo 0)" -gt 1048576 ] \
                    && : > "$errfile" 2>/dev/null
            fi
        done
    ) 8>&- &
    pollpid=$!
    wait "$ypid"
    exec 8>&- 2>/dev/null
    kill "$pollpid" 2>/dev/null
    wait "$pollpid" 2>/dev/null
    wait "$awkpid"
    rm -f "$tmpfifo" "$pidfile" "$actfile"
}

# Wait for a background producer (e.g. the yad_list_print pipeline that
# writes cnf1, or a plug writing cnf3/cnf4) to finish, with a bounded
# timeout. When the notebook host closes, its XEMBED plugs exit and
# flush their final output, so this normally returns at once; the
# timeout only guards against a plug that never exits, so apply()
# (called by main.sh after the notebook returns) never reads a
# half-written cnf1 and never hangs indefinitely.
#
# Do NOT use the `wait` builtin on the cnf1 producer: it is the last
# component of a pipeline (`listfeed | yad_list_print`), and `wait`
# on a pipeline job waits for *all* its components — including
# listfeed, which stays alive looping on its live fifo until oclean
# removes it. Waiting for it would hang the close indefinitely.
# Poll /proc instead: the producer is done when it disappears or
# becomes a zombie; bash reaps the zombie between commands.
wait_bounded() {
    local pid=$1 secs=${2:-3} i=0 max state
    [ -n "$pid" ] || return 0
    max=$((secs * 20))
    while [ "$i" -lt "$max" ]; do
        [ -d "/proc/$pid" ] || return 0
        state="$(awk '{print $3}' "/proc/$pid/stat" 2>/dev/null)"
        [ "$state" = "Z" ] && return 0
        sleep 0.05
        i=$((i + 1))
    done
    # Timeout: stop the producer (and its own children) and move on.
    pkill -9 -P "$pid" 2>/dev/null
    kill -9 "$pid" 2>/dev/null
    return 0
}

function notebook_1() {
    local nbret=0 printpid="" cnf3pid="" cnf4pid=""
    LIST_APPLY_BLOCKED=0

    native_lang_info="$(topic_language_notice)"
    cmd_mark="'$DS/mngr.sh' 'mark_as_learned' "\"${tpc}\"" 1"
    cmd_play="$DS/play.sh play_list"
    cmd_prac="$DS/practice/strt.sh"
    btn1="$(gettext "Edit")"
    btn2="$(gettext "Resources")"
    btn3="$(gettext "Share")"
    btn4="$(gettext "Delete")"
    cmd1="'$DS/mngr.sh' edit_list "\"${tpc}\"""
    cmd2="'$DS/ifs/tls.sh' attatchs"
    cmd3="'$DS/ifs/upld.sh' upld "\"${tpc}\"""
    cmd4="'$DS/mngr.sh' 'delete_topic' "\"${tpc}\"""
    chk1=$(($(grep -c '[^[:space:]]' <<< "${ls1}")*3))
    chk5=$(grep -c '[^[:space:]]' < "${DC_tlt}/index")

    list() { if [[ ${chk1} = ${chk5} ]]; then
    yad_cell_stream < "${DC_tlt}/index"; else [ -n "${ls1}" ] && \
    printf '%s\n' "${ls1}" | yad_cell_stream | \
    awk '{print ""$0"\nFALSE\n"""}'; fi; }

    # Live list: an external add.sh can append rows while open via --listen.
    # Fifo path formula is duplicated in ifs/extensions/add/add.sh index().
    listfifo="$DT/list_$(printf '%s' "$tpc" | md5sum | cut -c1-12).fifo"
    idmapfile="$DT/list_$(printf '%s' "$tpc" | md5sum | cut -c1-12).ids"
    rm -f "$listfifo" "$idmapfile"; mkfifo "$listfifo" 2>/dev/null
    # Mapa temporal id:<rowid> -> nombre original de la instantánea. Permite
    # detectar reutilización de rowid o renombrados durante el diálogo.
    [ -n "${ls1_rows:-}" ] && printf '%s\n' "$ls1_rows" >> "$idmapfile" 2>/dev/null
    listfeed() {
        list | add_pos_col
        while [ -p "$listfifo" ]; do timeout 5 cat "$listfifo" 2>/dev/null; done
    }

    # El notebook crea el socket XEMBED; debe existir antes de que los plugs
    # intenten incrustarse, si no su ventana queda sin mapear y no aparece.
    rm -f "$DT/nb.xid"
    yad --notebook --title="Idiomind - $tpc" \
    --name=Idiomind --class=Idiomind --key=$KEY \
    --always-print-result \
    --center --align=right \
    --window-icon=$DS/images/logo.png \
    --tab="  $(gettext "Learning") ($cfg1) " \
    --tab="  $(gettext "Learned") ($cfg2) " \
    --tab="  $(gettext "Note")  " \
    --tab="  $(gettext "Manage")  " \
    --width=530 --height=560 --borders=0 --tab-borders=0 \
    --button="$(gettext "Play")":"$cmd_play" \
    --button="$(gettext "Practice")":"$cmd_prac" \
    --button="$(gettext "Close")":2 \
    --print-xid="$DT/nb.xid" &
    local nbid=$!
    for _ in {1..30}; do [ -s "$DT/nb.xid" ] && break; sleep 0.1; done
    if [ ! -s "$DT/nb.xid" ]; then kill "$nbid" 2>/dev/null; return 1; fi
    # Vigilante: si el notebook no llega a mapearse (carrera de registro de
    # plugs de YAD), se mata para no dejar procesos huérfanos.
    ( sleep 5; X=$(cat "$DT/nb.xid" 2>/dev/null)
      if [ -n "$X" ] && ! xprop -id "$X" WM_STATE 2>/dev/null | grep -q "WM_STATE(WM_STATE)"; then
        kill -9 "$nbid" 2>/dev/null; pkill -9 -f "plug=$KEY" 2>/dev/null
      fi ) &
    local wdog=$!

    listfeed | yad_list_print --list --tabnum=1 \
    --plug=$KEY --print-all --separator='|' --listen \
    --image="$DS/images/$((stts%2)).png" --image-on-top \
    --dclick-action="$DS/vwr.sh 1" \
    --select-action="\"$DS/gui/yad_list_touch.sh\" \"$DT/.yad_list_print_$$.pid\"" \
    --print-column=1 --expand-column=1 --grid-lines=hor  --no-headers \
    --ellipsize=end --wrap-width=460 --ellipsize-cols=2 \
    --search-column=1 --regex-search --hide-column=5 --tooltip-column=5 \
    --limit=${yad_list_limit:-500} \
    --column=Name:TEXT \
    --scroll \
    --column=POS:HD --column=ID:HD --column=Learned:CHK --column=TIP:TEXT > "$cnf1" &
    printpid=$!
    sleep 0.15
    learnt_list_feed | \
    yad --list --tabnum=2 \
    --plug=$KEY --print-all --separator='|' \
    --dclick-action="$DS/vwr.sh 2"  \
    --expand-column=0 --no-headers \
    --ellipsize=end --wrap-width=460 --ellipsize-cols=1 \
    --limit=${yad_list_limit:-500} \
    --column=Name:TEXT --column=NR:HD --column=ID:HD &
    sleep 0.15
    yad --text-info --tabnum=3 \
    --text="<small>$(gettext "A space for notes, reminders, or anything you want to write down")</small>" \
    --plug=$KEY \
    --always-print-result \
    --show-uri --uri-color="#6591AA" \
    --filename="${note}" --editable --wrap \
    --fontname='vendana 11' --margins=14 > "$cnf3" &
    cnf3pid=$!
    sleep 0.15
    yad --form --tabnum=4 \
    --plug=$KEY \
    --scroll \
    --text="${lbl1}${info2}${native_lang_info}<small>$(gettext "Status:") $label_review</small>\n" \
    --borders=25 --columns=2 \
    --field=" $btn_review "!'gtk-apply':FBTN "$cmd_mark" \
    --field=" ":LBL " " \
    --field="<small>$(gettext "Rename")</small>" "${tpc}" \
    --field="\t\t\t\t\t\t\t\\t\t":LBL "_" \
    --field=" ":LBL " " \
    --field=" ":LBL " " \
    --field=" ":LBL " " \
    --field="$btn1":FBTN "$cmd1" \
    --field="$btn3":FBTN "$cmd3" \
    --field="$btn4":FBTN "$cmd4" > "$cnf4" &
    cnf4pid=$!
    sleep 0.15
    wait "$nbid"
    nbret=$?
    kill "$wdog" 2>/dev/null
    # The plugs die with the host and flush on exit; wait (bounded) for
    # the cnf1/cnf3/cnf4 producers so main.sh's apply() sees complete
    # files, without ever blocking indefinitely on a stuck plug.
    [ -n "$printpid" ] && wait_bounded "$printpid" 3
    [ -n "$cnf3pid" ] && wait_bounded "$cnf3pid" 3
    [ -n "$cnf4pid" ] && wait_bounded "$cnf4pid" 3

    # Sincronización explícita: sólo el cierre por botón (2/3) puede aplicar
    # casillas, y únicamente si el productor terminó y dejó un marcador
    # íntegro. La X/Esc (252) nunca aplica casillas: se considera descarte.
    local syncfile sync_state sync_valid sync_bad sync_ok=0
    syncfile="$DT/.yad_list_print_$$.synced"
    if [ -f "$syncfile" ]; then
        read -r sync_state sync_valid sync_bad < "$syncfile" 2>/dev/null
        case "$sync_state" in
            ok)
                case "${sync_valid:-}" in
                    ''|*[!0-9]*) sync_valid=0 ;;
                esac
                case "${sync_bad:-}" in
                    ''|*[!0-9]*) sync_bad=0 ;;
                esac
                if [ "$sync_bad" -eq 0 ] && \
                   { [ "$sync_valid" -gt 0 ] || [ "${cfg1:-0}" -eq 0 ]; }; then
                    sync_ok=1
                fi
                ;;
        esac
    fi
    if [ "$nbret" -eq 252 ]; then
        LIST_APPLY_BLOCKED=1
        [ "${cfg1:-0}" -gt 0 ] && list_notify \
            "$(gettext "Window closed without saving the checkbox changes. Use the Close button to save them.")" \
            2>/dev/null || :
    elif { [ "$nbret" -eq 2 ] || [ "$nbret" -eq 3 ]; } && [ "$sync_ok" -ne 1 ]; then
        LIST_APPLY_BLOCKED=1
        list_notify \
            "$(gettext "Could not confirm the checkbox state. No learning changes were applied.")" \
            2>/dev/null || :
    fi
    yad_close_code "$nbret"
} >/dev/null 2>&1

# TODO
function notebook_2() {
    local nbret=0 printpid="" cnf3pid="" cnf4pid=""

	native_lang_info="$(topic_language_notice)"
	cmd_play="$DS/play.sh play_list"
    cmd_mark="'$DS/mngr.sh' 'mark_to_learn' "\"${tpc}\"" 1"
    btn1="$(gettext "Edit")"
    btn2="$(gettext "Resources")"
    btn3="$(gettext "Share")"
    btn4="$(gettext "Delete")"
    cmd1="'$DS/mngr.sh' edit_list "\"${tpc}\"""
    cmd2="'$DS/ifs/tls.sh' attatchs"
    cmd3="'$DS/ifs/upld.sh' upld "\"${tpc}\"""
    cmd4="'$DS/mngr.sh' 'delete_topic' "\"${tpc}\"""
    
    # El notebook crea el socket XEMBED; debe existir antes de los plugs.
    rm -f "$DT/nb.xid"
    yad --notebook --title="Idiomind - $tpc" \
    --name=Idiomind --class=Idiomind --key=$KEY \
    --always-print-result --no-buttons \
    --center --align=right --ellipsize=END \
    --window-icon=$DS/images/logo.png \
    --tab="  $(gettext "Learning") (0) " \
    --tab="  $(gettext "Learned") ($cfg2) " \
    --tab="  $(gettext "Note")  " \
    --tab="  $(gettext "Manage")  " \
    --width=530 --height=530 --borders=0 --tab-borders=0 \
    --print-xid="$DT/nb.xid" &
    local nbid=$!
    for _ in {1..30}; do [ -s "$DT/nb.xid" ] && break; sleep 0.1; done
    if [ ! -s "$DT/nb.xid" ]; then kill "$nbid" 2>/dev/null; return 1; fi
    # Vigilante: si el notebook no llega a mapearse (carrera de registro de
    # plugs de YAD), se mata para no dejar procesos huérfanos.
    ( sleep 5; X=$(cat "$DT/nb.xid" 2>/dev/null)
      if [ -n "$X" ] && ! xprop -id "$X" WM_STATE 2>/dev/null | grep -q "WM_STATE(WM_STATE)"; then
        kill -9 "$nbid" 2>/dev/null; pkill -9 -f "plug=$KEY" 2>/dev/null
      fi ) &
    local wdog=$!

	yad --multi-progress --tabnum=1 \
	--text="$pres\n\n\n<small>$info6 </small>" \
	--plug=$KEY --image=hourglass\
	--align=center --borders=60 --bar="":NORM $days_to_review_porcent &
    learnt_list_feed |yad --list --tabnum=2 \
    --plug=$KEY --print-all --separator='|' \
    --dclick-action="$DS/vwr.sh 2" --grid-lines=hor \
    --expand-column=0 --no-headers --ellipsize=end \
    --search-column=1 --regex-search \
    --limit=${yad_list_limit:-500} \
    --column=Name:TEXT --column=NR:HD --column=ID:HD &
    sleep 0.15
    yad --text-info --tabnum=3 --window-icon=idiomind \
    --plug=$KEY \
    --text="<small>$(gettext "A space for notes, reminders, or anything you want to write down")</small>" \
    --show-uri --uri-color="#6591AA" \
    --filename="${note}" --editable --wrap \
    --fontname='vendana 11' --margins=14 > "$cnf3" &
    cnf3pid=$!
    sleep 0.15
    if [ $stts = 7 ] || [ $stts = 8 ] || [ $stts = 9 ] || [ $stts = 10 ] || [ ${days_to_review_porcent} -ge 100 ]; then 
    yad --form --tabnum=4 \
    --plug=$KEY \
    --scroll \
    --text="$lbl1${native_lang_info}<small>$(gettext "Status:") $label_review</small>\n" \
    --borders=25 --columns=2 \
    --field=" $btn_review  "!'view-refresh':FBTN "$cmd_mark" \
    --field=" ":LBL " " \
    --field="<small>$(gettext "Rename")</small>" "${tpc}" \
    --field="\t\t\t\t\t\t\t\\t\t":LBL "_" \
    --field=" ":LBL " " \
    --field=" ":LBL " " \
    --field=" ":LBL " " \
    --field="$btn1":FBTN "$cmd1" \
    --field="$btn3":FBTN "$cmd3" \
    --field="$btn4":FBTN "$cmd4" > "$cnf4" &
    cnf4pid=$!
    sleep 0.15
    else
    yad --form --tabnum=4 \
    --plug=$KEY \
    --text="$lbl1${native_lang_info}<small>$(gettext "Status:") $label_review</small>\n" \
    --borders=25 --columns=2 \
    --field=" ":LBL " " \
    --field=" ":LBL " " \
    --field="<small>$(gettext "Rename")</small>" "${tpc}" \
    --field="\t\t\t\t\t\t\t\\t\t":LBL "_" \
    --field=" ":LBL " " \
    --field=" ":LBL " " \
    --field=" ":LBL " " \
    --field="$btn1":FBTN "$cmd1" \
    --field="$btn3":FBTN "$cmd3" \
    --field="$btn4":FBTN "$cmd4" > "$cnf4" &
    cnf4pid=$!
    sleep 0.15
    fi
    wait "$nbid"
    nbret=$?
    kill "$wdog" 2>/dev/null
    # The plugs die with the host and flush on exit; wait (bounded) for
    # the cnf1/cnf3/cnf4 producers so main.sh's apply() sees complete
    # files, without ever blocking indefinitely on a stuck plug.
    [ -n "$printpid" ] && wait_bounded "$printpid" 3
    [ -n "$cnf3pid" ] && wait_bounded "$cnf3pid" 3
    [ -n "$cnf4pid" ] && wait_bounded "$cnf4pid" 3
    yad_close_code "$nbret"
     
} >/dev/null 2>&1


function notebook_3() {
    local nbret=0 printpid="" cnf3pid="" cnf4pid=""

	native_lang_info="$(topic_language_notice)"
	
	cmd_play="$DS/play.sh play_list"
	cmd_prac="$DS/practice/strt.sh"
    cmd_mark="'$DS/mngr.sh' 'mark_to_learn' "\"${tpc}\"" 1"
    btn1="$(gettext "Edit")"
    btn2="$(gettext "Resources")"
    btn3="$(gettext "Share")"
    btn4="$(gettext "Delete")"
    cmd1="'$DS/mngr.sh' edit_list "\"${tpc}\"""
    cmd2="'$DS/ifs/tls.sh' attatchs"
    cmd3="'$DS/ifs/upld.sh' upld "\"${tpc}\"""
    cmd4="'$DS/mngr.sh' 'delete_topic' "\"${tpc}\"""

    # El notebook crea el socket XEMBED; debe existir antes de los plugs.
    rm -f "$DT/nb.xid"
    yad --notebook --title="Idiomind - $tpc" \
    --name=Idiomind --class=Idiomind --key=$KEY \
    --always-print-result \
    --center --align=right --ellipsize=END \
    --window-icon=$DS/images/logo.png \
    --tab="  $(gettext "Learned") ($cfg2) " \
    --tab="  $(gettext "Note")  " \
    --tab="  $(gettext "Manage")  " \
    --width=530 --height=560 --borders=0 --tab-borders=0 \
    --button="$(gettext "Play")":"$cmd_play" \
    --button="$(gettext "Practice")":"$cmd_prac" \
    --print-xid="$DT/nb.xid" &
    local nbid=$!
    for _ in {1..30}; do [ -s "$DT/nb.xid" ] && break; sleep 0.1; done
    if [ ! -s "$DT/nb.xid" ]; then kill "$nbid" 2>/dev/null; return 1; fi
    # Vigilante: si el notebook no llega a mapearse (carrera de registro de
    # plugs de YAD), se mata para no dejar procesos huérfanos.
    ( sleep 5; X=$(cat "$DT/nb.xid" 2>/dev/null)
      if [ -n "$X" ] && ! xprop -id "$X" WM_STATE 2>/dev/null | grep -q "WM_STATE(WM_STATE)"; then
        kill -9 "$nbid" 2>/dev/null; pkill -9 -f "plug=$KEY" 2>/dev/null
      fi ) &
    local wdog=$!

    learnt_list_feed |yad --list --tabnum=1 \
    --window-icon=idiomind --plug=$KEY --print-all --separator='|' \
    --image="$DS/images/2.png" --image-on-top \
    --dclick-action="$DS/vwr.sh 2" \
    --expand-column=0 --no-headers --grid-lines=hor --ellipsize=end \
    --search-column=1 --regex-search \
    --limit=${yad_list_limit:-500} \
    --column=Name:TEXT --column=NR:HD --column=ID:HD &
    sleep 0.15
    yad --text-info --tabnum=2 \
    --text="<small>$(gettext "A space for notes, reminders, or anything you want to write down")</small>" \
    --plug=$KEY \
    --show-uri --uri-color="#6591AA" \
    --filename="${note}" --editable --wrap \
    --fontname='vendana 11' --margins=14 > "$cnf3" &
    cnf3pid=$!
    sleep 0.15
    yad --form --tabnum=3 \
    --plug=$KEY \
    --scroll \
    --text="$lbl1${native_lang_info}\n" \
    --borders=25 --columns=2 \
    --field=" ":LBL " " \
    --field=" ":LBL " " \
    --field="<small>$(gettext "Rename")</small>" "${tpc}" \
    --field="\t\t\t\t\t\t\t\\t\t":LBL "_" \
    --field=" ":LBL " " \
    --field=" ":LBL " " \
    --field=" ":LBL " " \
    --field="$btn1":FBTN "$cmd1" \
    --field="$btn3":FBTN "$cmd3" \
    --field="$btn4":FBTN "$cmd4" > "$cnf4" &
    cnf4pid=$!
    sleep 0.15
    wait "$nbid"
    nbret=$?
    kill "$wdog" 2>/dev/null
    # The plugs die with the host and flush on exit; wait (bounded) for
    # the cnf1/cnf3/cnf4 producers so main.sh's apply() sees complete
    # files, without ever blocking indefinitely on a stuck plug.
    [ -n "$printpid" ] && wait_bounded "$printpid" 3
    [ -n "$cnf3pid" ] && wait_bounded "$cnf3pid" 3
    [ -n "$cnf4pid" ] && wait_bounded "$cnf4pid" 3
    yad_close_code "$nbret"
} >/dev/null 2>&1


function dialog_1() {
	
    yad --title="$(gettext "Review")  \"${tpc}\"" \
    --class=idiomind --name=Idiomind \
    --text="$(gettext "<b>Would you like to review it?</b>\n The waiting period already has been completed.")" \
    --image="$DS/images/review.png" \
    --window-icon=$DS/images/logo.png \
    --buttons-layout=spread --fixed --center --on-top \
    --width=440 --height=115 --borders=8 \
    --button=" $(gettext "Not Yet") ":1 \
    --button=" $(gettext "Yes") ":2
}


function tpc_view() {

    # El notebook crea el socket XEMBED; debe existir antes de los plugs.
    rm -f "$DT/nb.xid"
    yad --notebook --title="$name" \
    --name=Idiomind --class=Idiomind --key=$KEY \
    --always-print-result \
    --center --align=right \
    --window-icon=$DS/images/logo.png \
    --tab="  $(gettext "Notes") " \
    --tab="  $(gettext "Details")  " \
    --width=530 --height=560 --borders=0 --tab-borders=0 \
    --button="$(gettext "Install")":0 \
    --button="$(gettext "Close")":1 \
    --response=1 \
    --print-xid="$DT/nb.xid" &
    local nbid=$!
    for _ in {1..30}; do [ -s "$DT/nb.xid" ] && break; sleep 0.1; done
    if [ ! -s "$DT/nb.xid" ]; then kill "$nbid" 2>/dev/null; return 1; fi
    # Vigilante: si el notebook no llega a mapearse (carrera de registro de
    # plugs de YAD), se mata para no dejar procesos huérfanos.
    ( sleep 5; X=$(cat "$DT/nb.xid" 2>/dev/null)
      if [ -n "$X" ] && ! xprop -id "$X" WM_STATE 2>/dev/null | grep -q "WM_STATE(WM_STATE)"; then
        kill -9 "$nbid" 2>/dev/null; pkill -9 -f "plug=$KEY" 2>/dev/null
      fi ) &
    local wdog=$!

    _lst | yad --list --tabnum=1 \
    --plug=$KEY --print-all --separator='|' \
    --dclick-action="/usr/share/idiomind/play.sh play_word" \
    --select-action="/usr/share/idiomind/play.sh play_word" \
    --print-column=1 --expand-column=1 --grid-lines=hor  --no-headers \
    --ellipsize=end --wrap-width=460 --ellipsize-cols=2 \
    --search-column=1 --regex-search --hide-column=2 --tooltip-column=2 \
    --column=Name:TEXT --column=TIP:TEXT &
    echo "$note" | yad --text-info --tabnum=2 --window-icon=idiomind \
    --text="${itxt}\n" \
    --plug=$KEY --borders=10 \
    --always-print-result \
    --show-uri --uri-color="#6591AA" \
    --wrap \
    --fontname='vendana 11' --margins=14  &
    local nbrc
    wait "$nbid"
    nbrc=$?
    kill "$wdog" 2>/dev/null
    return "$nbrc"
} >/dev/null 2>&1


function panelini() {
	
	geometry=$(cdb ${cfgdb} 1 geom vals)
    if [ -z "$geometry" ]; then geometry="0x0"; fi
	
	 #--select-action="/usr/share/idiomind/ifs/tasks.sh"
	(if [ -s "$DT/tasks"  ]; then cat "$DT/tasks"; \
	else echo "$(gettext "no tasks")"; fi) \
	| yad --title="Idiomind" --list \
    --name=Idiomind --class=Idiomind --dclick-action="" \
    --separator="" --expander="$(gettext "Tasks")" \
    --scroll --grid-lines=hor \
    --dclick-action="/usr/share/idiomind/ifs/tasks.sh" \
    --window-icon=$DS/images/logo.png \
    --hscroll-policy=auto --vscroll-policy=never \
    --expand-column=1 --no-click --no-headers \
    --text-align=left --align=left --buttons-layout=spread \
    --geometry="${geometry}" --borders=4  --column=Name:TEXT \
    --fixed --width=20 --height=20 \
    --button=""!'list-add'!"$(gettext "Add Note, which can be a word or a sentence")":"$DS/add.sh 'new_items'" \
    --button=""!'go-home'!"$(gettext "My Active Topic")":"idiomind 'topic'" \
    --button=""!'gtk-index'!"$(gettext "My topics")":"$DS/chng.sh"  \
    --button=""!'list-add'!"$(gettext "Add Note, which can be a word or a sentence")":"$DS/add.sh 'new_items'"
}

