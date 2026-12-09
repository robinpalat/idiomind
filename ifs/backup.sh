#!/bin/bash
# -*- ENCODING: UTF-8 -*-
#
# backup.sh — backup y restore del archivo de datos de un topic.
#
# Responsabilidad:
#   - _backup: guardar una copia rotativa del .conf/data del topic en
#     $HOME/.idiomind/backup/<topic>.bk.
#   - _restore_backup: validar y restaurar de forma atómica el bloque
#     newest u oldest de ese .bk sobre .conf/data.
#
# Funciones públicas:
#   _backup         (argumentos del dispatcher: $1=backup, $2=topic)
#   _restore_backup ($1=restore, $2=topic, $3=1|2)
#
# Formato .bk:
#   ----- newest <fecha>
#   <data>
#   ----- oldest <fecha>
#   <data>
#   ----- end
#   ----- checksum newest <sha256>     (opcional, formato nuevo)
#   ----- checksum oldest <sha256>     (opcional, formato nuevo)
#
# Los backups antiguos sin líneas de checksum siguen siendo legibles.
#
# Dependencias:
#   - default/c.conf (dentro de _backup; condicional en _restore_backup);
#   - ifs/cmns.sh (check_dir, yad_kill, tpc_db);
#   - DS/stop.sh, DS/ifs/tls.sh, DS/ifs/tpc.sh, idiomind;
#   - awk, sed, grep, sha256sum, sqlite3 (solo si existe la DB del topic).
#
# Efectos persistentes:
#   - _backup escribe únicamente $HOME/.idiomind/backup/<topic>.bk;
#   - _restore_backup reemplaza <topic>/.conf/data de forma atómica, limpia
#     la tabla learning, puede normalizar .conf/stts a 13 y reabre el topic.
#
# Este archivo solo define funciones. Se carga con source desde ifs/tls.sh.

_backup_error() {
    printf 'backup: %s\n' "$*" >&2
    if [ -n "${DT:-}" ]; then
        mkdir -p "$DT" 2>/dev/null || :
        printf '%s: %s\n' "$(date '+%F %T')" "$*" \
            >> "$DT/backup_restore.err" 2>/dev/null || :
    fi
}

_backup_file_has_checksums() {
    local file="$1" count
    [ -r "$file" ] || return 1
    count="$(grep -cE '^----- checksum[[:space:]]' "$file" 2>/dev/null || :)"
    [ -n "$count" ] || count=0
    [ "$count" -gt 0 ]
}

_backup_validate_file() {
    local file="$1" n o e c nline oline eline
    [ -n "$file" ] && [ -f "$file" ] && [ -r "$file" ] && [ -s "$file" ] \
        || return 1

    n="$(grep -cE '^----- newest([[:space:]]|$)' "$file" 2>/dev/null || :)"
    o="$(grep -cE '^----- oldest([[:space:]]|$)' "$file" 2>/dev/null || :)"
    e="$(grep -cE '^----- end([[:space:]]|$)' "$file" 2>/dev/null || :)"
    c="$(grep -cE '^----- checksum[[:space:]]' "$file" 2>/dev/null || :)"
    [ -n "$n" ] || n=0
    [ -n "$o" ] || o=0
    [ -n "$e" ] || e=0
    [ -n "$c" ] || c=0
    [ "$n" -eq 1 ] && [ "$o" -eq 1 ] && [ "$e" -eq 1 ] || return 1

    nline="$(grep -nE '^----- newest([[:space:]]|$)' "$file" | cut -d: -f1)"
    oline="$(grep -nE '^----- oldest([[:space:]]|$)' "$file" | cut -d: -f1)"
    eline="$(grep -nE '^----- end([[:space:]]|$)' "$file" | cut -d: -f1)"
    [ "$nline" -lt "$oline" ] && [ "$oline" -lt "$eline" ] || return 1

    case "$c" in
        0)
            ;;
        2)
            [ "$(grep -cE '^----- checksum newest [0-9a-f]{64}$' "$file" 2>/dev/null || :)" -eq 1 ] \
                || return 1
            [ "$(grep -cE '^----- checksum oldest [0-9a-f]{64}$' "$file" 2>/dev/null || :)" -eq 1 ] \
                || return 1
            awk -v end="$eline" '
                /^----- checksum[[:space:]]/ { if (NR <= end) exit 1 }
            ' "$file" || return 1
            ;;
        *)
            return 1
            ;;
    esac
    return 0
}

_backup_extract_block() { # $1=file $2=1|2|newest|oldest $3=output
    local file="$1" which="$2" out="$3"
    case "$which" in
        1|newest) which="newest" ;;
        2|oldest) which="oldest" ;;
        *) return 1 ;;
    esac
    [ -n "$out" ] || return 1
    awk -v want="$which" '
        /^----- newest([[:space:]]|$)/ { cur="newest"; next }
        /^----- oldest([[:space:]]|$)/ { cur="oldest"; next }
        /^----- end([[:space:]]|$)/ { cur=""; next }
        /^----- checksum[[:space:]]/ { next }
        cur==want { print }
    ' "$file" > "$out" || return 1
    return 0
}

