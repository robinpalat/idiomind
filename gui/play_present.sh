#!/bin/bash
# -*- ENCODING: UTF-8 -*-
#
# Presentación fullscreen de Play con YAD (Bash/Shell).
#
# Interfaz visual del motor Play:
#   play_present_open                 abre una única ventana YAD fullscreen
#   play_present_update TRGT SRCE IMG actualiza TARGET/SOURCE/imagen
#   play_present_close               cierra la ventana y libera recursos
#
# El motor Play sigue gestionando playlists, audio, avance y pausas; este
# archivo sólo pinta. La composición visual es un único lienzo PNG de
# dimensiones constantes generado con ImageMagick + Pango (cairo), que se
# muestra en la columna IMG de `yad --list --listen`.
#
# Estructura del lienzo:
#   - el area util se calcula desde el tamano real de pantalla y los margenes;
#   - con imagen: imagen a la izquierda, TARGET y SOURCE a la derecha;
#   - sin imagen: TARGET y SOURCE centrados en pantalla;
#   - la fuente es la mayor que permite mostrar todo el contenido completo,
#     con distribucion de palabras segun el ancho disponible.
#
# El color de TARGET reproduce exactamente la regla de `colorize`
# (log3 #AE3259, log2 #C15F27, log1 sin color por defecto).
#
# Requisitos: yad, xdotool, ImageMagick (convert/identify), fc-match.

if [ -n "${__GUI_PLAY_PRESENT_SH:-}" ]; then
    return 0 2>/dev/null || exit 0
fi
__GUI_PLAY_PRESENT_SH=1

if [ -r "${DS:-/usr/share/idiomind}/ifs/grmr.sh" ]; then
    # shellcheck source=/dev/null
    source "${DS:-/usr/share/idiomind}/ifs/grmr.sh"
fi

# ----------------------------------------------------------------------------
# Configuración visual
# ----------------------------------------------------------------------------
PP_BG="${PP_BG:-#0d0d12}"                         # fondo uniforme oscuro
PP_FG_SOURCE="${PP_FG_SOURCE:-#9a9a9a}"           # SOURCE: atenuado
PP_SOURCE_DELAY="${PP_SOURCE_DELAY:-2}"            # s tras TARGET en las palabras
PP_FONT_TARGET_MAX="${PP_FONT_TARGET_MAX:-58}"     # TARGET en la resolucion de referencia
PP_FONT_SOURCE_RATIO="${PP_FONT_SOURCE_RATIO:-50}" # SOURCE como % de TARGET
PP_FONT_REF_H="${PP_FONT_REF_H:-1080}"             # altura de referencia (px)
PP_FONT_SCALE="${PP_FONT_SCALE:-100}"              # ajuste manual del escalado (%)
PP_FONT_TARGET_CAP="${PP_FONT_TARGET_CAP:-116}"    # limite absoluto de TARGET
PP_FC_TARGET="${PP_FC_TARGET:-Sans:bold}"         # fuente para medir TARGET
PP_FC_SOURCE="${PP_FC_SOURCE:-Sans}"              # fuente para medir SOURCE
PP_IMG_W_PCT="${PP_IMG_W_PCT:-40}"                # ancho máx. de imagen (% pantalla)
PP_IMG_H_PCT="${PP_IMG_H_PCT:-32}"                # alto máx. de imagen (% pantalla)
PP_CANVAS_H="${PP_CANVAS_H:-200}"                 # alto del lienzo (minimo; crece con el bloque)
PP_SPACER_H="${PP_SPACER_H:-15}"                  # alto real de una fila vacía
PP_MARGIN_PCT="${PP_MARGIN_PCT:-8}"               # margen lateral (% del ancho de pantalla)
PP_CANVAS_H_MIN="${PP_CANVAS_H_MIN:-200}"         # alto minimo del lienzo
PP_CANVAS_VPAD="${PP_CANVAS_VPAD:-24}"            # relleno vertical alrededor del bloque
PP_MAX_LINES="${PP_MAX_LINES:-3}"                 # lineas preferidas (ya no es limite duro)
PP_FONT_MIN="${PP_FONT_MIN:-16}"                  # límite absoluto inferior de fuente
PP_FONT_GROWTH="${PP_FONT_GROWTH:-200}"            # crecimiento extra (%) bajo la altura de referencia
PP_GAP_TEXT_IMG="${PP_GAP_TEXT_IMG:-40}"          # separacion imagen-texto
PP_IMG_MAX_W="${PP_IMG_MAX_W:-400}"              # ancho maximo de la caja de imagen
PP_TEXT_MIN_W="${PP_TEXT_MIN_W:-600}"             # ancho minimo historico (solo referencia)

# Colores semánticos (idénticos a colorize)
PP_C_NARANJA="#C15F27"
PP_C_ROJO="#AE3259"
PP_C_DEFECTO="#f4f4f4"

# Estado de sesión derivado de $DT (idéntico en todos los procesos).
PP_DT="${DT:-/tmp/.idiomind-$USER}"
PP_DIR="$PP_DT/present_yad"
PP_FIFO="$PP_DT/play_present.fifo"
PP_BLANK="$PP_DIR/blank.png"
PP_PID_FILE="$PP_DT/play_present.pid"
PP_ACTIVE_FLAG="$PP_DIR/active"

# Variables sólo necesarias en el proceso que abre la ventana.
PP_PID=""
PP_MONITOR=""
PP_XID=""
PP_SOURCE_PID=""
PP_SCREEN_W=1920
PP_SCREEN_H=1080
PP_CANVAS_W=1920
PP_N_LEAD=0
PP_N_TRAIL=0
PP_FONT_TARGET_EFF=58
PP_FONT_SOURCE_EFF=29

