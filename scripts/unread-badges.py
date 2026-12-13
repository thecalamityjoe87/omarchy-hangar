#!/usr/bin/env python3
# Unread badges for the dock: listens on the session bus for the Unity
# LauncherEntry API (com.canonical.Unity.LauncherEntry.Update), the de-facto
# Linux standard that Plank, Dash to Dock and KDE's task manager also read.
# Telegram, KDE apps, Thunderbird add-ons, Electron apps (app.setBadgeCount)
# and others send it.
#
# Prints one line per change:  <desktop-id>\t<count>\t<urgent 0|1>
# A count of 0 means no badge. When an app leaves the bus its badges clear.
#
# Some apps only send updates when something owns com.canonical.Unity, so
# the name is claimed when free (never taken from another owner).
import sys

from gi.repository import Gio, GLib

bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)

# desktop id -> (count, urgent, sender)
state = {}


def emit(app, count, urgent):
    sys.stdout.write("%s\t%d\t%d\n" % (app, count, 1 if urgent else 0))
    sys.stdout.flush()


def app_id(uri):
    uri = str(uri or "")
    if uri.startswith("application://"):
        uri = uri[len("application://"):]
    if uri.endswith(".desktop"):
        uri = uri[: -len(".desktop")]
    return uri


def on_update(_conn, sender, _path, _iface, _signal, params, _data):
    uri, props = params.unpack()
    app = app_id(uri)
    if not app:
        return
    count, urgent, _ = state.get(app, (0, False, sender))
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
    prev = state.get(app)
    state[app] = (count, urgent, sender)
    if prev is None or prev[0] != count or prev[1] != urgent:
        emit(app, count, urgent)


def on_owner_changed(_conn, _sender, _path, _iface, _signal, params, _data):
    name, _old, new = params.unpack()
    if new or not name.startswith(":"):
        return
    for app, (count, urgent, sender) in list(state.items()):
        if sender == name:
            del state[app]
            if count or urgent:
                emit(app, 0, False)


bus.signal_subscribe(None, "com.canonical.Unity.LauncherEntry", "Update",
                     None, None, Gio.DBusSignalFlags.NONE, on_update, None)
bus.signal_subscribe("org.freedesktop.DBus", "org.freedesktop.DBus",
                     "NameOwnerChanged", "/org/freedesktop/DBus", None,
                     Gio.DBusSignalFlags.NONE, on_owner_changed, None)
Gio.bus_own_name_on_connection(bus, "com.canonical.Unity",
                               Gio.BusNameOwnerFlags.DO_NOT_QUEUE, None, None)

GLib.MainLoop().run()
