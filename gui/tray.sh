#!/usr/bin/env bash

source /usr/share/idiomind/default/c.conf

SELF=$(readlink -f "${BASH_SOURCE[0]}")


playlck="$DT/playlck"
tasks_file="$DT/tasks"
tpc_file="$DC_s/tpc"            

lbl1=${lbl1:-Add}
lbl2=${lbl2:-Play}
lbl3=${lbl3:-Stop}
lbl5=${lbl5:-Topics}
lbl8=${lbl8:-Quit}
lbl9=${lbl9:-Tasks}


RT="${XDG_RUNTIME_DIR:-/tmp}/idiomind-tray-$UID"

set_forced() {                 
    printf '%s' "$1" > "$RT.force"
    [[ -r $RT.pid ]] && kill -USR1 "$(<"$RT.pid")" 2>/dev/null
}


if [[ $1 == --do ]]; then
    case $2 in
        home)   idiomind topic >/dev/null 2>&1 & ;;
        add)    "$DS/add.sh" new_items >/dev/null 2>&1 & ;;
        topics) "$DS/chng.sh" >/dev/null 2>&1 & ;;
        play)   set_forced 0; "$DS/bcle.sh" >/dev/null 2>&1 & ;;
        stop)   set_forced 1; "$DS/stop.sh" 2 >/dev/null 2>&1 & ;;
        tasks)  # pseudo-submenú: lista emergente
                [[ -r $tasks_file ]] || exit 0
                declare -F show_tasks_menu >/dev/null 2>&1 || source "$DS/ifs/tls.sh"
                show_tasks_menu tray
                ;;
        task)   
                t=$(printf '%s' "$3" | base64 -d 2>/dev/null)
                [[ -n $t ]] && "$DS/ifs/tasks.sh" "$t" >/dev/null 2>&1 & ;;
        quit)
            "$DS/stop.sh" 1 >/dev/null 2>&1 &
            [[ -r $RT.pid ]] && kill "$(<"$RT.pid")" 2>/dev/null
            [[ -r $DT/tray.pid ]] && kill "$(<"$DT/tray.pid")" 2>/dev/null
            ;;
    esac
    exit 0
fi


command -v python3 >/dev/null 2>&1 || {
    echo "Idiomind tray: python3 no está instalado" >&2
    exit 1
}

# Valores ya resueltos por Idiomind (incluye traducciones de itray).
export IDIOMIND_TRAY_SELF="$SELF"
export IDIOMIND_TRAY_RUNTIME="$RT"
export IDIOMIND_TRAY_DT="$DT"
export IDIOMIND_TRAY_DS="$DS"
export IDIOMIND_TRAY_TASKS_FILE="$tasks_file"
export IDIOMIND_TRAY_TPC_FILE="$tpc_file"
export IDIOMIND_TRAY_PLAYLOCK="$playlck"
export lbl1 lbl2 lbl3 lbl5 lbl8 lbl9
[[ -n $TRAY_DEBUG ]] && export IDIOMIND_TRAY_DEBUG=1

python3 - "$@" <<'PYTHON_IDIOMIND_TRAY'
# -*- coding: utf-8 -*-
#
# System Tray de Idiomind: PyGObject + GTK3 + Ayatana AppIndicator3.
#
# Este bloque solo implementa la interfaz del icono y del menú. Toda la
# lógica funcional sigue ejecutándose en los scripts Bash existentes a
# través del despachador `tray.sh --do ...`.

import atexit
import base64
import hashlib
import os
import sys

try:
    import gi
    gi.require_version("Gtk", "3.0")
    gi.require_version("AyatanaAppIndicator3", "0.1")
    from gi.repository import AyatanaAppIndicator3, Gio, GLib, Gtk
except (ImportError, ValueError) as exc:
    print("Idiomind tray: no se pudo cargar GTK3/Ayatana AppIndicator3: %s"
          % exc, file=sys.stderr)
    sys.exit(1)


def env(name, default=""):
    value = os.environ.get(name, "")
    return value if value else default


DEBUG = bool(os.environ.get("IDIOMIND_TRAY_DEBUG"))

SELF = env("IDIOMIND_TRAY_SELF")
RT = env("IDIOMIND_TRAY_RUNTIME")
DS = env("IDIOMIND_TRAY_DS")
DT = env("IDIOMIND_TRAY_DT")
TASKS_FILE = env("IDIOMIND_TRAY_TASKS_FILE")
TPC_FILE = env("IDIOMIND_TRAY_TPC_FILE")
PLAYLOCK = env("IDIOMIND_TRAY_PLAYLOCK")

