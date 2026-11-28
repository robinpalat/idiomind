#!/bin/bash
# -*- ENCODING: UTF-8 -*-

# idmnd.sh — módulo responsable de los archivos .idmnd
#
# Funciones principales:
#   - Detectar el tipo de .idmnd.
#   - Validar el formato.
#   - Preparar el contenido para preview/standalone.
#   - Realizar la importación cuando el usuario confirma.
#
# Este archivo es solo definiciones: debe cargarse con "source" en el
# mismo shell del flujo existente, nunca ejecutarse como proceso
# separado, porque las funciones exportan variables que el flujo
# de importación utiliza después (name/slng/tlng/.../ilnk/note,
# otranslations, tsets[$n]).
#
# Primera extracción: check_format_1() (formato legacy), trasladada
# byte-idéntica desde ifs/tls.sh. main.sh la consume con:
#
#     source "$DS/ifs/idmnd.sh"
#     check_format_1 "${file}"   # éxito cuando retorna 19
#
# Dependencias reales de check_format_1():
#   - DM, DS, tlng, slng : entorno vía default/c.conf (ya cargado por
#     main.sh; la función re-sourcea c.conf solo si DM está vacío).
#   - tlangs, slangs, Categories, tsets : vía source de
#     default/sets.cfg DENTRO de la función (function-local, igual
#     que antes; no tocar).
#   - numer, msg : vía source de ifs/cmns.sh DENTRO de la función.
#   - python3, wc, sed, tr, cut, grep : utilidades del sistema.
#
# Tercera extracción (estructural, sin cambios de comportamiento):
# el flujo A–K vive en idmnd_import() como orquestador fino:
#   idmnd_prepare_source  (origen: archivo/directorio/ZIP)
#   idmnd_detect_validate (puerta v1/v2 + validación)
#   idmnd_prepare_preview (KEY/itxt/_lst/_info/IDMND_PREVIEW_*)
#   idmnd_confirm         (tpc_view/ret; 0=instalar, 1=cancelar)
#   idmnd_create_topic    (dedup/dirs/SQLite base/Data)
#   idmnd_populate_db     (parse_item + carga SQLite)
#   idmnd_finalize        (colorize/multimedia/LP/estado/menú/apertura)
# main.sh solo detecta el .idmnd y delega: idmnd_import "$1".
#
#  Copyright 2015-2026 Robin Palatnik
#  Email patapatass@hotmail.com
#
#  This program is free software; you can redistribute it and/or modify
#  it under the terms of the GNU General Public License as published by
#  the Free Software Foundation; either version 2 of the License, or
#  (at your option) any later version.
#
#  This program is distributed in the hope that it will be useful,
#  but WITHOUT ANY WARRANTY; without even the implied warranty of
#  MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
#  GNU General Public License for more details.
#
#  You should have received a copy of the GNU General Public License
#  along with this program; if not, write to the Free Software
#  Foundation, Inc., 51 Franklin Street, Fifth Floor, Boston
#  MA 02110-1301, USA.
##



function idmnd_import() {
    if [ ! -d "$DT" ]; then mkdir "$DT"; fi
    tmpdir=""
    IDMND_TXN_ACTIVE=0
    trap 'idmnd_txn_abort_on_exit; cleanups "${tmpdir:-}"' EXIT HUP INT TERM
    slngcurrent="$slng"; tlngcurrent="$tlng"
    source "$DS/ifs/cmns.sh"
    source "$DS/ifs/tls.sh"
    source "$DS/ifs/idmnd.sh"
    idmnd_txn_recover_all "$DM_t" >/dev/null 2>&1 || :

    idmnd_prepare_source "$1"
    idmnd_detect_validate
    idmnd_prepare_preview
    if idmnd_confirm; then
        idmnd_txn_begin || {
            f_lock 3 "$DT/in_lk"
            msg "$(gettext "Import failed")\n" dialog-error "$(gettext "Information")" &
            exit 1
        }
        idmnd_create_topic || idmnd_txn_fail
        idmnd_populate_db || idmnd_txn_fail
        idmnd_finalize || idmnd_txn_fail
        idmnd_txn_validate || idmnd_txn_fail
        idmnd_txn_commit || idmnd_txn_fail
    fi
    # stop any audio still playing from the preview when the viewer closes
    "$DS/stop.sh" 2
    cleanups "$tmpdir"
    exit 0
}


