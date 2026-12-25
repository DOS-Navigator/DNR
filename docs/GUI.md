# The graphical interface

`dn gui` opens DOS Navigator Revived in a window. It is the same file as the terminal interface: nothing to install, and no toolkit, font or graphics driver to depend on.

```text
dn gui                    open where you left off
dn gui LEFT RIGHT         open two folders
dn gui --theme chart      night, chart, classic or contrast
```

A copy or link of the binary with `gui` in its name, such as `dn-gui.exe`, opens the window directly.

![Night Watch theme](images/gui-night-watch.png)

## Working without a mouse

Every action has a key, and the function keys are the ones DOS Navigator always had. You do not have to learn the rest first:

- **F1** shows every shortcut on one page.
- **Ctrl+P** searches commands by name and shows the key of each one.
- **Hold Ctrl, Alt or Shift** and the bottom bar shows what they do with F1 to F10.
- **Tap Alt** to open the menu. Arrows and letters do the rest.
- **Type any letters** to jump to a file. Up and Down go through the matches.

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| Tab | Switch panel | F5, F6 | Copy, move to the other panel |
| Space, Shift+arrows | Mark | F7 | New folder |
| Enter, Backspace | Open, go up | F8, Shift+F8 | Trash, delete permanently |
| Alt+Left, Alt+Right | Back, forward | F9 | Preview in the other panel |
| Alt+F1, Alt+F2 | Choose drive or place | Alt+F7 | Find files |
| Ctrl+L | Type a path | Ctrl+T | Run a command here |
| F2, F3, F4 | Rename, view, edit | Alt+X | Quit |

The mouse works too, and calls the same commands.

![Command search](images/gui-commands.png)

## Themes and size

**Ctrl+F9** changes the theme: Night Watch, Paper Chart, Classic Blue (the colours of DN 1.51) and High Contrast. The accent colour has one meaning everywhere: you are here. `dn selftest` checks that text in every theme meets the WCAG AA contrast ratio.

**Ctrl+=** and **Ctrl+-** change the text size, on top of the scaling of the display.

![Paper Chart theme with a preview](images/gui-paper-chart.png)

## Settings

The GUI saves its settings when it closes, in:

| System | File |
| :--- | :--- |
| Windows | `%APPDATA%\DNR\gui.ini` |
| Linux, FreeBSD | `$XDG_CONFIG_HOME/dnr/gui.ini`, or `~/.config/dnr/gui.ini` |
| macOS | `~/Library/Application Support/DNR/gui.ini` |

To keep them on a USB stick, create an empty `dn-gui.ini` next to the binary. It is used instead.

## What it cannot do yet

- The interface is in English only. File names and text in other languages are shown.
- On Wayland it runs through XWayland, which desktops normally include. There is no native Wayland backend.
- Copying keeps dates and basic permissions, but not extended attributes or access control lists.
- Archives open in the program your system uses for them, not as folders. The terminal interface has its own archive support.

## How it is built

The sources are in `src/pascal/gui`, in plain Free Pascal.

| File | Contents |
| :--- | :--- |
| `dngfont.pas`, `dngdraw.pas` | TrueType rasteriser and drawing into a pixel buffer |
| `dngwin.pas`, `dngx11.inc`, `dngcocoa.inc` | Windows, X11 and macOS windows, and one without a display |
| `dngapp.pas`, `dngover.inc`, `dngview.inc` | Panels, dialogs, viewer and editor |
| `dngcmd.pas`, `dngtheme.pas` | The command table (keys, menus and help come from it) and the themes |
| `dngfs.pas`, `dngjob.pas` | Files, trash, copy and move |
| `dngcli.pas` | `dn ls`, `dn cp` and the other commands |

Each platform only has to show a pixel buffer and report events, so everything above that layer is the same code on every system. X11 is spoken directly over its socket, which keeps the Linux binary static.

`--headless` runs the real application without a display. The tests use it, and so do the screenshots on this page:

```sh
python3 tests/test_gui_cli.py dist/dn-linux-x86_64       # behaviour, any system
python3 tests/test_gui_window.py dist/dn-linux-x86_64    # a real window
dn gui --headless 1280x800 LEFT RIGHT --script down space f5 shot:copy.png
```
