#!/bin/bash
# -*- ENCODING: UTF-8 -*-

# Interfaz de presentación fullscreen (YAD) para el motor Play.
if [ -r "${DS:-}/gui/play_present.sh" ]; then
    # shellcheck source=/dev/null
    source "$DS/gui/play_present.sh"
fi

# La aparicion diferida de SOURCE de las palabras se cancela al terminar o
# al detener este proceso para no dejar temporizadores huerfanos.
_present_source_cleanup() {
    declare -F play_present_cancel_staged >/dev/null 2>&1 && play_present_cancel_staged
}
if declare -F play_present_cancel_staged >/dev/null 2>&1; then
    trap '_present_source_cleanup' EXIT
    trap '_present_source_cleanup; exit 143' HUP INT TERM
fi

if [[ ${1} = 0 ]]; then

    if [ $stts = 1 ] || [ $stts = 2 ] || [ $stts = 5 ] || [ $stts = 6 ]; then
        W=$(tpc_db 1 config words)
        S=$(tpc_db 1 config sntcs)
        M=$(tpc_db 1 config marks)
        L=$(tpc_db 1 config learn)
        D=$(tpc_db 1 config diffi)
        sents="$(tpc_db 5 sentences)"
		words="$(tpc_db 5 words)"
		marks="$(tpc_db 5 marks)"
		learn="$(tpc_db 5 learning)"
		leart="$(tpc_db 5 learnt)"
    fi
    
    _stop=0
	
    _play() {
        v=""
        # Cualquier avance invalida la traduccion diferida del elemento anterior.
        declare -F play_present_cancel_staged >/dev/null 2>&1 && play_present_cancel_staged
        if [[ ${stnrd} = 1 ]]; then
            a=$(tpc_db 1 config audio)
            [ "${a}" = TRUE ] || a=FALSE
            n=$(tpc_db 1 config ntosd)
            [ "${n}" = TRUE ] || n=FALSE
            v=$(tpc_db 1 config vismode ""); [ -z "${v}" ] && v=Presentation
            l=$(tpc_db 1 config loop); ! [[ ${l} =~ $numer ]] && l=0
            # Intervalo entre notas acotado a [4,10] (rango del selector).
            if [ ${l} -lt 4 ]; then l=4; fi
            if [ ${l} -gt 10 ]; then l=10; fi
            rw=$(tpc_db 1 config rword); ! [[ ${rw} =~ $numer ]] && rw=0
            [ ! -f "$DT"/playlck ] && echo 0 > "$DT"/playlck

            
            if ! grep 'TRUE' <<< "$W$S$M$L$D">/dev/null 2>&1; then
				"$DS"/stop.sh 2  & exit 1
            fi
            
            # Una traduccion pendiente del elemento anterior no debe aparecer
            # sobre este (incluye parada y cambio de elemento).
            declare -F play_present_cancel_staged >/dev/null 2>&1 && play_present_cancel_staged

            case "${v}" in
                Presentation)
                    if declare -F play_present_update_staged >/dev/null 2>&1 && [ "${type:-}" = 1 ]; then
                        # Palabra: TARGET inmediato y SOURCE a los 1,5 s.
                        # El bloque de audio siguiente no se altera ni se espera.
                        play_present_update_staged "${trgt}" "${srce}" "${icon:-}" "${grmr:-}"
                    else
                        # Oracion: TARGET y SOURCE simultaneos.
                        declare -F play_present_update >/dev/null 2>&1 && play_present_update "${trgt}" "${srce}" "${icon:-}" "" "${grmr:-}"
                    fi ;;
                osd)     notify-send -i "${icon}" "${trgt}" "${srce}" -t $((4000+${pause_osd}000)) & ;;
                none)    ;;
            esac
            
            if [ ${a} = TRUE ]; then
				sleep 0.2; sle=0.1; spn=1
                [ ${type} = 1 -a ${rw} = 1 ] && spn=${word_rep}
                [ ${type} = 2 -a ${rw} = 2 ] && spn=${sentence_rep} && sle=1
                ( while [ ${ritem} -lt ${spn} ]; do
                    "$DS"/play.sh play_file "${file}" "${trgt}"
                    [ ${ritem} = 0 ] && sleep ${sle}
                    [ ${ritem} = 1 ] && sleep 2
                    [ ${ritem} = 2 ] && sleep 2
                    let ritem++
                done )
            fi

        else
            echo -e "${trgt}" > "$DT/playlck"
            notify-send -i "${icon}" "${trgt}" "${srce}" -t $((4000+${pause_osd}000)) &
            "$DS/play.sh" play_file "${file}" "${trgt}"
        fi
        
        if [[ ${n} = TRUE ]] && [[ ${l} -lt ${pause_osd} ]]; then l=${pause_osd}; fi
        [[ ${stnrd} = 1 ]] && sleep ${l}
    }
    export -f _play

    getitem() {
        if [ ${f} -gt 5 -o ! -d "${DC_tlt}" ]; then
            msg "$(gettext "An error has occurred. Playback stopped")" dialog-information &
            "$DS"/stop.sh 2
        fi
        if [ -n "${item}" ]; then
            unset file icon
            _item="$(grep -F -m 1 "trgt{${item}}" "${DC_tlt}/data" |sed 's/}/}\n/g')"
            type="$(grep -oP '(?<=type{).*(?=})' <<<"${_item}")"
            export trgt="$(grep -oP '(?<=trgt{).*(?=})' <<<"${_item}")"
            srce="$(grep -oP '(?<=srce{).*(?=})' <<<"${_item}")"
            grmr="$(grep -oP '(?<=grmr{).*(?=})' <<<"${_item}")"
            id="$(grep -oP '(?<=cdid{).*(?=})' <<<"${_item}")"
            # Imagen de la nota.
            #  - Oracion (type 2): imagen propia del topic (topic/images/).
            #  - Palabra (type 1): biblioteca compartida share/images/ con la
            #    variante indicada por el campo "imag" (<palabra>-<imag>.jpg).
            if [ "$type" = "2" ]; then
                [ -e "${DM_tlt}/images/${trgt,,}.jpg" ] && \
                    icon="${DM_tlt}/images/${trgt,,}.jpg"
            else
                _imgr="$(grep -oP '(?<=imgr\{).*(?=\})' <<< "${_item}")"
                _imag="$(grep -oP '(?<=imag\{).*(?=\})' <<< "${_item}")"
                case "$_imag" in
                    0) ;;
                    *)
                        # imag vacio (topics heredados) -> variante 1
                        _w="${_imgr:-${trgt,,}}"
                        _idx="${_imag:-1}"
                        [ -e "${DM_tls}/images/${_w}-${_idx}.jpg" ] && \
                            icon="${DM_tls}/images/${_w}-${_idx}.jpg"
                        ;;
                esac
            fi
            [ -e "${DM_tlt}/$id.mp3" ] && file="${DM_tlt}/$id.mp3" || file="${DM_tls}/audio/${trgt,,}.mp3"
            stnrd=1
        else
            let f++
        fi
    }
    
    if [ ! -f "$DT/play2lck" ]; then
        if [[ ${W} = TRUE ]] && [[ ${S} = TRUE ]]; then
            echo -e "${tpc}" > "$DT/playlck"
            while read -r item; do _stop=1; getitem; _play
            done <<< "$learn"
        fi
        if [[ ${W} = TRUE ]] && [[ ${S} = FALSE ]]; then
            echo -e "${tpc}" > "$DT/playlck"
            while read -r item; do _stop=1; getitem; _play
            done < <(grep -Fxv "${sents}" <<< "${learn}")
        fi
        if [[ ${W} = FALSE ]] && [[ ${S} = TRUE ]]; then
            echo -e "${tpc}" > "$DT/playlck"
            while read -r item; do _stop=1; getitem; _play
            done < <(grep -Fxv "${words}" <<< "${learn}")
        fi
        if [[ ${M} = TRUE ]]; then
            echo -e "${tpc}" > "$DT/playlck"
            while read -r item; do _stop=1; getitem; _play
            done <<< "${marks}"
        fi
        if [[ ${L} = TRUE ]]; then
            echo -e "${tpc}" > "$DT/playlck"
            while read -r item; do _stop=1; getitem; _play
            done < <(grep -Fxvf "${DC_tlt}/practice/log3" \
            "${DC_tlt}/practice/log2" |uniq)
        fi
        if [[ ${D} = TRUE ]]; then
            echo -e "${tpc}" > "$DT/playlck"
            while read -r item; do _stop=1; getitem; _play
            done < <(uniq "${DC_tlt}/practice/log3")
        fi
    fi
    if [ $stts -gt 10 ]; then
		include "$DS/ifs/extensions/change"
		#echo ${_stop} > $DT/playlck
    fi

