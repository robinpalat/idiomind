#!/bin/bash
# -*- ENCODING: UTF-8 -*-
#
# Idiomind — Stage 1 identity library.
#
# Additive canonical-note infrastructure. This file is NOT sourced by the
# application at this stage. It must be called explicitly, normally by tests
# or migration tooling, with a database path.
#
# Default identity mode is "legacy". No function here writes to a personal
# topic unless the caller explicitly passes that topic's database path.
#
# API:
#   note_uid_generate
#   note_schema_init DB
#   note_schema_exists DB
#   note_create DB NAME [TYPE]
#   note_get DB UID
#   note_get_field DB UID FIELD
#   note_resolve_uid DB NAME
#   note_exists DB UID
#   note_meta_get DB KEY
#   note_count DB
#
# Exit codes for note_resolve_uid:
#   0 one exact match, UID printed
#   1 no match
#   2 ambiguous (two or more notes with the same exact name; no UID printed)
#
# This library does not migrate legacy tables, does not assign UIDs to
# existing notes, and does not enable dual writes.

__NOTES_SH_LOADED=1

note__die() {
    printf 'notes.sh: %s\n' "$*" >&2
    return 1
}

note__require_sqlite() {
    command -v sqlite3 >/dev/null 2>&1 || {
        note__die "sqlite3 is required"
        return 1
    }
}

note__require_db_arg() {
    local db="$1"
    [ -n "$db" ] || { note__die "database path is required"; return 1; }
    [ -f "$db" ] || { note__die "database does not exist: $db"; return 1; }
}

note__sql_escape() {
    printf '%s' "${1//\'/\'\'}"
}

note_uid_valid() {
    local uid="${1:-}"
    # Accept the UUIDv4 emitted by note_uid_generate. Keep this strict so no
    # caller can smuggle SQL through a UID argument.
    [[ "$uid" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$ ]]
}

note_uid_generate() {
    local hex p1 p2 p3 p4 p5
    if [ -r /proc/sys/kernel/random/uuid ]; then
        tr 'A-F' 'a-f' < /proc/sys/kernel/random/uuid
        return 0
    fi
    if command -v uuidgen >/dev/null 2>&1; then
        uuidgen | tr 'A-F' 'a-f'
        return 0
    fi
    if [ -r /dev/urandom ] && command -v od >/dev/null 2>&1; then
        hex="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
        [ "${#hex}" -eq 32 ] || { note__die "could not generate UID"; return 1; }
        p1="${hex:0:8}"
        p2="${hex:8:4}"
        p3="4${hex:13:3}"
        # Version 4 variant: 8/9/a/b. Force a valid '8' variant nibble.
        p4="8${hex:17:3}"
        p5="${hex:20:12}"
        printf '%s-%s-%s-%s-%s\n' "$p1" "$p2" "$p3" "$p4" "$p5"
        return 0
    fi
    note__die "no UUID source available"
    return 1
}

note_schema_exists() {
    local db="${1:-}" n
    note__require_sqlite || return 1
    note__require_db_arg "$db" || return 1
    n="$(sqlite3 "$db" \
        "select count(*) from sqlite_master where type='table' and name in
        ('Notes','NoteContent','NoteState','PracticeEvent','NoteResource','LegacyAmbiguity','Meta');" 2>/dev/null)"
    [ "${n:-0}" -eq 7 ] 2>/dev/null
}

