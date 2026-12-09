#!/bin/bash
# -*- ENCODING: UTF-8 -*-
#
# topic_state.sh — transiciones de estado de aprendizaje a nivel de topic.
#
# Responsabilidad:
#   - mark_to_learn_topic: reabrir el ciclo de aprendizaje o consolidar el
#     topic como mastered cuando ya tiene 9 revisiones.
#   - mark_as_learned_topic: registrar una revisión y avanzar/cerrar el ciclo.
#   - mark_as_learned_topic_ok: variante usada por update_lists.sh; fija el
#     contexto desde el argumento y registra origen automático.
#
# Funciones públicas:
#   mark_to_learn_topic ($1=mark_to_learn, $2=topic, $3=ui-flag)
#   mark_as_learned_topic ($1=mark_as_learned, $2=topic, $3=ui-flag)
#   mark_as_learned_topic_ok ($1=mark_as_learned_ok, $2=topic)
#
# Dependencias:
#   - contexto: DS, DT, DM_tlt, DC_tlt, tpcdb, shrdb, tpc, numer;
#   - ifs/cmns.sh: msg, tpc_db, calculate_review, rebuild_learning_lists;
#   - practice/consolidation.sh: practice_schema_ensure y tablas de evidencia;
#   - mngr.sh mkmn, ifs/tls.sh colorize, idiomind tasks, yad_kill.
#
# Efectos persistentes: stts, reviews, config.repass, learning/learnt,
# Learned_origin/Learned_pending, Practice_evidence, data/note y T1–T10.
#
# Este archivo solo define funciones y se carga con source desde mngr.sh.

mark_to_learn_topic() {
	
    [ ! -s "${DC_tlt}/data" ] && exit 1
    if [[ "${3}" != 0 ]]; then
        if [ "${tpc}" != "${2}" ]; then
            msg "$(gettext "Sorry, this topic is currently not active.")\n " \
            dialog-information "$(gettext "Information")" & exit
        fi
    fi
    
    export lns=$(cat "${DC_tlt}/data" |wc -l)
    stts=$(sed -n 1p "${DC_tlt}/stts")
    ! [[ ${stts} =~ ${numer} ]] && stts=1
	count_date_reviews="$(tpc_db 5 reviews |grep -c '[^[:space:]]')"
	
    calculate_review "${tpc}"

    local _rebuild_mode="force-learning"
    if [[ $count_date_reviews -ge 9 ]]; then
        # Un topic que ya alcanzó el criterio de dominio no se reabre.
        # Se consolida en stts=2 y todas las notas quedan en learnt.
        echo 2 > "${DC_tlt}/stts"
        _rebuild_mode="force-learned"
    elif [ $((stts%2)) = 0 ]; then
        echo 6 > "${DC_tlt}/stts"
    else
        echo 5 > "${DC_tlt}/stts"
    fi
    
    if [[ ${3} = 1 ]]; then
        yad_kill "yad --form " "yad --multi-progress " \
        "yad --editable --list" "yad --text-info " "yad --notebook "
    fi
    
    tpc_db 9 config repass ${count_date_reviews}
    export data="${DC_tlt}/data" tpcdb

    if [ -r "${DS:-}/practice/consolidation.sh" ]; then
        source "${DS:-}/practice/consolidation.sh"
        practice_schema_ensure "$tpcdb" >/dev/null 2>&1 || :
        sqlite3 "$tpcdb" "pragma busy_timeout=500;
        delete from Learned_origin;
        delete from Learned_pending;
        update Practice_evidence set active=0;" >/dev/null 2>&1 || :
    fi

    if ! rebuild_learning_lists "$DC_tlt/data" "$tpcdb" "TRUE" "$_rebuild_mode"; then
        printf 'rebuild_learning_lists: %s: %s\n' "${REBUILD_LEARNING_RESULT:-error}" "${REBUILD_LEARNING_MESSAGE:-}" >&2
    fi

    if [ -e "${DC_tlt}/lk" ]; then rm "${DC_tlt}/lk"; fi
    touch "${DM_tlt}"
    ( sleep 1; mv -f "${DC_tlt}/note.bk" "${DC_tlt}/note" ) &
    "$DS/ifs/tls.sh" colorize 1
    "$DS/mngr.sh" mkmn 1 &
    
    for n in {1..10}; do
        sqlite3 ${shrdb} "delete from T${n} where list=\"${tpc}\";"
    done
    idiomind tasks
}

