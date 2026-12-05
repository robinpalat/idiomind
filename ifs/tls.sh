#!/bin/bash
# -*- ENCODING: UTF-8 -*-


function json_get_string() {
    local file="$1"
    local key="$2"

    [ -f "$file" ] || return 1
    [ -n "$key" ] || return 1

    # Rama v2 (idiomind-topic/2, objeto único): lectura directa por clave.
    # El camino legacy de abajo queda byte-idéntico.
    if [ "$(sed -n '1p' "$file" 2>/dev/null)" != '{"items":{' ]; then
        if jq -e '.format == "idiomind-topic/2"' "$file" >/dev/null 2>&1; then
            jq -r --arg k "$key" '.[$k] // empty' "$file" 2>/dev/null
            return 0
        fi
    fi

    local line
    local json=""
    local n=0
    local i=0
    local len=0
    local ch=""
    local next=""
    local key_json=""
    local value=""
    local found=0
    local escape=""
    local hex=""
    local cp=0
    local high=0
    local low=0

    [ -f "$file" ] || return 1
    [ -n "$key" ] || return 1

    # .idmnd JSON files currently store the root object on line 3.
    while IFS= read -r line; do
        ((n++))
        if [ "$n" -eq 3 ]; then
            json="$line"
            break
        fi
    done < "$file"

    [ -n "$json" ] || return 1

    # Build the JSON representation of the requested key.
    key_json="\"$key\""

    len=${#json}
    i=0

    while [ "$i" -lt "$len" ]; do

        ch="${json:i:1}"

        # Look for the requested key.
        if [ "$ch" = '"' ] && [ "${json:i:${#key_json}}" = "$key_json" ]; then

            # Verify that this is actually an object member:
            # "key" : "value"
            local p=$((i + ${#key_json}))

            while [ "$p" -lt "$len" ] &&
                  [[ "${json:p:1}" =~ [[:space:]] ]]; do
                ((p++))
            done

            [ "${json:p:1}" = ":" ] || {
                ((i++))
                continue
            }

            ((p++))

            while [ "$p" -lt "$len" ] &&
                  [[ "${json:p:1}" =~ [[:space:]] ]]; do
                ((p++))
            done

            [ "${json:p:1}" = '"' ] || return 1

            ((p++))
            value=""

            while [ "$p" -lt "$len" ]; do

                ch="${json:p:1}"

                # End of JSON string.
                if [ "$ch" = '"' ]; then
                    printf '%s' "$value"
                    found=1
                    break 2
                fi

                if [ "$ch" != '\' ]; then
                    value+="$ch"
                    ((p++))
                    continue
                fi

                # JSON escape.
                ((p++))
                [ "$p" -lt "$len" ] || return 1

                escape="${json:p:1}"

                case "$escape" in
                    '"')
                        value+='"'
                        ;;

                    '\')
                        value+='\'
                        ;;

                    '/')
                        value+='/'
                        ;;

                    'b')
                        value+=$'\b'
                        ;;

                    'f')
                        value+=$'\f'
                        ;;

                    'n')
                        value+=$'\n'
                        ;;

                    'r')
                        value+=$'\r'
                        ;;

                    't')
                        value+=$'\t'
                        ;;

                    'u')
                        ((p++))
                        [ $((p + 3)) -lt "$len" ] || return 1

                        hex="${json:p:4}"

                        [[ "$hex" =~ ^[0-9A-Fa-f]{4}$ ]] || return 1

                        cp=$((16#$hex))

                        # UTF-16 high surrogate.
                        if (( cp >= 0xD800 && cp <= 0xDBFF )); then

                            # Expect another \uXXXX containing the low surrogate.
                            if [ "${json:p+4:2}" != '\u' ]; then
                                return 1
                            fi

                            low="${json:p+6:4}"

                            [[ "$low" =~ ^[0-9A-Fa-f]{4}$ ]] || return 1

                            low=$((16#$low))

                            (( low >= 0xDC00 && low <= 0xDFFF )) || return 1

                            cp=$((0x10000 +
                                ((cp - 0xD800) << 10) +
                                (low - 0xDC00)))

                            # Skip the complete low-surrogate sequence.
                            ((p+=6))
                        fi

                        # Reject an isolated low surrogate.
                        if (( cp >= 0xDC00 && cp <= 0xDFFF )); then
                            return 1
                        fi

                        printf -v next '%b' "\\U$(printf '%08x' "$cp")"
                        value+="$next"
                        ;;

                    *)
                        return 1
                        ;;
                esac

                ((p++))
            done
        fi

        ((i++))
    done

    [ "$found" -eq 1 ]
}


# Formato v2 (idiomind-topic/2): valida el standalone multilingüe y exporta
# las mismas variables que check_format_1 (name/slng/tlng/.../ilnk/note)
# más IDMND_V2=1. Aquí slng es la LISTA declarada ("de,es,fr,it,pt"), NO un
# idioma activo: el activo lo decide la configuración del usuario al instalar.
function check_format_2() {
    [ -z "$DM" ] && source /usr/share/idiomind/default/c.conf
    source "$DS/default/sets.cfg"
    source "$DS/ifs/cmns.sh"
    file="${1}"
    IDMND_V2=""
    invalid2() {
        msg "$(gettext "File is corrupted")\n[v2 $1]\n" dialog-error & exit 1
    }
    [ -f "${file}" ] || invalid2 "file"
    jq empty "${file}" 2>/dev/null || invalid2 "json"
    [ "$(jq -r '.format // empty' "${file}")" = "idiomind-topic/2" ] || invalid2 "format"
    local n
    n="$(jq '.items | length' "${file}" 2>/dev/null)" || invalid2 "items"
    [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] || invalid2 "count"
    # Cabecera mínima + consistencia slng == claves src de CADA item (§9).
    jq -e '(.ilnk // "" | length > 0) and (.name // "" | length > 0)
        and (.tlng // "" | length > 0) and (.slng // "" | length > 0)' \
        "${file}" >/dev/null 2>&1 || invalid2 "header"
    if ! jq -e '(.slng | split(",") | sort) as $d
        | ([.items[] | ((.src // {} | keys | sort) == $d)] | all)' \
        "${file}" >/dev/null 2>&1; then
        invalid2 "slng-src"
    fi
    if ! jq -e '[.items | to_entries[] |
        select((.key | length) == 0 or (.value.trgt // "") == ""
            or ([.value.src[] | select(.text == null or .text == "")]
                | length > 0))] | length == 0' \
        "${file}" >/dev/null 2>&1; then
        invalid2 "items"
    fi
    # topic_hash recalculado con el mismo framing que lp_topic_hash.
    local th th2
    th="$(jq -r '.topic_hash // empty' "${file}")"
    th2="$(jq -r '.items | keys_unsorted[]' "${file}" 2>/dev/null \
        | awk 'NR>1{printf "\n"} {printf "%s",$0}' | sha256sum | cut -d' ' -f1)"
    [ -n "$th" ] && [ "$th" = "$th2" ] || invalid2 "topic-hash"
    # Exporta vars compatibles con el flujo de instalación legacy.
    name="$(jq -r '.name' "${file}")"
    slng="$(jq -r '.slng' "${file}")"
    local tcode d
    tcode="$(jq -r '.tlng' "${file}")"
    tlng=""
    for d in "${!tlangs[@]}"; do
        if [ "${tlangs[$d]}" = "$tcode" ]; then tlng="$d"; break; fi
    done
    [ -n "$tlng" ] || invalid2 "tlng"
    autr="$(jq -r '.autr // empty' "${file}")"
    cntt="$(jq -r '.cntt // empty' "${file}")"
    ctgy="$(jq -r '.ctgy // empty' "${file}")"
    ilnk="$(jq -r '.ilnk' "${file}")"
    orig="$(jq -r '.orig // empty' "${file}")"
    dtec="$(jq -r '.dtec // empty' "${file}")"
    dteu="$(jq -r '.dteu // empty' "${file}")"
    dtei="$(jq -r '.dtei // empty' "${file}")"
    nwrd="$(jq -r '.nwrd // empty' "${file}")"
    nsnt="$(jq -r '.nsnt // empty' "${file}")"
    nimg="$(jq -r '.nimg // empty' "${file}")"
    naud="$(jq -r '.naud // empty' "${file}")"
    nsze="$(jq -r '.nsze // empty' "${file}")"
    levl="$(jq -r '.levl // empty' "${file}")"
    info="$(jq -r '.info // empty' "${file}")"
    stts="$(jq -r '.stts // empty' "${file}")"
    export note="$info"
    otranslations=""
    export name slng tlng autr cntt ctgy ilnk orig dtec dteu dtei
    export nwrd nsnt nimg naud nsze levl info stts otranslations
    IDMND_V2=1
    return 0
}

# Nombre display ("Italiano") a partir de código ("it"), vía slangs.
# Sourcea sets.cfg aquí mismo: los assoc declarados dentro de otra
# función serían locales a ella e invisibles desde aquí.
function v2_display_name() {
    local c="$1" d
    source "$DS/default/sets.cfg"
    for d in "${!slangs[@]}"; do
        if [ "${slangs[$d]}" = "$c" ]; then printf '%s' "$d"; return 0; fi
    done
    return 1
}

# Materializa un topic.idmnd v2 a líneas data legacy (trgt{}/srce{}/...)
# con el source elegido ($2 = código). srce{} queda 2º como exige colorize.
# Solo lee el JSON; no toca red ni el .idmnd.
function v2_materialize() {
    local json="$1" code="$2" out="$3"
    jq -r --arg c "$code" '
        .items | to_entries[] | .value as $v | ($v.trgt // .key) as $t
        | ($v.src[$c] // {text: "", wrds: ""}) as $s
        | "trgt{\($t)}srce{\($s.text)}exmp{\($v.exmp // "")}defn{\($v.defn // "")}note{\($v.note // "")}wrds{\($s.wrds // "")}grmr{\($v.grmr // "")}tags{\($v.tags // "")}mark{\($v.mark // "")}refr{\($v.refr // "")}imag{\($v.imag // "")}imgr{\($v.imgr // "")}link{\($v.link // "")}cdid{\($v.cdid // "")}type{\($v.type // "")}"' \
        "$json" >"$out" 2>/dev/null
}

check_index() {
    [ -z "$DM" ] && source /usr/share/idiomind/default/c.conf
    if grep -o -E 'ja|zh-cn|ru' <<< ${lgt} \
    >/dev/null 2>&1; then c=c; else c=w; fi
    source "$DS/ifs/cmns.sh"
    DC_tlt="$DM_tl/${2}/.conf"
    DM_tlt="$DM_tl/${2}"
    tpcdb="${DC_tlt}/tpc"
    tpc="${2}"; mkmn=0; fix=0
    c=0; s=0
    db_config=0
    db_reviews=0
    db_id=0
    [[ ${3} = 1 ]] && r=1 || r=0

    _check() {
        check_dir "${DM_tlt}" "${DC_tlt}" \
        "${DM_tlt}/images" "${DC_tlt}/practice"
        check_file "${DC_tlt}/practice/log1" "${DC_tlt}/practice/log2" \
        "${DC_tlt}/practice/log3" "${DC_tlt}/note.md"
        
        if ls "${DM_tlt}"/*.mp3 1> /dev/null 2>&1; then
            for mp3 in "${DM_tlt}"/*.mp3 ; do 
                [ ! -s "${mp3}" ] && rm "${mp3}"
            done
        fi
        if [ ! -e "${DC_tlt}/stts" ]; then
			echo "---- INDEX ERR1"
            echo 1 > "${DC_tlt}/stts"; export fix=1
        fi
        if [ ! -f "${DC_tlt}/data" ]; then
            export fix=1
            echo "---- INDEX ERR2"
        fi
        stts=$(sed -n 1p "${DC_tlt}/stts")
        if ! [[ ${stts} =~ $numer ]]; then
			stts=13
			echo "---- INDEX ERR3"
        fi

        if [ ${stts} = 13 ]; then
            if [ -e "${DC_tlt}/stts.bk" ]; then
                stts="$(< "${DC_tlt}/stts.bk")"
                cleanups "${DC_tlt}/stts.bk"
            else
                stts=1
            fi
            if ! [[ ${stts} =~ $numer ]] ; then
				stts=1
				
				echo "---- INDEX ERR11"
            fi
            echo ${stts} > "${DC_tlt}/stts"
            export mkmn=1; export fix=1
        fi
        # DB check
        if [ -z "$(file "${tpcdb}" |grep -o 'SQLite')" ]; then
			"$DS/ifs/mkdb.sh" tpc "${tpc}"; fix=1
		
			echo "---- INDEX ERR4"
		else
            cnt="$(sqlite3 "${tpcdb}" "SELECT Count(*) FROM reviews")"
            if [ ${cnt} != '1' ]; then
                db_reviews=1; echo -e "\n-- error: db_table_reviews"
            fi
            cnt="$(sqlite3 "${tpcdb}" "SELECT Count(*) FROM id")"
            if [ ${cnt} != '1' ]; then
                db_id=1; echo -e "\n-- error: db_table_id"
            fi
            cnt="$(sqlite3 "${tpcdb}" "SELECT Count(*) FROM config")"
            if [[ ${cnt} != '1' ]]; then
                db_config=1; echo -e "\n-- error: db_table_config"
            fi
            
        fi
        if [ ${stts} -gt 1 ]; then
            dater=$(tpc_db 1 reviews date1)
            if [ -z "$dater" ]; then
                d="$(date +%m/%d/%Y)"
                tpc_db 9 reviews date1 "${d}"
            fi
        fi

        if grep -o 'trgt{}srce{}' "${DC_tlt}/data"; then 
			fix=1
		
			echo "---- INDEX ERR5"
        fi

        learn="$(tpc_db 5 learning)"
        leart="$(tpc_db 5 learnt)"
        words="$(tpc_db 5 words)"
        sentences="$(tpc_db 5 sentences)"
        cnt0=$(grep -c '[^[:space:]]' < "${DC_tlt}/data")
        if [ -f "${DC_tlt}/index" ]; then
            index0=$(grep -c '[^[:space:]]' < "${DC_tlt}/index")
            index0=$((index0/3))
        else
            index0=0
        fi
        cnt1="$(grep -c '[^[:space:]]' <<< "$learn")"
        cnt2="$(grep -c '[^[:space:]]' <<< "$leart")"
        cnt3="$(grep -c '[^[:space:]]' <<< "$words")"
        cnt4="$(grep -c '[^[:space:]]' <<< "$sentences")"
        
        if [ $((cnt3+cnt4)) != ${cnt0} ]; then 
			export fix=1
			
			echo "---- INDEX ERR6"
        fi
        if [ $((cnt1+cnt2)) != ${cnt0} ]; then 
			export fix=1
			echo "---- INDEX ERR7"
        fi
        
        if [ ${index0} != ${cnt1} ]; then # TODO
			fix=1
			echo "---- INDEX ERR9"
        fi
        
        case "$stts" in
            3|4|7|8|9|10)
                if [ "${cnt0}" = 0 ]; then
                    stts=1
                    echo 1 > "${DC_tlt}/stts"
                    export stts
                fi
                mkmn=1
                ;;
        esac
        export stts
    }
    
    _restore() {
        if grep -o -E 'ja|zh-cn|ru' <<< ${lgt} \
        >/dev/null 2>&1; then c=c; else c=w; fi
        case "$stts" in
            2|3|4|7|8|9|10) s=1 ;;
            *) s=0 ;;
        esac
        
        data_count=$(grep -c '[^[:space:]]' < "${DC_tlt}/data" 2>/dev/null) || data_count=0
        
        cnt_db_data=0
        if [ -f "${tpcdb}" ]; then
            cnt_db_data=$(sqlite3 "${tpcdb}" "SELECT Count(*) FROM Data;" 2>/dev/null) || cnt_db_data=0
        fi
        echo "RESTORE: data file count = ${data_count}"
        echo "RESTORE: DB Data count = ${cnt_db_data}"
        
        data_rebuilt=0
        
        if [ "${cnt_db_data}" -gt "${data_count}" ] && [ "${cnt_db_data}" -gt 0 ]; then
            echo "RESTORE: using DB as recovery source"
            mkdir -p "$DT"
            sqlite3 "${tpcdb}" "SELECT * FROM Data;" 2>/dev/null > "$DT/data_raw"
            if [ -s "$DT/data_raw" ]; then
                > "${DC_tlt}/data"
                while IFS='|' read -r trgt srce exmp defn note wrds grmr tags mark refr imag link cdid type; do
                    [ -n "$trgt" ] && echo "trgt{${trgt}}srce{${srce}}exmp{${exmp}}defn{${defn}}note{${note}}wrds{${wrds}}grmr{${grmr}}tags{${tags}}mark{${mark}}refr{${refr}}imag{${imag}}link{${link}}cdid{${cdid}}type{${type}}"
                done < "$DT/data_raw" >> "${DC_tlt}/data"
                rm -f "$DT/data_raw"
                rebuilt_count=$(grep -c '[^[:space:]]' < "${DC_tlt}/data" 2>/dev/null) || rebuilt_count=0
                if [ "${rebuilt_count}" -gt "${data_count}" ]; then
                    data_rebuilt=1
                    echo "RESTORE: rebuilt data from DB"
                fi
            fi
        fi
        
        if [ "${data_rebuilt}" -eq 0 ]; then
            if [ "${cnt_db_data}" -eq 0 ]; then
                echo "RESTORE: DB Data unavailable"
            fi
            if [ -f "$DM/backup/${tpc}.bk" ]; then
                echo "RESTORE: attempting backup"
                backup_data=$(sed -n '/----- newest/,/----- oldest/p' \
                "$DM/backup/${tpc}.bk" \
                |grep -Pv '\----- newest' \
                |grep -Pv '\----- oldest' |head -n200)
                backup_count=$(echo "$backup_data" | grep -c '[^[:space:]]') || backup_count=0
                if [ "${backup_count}" -gt "${data_count}" ]; then
                    echo "$backup_data" > "${DC_tlt}/data"
                    data_rebuilt=1
                    echo "RESTORE: using backup as recovery source"
                fi
            fi
        fi
        
        if [ "${data_rebuilt}" -eq 1 ]; then
            rebuilt_final=$(grep -c '[^[:space:]]' < "${DC_tlt}/data" 2>/dev/null) || rebuilt_final=0
            echo "RESTORE: rebuilt data count = ${rebuilt_final}"
        fi
        
        if [ "${data_rebuilt}" -eq 0 ] && [ "${cnt_db_data}" -eq 0 ]; then
            echo "RESTORE: no complete recovery source available"
            export mkmn=0
            return 1
        fi
        
        sed -i "/trgt{}srce{}/d" "${DC_tlt}/data"
        
        echo "RESTORE: rebuilding derived tables"
        
        tpc_db 6 'sentences'; tpc_db 6 'words'
        tpc_db 6 'learning'; tpc_db 6 'learnt'
        tpc_db 6 'marks'
        echo -n "pragma foreign_keys=ON" |sqlite3 "${tpcdb}"
        datafile="${DC_tlt}/data"; datatmp="$DT/data"
        export s tpcdb datafile datatmp

		(
			set -euo pipefail

			: "${s:?Falta la variable de entorno 's'}"
			: "${datafile:?Falta la variable de entorno 'datafile'}"
			: "${datatmp:?Falta la variable de entorno 'datatmp'}"
			: "${tpcdb:?Falta la variable de entorno 'tpcdb'}"

			[[ -f "$datafile" ]] || {
				echo "No existe el archivo datafile: $datafile" >&2
				exit 1
			}

			[[ -f "$tpcdb" ]] || {
				echo "No existe la base tpcdb: $tpcdb" >&2
				exit 1
			}

			MAX_COUNT=200

			sql_escape() {
				printf '%s' "${1//\'/\'\'}"
			}

			extract_field() {
				local field="$1" name="$2"
				local after="${field#*${name}\{}"

				[[ "$after" != "$field" ]] || return 1

				printf '%s' "${after%%\}*}"
			}

			exec 3> "$datatmp"

			{
				printf 'BEGIN TRANSACTION;\n'

				count=1

				while IFS= read -r raw_line || [[ -n "$raw_line" ]]; do
					(( count <= MAX_COUNT )) || break

					# Equivalente a line.strip()
					mitem="$(printf '%s' "$raw_line" |
						sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

					[[ -z "$mitem" ]] && continue

					# Equivalente a:
					# item = mitem.replace('}', '}\n')
					mapfile -t fields < <(
						printf '%s' "$mitem" | sed 's/}/}\n/g'
					)

					# trgt = (fields[0].split('trgt{'))[1].split('}')[0]
					if ! trgt="$(extract_field "${fields[0]:-}" "trgt")"; then
						echo "Error: no se pudo extraer 'trgt' de fields[0] en el item: $mitem" >&2
						exit 1
					fi

					# try:
					#     typee = fields[13]...
					#     mark = fields[8]...
					if typee="$(extract_field "${fields[13]:-}" "type")" &&
					   mark="$(extract_field "${fields[8]:-}" "mark")"; then
						:
					else
						# except:
						#     typee = fields[24]...
						#     mark = fields[18]...
						if ! typee="$(extract_field "${fields[24]:-}" "type")" ||
						   ! mark="$(extract_field "${fields[18]:-}" "mark")"; then
							echo "Error: no se pudo extraer 'type'/'mark' en el item: $mitem" >&2
							exit 1
						fi
					fi

					trgt_e="$(sql_escape "$trgt")"

					if [[ "$typee" == "1" ]]; then
						printf "INSERT INTO words (list) VALUES ('%s');\n" "$trgt_e"
					else
						printf "INSERT INTO sentences (list) VALUES ('%s');\n" "$trgt_e"
					fi

					if [[ "$mark" == "TRUE" ]]; then
						printf "INSERT INTO marks (list) VALUES ('%s');\n" "$trgt_e"
					fi

					if [[ "$s" == "1" ]]; then
						printf "INSERT INTO learnt (list) VALUES ('%s');\n" "$trgt_e"
					else
						printf "INSERT INTO learning (list) VALUES ('%s');\n" "$trgt_e"
					fi

					printf '%s\n' "$mitem" >&3

					(( count++ ))
				done < "$datafile"

				printf 'COMMIT;\n'
			} | sqlite3 -bail "$tpcdb"

			exec 3>&-

			echo "Migración completada." >&2
		)

        mv -f "$DT/data" "${DC_tlt}/data"
        sed -i '/^$/d' "${DC_tlt}/data"
        export mkmn=1
    }

    _check

    if [ ${fix} = 1 ]; then

        > "$DT/ps_lk"
        if [[ ${r} = 0 ]]; then
            (sleep 1; notify-send -i idiomind "$(gettext "Index error")" \
            "$(gettext "Fixing...")" -t 3000) &
        fi
        _restore
    fi
    # db fixing
    if [ ${db_config} = 1 ]; then
        cfg_rows="$(sqlite3 "$tpcdb" "select count(*) from config;" 2>/dev/null)"
        case "$cfg_rows" in ''|*[!0-9]*) cfg_rows=0 ;; esac
        if [ "$cfg_rows" -gt 1 ]; then
            # Conserva la primera configuración válida y elimina duplicados.
            sqlite3 "$tpcdb" "delete from config where rowid not in (select min(rowid) from config);"
        elif [ "$cfg_rows" -eq 0 ]; then
            sqlite3 "${tpcdb}" "pragma busy_timeout=2000;\
            insert into config (words,sntcs,marks,learn,\
            diffi,rplay,audio,ntosd,loop,rword,acheck,repass) \
            values ('FALSE','FALSE','FALSE','FALSE','FALSE','FALSE',\
            'FALSE','FALSE','FALSE','FALSE','TRUE','0');"
        fi
    fi
    if [ ${db_reviews} = 1 ]; then
        firstrec="$(sqlite3 "${tpcdb}" "select * FROM reviews;" |sed -n 1p| tr '|' '\n')"
        tpc_db 6 reviews
        for i in {1..10}; do
            val="$(sed -n ${i}p <<< "${firstrec}")"
            if [ ${i} = '1' ]; then
                sqlite3 "${tpcdb}" "insert into reviews ("date$i") values ('"$val"');"
            else
                sqlite3 "${tpcdb}" "update reviews set "date$i"='"${val}"';"
            fi
        done
    fi
    if [ ${db_id} = 1 ]; then
        firstrec="$(sqlite3 "${tpcdb}" "select * FROM id;" |sed -n 1p| tr '|' '\n')"
        tpc_db 6 id
        local -a _idcols=(name slng tlng autr cntt ctgy ilnk orig dtec dteu \
            dtei nwrd nsnt nimg naud nsze levl stts)
        for i in {1..18}; do
            val="$(sed -n ${i}p <<< "${firstrec}")"
            col="${_idcols[$((i-1))]}"
            if [ ${col} = 'name' ]; then
                sqlite3 "${tpcdb}" "insert into id ("$col") values ('"$val"');"
            else
                sqlite3 "${tpcdb}" "update id set "$col"='"${val}"';"
            fi
        done
    fi
    # create topics index
    if [ ${mkmn} = 1 ] ;then
        "$DS/ifs/tls.sh" colorize 1; "$DS/mngr.sh" mkmn 0
    fi
    cleanups "$DT/ps_lk"
}

add_audio() {
    cd "$HOME"
    aud="$(yad --file --title="$(gettext "Add Audio")" \
    --text="\n  $(gettext "Browse to and select the audio file that you want to add...")\n\n" \
    --class=Idiomind --name=Idiomind \
    --file-filter="*.mp3" \
    --window-icon=$DS/images/logo.png --center --on-top \
    --width=620 --height=500 --borders=5 \
    --button="$(gettext "Cancel")":1 \
    --button="$(gettext "OK")":0 |cut -d "|" -f1)"
    ret=$?
    if [ $ret -eq 0 ]; then
        if [ -f "${aud}" ]; then 
            cp -f "${aud}" "${2}/audtm.mp3"
        fi
    fi
} >/dev/null 2>&1

_backup() {
    source /usr/share/idiomind/default/c.conf
    source "$DS/ifs/cmns.sh"
    dt=$(date +%F)
    check_dir "$HOME/.idiomind/backup"
    file="$HOME/.idiomind/backup/${2}.bk"
    
    if ! grep "${2}.bk" < <(cd ~ && cd "$HOME/.idiomind/backup"/; \
    find . -maxdepth 1 -name '*.bk' -mtime -2); then
        if [ -s "$DM_tl/${2}/.conf/data" ]; then
            if [ -e "${file}" ]; then
                dt2=$(grep '\----- newest' "${file}" |cut -d' ' -f3)
                old="$(sed -n '/----- newest/,/----- oldest/p' "${file}" \
                |grep -Pv '\----- newest' |grep -Pv '\----- oldest')"
            fi
            new="$(< "$DM_tl/${2}/.conf/data")"
            echo "----- newest $dt" > "${file}"
            echo "${new}" >> "${file}"
            echo "----- oldest $dt2" >> "${file}"
            echo "${old}" >> "${file}"
            echo "----- end" >> "${file}"
        fi
    fi 
} >/dev/null 2>&1

_restore_backup() {
    local tpc; tpc="$2"
    [ -z "$DM" ] && source /usr/share/idiomind/default/c.conf
    source "$DS/ifs/cmns.sh"
    file="$HOME/.idiomind/backup/${tpc}.bk"
    yad_kill "yad --editable --list"  "yad --notebook"
	"$DS/stop.sh" 5
    touch "$DT/act_restfile"; check_dir "${DM_tl}/${tpc}/.conf"
    if [[ ${3} = 1 ]]; then
        sed -n '/----- newest/,/----- oldest/p' "${file}" \
        |grep -Pv '\----- newest' |grep -Pv '\----- oldest' |head -n200 > \
        "${DM_tl}/${tpc}/.conf/data"
    elif [[ ${3} = 2 ]]; then
        sed -n '/----- oldest/,/----- end/p' "${file}" \
        |grep -Pv '\----- oldest' |grep -Pv '\----- end' |head -n200 > \
        "${DM_tl}/${tpc}/.conf/data"
    fi
    tpc_db 6 'learning'
    $DS/ifs/tls.sh check_index "${tpc}" 1
    
    stts="$(< "$DM_tl/${tpc}/.conf/stts")"
    if ! [[ ${stts} =~ $num ]]; then
        echo 13 > "$DM_tl/${tpc}/.conf/stts"; stts=13
    fi
    "$DS/ifs/tpc.sh" "${tpc}" ${stts} 0 &
    idiomind topic & exit
    
} >/dev/null 2>&1

fback() {
    xdg-open "https://idiomind.sourceforge.io/contact.html"
} >/dev/null 2>&1


_definition() {
	
    source /usr/share/idiomind/default/c.conf
	url="https://translate.google.com/?sl=$lgt&tl=$lgs&text=${2}&op=translate"
	xdg-open "$url"

} >/dev/null 2>&1

_translation() {

    source /usr/share/idiomind/default/c.conf
	url="https://translate.google.com/?sl=$lgt&tl=$lgs&text=${2}&op=translate"
	xdg-open "$url"

} >/dev/null 2>&1

_help() {
    xdg-open 'https://idiomind.sourceforge.io/help.html'
    
} >/dev/null 2>&1

check_updates() {
    source "$DS/ifs/cmns.sh"; internet
    source "$DS/default/sets.cfg"
    link='https://idiomind.sourceforge.io/doc/checkversion'
    nver=$(curl -s "$link" | tr -d '[:space:]')
    pkg='https://sourceforge.net/projects/idiomind/files/latest/download'
    d2=$(date +%Y%m%d); cdb ${cfgdb} 3 updt date ${d2}
    if [ ${#nver} -lt 9 ] && [ ${#_version} -lt 9 ] \
    && [ ${#nver} -ge 3 ] && [ ${#_version} -ge 3 ] \
    && [[ ${nver} != ${_version} ]] \
    && printf '%s\n' "$_version" "$nver" | sort -V -C; then
        msg_2 " <b>$(gettext "A new version of Idiomind available\!")</b>\t\n" \
        dialog-information "$(gettext "Download")" "$(gettext "Cancel")" "$(gettext "Information")"
        ret=$?
        if [ $ret -eq 0 ]; then xdg-open "$pkg"; fi
    else
        msg " $(gettext "No updates available.")\n" \
        dialog-information "$(gettext "Information")"
    fi
} >/dev/null 2>&1

a_check_updates() {
    echo -e "\n--- Checking for updates..."
    source "$DS/ifs/cmns.sh"
    source "$DS/default/sets.cfg"
    link='https://idiomind.sourceforge.io/doc/checkversion'
    nver=$(curl -s "$link" | tr -d '[:space:]')
    pkg='https://sourceforge.net/projects/idiomind/files/latest/download'
    d1=$(cdb ${cfgdb} 1 updt date)
    d2=$(date +%Y%m%d)
    ig=$(cdb ${cfgdb} 1 updt ignr)
    if [[ $((d2-d1)) -gt 30 ]]; then
        cdb ${cfgdb} 3 updt ignr FALSE & return
    fi
    if [[ $ig = TRUE ]]; then return; fi
    if [[ ${d1} != ${d2} ]]; then
        sleep 5; curl -v www.google.com 2>&1 | \
        grep -m1 "HTTP/1.1" >/dev/null 2>&1 || exit 1
        cdb ${cfgdb} 3 updt date ${d2}
        if [ ${#nver} -lt 9 ] && [ ${#_version} -lt 9 ] \
        && [ ${#nver} -ge 3 ] && [ ${#_version} -ge 3 ] \
        && [[ ${nver} != ${_version} ]] \
        && printf '%s\n' "$_version" "$nver" | sort -V -C; then
			sleep 50
            msg_2 " <b>$(gettext "A new version of Idiomind available\!")\t\n</b> $(gettext "Do you want to download it now?")\n" \
            dialog-information "$(gettext "Download")" "$(gettext "Cancel")" "$(gettext "New Version")" "$(gettext "Ignore")"
            ret=$?
            if [ $ret -eq 0 ]; then
                xdg-open "$pkg"
            elif [ $ret -eq 2 ]; then
                cdb ${cfgdb} 3 updt ignr TRUE
            fi
        fi
    fi
    return 0
} 

promp_topic_info() {
    [ -z "$DM" ] && source /usr/share/idiomind/default/c.conf
    source "$DS/ifs/cmns.sh"
    # Language mismatch is shown non-intrusively in the topic notebook.
    cleanups "${DC_tlt}/slng.inf"
    check_err "${DC_tlt}/note.inf"
    
} >/dev/null 2>&1

first_run() {
    source /usr/share/idiomind/default/c.conf
    NOTE3="$(gettext "To start adding notes, you need to have a Topic.\nCreate one using the \"New\" button.")"

    
    if [[ ${2} = topics ]]; then
        "$DS/chng.sh" "$NOTE3"; sleep 1
        source /usr/share/idiomind/default/c.conf
        if [ -n "$tpc" ]; then
            rm -f "$DC_s/topics_first_run"
            "$DS/add.sh" new_items &
        fi
    elif [[ "${2}" = 'TRUE' ]]; then
        echo "-- done"
        touch "$DC_s/topics_first_run" "$DC_s/recommended_scripts_first_run" "$DT/tasks_init"

    elif [[ "${2}" = 'FALSE' ]]; then
        echo "-- done"
        touch "$DC_s/topics_first_run" "$DC_s/Resources_first_run" "$DT/tasks_init"

    fi
    return
}

set_image() {
    source "$DS/ifs/cmns.sh"
    cd "$DT"; r=0
    source "$DS/ifs/extensions/add/add.sh"
    # Oracion (type 2): imagen propia del topic. Palabra (type 1): biblioteca
    # compartida con la variante indicada por "imag".
    if [ "$type" = "2" ]; then
        ifile="${DM_tlt}/images/${trgt,,}.jpg"; im=0
    else
        _w="${imgr:-${trgt,,}}"
        # imag vacio (topics heredados) -> variante 1
        case "$imag" in
            0) ifile="" ;;
            *) ifile="${DM_tls}/images/${_w}-${imag:-1}.jpg" ;;
        esac
        im=1
    fi
    if [ -e "$DT/$trgt.img" ]; then
        msg_4 "$(gettext "Attempting download image")..." \
        "face-worried" "$(gettext "OK")" "$(gettext "Stop")" \
        "$(gettext "Wait")" "$DT/$trgt.img"
        if [ $? -eq 1 ]; then rm -f "$DT/$trgt".img; else return 1 ; fi
    fi
    if [ -e "$ifile" ]; then
        btn2="--button=!edit-delete!$(gettext "Remove image"):2"
        image="--image=$ifile"
    else
        btn2="--button=!add!"$(gettext "Add an image by screen clipping")":0"
        image="--image=$DS/images/bar.png"
    fi
    export btn2 image
    dlg_form_3; ret=$?
    if [ $ret -eq 2 ]; then
        rm -f "$ifile"
        if [ ${im} = 1 ]; then
            mv -f "$img" "${DM_tlt}/images/${trgt,,}.jpg"
        else
            n=$(ls "${DM_tls}/images/${trgt,,}-"*.jpg |wc -l); n=$(($n+1))
            mv -f "$img" "${DM_tls}/images/${trgt,,}"-${n}.jpg
        fi
    elif [ $ret -eq 0 ]; then
        #GDK_BACKEND=x11 /usr/bin/import "$DT/temp.jpg"
        gnome-screenshot -a --file="$DT/temp.jpg"
        /usr/bin/convert "$DT/temp.jpg" -interlace Plane -thumbnail 405x275^ \
        -gravity center -extent 400x270 -quality 90% "$ifile"
        "$DS/ifs/tls.sh" set_image "${2}" "${trgt}" & exit
    fi
    cleanups "$DT/temp.jpg"
    exit
} >/dev/null 2>&1

function transl_batch() {
    source /usr/share/idiomind/default/c.conf
    sz=(660 470)
    source "$DS/ifs/cmns.sh"
    source "$DS/default/sets.cfg"
    if [ -e "$DT/transl_batch_lk" ]; then
        msg_4 "$(gettext "Please wait until the current process is finished.")" \
        "face-worried" "$(gettext "OK")" "$(gettext "Stop")" \
        "$(gettext "Wait")" "$DT/translation"
        ret=$?
        if [ $ret -eq 1 ]; then 
            cleanups "$DT/translation" \
            "$DT/transl_batch_lk" \
            "$DT/translate_to" "$DT/translation"
        else
            exit 1
        fi
    else
        > "$DT/transl_batch_lk"
    fi
    touch "${DC_tlt}/translations/active"
active_trans=$(sed -n 1p "${DC_tlt}/translations/active")
lns=$(wc -l < "${DC_tlt}/data")
if [ -z "$active_trans" ]; then active_trans="$slng"; fi

nNotes=$((cfg3+cfg4))
echo -e "yad --form --title=\"$(gettext "$tlng") / $active_trans\" \\
--class=Idiomind --name=Idiomind --window-icon=$DS/images/logo.png \\
--always-print-result --print-all \\
--width=${sz[0]} --height=${sz[1]} --borders=5 \\
--text=\"<b>$(gettext "Manual Translation")</b>\n<b>${nNotes}</b>  $(gettext "notes")\n\" \\
--on-top --scroll --center --borders=10 --separator='|\n' \\
--button=$(gettext \"Save\")!gtk-apply:0 \\
--button=$(gettext \"Cancel\"):1 \\" > "$DT/dlg"

	(echo "#"; n=1
	while read -r _item; do
    unset trgt srce; get_item "${_item}"

    trgt="$(tr -s '"' '*' <<< "${trgt}")"
    srce="$(tr -s '"' '*' <<< "${srce}")"
    trgt_disp="$(sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g' <<< "${trgt}")"

    echo -e "--field=\"<b>${trgt_disp}</b>\":lbl \"\" --field=\"\" \"$srce\" --field=\" \":lbl \"\" \\" >> "$DT/dlg"

    let n++
    echo $((100*n/lns-1))
	done < "${DC_tlt}/data") |progress "progress"
	echo -e "--field=\"\":LBL \"\n\n\n\" \\" >> "$DT/dlg"
	echo -e "--field=\"\":LBL \"\n\n\n\" \\" >> "$DT/dlg"
    sed -i 's/\*/\\\"/g' "$DT/dlg"
    
    dlg="$(< "$DT/dlg")"; eval "${dlg}" > "$DT/transl_batch_out"; ret="$?"
    
    if [ $ret = 0 ]; then
        cp -f "${DC_tlt}/data" "$DT/data"
        while read -r item_; do
            item="$(sed 's/}/}\n/g' <<< "${item_}")"
            trgt="$(grep -oP '(?<=trgt{).*(?=})' <<< "${item}")"
            srce="$(grep -oP '(?<=srce{).*(?=})' <<< "${item}")"
            edit_pos=$(grep -Fon -m 1 "trgt{${trgt}}" "${DC_tlt}/data" |sed -n 's/^\([0-9]*\)[:].*/\1/p')
            if ! [[ ${edit_pos} =~ ${numer} ]]; then
                edit_pos="$(awk 'match($0,v){print NR; exit}' v="trgt{${trgt}}" "${DC_tlt}/data")"
            fi
            if [ -n "${trgt}" ]; then
                srce_pos=$((edit_pos*3-1))
                srce_mod="$(sed -n ${srce_pos}p "$DT/transl_batch_out" |tr -d '|')"
                if [ "${srce}" != "${srce_mod}" ]; then
                    sed -i "${edit_pos}s|srce{$srce}|srce{${srce_mod^}}|g" "$DT/data"
                fi
            fi
        done < "${DC_tlt}/data"
    fi
    
    mv -f "$DT/data" "${DC_tlt}/data"
    cleanups "$DT/dlg" "$DT/transl_batch_out" \
    "$DT/transl_batch_lk"
} >/dev/null 2>&1

translate_to() {
    # Contrato nuevo (sin diálogos de idioma, sin backups, sin listas):
    #   origen = tlng del topic (id.tlng)  →  destino = slngcurrent.
    # Silencioso salvo progress bar. Al terminar: active=slngcurrent y
    # slng_err eliminado. Si falla, el estado anterior queda intacto
    # (el swap solo ocurre con la traducción completa y validada).
    source /usr/share/idiomind/default/c.conf
    source "$DS/ifs/cmns.sh"
    > "$DT/translate_to"
    source "$DS/default/sets.cfg"
    include "$DS/ifs/extensions/add"

    tto_fail() { # $1 = código
        prog_kill 2>/dev/null || true
        cleanups "$DT/words.trad_tmp" "$DT/index.trad_tmp" \
            "$DT/mix_words.trad_tmp" "$DT/index.trad" "$DT/words.trad" \
            "$DT/translate_to" "$DT/translation" "$DT/data.sql" \
            "$DT/prog.fifo"
        exit "$1"
    }

    # Progress bar con avance real X/N. UNA SOLA barra durante todo el proceso.
    # Protocolo yad: línea con número = porcentaje, línea "# ..." = texto.
    # Se alimenta por fifo para no bloquear el trabajo; el diálogo se cierra
    # por EOF (éxito) o kill (fallo/interrupción). Nunca quedan procesos ni
    # fds abiertos.
    _yadpid=""; _progon=""
    prog() { # $1 = %; $2 = texto opcional
        [ -n "${_progon:-}" ] || return 0
        { printf '%s\n' "$1"; [ -n "${2:-}" ] && printf '# %s\n' "$2"; } >&9 2>/dev/null || true
    }
    prog_end() { # cierre limpio al terminar (éxito): 100% + EOF + reap
        [ -n "${_progon:-}" ] || return 0
        printf '100\n' >&9 2>/dev/null || true
        exec 9>&- 2>/dev/null || true
        _progon=""
        if [ -n "${_yadpid:-}" ]; then
            wait "$_yadpid" 2>/dev/null || true
            _yadpid=""
        fi
        rm -f "$DT/prog.fifo"
    }
    prog_kill() { # cierre en fallo/interrupción: sin 100%, kill + reap
        [ -n "${_progon:-}" ] || return 0
        exec 9>&- 2>/dev/null || true
        _progon=""
        if [ -n "${_yadpid:-}" ]; then
            kill "$_yadpid" 2>/dev/null || true
            wait "$_yadpid" 2>/dev/null || true
            _yadpid=""
        fi
        rm -f "$DT/prog.fifo"
    }

    # 1. Idiomas automáticos desde el estado actual del runtime.
    topic_tlng="$(tpc_db 1 id tlng)"
    [ -n "$topic_tlng" ] || tto_fail 1
    lgt="${tlangs[$topic_tlng]:-}"
    [ -n "$lgt" ] || tto_fail 1
    tl="${slangs[$slng]:-}"
    [ -n "$tl" ] || tto_fail 1

    # Nada que hacer si ya está en el idioma del usuario y sin slng_err
    # (el flujo compatible normal no se ve afectado).
    active_cur="$(sed -n 1p "${DC_tlt}/translations/active" 2>/dev/null)"
    [ -z "$active_cur" ] && active_cur="$(tpc_db 1 id slng)"
    if [ "$active_cur" = "$slng" ] && [ ! -f "${DC_tlt}/slng_err" ]; then
        cleanups "$DT/translate_to"
        exit 0
    fi

            > "$DT/words.trad_tmp"; > "$DT/index.trad_tmp"; > "$DT/translation"
            del='~~'
            internet
            c1=0

            # Diálogo de progreso (solo si hay DISPLAY): lector en background,
            # escritor (fd 9) en este proceso. SIGPIPE ignorado para que un
            # lector caído nunca tumbe la traducción (los writes fallan en
            # silencio y el resultado sigue siendo correcto).
            rm -f "$DT/prog.fifo"
            if command -v yad >/dev/null 2>&1 && [ -n "${DISPLAY:-}" ] \
                && mkfifo "$DT/prog.fifo" 2>/dev/null; then
                yad --progress --auto-close --no-buttons --on-top \
                    --title="Idiomind" --text="$(gettext "Translating")" \
                    --window-icon=$DS/images/logo.png \
                    --width=350 --borders=18 <"$DT/prog.fifo" 2>/dev/null &
                _yadpid=$!
                if exec 9>"$DT/prog.fifo" 2>/dev/null; then
                    _progon=1
                    trap '' PIPE
                    trap 'tto_fail 130' INT TERM
                    prog 2 "$(gettext "Translating")"
                else
                    prog_kill
                fi
            fi

            pretrans() {
                while read -r item_; do
                    item="$(sed 's/}/}\n/g' <<< "${item_}")"
                    type="$(grep -oP '(?<=type{).*(?=})' <<< "${item}")"
                    trgt="$(grep -oP '(?<=trgt{).*(?=})' <<< "${item}")"
                    if [ -n "${trgt}" ]; then
                        echo "${trgt}" \
                        |tr -s '[:space:]' '\n' \
                        |sort -u \
                        |sed '/^$/d' \
                        |grep -Pv '^.$' |grep -Pv '^..$' \
                        |tr -d '*)(,;""":' |tr -s '&{}[]' ' ' \
                        |sed -e 's/,//;s/\?//;s/\¿//;s/;//g;s/\!//;s/\¡//g' \
                             -e 's/\]//;s/\[//;s/<[^>]*>//g' \
                             -e 's/\.//;s/  / /;s/ /\. /;s/ -//;s/- //;s/"//g' \
                        |tr -d '.' |sed 's/^ *//; s/ *$//; /^$/d' >> "$DT/words.trad_tmp"
                        echo "|" >> "$DT/words.trad_tmp"
                        echo "${trgt} ${del}" >> "$DT/index.trad_tmp"
                    fi
                done < "${DC_tlt}/data"

                sed -i ':a;N;$!ba;s/\n/\. /g' "$DT/words.trad_tmp"
                sed -i 's/|/|\n/g' "$DT/words.trad_tmp"
                sed -i 's/^..//' "$DT/words.trad_tmp"
                index_to_trad="$(< "$DT/index.trad_tmp")"
                words_to_trad="$(< "$DT/words.trad_tmp")"
                if ! translate "${index_to_trad}" "$lgt" "$tl" > "$DT/index.trad" \
                    || [ ! -s "$DT/index.trad" ]; then
                    return 1
                fi
                prog 35
                sleep 1
                if ! translate "${words_to_trad}" "$lgt" "$tl" > "$DT/words.trad" \
                    || [ ! -s "$DT/words.trad" ]; then
                    return 1
                fi
                prog 60
                sed -i ':a;N;$!ba;s/\n/ /g' "$DT/index.trad"
                sed -i "s/${del}n/\n/g" "$DT/index.trad"
                sed -i "s/${del}/\n/g" "$DT/index.trad"
                sed -i 's/^ *//; s/ *$//g' "$DT/index.trad"
                # The final delimiter can produce one empty translated line.
                sed -i '${/^[[:space:]]*$/d;}' "$DT/index.trad"
                sed -i ':a;N;$!ba;s/\n/ /g' "$DT/words.trad"
                sed -i 's/|n/\n/g' "$DT/words.trad"
                sed -i 's/|/\n/g' "$DT/words.trad"
                sed -i 's/^ *//; s/ *$//;s/\。/\. /g' "$DT/words.trad"
                paste -d '&' "$DT/words.trad_tmp" "$DT/words.trad" > "$DT/mix_words.trad_tmp"
            }

            ( notify-send -i info "$(gettext "Translating")" \
            "$(gettext "Please wait ...")" -t 8000 ) &

            # NOTA: se eliminó la segunda barra pulsante que se lanzaba aquí.
            # Dejaba un proceso yad huérfano (nunca se hacía wait/kill sobre
            # él) y sobrescribía _yadpid, rompiendo el cierre de la barra de
            # avance real. La barra lanzada arriba es suficiente y se cierra
            # sola con prog_end (éxito) o prog_kill (fallo/interrupción).

            if ! pretrans; then
                tto_fail 1
            fi

            c1=$(grep -c '[^[:space:]]' "$DT/index.trad_tmp")
            c2=$(wc -l < "$DT/index.trad")
            # A single fallback avoids repeating the whole batch unnecessarily.
            for del in '||'; do
                [[ ${c1} == ${c2} ]] && break
                > "$DT/words.trad_tmp"; > "$DT/index.trad_tmp"
                if ! pretrans; then
                    tto_fail 1
                fi
                c2=$(wc -l < "$DT/index.trad")
            done
            if [[ ${c1} != ${c2} ]]; then
                tto_fail 2
            fi
            if [ ! -s "$DT/index.trad" -o ! -s "$DT/words.trad" ]; then
                tto_fail 1
            fi

            mapfile -t trad_index < "$DT/index.trad"
            mapfile -t trad_mix < "$DT/mix_words.trad_tmp"

            # Actualización DB en el mismo bucle (una sola pasada).
            _sql() { printf '%s' "$1" | sed "s/'/''/g"; }
            printf 'BEGIN;\n' > "$DT/data.sql"
            n=0
            while read -r item_; do
                [ ! -f "$DT/translation" ] && break
                get_item "${item_}"
                srce="${trad_index[$n]}"; srce="${srce^}"
                tt="$(cut -d '&' -f1 <<< "${trad_mix[$n]}" \
                |sed 's/\. /\n/g' |sed 's/^ *//; s/ *$//g' |tr -d '|.')"
                st="$(cut -d '&' -f2 <<< "${trad_mix[$n]}" \
                |sed 's/\. /\n/g' |sed 's/^ *//; s/ *$//g' |tr -d '|.')"
                wrds=""
                while IFS= read -r t_line; do
                    IFS= read -r s_line <&3 || s_line=""
                    t_line="${t_line^}"
                    s_line="${s_line^}"
                    [[ -z "${t_line}" ]] && continue
                    [[ -n "${wrds}" ]] && wrds+="_"
                    wrds+="${t_line}_${s_line}"
                done <<< "${tt}" 3<<< "${st}"
                printf 'trgt{%s}srce{%s}exmp{%s}defn{%s}note{%s}wrds{%s}grmr{%s}tags{%s}mark{%s}refr{%s}imag{%s}link{%s}cdid{%s}type{%s}\n' \
                    "$trgt" "$srce" "$exmp" "$defn" "$note" "$wrds" "$grmr" \
                    "$tags" "$mark" "$refr" "$imag" "$link" "$cdid" "$type" \
                    >> "$DT/translation"
                printf "UPDATE Data SET srce='%s',wrds='%s' WHERE trgt='%s';\n" \
                    "$(_sql "$srce")" "$(_sql "$wrds")" "$(_sql "$trgt")" \
                    >> "$DT/data.sql"
            let n++
            # Avance real X/N durante el rebuild (60% -> 95%).
            if [ "$c1" -gt 0 ]; then
                prog $((60 + 35*n/c1)) "$n / $c1"
            fi
            done < "${DC_tlt}/data"
            printf 'COMMIT;\n' >> "$DT/data.sql"
            unset item type trgt srce exmp defn note grmr mark link tag cdid
            rm -f "$DT"/*.tmp "$DT"/*.trad "$DT"/*.trad_tmp 2>/dev/null

            # Commit sin backups: solo si la traducción está completa.
            # data esperado = líneas no vacías del data instalado.
            n_data="$(grep -c '[^[:space:]]' "${DC_tlt}/data")"
            n_new="$(grep -c '[^[:space:]]' "$DT/translation" 2>/dev/null)"
            if [ ! -s "$DT/translation" ] || [ "$n_data" != "$n_new" ]; then
                tto_fail 2
            fi
            mv -f "$DT/translation" "${DC_tlt}/data"
            sqlite3 "${DC_tlt}/tpc" < "$DT/data.sql" >/dev/null 2>&1 \
                || tto_fail 2
            rm -f "$DT/data.sql"
            mkdir -p "${DC_tlt}/translations"
            printf '%s\n' "$slng" > "${DC_tlt}/translations/active"
            rm -f "${DC_tlt}/slng_err"
            # Refresca índice/tooltip con el nuevo source.
            prog 97
            "$DS/ifs/tls.sh" colorize 1 >/dev/null 2>&1 || true
            prog_end
    cleanups "$DT/translate_to"
} >/dev/null 2>&1

update_addons() {
    > /usr/share/idiomind/addons/menu_list
    while read -r _set; do
        if [ -e "/usr/share/idiomind/addons/${_set}/icon.png" ]; then
            echo -e "/usr/share/idiomind/addons/${_set}/icon.png\n${_set}" >> \
            /usr/share/idiomind/addons/menu_list
        else echo -e "/usr/share/idiomind/images/thumb.png\n${_set}" >> \
            /usr/share/idiomind/addons/menu_list; fi
    done < <(cd "/usr/share/idiomind/addons/"; set -- */; printf "%s\n" "${@%/}")
    echo "addons updated"
}

stats_dlg() {
    source /usr/share/idiomind/default/c.conf
    source "$DS/ifs/stats.sh"
    stats
}

colorize() {
    source "$DS/ifs/cmns.sh"
    [ -r "$DS/practice/consolidation.sh" ] && source "$DS/practice/consolidation.sh"
    f_lock 1 "$DT/co_lk"
    cleanups "${DC_tlt}/index"
    touch "${DM_tlt}"
    [ -n "${DC_tlt:-}" ] && practice_schema_ensure "${DC_tlt}/tpc" 2>/dev/null || :
    [ -n "${DC_tlt:-}" ] && practice_evidence_ensure "${DC_tlt}/tpc" "${DC_tlt}/practice" 2>/dev/null || :
    marks="$(tpc_db 5 marks)"
    learning="$(tpc_db 5 learning)"
    chk=FALSE
    auto_chk=FALSE
    [ "${2:-0}" = "1" ] && auto_chk=TRUE
    data="${DC_tlt}/data"
    index="${DC_tlt}/index"
    log3="$(< "${DC_tlt}/practice"/log3)"
    log2="$(< "${DC_tlt}/practice"/log2)"
    log1="$(< "${DC_tlt}/practice"/log1)"
    export chk data learning index marks log1 log2 log3
    export _tpcdb="${DC_tlt}/tpc" _word_thr="$(practice_word_threshold)" _sent_thr="$(practice_sentence_sessions)" auto_chk
	(
		set -euo pipefail

		: "${chk:?Falta la variable de entorno 'chk'}"
		: "${data:?Falta la variable de entorno 'data'}"
		: "${learning:?Falta la variable de entorno 'learning'}"
		: "${index:?Falta la variable de entorno 'index'}"
		[[ -v marks ]] || marks=""
		[[ -v log1 ]] || log1=""
		[[ -v log2 ]] || log2=""
		[[ -v log3 ]] || log3=""

		[[ -f "$data" ]] || {
			echo "No existe el archivo data: $data" >&2
			exit 1
		}

		extract_field() {
			local field="$1" name="$2"
			local after="${field#*${name}\{}"

			[[ "$after" != "$field" ]] || return 1

			printf '%s' "${after%%\}*}"
		}

		mapfile -t learning_lines <<< "$learning"
		mapfile -t marks_lines <<< "$marks"

		in_array() {
			local needle="$1"
			shift

			local x
			for x in "$@"; do
				[[ "$x" == "$needle" ]] && return 0
			done

			return 1
		}

		log_member() {
			local haystack="$1"
			local needle="$2"

			grep -Fxq -- "$needle" <<< "$haystack"
		}

		declare -A ev_mod=() ev_e=() origin_map=() pending_map=()
		while IFS=$'\t' read -r _n _c _e; do
			[ -n "$_n" ] || continue
			ev_mod["$_n"]="$_c"
			ev_e["$_n"]="${_e:-0}"
		done < <(sqlite3 -separator $'\t' "$_tpcdb" "select note,count(distinct modality),coalesce(max(case when modality='e' then easy_sessions end),0) from Practice_evidence where active=1 and easy_sessions>0 and last_result='easy' group by note;" 2>/dev/null || :)
		while IFS=$'\t' read -r _n _o; do
			[ -n "$_n" ] && origin_map["$_n"]="${_o:-manual}"
		done < <(sqlite3 -separator $'\t' "$_tpcdb" "select note,origin from Learned_origin;" 2>/dev/null || :)
		while IFS=$'\t' read -r _n _o; do
			[ -n "$_n" ] && pending_map["$_n"]="${_o:-manual}"
		done < <(sqlite3 -separator $'\t' "$_tpcdb" "select note,origin from Learned_pending;" 2>/dev/null || :)

		: > "$index"

		while IFS= read -r raw_line || [[ -n "$raw_line" ]]; do

			mitem="$(printf '%s' "$raw_line" |
				sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"

			[[ -z "$mitem" ]] && continue

			mapfile -t fields < <(
				printf '%s' "$mitem" | sed 's/}/}\n/g'
			)

			if ! item="$(extract_field "${fields[0]:-}" "trgt")"; then
				echo "Error: no se pudo extraer 'trgt' de fields[0] en el item: $mitem" >&2
				exit 1
			fi

			if ! in_array "$item" "${learning_lines[@]}"; then
				continue
			fi

			if ! srce="$(extract_field "${fields[1]:-}" "srce")"; then
				echo "Error: no se pudo extraer 'srce' de fields[1] en el item: $mitem" >&2
				exit 1
			fi

			# Idioma solicitado no disponible (slng_err): no mostrar
			# una fuente incorrecta en el tooltip; la lista sigue con trgt.
			# Se usa el dir de $index (exportado al subshell) en vez de
			# $DC_tlt, que no siempre está exportado aquí.
			_idx_dir="$(dirname "$index")"
			if [ -f "$_idx_dir/slng_err" ]; then
				srce=""
			fi

			if in_array "$item" "${marks_lines[@]}"; then
				i="<b><big>${item}</big></b>"
			else
				i="$item"
			fi

			item_type="$(sed -n 's/.*type{\([^}]*\)}.*/\1/p' <<< "$mitem")"
			eligible=false
			if [ "$item_type" = "2" ]; then
				if [ "${ev_e[$item]:-0}" -ge "$_sent_thr" ]; then eligible=true; fi
			else
				if [ "${ev_mod[$item]:-0}" -ge "$_word_thr" ]; then eligible=true; fi
			fi

			manual_flag=false
			[ "${pending_map[$item]:-}" = "manual" ] && manual_flag=true
			[ "${origin_map[$item]:-}" = "manual" ] && manual_flag=true

			if log_member "$log3" "$item"; then
				item_chk=FALSE
				[ "$manual_flag" = true ] && item_chk=TRUE
				printf "<span color='#AE3259'>%s</span>\n%s\n%s\n" \
					"$i" "$item_chk" "$srce" >> "$index"

			elif log_member "$log2" "$item"; then
				item_chk=FALSE
				[ "$manual_flag" = true ] && item_chk=TRUE
				printf "<span color='#C15F27'>%s</span>\n%s\n%s\n" \
					"$i" "$item_chk" "$srce" >> "$index"

			elif log_member "$log1" "$item"; then
				item_chk=FALSE
				if [ "$manual_flag" = true ]; then
					item_chk=TRUE
				elif [ "$auto_chk" = TRUE ] && [ "$eligible" = true ]; then
					item_chk=TRUE
					if [ -z "${origin_map[$item]:-}" ] && [ -z "${pending_map[$item]:-}" ]; then
						if ! practice_pending_set "$_tpcdb" "$item" auto >/dev/null 2>&1; then
						    item_chk=FALSE
						fi
					fi
				fi
				if [ "$eligible" = true ]; then
					printf "<span color='#4C8C12'>%s</span>\n%s\n%s\n" \
						"$i" "$item_chk" "$srce" >> "$index"
				else
					printf "%s\n%s\n%s\n" \
						"$i" "$item_chk" "$srce" >> "$index"
				fi

			else
				item_chk=FALSE
				[ "$manual_flag" = true ] && item_chk=TRUE
				printf "%s\n%s\n%s\n" \
					"$i" "$item_chk" "$srce" >> "$index"
			fi

		done < "$data"

		echo "Index generado." >&2
	)
    f_lock 3 "$DT/co_lk"

} >/dev/null 2>&1

itray() {
    source /usr/share/idiomind/default/c.conf
    [ ! -e "$HOME/.config/idiomind/tpc" ] && \
    touch "$HOME/.config/idiomind/tpc"
    source "$DS/default/sets.cfg"
    export lbl1="$(gettext "Add")"
    export lbl2="$(gettext "Play")"
    export lbl3="$(gettext "Stop playback")"
    export lbl4="$(gettext "Next")"
    export lbl5="$(gettext "Index")"
    export lbl9="$(gettext "Tasks")"
    export lbl10="$(gettext "Settings")"
    export lbl8="$(gettext "Quit")"
    export dirt="$DT/"
    export lgt=${tlangs[$tlng]}
	cd $DS/gui/
	./tray.sh
}


# Muestra el menú de tareas. Es la única implementación del menú y se
# reutiliza desde el System Tray y desde el panel.
#   $1 = tray  -> junto al puntero (comportamiento original del System Tray).
#   $1 = panel -> junto al icono Task del panel, usando la posición del
#                 puntero en el momento de la pulsación, clampeada a pantalla.
show_tasks_menu() {
    local mode="${1:-tray}"
    local tasks_file="${DT}/tasks"
    [ -r "$tasks_file" ] || return 0

    local lbl9="${lbl9:-$(gettext "Tasks" 2>/dev/null)}"
    [ -n "$lbl9" ] || lbl9="Tasks"

    local pos=()
    if [ "$mode" = "panel" ] && command -v xdotool >/dev/null 2>&1; then
        local sw sh mx my mw=380 mh=320
        read -r sw sh <<< "$(xdotool getdisplaygeometry 2>/dev/null | tr 'x' ' ')"
        eval "$(xdotool getmouselocation --shell 2>/dev/null)"
        mx="${X:-0}"; my="${Y:-0}"
        [ "$mx" -lt 0 ] && mx=0
        [ "$my" -lt 0 ] && my=0
        if [ -n "$sw" ] && [ $((mx + mw)) -gt "$sw" ]; then mx=$((sw - mw)); fi
        if [ -n "$sh" ] && [ $((my + mh)) -gt "$sh" ]; then my=$((sh - mh)); fi
        [ "$mx" -lt 0 ] && mx=0
        [ "$my" -lt 0 ] && my=0
        pos=(--posx="$mx" --posy="$my")
    else
        pos=(--mouse)
    fi

    local sel
    sel=$(grep -v '^$' "$tasks_file" | GDK_BACKEND=x11 yad --list --no-headers \
            --undecorated "${pos[@]}" --close-on-unfocus --no-buttons \
            --width=380 --height=320 --title="$lbl9" \
            --column="$lbl9" --separator= 2>/dev/null)
    sel=${sel%|}
    [ -n "$sel" ] && "$DS/ifs/tasks.sh" "$sel" >/dev/null 2>&1 &
}


about() {
    # Wrapper compat (Paso 1): implementación canónica en gui/common.sh.
    if ! declare -F gui_about >/dev/null 2>&1; then
        if [ -n "${DS:-}" ] && [ -r "$DS/gui/common.sh" ]; then
            # shellcheck source=/dev/null
            source "$DS/gui/common.sh"
        fi
    fi
    gui_about "$@"
} >/dev/null 2>&1


clipw() {
    if [ -f $DT/tpe ]; then 
        tpe="$(sed -n 1p $DT/tpe |sed -e 's/^ *//' -e 's/ *$//')"
    fi
    if [ -n "${tpe}" ]; then
        info="
$(gettext "Notes will be added to:")
\"$tpe\"
"

    else
        info=""
    fi
    if [[ ! -e $DT/clipw  ]]; then
        "$DS/ifs/clipw.sh" &
        sleep 1
        notify-send -i idiomind "$(gettext "Clipboard watcher active for 5 minutes")" "$info" -t 8000
    else 
        "$DS/ifs/clipw.sh" 1
    fi
    
} >/dev/null 2>&1


case "$1" in
    backup)
    _backup "$@" ;;
    restore)
    _restore_backup "$@" ;;
    check_index)
    check_index "$@" ;;
    add_audio)
    add_audio "$@" ;;
    help)
    _help ;;
    check_updates)
    check_updates ;;
    a_check_updates)
    a_check_updates ;;
    promp_topic_info)
    promp_topic_info "$@" ;;
    set_image)
    set_image "$@" ;;
    first-run|first_run)
    first_run "$@" ;;
    fback)
    fback ;;
    find_def)
    _definition "$@" ;;
    find_trad)
    _translation "$@" ;;
    update-addons)
    update_addons ;;
    _stats)
    stats_dlg ;;
    colorize)
    colorize "$@" ;;
    transl_batch)
    transl_batch ;;
    translate)
    translate_to ;;
    itray)
    itray ;;
    show-tasks-menu)
    show_tasks_menu "$2" ;;
    about)
    about ;;
    clipw)
    clipw "$@" ;;
esac
