# Fonts of the graphical interface

`build.sh` and `build.bat` embed these files in the binary, so the GUI needs no installed fonts and looks the same on every system. Together they add about 208 KB.

| File | Made from | Used for |
| :--- | :--- | :--- |
| `dnr-sans.ttf` | Inter 4.001, weight 400 | Text |
| `dnr-sans-semi.ttf` | Inter 4.001, weight 600 | Headings, folders |
| `dnr-mono.ttf` | Source Code Pro | Viewer, editor, hexadecimal, Classic Blue list |
| `dnr-fallback.ttf` | Noto Sans 2.015 | Greek, Cyrillic, Vietnamese, symbols |

Other scripts, such as Chinese, Arabic, Hebrew, Hindi or Thai, come from a system font when one is installed. The list of fonts that are tried is in `src/pascal/gui/dngfont.pas`.

All four are under the SIL Open Font License 1.1, see [`OFL.txt`](OFL.txt). It does not let a modified font keep a Reserved Font Name, which is why the subsets are called "DNR". It also requires the licence to travel with every copy, so the binary prints it with `dn licenses`.

The build does not run `make_fonts.py`. It is only for changing the character coverage or moving to a newer upstream version, and it needs Python with fontTools.