mark_as_learned_topic() {
	
    if [[ "${3}" != 0 ]]; then
        if [ "${tpc}" != "${2}" ]; then
			msg "$(gettext "Sorry, this topic is currently not active.")\n " \
			dialog-information "$(gettext "Information")" & exit
		fi
    fi
    
    [ ! -s "${DC_tlt}/data" ] && exit 1
    stts=$(sed -n 1p "${DC_tlt}/stts")
    ! [[ ${stts} =~ ${numer} ]] && stts=1

    if [ $stts = 1 ] || [ $stts = 5 ] || [ $stts = 6 ]; then

        calculate_review "${tpc}"
        date_current=$(date +%m/%d/%Y)
        count_date_reviews="$(tpc_db 5 reviews |grep -c '[^[:space:]]')"
        ! [[ ${count_date_reviews} =~ ${numer} ]] && count_date_reviews=0


        if [ ${count_date_reviews} -gt 0 ]; then
           
            if [ ${count_date_reviews} -eq 3 ] && [ $((stts%2)) = 1 ]; then # cambiar de fresh to familiar tpc
                stts=$((stts+1))
            fi

			if [ ${count_date_reviews} -gt 8 ]; then
				tpc_db 9 reviews date9 ${date_current}
				echo 2 > "${DC_tlt}/stts"
				mast=FALSE
			else
				mast=FALSE
				count_date_reviews=$((count_date_reviews+1))
				tpc_db 9 reviews date${count_date_reviews} ${date_current}
				
				if [[ $((stts%2)) = 0 ]]; then
					echo 4 > "${DC_tlt}/stts"
				else
					echo 3 > "${DC_tlt}/stts"
				fi
			fi
        else
            tpc_db 9 reviews date1 ${date_current}
            echo 3 > "${DC_tlt}/stts"
        fi
        
        if [ -d "${DC_tlt}/practice" ]; then
            (cd ~ && cd "${DC_tlt}/practice"; rm ./.*; rm ./*
            touch ./log1 ./log2 ./log3)
        fi
    fi

    if [[ ${3} = 1 ]]; then
        yad_kill "yad --form " "yad --editable --list" \
        "yad --text-info " "yad --notebook "
    fi

    export data="${DC_tlt}/data" tpcdb mast

    if [ -r "${DS:-}/practice/consolidation.sh" ]; then
        source "${DS:-}/practice/consolidation.sh"
        practice_schema_ensure "$tpcdb" >/dev/null 2>&1 || :
        sqlite3 "$tpcdb" "pragma busy_timeout=500;
        insert or replace into Learned_origin (note,origin,updated)
        select note,'manual','$(date +%F)' from Learned_pending where origin='manual';
        insert or ignore into Learned_origin (note,origin,updated)
        select trgt,'manual','$(date +%F)' from Data
        where not exists (select 1 from Learned_origin o where o.note=Data.trgt);
        delete from Learned_pending;
        update Practice_evidence set active=0;" >/dev/null 2>&1 || :
    fi

    if ! rebuild_learning_lists "$DC_tlt/data" "$tpcdb" "$mast" "force-learned"; then
        printf 'rebuild_learning_lists: %s: %s\n' "${REBUILD_LEARNING_RESULT:-error}" "${REBUILD_LEARNING_MESSAGE:-}" >&2
    fi
   
    cp -f "${DC_tlt}/note" "${DC_tlt}/note.bk"
    "$DS/mngr.sh" mkmn 1 &
    ( sleep 1; mv -f "${DC_tlt}/note.bk" "${DC_tlt}/note" ) &
    ( sleep 1; "$DS/ifs/tls.sh" colorize 0 ) &
    
    for n in {1..10}; do 
        sqlite3 ${shrdb} "delete from T${n} where list=\"${tpc}\";"
    done
    
    idiomind tasks
}

mark_as_learned_topic_ok() {
    tpc="${2}"
    DM_tlt="$DM_tl/${tpc}"
    DC_tlt="$DM_tl/${tpc}/.conf"
    
    [ ! -s "${DC_tlt}/data" ] && exit 1
    stts=$(sed -n 1p "${DC_tlt}/stts")
    ! [[ ${stts} =~ ${numer} ]] && stts=1

    if [ $stts = 1 ] || [ $stts = 5 ] || [ $stts = 6 ]; then
    
        calculate_review "${tpc}"
        date_current=$(date +%m/%d/%Y)
        count_date_reviews="$(tpc_db 5 reviews |grep -c '[^[:space:]]')"
        ! [[ ${count_date_reviews} =~ ${numer} ]] && count_date_reviews=0
        
        if [ ${count_date_reviews} -gt 0 ]; then
        
            if [ ${count_date_reviews} -eq 3 ] && [ $((stts%2)) = 1 ]; then # cambiar de fresh to familiar tpc
                stts=$((stts+1))
            fi

            if [ ${count_date_reviews} -gt 8 ]; then
				tpc_db 9 reviews date9 ${date_current}
				echo 2 > "${DC_tlt}/stts"
				mast=FALSE
			else
				mast=FALSE
				count_date_reviews=$((count_date_reviews+1))
                tpc_db 9 reviews date${count_date_reviews} ${date_current}
                
                if [[ $((stts%2)) = 0 ]]; then
					echo 4 > "${DC_tlt}/stts"
				else
					echo 3 > "${DC_tlt}/stts"
				fi
            fi
        else
            tpc_db 9 reviews date1 ${date_current}
            echo 3 > "${DC_tlt}/stts"
        fi
        
        if [ -d "${DC_tlt}/practice" ]; then
            (cd ~ && cd "${DC_tlt}/practice"; rm ./.*; rm ./*
            touch ./log1 ./log2 ./log3)
        fi
    fi

    export data="${DC_tlt}/data" tpcdb mast

    if [ -r "${DS:-}/practice/consolidation.sh" ]; then
        source "${DS:-}/practice/consolidation.sh"
        practice_schema_ensure "$tpcdb" >/dev/null 2>&1 || :
        sqlite3 "$tpcdb" "pragma busy_timeout=500;
        insert or replace into Learned_origin (note,origin,updated)
        select note,'manual','$(date +%F)' from Learned_pending where origin='manual';
        insert or ignore into Learned_origin (note,origin,updated)
        select trgt,'auto','$(date +%F)' from Data
        where not exists (select 1 from Learned_origin o where o.note=Data.trgt);
        delete from Learned_pending;
        update Practice_evidence set active=0;" >/dev/null 2>&1 || :
    fi

    if ! rebuild_learning_lists "$DC_tlt/data" "$tpcdb" "$mast" "force-learned"; then
        printf 'rebuild_learning_lists: %s: %s\n' "${REBUILD_LEARNING_RESULT:-error}" "${REBUILD_LEARNING_MESSAGE:-}" >&2
    fi

    cp -f "${DC_tlt}/note" "${DC_tlt}/note.bk"
    ( sleep 1; mv -f "${DC_tlt}/note.bk" "${DC_tlt}/note" ) &
    
    for n in {1..10}; do 
        sqlite3 ${shrdb} "delete from T${n} where list=\"${tpc}\";"
    done
    
    idiomind tasks
}