# Tema GTK privado: iguala el fondo del árbol vacío a PP_BG y evita el
# destello que produce el FormFeed. Solo se aplica al proceso YAD.
PP_THEME_NAME="${PP_THEME_NAME:-IdiomindPresent}"
PP_THEME_DATA="${PP_THEME_DATA:-${DS:-/usr/share/idiomind}/gui/present_theme/share}"

declare -A PP_FONTFILE=()

# ----------------------------------------------------------------------------
# Utilidades
# ----------------------------------------------------------------------------

pp_is_active() {
    [ -f "$PP_ACTIVE_FLAG" ]
}

# Filas vacías para centrar verticalmente el lienzo, según su altura real.
pp_compute_spacers() {
    local avail=$(( PP_SCREEN_H - PP_CANVAS_H ))
    [ "$avail" -lt 0 ] && avail=0
    PP_N_LEAD=$(( avail / 2 / PP_SPACER_H ))
    PP_N_TRAIL=$(( avail / PP_SPACER_H - PP_N_LEAD ))
    [ "$PP_N_TRAIL" -lt 0 ] && PP_N_TRAIL=0
}

# Escalado tipografico proporcional a la altura real de pantalla.
# La altura de referencia conserva el tamaño historico de TARGET
# (PP_FONT_TARGET_MAX). El factor se calcula en milesimas para que los
# cambios entre resoluciones cercanas sean continuos (sin saltos por tramos).
pp_compute_font_sizes() {
    local ref_h="${PP_FONT_REF_H:-1080}"
    local base="${PP_FONT_TARGET_MAX:-58}"
    local cap="${PP_FONT_TARGET_CAP:-116}"
    local manual="${PP_FONT_SCALE:-100}"
    local fmin="${PP_FONT_MIN:-16}"
    local h="${PP_SCREEN_H:-1080}"

    case "$ref_h" in ''|*[!0-9]*|0) ref_h=1080 ;; esac
    case "$h" in ''|*[!0-9]*|0) h=1080 ;; esac
    case "$base" in ''|*[!0-9]*) base=58 ;; esac
    case "$cap" in ''|*[!0-9]*) cap=116 ;; esac
    case "$manual" in ''|*[!0-9]*) manual=100 ;; esac
    case "$fmin" in ''|*[!0-9]*) fmin=16 ;; esac
    [ "$cap" -lt "$fmin" ] && cap="$fmin"

    local factor=$(( (h * 1000 + ref_h / 2) / ref_h ))
    factor=$(( (factor * manual + 50) / 100 ))

    local ft=$(( (base * factor + 500) / 1000 ))
    [ "$ft" -lt "$fmin" ] && ft="$fmin"
    [ "$ft" -gt "$cap" ] && ft="$cap"
    [ "$ft" -lt 1 ] && ft=1

    PP_FONT_TARGET_EFF="$ft"
    PP_FONT_SOURCE_EFF=$(( ft * PP_FONT_SOURCE_RATIO / 100 ))
    [ "$PP_FONT_SOURCE_EFF" -lt 1 ] && PP_FONT_SOURCE_EFF=1
}

# Techo tipografico proporcional al tamano calculado por pp_compute_font_sizes().
# No se amplifica en pantallas mas bajas que la referencia: el techo coincide
# con el tamano ya escalado, acotado a los limites configurados.
pp_font_ceiling() {
    local base="${PP_FONT_TARGET_EFF:-58}"
    local cap="${PP_FONT_TARGET_CAP:-116}"
    local fmin="${PP_FONT_MIN:-16}"

    case "$base" in ''|*[!0-9]*) base=58 ;; esac
    case "$cap" in ''|*[!0-9]*) cap=116 ;; esac
    case "$fmin" in ''|*[!0-9]*) fmin=16 ;; esac
    [ "$cap" -lt "$fmin" ] && cap="$fmin"
    [ "$base" -lt "$fmin" ] && base="$fmin"
    [ "$base" -gt "$cap" ] && base="$cap"
    printf '%s' "$base"
}

pp_screen_size() {
    local g w h
    g="$(xdotool getdisplaygeometry 2>/dev/null)"
    w="$(awk '{print $1}' <<< "$g")"
    h="$(awk '{print $2}' <<< "$g")"
    case "$w" in ''|*[!0-9]*) w=1920 ;; esac
    case "$h" in ''|*[!0-9]*) h=1080 ;; esac
    PP_SCREEN_W="$w"
    PP_SCREEN_H="$h"
    PP_CANVAS_W="$w"
    # El lienzo nunca baja del minimo ni supera la pantalla.
    [ "$PP_CANVAS_H" -lt "$PP_CANVAS_H_MIN" ] && PP_CANVAS_H="$PP_CANVAS_H_MIN"
    if [ "$PP_CANVAS_H" -gt "$PP_SCREEN_H" ]; then
        PP_CANVAS_H=$(( PP_SCREEN_H - 20 ))
        [ "$PP_CANVAS_H" -lt "$PP_CANVAS_H_MIN" ] && PP_CANVAS_H="$PP_CANVAS_H_MIN"
    fi
    pp_compute_spacers
    pp_compute_font_sizes
}

