#!/usr/bin/env python3
# Unread badges and progress bars for the dock: listens on the session bus for the Unity
# LauncherEntry API (com.canonical.Unity.LauncherEntry.Update), the de-facto
# Linux standard that Plank, Dash to Dock and KDE's task manager also read.
# Telegram, KDE apps, Thunderbird add-ons, Electron apps (app.setBadgeCount)
# and others send it.
#
# Prints one line per change:
#   <desktop-id>\t<count>\t<urgent 0|1>\t<progress 0-100, or -1 for none>
# A count of 0 means no badge. When an app leaves the bus its badges clear.
#
# Some apps only send updates when something owns com.canonical.Unity, so
# the name is claimed when free (never taken from another owner).
import sys

from gi.repository import Gio, GLib

bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)

# desktop id -> (count, urgent, percent, sender)
state = {}
# desktop id -> [progress 0-1, progress-visible or None if never said]
progress = {}


def emit(app, count, urgent, percent):
    sys.stdout.write("%s\t%d\t%d\t%d\n" % (app, count, 1 if urgent else 0, percent))
    sys.stdout.flush()


def app_id(uri):
    uri = str(uri or "")
    if uri.startswith("application://"):
        uri = uri[len("application://"):]
    if uri.endswith(".desktop"):
        uri = uri[: -len(".desktop")]
    return uri


# Whole percent, so a fast download doesn't redraw the dock for every chunk.
# The API sends properties one at a time, so each is remembered. An app that
# never sends progress-visible shows its bar while it is partway.
def percent_for(app, props):
    p = progress.setdefault(app, [0.0, None])
    if "progress" in props:
        value = float(props["progress"])
        p[0] = min(1.0, max(0.0, value)) if value == value else 0.0
    if "progress-visible" in props:
        p[1] = bool(props["progress-visible"])
    shown = p[1] if p[1] is not None else 0 < p[0] < 1
    return int(p[0] * 100) if shown else -1


def on_update(_conn, sender, _path, _iface, _signal, params, _data):
    uri, props = params.unpack()
    app = app_id(uri)
    if not app:
        return
    count, urgent, _, _ = state.get(app, (0, False, -1, sender))
    shown = count > 0
    if "count" in props:
        count = max(0, int(props["count"]))
    if "count-visible" in props:
        shown = bool(props["count-visible"])
    elif "count" in props:
        shown = count > 0
    if "urgent" in props:
        urgent = bool(props["urgent"])
    count = count if shown else 0
    percent = percent_for(app, props)
    prev = state.get(app)
    state[app] = (count, urgent, percent, sender)
    if prev is None or prev[:3] != (count, urgent, percent):
        emit(app, count, urgent, percent)


def on_owner_changed(_conn, _sender, _path, _iface, _signal, params, _data):
    name, _old, new = params.unpack()
    if new or not name.startswith(":"):
        return
    for app, (count, urgent, percent, sender) in list(state.items()):
        if sender == name:
            del state[app]
            progress.pop(app, None)
            if count or urgent or percent >= 0:
                emit(app, 0, False, -1)


bus.signal_subscribe(None, "com.canonical.Unity.LauncherEntry", "Update",
                     None, None, Gio.DBusSignalFlags.NONE, on_update, None)
bus.signal_subscribe("org.freedesktop.DBus", "org.freedesktop.DBus",
                     "NameOwnerChanged", "/org/freedesktop/DBus", None,
                     Gio.DBusSignalFlags.NONE, on_owner_changed, None)
Gio.bus_own_name_on_connection(bus, "com.canonical.Unity",
                               Gio.BusNameOwnerFlags.DO_NOT_QUEUE, None, None)

GLib.MainLoop().run()
