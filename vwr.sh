#!/bin/bash

# Entrada del visor individual. YAD ejecuta este script como proceso hijo de
# la ventana del topic, por lo que no puede asumir que las funciones y las
# variables del panel sigan disponibles: en particular, tras una importación
# el proceso que abre el topic puede no haber cargado gui/topic.sh.
#
# El visor se inicializa con su propio contexto:
#   - configuración global (gettext, DS, DM_tl, tpc),
#   - topic explícito de la ventana (IDMIND_VWR_TOPIC) o, en su defecto, el
#     topic activo persistido,
#   - rutas DM_tlt/DC_tlt/tpcdb de ese topic,
#   - funciones de ifs/cmns.sh y del módulo del visor (gui/topic.sh).
# Así no depende de que el proceso padre haya exportado funciones ni de que
# su DM_tlt/DC_tlt correspondan al topic que se está visualizando.

if [ -z "${DS:-}" ] || [ ! -r "$DS/default/c.conf" ]; then
    DS=/usr/share/idiomind
    export DS
fi

# DT identifica la sesión temporal del proceso que abrió el visor. c.conf lo
# reconstruye a partir de USER; se conserva el valor del padre cuando existe
# para que el contexto se escriba en la misma sesión.
vwr_parent_dt="${DT:-}"
vwr_parent_tpc="${tpc:-}"
vwr_parent_dc="${DC_tlt:-}"

# shellcheck source=/dev/null
source "$DS/default/c.conf"
[ -n "${vwr_parent_dt}" ] && DT="${vwr_parent_dt}"
export DT

# Topic de esta ventana: el explícito manda; si no, el activo persistido; y
# como compatibilidad, el contexto heredado cuando no hay topic activo.
vwr_topic="${IDMIND_VWR_TOPIC:-${tpc:-}}"
if [ -z "${vwr_topic}" ] || [ ! -d "$DM_tl/${vwr_topic}" ]; then
    if [ -n "${vwr_parent_tpc}" ] && [ -d "$DM_tl/${vwr_parent_tpc}" ]; then
        vwr_topic="${vwr_parent_tpc}"
    elif [ -n "${vwr_parent_dc}" ] && [ -d "${vwr_parent_dc}" ]; then
        vwr_topic="$(basename "$(dirname "${vwr_parent_dc}")")"
    fi
fi
if [ -n "${vwr_topic}" ] && [ -d "$DM_tl/${vwr_topic}" ]; then
    tpc="${vwr_topic}"
    DM_tlt="$DM_tl/${tpc}"
    DC_tlt="${DM_tlt}/.conf"
    tpcdb="${DC_tlt}/tpc"
fi
export tpc DM_tlt DC_tlt tpcdb
export IDMIND_VWR_TOPIC="${tpc}"

# shellcheck source=/dev/null
source "$DS/ifs/cmns.sh"
# shellcheck source=/dev/null
source "$DS/gui/topic.sh"

vwr "$@"