pp_xml_escape() {
    local s="${1:-}"
    local amp=$'\x1f' lt=$'\x1e' gt=$'\x1d' quot=$'\x1c' apos=$'\x1b'
    local c_amp='\&' c_lt='<' c_gt='>' c_quot='"' c_apos="'"
    local e_amp='\&amp;' e_lt='\&lt;' e_gt='\&gt;' e_quot='\&quot;' e_apos='\&apos;'

    # 1) Normalizar una sola vez las entidades HTML/XML conocidas. Los
    # caracteres ya decodificados se guardan en centinelas para que no formen
    # nuevas entidades durante esta pasada (p.ej. &amp;apos; no debe acabar
    # como apóstrofo: representa el texto literal &apos;).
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

    # 2) Escapar una sola vez para Pango/XML. El '&' debe ir precedido de
    # '\' en el reemplazo de Bash (si no, se sustituye por el texto buscado).
    s="${s//&/$e_amp}"
    s="${s//</$e_lt}"
    s="${s//>/$e_gt}"
    s="${s//\"/$e_quot}"
    s="${s//\'/$e_apos}"
    printf '%s' "$s"
}

# ImageMagick decodifica las entidades XML con nombre (&amp;, &lt;, ...)
# una vez antes de entregar el texto a Pango. Para evitar doble decodificación
# y errores de parseo, se convierten esas entidades a referencias numéricas
# equivalentes justo antes de invocar convert pango:. Las etiquetas Pango
# legítimas (<span ...>) no se alteran.
pp_pango_im_markup() {
    local s="${1:-}"
    local r_amp='\&#38;' r_lt='\&#60;' r_gt='\&#62;' r_quot='\&#34;' r_apos='\&#39;'
    s="${s//&amp;/$r_amp}"
    s="${s//&lt;/$r_lt}"
    s="${s//&gt;/$r_gt}"
    s="${s//&quot;/$r_quot}"
    s="${s//&apos;/$r_apos}"
    printf '%s' "$s"
}

# Color semántico de TARGET: misma regla y colores que colorize.
pp_target_color() {
    local trgt="$1"
    if grep -Fxq -- "$trgt" "${DC_tlt}/practice/log3" 2>/dev/null; then
        printf '%s' "$PP_C_ROJO"
    elif grep -Fxq -- "$trgt" "${DC_tlt}/practice/log2" 2>/dev/null; then
        printf '%s' "$PP_C_NARANJA"
    else
        printf '%s' "$PP_C_DEFECTO"
    fi
}

# Medición de texto con Pango (formato pango:), sin escribir fichero.
# Con $2 (ancho) usa '-size ANCHOx' y Pango envuelve el texto en ese ancho.
pp_pango_measure() {  # $1 markup [$2 ancho]
    local im_markup
    im_markup="$(pp_pango_im_markup "$1")"
    if [ -n "${2:-}" ]; then
        convert -size "$2x" -background none pango:"$im_markup" -format "%w %h" info: 2>/dev/null
    else
        convert -background none pango:"$im_markup" -format "%w %h" info: 2>/dev/null
    fi
}

# Token mas largo por numero de caracteres (se conserva por compatibilidad;
# el ajuste tipográfico ya no lo usa para validar anchos).
pp_longest_token() {
    local s="$1" word max=""
    for word in $s; do
        [ "${#word}" -gt "${#max}" ] && max="$word"
    done
    printf '%s' "$max"
}

# Mide TODAS las palabras de un texto sin imponer ancho máximo. Cada palabra
# se coloca en su propia línea de un mismo layout Pango (sin wrap); el ancho
# resultante es el de la palabra más ancha en píxeles reales, con el estilo
# definitivo (negrita/cursiva). $2 = descripción de fuente; $3 = estilo.
pp_max_token_width() {  # $1 texto $2 font-description [$3 font_style]
    local text="${1:-}" font="${2:-}" style="${3:-}"
    local escaped word markup="" w=0 opener
    local -a words=()
    [ -n "$text" ] || { printf '0'; return 0; }
    IFS=$' \t\r\n' read -ra words <<< "$text"
    for word in "${words[@]}"; do
        [ -n "$word" ] || continue
        escaped="$(pp_xml_escape "$word")"
        [ -n "$markup" ] && markup+="&#10;"
        markup+="$escaped"
    done
    [ -n "$markup" ] || { printf '0'; return 0; }
    opener="<span font=\"$font\""
    [ -n "$style" ] && opener+=" font_style=\"$style\""
    opener+=">"
    read -r w _ <<< "$(pp_pango_measure "${opener}${markup}</span>")"
    case "$w" in ''|*[!0-9]*) w=0 ;; esac
    printf '%s' "$w"
}