function idmnd_validate_topic_name() {
    local name="$1" base target
    [ -n "$name" ] || return 1
    [ "$(printf '%s' "$name" | wc -c)" -le 200 ] || return 1
    case "$name" in
        .|..|.share) return 1 ;;
    esac
    [[ "$name" == *"/"* || "$name" == *"\\"* ]] && return 1
    [[ "$name" == *[[:cntrl:]]* ]] && return 1
    [ -n "$DM_t" ] && [ -n "$tlng" ] || return 1
    base="$(realpath -m -- "$DM_t/$tlng" 2>/dev/null)" || return 1
    target="$(realpath -m -- "$DM_t/$tlng/$name" 2>/dev/null)" || return 1
    [ "$target" != "$base" ] || return 1
    case "$target" in
        "$base"/*) return 0 ;;
        *) return 1 ;;
    esac
}

function idmnd_validate_zip_manifest() {
    local zip="$1"
    [ -f "$zip" ] || return 1
    python3 - "$zip" <<'PYZIP'
import re
import stat
import sys
import zipfile

path = sys.argv[1]
try:
    archive = zipfile.ZipFile(path)
except Exception:
    sys.exit(2)

seen = set()
has_topic = False
for info in archive.infolist():
    name = info.filename
    if not name or name.startswith('/') or '\\' in name or re.match(r'^[A-Za-z]:', name):
        sys.exit(3)
    if any(ord(ch) < 32 or ord(ch) == 127 for ch in name):
        sys.exit(4)
    clean = name.rstrip('/')
    parts = clean.split('/')
    if not clean or any(part in ('', '.', '..') for part in parts):
        sys.exit(5)
    if clean in seen:
        sys.exit(6)
    seen.add(clean)
    mode = (info.external_attr >> 16) & 0xFFFF
    if info.flag_bits & 0x1:
        sys.exit(7)
    if stat.S_ISLNK(mode):
        sys.exit(8)
    is_dir = info.is_dir() or stat.S_ISDIR(mode)
    if is_dir:
        if not (clean in ('images', 'audio') or
                clean.startswith('images/') or clean.startswith('audio/')):
            sys.exit(9)
        continue
    file_type = stat.S_IFMT(mode)
    if file_type and not (stat.S_ISREG(mode) or stat.S_ISDIR(mode)):
        sys.exit(10)
    if name == 'topic.idmnd':
        has_topic = True
    elif name == 'note.md':
        # Archivo opcional de nota en la raíz. Se conserva tal cual.
        pass
    elif name.startswith('images/') or name.startswith('audio/'):
        pass
    else:
        sys.exit(11)
if not has_topic:
    sys.exit(12)
PYZIP
}

function idmnd_validate_media_tree() {
    local root="$1" d hit
    [ -n "$root" ] || return 0
    [ -L "$root" ] && return 1
    for d in images audio; do
        [ -e "$root/$d" ] || continue
        [ -L "$root/$d" ] && return 1
        [ -d "$root/$d" ] || return 1
        if ! hit="$(find "$root/$d" -type l -print -quit 2>/dev/null)"; then
            return 1
        fi
        [ -n "$hit" ] && return 1
        if ! hit="$(find "$root/$d" ! -type f ! -type d -print -quit 2>/dev/null)"; then
            return 1
        fi
        [ -n "$hit" ] && return 1
    done
    if [ -e "$root/note.md" ] || [ -L "$root/note.md" ]; then
        [ -L "$root/note.md" ] && return 1
        [ -f "$root/note.md" ] || return 1
    fi
    return 0
}

function idmnd_media_regular() {
    local root="$1" file="$2" root_real file_real
    [ -n "$root" ] && [ -n "$file" ] || return 1
    [ -L "$file" ] && return 1
    [ -f "$file" ] || return 1
    root_real="$(realpath -m -- "$root" 2>/dev/null)" || return 1
    file_real="$(realpath -m -- "$file" 2>/dev/null)" || return 1
    [ "$file_real" != "$root_real" ] || return 1
    case "$file_real" in
        "$root_real"/*) return 0 ;;
        *) return 1 ;;
    esac
}

function idmnd_txn_journal_value() {
    local key="$1" journal="$2"
    sed -n "s/^${key}=//p" "$journal" 2>/dev/null | tail -n1
}

function idmnd_txn_journal_set() {
    local key="$1" value="$2" tmp
    [ -n "${IDMND_TXN_JOURNAL:-}" ] && [ -f "$IDMND_TXN_JOURNAL" ] || return 1
    tmp="${IDMND_TXN_JOURNAL}.tmp.$$"
    if ! awk -v k="$key" -v v="$value" '
        BEGIN { done=0 }
        index($0, k "=") == 1 { print k "=" v; done=1; next }
        { print }
        END { if (!done) print k "=" v }
    ' "$IDMND_TXN_JOURNAL" > "$tmp"; then
        rm -f "$tmp"
        return 1
    fi
    mv -f "$tmp" "$IDMND_TXN_JOURNAL"
}

function idmnd_txn_starttime() {
    local pid="$1" stat rest
    [ -r "/proc/$pid/stat" ] || return 1
    stat="$(cat "/proc/$pid/stat" 2>/dev/null)" || return 1
    rest="${stat##*) }"
    set -- $rest
    [ -n "${20:-}" ] || return 1
    printf '%s' "${20}"
}

function idmnd_txn_boot_id() {
    cat /proc/sys/kernel/random/boot_id 2>/dev/null
}

function idmnd_txn_owner_write() {
    local stage="$1" txn="$2" pid="$3" start="$4" boot="$5" tmp
    [ -n "$stage" ] && [ -d "$stage" ] || return 1
    tmp="$stage/.owner.tmp.$$"
    {
        printf 'txn=%s\n' "$txn"
        printf 'pid=%s\n' "$pid"
        printf 'starttime=%s\n' "$start"
        printf 'boot_id=%s\n' "$boot"
    } > "$tmp" || { rm -f "$tmp"; return 1; }
    mv -f "$tmp" "$stage/.owner"
}

function idmnd_txn_owner_state() {
    local pid="$1" start="$2" boot="$3" cur_boot cur_start
    [ -n "$pid" ] && [ -n "$start" ] && [ -n "$boot" ] || return 2
    cur_boot="$(idmnd_txn_boot_id)" || return 2
    [ -n "$cur_boot" ] || return 2
    [ "$cur_boot" = "$boot" ] || return 1
    [ -r "/proc/$pid/stat" ] || return 1
    cur_start="$(idmnd_txn_starttime "$pid")" || return 2
    [ "$cur_start" = "$start" ] || return 1
    return 0
}

function idmnd_txn_begin() {
    local stage journal tmp pid start boot
    [ -n "$DM_tl" ] || return 1
    check_dir "$DM_tl" >/dev/null 2>&1 || :
    stage="$(mktemp -d "$DM_tl/.idmnd-import.XXXXXX")" || return 1
    pid="${BASHPID:-$$}"
    start="$(idmnd_txn_starttime "$pid" 2>/dev/null)" || start=""
    boot="$(idmnd_txn_boot_id)"
    IDMND_TXN_ID="$(date +%s).$$.$RANDOM"
    IDMND_TXN_STAGE="$stage"
    IDMND_TXN_JOURNAL="$stage/journal"
    IDMND_STAGE_ROOT="$stage"
    IDMND_STAGE_SHARED="$stage/.share"
    IDMND_FINAL_SHARED="$DM_tls"
    IDMND_STAGE_TOPIC=""
    IDMND_FINAL_TOPIC=""
    IDMND_TXN_NAME=""
    IDMND_TXN_PHASE="staging"
    IDMND_TXN_ACTIVE=1
    idmnd_txn_owner_write "$stage" "$IDMND_TXN_ID" "$pid" "$start" "$boot" || {
        cleanups "$stage"
        f_lock 3 "$DT/in_lk"
        IDMND_TXN_ACTIVE=0
        return 1
    }
    check_dir "$IDMND_STAGE_SHARED/images" "$IDMND_STAGE_SHARED/audio" \
        "$IDMND_STAGE_SHARED/data" >/dev/null 2>&1 || :
    journal="$IDMND_TXN_JOURNAL"
    tmp="$journal.tmp.$$"
    {
        printf 'txn=%s\n' "$IDMND_TXN_ID"
        printf 'pid=%s\n' "$pid"
        printf 'starttime=%s\n' "$start"
        printf 'boot_id=%s\n' "$boot"
        printf 'stage=%s\n' "$stage"
        printf 'stage_shared=%s\n' "$IDMND_STAGE_SHARED"
        printf 'final_shared=%s\n' "$IDMND_FINAL_SHARED"
        printf 'dm_tl=%s\n' "$DM_tl"
        printf 'lock=%s\n' "$DT/in_lk"
        printf 'phase=staging\n'
    } > "$tmp" || { rm -f "$tmp"; cleanups "$stage"; f_lock 3 "$DT/in_lk"; IDMND_TXN_ACTIVE=0; return 1; }
    if ! mv -f "$tmp" "$journal"; then
        rm -f "$tmp"; cleanups "$stage"; f_lock 3 "$DT/in_lk"; IDMND_TXN_ACTIVE=0; return 1
    fi
    DM_tls="$IDMND_STAGE_SHARED"
    export DM_tls IDMND_TXN_ACTIVE IDMND_TXN_STAGE IDMND_TXN_JOURNAL
    return 0
}

function idmnd_txn_set_topic() {
    IDMND_FINAL_TOPIC="$1"
    IDMND_STAGE_TOPIC="$2"
    IDMND_TXN_NAME="$3"
    export IDMND_STAGE_TOPIC IDMND_FINAL_TOPIC IDMND_TXN_NAME
    idmnd_txn_journal_set final_topic "$IDMND_FINAL_TOPIC" || return 1
    idmnd_txn_journal_set stage_topic "$IDMND_STAGE_TOPIC" || return 1
    idmnd_txn_journal_set name "$IDMND_TXN_NAME" || return 1
    idmnd_txn_journal_set slngcurrent "$slngcurrent" || return 1
    idmnd_txn_journal_set tlngcurrent "$tlngcurrent" || return 1
    idmnd_txn_journal_set tlng "$tlng" || return 1
    idmnd_txn_journal_set slng "$slng" || return 1
    idmnd_txn_journal_set v2 "$IDMND_V2" || return 1
    idmnd_txn_journal_set v2_pick "$V2_PICK" || return 1
    idmnd_txn_journal_set v2_pick_display "$V2_PICK_DISPLAY" || return 1
    idmnd_txn_journal_set v2_ucode "$V2_UCODE" || return 1
}

function idmnd_txn_rollback() {
    local stage journal final_topic final_shared rel hash target
    stage="${IDMND_TXN_STAGE:-}"
    journal="${IDMND_TXN_JOURNAL:-}"
    if [ -z "$stage" ]; then
        f_lock 3 "$DT/in_lk"
        IDMND_TXN_ACTIVE=0
        return 0
    fi
    if [ -n "$journal" ] && [ -f "$journal" ]; then
        final_topic="$(idmnd_txn_journal_value final_topic "$journal")"
        final_shared="$(idmnd_txn_journal_value final_shared "$journal")"
    fi
    final_topic="${final_topic:-${IDMND_FINAL_TOPIC:-}}"
    final_shared="${final_shared:-${IDMND_FINAL_SHARED:-}}"
    if [ -n "$final_topic" ] && [ -f "$final_topic/.idmnd-import-id" ] && \
       [ "$(cat "$final_topic/.idmnd-import-id" 2>/dev/null)" = "${IDMND_TXN_ID:-}" ]; then
        rm -rf "$final_topic"
    fi
    if [ -n "$final_shared" ] && [ -f "$stage/shared_plan" ]; then
        while IFS=$'\t' read -r rel hash; do
            [ -n "$rel" ] || continue
            target="$final_shared/$rel"
            [ -f "$target" ] && [ ! -L "$target" ] || continue
            [ "$(sha256sum "$target" 2>/dev/null | cut -d' ' -f1)" = "$hash" ] && rm -f "$target"
        done < "$stage/shared_plan"
    fi
    chmod -R u+rwX "$stage" 2>/dev/null || :
    cleanups "$stage"
    [ -n "${IDMND_FINAL_SHARED:-}" ] && DM_tls="$IDMND_FINAL_SHARED" && export DM_tls
    unset IDMND_STAGE_TOPIC IDMND_FINAL_TOPIC IDMND_TXN_NAME IDMND_TXN_STAGE IDMND_TXN_JOURNAL
    f_lock 3 "$DT/in_lk"
    IDMND_TXN_ACTIVE=0
    return 0
}

function idmnd_txn_abort_on_exit() {
    local rc=$?
    if [ "${IDMND_TXN_ACTIVE:-0}" = 1 ]; then
        idmnd_txn_rollback
    fi
    return "$rc"
}

function idmnd_txn_fail() {
    idmnd_txn_rollback
    msg "$(gettext "Import failed")\n" dialog-error "$(gettext "Information")" &
    exit 1
}

function idmnd_txn_open_topic() {
    local name="$1"
    [ -n "$name" ] || return 1
    [ "${IDIOMIND_NONINTERACTIVE:-0}" = 1 ] && return 0
    if [ -f "$DT/tray.pid" ]; then
        kill -9 "$(cat "$DT/tray.pid")" 2>/dev/null
        kill -9 "$(pgrep -f "$DS/ifs/tls.sh itray")" 2>/dev/null
        rm -f "$DT/tray.pid"
        "$DS/ifs/tls.sh" itray &
    fi
    "$DS/ifs/tpc.sh" "$name" 1 &
    return 0
}

function idmnd_index_valid() {
    local file="$1" lines img topic
    [ -f "$file" ] && [ -s "$file" ] || return 1
    lines="$(wc -l < "$file" 2>/dev/null)" || return 1
    case "$lines" in
        ''|*[!0-9]*) return 1 ;;
    esac
    [ "$lines" -ge 2 ] && [ $((lines % 2)) -eq 0 ] || return 1
    while IFS= read -r img && IFS= read -r topic; do
        [ -n "$img" ] && [ -n "$topic" ] || return 1
        [[ "$img" =~ /img\.[0-9]+\.png$ ]] || return 1
        [ -d "$DM_tl/$topic" ] || return 1
    done < "$file"
    return 0
}

function idmnd_txn_post() {
    local name="$IDMND_TXN_NAME"
    [ -n "$name" ] && [ -n "${IDMND_FINAL_TOPIC:-}" ] || return 1
    DM_tlt="$IDMND_FINAL_TOPIC"
    DC_tlt="$IDMND_FINAL_TOPIC/.conf"
    tpcdb="$DC_tlt/tpc"
    DM_tls="$IDMND_FINAL_SHARED"
    export DM_tlt DC_tlt tpcdb DM_tls
    slng="$slngcurrent"
    cdb "${cfgdb}" 3 lang tlng "${tlng}" || return 1
    cdb "${cfgdb}" 3 lang slng "${slng}" || return 1
    if [ -n "${IDMND_V2:-}" ]; then
        tpc_db 9 id slng "$V2_PICK_DISPLAY" || return 1
        if [ -n "$V2_UCODE" ] && [ "$V2_PICK" = "$V2_UCODE" ]; then
            :
        else
            echo "$V2_PICK" > "${DC_tlt}/slng_err" || return 1
        fi
    fi
    echo 1 > "${DC_tlt}/stts" || return 1
    cleanups "$DC_s/topics_first_run"
    "$DS/mngr.sh" mkmn 1 || return 1
    idmnd_index_valid "$DM_tl/.share/index" || return 1
    return 0
}

function idmnd_txn_journal_complete() {
    local journal="$1" txn pid start boot phase stage
    txn="$(idmnd_txn_journal_value txn "$journal")"
    pid="$(idmnd_txn_journal_value pid "$journal")"
    start="$(idmnd_txn_journal_value starttime "$journal")"
    boot="$(idmnd_txn_journal_value boot_id "$journal")"
    phase="$(idmnd_txn_journal_value phase "$journal")"
    stage="$(idmnd_txn_journal_value stage "$journal")"
    [ -n "$txn" ] && [ -n "$pid" ] && [ -n "$start" ] && \
        [ -n "$boot" ] && [ -n "$phase" ] && [ -n "$stage" ]
}

function idmnd_txn_resume_post() {
    local journal="$1" stage final_topic final_shared name phase
    stage="$(idmnd_txn_journal_value stage "$journal")"
    final_topic="$(idmnd_txn_journal_value final_topic "$journal")"
    final_shared="$(idmnd_txn_journal_value final_shared "$journal")"
    name="$(idmnd_txn_journal_value name "$journal")"
    phase="$(idmnd_txn_journal_value phase "$journal")"
    [ -n "$stage" ] && [ -d "$stage" ] || return 1
    [ -n "$final_topic" ] && [ -d "$final_topic" ] || return 1
    [ -n "$final_shared" ] || return 1
    [ -n "$name" ] || return 1
    [ -f "$final_topic/.idmnd-import-id" ] || return 1
    [ "$(cat "$final_topic/.idmnd-import-id" 2>/dev/null)" = "$(idmnd_txn_journal_value txn "$journal")" ] || return 1
    IDMND_TXN_JOURNAL="$journal"
    IDMND_TXN_STAGE="$stage"
    IDMND_TXN_ID="$(idmnd_txn_journal_value txn "$journal")"
    IDMND_TXN_NAME="$name"
    IDMND_FINAL_TOPIC="$final_topic"
    IDMND_FINAL_SHARED="$final_shared"
    IDMND_STAGE_SHARED="$(idmnd_txn_journal_value stage_shared "$journal")"
    DM_tl="$(idmnd_txn_journal_value dm_tl "$journal")"
    DM_tls="$final_shared"
    DM_tlt="$final_topic"
    DC_tlt="$final_topic/.conf"
    tpcdb="$DC_tlt/tpc"
    slngcurrent="$(idmnd_txn_journal_value slngcurrent "$journal")"
    tlngcurrent="$(idmnd_txn_journal_value tlngcurrent "$journal")"
    tlng="$(idmnd_txn_journal_value tlng "$journal")"
    slng="$(idmnd_txn_journal_value slng "$journal")"
    IDMND_V2="$(idmnd_txn_journal_value v2 "$journal")"
    V2_PICK="$(idmnd_txn_journal_value v2_pick "$journal")"
    V2_PICK_DISPLAY="$(idmnd_txn_journal_value v2_pick_display "$journal")"
    V2_UCODE="$(idmnd_txn_journal_value v2_ucode "$journal")"
    export DM_tl DM_tls DM_tlt DC_tlt tpcdb IDMND_TXN_NAME IDMND_FINAL_TOPIC IDMND_FINAL_SHARED
    idmnd_txn_journal_set phase post_pending || return 1
    if idmnd_txn_post; then
        idmnd_txn_journal_set phase post_done || return 1
        rm -f "$final_topic/.idmnd-import-id"
        cleanups "$stage"
        f_lock 3 "$DT/in_lk"
        IDMND_TXN_ACTIVE=0
        return 0
    fi
    idmnd_txn_journal_set phase post_failed || return 1
    return 1
}

function idmnd_txn_load_context() {
    local journal="$1"
    [ -n "$journal" ] && [ -f "$journal" ] || return 1
    IDMND_TXN_JOURNAL="$journal"
    IDMND_TXN_ID="$(idmnd_txn_journal_value txn "$journal")"
    IDMND_TXN_STAGE="$(idmnd_txn_journal_value stage "$journal")"
    IDMND_STAGE_ROOT="$IDMND_TXN_STAGE"
    IDMND_STAGE_SHARED="$(idmnd_txn_journal_value stage_shared "$journal")"
    IDMND_FINAL_SHARED="$(idmnd_txn_journal_value final_shared "$journal")"
    IDMND_STAGE_TOPIC="$(idmnd_txn_journal_value stage_topic "$journal")"
    IDMND_FINAL_TOPIC="$(idmnd_txn_journal_value final_topic "$journal")"
    IDMND_TXN_NAME="$(idmnd_txn_journal_value name "$journal")"
    DM_tl="$(idmnd_txn_journal_value dm_tl "$journal")"
    DM_tls="$IDMND_FINAL_SHARED"
    DM_tlt="$IDMND_FINAL_TOPIC"
    DC_tlt="$IDMND_FINAL_TOPIC/.conf"
    tpcdb="$DC_tlt/tpc"
    slngcurrent="$(idmnd_txn_journal_value slngcurrent "$journal")"
    tlngcurrent="$(idmnd_txn_journal_value tlngcurrent "$journal")"
    tlng="$(idmnd_txn_journal_value tlng "$journal")"
    slng="$(idmnd_txn_journal_value slng "$journal")"
    IDMND_V2="$(idmnd_txn_journal_value v2 "$journal")"
    V2_PICK="$(idmnd_txn_journal_value v2_pick "$journal")"
    V2_PICK_DISPLAY="$(idmnd_txn_journal_value v2_pick_display "$journal")"
    V2_UCODE="$(idmnd_txn_journal_value v2_ucode "$journal")"
    media_src=""
    export DM_tl DM_tls DM_tlt DC_tlt tpcdb IDMND_TXN_ID IDMND_TXN_STAGE IDMND_STAGE_ROOT \
        IDMND_STAGE_SHARED IDMND_FINAL_SHARED IDMND_STAGE_TOPIC IDMND_FINAL_TOPIC \
        IDMND_TXN_JOURNAL IDMND_TXN_NAME IDMND_V2 V2_PICK V2_PICK_DISPLAY V2_UCODE
}

function idmnd_txn_reconcile_publishing() {
    local journal="$1" stage final_topic final_shared plan pending rel hash src target
    local final_real target_real
    idmnd_txn_load_context "$journal" || return 2
    stage="$IDMND_TXN_STAGE"
    final_topic="$IDMND_FINAL_TOPIC"
    final_shared="$IDMND_FINAL_SHARED"
    [ -n "$stage" ] && [ -d "$stage" ] || return 2
    [ -n "$final_topic" ] && [ -d "$final_topic" ] || return 2
    [ -f "$final_topic/.idmnd-import-id" ] || return 2
    [ "$(cat "$final_topic/.idmnd-import-id" 2>/dev/null)" = "$IDMND_TXN_ID" ] || return 2
    idmnd_txn_validate || return 2
    plan="$(idmnd_txn_journal_value shared_plan "$journal")"
    [ -n "$plan" ] && [ -f "$plan" ] || return 2
    final_real="$(realpath -m -- "$final_shared" 2>/dev/null)" || return 2
    pending="$stage/reconcile_pending"
    : > "$pending" || return 2
    while IFS=$'\t' read -r rel hash; do
        [ -n "$rel" ] || continue
        case "$rel" in
            /*|*..*|*\\*) return 2 ;;
        esac
        target="$final_shared/$rel"
        target_real="$(realpath -m -- "$target" 2>/dev/null)" || return 2
        case "$target_real" in
            "$final_real"/*) ;;
            *) return 2 ;;
        esac
        if [ -e "$target" ]; then
            [ -f "$target" ] && [ ! -L "$target" ] || return 2
            [ "$(sha256sum "$target" 2>/dev/null | cut -d' ' -f1)" = "$hash" ] || return 2
            continue
        fi
        src="$IDMND_STAGE_SHARED/$rel"
        [ -f "$src" ] && [ ! -L "$src" ] || return 2
        [ "$(sha256sum "$src" 2>/dev/null | cut -d' ' -f1)" = "$hash" ] || return 2
        printf '%s\t%s\n' "$rel" "$hash" >> "$pending" || return 2
    done < "$plan"
    while IFS=$'\t' read -r rel hash; do
        [ -n "$rel" ] || continue
        target="$final_shared/$rel"
        src="$IDMND_STAGE_SHARED/$rel"
        [ -f "$src" ] && [ ! -L "$src" ] || return 2
        [ ! -e "$target" ] || return 2
        mkdir -p "$(dirname "$target")" || return 2
        mv -f "$src" "$target" || return 2
    done < "$pending"
    idmnd_txn_validate || return 2
    idmnd_txn_journal_set phase committed || return 3
    idmnd_txn_journal_set phase post_pending || return 3
    idmnd_txn_resume_post "$journal"
}

function idmnd_txn_recover_all() {
    local root="${1:-$DM_t}" journal stage pid start boot phase
    local final_topic final_shared
    [ -n "$root" ] && [ -d "$root" ] || return 0
    while IFS= read -r -d '' journal; do
        if ! idmnd_txn_journal_complete "$journal"; then
            continue
        fi
        stage="$(idmnd_txn_journal_value stage "$journal")"
        pid="$(idmnd_txn_journal_value pid "$journal")"
        start="$(idmnd_txn_journal_value starttime "$journal")"
        boot="$(idmnd_txn_journal_value boot_id "$journal")"
        idmnd_txn_owner_state "$pid" "$start" "$boot"
        case $? in
            0|2) continue ;;
        esac
        phase="$(idmnd_txn_journal_value phase "$journal")"
        final_topic="$(idmnd_txn_journal_value final_topic "$journal")"
        final_shared="$(idmnd_txn_journal_value final_shared "$journal")"
        IDMND_TXN_ID="$(idmnd_txn_journal_value txn "$journal")"
        IDMND_TXN_STAGE="$stage"
        IDMND_TXN_JOURNAL="$journal"
        IDMND_FINAL_TOPIC="$final_topic"
        IDMND_FINAL_SHARED="$final_shared"
        case "$phase" in
            staging|publishing)
                if [ -n "$final_topic" ] && [ -d "$final_topic" ]; then
                    if [ -f "$final_topic/.idmnd-import-id" ] && \
                       [ "$(cat "$final_topic/.idmnd-import-id" 2>/dev/null)" = "$IDMND_TXN_ID" ]; then
                        idmnd_txn_reconcile_publishing "$journal" >/dev/null 2>&1 || :
                    fi
                else
                    IDMND_TXN_ACTIVE=1
                    idmnd_txn_rollback
                fi
                ;;
            committed|post_pending|post_failed)
                idmnd_txn_resume_post "$journal" >/dev/null 2>&1 || :
                ;;
            post_done)
                if [ -n "$final_topic" ] && [ -f "$final_topic/.idmnd-import-id" ] && \
                   [ "$(cat "$final_topic/.idmnd-import-id" 2>/dev/null)" = "$IDMND_TXN_ID" ]; then
                    rm -f "$final_topic/.idmnd-import-id"
                fi
                cleanups "$stage"
                f_lock 3 "$DT/in_lk"
                IDMND_TXN_ACTIVE=0
                ;;
        esac
    done < <(find "$root" -maxdepth 4 -type f -name journal -path '*/.idmnd-import.*/*' -print0 2>/dev/null)
    while IFS= read -r -d '' stage; do
        [ -f "$stage/journal" ] && continue
        [ -f "$stage/.owner" ] || continue
        pid="$(idmnd_txn_journal_value pid "$stage/.owner")"
        start="$(idmnd_txn_journal_value starttime "$stage/.owner")"
        boot="$(idmnd_txn_journal_value boot_id "$stage/.owner")"
        idmnd_txn_owner_state "$pid" "$start" "$boot"
        [ $? = 1 ] || continue
        chmod -R u+rwX "$stage" 2>/dev/null || :
        cleanups "$stage"
    done < <(find "$root" -maxdepth 2 -type d -name '.idmnd-import.*' -print0 2>/dev/null)
    return 0
}

function idmnd_txn_validate() {
    local lines ndb w s line trgt type imgr imag cdid word
    local sh_img f_img sh_audio
    [ -f "$DC_tlt/data" ] && [ -f "$tpcdb" ] || return 1
    lines="$(grep -c '[^[:space:]]' "$DC_tlt/data" 2>/dev/null)"
    ndb="$(sqlite3 "$tpcdb" 'select count(*) from Data;' 2>/dev/null)"
    [ -n "$lines" ] && [ "$lines" = "$ndb" ] || return 1
    [ "$(sqlite3 "$tpcdb" 'pragma integrity_check;' 2>/dev/null | head -n1)" = "ok" ] || return 1
    w="$(sqlite3 "$tpcdb" 'select count(*) from words;' 2>/dev/null)"
    s="$(sqlite3 "$tpcdb" 'select count(*) from sentences;' 2>/dev/null)"
    [ -n "$w" ] && [ -n "$s" ] && [ $((w + s)) -eq "$ndb" ] || return 1
    [ "$(sqlite3 "$tpcdb" 'select count(*) from id;' 2>/dev/null)" = "1" ] || return 1
    sh_img="$IDMND_STAGE_SHARED/images"; f_img="$IDMND_FINAL_SHARED/images"; sh_audio="$IDMND_STAGE_SHARED/audio"
    while IFS= read -r line || [ -n "$line" ]; do
        [ -z "$line" ] && continue
        trgt="$(grep -oP '(?<=trgt\{)[^{}]*(?=\})' <<< "$line")"
        type="$(grep -oP '(?<=type\{)[^{}]*(?=\})' <<< "$line")"
        imgr="$(grep -oP '(?<=imgr\{)[^{}]*(?=\})' <<< "$line")"
        imag="$(grep -oP '(?<=imag\{)[^{}]*(?=\})' <<< "$line")"
        cdid="$(grep -oP '(?<=cdid\{)[^{}]*(?=\})' <<< "$line")"
        if [ "$type" = "1" ] && [ -n "$imag" ] && [ "$imag" != "0" ]; then
            word="${imgr:-${trgt,,}}"
            if ! idmnd_media_regular "$sh_img" "$sh_img/${word}-${imag}.jpg" && \
               ! idmnd_media_regular "$f_img" "$f_img/${word}-${imag}.jpg"; then
                return 1
            fi
        fi
        if [ -n "$cdid" ]; then
            if [ -f "$media_src/audio/topic/$cdid.mp3" ] || \
               [ -f "$media_src/audio/shared/${trgt,,}.mp3" ]; then
                if ! idmnd_media_regular "$DM_tlt" "$DM_tlt/$cdid.mp3" && \
                   ! idmnd_media_regular "$sh_audio" "$sh_audio/${trgt,,}.mp3"; then
                    return 1
                fi
            fi
        fi
    done < "$DC_tlt/data"
    idmnd_validate_media_tree "$DM_tlt" || return 1
    idmnd_validate_media_tree "$IDMND_STAGE_SHARED" || return 1
    return 0
}

function idmnd_txn_commit() {
    local stage_shared="$IDMND_STAGE_SHARED"
    local final_shared="$IDMND_FINAL_SHARED"
    local stage_topic="$IDMND_STAGE_TOPIC"
    local final_topic="$IDMND_FINAL_TOPIC"
    local plan="$IDMND_STAGE_ROOT/shared_plan"
    local src rel target hash final_shared_real journal_dirty=0
    [ -n "$stage_shared" ] && [ -n "$final_shared" ] || return 1
    [ -n "$stage_topic" ] && [ -n "$final_topic" ] || return 1
    [ -d "$stage_topic" ] || return 1
    [ -d "$stage_shared" ] || return 1
    [ -L "$final_shared" ] && return 1
    final_shared_real="$(realpath -m -- "$final_shared" 2>/dev/null)" || return 1
    : > "$plan" || return 1
    while IFS= read -r -d '' src; do
        [ -L "$src" ] && return 1
        [ -f "$src" ] || return 1
        rel="${src#"$stage_shared"/}"
        [ -n "$rel" ] || return 1
        target="$final_shared/$rel"
        case "$(realpath -m -- "$target" 2>/dev/null)" in
            "$final_shared_real"/*) ;;
            *) return 1 ;;
        esac
        if [ -e "$target" ]; then
            [ -f "$target" ] && [ ! -L "$target" ] || return 1
            [ "$(sha256sum "$src" | cut -d' ' -f1)" = "$(sha256sum "$target" | cut -d' ' -f1)" ] || return 1
            continue
        fi
        hash="$(sha256sum "$src" | cut -d' ' -f1)"
        printf '%s\t%s\n' "$rel" "$hash" >> "$plan" || return 1
    done < <(find "$stage_shared" -type f -print0 2>/dev/null)
    idmnd_txn_journal_set phase publishing || return 1
    idmnd_txn_journal_set shared_plan "$plan" || return 1
    while IFS=$'\t' read -r rel hash; do
        [ -n "$rel" ] || continue
        src="$stage_shared/$rel"
        target="$final_shared/$rel"
        [ -f "$src" ] && [ ! -L "$src" ] || return 1
        [ ! -e "$target" ] || return 1
        case "$(realpath -m -- "$target" 2>/dev/null)" in
            "$final_shared_real"/*) ;;
            *) return 1 ;;
        esac
        mkdir -p "$(dirname "$target")" || return 1
        mv -f "$src" "$target" || return 1
    done < "$plan"
    printf '%s\n' "$IDMND_TXN_ID" > "$stage_topic/.idmnd-import-id" || return 1
    [ ! -e "$final_topic" ] || return 1
    mv "$stage_topic" "$final_topic" || return 1
    [ -d "$final_topic" ] || return 1
    [ -f "$final_topic/.idmnd-import-id" ] || return 1
    [ "$(cat "$final_topic/.idmnd-import-id" 2>/dev/null)" = "$IDMND_TXN_ID" ] || return 1
    idmnd_txn_journal_set phase committed || journal_dirty=1
    idmnd_txn_journal_set slngcurrent "$slngcurrent" || journal_dirty=1
    idmnd_txn_journal_set tlngcurrent "$tlngcurrent" || journal_dirty=1
    idmnd_txn_journal_set tlng "$tlng" || journal_dirty=1
    idmnd_txn_journal_set slng "$slng" || journal_dirty=1
    idmnd_txn_journal_set v2 "$IDMND_V2" || journal_dirty=1
    idmnd_txn_journal_set v2_pick "$V2_PICK" || journal_dirty=1
    idmnd_txn_journal_set v2_pick_display "$V2_PICK_DISPLAY" || journal_dirty=1
    idmnd_txn_journal_set v2_ucode "$V2_UCODE" || journal_dirty=1
    idmnd_txn_journal_set dm_tl "$DM_tl" || journal_dirty=1
    idmnd_txn_journal_set phase post_pending || journal_dirty=1
    if idmnd_txn_post; then
        idmnd_txn_journal_set phase post_done || journal_dirty=1
        if [ "$journal_dirty" = 0 ]; then
            rm -f "$final_topic/.idmnd-import-id"
            cleanups "$IDMND_STAGE_ROOT"
            DM_tls="$IDMND_FINAL_SHARED"
            export DM_tls
        fi
        f_lock 3 "$DT/in_lk"
        IDMND_TXN_ACTIVE=0
        [ "$journal_dirty" = 0 ] && idmnd_txn_open_topic "$IDMND_TXN_NAME"
        return 0
    fi
    idmnd_txn_journal_set phase post_failed || journal_dirty=1
    f_lock 3 "$DT/in_lk"
    IDMND_TXN_ACTIVE=0
    return 0
}

function idmnd_prepare_source() {
    # A .idmnd portable package may be:
    #  - legacy JSON file (.idmnd plain 3-line JSON, no multimedia)
    #  - legacy directory (<topic>.idmnd/ with JSON + images/ + audio/ folders)
    #  - new portable ZIP (<topic>.idmnd single file containing topic.idmnd
    #    [+ images/ + audio/])
    # For the ZIP case we extract it to a temporary directory and reuse the
    # same import/preview/install flow used for the legacy directory.
    media_src=""
    file="${1}"
    tmpdir=""
    if [ -d "${1}" ]; then
        media_src="${1}"
        file="$(find "${1}" -maxdepth 1 -name '*.idmnd' -type f |head -n1)"
        [ -z "$file" ] && file="${1}/${1##*/}.idmnd"
    elif file "${1}" | grep -qi "zip archive"; then
        if ! idmnd_validate_zip_manifest "${1}"; then
            cleanups "$tmpdir"
            msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1
        fi
        tmpdir="$(mktemp -d "$DT/idmnd.XXXXXX")" || {
            msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1
        }
        if ! unzip -q -n "${1}" -d "$tmpdir"; then
            cleanups "$tmpdir"
            msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1
        fi
        file="$(find "$tmpdir" -maxdepth 1 -name 'topic.idmnd' -type f |head -n1)"
        if [ -z "$file" ] || [ ! -f "$file" ]; then
            cleanups "$tmpdir"
            msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1
        fi
        media_src="$tmpdir"
    fi
    if [ -n "$media_src" ] && ! idmnd_validate_media_tree "$media_src"; then
        cleanups "$tmpdir"
        msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1
    fi
}