elif [[ ${1} != 0 ]]; then
    source /usr/share/idiomind/default/c.conf
    sz=(510 560)
    if [ -z "${tlng}" -o -z "${slng}" ]; then
        source "$DS/ifs/cmns.sh"
        if [ ! -d "$DT" ]; then mkdir "$DT"; fi
            msg "$(gettext "Please check the language settings in the preferences dialog.")
$(gettext "If necessary, close the program from the panel icon and start it again.")\n" \
        dialog-warning "$(gettext "Language settings")"
        exit 1
    fi
	
    if [ -e "$DT/mn_lk" ]; then
        source "$DS/ifs/cmns.sh"
        msg "$(gettext "Please wait until the current process is finished")...\n" dialog-information
        (sleep 50; cleanups "$DT/mn_lk") & exit 1
    fi
	
    remove_d() {
        source "$DS/ifs/cmns.sh"
        ins="$(cd ~ && cd "/usr/share/idiomind/addons/"; set -- */; printf "%s\n" "${@%/}")"
        old="$(cat "$DC_a/menu_list")"
        while read -r _rm; do
            if [ -n "${_rm}" ]; then
                [[ "$(sed -n 1p "$DC_s/tpc")" = "${_rm}" ]] && > "$DC_s/tpc"
                if [ -d "$DM_tl/${_rm}" ]; then
                    ( echo "# $(gettext "Removing") ${_rm}"; sleep 1
                    rm -fr "$DM_tl/${_rm}"
                    "$DS/mngr.sh" mkmn 0 ) | \
                    progress 'progress'
                fi
            fi
        done < <(grep -Fvx "${ins}" <<< "${old}")
        echo "${ins}" > "$DC_a/menu_list"
    }
    
    if [ ! -e "$DC_a/menu_list" ]; then
        ins="$(cd ~ && cd "/usr/share/idiomind/addons/"; set -- */; printf "%s\n" "${@%/}")"
        echo "${ins}" > "$DC_a/menu_list"
    fi
    
    [ ! -e "$DM_tl/.share/index" ] && > "$DM_tl/.share/index"
	
    if [[ -n "$1" ]]; then
    var1="--text=$1\n"
    var2="--image=dialog-information"; else
    var1="--center"
    var2="--text-align=right"; fi
    
    chk_list_addons1=$(wc -l < "$DS_a/menu_list")
    chk_list_addons2=$(($(wc -l < "$DC_a/menu_list")*2))
    if [[ ${chk_list_addons1} != ${chk_list_addons2} ]]; then remove_d; fi
    
    chk_list_topics1=$(wc -l < "$DM_tl/.share/index" |sed '/^$/d')
    if [[ $((chk_list_topics1%2)) != 0 ]]; then "$DS/mngr.sh" mkmn 0; fi
	
    if [ -e "$DC_s/topics_first_run" -a -z "${1}" ]; then exit 1; fi
	
    tpc=$(cat "$DM_tl/.share/index" | \
    yad --list --title="$(gettext "My topics")" "${var1}" \
    --name=Idiomind --class=Idiomind \
    --always-print-result --print-column=2 --separator="" \
    --window-icon=$DS/images/logo.png \
    --text-align=left $var2 --image-on-top \
    --no-headers --ellipsize=END --expand-column=2 \
    --search-column=2 --regex-search --center \
    --width=${sz[0]} --height=${sz[1]} --borders=5 \
    --column=img:IMG \
    --column=File:TEXT \
    --button=""!preferences-system:2 \
    --button="$(gettext "Stats")":"'$DS/ifs/tls.sh' _stats" \
    --button="$(gettext "New")"!document-new:3 \
    --button="$(gettext "Apply")":2)
    ret=$?
	
    if [ $ret -eq 3 ]; then
            "$DS/add.sh" new-topic
    elif [ $ret -eq 2 ]; then
			$DS/cnfg.sh
    elif [ -n "${tpc}" ]; then
        mode="$(< "$DM_tl/${tpc}/.conf/stts")"
        numer='^[0-9]+$'
        ! [[ ${mode} =~ $numer ]] && echo 13 > \
        "$DM_tl/${tpc}/.conf/stts" && mode=13
        if ((mode>=0 && mode<=20)); then
            if [ $ret -eq 2 ]; then
                "$DS/ifs/tpc.sh" "${tpc}" ${mode} 1 &
            elif [ $ret -eq 0 ]; then
                "$DS/ifs/tpc.sh" "${tpc}" ${mode} &
            fi
        fi
    fi
    exit
fi