_backup_expected_checksum() { # $1=file $2=newest|oldest
    awk -v want="$2" '
        $1=="-----" && $2=="checksum" && $3==want {
            print $4
            found=1
            exit
        }
        END { exit(found ? 0 : 1) }
    ' "$1"
}

_backup() {
    source /usr/share/idiomind/default/c.conf
    source "$DS/ifs/cmns.sh"
    local topic="${2:-}" tmpdir="" tmp="" new_payload="" old_payload=""
    local hash_new="" hash_old=""
    dt=$(date +%F)
    old=""; new=""; dt2=""
    [ -n "$topic" ] || { _backup_error "missing topic"; return 1; }
    check_dir "$HOME/.idiomind/backup"
    [ -d "$HOME/.idiomind/backup" ] || {
        _backup_error "cannot create backup directory"
        return 1
    }
    file="$HOME/.idiomind/backup/${topic}.bk"

    if grep -Fq "${topic}.bk" < <(cd ~ && cd "$HOME/.idiomind/backup"/; \
    find . -maxdepth 1 -name '*.bk' -mtime -2 2>/dev/null); then
        return 0
    fi
    [ -s "$DM_tl/${topic}/.conf/data" ] || return 0

    tmpdir="$(mktemp -d "$HOME/.idiomind/backup/.backup.XXXXXX")" || {
        _backup_error "cannot create temporary directory"
        return 1
    }
    new_payload="$tmpdir/new"
    old_payload="$tmpdir/old"

    if [ -e "$file" ]; then
        if ! _backup_validate_file "$file"; then
            _backup_error "existing backup is invalid: $file"
            rm -rf "$tmpdir"
            return 1
        fi
        dt2="$(grep -m1 '^----- newest' "$file" | cut -d' ' -f3)"
        if ! _backup_extract_block "$file" newest "$old_payload"; then
            _backup_error "cannot read existing newest block"
            rm -rf "$tmpdir"
            return 1
        fi
        old="$(< "$old_payload")"
    fi

    new="$(< "$DM_tl/${topic}/.conf/data")"
    printf '%s\n' "$new" > "$new_payload" || {
        _backup_error "cannot prepare new data"
        rm -rf "$tmpdir"
        return 1
    }
    if [ -n "$old" ]; then
        printf '%s\n' "$old" > "$old_payload" || {
            _backup_error "cannot prepare old data"
            rm -rf "$tmpdir"
            return 1
        }
    else
        : > "$old_payload"
    fi

    hash_new="$(sha256sum "$new_payload" | awk '{print $1}')"
    hash_old="$(sha256sum "$old_payload" | awk '{print $1}')"
    tmp="$tmpdir/backup.bk"
    {
        echo "----- newest $dt"
        cat "$new_payload"
        echo "----- oldest $dt2"
        cat "$old_payload"
        echo "----- end"
        echo "----- checksum newest $hash_new"
        echo "----- checksum oldest $hash_old"
    } > "$tmp" || {
        _backup_error "cannot write backup payload"
        rm -rf "$tmpdir"
        return 1
    }

    mv -f "$tmp" "$file" || {
        _backup_error "cannot replace backup file"
        rm -rf "$tmpdir"
        return 1
    }
    rm -rf "$tmpdir"
} >/dev/null 2>&1