function idmnd_detect_validate() {
    # Puerta de formato: v2 (objeto único) vs legacy (3 líneas L1/L2/L3).
    # El camino legacy queda byte-idéntico.
    IDMND_V2=""; V2_PICK=""; V2_PICK_DISPLAY=""; V2_UCODE=""
    if jq -e '.format == "idiomind-topic/2"' "${file}" >/dev/null 2>&1; then
        check_format_2 "${file}" || {
            cleanups "$tmpdir"
            msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1
        }
        if ! idmnd_validate_topic_name "$name"; then
            cleanups "$tmpdir"
            msg "$(gettext "Invalid topic name")\n" dialog-error "$(gettext "Information")" & exit 1
        fi
        # v2: idioma elegido = configurado si existe en src; si no, es (o 1º).
        # Los packs externos no participan en v2.
        # (sets.cfg aquí: slangs es function-local donde se sourcea.)
        source "$DS/default/sets.cfg"
        V2_UCODE="${slangs[$slngcurrent]:-}"
        if [ -n "$V2_UCODE" ] && jq -e --arg c "$V2_UCODE" \
            '.items | to_entries[0].value.src | has($c)' "${file}" >/dev/null 2>&1; then
            V2_PICK="$V2_UCODE"
        else
            V2_PICK="$(jq -r '.items | to_entries[0].value.src | keys | if index("es") then "es" else sort[0] end' "${file}")"
            V2_UCODE=""
        fi
        V2_PICK_DISPLAY="$(v2_display_name "$V2_PICK" 2>/dev/null)" || V2_PICK_DISPLAY="$V2_PICK"
        if [ -z "$V2_PICK_DISPLAY" ]; then V2_PICK_DISPLAY="$V2_PICK"; fi
    else
        cleanups "$tmpdir"
        msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1
    fi
}


