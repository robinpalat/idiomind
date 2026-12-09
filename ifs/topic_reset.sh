#!/bin/bash
# -*- ENCODING: UTF-8 -*-
#
# topic_reset.sh — reinicio integral del estado de un topic.
#
# Responsabilidad:
#   - restart_topic: devolver el topic activo a stts=1, borrar reviews,
#     learning/learnt, origins, pending y evidence, reconstruir learning
#     desde data, resetear repass y refrescar índice/tareas.
#
# Funciones públicas:
#   restart_topic (sin argumentos; usa el tpc activo del contexto)
#
# Dependencias:
#   - contexto: tpc, DC_tlt, DM_tlt, tpcdb, shrdb, DT, DS;
#   - ifs/cmns.sh: msg_2, yad_kill, tpc_db, cleanups;
#   - practice/consolidation.sh: practice_schema_ensure y tablas de evidencia;
#   - mngr.sh mkmn, ifs/tls.sh colorize,
#     ifs/extensions/start/update_tasks.sh, idiomind topic.
#
# Efectos persistentes: stts, reviews, learning/learnt, config.repass,
# Learned_origin/Learned_pending, Practice_evidence, T1–T10 y practice/.
# No modifica data, note, note.bk, stts.bk, words, sentences, marks ni media.
#
# No es atómico y conserva el comportamiento y silenciamiento de errores
# existentes. Este archivo solo define funciones.


# ---------------------------------------------------------------------------
# Validación y coordinación de locks (Fase 3.4.2)
# ---------------------------------------------------------------------------

_TOPIC_RESET_LOCK_TOKEN=""

_topic_reset_error() {
    printf 'topic_reset: %s\n' "$*" >&2
    if [ -n "${DT:-}" ]; then
        mkdir -p "$DT" 2>/dev/null || :
        printf '%s: %s\n' "$(date '+%F %T')" "$*" \
            >> "$DT/topic_reset.err" 2>/dev/null || :
    fi
}

_topic_reset_lock_release() {
    local token="${_TOPIC_RESET_LOCK_TOKEN:-}" f line
    [ -n "$token" ] || return 0
    for f in "$DT/ps_lk" "$DT/rm_lk"; do
        [ -f "$f" ] || continue
        line="$(sed -n 1p "$f" 2>/dev/null)"
        if [ "$line" = "$token" ]; then
            rm -f "$f"
        fi
    done
    _TOPIC_RESET_LOCK_TOKEN=""
}

_topic_reset_lock_acquire() {
    local token="$$-$(date +%s%N)-$RANDOM"
    _TOPIC_RESET_LOCK_TOKEN="$token"

    # ps_lk: edits/add/play/main-session coordination.
    if ! ( set -C; printf '%s\n' "$token" > "$DT/ps_lk" ) 2>/dev/null; then
        _TOPIC_RESET_LOCK_TOKEN=""
        _topic_reset_error "lock busy or not writable: $DT/ps_lk"
        return 1
    fi
    # rm_lk: destructive topic operations (delete/rename) and reset.
    if ! ( set -C; printf '%s\n' "$token" > "$DT/rm_lk" ) 2>/dev/null; then
        _topic_reset_lock_release
        _topic_reset_error "lock busy or not writable: $DT/rm_lk"
        return 1
    fi
    return 0
}

_topic_reset_validate() {
    local confdir="${DC_tlt:-}" datafile tables tcount f

    [ -n "${tpc:-}" ] || { _topic_reset_error "missing tpc"; return 1; }
    [ -n "$confdir" ] && [ -d "$confdir" ] \
        || { _topic_reset_error "missing topic configuration directory"; return 1; }
    [ -d "${DM_tlt:-}" ] \
        || { _topic_reset_error "missing topic directory"; return 1; }

    datafile="$confdir/data"
    [ -f "$datafile" ] && [ -r "$datafile" ] \
        || { _topic_reset_error "data is missing or unreadable: $datafile"; return 1; }

    [ -f "${tpcdb:-}" ] && [ -r "$tpcdb" ] && [ -w "$tpcdb" ] \
        || { _topic_reset_error "topic database is missing or not writable: ${tpcdb:-}"; return 1; }

    command -v sqlite3 >/dev/null 2>&1 \
        || { _topic_reset_error "sqlite3 is not available"; return 1; }
    [ "$(sqlite3 "$tpcdb" 'pragma quick_check;' 2>/dev/null | head -n1)" = ok ] \
        || { _topic_reset_error "topic database failed quick_check"; return 1; }

    tables="$(sqlite3 "$tpcdb" "select count(*) from sqlite_master where type='table' and name in ('reviews','learning','learnt','config');" 2>/dev/null)"
    [ "$tables" = 4 ] \
        || { _topic_reset_error "required topic tables are missing"; return 1; }

    [ -f "${shrdb:-}" ] && [ -r "$shrdb" ] && [ -w "$shrdb" ] \
        || { _topic_reset_error "shared database is missing or not writable: ${shrdb:-}"; return 1; }
    tcount="$(sqlite3 "$shrdb" "select count(*) from sqlite_master where type='table' and name in ('T1','T2','T3','T4','T5','T6','T7','T8','T9','T10');" 2>/dev/null)"
    [ "$tcount" = 10 ] \
        || { _topic_reset_error "required T1-T10 tables are missing"; return 1; }

    [ -w "$confdir" ] \
        || { _topic_reset_error "topic configuration directory is not writable"; return 1; }
    if [ -e "$confdir/stts" ] && [ ! -w "$confdir/stts" ]; then
        _topic_reset_error "stts is not writable"; return 1
    fi
    [ -w "${DT:-}" ] \
        || { _topic_reset_error "runtime directory is not writable"; return 1; }

    # The historical implementation skips practice cleanup if consolidation is
    # unavailable. Deleting practice logs without that cleanup is not safe.
    if [ -d "$confdir/practice" ]; then
        [ -r "$DS/practice/consolidation.sh" ] \
            || { _topic_reset_error "practice exists but consolidation.sh is unavailable"; return 1; }
    fi

    for f in "$DS/stop.sh" "$DS/mngr.sh" "$DS/ifs/tls.sh" \
             "$DS/ifs/extensions/start/update_tasks.sh"; do
        [ -x "$f" ] || { _topic_reset_error "required executable is missing: $f"; return 1; }
    done
    command -v idiomind >/dev/null 2>&1 \
        || { _topic_reset_error "idiomind command is unavailable"; return 1; }

    # These locks protect writers that can modify the topic DB while reset is
    # preparing. They are not a substitute for a global lock.
    for f in "$DT/el_lk" "$DT/in_lk" "$DT/mn_lk" "$DT/co_lk" "$DT/tpc_lk"; do
        if [ -e "$f" ]; then
            _topic_reset_error "conflicting lock is present: $f"
            return 1
        fi
    done

    return 0
}

restart_topic() {
		
	 msg_2 "<b>\"$tpc\"</b>\n\n$(gettext "Are you sure you want to restart topic status?")\n" \
	 view-refresh "$(gettext "Yes")" "$(gettext "Cancel")" "$(gettext "Confirm")"
  
	if [ $? = 0 ]; then

		if ! _topic_reset_lock_acquire; then
			return 1
		fi
		if ! _topic_reset_validate; then
			_topic_reset_lock_release
			return 1
		fi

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
		_topic_reset_lock_release
		idiomind topic
	fi

} >/dev/null 2>&1
