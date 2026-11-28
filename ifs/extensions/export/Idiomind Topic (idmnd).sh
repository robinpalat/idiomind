#!/bin/bash
# -*- ENCODING: UTF-8 -*-
# Export the current topic to the native Idiomind interchange format (.idmnd).
# $1 = destination path WITHOUT extension
# $2 = topic name
# $3 = include multimedia (1/empty)

source /usr/share/idiomind/default/c.conf
source "$DS/ifs/cmns.sh"
source "$DS/default/sets.cfg"
source "$DS/ifs/tls.sh"
[ -z "$3" ] && media=0 || media="$3"

# check_format_2() usa declaraciones 'local': invocarlo siempre dentro
# de una funcion para no romper su contrato.
validate_v2() { check_format_2 "$1"; }

tpc="${2}"
dest="${1}"

# Resolve the exported topic from the requested name, never from the active
# topic left in c.conf. Without this block, exporting a non-active topic
# produced a package labelled with the requested name but containing the
# active topic's data.
case "$tpc" in
    ''|.|..|*/*)
        echo "Error: invalid topic name: [$tpc]" >&2
        exit 1
        ;;
esac
if [ -z "${DM_tl:-}" ] || \
   [ ! -d "$DM_tl/$tpc" ] || \
   [ ! -f "$DM_tl/$tpc/.conf/data" ] || \
   [ ! -f "$DM_tl/$tpc/.conf/tpc" ]; then
    echo "Error: topic not found or incomplete: [$tpc]" >&2
    exit 1
fi
DM_tlt="$DM_tl/$tpc"
DC_tlt="$DM_tlt/.conf"
tpcdb="$DC_tlt/tpc"
export DM_tlt DC_tlt tpcdb

mkdir -p "$DT/export"
DT_e="$DT/export"
pkd="$DT_e/${tpc}.pkd"
# Never reuse a partial/stale package from a previous export.
rm -rf "$pkd"
mkdir -p "$pkd"
idmnd="$pkd/topic.idmnd"

get_item() {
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

export autr="$(tpc_db 1 id autr)"
export ctgy="$(tpc_db 1 id ctgy)"
export levl="$(tpc_db 1 id levl)"
export dtec="$(tpc_db 1 id dtec)"
export dtei="$(tpc_db 1 id dtei)"
export dteu="$(date +%F)"
export nwrd="$(tpc_db 1 id nwrd)"
export nsnt="$(tpc_db 1 id nsnt)"
export slng="$(tpc_db 1 id slng)"
export tlng="$(tpc_db 1 id tlng)"
export naud="$(tpc_db 1 id naud)"
export nimg="$(tpc_db 1 id nimg)"
export nsze="$(tpc_db 1 id nsze)"
export cntt="$(tpc_db 1 id cntt)"
export stts="$(tpc_db 1 id stts)"
export autr; [ -z "$autr" ] && autr=""
export nsze; [ -z "$nsze" ] && nsze=0
[ -z "$stts" ] && stts=0

# Calculate counters from data file if database values are empty
if [ -z "$nwrd" ] || [ -z "$nsnt" ]; then
    _data_file="${DC_tlt}/data"
    if [ -f "$_data_file" ]; then
        _nwrd=$(grep -c 'type{1}' "$_data_file" 2>/dev/null)
        _nsnt=$(grep -c 'type{2}' "$_data_file" 2>/dev/null)
        [ -z "$nwrd" ] && [ "$_nwrd" -gt 0 ] 2>/dev/null && nwrd="$_nwrd"
        [ -z "$nsnt" ] && [ "$_nsnt" -gt 0 ] 2>/dev/null && nsnt="$_nsnt"
    fi
fi
# Count images and audio from items in data file
if [ -z "$nimg" ] || [ "$nimg" = "0" ] || [ -z "$naud" ] || [ "$naud" = "0" ]; then
    _data_file="${DC_tlt}/data"
    if [ -f "$_data_file" ]; then
        _nimg=0
        _naud=0
        while read -r _item; do
            get_item "${_item}"
            if [ -n "$trgt" ] && [ "$type" = 1 ]; then
                # Check topic images
                if [ -f "$DM_tlt/images/${trgt,,}.jpg" ]; then
                    _nimg=$(( _nimg + 1 ))
                elif [ -f "$DM_tls/images/${trgt,,}-1.jpg" ]; then
                    _nimg=$(( _nimg + 1 ))
                fi
                # Check topic audio
                if [ -n "$cdid" ] && [ -f "$DM_tlt/${cdid}.mp3" ]; then
                    _naud=$(( _naud + 1 ))
                elif [ -f "$DM_tls/audio/${trgt,,}.mp3" ]; then
                    _naud=$(( _naud + 1 ))
                fi
            fi
        done < <(sed 's|"|\\"|g' < "$_data_file")
        [ -z "$nimg" ] && [ "$_nimg" -gt 0 ] 2>/dev/null && nimg="$_nimg"
        [ -z "$naud" ] && [ "$_naud" -gt 0 ] 2>/dev/null && naud="$_naud"
    fi
fi

export nwrd; [ -z "$nwrd" ] && nwrd=0
export nsnt; [ -z "$nsnt" ] && nsnt=0
export naud; [ -z "$naud" ] && naud=0
export nimg; [ -z "$nimg" ] && nimg=0
# Validate levl (Skill Level): must be 0, 1, or 2
if ! [[ "$levl" =~ ^[0-9]$ ]] || [ "$levl" -gt 2 ] 2>/dev/null; then
    levl=0
fi
# ctgy lowercase for export
ctgy="${ctgy,,}"

export note="$(sed '/^$/d' "$DC_tlt/note.md" 2>/dev/null \
|sed ':a;N;$!ba;s/\n/<br><br>/g;s/\&/&amp;/g' \
|sed 's|\"|\\"|g;s|\/|\\/|g')"
export info="$note"

rand=$(md5sum "$DC_tlt/data" |cut -d' ' -f1)
export ilnk="$(tpc_db 1 id ilnk)"
if [ -z "$ilnk" ]; then
    pre=$(sed "s/ /_/g;s/'//g" <<< "${tpc:0:15}" |iconv -c -f utf8 -t ascii)
    export ilnk="${pre,,}${rand:0:20}"
fi

# v2: un solo idioma fuente = el instalado (display -> codigo ISO via slangs).
slng_code=""; tlng_code=""
[ -n "$slng" ] && slng_code="${slangs[$slng]:-}"
[ -n "$tlng" ] && tlng_code="${tlangs[$tlng]:-}"
if [ -z "$slng_code" ] || [ -z "$tlng_code" ]; then
    echo "Error: unknown language [$slng / $tlng]" >&2
    cleanups "$pkd" "$DT_e"; exit 1
fi

# Los valores extraidos del data vienen con \" y \/ pre-escapados:
# jraw() los restaura a crudo; jesc_data() restaura y escapa completo
# para JSON; jesc_raw() escapa valores que ya vienen crudos (DB, args).
jraw() {
    printf '%s' "$1" | sed -e 's|\\/|/|g' -e 's|\\"|"|g'
}
jesc_raw() {
    printf '%s' "$1" | sed -e 's|\\|\\\\|g' -e 's|"|\\"|g' -e 's|\t|\\t|g' -e 's|\r|\\r|g'
}
jesc_data() {
    jesc_raw "$(jraw "$1")"
}
declare -A _seen_key=()
declare -A _reserved_key=()
while IFS= read -r _scan_line; do
    _scan_trgt="$(grep -oP '(?<=trgt\{)[^{}]*(?=\})' <<< "$_scan_line")"
    [ -n "$_scan_trgt" ] && _reserved_key["$(jraw "$_scan_trgt")"]=1
done < "$DC_tlt/data"
hkeys=()
skipped=0

### convert items to json format (v2, single source language)
echo -e "{\"items\":{" > "${idmnd}"
while read -r _item; do
    get_item "${_item}"; unset ipath
    if [ -n "$trgt" ] && [ "$type" = 1 ]; then
        # Palabra: biblioteca compartida share/images/<palabra>-<imag>.jpg
        ipath=""
        _w="${imgr:-${trgt,,}}"
        case "$imag" in
            ''|0) export imag=0 ;;
            *) if [ -f "$DM_tls/images/${_w}-${imag}.jpg" ]; then
                   ipath="$DM_tls/images/${_w}-${imag}.jpg"
               else
                   export imag=0
               fi ;;
        esac
        export imgr="${_w}"
    else
        export imag=0
        imgr=""
    fi
    # v2 exige trgt no vacio y src.text no vacio.
    if [ -z "$trgt" ] || [ -z "$srce" ]; then skipped=$((skipped+1)); unset imgr; continue; fi
    _key="$(jraw "$trgt")"
    if [ -n "${_seen_key["$_key"]+x}" ]; then
        _n=1
        while [ -n "${_seen_key["idmnd_dup_${_n}"]+x}" ] || [ -n "${_reserved_key["idmnd_dup_${_n}"]+x}" ]; do
            _n=$((_n + 1))
        done
        _key="idmnd_dup_${_n}"
    fi
    _seen_key["$_key"]=1
    jkey="$(jesc_data "$_key")"
    jt="$(jesc_data "$trgt")"; js="$(jesc_data "$srce")"; jw="$(jesc_data "$wrds")"
    je="$(jesc_data "$exmp")"; jd="$(jesc_data "$defn")"; jn="$(jesc_data "$note")"
    jg="$(jesc_data "$grmr")"; jtags="$(jesc_data "$tags")"; jm="$(jesc_data "$mark")"
    jr="$(jesc_data "$refr")"; ji="$(jesc_data "$imag")"; jir="$(jesc_data "$imgr")"
    jl="$(jesc_data "$link")"; jc="$(jesc_data "$cdid")"; jy="$(jesc_data "$type")"
    echo -en "\"${jkey}\":{\"trgt\":\"${jt}\",\"src\":{\"${slng_code}\":{\"text\":\"${js}\",\"wrds\":\"${jw}\"}},\"exmp\":\"${je}\",\"defn\":\"${jd}\",\"note\":\"${jn}\",\"grmr\":\"${jg}\",\"tags\":\"${jtags}\",\"mark\":\"${jm}\",\"refr\":\"${jr}\",\"imag\":\"${ji}\",\"imgr\":\"${jir}\",\"link\":\"${jl}\",\"cdid\":\"${jc}\",\"type\":\"${jy}\"}," >> "${idmnd}"
    hkeys+=("$_key")
    unset imgr
done < <(sed 's|"|\\"|g' < "${DC_tlt}/data")
if [ ${#hkeys[@]} -eq 0 ]; then
    echo "Error: no exportable items" >&2
    cleanups "$pkd" "$DT_e"; exit 1
fi
[ "$skipped" -gt 0 ] && echo "warning: $skipped item(s) skipped (empty source or invalid key)" >&2

### package multimedia inside the portable package
if [ "$media" = 1 ]; then
    mkdir -p "$pkd/images/topic" \
        "$pkd/images/shared" \
        "$pkd/audio/topic" \
        "$pkd/audio/shared"

    ### images referenced by items
    declare -A _media_seen=()
    while read -r _item; do
        get_item "${_item}"

        if [ -n "$trgt" ] && [ "$type" = 1 ]; then
            # Palabra: biblioteca compartida
            #   Instalada: $DM_tls/images/<palabra>-<imag>.jpg
            #   Paquete:   images/topic/<palabra>.jpg
            _w="${imgr:-${trgt,,}}"
            _media_seen["$trgt"]=$(( ${_media_seen["$trgt"]:-0} + 1 ))
            _media_suffix=""
            [ "${_media_seen["$trgt"]}" -gt 1 ] && _media_suffix="-${imag}"
            if [ -n "$imag" ] && [ "$imag" != "0" ] && \
               [ -f "$DM_tls/images/${_w}-${imag}.jpg" ]; then
                cp -f "$DM_tls/images/${_w}-${imag}.jpg" \
                    "$pkd/images/topic/${_w}${_media_suffix}.jpg"
            fi
        fi
    done < "$DC_tlt/data"

    ### per-item topic audio
    while read -r _item; do
        get_item "${_item}"

        if [ -n "$trgt" ]; then

            # Topic audio
            # IDMND package:
            #   audio/topic/<cdid>.mp3
            if [ -n "$cdid" ] && [ -f "$DM_tlt/${cdid}.mp3" ]; then
                cp -f \
                    "$DM_tlt/${cdid}.mp3" \
                    "$pkd/audio/topic/${cdid}.mp3"

            # Shared audio
            # IDMND package:
            #   audio/shared/<word>.mp3
            elif [ -f "$DM_tls/audio/${trgt,,}.mp3" ]; then
                cp -f \
                    "$DM_tls/audio/${trgt,,}.mp3" \
                    "$pkd/audio/shared/${trgt,,}.mp3"
            fi
        fi
    done < "$DC_tlt/data"
fi

### calculate resource size (images + audio)
_nsz=""
if [ -d "$pkd/images" ] || [ -d "$pkd/audio" ]; then
    _nsz=$(du -csh "$pkd"/images/* "$pkd"/audio/* 2>/dev/null \
        | tail -n1 | awk '{print $1}')
fi
[ -n "$_nsz" ] && nsze="$_nsz"

### topic_hash sobre las claves en orden de insercion (mismo framing que valida check_format_2)
_thkeys_for_hash="$(printf '%s\n' "${hkeys[@]}")"; _thkeys_for_hash="${_thkeys_for_hash%$'\n'}"
thash="$(printf '%s' "$_thkeys_for_hash" | sha256sum | cut -d' ' -f1)"

### set head info (v2, single source language)
sed -i 's/,$//' "${idmnd}"
echo "}," >> "${idmnd}"
cd "$DT_e"
jname="$(jesc_raw "$tpc")"; jautr="$(jesc_raw "$autr")"; jcntt="$(jesc_raw "$cntt")"
jctgy="$(jesc_raw "$ctgy")"; jilnk="$(jesc_raw "$ilnk")"; jorig="$(jesc_raw "$tpc")"
jdtec="$(jesc_raw "$dtec")"; jdteu="$(jesc_raw "$dteu")"; jdtei="$(jesc_raw "$dtei")"
jnwrd="$(jesc_raw "$nwrd")"; jnsnt="$(jesc_raw "$nsnt")"; jnimg="$(jesc_raw "$nimg")"
jnaud="$(jesc_raw "$naud")"; jnsze="$(jesc_raw "$nsze")"; jlevl="$(jesc_raw "$levl")"
jinfo="$(jesc_data "$info")"; jstts="$(jesc_raw "$stts")"
head="\"format\":\"idiomind-topic/2\",\"topic_hash\":\"${thash}\",\"name\":\"${jname}\",\"slng\":\"${slng_code}\",\"tlng\":\"${tlng_code}\",\"autr\":\"${jautr}\",\"cntt\":\"${jcntt}\",\"ctgy\":\"${jctgy}\",\"ilnk\":\"${jilnk}\",\"orig\":\"${jorig}\",\"dtec\":\"${jdtec}\",\"dteu\":\"${jdteu}\",\"dtei\":\"${jdtei}\",\"nwrd\":\"${jnwrd}\",\"nsnt\":\"${jnsnt}\",\"nimg\":\"${jnimg}\",\"naud\":\"${jnaud}\",\"nsze\":\"${jnsze}\",\"levl\":\"${jlevl}\",\"info\":\"${jinfo}\",\"stts\":\"${jstts}\"}"
echo -e "${head}" >> "${idmnd}"

### validar contra el esquema que consume el importador
validate_v2 "${idmnd}" >/dev/null 2>&1 || { echo "Error: generated file failed v2 validation" >&2; cleanups "$pkd" "$DT_e"; exit 1; }

### create the portable single-file package (a ZIP with .idmnd extension)
dest_abs="$dest"
case "$dest_abs" in
    /*) ;;
    *) dest_abs="$(pwd)/$dest_abs" ;;
esac
dest_dir="$(dirname "$dest_abs")"
tmpzip="${dest_abs}.idmnd.tmp.$$"
[ -d "$dest_dir" ] || { echo "Error: destination directory not found: [$dest_dir]" >&2; cleanups "$pkd" "$DT_e"; exit 1; }
rm -f "$tmpzip"
trap 'rm -f "${tmpzip:-}"' EXIT HUP INT TERM
cd "$pkd"
if ! zip -qr "$tmpzip" .; then
    echo "Error: failed to create package" >&2
    rm -f "$tmpzip"
    cleanups "$pkd" "$DT_e"
    exit 1
fi
if ! unzip -tqq "$tmpzip" >/dev/null 2>&1; then
    echo "Error: generated package is corrupt" >&2
    rm -f "$tmpzip"
    cleanups "$pkd" "$DT_e"
    exit 1
fi
mv -f "$tmpzip" "$dest_abs.idmnd" || {
    echo "Error: failed to publish package" >&2
    rm -f "$tmpzip"
    cleanups "$pkd" "$DT_e"
    exit 1
}
tmpzip=""

cleanups "$pkd" "$DT_e"
exit 0