RT_PID = RT + ".pid" if RT else ""
FORCE_FILE = RT + ".force" if RT else ""
TRAY_STATE = os.path.join(DT, "tray.pid") if DT else ""

LBL1 = env("lbl1", "Add")
LBL2 = env("lbl2", "Play")
LBL3 = env("lbl3", "Stop")
LBL5 = env("lbl5", "Topics")
LBL8 = env("lbl8", "Quit")
LBL9 = env("lbl9", "Tasks")


def read_bytes(path):
    try:
        with open(path, "rb") as fh:
            return fh.read()
    except OSError:
        return None


def read_text(path):
    data = read_bytes(path)
    if data is None:
        return None
    return data.decode("utf-8", "replace")


def first_line(path):
    data = read_text(path)
    if data is None:
        return ""
    return data.split("\n", 1)[0]


def playlock_signature():
    data = read_bytes(PLAYLOCK)
    if data is None:
        return "none"
    return hashlib.sha1(data).hexdigest()


def read_tasks():
    if not DT:
        return None
    try:
        size = os.stat(TASKS_FILE).st_size
    except OSError:
        return None
    if size <= 0:
        return None
    data = read_bytes(TASKS_FILE)
    if data is None:
        return None
    tasks = []
    for raw in data.split(b"\n"):
        if raw == b"":
            continue
        tasks.append((raw.decode("utf-8", "replace"), raw))
    return tasks


forced = None
force_sig = None


def get_status():
    global forced, force_sig

    stts = 1
    data = read_bytes(PLAYLOCK)
    if data is not None:
        for line in data.split(b"\n"):
            if line == b"0":
                stts = 1
            elif line != b"":
                stts = 0

    if forced is not None:
        if playlock_signature() == force_sig:
            stts = forced
        else:
            forced = None
            force_sig = None

    return stts


def snapshot():
    return get_status(), first_line(TPC_FILE), read_tasks()


def write_pid(path):
    if not path:
        return
    try:
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(str(os.getpid()))
    except OSError:
        pass


def spawn_action(action, arg=None):
    argv = [SELF, "--do", action] if os.access(SELF, os.X_OK) \
        else ["/bin/bash", SELF, "--do", action]
    if arg is not None:
        argv.append(arg)
    try:
        import subprocess
        subprocess.Popen(argv,
                         stdin=subprocess.DEVNULL,
                         stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL,
                         close_fds=True)
    except OSError as exc:
        print("Idiomind tray: no se pudo ejecutar %s: %s" % (action, exc),
              file=sys.stderr)


def on_activate(_widget, action, arg):
    spawn_action(action, arg)
    if action == "quit":
        # El despachador Bash termina este proceso; este temporizador es
        # únicamente una salida ordenada si la señal no llega.
        GLib.timeout_add(300, Gtk.main_quit)


def make_item(text, action, arg=None, icon=None):
    if icon:
        item = Gtk.ImageMenuItem.new_with_label(text)
        item.set_image(Gtk.Image.new_from_icon_name(icon, Gtk.IconSize.MENU))
    else:
        item = Gtk.MenuItem.new_with_label(text)
    item.set_use_underline(False)
    item.connect("activate", on_activate, action, arg)
    return item


def build_menu(state):
    stts, topic, tasks = state

    menu = Gtk.Menu()
    menu.append(make_item(LBL1, "add"))

    if stts == 0:
        menu.append(make_item(LBL3, "stop"))
    else:
        menu.append(make_item(LBL2, "play"))

    if topic:
        menu.append(make_item(topic, "home", icon="go-home"))

    if tasks is not None:
        tasks_item = Gtk.MenuItem.new_with_label(LBL9)
        tasks_item.set_use_underline(False)
        submenu = Gtk.Menu()
        for text, raw in tasks:
            child = Gtk.MenuItem.new_with_label(text)
            child.set_use_underline(False)
            encoded = base64.b64encode(raw).decode("ascii")
            child.connect("activate", on_activate, "task", encoded)
            submenu.append(child)
        tasks_item.set_submenu(submenu)
        menu.append(tasks_item)

    menu.append(Gtk.SeparatorMenuItem())
    menu.append(make_item(LBL5, "topics"))
    menu.append(Gtk.SeparatorMenuItem())
    menu.append(make_item(LBL8, "quit"))

    menu.show_all()
    return menu


