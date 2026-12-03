#!/bin/bash

rename_txn_journal_path() {
    printf '%s/.rename-journal\n' "$1"
}

rename_txn_sql_escape() {
    printf '%s' "$1" | sed "s/'/''/g"
}

rename_txn_count_sql() {
    local db="$1" table="$2" column="$3" value="$4" n
    [ -f "$db" ] || { printf '0\n'; return; }
    value="$(rename_txn_sql_escape "$value")"
    n="$(sqlite3 "$db" "select count(*) from ${table} where ${column}='${value}';" 2>/dev/null)"
    case "$n" in
        ''|*[!0-9]*) n=0 ;;
    esac
    printf '%s\n' "$n"
}

rename_txn_count_data() {
    local file="$1" value="$2" n
    [ -f "$file" ] || { printf '0\n'; return; }
    n="$(grep -F -c -- "trgt{${value}}" "$file" 2>/dev/null)"
    case "$n" in
        ''|*[!0-9]*) n=0 ;;
    esac
    printf '%s\n' "$n"
}

rename_txn_count_logs() {
    local dir="$1" value="$2" total=0 file n
    [ -d "$dir" ] || { printf '0\n'; return; }
    while IFS= read -r -d '' file; do
        n="$(grep -F -x -c -- "$value" "$file" 2>/dev/null)"
        case "$n" in
            ''|*[!0-9]*) n=0 ;;
        esac
        total=$((total + n))
    done < <(find "$dir" -maxdepth 1 -type f -print0 2>/dev/null)
    printf '%s\n' "$total"
}

rename_txn_counts() {
    local conf="$1" old="$2" db="$1/tpc"
    printf 'old_data=%s\n' "$(rename_txn_count_data "$conf/data" "$old")"
    printf 'old_Data=%s\n' "$(rename_txn_count_sql "$db" Data trgt "$old")"
    printf 'old_learning=%s\n' "$(rename_txn_count_sql "$db" learning list "$old")"
    printf 'old_learnt=%s\n' "$(rename_txn_count_sql "$db" learnt list "$old")"
    printf 'old_words=%s\n' "$(rename_txn_count_sql "$db" words list "$old")"
    printf 'old_sentences=%s\n' "$(rename_txn_count_sql "$db" sentences list "$old")"
    printf 'old_marks=%s\n' "$(rename_txn_count_sql "$db" marks list "$old")"
    printf 'old_evidence=%s\n' "$(rename_txn_count_sql "$db" Practice_evidence note "$old")"
    printf 'old_origin=%s\n' "$(rename_txn_count_sql "$db" Learned_origin note "$old")"
    printf 'old_pending=%s\n' "$(rename_txn_count_sql "$db" Learned_pending note "$old")"
    printf 'old_logs=%s\n' "$(rename_txn_count_logs "$conf/practice" "$old")"
}

rename_txn_new_counts() {
    local conf="$1" new="$2" db="$1/tpc"
    printf 'new_data=%s\n' "$(rename_txn_count_data "$conf/data" "$new")"
    printf 'new_Data=%s\n' "$(rename_txn_count_sql "$db" Data trgt "$new")"
    printf 'new_learning=%s\n' "$(rename_txn_count_sql "$db" learning list "$new")"
    printf 'new_learnt=%s\n' "$(rename_txn_count_sql "$db" learnt list "$new")"
    printf 'new_words=%s\n' "$(rename_txn_count_sql "$db" words list "$new")"
    printf 'new_sentences=%s\n' "$(rename_txn_count_sql "$db" sentences list "$new")"
    printf 'new_marks=%s\n' "$(rename_txn_count_sql "$db" marks list "$new")"
    printf 'new_evidence=%s\n' "$(rename_txn_count_sql "$db" Practice_evidence note "$new")"
    printf 'new_origin=%s\n' "$(rename_txn_count_sql "$db" Learned_origin note "$new")"
    printf 'new_pending=%s\n' "$(rename_txn_count_sql "$db" Learned_pending note "$new")"
    printf 'new_logs=%s\n' "$(rename_txn_count_logs "$conf/practice" "$new")"
}

rename_txn_journal_value() {
    local key="$1" journal="$2"
    sed -n "s/^${key}=//p" "$journal" 2>/dev/null | sed -n '1p'
}

