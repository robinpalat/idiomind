#!/bin/bash
# -*- ENCODING: UTF-8 -*-
#
# Módulo central GRMR.
#
# Fuente única de identificadores, nombres, colores e interpretación.
# No escribe en topics, bases de datos ni archivos de usuario.

if [ -n "${__IFS_GRMR_SH:-}" ]; then
    return 0 2>/dev/null || exit 0
fi
__IFS_GRMR_SH=1

declare -gA GRMR_NAME=(
    [0]="Unclassified"
    [1]="Article"
    [2]="Noun"
    [3]="Verb"
    [4]="Adjective"
    [5]="Pronoun"
    [6]="Preposition"
    [7]="Adverb"
    [8]="Conjunction"
)

declare -gA GRMR_HEX=(
    [0]=""
    [1]="#7D8590"
    [2]="#2C8C99"
    [3]="#CF387F"
    [4]="#3E8A3B"
    [5]="#3E539A"
    [6]="#D67B2D"
    [7]="#9C68BD"
    [8]="#90B33B"
)

# Colores de presentación para conjuntos combinados. Se mantiene la paleta
# histórica: nouns_adjetives y nouns_verbs.
declare -gA GRMR_GROUP_HEX=(
    ["2,3"]="#62426A"
    ["2,4"]="#496E60"
)

# Prioridad visual heredada del generador antiguo. El dato conserva todos los
# IDs; esta lista solo decide qué color único se usa al pintar.
declare -ga GRMR_DISPLAY_ORDER=(1 5 2 8 6 7 4 3)

# Adaptador de lectura temporal para el GRMR Pango histórico.
declare -gA GRMR_LEGACY_HEX=(
    ["#3e539a"]="#3E539A"
    ["#496e60"]="#496E60"
    ["#62426a"]="#62426A"
    ["#90b33b"]="#90B33B"
    ["#d67b2d"]="#D67B2D"
    ["#9c68bd"]="#9C68BD"
    ["#3e8a3b"]="#3E8A3B"
    ["#cf387f"]="#CF387F"
)

declare -gA GRMR_LEGACY_SPEC=(
    ["#3E539A"]="5"
    ["#496E60"]="2,4"
    ["#62426A"]="2,3"
    ["#90B33B"]="8"
    ["#D67B2D"]="6"
    ["#9C68BD"]="7"
    ["#3E8A3B"]="4"
    ["#CF387F"]="3"
)

declare -gA GRMR_WORD_MASK=()
GRMR_LOADED_DB=""
GRMR_ERROR=""

grmr_language_supported() {
    local lang="${1:-}"
    lang="${lang,,}"
    case "$lang" in
        ja|zh|zh-cn|zh_cn|japanese|chinese|日本語|中文|汉语|漢語)
            return 1 ;;
    esac
    return 0
}

grmr_tokenize() {
    [ -n "${1:-}" ] || return 0
    printf '%s' "$1" | tr -s '[:space:]' '\n' | sed '/^$/d'
}

grmr_token_count() {
    grmr_tokenize "${1:-}" | awk 'NF { n++ } END { print n + 0 }'
}

grmr_lookup_key() {
    local key="${1:-}"
    key="${key,,}"
    key="${key//./}"
    key="${key//,/}"
    key="${key//;/}"
    key="${key//\"/}"
    key="${key//“/}"
    key="${key//”/}"
    printf '%s' "$key"
}

grmr_is_numeric() {
    [[ "${1:-}" =~ ^[0-9]+(,[0-9]+)*(;[0-9]+(,[0-9]+)*)*$ ]]
}

grmr_detect_format() {
    local g="${1:-}"
    if [ -z "$g" ]; then
        printf 'empty'
    elif grmr_is_numeric "$g"; then
        printf 'numeric'
    else
        printf 'legacy'
    fi
}

grmr_validate() {
    local g="${1:-}" trgt="${2:-}" spec id count seen zero
    local -a specs=() ids=()

    GRMR_ERROR=""

    if ! grmr_is_numeric "$g"; then
        GRMR_ERROR="syntax"
        return 1
    fi

    IFS=';' read -ra specs <<< "$g"
    count="$(grmr_token_count "$trgt")"
    if [ "${#specs[@]}" -ne "$count" ]; then
        GRMR_ERROR="token-count"
        return 1
    fi

    for spec in "${specs[@]}"; do
        if [ -z "$spec" ]; then
            GRMR_ERROR="empty-token"
            return 1
        fi
        IFS=',' read -ra ids <<< "$spec"
        seen=" "
        zero=0
        for id in "${ids[@]}"; do
            case "$id" in
                0|1|2|3|4|5|6|7|8) ;;
                *)
                    GRMR_ERROR="unknown-id"
                    return 1 ;;
            esac
            case "$seen" in
                *" $id "*)
                    GRMR_ERROR="duplicate-id"
                    return 1 ;;
            esac
            seen+="$id "
            [ "$id" = 0 ] && zero=1
        done
        if [ "$zero" = 1 ] && [ "${#ids[@]}" -gt 1 ]; then
            GRMR_ERROR="zero-mixed"
            return 1
        fi
    done

    return 0
}

