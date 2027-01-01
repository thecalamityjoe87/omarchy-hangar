# Hangar

A macOS-style dock for the [Omarchy](https://omarchy.org/) shell that follows
your theme.

![Hangar at the bottom of an Omarchy desktop](preview.png)

## Features

**Apps**

- Pin apps, scripts or any command, and see unpinned running apps after a divider
- Click to open an app or jump to its window, on whichever workspace it is
- Drag to reorder, across the divider to pin or unpin, or off the dock to remove
- Drop files on an app to open them in it
- Right-click for the app's own actions, its windows, pin, unpin and close
- Optional app grid with search, opened from the dock or a shortcut
- Optional Overview button, for use with an [overview plugin](#overview-button)

**Windows**

- One mark per open window under each icon, up to three, dimmed when minimized
- Minimized windows wait as thumbnails before the Trash, or in the app's icon
- Live previews when you hover a running app; click one to focus it, or close it
- Optional click-to-minimize for the app in focus

**Folders and Trash**

- Folder stacks that open as a fan, a grid or a list
- Drag a folder onto the dock to add it as a stack, or an app from the grid to pin it
- Drag files out of a stack like from a file manager
- A Trash that takes dropped files, shows when it's full, and empties from its menu

**At a glance**

- Unread counts and progress bars, for apps that report them
- Icons bounce while an app opens, and once when it wants attention

**Look**

- Solid or frosted-glass background, with optional tiles behind the icons
- Magnification that grows icons under the pointer
- Evened-out icon sizes, so artwork from different sets lines up
- Any of about 10,800 Nerd Font glyphs in place of an app's icon
- Glyphs, icons and the app grid button can take your theme's icon color

**Behavior**

- On any screen edge, centered or at either end, on every monitor
- Hides until you reach for it, or stays up until a window overlaps it (intellihide)
- A settings window for everything here, and a terminal configurator

## Requirements

- Omarchy (Hyprland and the Quickshell-based `omarchy-shell`)
- `jq` and `gum` for the configurator
- `python-gobject` for folder stacks, unread badges and progress bars
- `inotify-tools`, only for `scripts/dev-watch.sh`

## Install

```bash
omarchy plugin add https://github.com/thecalamityjoe87/omarchy-hangar --enable
```

The dock starts with your running apps and nothing pinned. Right-click an app
to pin it, or open the settings.

Two optional extras the plugin manager doesn't set up:

- **Blur for the glass style:** copy [hypr/hangar.lua](hypr/hangar.lua) to
  `~/.config/hypr/hangar.lua` and add `pcall(require, "hypr.hangar")` to
  `~/.config/hypr/hyprland.lua`.
- **The configurator in your terminal:**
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

## Using the dock

| To | Do this |
|----|---------|
| Open settings | Right-click an icon → **Hangar Settings…**, or double-click the dock's background |
| Pin a running app | Hover it and click the pin, or drag it left across the divider |
| Remove an icon or stack | Drag it off the dock, wait for **Remove**, and let go. Let go sooner and it flies back. The app isn't closed, and the folder isn't touched |
| Open a menu without right-clicking | Click and hold. Keep holding to slide onto a row, and let go to pick it |
| Bring back a minimized window | Click its thumbnail, or the app's icon if it has no other window open |
| Add a folder stack | Drag the folder to the slot that opens before the Trash, or use **Choose folder…** in settings → Behavior |
| Change how a stack looks | Right-click it for sorting, icon and view |
| Make a click run one of an app's actions | Right-click → **Click Opens…** ([more](#click-opens-a-desktop-action)) |

## Configure

Everything is in the settings window, and changes show right away:

- **Items:** what's pinned. Add an app, a command or a divider, and set each
  one's name, icon or glyph, color, size and what a click does.
- **Appearance:** position, background, icons, tiles, magnification, markers.
- **Behavior:** showing and hiding, contents, stacks, app signals, previews.

`omarchy-hangar-config` covers the main settings in a terminal.

### Settings reference

These are the keys on Hangar's entry in `~/.config/omarchy/shell.json`. To set
one by hand: `omarchy-hangar-config set iconSize 48` (`null` resets it).

**Position and background**

| Key | Default | Meaning |
|-----|---------|---------|
| `edge` | `"bottom"` | `"bottom"`, `"top"`, `"left"` or `"right"` |
| `align` | `"center"` | `"start"`, `"center"` or `"end"` of that edge |
| `fullWidth` | `false` | Stretch along the whole edge |
| `edgeGap` | theme | Gap between the dock and the edge |
| `style` | `"solid"` | `"solid"` or `"glass"` (blur needs [hypr/hangar.lua](hypr/hangar.lua)) |
| `glassOpacity` | `0.35` | Background opacity in the glass style |
| `backgroundOpacity` | `1` | Background opacity in the solid style |
| `border` | `true` | Border around the dock |
| `cornerRadius` | theme | Corner rounding |
| `padding` | `8` | Space around the icons |

**Icons**

| Key | Default | Meaning |
|-----|---------|---------|
| `iconSize` | `40` | Icon size in px, from 8 to 256 |
| `shrinkToFit` | `true` | Use smaller icons when they would run off the screen at `iconSize`. Magnified icons still reach their full size. With several monitors, the shortest one decides |
| `spacing` | `6` | Space between icons |
| `autoSize`, `iconFill` | `true`, `0.82` | Scale artwork to one size, filling this share of the slot |
| `iconOpacity` | `1` | Icon opacity |
| `tintIcons`, `tintRunning` | `false`, `true` | Color pinned / unpinned running app icons to the theme |
| `glyphColor` | `"text"` | `"text"` (Plain) or `"themed"`, the color and shadow of the theme's icons. `"accent"` also works |
| `glyphScale` | `0.58` | Glyph size, as a share of the slot |
| `appGridColor` | `"text"` | `"text"` (Plain) or `"themed"`, for the app grid and Overview buttons |
| `labels` | `true` | Names on hover |
| `tiles`, `tileStyle` | `false`, `"button"` | Tiles behind icons, `"button"` or `"flat"` |
| `tileOpacity`, `tileRadius`, `tileInset` | `0.16`, theme, `0.76` | Flat tile opacity, tile rounding, and icon size inside a tile |
| `magnify` | `true` | Grow icons near the pointer |
| `magnifyAmount`, `magnifySpread` | `0.6`, `3` | How much bigger (0.6 is 60%), and how many icons either side |
| `runningIndicator` | `"dot"` | `"dot"`, `"line"` or `"none"` |
| `indicatorAtEdge` | `false` | Put the marks on the dock's outer edge |

**Showing and hiding**

| Key | Default | Meaning |
|-----|---------|---------|
| `intellihide` | `false` | Stay up unless a window overlaps the dock |
| `showWhenEmpty` | `false` | Stay up on workspaces with no windows |
| `hideOnLaunch` | `true` | Hide after opening something |
| `revealDelay`, `hideDelay` | `90`, `350` | Delays before showing and hiding, in ms |
| `hotspotHeight`, `hotspotFullWidth` | `2`, `false` | Thickness of the trigger strip, and whether it spans the edge |

**Contents and apps**

| Key | Default | Meaning |
|-----|---------|---------|
| `items` | | The pinned items ([item keys](#item-keys)) |
| `showRunning` | `true` | Show unpinned running apps |
| `showAppGrid` | `false` | App grid button at the start |
| `appGridCommand` | | Run this instead of Hangar's own app grid |
| `showOverview` | `false` | [Overview button](#overview-button) at the start |
| `overviewCommand` | | Command for that button to run, instead of finding a plugin |
| `showTrash` | `false` | Trash at the end |
| `dragToRemove` | `true` | Drag icons off the dock to remove them |
| `unreadBadges`, `progressBars` | `true` | Unread counts and progress, for apps that send them through the Unity LauncherEntry API (Telegram, KDE and many Electron apps) |
| `launchBounce` | `true` | Bounce an icon until its window opens, for up to 8 seconds |
| `attentionBounce` | `true` | Bounce once when an app that isn't in focus asks for attention |
| `minimizeToIcon` | `false` | Minimize windows into the app's icon instead of a thumbnail |
| `reportSpots` | `true` | Tell a minimize animation add-on such as Magic Lamp (`hyprctl magiclamp`) where each window's thumbnail and app icon sit; Hangar animates nothing itself |
| `clickToMinimize` | `false` | Click the icon of the app in focus to minimize it |

**Folder stacks**

| Key | Default | Meaning |
|-----|---------|---------|
| `showStacks` | `false` | Show folder stacks |
| `stacks` | `~/Downloads` | List of `{ "path", "label", "sort", "display", "view" }`; only `path` is required, and the rest override the defaults below |
| `stackSort` | `"added"` | `"added"`, `"modified"`, `"name"` or `"kind"` |
| `stackDisplay` | `"stack"` | `"stack"` (newest files piled up) or `"folder"` |
| `stackView` | `"auto"` | `"fan"`, `"grid"`, `"list"`, or `"auto"`: a fan for up to 12 items (fewer if the screen is too short for them) on a bottom dock, otherwise a grid |

**Window previews**

| Key | Default | Meaning |
|-----|---------|---------|
| `stackDelay` | `300` | Hover time before previews open, in ms |
| `stackIdleClose` | `0` | Close previews this many ms after the pointer leaves them (`0` keeps them while you're on the dock) |
| `previewUnfocusedOnly` | `false` | No previews for the app in focus |
| `hoverActivate` | `false` | Focus a window by hovering its preview |

### Item keys

| Key | Meaning |
|-----|---------|
| `desktop` | Desktop entry to open, such as `"firefox"` |
| `exec` | A command to run instead |
| `label` | Name shown on hover |
| `icon`, `glyph` | Icon name or file, or a Nerd Font glyph (a glyph wins) |
| `iconScale`, `tint` | Size (`1` is normal), and `true`/`false` to color it to the theme |
| `action` | A Desktop Action for a click to run |
| `appId` | Window class to match, if it isn't found by itself |
| `when` | Show the item only while this command succeeds |
| `spacer` | `true` for a divider |

### Glyphs

Choose one under **Icon → Glyph** in settings. The picker opens on a short
list of popular glyphs; search by name, category or icon set to reach the
rest. You can also paste any glyph into the configurator.

The list (`glyphs.json`) only holds glyphs your Nerd Font can draw. After a
font upgrade, rebuild it:

```bash
./scripts/build-glyphs.py                     # or --font /path/to/NerdFont.ttf
```

### App grid

Turn on **App grid at the start** in settings → Behavior. It lists and
searches the same apps as Omarchy's launcher; right-click one to keep it in
the dock or uninstall it, or drag it onto the dock to pin it: a gap opens
where it will go.

Omarchy's menu (Apps) and `Super + Alt + Space` open the built-in dock's
grid, which isn't there while `omarchy.dock` is disabled. To point both at
this one, add to `~/.config/omarchy/extensions/omarchy-menu.jsonc`:

```jsonc
"apps": {"icon":"󰀻","label":"Apps","aliases":["app","applications"],"provider":"apps","action":"omarchy-shell thecalamityjoe87.hangar apps"},
```

and to `~/.config/hypr/bindings.lua`:

```lua
o.rebind("SUPER + ALT + SPACE", "Apps", { ipc = "thecalamityjoe87.hangar.apps" })
```

### Overview button

`showOverview` adds a button that spreads out all your windows to pick
from. Hangar has no overview of its own: the button opens one from another plugin, such as [Aerial](https://github.com/ReidenXerx/omarchy-aerial),
and finds it by itself when it is installed and turned on. Around twenty are
recognized; `overviewPlugins` in `Dock.qml` lists them, and the first one
listed is used if you have several.

With none installed the button is dimmed and does nothing. Right-click it and
pick **Find an Overview Plugin…** to open the marketplace.

For any other overview, or to choose between several, set the command to run:

```bash
omarchy-hangar-config set overviewCommand '"omarchy-shell shell toggle some.overview"'
```

### Click opens a Desktop Action

An icon's click can run one of the app's own actions, such as a browser's
private window or a remote desktop's saved host. Right-click the icon →
**Click Opens…**, or set it by hand with the action's id from the `.desktop`
file:

```json
{ "desktop": "dev.rdf.Rdp", "action": "connect-work-pc" }
```

The click then always runs that action, even if the app is already open; use
the previews or the menu to reach its windows. If the app stops shipping the
action, the click goes back to normal.

### How windows are matched to items

The running state keys on the Wayland appId (Hyprland "class"), resolved
per item as: explicit `appId` (string or array — wins outright), else the
desktop entry's `StartupWMClass`, else the desktop id itself.
Case-insensitive, tolerant of reverse-DNS tails.

**Known limitation:** two launchers for the same binary — e.g. chromium
profiles — open windows with the same appId, and the compositor cannot
tell them apart. Fix it at the launcher: add `--class=chromium-work` to
the work profile's `Exec` and set that as the item's `appId`.

### Scripting

The settings window and the dock itself save through these commands, and you
can use them too. Positions count from 0.

```
omarchy-hangar-config pin <appId> [index]
omarchy-hangar-config unpin <index>
omarchy-hangar-config move <from> <to>
omarchy-hangar-config set-item <index> <json>
omarchy-hangar-config add <json> [index]
omarchy-hangar-config set <key> <json>     # dock-level; null unsets
```

### How settings are saved

`shell.json` is shared by the whole shell, so Hangar takes care not to
overwrite anyone else's changes:

- While the shell is running, only the shell writes the file. Hangar hands it
  the new entry (`saveEntry`) and it's stored with the shell's own settings
  writer.
- If the shell isn't answering, nothing is written. Try again in a moment.
- Only when the shell is known to be down, with no Quickshell process of yours
  running, does the configurator write the file itself: checked, swapped in
  atomically, with the old one kept as `shell.json.hangar-bak`.

Your pinned items live in `shell.json`, not in this repo.

## Coming from an older version

Hangar was renamed in 2.7.0. Before that its id was `thecalamityjoe87.dock`,
and `rdf.dock` before 2.5.0. From a checkout, run `./install.sh --migrate` to
copy your old settings over. Then update any shortcuts that call the old id
(`omarchy-shell thecalamityjoe87.dock …`) to `thecalamityjoe87.hangar`.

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
            which apps open files dropped on them; pick-folder.py — the folder
            chooser for stacks; trash.py — move dropped files to the Trash,
            never your home folder
DragGhost.qml
            the icon under the pointer when it's dragged off the dock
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

## Credits and license

Hangar began as a fork of
[Robin Fuller's omarchy-dock](https://github.com/Robindfuller/omarchy-dock),
and all credit for the original dock goes to him. Maintained by
[thecalamityjoe87](https://github.com/thecalamityjoe87).

[MIT](LICENSE).

`AppGrid.qml` and `AppSearch.js` are from [Omarchy](https://github.com/basecamp/omarchy), also MIT.
