# Hangar

![Hangar, revealed over the current theme's wallpaper](preview.png)

> Maintained by [thecalamityjoe87](https://github.com/thecalamityjoe87).
> Hangar began as a fork of [Robin Fuller's omarchy-dock](https://github.com/Robindfuller/omarchy-dock),
> and all credit for the original dock goes to him. On top of it, Hangar
> adds a glass style, intellihide, a built-in app grid and trash, folder
> stacks, magnification, minimize support and quieter window previews.
>
> **Renamed in 2.7.0.** The repo is now `omarchy-hangar` and the plugin id is
> `thecalamityjoe87.hangar` (it was `thecalamityjoe87.dock`, and before 2.5.0
> `rdf.dock`, the original's id). The configurator is now
> `omarchy-hangar-config` and the Hyprland file `hypr/hangar.lua`. If you
> installed an earlier version, run `./install.sh --migrate` to copy your
> settings over and drop the old links and `hyprland.lua` require, and change any IPC calls
> (`omarchy-shell thecalamityjoe87.dock …`, `ipc = "thecalamityjoe87.dock.apps"`)
> to the new id.

A macOS-style dock for the [Omarchy](https://omarchy.org/) shell. Hover the
bottom edge of the screen and it slides up; move away and it hides again.
It can live on any edge — bottom, top, or vertical against the left or
right — aligned to the start, center, or end of that edge (`edge`/`align`,
or "Position on screen" in the configurator).

Two sections: **pinned** launchers on the left (glyphs or app icons, themed
tiles), and — after an automatic divider — every **running app that isn't
pinned**, derived live from the compositor and never written to config.
Anything running carries an accent indicator; clicking it focuses its most
recent window, wherever it is. Right-click (or click-and-hold, for
trackpads) for the app's own **Desktop Actions** (its `.desktop` jump list —
a browser's private window, a launcher's saved hosts…), then New Window,
Pin/Unpin, per-window focus, and Close; **Click Opens…** makes one of those
actions what a plain click on the icon runs. A click-and-hold can carry
straight on into the menu: keep the button down, slide up onto the row you
want and release there — same as clicking it. Let go on the icon instead
and the menu just stays up. An app whose list changes at
runtime can simply rewrite its `.desktop` file; the menu picks it up on
the next open. Hover a running app for the pin badge; drag
icons to reorder, and drag across the divider to pin or unpin. App icons
can be colorized to the theme accent so arbitrary apps sit next to your
curated glyphs as one set.

Drop files on an app's icon to open them in it. Apps that don't open files,
such as a terminal or a music player, refuse the drop.

Multiple windows of one app collapse to a single icon; the running marker
shows one dot or dash per window, up to three.
Holding the pointer over a running icon for a beat opens a vertical stack of
**live window previews** — even for a single window — click one to focus it,
or hit the close badge on a preview to close that window. Once a stack is
up it follows the pointer along the dock, taskbar-style, and folds when you
drift away. Set `hoverActivate: true` to focus windows as you hover the
stack, full macOS style (off by default: hover-focus steals focus from
wherever you were typing).

The right-click menu dismisses like every other shell popup: click
anywhere else or pick a row. Hovering another icon dismisses it too, so a
menu opened by mistake never needs a trip off the dock.

It ships as a third-party Quickshell plugin (`thecalamityjoe87.hangar`) plus a settings
GUI (right-click → Hangar Settings…, or double-click the dock background)
and a terminal configurator, `omarchy-hangar-config`.

The settings GUI is drawn with the shell's own controls and has two tabs.
**Items** lists everything pinned — add an app (searchable), a command or a
divider, reorder with the arrows or ↑/↓, and edit the selected item on the
right: name, what it opens, what a click runs, icon or glyph, color, size,
a "only show while" command and the window class it matches. **Dock**
holds the dock-wide settings in sections (position, size, look, running
apps, show and hide), each with a reset-to-default button. Everything
saves as you go; Undo puts back an item you edited or removed.

## Requirements

- Omarchy (Hyprland + the Quickshell-based `omarchy-shell`)
- `jq` and `gum` — used by the configurator
- `inotify-tools` — only for `scripts/dev-watch.sh`

## Install

```bash
omarchy plugin add https://github.com/thecalamityjoe87/omarchy-hangar --enable
```

That's the whole install: the repo root is the plugin. The dock appears
with an empty pinned section and your running apps; right-click any of
them to pin, or open the settings GUI (right-click → Hangar Settings…).
Two optional extras the plugin manager doesn't do:

- **Blur behind the dock** — copy [hypr/hangar.lua](hypr/hangar.lua) to
  `~/.config/hypr/hangar.lua` and add
  `pcall(require, "hypr.hangar")` to `~/.config/hypr/hyprland.lua`.
- **The configurator on your PATH** — the dock always runs its bundled
  copy, but for terminal use link it:
  `ln -s ~/.config/omarchy/plugins/thecalamityjoe87.hangar/bin/omarchy-hangar-config ~/.local/bin/`

### From a checkout

```bash
git clone https://github.com/thecalamityjoe87/omarchy-hangar ~/src/omarchy-hangar
cd ~/src/omarchy-hangar
./install.sh
```

`install.sh` is idempotent and takes `--dry-run` if you want to see the plan
first. It only changes what Hangar owns on its own: links into this
checkout, the `hypr.hangar` require it adds, and its own `shell.json` entry.
A file or link that something else put in its way is left alone with a
warning; `--force` moves it aside to a `.bak` file instead. It:

| Step | Destination |
|------|-------------|
| Links the plugin | `~/.config/omarchy/plugins/thecalamityjoe87.hangar` → the checkout |
| Links the configurator | `~/.local/bin/omarchy-hangar-config` → `bin/` |
| Links the Hyprland settings | `~/.config/hypr/hangar.lua` → `hypr/hangar.lua` |
| Adds `pcall(require, "hypr.hangar")` | `~/.config/hypr/hyprland.lua` |
| Seeds a starter dock entry | `~/.config/omarchy/shell.json` |

Everything except `shell.json` is a symlink back into this checkout, so this
repo stays the single source of truth — edit here, commit here. `shell.json`
is shared with the rest of the shell, so Hangar never writes its entry into
it behind the shell's back; see [How settings are saved](#how-settings-are-saved).

An existing dock entry is never overwritten; re-running the installer leaves
your settings alone unless you pass `--replace-config`.

Coming from the original dock (`rdf.dock`) or a Hangar older than 2.7.0
(`thecalamityjoe87.dock`)? Nothing is carried over without asking: the
installer tells you what it found, and `./install.sh --migrate` copies those
settings to Hangar. An `rdf.dock` entry is copied, not moved, so a copy of
the original dock installed alongside keeps its settings, links and
`hypr.dock` import. Only an old require that this checkout itself installed
is removed.

The `pcall` on the Hyprland require is deliberate: if this checkout is
deleted, the config degrades to "no blur behind the dock" rather than taking
down the whole Hyprland config with a missing-module error.

## Configure

```bash
omarchy-hangar-config      # or right-click the dock
```

Changes show up immediately, no restart.

### How settings are saved

Hangar's settings are its entry in `~/.config/omarchy/shell.json`, a file
the whole shell shares. While the shell runs, it is the only thing that
writes that file. The configurator, the settings window, right-click
actions and `install.sh` all work out Hangar's complete new entry and hand
it to the shell (`omarchy-shell thecalamityjoe87.hangar saveEntry`), which
stores it with its own settings writer, `updateEntryInline`, the same one
Omarchy's built-in panels use. Creating and removing the entry go through
the shell's `enablePlugin` and `setPluginEnabled`. So a dock edit can never
overwrite a change the shell made at the same moment, or the other way
round. The configurator waits until the shell has written each change, and
a lock makes its own runs take turns.

A failed ping is not taken to mean the shell is gone: `omarchy-shell`
fails the same way for a shell that is starting, busy or timed out. So the
configurator writes `shell.json` itself only when the shell is known to be
down, meaning the ping fails *and* no Quickshell process of yours exists,
checked again just before the file is swapped in. If a shell is running but
not answering, nothing is written; try again in a moment. A direct write
is atomic, through a temp file swapped in once `jq` confirms the
result still parses and still holds the entry, with the previous file kept
as `shell.json.hangar-bak`. Hangar must be enabled for the shell to save
its settings; if it isn't, the configurator says so and changes nothing.

**Your dock contents are yours, not the repo's.** What ships in
`config/shell.dock.json` is a neutral starting point (app launcher, browser,
terminal, files) so a fresh install has a working dock. Add your own items
after installing; they live in `shell.json` and are intentionally not tracked
here. If an item points at a custom `.desktop` entry or a script, that entry
or script is a prerequisite you install separately.

Settings on the plugin entry:

| Key | Meaning |
|-----|---------|
| `items` | The pinned section; `{"spacer": true}` draws a divider |
| `showRunning` | The running-apps section (default true; false = the v1 dock) |
| `runningIndicator` | `"dot"` (default), `"line"`, or `"none"` |
| `indicatorAtEdge` | Put the running marker on the dock card's screen-side edge instead of just under the icon |
| `tintIcons`, `tintRunning` | Colorize pinned / running app icons to the theme (defaults false / true) |
| `glyphColor` | Glyph color: `"text"` (Plain, default) or `"themed"`, the same color and shadow as the theme's icons. `"accent"` (flat theme accent) still works |
| `hoverActivate` | Row-hover in the window stack focuses that window (default false) |
| `edge` | Screen edge: `"bottom"` (default), `"top"`, `"left"`, or `"right"` — left/right give a vertical dock |
| `align` | Placement along that edge: `"center"` (default), `"start"`, or `"end"` (`"left"`/`"right"`/`"top"`/`"bottom"` are accepted as aliases) |
| `iconSize` | Icon edge length in px |
| `labels` | Show a label beside the hovered item (above a horizontal dock, inward of a vertical one) |
| `magnify`, `magnifyAmount`, `magnifySpread` | macOS-style parabolic magnification (default on): icons near the pointer grow on a curve and push their neighbors apart. `magnifyAmount` is how much bigger the icon under the pointer gets (0.6, the default, is 60%; up to 1 = double), `magnifySpread` how many icons either side are affected (default 3) |
| `tiles`, `tileStyle`, `tileOpacity`, `tileRadius` | Draw items as themed tiles |
| `cornerRadius`, `edgeGap` | Shape and offset of the dock card |
| `fullWidth` | Stretch the card along the whole edge, edge gap on all sides (icons stay centered) |
| `revealDelay`, `hideDelay` | Hover-in and hover-out delays in ms |
| `stackDelay` | Hover dwell before a running icon's window previews open, in ms (default 300) |
| `stackIdleClose` | Close the window previews once the pointer has been off them this long, in ms, even while still on the dock (0, the default, keeps them up while on the dock) |
| `hotspotFullWidth`, `hotspotHeight` | Size of the trigger zone on the dock's edge |
| `hideOnLaunch` | Hide the dock after activating an item |
| `showWhenEmpty` | Still reveal when there are no items |
| `intellihide` | Keep the dock up unless a window overlaps it |
| `minimizeToIcon` | macOS's "Minimize windows into application icon". Off (the default), each minimized window waits as a thumbnail before the Trash and a click on it brings it back; on, only the app's own icon stands for it. Either way, clicking an app's icon prefers a window that isn't minimized |
| `clickToMinimize` | Clicking the icon of the app already in focus minimizes its window (Omarchy's minimize) |
| `previewUnfocusedOnly` | Hovering an app only opens its window previews when none of its windows is in focus |
| `unreadBadges` | Show apps' own unread counts on their icons (default on), from the Unity LauncherEntry D-Bus API that Telegram, KDE apps, Electron apps and others send. Read by [scripts/unread-badges.py](scripts/unread-badges.py) (needs python-gobject) |
| `progressBars` | Show a progress bar on an app's icon during a download, copy or other long job (default on), for apps that report it through the same API |
| `launchBounce` | Bounce an app's icon from the click until its window opens (default on). Stops after 8 seconds if no window appears |
| `attentionBounce` | Bounce an app's icon once when it asks for attention and isn't in focus (default on) |
| `style`, `glassOpacity` | `"solid"` (default) or `"glass"` — the shell's glassy look, as on a glassy bar: the theme's bar background at `glassOpacity` (default 0.35) with Hyprland's blur behind it (needs [hypr/hangar.lua](hypr/hangar.lua)) |
| `showAppGrid`, `appGridCommand` | An app-grid icon at the start. By default it opens the dock's own app grid: Omarchy's built-in dock grid (search, arrow keys, Enter; right-click to keep an app in the dock or uninstall it; drag an app onto the dock to pin it). Set `appGridCommand` to run another launcher instead. `omarchy-shell thecalamityjoe87.hangar apps` toggles the grid, for a keybinding or the Omarchy menu (see below) |
| `autoSize`, `iconFill` | Measure every icon's painted area and scale it so artwork from different icon sets looks the same size (default on; `iconFill` is the share of the slot the artwork fills, default 0.82). A per-item `iconScale` opts that item out |
| `showTrash` | The Trash at the end, after a divider: click opens it, right-click to empty; the icon fills when it holds something. Drop files on it to move them to the Trash: from a stack (stack items drag like files from a file manager), the desktop, or any app that drags files. A file drag at the screen edge brings the dock up, and the lid opens over the Trash |
| `showStacks`, `stacks` | Folder stacks, macOS-style, between the divider and the Trash (Hangar settings → Behavior: Contents turns them on, Folder stacks sets view, display and sort). `stacks` lists the folders, default `[{ "path": "~/Downloads" }]`; each may set `label`, `sort`, `display` and `view`. Click a stack to open it: **fan** (newest files rising from the icon, bottom docks only), **grid** or **list** (click a folder to open it in place), or **auto** (fan for up to 12 items on a bottom dock, otherwise grid). Right-click for sort, display and view, or to remove the stack. Folders are watched by [scripts/stack-watch.py](scripts/stack-watch.py) (needs python-gobject), so new downloads appear right away. `omarchy-shell thecalamityjoe87.hangar folder 0` toggles the first stack |
| `stackSort`, `stackDisplay`, `stackView` | Defaults for every stack: sort `"added"` (default), `"modified"`, `"name"` or `"kind"`; display `"stack"` (default, newest files piled on the icon) or `"folder"`; view `"auto"` (default), `"fan"`, `"grid"` or `"list"`. A stack's own keys override them |

Item keys: `exec`, `desktop`, `glyph`, `icon`, `label`, `iconScale`, `tint`,
`appId`, `action`, `spacer`, and `when` (a shell command; the item only
shows when it exits 0).

### Glyphs

An item can be drawn as a Nerd Font glyph instead of its app icon, in the
theme's ink, so the dock reads like the rest of the shell rather than a row
of full-color logos. Both pickers — **Icon → Glyph** in the settings
GUI and `omarchy-hangar-config` — offer the same catalog: every icon the
installed Nerd Font can actually draw, around 10,800 of them, from Material
Design, Font Awesome, Devicons, Codicons, Octicons, the distro logos and the
weather set.

That is far too many to scroll, so the GUI picker opens on **Popular** — a
couple of hundred hand-picked ones covering the apps and actions a dock
usually needs — with a search box and category chips (Apps, Code, Files,
System, Media, Comms, UI, Places, Nature, Symbols, Other, All) above the
grid. Search matches the name, the category and the icon set, so `rust`,
`arrow`, `weather` and `dev` all work, and typing anything jumps out of
Popular into the full catalog. Hover a tile to see its name. In the TUI
the same list comes up under `gum filter`, one glyph per row with its
category appended.

Anything the catalog misses can still be pasted in by hand — "Paste a
glyph" in the TUI, or `"glyph": "󰊯"` in `shell.json`. A glyph wins over
`icon` and over the desktop entry's own artwork.

The list itself is `glyphs.json`, generated by `scripts/build-glyphs.py`
from the Nerd Fonts project's own `glyphnames.json` and filtered against
the cmap of the font that is installed — a glyph the font can't draw would
be a tofu box in the picker, so it never makes the list. Re-run it after a
font upgrade:

```bash
./scripts/build-glyphs.py                     # or --font /path/to/NerdFont.ttf
```

### App grid

With `showAppGrid` on, the first item opens the dock's app grid: the one
Omarchy's built-in dock has, carried in this plugin (`AppGrid.qml`,
`AppSearch.js`, `AppLibrary.qml`) so it works with `omarchy.dock`
disabled. It lists what Omarchy's launcher lists, searches the same way,
and launches and uninstalls apps with Omarchy's own commands.

Omarchy's menu (Apps) and `Super + Alt + Space` open the built-in dock's
grid, which isn't there while `omarchy.dock` is disabled. To point both at
this one, add to `~/.config/omarchy/extensions/omarchy-menu.jsonc`:

```jsonc
"apps": {"action":"omarchy-shell thecalamityjoe87.hangar apps"},
```

and to `~/.config/hypr/bindings.lua`:

```lua
o.rebind("SUPER + ALT + SPACE", "Apps", { ipc = "thecalamityjoe87.hangar.apps" })
```

### Click opens a Desktop Action

A desktop-entry item can make one of its own Desktop Actions what a plain
click runs — an RDP launcher's "Work PC" straight from the icon, a
browser's private window. Right-click the icon → **Click Opens…** and pick
it (the row a click runs wears the 󰍽 glyph in the menu from then on); or
"Click action" in `omarchy-hangar-config`; or "A click opens" in the settings
GUI; or by hand:

```json
{ "desktop": "dev.rdf.Rdp", "action": "connect-work-pc" }
```

`action` is the action's id from the `.desktop` file (`Actions=` /
`[Desktop Action <id>]`). With it set the item is a shortcut to that
action: a click **always** runs it, whether the app is running or not —
that's the point of it (connecting to Work PC must work while Work VM is
up), and the app's own action decides whether to raise an existing session
or start another. The running indicator, hover stack, and the rest of the
menu are unchanged, so focusing a window is one hover or right-click away.
An id the entry no longer ships falls back to the plain click. The hover
label (and the settings list) names the item after the action — "Work PC"
rather than "Remote Desktop" — unless the item carries an explicit `label`,
which always wins.

### How windows are matched to items

The running state keys on the Wayland appId (Hyprland "class"), resolved
per item as: explicit `appId` (string or array — wins outright), else the
desktop entry's `StartupWMClass`, else the desktop id itself.
Case-insensitive, tolerant of reverse-DNS tails.

**Known limitation:** two launchers for the same binary — e.g. chromium
profiles — open windows with the same appId, and the compositor cannot
tell them apart. Fix it at the launcher: add `--class=chromium-work` to
the work profile's `Exec` and set that as the item's `appId`.

### Programmatic CLI

The GUI, pin badge, and drag all persist through `omarchy-hangar-config`
subcommands — one validated writer for shell.json (indices 0-based):

```
omarchy-hangar-config pin <appId> [index]
omarchy-hangar-config unpin <index>
omarchy-hangar-config move <from> <to>
omarchy-hangar-config set-item <index> <json>
omarchy-hangar-config add <json> [index]
omarchy-hangar-config set <key> <json>     # dock-level; null unsets
```

## Development

```bash
./scripts/dev-watch.sh
```

Leave that running while you edit `Dock.qml` and the dock reloads on
save. It exists because the shell watches `~/.config/omarchy/plugins` with
`inotifywait -r`, which does not traverse symlinks — so with the plugin
directory linked here, the shell's own watcher never sees your edits and the
dock silently keeps serving the code it started with. The script watches the
real files and calls `omarchy-shell shell rescanPlugins`, which clears Qt's
component cache and reloads the QML from disk.

Without the watcher, apply changes by hand:

```bash
omarchy-shell shell rescanPlugins      # or: omarchy restart shell
```

Edits to `shell.json` need none of this — the shell hot-reloads that on save.

## Layout

```
./          the shell plugin itself (manifest.json + Dock.qml at the root,
            so the repo installs directly via `omarchy plugin add`)
bin/        omarchy-hangar-config, the interactive configurator
hypr/       hangar.lua — blur and layer rules for Hyprland
config/     shell.dock.json — the starter dock entry for shell.json
scripts/    dev-watch.sh — reload the shell while editing; icon-index.sh and
            icon-extent.sh — the dock's icon lookup and sizing;
            restore-minimized.sh — bring a minimized window back;
            unread-badges.py — badges and progress from apps; file-apps.py —
            which apps open files dropped on them
AppGrid.qml, AppSearch.js
            Omarchy's app grid and app search, copied from Omarchy (MIT)
AppLibrary.qml
            the app list behind the grid
```

## Uninstall

Installed through the plugin manager:

```bash
omarchy plugin remove thecalamityjoe87.hangar
```

Installed from a checkout:

```bash
./uninstall.sh                 # keeps your dock settings in shell.json
                               # removes only Hangar's own links and its
                               # hypr.hangar require; other docks' imports stay
./uninstall.sh --purge-config  # drops them too
```

It only removes symlinks that point back into this checkout, so anything you
installed another way is left alone.

## License

[MIT](LICENSE). Original dock by Robin Fuller; fork changes by thecalamityjoe87.

`AppGrid.qml` and `AppSearch.js` are from [Omarchy](https://github.com/basecamp/omarchy), also MIT.