function idmnd_prepare_preview() {
    c=$((RANDOM%100000)); export KEY=$c
    lv=( "$(gettext "Beginner")" "$(gettext "Intermediate")" "$(gettext "Advanced")" )
    level="${lv[${levl}]}"
    itxt="<span font_desc='Droid Sans Bold 12'>$name</span><small>\n$(gettext "Notes:")  $nwrd $(gettext "Words"),  \
$nsnt $(gettext "Sentences"),  $nimg $(gettext "Images")\n$(gettext "Level:") \
$level \n$(gettext "Language:") $(gettext "$tlng"),  $(gettext "Translation:") $(gettext "$slng")$otranslations</small>" 
    dclk="$DS/play.sh play_word"
    source "$DS/gui/topic.sh"
	_lst() {
		# v2: la vista previa sale de las líneas ya materializadas
		# (forma legacy trgt{}/srce{}); el parser legacy sigue igual.
		if [ -n "${IDMND_V2:-}" ] && [ -n "${IDMND_PREVIEW_DATA:-}" ] \
		&& [ -f "$IDMND_PREVIEW_DATA" ]; then
			while IFS= read -r line || [[ -n "$line" ]]; do
				[ -z "${line//[[:space:]]/}" ] && continue
				_t="$(grep -oP '(?<=trgt\{)[^}]*' <<< "$line" | head -n1)"
				_s="$(grep -oP '(?<=srce\{)[^}]*' <<< "$line" | head -n1)"
				printf '%s\n%s\n' "$_t" "$_s"
			done < "$IDMND_PREVIEW_DATA"
			return 0
		fi
	}

	_info() {
		json_get_string "$file" info
	}

	export -f _lst _info

	# For a portable package, use the extracted topic directory directly
	# as the multimedia root during preview. No audio files are copied
	# to the session root ($DT).
	if [ -n "$media_src" ]; then
			export IDMND_PREVIEW_MEDIA="$media_src"

			P_DATA="$media_src/topic_data"

		if [ -n "${IDMND_V2:-}" ]; then
			v2_materialize "${file}" "$V2_PICK" "$P_DATA" \
			|| { cleanups "$tmpdir"; msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1; }
		fi
		export IDMND_PREVIEW_DATA="$P_DATA"
		fi
}


