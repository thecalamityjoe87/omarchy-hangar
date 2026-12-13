#!/usr/bin/env python3
"""Folder listings for the dock's stacks (macOS-style folder stacks).

Usage: stack-watch.py DIR...

Prints one JSON line per listing: {"dir": DIR, "items": [...]}, once at
start for every DIR and again whenever something in it changes (debounced).
Each item: n name, p path, d is-folder, m modified, a added (birth time
where the filesystem records it, else the later of modified/changed), t
content type (guessed from the name, no sniffing), i icon names for that
type, th the freedesktop thumbnail if one exists.

A line "list<TAB>PATH" on stdin asks for a one-off listing of PATH (a
subfolder the popup navigated into); its answer carries "once": true.
Hidden files are left out, as file managers do by default.
"""

import json
import os
import sys

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

ATTRS = ",".join([
    "standard::name", "standard::type", "standard::is-hidden", "standard::is-backup",
    "standard::fast-content-type", "time::modified", "time::created", "time::changed",
    "thumbnail::path",
])
LIMIT = 2000


def listing(path):
    out = []
    try:
        en = Gio.File.new_for_path(path).enumerate_children(ATTRS, Gio.FileQueryInfoFlags.NONE, None)
    except GLib.Error:
        return out
    for info in en:
        if info.get_is_hidden() or info.get_is_backup():
            continue
        name = info.get_name()
        is_dir = info.get_file_type() == Gio.FileType.DIRECTORY
        ctype = "inode/directory" if is_dir else (info.get_attribute_string("standard::fast-content-type") or "")
        mtime = info.get_attribute_uint64("time::modified")
        created = info.get_attribute_uint64("time::created") if info.has_attribute("time::created") else 0
        changed = info.get_attribute_uint64("time::changed")
        icons = []
        if ctype:
            icon = Gio.content_type_get_icon(ctype)
            if isinstance(icon, Gio.ThemedIcon):
                icons = [n for n in icon.get_names() if not n.endswith("-symbolic")]
        out.append({
            "n": name,
            "p": os.path.join(path, name),
            "d": is_dir,
            "m": mtime,
            "a": created or max(mtime, changed),
            "t": ctype,
            "i": icons,
            "th": info.get_attribute_byte_string("thumbnail::path") or "",
        })
    en.close(None)
    out.sort(key=lambda e: e["a"], reverse=True)
    return out[:LIMIT]


def emit(path, once=False):
    msg = {"dir": path, "items": listing(path)}
    if once:
        msg["once"] = True
    sys.stdout.write(json.dumps(msg, separators=(",", ":")) + "\n")
    sys.stdout.flush()


pending = {}
monitors = []


def schedule(path):
    if path in pending:
        GLib.source_remove(pending[path])

    def fire():
        pending.pop(path, None)
        emit(path)
        return False

    pending[path] = GLib.timeout_add(250, fire)


def watch(path):
    emit(path)
    # Watch the parent too: a folder that doesn't exist yet (or is replaced)
    # still gets picked up once it appears.
    for target in (path, os.path.dirname(path.rstrip("/")) or "/"):
        try:
            mon = Gio.File.new_for_path(target).monitor_directory(Gio.FileMonitorFlags.WATCH_MOVES, None)
        except GLib.Error:
            continue
        if target == path:
            mon.connect("changed", lambda *_: schedule(path))
        else:
            name = os.path.basename(path.rstrip("/"))

            def parent_changed(_m, f, other, _ev, name=name):
                names = {x.get_basename() for x in (f, other) if x is not None}
                if name in names:
                    schedule(path)

            mon.connect("changed", parent_changed)
        monitors.append(mon)


def on_stdin(fd, cond):
    if cond & (GLib.IO_HUP | GLib.IO_ERR):
        loop.quit()
        return False
    line = sys.stdin.readline()
    if not line:
        loop.quit()
        return False
    cmd, _, arg = line.rstrip("\n").partition("\t")
    if cmd == "list" and arg:
        emit(arg, once=True)
    return True


for d in sys.argv[1:]:
    watch(os.path.abspath(os.path.expanduser(d)))

loop = GLib.MainLoop()
GLib.io_add_watch(sys.stdin.fileno(), GLib.PRIORITY_DEFAULT, GLib.IO_IN | GLib.IO_HUP | GLib.IO_ERR, on_stdin)
loop.run()