grmr_canonical() {
    local spec id
    local -a ids=()

    [ -n "${1:-}" ] || { printf '0'; return 0; }
    IFS=',' read -ra ids <<< "$1"
    for id in "${ids[@]}"; do
        case "$id" in
            0) printf '0'; return 0 ;;
            1|2|3|4|5|6|7|8) printf '%s\n' "$id" ;;
        esac
    done | sort -n -u | paste -sd, -
}

grmr_spec_name() {
    local id="${1:-}"
    printf '%s' "${GRMR_NAME[$id]:-}"
}

grmr_spec_names() {
    local spec id out=""
    local -a ids=()

    [ -n "${1:-}" ] || return 0
    IFS=',' read -ra ids <<< "$1"
    for id in "${ids[@]}"; do
        case "$id" in
            0|1|2|3|4|5|6|7|8)
                out+="${out:+, }${GRMR_NAME[$id]}" ;;
        esac
    done
    printf '%s' "$out"
}

grmr_spec_hex() {
    local spec="${1:-}" id p has1=0 has2=0 has3=0 has4=0 has5=0
    local -a ids=()

    [ -n "$spec" ] || return 0
    IFS=',' read -ra ids <<< "$spec"
    for id in "${ids[@]}"; do
        case "$id" in
            1) has1=1 ;;
            2) has2=1 ;;
            3) has3=1 ;;
            4) has4=1 ;;
            5) has5=1 ;;
        esac
    done

    if [ "$has1" = 1 ]; then
        printf '%s' "${GRMR_HEX[1]}"
        return 0
    fi
    if [ "$has5" = 1 ]; then
        printf '%s' "${GRMR_HEX[5]}"
        return 0
    fi
    if [ "$has2" = 1 ] && [ "$has4" = 1 ]; then
        printf '%s' "${GRMR_GROUP_HEX[2,4]}"
        return 0
    fi
    if [ "$has2" = 1 ] && [ "$has3" = 1 ]; then
        printf '%s' "${GRMR_GROUP_HEX[2,3]}"
        return 0
    fi

    for p in "${GRMR_DISPLAY_ORDER[@]}"; do
        for id in "${ids[@]}"; do
            if [ "$id" = "$p" ]; then
                printf '%s' "${GRMR_HEX[$p]}"
                return 0
            fi
        done
    done
}

grmr_legacy_hex() {
    local hex="${1,,}"
    printf '%s' "${GRMR_LEGACY_HEX[$hex]:-}"
}

grmr_unescape() {
    local s="${1:-}"
    local amp=$'\x1f' lt=$'\x1e' gt=$'\x1d' quot=$'\x1c' apos=$'\x1b'
    local c_amp='\&' c_lt='<' c_gt='>' c_quot='"' c_apos="'"
    # Una sola pasada: los caracteres ya decodificados se guardan en
    # centinelas para que no formen nuevas entidades (p.ej. &amp;apos;).
    s="${s//&amp;/$amp}"
    s="${s//&#38;/$amp}"
    s="${s//&lt;/$lt}"
    s="${s//&#60;/$lt}"
    s="${s//&gt;/$gt}"
    s="${s//&#62;/$gt}"
    s="${s//&quot;/$quot}"
    s="${s//&#34;/$quot}"
    s="${s//&apos;/$apos}"
    s="${s//&#39;/$apos}"
    s="${s//&#039;/$apos}"
    s="${s//$amp/$c_amp}"
    s="${s//$lt/$c_lt}"
    s="${s//$gt/$c_gt}"
    s="${s//$quot/$c_quot}"
    s="${s//$apos/$c_apos}"
    printf '%s' "$s"
}

grmr_legacy_text() {
    local text
    text="$(printf '%s' "${1:-}" | sed 's/<[^>]*>//g')"
    grmr_unescape "$text"
}

grmr_legacy_markup_lines() {
    printf '%s' "${1:-}" | sed -E \
        "s|<span color=['\"](#[0-9A-Fa-f]{6})['\"]>|\nGRMR_C \1\n|g; s|</span>|\nGRMR_E\n|g; s|<[^>]*>||g"
    printf '\n'
}