# Prueba si una fuente cabe en el area. Deja el resultado en PP_M_*.
pp_fit_candidate() {  # $1 ft $2 maxw $3 tgt_markup $4 src $5 tgt_texto $6 (legacy) $7 avail_h
    local ft="$1" maxw="$2" tgt_markup="$3" src="$4" tgt_text="${5:-}" _legacy_ls="${6:-}" avail_h="$7"
    local fs spacer_pt spacer_h=0 target_h=0 source_h=0 natural_t=0 natural_s=0 _x
    [ "$ft" -lt 1 ] && return 1

    fs=$(( ft * PP_FONT_SOURCE_RATIO / 100 ))
    [ "$fs" -lt 1 ] && fs=1
    spacer_pt=$(( fs / 8 ))
    [ "$spacer_pt" -lt 2 ] && spacer_pt=2
    [ "$spacer_pt" -gt 8 ] && spacer_pt=8

    read -r _x target_h <<< "$(pp_pango_measure "<span font=\"Sans Bold $ft\">$tgt_markup</span>" "$maxw")"
    # Ancho real de TODAS las palabras de TARGET (no de un solo token).
    natural_t="$(pp_max_token_width "$tgt_text" "Sans Bold $ft")"
    case "$target_h" in ''|*[!0-9]*) target_h=0 ;; esac
    case "$natural_t" in ''|*[!0-9]*) natural_t=0 ;; esac
    [ "$target_h" -lt 0 ] && target_h=0

    if [ -n "$src" ]; then
        read -r _x source_h <<< "$(pp_pango_measure "<span font=\"Sans $fs\" font_style=\"italic\">$(pp_xml_escape "$src")</span>" "$maxw")"
        # Ancho real de TODAS las palabras de SOURCE en cursiva.
        natural_s="$(pp_max_token_width "$src" "Sans $fs" "italic")"
        read -r _x spacer_h <<< "$(pp_pango_measure "<span font=\"Sans $spacer_pt\">&#160;</span>")"
        case "$source_h" in ''|*[!0-9]*) source_h=0 ;; esac
        case "$spacer_h" in ''|*[!0-9]*) spacer_h=0 ;; esac
        case "$natural_s" in ''|*[!0-9]*) natural_s=0 ;; esac
        [ "$source_h" -lt 0 ] && source_h=0
        [ "$spacer_h" -lt 0 ] && spacer_h=0
        [ "$natural_s" -lt 0 ] && natural_s=0
    fi

    PP_M_FS="$fs"
    PP_M_SPACER_PT="$spacer_pt"
    PP_M_TARGET_H="$target_h"
    PP_M_SOURCE_H="$source_h"
    PP_M_SPACER_H="$spacer_h"

    [ $(( target_h + source_h + spacer_h )) -le "$avail_h" ] || return 1
    [ "$natural_t" -le "$maxw" ] || return 1
    [ "$natural_s" -le "$maxw" ] || return 1
    return 0
}

# Escala proporcional de una imagen a una caja (dimensiones resultantes).
pp_scale_dims() {  # $1 w $2 h $3 maxw $4 maxh
    local w=$1 h=$2 mw=$3 mh=$4 sw sh s
    sw=$(( mw * 1000 / w ))
    sh=$(( mh * 1000 / h ))
    s=$(( sw < sh ? sw : sh ))
    echo "$(( w * s / 1000 )) $(( h * s / 1000 ))"
}

pp_grammar_enabled() {
    declare -F grmr_language_supported >/dev/null 2>&1 || return 1
    [ "$(sqlite3 "${cfgdb:-}" "select gramr from opts;" 2>/dev/null)" = TRUE ] || return 1
    grmr_language_supported "${lgt:-${tlng:-}}"
}

# TARGET en Pango: usa el módulo GRMR cuando gramr está activo y no hay un
# color de práctica que deba prevalecer.
pp_target_markup() {  # $1 target $2 grmr $3 color
    local tgt="$1" g="${2:-}" color="$3" markup=""

    if [ -n "$g" ] && [ "$color" = "$PP_C_DEFECTO" ] && pp_grammar_enabled && \
       declare -F grmr_render_pango >/dev/null 2>&1; then
        markup="$(grmr_render_pango "$tgt" "$g")"
        if [ -n "$markup" ]; then
            printf '%s' "$markup"
            return 0
        fi
    fi
    pp_xml_escape "$tgt"
}