def choose_icon():
    name = "idiomind"
    theme = Gtk.IconTheme.get_default()
    try:
        if theme.lookup_icon(name, 22, 0) is not None:
            return name
    except (GLib.Error, AttributeError):
        pass
    if DS:
        fallback = os.path.join(DS, "images", "idiomind.png")
        if os.path.isfile(fallback):
            return fallback
    if SELF:
        fallback = os.path.join(os.path.dirname(os.path.dirname(SELF)),
                                "images", "idiomind.png")
        if os.path.isfile(fallback):
            return fallback
    return name


indicator = AyatanaAppIndicator3.Indicator.new(
    "idiomind",
    choose_icon(),
    AyatanaAppIndicator3.IndicatorCategory.APPLICATION_STATUS)
indicator.set_title("Idiomind")
indicator.set_status(AyatanaAppIndicator3.IndicatorStatus.ACTIVE)

current_menu = None
last_signature = object()
refresh_pending = False
monitors = []
monitored_paths = set()


def refresh_menu(force=False):
    global current_menu, last_signature

    state = snapshot()
    tasks = state[2]
    signature = (state[0], state[1],
                 None if tasks is None else tuple(tasks))
    if not force and signature == last_signature:
        return
    last_signature = signature

    current_menu = build_menu(state)
    indicator.set_menu(current_menu)
    current_menu.show_all()

    if DEBUG:
        stts, topic, tasks = state
        print("--- menú actualizado", file=sys.stderr)
        print("%s!add" % LBL1, file=sys.stderr)
        print("%s!%s" % (LBL3 if stts == 0 else LBL2,
                         "stop" if stts == 0 else "play"), file=sys.stderr)
        if topic:
            print("%s!home" % topic, file=sys.stderr)
        if tasks is not None:
            print("%s!submenu" % LBL9, file=sys.stderr)
            for text, _raw in tasks:
                print("    %s!task" % text, file=sys.stderr)
        print("---", file=sys.stderr)
        print("%s!topics" % LBL5, file=sys.stderr)
        print("---", file=sys.stderr)
        print("%s!quit" % LBL8, file=sys.stderr)


def on_fs_change(*_args):
    global refresh_pending
    if refresh_pending:
        return
    refresh_pending = True
    GLib.timeout_add(120, delayed_refresh)


def delayed_refresh():
    global refresh_pending
    refresh_pending = False
    refresh_menu()
    return False


def ensure_monitors():
    paths = []
    if DT:
        paths.append(DT)
    if TPC_FILE:
        paths.append(os.path.dirname(TPC_FILE))

    for path in paths:
        if not path or path in monitored_paths or not os.path.isdir(path):
            continue
        try:
            monitor = Gio.File.new_for_path(path).monitor_directory(
                Gio.FileMonitorFlags.NONE, None)
        except GLib.Error:
            continue
        monitor.connect("changed", on_fs_change)
        monitors.append(monitor)
        monitored_paths.add(path)


def poll_tick():
    ensure_monitors()
    refresh_menu()
    return True


def handle_usr1():
    global forced, force_sig

    data = read_text(FORCE_FILE)
    if data is not None:
        try:
            os.remove(FORCE_FILE)
        except OSError:
            pass
        value = data.strip()
        forced = 0 if value == "0" else 1 if value == "1" else None
        force_sig = playlock_signature()

    refresh_menu()
    return True


def request_quit():
    Gtk.main_quit()
    return False


def cleanup():
    for path in (RT_PID, FORCE_FILE):
        if path:
            try:
                os.remove(path)
            except OSError:
                pass
    if TRAY_STATE:
        try:
            with open(TRAY_STATE, "r", encoding="utf-8") as fh:
                pid = fh.read().strip()
            if pid == str(os.getpid()):
                os.remove(TRAY_STATE)
        except OSError:
            pass
    for monitor in monitors:
        monitor.cancel()


atexit.register(cleanup)
GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, 10, handle_usr1)   # SIGUSR1
GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, 15, request_quit) # SIGTERM
GLib.unix_signal_add(GLib.PRIORITY_DEFAULT, 2, request_quit)  # SIGINT

write_pid(RT_PID)
write_pid(TRAY_STATE)

ensure_monitors()
refresh_menu(force=True)
GLib.timeout_add_seconds(1, poll_tick)

Gtk.main()
PYTHON_IDIOMIND_TRAY
