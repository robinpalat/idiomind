#!/bin/bash
# -*- ENCODING: UTF-8 -*-

# 0 Play / To Practice (current topic) | tpc.sh
# 1 To review (new) | main.sh
# 2 Need review (new) | main.sh
# 3 To review | main.sh
# 4 Need review | main.sh
# 5 To practice | update_lists.sh
# 6 Back to practice | update_lists.sh
# 7 Finalize Review | main.sh
# 8 Resume Practice | strt.sh
# 9 Reserved (no producer/consumer)

source /usr/share/idiomind/default/c.conf
source "$DS/ifs/cmns.sh"
source "$DS/default/sets.cfg"
echo -e "\n--- updating tasks..."

# Visibilidad por grupo, no límite global. Cada grupo conserva su orden de
# prioridad y aporta como máximo TASKS_GROUP_MAX tareas. No se borra ningún
# topic, lista ni dato del usuario.
#
# Grupos core: getting_started, play, to_practice, review (T1-T4),
# resume_practice (T8), back_to_practice (T6), finalize_review (T7).
# Cada addon con tareas forma su propio grupo: addon:<nombre>.
TASKS_GROUP_MAX="${TASKS_GROUP_MAX:-${tasks_group_max:-5}}"
case "$TASKS_GROUP_MAX" in ''|*[!0-9]*|0) TASKS_GROUP_MAX=5 ;; esac

l1="$(gettext "To Review:") "
l2="[!] $(gettext "To Review:") "
l3="$(gettext "To Review:") "
l4="[!] $(gettext "To Review:") "
l5="$(gettext "To Practice:") "
l6="$(gettext "Back to Practice:") "
l7="$(gettext "Finalize Review:") "
l8="$(gettext "Resume Practice:") "

declare -A mast_set=()
while IFS= read -r _mast; do
    [ -n "${_mast}" ] && mast_set["${_mast}"]=1
done < <(cdb "${shrdb}" 5 T10)
f="$DT/tasks.tmp"
raw="$f.groups"
cleanups "$f" "$f.cut" "$raw" "$DT/tasks"
: > "$raw"

# Añade una tarea con su grupo. Las tareas core conservan el mismo echo -e
# que usaba la generación original; las de addons se copian literalmente.
task_add() {
    printf '%s\t' "$1" >> "$raw"
    echo -e "$2" >> "$raw"
}

task_add_raw() {
    printf '%s\t%s\n' "$1" "$2" >> "$raw"
}

if [ -f $DT/tasks_init ]; then
	task_add_raw getting_started "$(gettext "Learn how to use Idiomind")"
	if [ $(stat -c %Y $DT/tasks_init) -lt $(date -d '3 days ago' +%s) ]; then
		cleanups $DT/tasks_init
	fi
fi

#current topic
if [ -n "${tpc}" ]; then
	if [ -z "${mast_set[${tpc}]:-}" ]; then
		export -f tpc_db
		if [ "$(tpc_db 5 learning | wc -l)" -gt 0 ];then
			task_add play "$(gettext "Play"): $tpc"
			task_add to_practice "$(gettext "To Practice:") $tpc"
		fi
	fi
fi

## topics
while read -r tpc_in_list; do
    [ -n "${tpc_in_list}" ] && task_add review "$l1$tpc_in_list"
done < <(cdb "${shrdb}" 5 T1 |tac)

## practice
while read -r tpc_in_list; do
    if [ -n "${tpc_in_list}" ] && [ "${tpc_in_list}" != "${tpc}" ] && [ -z "${mast_set[${tpc_in_list}]:-}" ]; then
    task_add resume_practice "$l8$tpc_in_list"; fi
done < <(cdb "${shrdb}" 5 T8 |tac)
while read -r tpc_in_list; do
    if [ -n "${tpc_in_list}" ] && [ "${tpc_in_list}" != "${tpc}" ] && [ -z "${mast_set[${tpc_in_list}]:-}" ]; then
    task_add back_to_practice "$l6$tpc_in_list"; fi
done < <(cdb "${shrdb}" 5 T6 |tac)
while read -r tpc_in_list; do
    if [ -n "${tpc_in_list}" ] && [ "${tpc_in_list}" != "${tpc}" ] && [ -z "${mast_set[${tpc_in_list}]:-}" ]; then
    task_add to_practice "$l5$tpc_in_list"; fi
done < <(cdb "${shrdb}" 5 T5 |tac)

## topics
while read -r tpc_in_list; do
    if [ -n "${tpc_in_list}" ]; then
    task_add review "$l2$tpc_in_list"; fi
done < <(cdb "${shrdb}" 5 T2 |tac)
while read -r tpc_in_list; do
    if [ -n "${tpc_in_list}" ] && [ "${tpc_in_list}" != "${tpc}" ]; then
     task_add review "$l3$tpc_in_list"; fi
done < <(cdb "${shrdb}" 5 T3 |tac)
while read -r tpc_in_list; do
    if [ -n "${tpc_in_list}" ] && [ "${tpc_in_list}" != "${tpc}" ]; then
    task_add review "$l4$tpc_in_list"; fi
done < <(cdb "${shrdb}" 5 T4 |tac)

while read -r tpc_in_list; do
    if [ -n "${tpc_in_list}" ] && [ "${tpc_in_list}" != "${tpc}" ]; then
    task_add finalize_review "$l7$tpc_in_list"; fi
done < <(cdb "${shrdb}" 5 T7 |tac)

## addons (cada addon conserva su propio grupo)
while read -r addon; do
    if [ -e "$DC_a/$addon${tlng}_tsk" ]; then
        while IFS= read -r task_line; do
            task_add_raw "addon:$addon" "$task_line"
        done < <(tac "$DC_a/$addon${tlng}_tsk")
    fi
done < "$DS_a/menu_list"

# Selecciona como máximo TASKS_GROUP_MAX tareas por grupo, conservando el
# orden global de prioridad ya construido. Las tareas excedentes no se borran
# de sus fuentes: solo no se muestran en esta lista temporal.
: > "$f"
declare -A task_group_count=()
while IFS=$'\t' read -r task_group task_line || [ -n "${task_group:-}" ]; do
    [ -n "${task_line:-}" ] || continue
    group_n="${task_group_count[$task_group]:-0}"
    if [ "$group_n" -lt "$TASKS_GROUP_MAX" ]; then
        printf '%s\n' "$task_line" >> "$f"
        task_group_count[$task_group]=$((group_n + 1))
    fi
done < "$raw"

rm -f "$raw"
mv -f "$f" "$DT/tasks"

echo -e "\ttasks ok\n"

exit 0