# Lienzo completo responsive: imagen + TARGET + SOURCE.
# Calcula el area util, reserva espacio para imagen y texto, mide con Pango y
# elige la mayor fuente que permite ver el contenido completo. Pango envuelve
# las palabras en 'text_maxw'; el bloque real se verifica antes de componer.
pp_compose() {  # $1 target $2 source $3 color $4 imagen(o "") $5 salida [$6 color source] [$7 grmr]
    local tgt="$1" src="$2" color="$3" img="$4" out="$5"
    local src_color="${6:-$PP_FG_SOURCE}" grmr="${7:-}"
    local tgt_markup
    tgt_markup="$(pp_target_markup "$tgt" "$grmr" "$color")"
    [ -f "$PP_DIR/bg.png" ] || convert -size "${PP_SCREEN_W}x${PP_SCREEN_H}" xc:"$PP_BG" "$PP_DIR/bg.png" 2>/dev/null

    local w="${PP_CANVAS_W:-$PP_SCREEN_W}" h="${PP_SCREEN_H:-1080}"
    case "$w" in ''|*[!0-9]*|0) w="${PP_SCREEN_W:-1920}" ;; esac
    case "$h" in ''|*[!0-9]*|0) h=1080 ;; esac
    [ "$w" -lt 1 ] && w=1920
    [ "$h" -lt 1 ] && h=1080

    # 1-2. Area util de presentacion. El contenedor YAD fullscreen desplaza
    # la imagen ~+5 px en X y ~+4 px en Y y recorta ~5 px del borde derecho
    # y ~44 px de la zona inferior (medido sobre yad --list/GTK). Se reserva
    # ese marco en el área visible, manteniendo el lienzo final WxH intacto.
    local yad_view_w=$(( w - 5 ))
    local yad_view_h=$(( h - 48 ))   # 4 px de desplazamiento + 44 px de recorte
    [ "$yad_view_w" -lt 1 ] && yad_view_w=1
    [ "$yad_view_h" -lt 1 ] && yad_view_h=1

    # Los margenes nunca consumen la pantalla.
    local margin=$(( w * PP_MARGIN_PCT / 100 ))
    [ "$margin" -lt 0 ] && margin=0
    [ "$margin" -ge "$yad_view_w" ] && margin=$(( (yad_view_w - 1) / 2 ))
    local avail_w=$(( yad_view_w - 2 * margin ))
    [ "$avail_w" -lt 1 ] && avail_w=1

    local vpad=$PP_CANVAS_VPAD
    case "$vpad" in ''|*[!0-9]*) vpad=24 ;; esac
    [ "$vpad" -lt 0 ] && vpad=0
    [ "$vpad" -ge "$yad_view_h" ] && vpad=$(( (yad_view_h - 1) / 2 ))
    local avail_h=$(( yad_view_h - 2 * vpad ))
    [ "$avail_h" -lt 1 ] && avail_h=1

    local gap=$PP_GAP_TEXT_IMG
    case "$gap" in ''|*[!0-9]*) gap=40 ;; esac
    [ "$gap" -lt 0 ] && gap=0

    # Espacio de imagen: usa los porcentajes configurados y no amplia el
    # original. Si la imagen dejase el texto sin ancho, se reduce la imagen.
    local iw=0 ih=0 img_w=0 img_h=0 box_w=0 box_h=0
    if [ -n "$img" ] && [ -f "$img" ]; then
        local _dims
        _dims="$(identify -format '%w %h' "$img" 2>/dev/null)"
        read -r iw ih <<< "$_dims"
        case "$iw" in ''|*[!0-9]*|0) iw=0 ;; esac
        case "$ih" in ''|*[!0-9]*|0) ih=0 ;; esac
        if [ "$iw" -gt 0 ] && [ "$ih" -gt 0 ]; then
            box_w=$(( avail_w * PP_IMG_W_PCT / 100 ))
            [ "$box_w" -gt "$PP_IMG_MAX_W" ] && box_w=$PP_IMG_MAX_W
            [ "$box_w" -gt "$avail_w" ] && box_w=$avail_w
            box_h=$(( h * PP_IMG_H_PCT / 100 ))
            [ "$box_h" -gt "$avail_h" ] && box_h=$avail_h
            [ "$box_h" -lt 1 ] && box_h=1
            [ "$box_w" -lt 1 ] && box_w=0
            if [ "$box_w" -gt 0 ]; then
                read -r img_w img_h <<< "$(pp_scale_dims "$iw" "$ih" "$box_w" "$box_h")"
                [ "$img_w" -gt "$iw" ] && img_w=$iw
                [ "$img_h" -gt "$ih" ] && img_h=$ih
                if [ $(( avail_w - img_w - gap )) -lt 1 ]; then
                    local max_img_w=$(( avail_w - gap - 1 ))
                    [ "$max_img_w" -lt 1 ] && max_img_w=1
                    read -r img_w img_h <<< "$(pp_scale_dims "$iw" "$ih" "$max_img_w" "$avail_h")"
                    [ "$img_w" -gt "$iw" ] && img_w=$iw
                    [ "$img_h" -gt "$ih" ] && img_h=$ih
                fi
                [ "$img_w" -lt 1 ] && img_w=1
                [ "$img_h" -lt 1 ] && img_h=1
            fi
        fi
    fi

    local text_maxw
    if [ "$img_w" -gt 0 ]; then
        text_maxw=$(( avail_w - img_w - gap ))
    else
        text_maxw=$avail_w
    fi
    [ "$text_maxw" -gt "$avail_w" ] && text_maxw=$avail_w
    [ "$text_maxw" -lt 1 ] && text_maxw=1

    # 3-5. Mayor fuente que quepa con el texto completo. El techo conserva
    # el tamano historico en pantallas de referencia o mayores y crece de
    # forma continua en las menores.
    pp_compute_font_sizes
    local fmin=$PP_FONT_MIN
    case "$fmin" in ''|*[!0-9]*|0) fmin=16 ;; esac
    local ceil
    ceil="$(pp_font_ceiling)"
    case "$ceil" in ''|*[!0-9]*|0) ceil=$PP_FONT_TARGET_EFF ;; esac
    [ "$ceil" -lt "$fmin" ] && ceil="$fmin"

    local ft best
    local lo=$fmin hi=$ceil best=$fmin mid
    while [ "$lo" -le "$hi" ]; do
        mid=$(( (lo + hi) / 2 ))
        if pp_fit_candidate "$mid" "$text_maxw" "$tgt_markup" "$src" "$tgt" "" "$avail_h"; then
            best=$mid
            lo=$(( mid + 1 ))
        else
            hi=$(( mid - 1 ))
        fi
    done
    ft=$best
    if ! pp_fit_candidate "$ft" "$text_maxw" "$tgt_markup" "$src" "$tgt" "" "$avail_h"; then
        while [ "$ft" -gt 1 ]; do
            ft=$(( ft - 1 ))
            pp_fit_candidate "$ft" "$text_maxw" "$tgt_markup" "$src" "$tgt" "" "$avail_h" && break
        done
    fi
    pp_fit_candidate "$ft" "$text_maxw" "$tgt_markup" "$src" "$tgt" "" "$avail_h" || true

    # 6-7. Render y verificacion real del bloque antes de componer. El alto
    # se comprueba sobre el texto envuelto; el ancho se valida con la medida
    # natural de TODAS las palabras con su estilo real (sin limite de ancho)
    # y se comprueba ademas que la tinta no toque el borde derecho del layout
    # (recorte de Pango). Si algo excede, se reduce la fuente y se repite.
    local fs="${PP_M_FS:-$PP_FONT_SOURCE_EFF}" spacer_pt="${PP_M_SPACER_PT:-2}"
    local markup im_markup block_w=1 block_h=1 bbox_x=0 bbox_y=0 bbox nf nf2
    local nat_tw=0 nat_sw=0 edge_alpha=0 edge_ink=0
    while :; do
        markup="<span font=\"Sans Bold $ft\" color=\"$color\">$tgt_markup</span>"
        if [ -n "$src" ]; then
            markup+="&#10;<span font=\"Sans $spacer_pt\">&#160;</span>"
            markup+="&#10;<span font=\"Sans $fs\" color=\"$src_color\" font_style=\"italic\">$(pp_xml_escape "$src")</span>"
        fi
        nat_tw="$(pp_max_token_width "$tgt" "Sans Bold $ft")"
        case "$nat_tw" in ''|*[!0-9]*) nat_tw=0 ;; esac
        nat_sw=0
        if [ -n "$src" ]; then
            nat_sw="$(pp_max_token_width "$src" "Sans $fs" "italic")"
            case "$nat_sw" in ''|*[!0-9]*) nat_sw=0 ;; esac
        fi
        im_markup="$(pp_pango_im_markup "$markup")"
        convert -size "${text_maxw}x" -background none pango:"$im_markup" "$PP_DIR/bloque.png" 2>/dev/null || return 1
        bbox="$(convert "$PP_DIR/bloque.png" -format "%@" info: 2>/dev/null)"
        read -r block_w block_h bbox_x bbox_y <<< "$(awk -F'[x+]' '{print $1" "$2" "$3" "$4}' <<< "$bbox")"
        case "$block_w" in ''|*[!0-9]*) block_w=1 ;; esac
        case "$block_h" in ''|*[!0-9]*) block_h=1 ;; esac
        case "$bbox_x" in ''|*[!0-9]*) bbox_x=0 ;; esac
        case "$bbox_y" in ''|*[!0-9]*) bbox_y=0 ;; esac
        [ "$block_w" -lt 1 ] && block_w=1
        [ "$block_h" -lt 1 ] && block_h=1
        edge_alpha="$(convert "$PP_DIR/bloque.png" -gravity East -crop 1x+0+0 -format "%[fx:maxima.a]" info: 2>/dev/null)"
        edge_ink=0
        case "$edge_alpha" in ''|0|0.0|0.00|0.000|0.0000) edge_ink=0 ;; *) edge_ink=1 ;; esac

        if [ "$block_h" -le "$avail_h" ] && \
           [ "$nat_tw" -le "$text_maxw" ] && [ "$nat_sw" -le "$text_maxw" ] && \
           [ "$edge_ink" -eq 0 ]; then
            break
        fi
        [ "$ft" -le 1 ] && break

        nf=$ft
        if [ "$block_h" -gt "$avail_h" ]; then
            nf=$(( ft * avail_h / block_h ))
        fi
        if [ "$nat_tw" -gt "$text_maxw" ]; then
            nf2=$(( ft * text_maxw / nat_tw ))
            [ "$nf2" -lt "$nf" ] && nf=$nf2
        fi
        if [ "$nat_sw" -gt "$text_maxw" ]; then
            nf2=$(( ft * text_maxw / nat_sw ))
            [ "$nf2" -lt "$nf" ] && nf=$nf2
        fi
        [ "$nf" -ge "$ft" ] && nf=$(( ft - 1 ))
        [ "$nf" -lt 1 ] && nf=1
        [ "$nf" -eq "$ft" ] && break
        ft=$nf
        pp_fit_candidate "$ft" "$text_maxw" "$tgt_markup" "$src" "$tgt" "" "$avail_h" || true
        fs="${PP_M_FS:-$fs}"
        spacer_pt="${PP_M_SPACER_PT:-$spacer_pt}"
    done

    # Centrado del grupo completo (imagen + texto). Se acota para que nunca
    # aparezca fuera del lienzo.
    local group_w=$block_w group_h=$block_h
    [ "$img_w" -gt 0 ] && group_w=$(( img_w + gap + block_w ))
    [ "$group_h" -lt "$img_h" ] && group_h=$img_h

    local group_x=$(( (yad_view_w - group_w) / 2 ))
    local group_y=$(( (yad_view_h - group_h) / 2 ))
    [ "$group_x" -lt 0 ] && group_x=0
    [ "$group_y" -lt 0 ] && group_y=0
    if [ "$group_w" -le "$yad_view_w" ]; then
        [ "$group_x" -gt $(( yad_view_w - group_w )) ] && group_x=$(( yad_view_w - group_w ))
    else
        group_x=0
    fi
    if [ "$group_h" -le "$yad_view_h" ]; then
        [ "$group_y" -gt $(( yad_view_h - group_h )) ] && group_y=$(( yad_view_h - group_h ))
    else
        group_y=0
    fi

    local img_x=$group_x img_y=$group_y text_x=$group_x text_y=$group_y
    if [ "$img_w" -gt 0 ]; then
        text_x=$(( group_x + img_w + gap ))
        img_y=$(( group_y + (group_h - img_h) / 2 ))
        text_y=$(( group_y + (group_h - block_h) / 2 ))
        [ "$img_y" -lt 0 ] && img_y=0
        [ "$text_y" -lt 0 ] && text_y=0
    fi

    # El bloque original es mas ancho que su texto: se compensa el bbox para
    # que el contenido quede exactamente donde se ha calculado.
    local text_bx=$(( text_x - bbox_x ))
    local text_by=$(( text_y - bbox_y ))

    if [ "$img_w" -gt 0 ]; then
        convert "$PP_DIR/bg.png" \
            \( "$img" -resize "${img_w}x${img_h}>" \) -geometry +${img_x}+${img_y} -composite \
            "$PP_DIR/bloque.png" -geometry +${text_bx}+${text_by} -composite \
            -define png:compression-level=1 -define png:exclude-chunk=all "$out" 2>/dev/null || return 1
    else
        convert "$PP_DIR/bg.png" \
            "$PP_DIR/bloque.png" -geometry +${text_bx}+${text_by} -composite \
            -define png:compression-level=1 -define png:exclude-chunk=all "$out" 2>/dev/null || return 1
    fi

    local out_dims out_w out_h
    out_dims="$(identify -format '%w %h' "$out" 2>/dev/null)"
    read -r out_w out_h <<< "$out_dims"
    if [ "$out_w" = "$w" ] && [ "$out_h" = "$h" ]; then
        PP_FONT_TARGET_EFF="$ft"
        PP_FONT_SOURCE_EFF="$fs"
        PP_CANVAS_H="$h"
        return 0
    fi
    return 1
}