grmr_legacy_styles() {
    local line cur="" w
    local -a words=() out=()

    while IFS= read -r line; do
        case "$line" in
            "GRMR_C "*)
                cur="$(grmr_legacy_hex "${line#GRMR_C }")" ;;
            "GRMR_E")
                cur="" ;;
            *)
                words=()
                read -ra words <<< "$line"
                for w in "${words[@]}"; do
                    out+=("$cur")
                done ;;
        esac
    done < <(grmr_legacy_markup_lines "${1:-}")

    if [ "${#out[@]}" -gt 0 ]; then
        printf '%s\n' "${out[@]}"
    fi
}

# Adaptador de lectura: convierte el Pango histórico en IDs del catálogo.
grmr_legacy_ids() {
    local hex spec
    while IFS= read -r hex; do
        if [ -n "$hex" ]; then
            spec="${GRMR_LEGACY_SPEC[$hex]:-0}"
        else
            spec=0
        fi
        printf '%s\n' "$spec"
    done < <(grmr_legacy_styles "${1:-}")
}

grmr_token_hex_styles() {
    local trgt="${1:-}" g="${2:-}" fmt spec hex
    local -a specs=()

    fmt="$(grmr_detect_format "$g")"
    case "$fmt" in
        numeric)
            grmr_validate "$g" "$trgt" || return 0
            IFS=';' read -ra specs <<< "$g"
            for spec in "${specs[@]}"; do
                hex="$(grmr_spec_hex "$spec")"
                printf '%s\n' "$hex"
            done ;;
        legacy)
            grmr_legacy_styles "$g" ;;
    esac
}

grmr_display_text() {
    local trgt="${1:-}" g="${2:-}" fmt
    fmt="$(grmr_detect_format "$g")"
    case "$fmt" in
        legacy)
            grmr_legacy_text "$g" ;;
        *)
            printf '%s' "$trgt" ;;
    esac
}

grmr_hex_ansi() {
    local hex="${1:-}"
    if ! [[ "$hex" =~ ^#([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})$ ]]; then
        return 1
    fi
    local r=$((16#${BASH_REMATCH[1]}))
    local g=$((16#${BASH_REMATCH[2]}))
    local b=$((16#${BASH_REMATCH[3]}))
    printf '\033[38;2;%d;%d;%dm' "$r" "$g" "$b"
}

grmr_pango_escape() {
    local s="${1:-}"
    # En las sustituciones de Bash, '&' en el reemplazo significa "texto
    # encontrado"; hay que escaparlo con '\' para que quede literal.
    local e_amp='\&amp;' e_lt='\&lt;' e_gt='\&gt;' e_quot='\&quot;' e_apos='\&apos;'
    s="${s//&/$e_amp}"
    s="${s//</$e_lt}"
    s="${s//>/$e_gt}"
    s="${s//\"/$e_quot}"
    s="${s//\'/$e_apos}"
    printf '%s' "$s"
}

grmr_render_ansi() {
    local trgt="${1:-}" g="${2:-}" text i tok esc
    local -a styles=() toks=()

    text="$(grmr_display_text "$trgt" "$g")"
    mapfile -t styles < <(grmr_token_hex_styles "$text" "$g")
    read -ra toks <<< "$text"

    if [ "${#styles[@]}" -ne "${#toks[@]}" ]; then
        printf '%s' "$text"
        return 0
    fi

    for i in "${!toks[@]}"; do
        tok="${toks[$i]}"
        esc="$(grmr_hex_ansi "${styles[$i]}")" || esc=""
        [ "$i" -gt 0 ] && printf ' '
        if [ -n "$esc" ]; then
            printf '%s%s\033[0m' "$esc" "$tok"
        else
            printf '%s' "$tok"
        fi
    done
}

grmr_render_pango() {
    local trgt="${1:-}" g="${2:-}" text i tok escaped
    local -a styles=() toks=()

    case "$(grmr_detect_format "$g")" in
        legacy)
            text="$(grmr_display_text "$trgt" "$g")" ;;
        *)
            # Normalizar una sola vez las entidades del texto numérico/plano
            # antes de aplicar el escape Pango por token.
            text="$(grmr_unescape "$trgt")" ;;
    esac
    mapfile -t styles < <(grmr_token_hex_styles "$text" "$g")
    read -ra toks <<< "$text"

    if [ "${#styles[@]}" -ne "${#toks[@]}" ]; then
        grmr_pango_escape "$text"
        return 0
    fi

    for i in "${!toks[@]}"; do
        tok="${toks[$i]}"
        escaped="$(grmr_pango_escape "$tok")"
        [ "$i" -gt 0 ] && printf ' '
        if [ -n "${styles[$i]}" ]; then
            printf '<span foreground="%s">%s</span>' "${styles[$i]}" "$escaped"
        else
            printf '%s' "$escaped"
        fi
    done
}

grmr_load_dict() {
    local db="${1:-}" category word key mask

    GRMR_WORD_MASK=()
    GRMR_LOADED_DB=""

    [ -n "$db" ] && [ -r "$db" ] || return 1

    while IFS=$'\t' read -r category word; do
        [ -n "$word" ] || continue
        key="${word,,}"
        key="${key//./}"
        key="${key//,/}"
        key="${key//;/}"
        key="${key//\"/}"
        key="${key//“/}"
        key="${key//”/}"
        [ -n "$key" ] || continue
        case "$category" in
            pronouns) mask=$((1 << 5)) ;;
            nouns_adjetives) mask=$(((1 << 2) | (1 << 4))) ;;
            nouns_verbs) mask=$(((1 << 2) | (1 << 3))) ;;
            conjunctions) mask=$((1 << 8)) ;;
            prepositions) mask=$((1 << 6)) ;;
            adverbs) mask=$((1 << 7)) ;;
            adjetives) mask=$((1 << 4)) ;;
            verbs) mask=$((1 << 3)) ;;
            *) continue ;;
        esac
        GRMR_WORD_MASK["$key"]=$(( ${GRMR_WORD_MASK[$key]:-0} | mask ))
    done < <(
        sqlite3 -separator $'\t' "$db" '
            SELECT "pronouns", items FROM pronouns
            UNION ALL
            SELECT "nouns_adjetives", items FROM nouns_adjetives
            UNION ALL
            SELECT "nouns_verbs", items FROM nouns_verbs
            UNION ALL
            SELECT "conjunctions", items FROM conjunctions
            UNION ALL
            SELECT "prepositions", items FROM prepositions
            UNION ALL
            SELECT "adverbs", items FROM adverbs
            UNION ALL
            SELECT "adjetives", items FROM adjetives
            UNION ALL
            SELECT "verbs", items FROM verbs;
        ' 2>/dev/null
    )

    GRMR_LOADED_DB="$db"
    return 0
}

