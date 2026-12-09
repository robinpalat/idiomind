#!/bin/bash
# -*- ENCODING: UTF-8 -*-
#
# updates.sh — comprobación de versiones y avisos de actualización.
#
# Responsabilidad:
#   - Consultar la versión publicada de Idiomind.
#   - Comparar esa versión con _version.
#   - Mostrar el aviso interactivo (check_updates) o el chequeo periódico
#     silencioso/integrado en el arranque (a_check_updates).
#
# Funciones públicas:
#   check_updates
#   a_check_updates
#
# Dependencias:
#   - DS, cfgdb : contexto global de default/c.conf.
#   - _version  : constante de default/sets.cfg.
#   - ifs/cmns.sh: internet, cdb, msg, msg_2.
#   - curl, date, gettext, xdg-open.
#
# Efectos secundarios (sin cambios respecto de ifs/tls.sh):
#   - acceso de red;
#   - posible escritura de updt.date / updt.ignr en cfgdb;
#   - diálogos YAD/Zenity y apertura del navegador.
#
# Este archivo solo define funciones. Se carga con source desde ifs/tls.sh y
# conserva los nombres y la firma que usa el dispatcher de tls.sh.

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
