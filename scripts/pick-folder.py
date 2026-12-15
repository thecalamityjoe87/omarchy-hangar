#!/usr/bin/env python3
# Ask for one or more folders with the desktop's own file chooser (the XDG
# portal) and print their paths, one per line. Prints nothing if canceled.
import sys

from gi.repository import Gio, GLib

title = sys.argv[1] if len(sys.argv) > 1 else "Choose a folder"
bus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
loop = GLib.MainLoop()

# The portal answers on a request object whose path it derives from our bus
# name and this token, so the signal can be watched before the call is made.
token = "hangar%d" % GLib.random_int_range(1, 1 << 30)
request = "/org/freedesktop/portal/desktop/request/%s/%s" % (
    bus.get_unique_name()[1:].replace(".", "_"), token)


def on_response(_conn, _sender, _path, _iface, _signal, params, _data):
    code, results = params.unpack()
    if code == 0:
        for uri in results.get("uris", []):
            path = Gio.File.new_for_uri(uri).get_path()
            if path:
                print(path)
    loop.quit()


bus.signal_subscribe("org.freedesktop.portal.Desktop",
                     "org.freedesktop.portal.Request", "Response", request,
                     None, Gio.DBusSignalFlags.NONE, on_response, None)
options = {
    "handle_token": GLib.Variant("s", token),
    "directory": GLib.Variant("b", True),
    "multiple": GLib.Variant("b", True),
}
try:
    bus.call_sync("org.freedesktop.portal.Desktop",
                  "/org/freedesktop/portal/desktop",
                  "org.freedesktop.portal.FileChooser", "OpenFile",
                  GLib.Variant("(ssa{sv})", ("", title, options)),
                  None, Gio.DBusCallFlags.NONE, -1, None)
except GLib.Error as e:
    sys.exit("pick-folder: " + e.message)
loop.run()