function idmnd_confirm() {
    tpc_view
    ret=$?
    [ $ret -eq 0 ] || return 1
        if [ -f "$DT/in_lk" ]; then
            cleanups "$tmpdir"
            msg "$(gettext "Please wait until the current process is finished")...\n" dialog-information
            sleep 15; cleanups "$DT/in_lk"; exit 1
        fi

        if [[ "$tlng" != "$tlngcurrent" ]]; then
            msg_2 "$(gettext "Please note the language of this Topic is:") <b>$tlng</b>
$(gettext "It is recommended to change your language preferences before installing it")" dialog-warning "$(gettext "Ignore")" "$(gettext "OK")" 
            if [ $? -eq 1 ]; then
                cleanups "$tmpdir" "$DT/in_lk"; exit 1
            fi
        fi
        
        f_lock 1 "$DT/in_lk"
    return 0
}


function idmnd_create_topic() {
            if ! idmnd_validate_topic_name "$name"; then
                cleanups "$tmpdir"
                msg "$(gettext "Invalid topic name")\n" dialog-error "$(gettext "Information")" & exit 1
            fi
            listt="$(cd ~ && cd "$DM_tl"; find ./ -maxdepth 1 -type d \
            ! -path "./.share"  |sed 's|\./||g'|sed '/^$/d')"
            cn=0
            if [[ $(grep -Fxo "${name}" <<< "${listt}" |wc -l) -ge 1 ]]; then
                cn=1
                for i in {1..50}; do
                    chck=$(grep -Fxo "${name} ($i)" <<< "${listt}")
                    [ -z "$chck" ] && break
                done
                name="${name} ($i)"
            fi
            if ! idmnd_validate_topic_name "$name"; then
                cleanups "$tmpdir"
                msg "$(gettext "Invalid topic name")\n" dialog-error "$(gettext "Information")" & exit 1
            fi
            export tpc="${name}"
            local topic_dir
            if [ "${IDMND_TXN_ACTIVE:-0}" = 1 ] && [ -n "${IDMND_TXN_STAGE:-}" ]; then
                topic_dir="$IDMND_TXN_STAGE/$name"
            else
                topic_dir="$DM_t/$tlng/${name}"
            fi
            check_dir "$DM_t/$tlng" "$DM_t/$tlng/.share/images" \
            "$DM_t/$tlng/.share/audio" "$DM_t/$tlng/.share/data" \
            "$topic_dir/.conf/practice"
            DM_tlt="$topic_dir"
            export DC_tlt="$topic_dir/.conf"
            export tpcdb="$DC_tlt/tpc"
            if [ "${IDMND_TXN_ACTIVE:-0}" = 1 ]; then
                idmnd_txn_set_topic "$DM_t/$tlng/${name}" "$topic_dir" "$name"
            fi
            "$DS/ifs/mkdb.sh" tpc "${tpc}"
            tpc_db 9 id name "${name}"
            tpc_db 9 id slng "$slng"
            tpc_db 9 id tlng "$tlng"
            tpc_db 9 id autr "$autr"
            tpc_db 9 id ctgy "$ctgy"
            tpc_db 9 id ilnk "$ilnk"
            tpc_db 9 id orig "$orig"
            tpc_db 9 id dtec "$dtec"
            tpc_db 9 id dtei "$(date +%F)"
            tpc_db 9 id nwrd "$nwrd"
            tpc_db 9 id nsnt "$nsnt"
            tpc_db 9 id nimg "$nimg"
            tpc_db 9 id naud "$naud"
            tpc_db 9 id nsze "$nsze"
            tpc_db 9 id levl "$levl"
            check_file "${DC_tlt}/practice/log1" "${DC_tlt}/practice/log2" \
            "${DC_tlt}/practice/log3" "${DC_tlt}/note.md"
            # Materialize the topic note. If the package includes note.md,
            # preserve its exact content; otherwise use JSON "info" as before.
            if [ -n "${media_src:-}" ] && \
               { [ -e "${media_src}/note.md" ] || [ -L "${media_src}/note.md" ]; }; then
                if [ -L "${media_src}/note.md" ] || [ ! -f "${media_src}/note.md" ] || \
                   ! cp -f -- "${media_src}/note.md" "${DC_tlt}/note.md"; then
                    cleanups "$tmpdir"
                    msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1
                fi
            elif ! json_get_string "${file}" "info" > "${DC_tlt}/note.md"; then
                cleanups "$tmpdir"
                msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1
            fi
            
            if [ -n "${IDMND_V2:-}" ]; then
                v2_materialize "${file}" "$V2_PICK" "${DC_tlt}/data" \
                || { cleanups "$tmpdir"; msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1; }
            fi
            # Imagenes de palabras: biblioteca compartida con indice asignado.
            idmnd_install_images || {
                cleanups "$tmpdir"
                msg "$(gettext "File format corrupted")\n" dialog-error "$(gettext "Information")" & exit 1
            }
            export data="${DC_tlt}/data"
}