rename_txn_begin() {
    local conf="$1" topic="$2" old="$3" new="$4" type="$5" cdid="$6"
    local did="${7:-}" list="${8:-}" sid="${9:-}"
    local journal id backup bq old_image
    journal="$(rename_txn_journal_path "$topic")"
    rename_txn_recover_topic "$conf" "$topic" >/dev/null 2>&1 || return 1
    id="$(date +%s).$$"
    backup="$topic/.rename-txn.$id"
    rm -rf "$backup"
    mkdir -p "$backup/conf" "$backup/media" || return 1
    if ! cp -a "$conf/." "$backup/conf/" 2>/dev/null; then
        rm -rf "$backup"
        return 1
    fi
    if [ -f "$conf/tpc" ]; then
        rm -f "$backup/conf/tpc"
        bq="$(printf '%s' "$backup/conf/tpc" | sed "s/'/''/g")"
        if ! sqlite3 "$conf/tpc" ".backup '${bq}'" >/dev/null 2>&1; then
            cp -f "$conf/tpc" "$backup/conf/tpc" || { rm -rf "$backup"; return 1; }
        fi
    fi
    if [ -n "$cdid" ] && [ -f "$topic/$cdid.mp3" ]; then
        cp -a "$topic/$cdid.mp3" "$backup/media/topic-audio.mp3" || { rm -rf "$backup"; return 1; }
    fi
    old_image="$topic/images/${old,,}.jpg"
    if [ -f "$old_image" ]; then
        cp -a "$old_image" "$backup/media/old-image.jpg" || { rm -rf "$backup"; return 1; }
    fi
    {
        printf 'txn=%s\n' "$id"
        printf 'backup=%s\n' "$backup"
        printf 'old=%s\n' "$old"
        printf 'new=%s\n' "$new"
        printf 'type=%s\n' "$type"
        printf 'old_cdid=%s\n' "$cdid"
        printf 'did=%s\nlist=%s\nsid=%s\n' "$did" "$list" "$sid"
        if [[ "$did" =~ ^[0-9]+$ ]]; then
            _btbl=learning; [ "$list" = 2 ] && _btbl=learnt
            printf 'did_trgt=%s\n' "$(sqlite3 "$conf/tpc" "select trgt from Data where rowid=${did};" 2>/dev/null)"
            printf 'sid_trgt=%s\n' "$(sqlite3 "$conf/tpc" "select list from ${_btbl} where rowid=${sid};" 2>/dev/null)"
        fi
        rename_txn_counts "$conf" "$old"
        rename_txn_new_counts "$conf" "$new"
    } > "$journal.tmp" || { rm -rf "$backup"; rm -f "$journal.tmp"; return 1; }
    mv -f "$journal.tmp" "$journal" || { rm -rf "$backup"; rm -f "$journal.tmp"; return 1; }
    return 0
}

rename_txn_validate() {
    local conf="$1" topic="$2" old="$3" new="$4" journal
    local backup before after
    journal="$(rename_txn_journal_path "$topic")"
    [ -f "$journal" ] || return 1
    backup="$(rename_txn_journal_value backup "$journal")"
    [ -n "$backup" ] && [ -d "$backup/conf" ] || return 1
    grep -F -q -- "trgt{${new}}" "$conf/data" 2>/dev/null || return 1
    before="$(rename_txn_journal_value old_data "$journal")"
    after="$(rename_txn_count_data "$conf/data" "$old")"
    [ "${after:-0}" -lt "${before:-0}" ] || return 1
    before="$(rename_txn_journal_value old_Data "$journal")"
    after="$(rename_txn_count_sql "$conf/tpc" Data trgt "$old")"
    [ "$after" = "0" ] || return 1
    after="$(rename_txn_count_sql "$conf/tpc" Data trgt "$new")"
    [ "$after" -gt 0 ] || return 1
    local table column key
    for spec in "learning:list" "learnt:list" "words:list" "sentences:list" "marks:list" \
                "Practice_evidence:note" "Learned_origin:note" "Learned_pending:note"; do
        table="${spec%%:*}"
        column="${spec##*:}"
        key="old_${table}"
        before="$(rename_txn_journal_value "$key" "$journal")"
        [ "${before:-0}" -gt 0 ] || continue
        after="$(rename_txn_count_sql "$conf/tpc" "$table" "$column" "$old")"
        [ "$after" = "0" ] || return 1
        after="$(rename_txn_count_sql "$conf/tpc" "$table" "$column" "$new")"
        [ "$after" -gt 0 ] || return 1
    done
    before="$(rename_txn_journal_value old_logs "$journal")"
    if [ "${before:-0}" -gt 0 ]; then
        after="$(rename_txn_count_logs "$conf/practice" "$old")"
        [ "$after" = "0" ] || return 1
        after="$(rename_txn_count_logs "$conf/practice" "$new")"
        [ "$after" -ge "$before" ] || return 1
    fi
    return 0
}

