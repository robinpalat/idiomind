#!/bin/bash
# -*- ENCODING: UTF-8 -*-
#
# --select-action de la lista viva. YAD ejecuta este comando cuando cambia
# la selección (normalmente también al marcar/desmarcar una casilla). En
# lugar de sondear SIGUSR1 20 veces por segundo, pedimos una sola
# instantánea tras actividad real del usuario y renovamos la marca de
# actividad para que el vigilante de baja frecuencia sepa que debe seguir
# tomando instantáneas. El caso de una casilla en una fila ya seleccionada
# (sin cambio de selección) sólo lo cubre el sondeo lento de 30 s; si se
# cierra antes de ese volcado, el cambio no llega a cnf1.
#
# $1 = archivo .pid que escribe gui/topic.sh::yad_list_print.
# YAD añade los valores de la fila como argumentos extra; se ignoran.

pidfile="${1:-}"
[ -n "$pidfile" ] || exit 0

actfile="${pidfile%.pid}.act"
lastfile="${pidfile%.pid}.last"
countfile="${pidfile%.pid}.count"

date +%s > "$actfile" 2>/dev/null || exit 0

# Límite de un volcado cada 700 ms: arrastrar la selección no debe
# convertirse en una ráfaga de serializaciones completas.
now="$(date +%s%3N 2>/dev/null)"
last="$(sed -n 1p "$lastfile" 2>/dev/null)"
case "$now" in ''|*[!0-9]*) now=0 ;; esac
case "$last" in ''|*[!0-9]*) last=0 ;; esac
if [ $((now - last)) -lt 700 ]; then
    exit 0
fi
printf '%s\n' "$now" > "$lastfile" 2>/dev/null || :

# Techo compartido con el vigilante: ni la interacción continua puede
# generar dumps ilimitados (cada dump completo retiene memoria en YAD).
count="$(sed -n 1p "$countfile" 2>/dev/null)"
case "$count" in ''|*[!0-9]*) count=0 ;; esac
[ "$count" -lt "${IDIOMIND_YAD_LIST_MAX_DUMPS:-3000}" ] || exit 0
printf '%s\n' "$((count + 1))" > "$countfile" 2>/dev/null || :

pid="$(sed -n 1p "$pidfile" 2>/dev/null)"
case "$pid" in ''|*[!0-9]*) exit 0 ;; esac

# Dejar que la casilla termine de cambiar antes de fotografiar la lista.
sleep 0.08
kill -USR1 "$pid" 2>/dev/null
exit 0