# Clasifica una lista de tokens con una sola consulta SQLite. Devuelve un
# identificador por línea, en el mismo orden de entrada. Es la vía usada por
# sentence_p(): evita cargar los diccionarios completos en memoria por oración.
grmr_ids_for_tokens() {
    local db="${1:-}"
    shift || true
    local -a tokens=("$@")
    local i tok key values="" out=""

    [ "${#tokens[@]}" -gt 0 ] || return 0
    if [ -z "$db" ] || [ ! -r "$db" ]; then
        for i in "${!tokens[@]}"; do printf '0\n'; done
        return 0
    fi

    for i in "${!tokens[@]}"; do
        tok="${tokens[$i]}"
        key="$(grmr_lookup_key "$tok")"
        key="${key//\'/\'\'}"
        values+="${values:+,}('$key',$i)"
    done

    out="$(sqlite3 -separator '|' "$db" "
        WITH cats(word,id) AS (
            SELECT lower(items), 5 FROM pronouns
            UNION ALL SELECT lower(items), 2 FROM nouns_adjetives
            UNION ALL SELECT lower(items), 4 FROM nouns_adjetives
            UNION ALL SELECT lower(items), 2 FROM nouns_verbs
            UNION ALL SELECT lower(items), 3 FROM nouns_verbs
            UNION ALL SELECT lower(items), 8 FROM conjunctions
            UNION ALL SELECT lower(items), 6 FROM prepositions
            UNION ALL SELECT lower(items), 7 FROM adverbs
            UNION ALL SELECT lower(items), 4 FROM adjetives
            UNION ALL SELECT lower(items), 3 FROM verbs
        ),
        tokens(word,ord) AS (VALUES $values)
        SELECT t.ord || '|' || coalesce(
            (SELECT group_concat(id, ',') FROM (
                SELECT DISTINCT c2.id FROM cats c2
                WHERE c2.word = t.word ORDER BY c2.id
            )), '0')
        FROM tokens t ORDER BY t.ord;
    " 2>/dev/null)" || out=""

    local spec line
    local -a rows=()
    mapfile -t rows <<< "$out"
    for i in "${!tokens[@]}"; do
        line="${rows[$i]:-}"
        spec="${line#*|}"
        [ "$spec" = "$line" ] && spec=""
        printf '%s\n' "${spec:-0}"
    done
}

grmr_ids_for_word() {
    local key mask id out=""

    key="$(grmr_lookup_key "${1:-}")"
    [ -n "$key" ] || { printf '0'; return 0; }

    mask="${GRMR_WORD_MASK[$key]:-0}"
    if [ "$mask" -eq 0 ]; then
        printf '0'
        return 0
    fi

    for id in 0 1 2 3 4 5 6 7 8; do
        if (( mask & (1 << id) )); then
            out+="${out:+,}$id"
        fi
    done
    printf '%s' "${out:-0}"
}