note_schema_init() {
    local db="${1:-}"
    note__require_sqlite || return 1
    [ -n "$db" ] || { note__die "database path is required"; return 1; }
    mkdir -p "$(dirname "$db")" 2>/dev/null || {
        note__die "cannot create database directory: $(dirname "$db")"
        return 1
    }
    sqlite3 -bail "$db" <<'SQL'
PRAGMA foreign_keys=ON;
BEGIN IMMEDIATE;

CREATE TABLE IF NOT EXISTS Notes (
    note_uid   TEXT PRIMARY KEY,
    name       TEXT NOT NULL,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_notes_name ON Notes(name);

CREATE TABLE IF NOT EXISTS NoteContent (
    note_uid TEXT PRIMARY KEY REFERENCES Notes(note_uid) ON DELETE CASCADE,
    srce     TEXT,
    exmp     TEXT,
    defn     TEXT,
    note     TEXT,
    wrds     TEXT,
    grmr     TEXT,
    tags     TEXT,
    mark     TEXT,
    refr     TEXT,
    imag     TEXT,
    link     TEXT,
    cdid     TEXT,
    type     TEXT
);

CREATE TABLE IF NOT EXISTS NoteState (
    note_uid   TEXT PRIMARY KEY REFERENCES Notes(note_uid) ON DELETE CASCADE,
    state      TEXT NOT NULL CHECK (state IN ('learning','learnt')),
    updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_note_state_state ON NoteState(state);

CREATE TABLE IF NOT EXISTS PracticeEvent (
    event_id    INTEGER PRIMARY KEY AUTOINCREMENT,
    note_uid    TEXT NOT NULL REFERENCES Notes(note_uid) ON DELETE CASCADE,
    modality    TEXT,
    session_id  TEXT,
    result      TEXT,
    occurred_at TEXT NOT NULL,
    details     TEXT
);
CREATE INDEX IF NOT EXISTS idx_practice_event_note ON PracticeEvent(note_uid);
CREATE INDEX IF NOT EXISTS idx_practice_event_time ON PracticeEvent(occurred_at);

CREATE TABLE IF NOT EXISTS NoteResource (
    resource_id INTEGER PRIMARY KEY AUTOINCREMENT,
    note_uid    TEXT NOT NULL REFERENCES Notes(note_uid) ON DELETE CASCADE,
    kind        TEXT NOT NULL,
    path        TEXT NOT NULL,
    content_hash TEXT,
    shared      INTEGER NOT NULL DEFAULT 0,
    UNIQUE (note_uid, kind, path)
);
CREATE INDEX IF NOT EXISTS idx_note_resource_note ON NoteResource(note_uid);

CREATE TABLE IF NOT EXISTS LegacyAmbiguity (
    id             INTEGER PRIMARY KEY AUTOINCREMENT,
    name           TEXT NOT NULL,
    data_count     INTEGER NOT NULL DEFAULT 0,
    learning_count INTEGER NOT NULL DEFAULT 0,
    learnt_count   INTEGER NOT NULL DEFAULT 0,
    evidence_count INTEGER NOT NULL DEFAULT 0,
    log_count      INTEGER NOT NULL DEFAULT 0,
    resolution     TEXT NOT NULL DEFAULT 'pending',
    details        TEXT,
    created_at     TEXT NOT NULL,
    updated_at     TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_legacy_ambiguity_name ON LegacyAmbiguity(name);
CREATE INDEX IF NOT EXISTS idx_legacy_ambiguity_resolution ON LegacyAmbiguity(resolution);

CREATE TABLE IF NOT EXISTS Meta (
    key   TEXT PRIMARY KEY,
    value TEXT NOT NULL DEFAULT ''
);

INSERT OR IGNORE INTO Meta(key, value) VALUES ('schema_version', '1');
UPDATE Meta SET value='1' WHERE key='schema_version' AND CAST(value AS INTEGER) < 1;
INSERT OR IGNORE INTO Meta(key, value) VALUES ('identity_mode', 'legacy');

COMMIT;
SQL
    local rc=$?
    if [ "$rc" -eq 0 ] && note_schema_exists "$db"; then
        return 0
    fi
    note__die "schema initialization failed"
    return 1
}

note_meta_get() {
    local db="${1:-}" key="${2:-}"
    note__require_sqlite || return 1
    note__require_db_arg "$db" || return 1
    [ -n "$key" ] || { note__die "meta key is required"; return 1; }
    sqlite3 "$db" "select value from Meta where key='$(note__sql_escape "$key")' limit 1;" 2>/dev/null
}

note_exists() {
    local db="${1:-}" uid="${2:-}" n
    note__require_sqlite || return 1
    note__require_db_arg "$db" || return 1
    note_uid_valid "$uid" || return 1
    n="$(sqlite3 "$db" "select count(*) from Notes where note_uid='$(note__sql_escape "$uid")';" 2>/dev/null)"
    [ "${n:-0}" -eq 1 ] 2>/dev/null
}

note_count() {
    local db="${1:-}"
    note__require_sqlite || return 1
    note__require_db_arg "$db" || return 1
    sqlite3 "$db" "select count(*) from Notes;" 2>/dev/null
}

note_create() {
    local db="${1:-}" name="${2:-}" type="${3:-}" uid rc attempt
    note__require_sqlite || return 1
    note__require_db_arg "$db" || return 1
    [ -n "$name" ] || { note__die "note name is required"; return 1; }
    note_schema_exists "$db" || {
        note__die "identity schema not initialized in $db"
        return 1
    }
    # Reject NUL/newlines are not possible in Bash variables; accept all
    # other UTF-8 text. SQL escaping protects quotes.
    for attempt in 1 2 3 4 5; do
        uid="$(note_uid_generate)" || return 1
        if note_exists "$db" "$uid"; then
            continue
        fi
        rc=0
        sqlite3 -bail "$db" <<SQL || rc=$?
PRAGMA foreign_keys=ON;
BEGIN IMMEDIATE;
INSERT INTO Notes(note_uid, name, created_at, updated_at)
VALUES ('$(note__sql_escape "$uid")', '$(note__sql_escape "$name")',
        strftime('%Y-%m-%dT%H:%M:%SZ','now'), strftime('%Y-%m-%dT%H:%M:%SZ','now'));
INSERT INTO NoteContent(note_uid, type)
VALUES ('$(note__sql_escape "$uid")', '$(note__sql_escape "$type")');
COMMIT;
SQL
        if [ "$rc" -eq 0 ]; then
            printf '%s\n' "$uid"
            return 0
        fi
    done
    note__die "could not create note"
    return 1
}

note_get_field() {
    local db="${1:-}" uid="${2:-}" field="${3:-}" sql
    note__require_sqlite || return 1
    note__require_db_arg "$db" || return 1
    note_uid_valid "$uid" || { note__die "invalid note UID"; return 1; }
    case "$field" in
        note_uid|name|created_at|updated_at|srce|exmp|defn|note|wrds|grmr|tags|mark|refr|imag|link|cdid|type|state)
            ;;
        *) note__die "unknown note field: $field"; return 1 ;;
    esac
    case "$field" in
        note_uid|name|created_at|updated_at)
            sql="select n.${field} from Notes n where n.note_uid='$(note__sql_escape "$uid")' limit 1;"
            ;;
        state)
            sql="select s.state from NoteState s where s.note_uid='$(note__sql_escape "$uid")' limit 1;"
            ;;
        *)
            sql="select c.${field} from NoteContent c where c.note_uid='$(note__sql_escape "$uid")' limit 1;"
            ;;
    esac
    local value
    value="$(sqlite3 "$db" "$sql" 2>/dev/null)" || return 1
    # Distinguish an existing note with an empty field from a missing UID.
    note_exists "$db" "$uid" || return 1
    printf '%s\n' "$value"
}