# Placeholder transparente: imprescindible para no dejar celdas IMG vacías.
pp_blank_init() {
    [ -f "$PP_BLANK" ] && return 0
    convert -size 8x8 xc:none "$PP_BLANK" 2>/dev/null || rm -f "$PP_BLANK"
    [ -f "$PP_BLANK" ]
}

# ----------------------------------------------------------------------------
# Interfaz pública
# ----------------------------------------------------------------------------

play_present_open() {
    command -v yad >/dev/null 2>&1 || return 1
    pp_is_active && return 0

    pp_screen_size
    rm -rf "$PP_DIR" 2>/dev/null
    mkdir -p "$PP_DIR" 2>/dev/null || return 1
    pp_blank_init || return 1
    # Fondo a altura completa, precreado para no pagar el coste de `xc:` en
    # cada actualizacion (el lienzo es de la altura de la pantalla).
    convert -size "${PP_SCREEN_W}x${PP_SCREEN_H}" xc:"$PP_BG" "$PP_DIR/bg.png" 2>/dev/null || return 1

    rm -f "$PP_FIFO"
    mkfifo "$PP_FIFO" 2>/dev/null || return 1
    exec 9<>"$PP_FIFO" 2>/dev/null || return 1

    # Tema privado: debe existir index.theme y gtk-3.0/gtk.css. Si falta,
    # se registra el problema y se usa el tema por defecto (sin correccion
    # visual, pero la presentacion sigue funcionando).
    local theme_ok=0
    if [ -r "$PP_THEME_DATA/themes/$PP_THEME_NAME/index.theme" ] && \
       [ -r "$PP_THEME_DATA/themes/$PP_THEME_NAME/gtk-3.0/gtk.css" ]; then
        theme_ok=1
    else
        printf '%s\n' "AVISO: no se encuentra el tema '$PP_THEME_NAME' en '$PP_THEME_DATA'; se usa el tema GTK por defecto." >&2
    fi

    # --name/--class para reglas del WM; --width/--height garantizan la
    # cobertura si el WM no aplica --fullscreen. No se usan --posx/--posy:
    # YAD 0.40.0 falla el parseo cuando valen 0.
    #
    # Las variables de tema se aplican SOLO a este proceso YAD (prefijo de
    # comando), sin modificar el entorno global ni el tema de otras ventanas.
    if [ "$theme_ok" = 1 ]; then
        XDG_DATA_DIRS="$PP_THEME_DATA${XDG_DATA_DIRS:+:$XDG_DATA_DIRS}" \
        GTK_THEME="$PP_THEME_NAME" \
            yad --list --listen \
            --no-headers --no-rules-hint --no-click --search-column=0 \
            --limit=1 \
            --column="IMG:IMG" \
            --name="IdiomindPlayPresent" --class="Idiomind" \
            --title="Idiomind · Play" \
            --width="$PP_SCREEN_W" --height="$PP_SCREEN_H" \
            --fullscreen --undecorated \
            --button="!media-playback-stop!Detener":1 \
            --print-xid="$PP_DIR/xid" \
            <&9 >"$PP_DIR/yad.out" 2>"$PP_DIR/yad.err" &
    else
        yad --list --listen \
            --no-headers --no-rules-hint --no-click --search-column=0 \
            --limit=1 \
            --column="IMG:IMG" \
            --name="IdiomindPlayPresent" --class="Idiomind" \
            --title="Idiomind · Play" \
            --width="$PP_SCREEN_W" --height="$PP_SCREEN_H" \
            --fullscreen --undecorated \
            --button="!media-playback-stop!Detener":1 \
            --print-xid="$PP_DIR/xid" \
            <&9 >"$PP_DIR/yad.out" 2>"$PP_DIR/yad.err" &
    fi
    PP_PID=$!
    echo "$PP_PID" > "$PP_PID_FILE"
    PP_XID=""
    for _ in $(seq 1 20); do
        if [ -s "$PP_DIR/xid" ]; then
            PP_XID="$(cat "$PP_DIR/xid" 2>/dev/null)"
            break
        fi
        sleep 0.1
    done
    : > "$PP_ACTIVE_FLAG"

    # Vigilante: si la ventana desaparece (STOP o cierre externo) se detiene
    # Play. Con el flag "active" se distingue el cierre explicito del accidental.
    (
        while kill -0 "$PP_PID" 2>/dev/null; do
            if [ -n "$PP_XID" ] && ! xwininfo -id "$PP_XID" >/dev/null 2>&1; then
                break
            fi
            sleep 0.4
        done
        if [ -f "$PP_ACTIVE_FLAG" ]; then
            rm -f "$PP_ACTIVE_FLAG"
            "${DS:-/usr/share/idiomind}/stop.sh" 2
        fi
    ) &
    PP_MONITOR=$!
    return 0
}