rename_txn_validate_row() { # conf topic old new did list sid
    local conf="$1" topic="$2" old="$3" new="$4" did="$5" list="$6" sid="$7"
    local journal backup before_old before_new after table column key others
    journal="$(rename_txn_journal_path "$topic")"
    [ -f "$journal" ] || return 1
    backup="$(rename_txn_journal_value backup "$journal")"
    [ -n "$backup" ] && [ -d "$backup/conf" ] || return 1
    [[ "$did" =~ ^[0-9]+$ ]] || return 1
    [[ "$sid" =~ ^[0-9]+$ ]] || return 1
    [ "$(rename_txn_journal_value did "$journal")" = "$did" ] || return 1
    [ "$(rename_txn_journal_value list "$journal")" = "$list" ] || return 1
    [ "$(rename_txn_journal_value sid "$journal")" = "$sid" ] || return 1
    [ "$(rename_txn_journal_value did_trgt "$journal")" = "$old" ] || return 1
    [ "$(rename_txn_journal_value sid_trgt "$journal")" = "$old" ] || return 1
    grep -F -q -- "trgt{${new}}" "$conf/data" 2>/dev/null || return 1

    # data: la línea seleccionada pasó old -> new; el resto no cambia.
    before_old="$(rename_txn_journal_value old_data "$journal")"
    before_new="$(rename_txn_journal_value new_data "$journal")"
    after="$(rename_txn_count_data "$conf/data" "$old")"
    [ "${after:-0}" -eq $(( ${before_old:-0} - 1 )) ] || return 1
    after="$(rename_txn_count_data "$conf/data" "$new")"
    [ "${after:-0}" -eq $(( ${before_new:-0} + 1 )) ] || return 1

    # Data: exactamente la fila seleccionada cambia de nombre.
    before_old="$(rename_txn_journal_value old_Data "$journal")"
    before_new="$(rename_txn_journal_value new_Data "$journal")"
    after="$(rename_txn_count_sql "$conf/tpc" Data trgt "$old")"
    [ "${after:-0}" -eq $(( ${before_old:-0} - 1 )) ] || return 1
    after="$(rename_txn_count_sql "$conf/tpc" Data trgt "$new")"
    [ "${after:-0}" -eq $(( ${before_new:-0} + 1 )) ] || return 1
    [ "$(sqlite3 "$conf/tpc" "select count(*) from Data where rowid=${did} and trgt='${new//\'/\'\'}';" 2>/dev/null)" = 1 ] || return 1
    others=$(( ${before_old:-0} - 1 ))

    # Sólo la tabla de estado seleccionada cambia una fila.
    case "$list" in 1) table=learning ;; 2) table=learnt ;; *) return 1 ;; esac
    before_old="$(rename_txn_journal_value "old_${table}" "$journal")"
    before_new="$(rename_txn_journal_value "new_${table}" "$journal")"
    after="$(rename_txn_count_sql "$conf/tpc" "$table" list "$old")"
    [ "${after:-0}" -eq $(( ${before_old:-0} - 1 )) ] || return 1
    after="$(rename_txn_count_sql "$conf/tpc" "$table" list "$new")"
    [ "${after:-0}" -eq $(( ${before_new:-0} + 1 )) ] || return 1
    [ "$(sqlite3 "$conf/tpc" "select count(*) from ${table} where rowid=${sid} and list='${new//\'/\'\'}';" 2>/dev/null)" = 1 ] || return 1

    # Metadatos por nombre: si quedan homónimas se conservan; si era la
    # última, se migran al nombre nuevo.
    for key in Practice_evidence Learned_origin Learned_pending; do
        before_old="$(rename_txn_journal_value "old_${key/Practice_evidence/evidence}" "$journal")"
        case "$key" in
            Practice_evidence) before_old="$(rename_txn_journal_value old_evidence "$journal")" ;;
            Learned_origin) before_old="$(rename_txn_journal_value old_origin "$journal")" ;;
            Learned_pending) before_old="$(rename_txn_journal_value old_pending "$journal")" ;;
        esac
        before_new="$(rename_txn_journal_value "new_${key/Practice_evidence/evidence}" "$journal")"
        case "$key" in
            Practice_evidence) before_new="$(rename_txn_journal_value new_evidence "$journal")" ;;
            Learned_origin) before_new="$(rename_txn_journal_value new_origin "$journal")" ;;
            Learned_pending) before_new="$(rename_txn_journal_value new_pending "$journal")" ;;
        esac
        after="$(rename_txn_count_sql "$conf/tpc" "$key" note "$old")"
        if [ "${others}" -gt 0 ]; then
            [ "${after:-0}" -eq "${before_old:-0}" ] || return 1
        else
            [ "${after:-0}" = "0" ] || return 1
            after="$(rename_txn_count_sql "$conf/tpc" "$key" note "$new")"
            [ "${after:-0}" -ge "${before_new:-0}" ] || return 1
        fi
    done
    before_old="$(rename_txn_journal_value old_logs "$journal")"
    before_new="$(rename_txn_journal_value new_logs "$journal")"
    after="$(rename_txn_count_logs "$conf/practice" "$old")"
    if [ "${others}" -gt 0 ]; then
        [ "${after:-0}" -eq "${before_old:-0}" ] || return 1
    else
        [ "${after:-0}" = "0" ] || return 1
        after="$(rename_txn_count_logs "$conf/practice" "$new")"
        [ "${after:-0}" -ge "${before_new:-0}" ] || return 1
    fi
    return 0
}

