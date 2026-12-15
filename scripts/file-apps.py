#!/usr/bin/env python3
# Print the desktop id of every app that opens files, one per line: the
# apps a file can be dropped on in the dock. Quickshell's DesktopEntry
# doesn't expose MimeType, hence this.
#
# An app qualifies when its Exec takes files (%f %F %u %U) and it declares
# some type that isn't just a link scheme. Spotify's %U, for one, is only for
# spotify: links. Without any MimeType, only an explicit %f or %F counts. An
# Exec with no field code never does: the launcher would append the file as a
# plain argument, which a terminal would run.
import os
import re


def entry(path):
    keys = {}
    inside = False
    try:
        with open(path, encoding="utf-8", errors="replace") as f:
            for line in f:
                line = line.strip()
                if line.startswith("["):
                    if inside:
                        break
                    inside = line == "[Desktop Entry]"
                elif inside and "=" in line and not line.startswith("#"):
                    k, v = line.split("=", 1)
                    keys[k.strip()] = v.strip()
    except OSError:
        pass
    return keys


def opens_files(keys):
    if keys.get("Hidden", "").lower() == "true":
        return False
    codes = re.findall(r"%([a-zA-Z%])", keys.get("Exec", ""))
    types = [t.strip() for t in keys.get("MimeType", "").split(";") if t.strip()]
    if not types:
        return "f" in codes or "F" in codes
    return (any(c in "fFuU" for c in codes)
            and any(not t.startswith("x-scheme-handler/") for t in types))


dirs = [os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")]
dirs += (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")

seen = set()
for base in dirs:
    if not base:
        continue
    root = os.path.join(base, "applications")
    for folder, _, files in os.walk(root):
        for name in files:
            if not name.endswith(".desktop"):
                continue
            path = os.path.join(folder, name)
            # A subfolder is part of the id, joined with dashes.
            app = os.path.relpath(path, root)[: -len(".desktop")].replace("/", "-")
            if app in seen:
                continue   # an earlier dir's file overrides this one
            seen.add(app)
            if opens_files(entry(path)):
                print(app)