play_present_update() {  # $1 target $2 source $3 icono [$4 "target" = oculta source] [$5 grmr]
    local trgt="$1" srce="$2" icon="${3:-}" mode="${4:-}" grmr="${5:-}"
    pp_is_active || return 1
    # chng.sh es un proceso independiente de bcle.sh: hay que recalcular la
    # geometria de pantalla aqui, o el lienzo queda con la anchura y los
    # spacers por defecto (arriba del todo).
    pp_screen_size

    local color canvas payload i src_color="$PP_FG_SOURCE"
    color="$(pp_target_color "$trgt")"
    canvas="$PP_DIR/canvas.png"
    [ "$mode" = "target" ] && src_color="$PP_BG"

    pp_compose "$trgt" "$srce" "$color" "$icon" "$canvas" "$src_color" "$grmr" || return 1

    # Sin FormFeed: el modelo no se vacia y TARGET no parpadea al aparecer
    # SOURCE. --limit=1 descarta la fila anterior al insertar la nueva.
    payload="$canvas"$'\n'
    pp_write_payload "$payload"
}

# Cancela la aparicion diferida de SOURCE y elimina su token. Se llama al
# cambiar de elemento, al cerrar la presentacion y al terminar chng.sh. El
# token evita que un temporizador antiguo pise al elemento siguiente.
play_present_cancel_staged() {
    if [ -n "${PP_SOURCE_PID:-}" ]; then
        kill "$PP_SOURCE_PID" 2>/dev/null
        wait "$PP_SOURCE_PID" 2>/dev/null
        PP_SOURCE_PID=""
    fi
    [ -n "${PP_DIR:-}" ] && rm -f "$PP_DIR/source_seq" 2>/dev/null
    return 0
}

