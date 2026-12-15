#!/usr/bin/env python3
"""Move dropped files to the Trash, but never the home folder or one holding it.

usage: trash.py [--check] PATH...

The check is made on the path that is then handed to gio, worked out the way
gio reads it: "." and ".." taken out as text, and links followed everywhere but
in the last part, since trashing a link moves the link and not what it points
to. --check only prints the paths that would go, one per line.
"""
import html
import os
import pwd
import subprocess
import sys


def resolve(path):
    """The entry a path names, or None if it isn't an absolute path."""
    if not path.startswith("/") or "\0" in path:
        return None
    path = os.path.normpath("/" + path.lstrip("/"))
    if path == "/":
        return path
    parent, name = os.path.split(path)
    return os.path.join(os.path.realpath(parent), name)


def protected_paths():
    """The home folder and every folder above it, by each of its names."""
    out = {"/"}
    for home in (os.environ.get("HOME", ""), pwd.getpwuid(os.getuid()).pw_dir):
        if not home.startswith("/"):
            continue
        for path in (os.path.normpath("/" + home.lstrip("/")), resolve(home), os.path.realpath(home)):
            while path not in out:
                out.add(path)
                path = os.path.dirname(path)
    return out


def allowed(path, protected):
    if path is None or path in protected:
        return False
    if os.path.islink(path):
        return True
    # The same folder by another name, such as a bind mount.
    for p in protected:
        try:
            if os.path.samefile(path, p):
                return False
        except OSError:
            pass
    return True


def main():
    args = sys.argv[1:]
    check = args[:1] == ["--check"]
    if check:
        args = args[1:]
    protected = protected_paths()
    failed = []
    for arg in args:
        path = resolve(arg)
        if not allowed(path, protected):
            failed.append(arg)
        elif check:
            print(path)
        elif subprocess.run(["gio", "trash", "--", path]).returncode != 0:
            failed.append(arg)
    if failed and not check:
        subprocess.run(["notify-send", "-a", "Hangar", "--", "Couldn't move to Trash",
                        html.escape("\n".join(failed), quote=False)])
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