rename_txn_track_media() {
    local topic="$1" path="$2" journal backup suffix
    journal="$(rename_txn_journal_path "$topic")"
    [ -f "$journal" ] || return 0
    backup="$(rename_txn_journal_value backup "$journal")"
    [ -n "$backup" ] && [ -d "$backup/media" ] || return 1
    suffix="$(printf '%s' "$path" | md5sum | cut -d' ' -f1)"
    if [ -e "$path" ]; then
        cp -a "$path" "$backup/media/new-$suffix" || return 1
    fi
    printf 'new_path=%s\n' "$path" >> "$journal" || return 1
    return 0
}

rename_txn_commit() {
    local topic="$1" journal backup
    journal="$(rename_txn_journal_path "$topic")"
    backup="$(rename_txn_journal_value backup "$journal")"
    rm -f "$journal"
    [ -n "$backup" ] && rm -rf "$backup"
    return 0
}

rename_txn_rollback() {
    local conf="$1" topic="$2" journal backup old_cdid old tmp
    journal="$(rename_txn_journal_path "$topic")"
    [ -f "$journal" ] || return 0
    backup="$(rename_txn_journal_value backup "$journal")"
    old_cdid="$(rename_txn_journal_value old_cdid "$journal")"
    old="$(rename_txn_journal_value old "$journal")"
    [ -n "$backup" ] && [ -d "$backup/conf" ] || return 1
    tmp="$conf.restore.$$"
    rm -rf "$tmp"
    cp -a "$backup/conf" "$tmp" || return 1
    rm -rf "$conf"
    mv "$tmp" "$conf" || return 1
    if [ -n "$old_cdid" ] && [ -f "$backup/media/topic-audio.mp3" ]; then
        cp -a "$backup/media/topic-audio.mp3" "$topic/$old_cdid.mp3" || return 1
    fi
    if [ -n "$old" ] && [ -f "$backup/media/old-image.jpg" ]; then
        cp -a "$backup/media/old-image.jpg" "$topic/images/${old,,}.jpg" || return 1
    fi
    local new_path suffix
    while IFS= read -r new_path; do
        [ -n "$new_path" ] || continue
        suffix="$(printf '%s' "$new_path" | md5sum | cut -d' ' -f1)"
        if [ -f "$backup/media/new-$suffix" ]; then
            cp -a "$backup/media/new-$suffix" "$new_path" || return 1
        else
            rm -f "$new_path"
        fi
    done < <(sed -n 's/^new_path=//p' "$journal" 2>/dev/null)
    rm -f "$journal"
    rm -rf "$backup"
    return 0
}

rename_txn_recover_topic() {
    local conf="$1" topic="$2" journal
    journal="$(rename_txn_journal_path "$topic")"
    [ -f "$journal" ] || return 0
    rename_txn_rollback "$conf" "$topic"
}

rename_txn_recover_all() {
    local root="$1" journal topic
    [ -d "$root" ] || return 0
    while IFS= read -r -d '' journal; do
        topic="${journal%/.rename-journal}"
        rename_txn_recover_topic "$topic/.conf" "$topic" >/dev/null 2>&1 || :
    done < <(find "$root" -maxdepth 3 -type f -name .rename-journal -print0 2>/dev/null)
    return 0
}