# Palabra: TARGET inmediato (SOURCE oculto con el color de fondo para no
# alterar la geometria) y SOURCE a los PP_SOURCE_DELAY segundos. El audio no
# se toca ni se espera: NOTE_INTERVAL (loop) controla la nota siguiente.
play_present_update_staged() {
    local trgt="$1" srce="$2" icon="${3:-}" grmr="${4:-}" seq
    pp_is_active || return 1
    play_present_cancel_staged
    play_present_update "$trgt" "$srce" "$icon" target "$grmr" || return 1
    [ -n "$srce" ] || return 0

    seq="$(date +%s%N)-$$-$RANDOM"
    printf '%s\n' "$seq" > "$PP_DIR/source_seq" 2>/dev/null || return 0
    (
        # El hijo no hereda los traps de limpieza de chng.sh.
        trap - EXIT HUP INT TERM
        sleep "${PP_SOURCE_DELAY:-2}"
        [ "$(cat "$PP_DIR/source_seq" 2>/dev/null)" = "$seq" ] || exit 0
        [ "$(< "$PP_DT/playlck" 2>/dev/null)" != 0 ] || exit 0
        play_present_update "$trgt" "$srce" "$icon" "" "$grmr"
    ) &
    PP_SOURCE_PID=$!
    return 0
}

play_present_close() {
    pp_is_active || { pp_cleanup; return 0; }

    play_present_cancel_staged
    rm -f "$PP_ACTIVE_FLAG" 2>/dev/null
    exec 9>&- 2>/dev/null
    if [ -n "$PP_PID" ]; then
        kill "$PP_PID" 2>/dev/null
        wait "$PP_PID" 2>/dev/null
    fi
    if [ -n "$PP_MONITOR" ]; then
        kill "$PP_MONITOR" 2>/dev/null
        wait "$PP_MONITOR" 2>/dev/null
    fi
    pp_cleanup
    return 0
}

pp_ensure_screen() {
    [ "$PP_CANVAS_W" -gt 0 ] && [ "$PP_CANVAS_H" -gt 0 ] || pp_screen_size
}

# Escribe el payload en el FIFO de YAD en bloques inferiores a PIPE_BUF.
pp_write_payload() {
    local payload="$1" total=${#1} off=0
    local chunk="${PP_PIPE_CHUNK:-4000}"
    pp_yad_alive || return 1
    [ "$total" -eq 0 ] && return 0
    while [ "$off" -lt "$total" ]; do
        printf '%s' "${payload:$off:$chunk}" >&9 2>/dev/null || return 1
        off=$(( off + chunk ))
    done
    return 0
}

# Comprueba que el proceso YAD de la sesion sigue vivo.
pp_yad_alive() {
    local pid="${PP_PID:-}"
    [ -n "$pid" ] || pid="$(cat "$PP_PID_FILE" 2>/dev/null)"
    [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null
}

pp_cleanup() {
    exec 9>&- 2>/dev/null
    if [ -n "${PP_PID:-}" ]; then
        kill "$PP_PID" 2>/dev/null
        wait "$PP_PID" 2>/dev/null
    fi
    if [ -n "${PP_MONITOR:-}" ]; then
        kill "$PP_MONITOR" 2>/dev/null
        wait "$PP_MONITOR" 2>/dev/null
    fi
    rm -f "$PP_PID_FILE" "$PP_FIFO" 2>/dev/null
    [ -n "${PP_DIR:-}" ] && rm -rf "$PP_DIR" 2>/dev/null
    PP_PID=""
    PP_MONITOR=""
    PP_XID=""
}