_restore_backup() {
    local tpc; tpc="${2:-}"
    [ -z "$DM" ] && source /usr/share/idiomind/default/c.conf
    source "$DS/ifs/cmns.sh"

    local file="$HOME/.idiomind/backup/${tpc}.bk"
    local confdir="$DM_tl/${tpc}/.conf"
    local dest="$confdir/data"
    local tmpdir="" fulltmp="" finaltmp="" rollback="" db="" db_rollback=""
    local stts_rollback="" stts_existed=0
    local expected="" actual="" result_sha="" stts=""

    _restore_cleanup() {
        [ -n "$tmpdir" ] && rm -rf "$tmpdir"
    }
    _restore_fail() {
        _backup_error "$1"
        _restore_cleanup
        return 1
    }
    _restore_rollback() {
        local restored=1
        if [ -n "$rollback" ] && [ -f "$rollback" ]; then
            mv -f "$rollback" "$dest" || {
                _backup_error "could not restore previous data"
                restored=0
            }
        else
            rm -f "$dest" || restored=0
        fi
        if [ -n "$db_rollback" ] && [ -f "$db_rollback" ]; then
            cp -f "$db_rollback" "$tmpdir/tpc.restore" && \
                mv -f "$tmpdir/tpc.restore" "$db" || {
                _backup_error "could not restore previous topic database"
                restored=0
            }
        fi
        if [ "$stts_existed" = 1 ] && [ -f "$stts_rollback" ]; then
            cp -p "$stts_rollback" "$tmpdir/stts.restore" && \
                mv -f "$tmpdir/stts.restore" "$confdir/stts" || {
                _backup_error "could not restore previous topic state"
                restored=0
            }
        elif [ "$stts_existed" = 0 ]; then
            rm -f "$confdir/stts" 2>/dev/null || :
        fi
        rm -f "$DT/act_restfile" 2>/dev/null || :
        if [ "$restored" = 1 ]; then
            _backup_error "$1; previous data restored"
            _restore_cleanup
            return 2
        fi
        _backup_error "$1; ROLLBACK FAILED; recovery files kept in $tmpdir"
        return 3
    }

    [ -n "$tpc" ] || { _restore_fail "missing topic"; return 1; }
    case "${3:-}" in
        1|2) ;;
        *) _restore_fail "invalid restore mode"; return 1 ;;
    esac

    if ! _backup_validate_file "$file"; then
        _restore_fail "backup missing, unreadable, incomplete or invalid: $file"
        return 1
    fi
    check_dir "$confdir"
    [ -d "$confdir" ] || { _restore_fail "cannot create topic configuration directory"; return 1; }

    tmpdir="$(mktemp -d "$confdir/.restore.XXXXXX")" || {
        _restore_fail "cannot create temporary directory"
        return 1
    }
    fulltmp="$tmpdir/full"
    finaltmp="$tmpdir/data"
    if [ -e "$confdir/stts" ]; then
        stts_rollback="$tmpdir/stts.rollback"
        cp -p "$confdir/stts" "$stts_rollback" || {
            _restore_fail "cannot preserve previous topic state"
            return 1
        }
        stts_existed=1
    fi

    if ! _backup_extract_block "$file" "$3" "$fulltmp"; then
        _restore_fail "cannot extract requested backup block"
        return 1
    fi
    if ! grep -q '[^[:space:]]' "$fulltmp"; then
        _restore_fail "requested backup block is empty"
        return 1
    fi

    if _backup_file_has_checksums "$file"; then
        if [ "$3" = 1 ]; then
            expected="$(_backup_expected_checksum "$file" newest)" || expected=""
        else
            expected="$(_backup_expected_checksum "$file" oldest)" || expected=""
        fi
        if [ -z "$expected" ]; then
            _restore_fail "backup checksum metadata is incomplete"
            return 1
        fi
        actual="$(sha256sum "$fulltmp" | awk '{print $1}')"
        if [ "$actual" != "$expected" ]; then
            _restore_fail "backup checksum mismatch"
            return 1
        fi
    fi

    head -n200 "$fulltmp" > "$finaltmp" || {
        _restore_fail "cannot prepare restored data"
        return 1
    }
    [ -s "$finaltmp" ] || { _restore_fail "restored data is empty"; return 1; }
    if [ -e "$dest" ]; then
        chmod --reference="$dest" "$finaltmp" || {
            _restore_fail "cannot preserve data permissions"
            return 1
        }
        rollback="$tmpdir/rollback.data"
        cp -p "$dest" "$rollback" || {
            _restore_fail "cannot preserve previous data"
            return 1
        }
    else
        chmod 644 "$finaltmp" || {
            _restore_fail "cannot set data permissions"
            return 1
        }
    fi
    result_sha="$(sha256sum "$finaltmp" | awk '{print $1}')"

    db="$confdir/tpc"
    if [ -f "$db" ]; then
        db_rollback="$tmpdir/tpc.rollback"
        sqlite3 "$db" ".backup '$db_rollback'" >/dev/null 2>&1 || {
            _restore_fail "cannot snapshot topic database"
            return 1
        }
    fi

    yad_kill "yad --editable --list"  "yad --notebook" >/dev/null 2>&1 || :
    "$DS/stop.sh" 5 >/dev/null 2>&1 || :
    touch "$DT/act_restfile" 2>/dev/null || :

    mv -f "$finaltmp" "$dest" || {
        _restore_fail "cannot replace data file"
        return 1
    }
    actual="$(sha256sum "$dest" | awk '{print $1}')"
    if [ "$actual" != "$result_sha" ]; then
        _restore_rollback "restored data verification failed"
        return $?
    fi

    if ! tpc_db 6 'learning' >/dev/null 2>&1; then
        _restore_rollback "cannot clear learning table"
        return $?
    fi
    if ! "$DS/ifs/tls.sh" check_index "${tpc}" 1 >/dev/null; then
        _restore_rollback "check_index failed"
        return $?
    fi

    stts="$(< "$confdir/stts")"
    if ! [[ ${stts} =~ $num ]]; then
        if ! echo 13 > "$confdir/stts"; then
            _restore_rollback "cannot reset topic state"
            return $?
        fi
        stts=13
    fi

    _restore_cleanup
    "$DS/ifs/tpc.sh" "${tpc}" ${stts} 0 >/dev/null 2>&1 &
    idiomind topic >/dev/null 2>&1 & exit 0
}