function idmnd_populate_db() {
			# Parse topic data and populate the SQLite database.
			
			parse_item() {
				local rest="$1"
				local name
				local value

				trgt=
				srce=
				exmp=
				defn=
				note=
				wrds=
				grmr=
				tags=
				mark=
				refr=
				imag=
				imgr=
				link=
				cdid=
				type=

				while [[ "$rest" == *"{"* ]]; do

					# Everything before the first '{' is the field name.
					name="${rest%%\{*}"

					[[ -n "$name" ]] || break

					# Remove field name and opening '{'.
					rest="${rest#*\{}"

					# capture until the first '}', or until the end of the
					# string when no closing '}' exists.
					if [[ "$rest" == *"}"* ]]; then
						value="${rest%%\}*}"
						rest="${rest#*\}}"
					else
						value="$rest"
						rest=""
					fi

					case "$name" in
						trgt) trgt="$value" ;;
						srce) srce="$value" ;;
						exmp) exmp="$value" ;;
						defn) defn="$value" ;;
						note) note="$value" ;;
						wrds) wrds="$value" ;;
						grmr) grmr="$value" ;;
						tags) tags="$value" ;;
						mark) mark="$value" ;;
						refr) refr="$value" ;;
						imag) imag="$value" ;;
						imgr) imgr="$value" ;;
						link) link="$value" ;;
						cdid) cdid="$value" ;;
						type) type="$value" ;;
					esac
				done
			}


			{
				printf 'BEGIN TRANSACTION;\n'

				while IFS= read -r raw_line || [[ -n "$raw_line" ]]; do

	
					item="$raw_line"

					# Remove leading whitespace.
					while [[ "$item" == [[:space:]]* ]]; do
						item="${item:1}"
					done

					# Remove trailing whitespace.
					while [[ "$item" == *[[:space:]] ]]; do
						item="${item::-1}"
					done

					[[ -z "$item" ]] && continue

					parse_item "$item"

					# values for logical comparisons.
					is_word=false
					is_sentence=false
					is_mark=false

					[[ "$type" == "1" ]] && is_word=true
					[[ "$type" == "2" ]] && is_sentence=true
					[[ "$mark" == "TRUE" ]] && is_mark=true

					# Escape SQL literals in-place.
					#
					# SQLite represents a single quote inside a string by
					# doubling it: ' -> ''.
					#
					# This is done directly in Bash, without command substitution
					# and therefore without creating a subshell.
					trgt="${trgt//\'/\'\'}"
					srce="${srce//\'/\'\'}"
					exmp="${exmp//\'/\'\'}"
					defn="${defn//\'/\'\'}"
					note="${note//\'/\'\'}"
					wrds="${wrds//\'/\'\'}"
					grmr="${grmr//\'/\'\'}"
					tags="${tags//\'/\'\'}"
					mark="${mark//\'/\'\'}"
					refr="${refr//\'/\'\'}"
					imag="${imag//\'/\'\'}"
					link="${link//\'/\'\'}"
					cdid="${cdid//\'/\'\'}"
					type="${type//\'/\'\'}"

					if "$is_word"; then
						printf "INSERT INTO words (list) VALUES ('%s');\n" "$trgt"
					elif "$is_sentence"; then
						printf "INSERT INTO sentences (list) VALUES ('%s');\n" "$trgt"
					fi

					if "$is_mark"; then
						printf "INSERT INTO marks (list) VALUES ('%s');\n" "$trgt"
					fi

					printf "INSERT INTO learning (list) VALUES ('%s');\n" "$trgt"

					printf "INSERT INTO Data \
			(trgt,srce,exmp,defn,note,wrds,grmr,tags,mark,refr,imag,link,cdid,type) \
			VALUES ('%s','%s','%s','%s','%s','%s','%s','%s','%s','%s','%s','%s','%s','%s');\n" \
						"$trgt" \
						"$srce" \
						"$exmp" \
						"$defn" \
						"$note" \
						"$wrds" \
						"$grmr" \
						"$tags" \
						"$mark" \
						"$refr" \
						"$imag" \
						"$link" \
						"$cdid" \
						"$type"

				done < "$data"

				printf 'COMMIT;\n'

			} | sqlite3 "$tpcdb"
}