note_get() {
    local db="${1:-}" uid="${2:-}" out
    note__require_sqlite || return 1
    note__require_db_arg "$db" || return 1
    note_uid_valid "$uid" || { note__die "invalid note UID"; return 1; }
    out="$(sqlite3 -separator $'\t' "$db" "
        select n.note_uid, n.name, n.created_at, n.updated_at,
               coalesce(c.type,''), coalesce(c.srce,''), coalesce(c.cdid,''),
               coalesce(s.state,'')
        from Notes n
        left join NoteContent c on c.note_uid=n.note_uid
        left join NoteState s on s.note_uid=n.note_uid
        where n.note_uid='$(note__sql_escape "$uid")' limit 1;" 2>/dev/null)" || return 1
    [ -n "$out" ] || return 1
    printf '%s\n' "$out"
}

note_resolve_uid() {
    local db="${1:-}" name="${2:-}" line count
    note__require_sqlite || return 1
    note__require_db_arg "$db" || return 1
    [ -n "$name" ] || { note__die "note name is required"; return 1; }
    # Exact match only. Never choose one of multiple homonyms.
    local matches
    matches="$(sqlite3 "$db" "select note_uid from Notes where name='$(note__sql_escape "$name")' order by note_uid;" 2>/dev/null)" || return 1
    count=0
    while IFS= read -r line; do
        [ -n "$line" ] || continue
        count=$((count + 1))
    done <<< "$matches"
    if [ "$count" -eq 1 ]; then
        printf '%s\n' "$matches"
        return 0
    elif [ "$count" -eq 0 ]; then
        return 1
    else
        return 2
    fi
}

# Small CLI for isolated tests/tools. It never discovers a personal topic on
# its own; the caller must pass a database path explicitly.
if [ "${BASH_SOURCE[0]}" = "$0" ]; then
    case "${1:-}" in
        generate)
            note_uid_generate
            ;;
        init)
            shift
            note_schema_init "$@"
            ;;
        create)
            shift
            note_create "$@"
            ;;
        get)
            shift
            note_get "$@"
            ;;
        field)
            shift
            note_get_field "$@"
            ;;
        resolve)
            shift
            note_resolve_uid "$@"
            ;;
        exists)
            shift
            note_exists "$@"
            ;;
        count)
            shift
            note_count "$@"
            ;;
        meta)
            shift
            note_meta_get "$@"
            ;;
        *)
            printf 'Usage: %s {generate|init|create|get|field|resolve|exists|count|meta} ...\n' "$0" >&2
            exit 2
            ;;
    esac
fi