# Instalacion de imagenes de palabras en la biblioteca compartida.
#
# Todas las imagenes de palabras del paquete (tanto images/topic/ como
# images/shared/) se guardan en $DM_tls/images/<palabra>-<indice>.jpg.
# El indice se reutiliza cuando ya existe una variante con el mismo contenido
# (SHA-256) para esa palabra; si no, se asigna el siguiente indice libre.
# Nunca se sobrescribe una variante existente con contenido distinto.
#
# El indice asignado se deja escrito en el campo "imag" del fichero de datos
# (${DC_tlt}/data), de modo que el registro y el archivo quedan coordinados y
# la reproduccion resuelve share/images/<palabra>-<imag>.jpg.
function idmnd_install_images() {
    local data="${DC_tlt}/data"
    local out="${data}.imgtmp"
    local line trgt imgr imag type word src sha idx f d _cand
    local old new images_final
    [ -f "$data" ] || return 0
    [ -n "$media_src" ] && [ -d "$media_src/images" ] || return 0
    images_final="${IDMND_FINAL_SHARED:-$DM_tls}/images"
    [ -L "$images_final" ] && return 1
    check_dir "$DM_tls/images" || return 1
    : > "$out" || return 1
    while IFS= read -r line || [ -n "$line" ]; do
        [ -z "$line" ] && continue
        trgt="$(grep -oP '(?<=trgt\{)[^{}]*(?=\})' <<< "$line")"
        imgr="$(grep -oP '(?<=imgr\{)[^{}]*(?=\})' <<< "$line")"
        imag="$(grep -oP '(?<=imag\{)[^{}]*(?=\})' <<< "$line")"
        type="$(grep -oP '(?<=type\{)[^{}]*(?=\})' <<< "$line")"
        if [ "$type" = "1" ] && [ -n "$imag" ] && [ "$imag" != "0" ]; then
            word="${imgr:-${trgt,,}}"
            src=""
            for d in topic shared; do
                for _cand in "${word}-${imag}.jpg" "${word}.jpg"; do
                    if [ -f "$media_src/images/$d/$_cand" ]; then
                        src="$media_src/images/$d/$_cand"
                        break 2
                    fi
                done
            done
            if [ -z "$src" ] && [ -f "$media_src/images/topic/${trgt,,}.jpg" ]; then
                src="$media_src/images/topic/${trgt,,}.jpg"
            fi
            if [ -n "$src" ] && ! idmnd_media_regular "$media_src/images" "$src"; then
                return 1
            fi
            if [ -n "$src" ] && [ -r "$src" ]; then
                sha="$(sha256sum "$src" | cut -d' ' -f1)"
                idx=""
                for f in "$images_final/${word}"-*.jpg "$DM_tls/images/${word}"-*.jpg; do
                    [ -e "$f" ] || continue
                    [ -L "$f" ] && return 1
                    [ "$(sha256sum "$f" | cut -d' ' -f1)" = "$sha" ] || continue
                    idx="${f##*-}"
                    idx="${idx%.jpg}"
                    break
                done
                if [ -z "$idx" ]; then
                    idx=1
                    while [ -e "$images_final/${word}-${idx}.jpg" ] ||                           [ -e "$DM_tls/images/${word}-${idx}.jpg" ]; do
                        idx=$(( idx + 1 ))
                    done
                    if ! cp -f "$src" "$DM_tls/images/${word}-${idx}.jpg" 2>/dev/null; then
                        idx=""
                    fi
                fi
                if [ -n "$idx" ]; then
                    old="imag{${imag}}"
                    new="imag{${idx}}"
                    line="${line//"$old"/"$new"}"
                fi
            fi
        fi
        printf '%s\n' "$line" >> "$out"
    done < "$data"
    mv -f "$out" "$data"
    return 0
}

function idmnd_finalize() {
            "$DS/ifs/tls.sh" colorize 1
            [ "${IDMND_TXN_ACTIVE:-0}" = 1 ] || f_lock 3 "$DT/in_lk"

            # Las imagenes de palabras ya se instalaron (biblioteca compartida)
            # en idmnd_create_topic -> idmnd_install_images.
            if [ -n "$media_src" ] && [ -d "$media_src/audio/topic" ]; then
                check_dir "$DM_tlt"
                for mp3 in "$media_src"/audio/topic/*.mp3; do
                    [ -e "$mp3" ] || continue
                    idmnd_media_regular "$media_src/audio/topic" "$mp3" || exit 1
                    local topic_audio="$DM_tlt/$(basename "$mp3")"
                    if [ -e "$topic_audio" ]; then
                        cmp -s "$mp3" "$topic_audio" || exit 1
                    else
                        cp -f "$mp3" "$topic_audio" || exit 1
                    fi
                done
            fi
            if [ -n "$media_src" ] && [ -d "$media_src/audio/shared" ]; then
                check_dir "$DM_tls/audio"
                for mp3 in "$media_src"/audio/shared/*.mp3; do
                    [ -e "$mp3" ] || continue
                    idmnd_media_regular "$media_src/audio/shared" "$mp3" || exit 1
                    local shared_audio="$DM_tls/audio/$(basename "$mp3")"
                    if [ -e "$shared_audio" ]; then
                        cmp -s "$mp3" "$shared_audio" || exit 1
                    else
                        cp -f "$mp3" "$shared_audio" || exit 1
                    fi
                done
            fi
            
            if [ -n "${IDMND_V2:-}" ]; then
                # v2: el source ya viene materializado del .idmnd.
                # Sin lfetch, sin Google, sin inventar idiomas.
                # slng_err = instalado pero el idioma del usuario no disponible:
                # contiene el codigo ISO del idioma que quedo activo.
                tpc_db 9 id slng "$V2_PICK_DISPLAY"
                if [ -n "$V2_UCODE" ] && [ "$V2_PICK" = "$V2_UCODE" ]; then
                    : # compatible: sin active ni slng_err (como legacy match)
                else
                    echo "$V2_PICK" > "${DC_tlt}/slng_err"
                fi
            fi
            echo 1 > "${DC_tlt}/stts"
            if [ "${IDMND_TXN_ACTIVE:-0}" != 1 ]; then
                slng="$slngcurrent"
                cdb "${cfgdb}" 3 lang tlng "${tlng}"
                cdb "${cfgdb}" 3 lang slng "${slng}"
                if [[ "$tlng" != "$tlngcurrent" ]]; then
                    if [[ -f "$DT/tray.pid" ]]; then
                        kill -9 $(cat "$DT/tray.pid") 2>/dev/null
                        kill -9 $(pgrep -f "$DS/ifs/tls.sh itray") 2>/dev/null
                        rm -f "$DT/tray.pid"
                        "$DS/ifs/tls.sh" itray &
                    fi
                fi
                cleanups "$DC_s/topics_first_run"
                source /usr/share/idiomind/default/c.conf
                "$DS/mngr.sh" mkmn 1
                [ "${IDIOMIND_NONINTERACTIVE:-0}" = 1 ] || "$DS/ifs/tpc.sh" "${name}" 1 &
            fi
}
