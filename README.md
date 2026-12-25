# DOS Navigator Revived (DNR)

[![Compiler: Free Pascal 3.2.2+](https://img.shields.io/badge/compiler-Free%20Pascal%203.2.2%2B-green.svg)](https://www.freepascal.org/)
[![Build and Release](https://github.com/DOS-Navigator/DNR/actions/workflows/build-and-release.yml/badge.svg)](https://github.com/DOS-Navigator/DNR/actions/workflows/build-and-release.yml)
[![License: RIT Research Labs Open Source](https://img.shields.io/badge/license-RIT%20Open%20Source-orange.svg)](https://github.com/DOS-Navigator/DNR)

**DOS Navigator Revived (DNR)** is a cross-platform, hardware- and OS-agnostic revival of the classic **DOS Navigator 1.51** orthodox file manager and TUI desktop environment (originally by Stefan Tanurkov, Dmitry Dotsenko, Andrew Zabolotny, and RIT Research Labs).

DNR compiles directly from pure portable Free Pascal into **standalone monolithic single-binary executables** for modern operating systems and CPU architectures — with **zero proprietary tools, zero external runtime libraries (no ncurses, no libc requirement on Linux), zero NASM, and zero external `.DLG`/`.LNG`/`.HLP` files required at runtime**.

One file is three programs: `dn` is the classic terminal interface, `dn gui` opens a window, and `dn cp`, `dn find` and others work from scripts.

![The graphical interface, Night Watch theme](docs/images/gui-night-watch.png)

---

## Highlights

- **Graphical interface (`dn gui`)**, described in [docs/GUI.md](docs/GUI.md):
  - Two panels, viewer, editor, preview, file search, trash and command output, all usable from the keyboard alone. **F1** lists every key and **Ctrl+P** finds any command by name.
  - Four themes, sharp at any display scaling. Fonts are embedded and drawing is done in software, so it looks the same everywhere and needs no GPU, toolkit or installed font.
  - Windows, X11 (and Wayland through XWayland) and macOS.
- **Command line** for scripts, with defined exit codes and `dn ls --json`, see [below](#command-line).
- **Tags and metadata** in all three interfaces, through [TMSU](https://tmsu.org) and [ExifTool](https://exiftool.org) when they are installed, see [below](#tags-and-metadata).
- **Cross-Platform & Architecture-Agnostic (`src/pascal/DNPLAT.PAS`)**:
  - **Windows** (`x86_64` / `i386` / `aarch64`): native Win32/Win64 Console API (`WriteConsoleOutputW` with Unicode CP437/CP866 glyph rendering, `ReadConsoleInputA` keyboard + mouse + wheel + resize, 64-bit `GetDiskFreeSpaceExA`, Win32 clipboard).
  - **Unix / Linux / macOS / FreeBSD** (`x86_64` / `aarch64` / any FPC target): raw `termios` VT100/xterm/kitty keyboard & SGR 1006 mouse + wheel + resize (`SIGWINCH` / `TIOCGWINSZ`), UTF-8 ANSI SGR alternate-screen differential renderer with zero `ncurses` dependency. On Linux, FPC produces a **statically linked ELF binary** (`ldd`: `not a dynamic executable`).
- **Standalone Monolithic Binaries**:
  - English and Russian dialogs, language tables, and help databases (`DN.DLG`, `DN.LNG`, `DNRUS.DLG`, `DNRUS.LNG`, `DN.HLP`, `DNRUS.HLP`) are compiled natively by `RCP.PAS` and `TVHC.PAS`, then packed into the executable by `MKRES.PAS`.
  - Drop the single binary into any empty directory and run it immediately.
- **Zero-ASM Modern Execution**:
  - All 16-bit x86 real-mode inline assembly (`les`/`lds`, `int 10h/16h/21h/2Fh/33h`) is guarded under `{$IFDEF CPUI8086}` and replaced with portable pure Pascal implementations across file operations (F3 Viewer + F4 Hex Dump, F4 Editor, F5 Copy, F6 Move/Rename, F7 MkDir, F8 Delete, UUEncode/UUDecode, command-line shell execution).
- **Modern Filesystem & Terminal Fixes**:
  - 64-bit disk free/total space reporting (no 256 MB 16-bit cluster cap).
  - Full 255-character paths (`FNameStr`, `PathStr`, `PlatExpandPath`) and real long filenames with exact case preservation on Unix/macOS.
  - Proper dotfile handling (`.git`, `.gitignore`, etc. are never collapsed into bogus `..` rows).
  - Differential shadow-buffer flushing and blocking event wait (`WaitForSingleObject` / `fpSelect`) for instant UI response and near-zero idle CPU.
  - Fixed `MEMORY.PAS` `NewCache`/`DisposeCache` master-pointer clearing (preventing double-free heap corruption on dialog close).

---

## Painless FLOSS Build (Free Pascal Only)

The **only** build prerequisite on any OS is **Free Pascal Compiler (`fpc >= 3.2.2`)**.

### Linux / macOS / FreeBSD

```sh
# Install FPC:
#   Ubuntu/Debian: sudo apt-get install fp-compiler fp-units-rtl fp-units-base
#   macOS:         brew install fpc
#   FreeBSD:       pkg install fpc

./build.sh
# or:
make
```

Output: `dist/dn-<os>-<cpu>` (and `build/dn`).

### macOS binaries without a Mac

```sh
# On Linux x86_64 (Ubuntu/Debian):
sudo apt-get install fp-compiler fp-units-rtl fp-units-base fpc-source
python3 tools/macos/build.py   # dist/dn-macos-aarch64, -x86_64 and -universal
```

This is how the released macOS files are made, following [floss-macos-gui-mwe](https://github.com/Foadsf/floss-macos-gui-mwe). Zig links them, `rcodesign` signs them ad hoc, and the script checks the result; both programs are downloaded with pinned checksums. The **Check the macOS binaries on real Macs** workflow runs them on Apple hardware. It is started by hand and no release waits for it.

### Windows (CMD / PowerShell)

```cmd
:: Install FPC:
::   scoop install freepascal   OR   choco install freepascal

build.bat            :: builds for default FPC target
build.bat win64      :: builds x86_64-win64 (if Win64 compiler/cross-compiler is installed)
build.bat win32      :: builds i386-win32
build.bat clean      :: removes build/ and dist/
```

Output: `dist\dn-<os>-<cpu>.exe` (and `dist\dn.exe`).

---

## Prebuilt Monolithic Binaries (GitHub Releases)

GitHub Actions (`.github/workflows/build-and-release.yml`) builds and verifies portable monolithic single-binary executables on every push/PR and publishes them with `SHA256SUMS.txt` on version tags (`v*`):

| Platform | Binary | Archive | Linking |
| :--- | :--- | :--- | :--- |
| Windows x86_64 | `dn-windows-x86_64.exe` | `dn-windows-x86_64.zip` | Native Win64 PE |
| Windows i386 | `dn-windows-i386.exe` | `dn-windows-i386.zip` | Native Win32 PE |
| Linux x86_64 | `dn-linux-x86_64` | `dn-linux-x86_64.tar.gz` | Statically linked ELF |
| Linux ARM64 | `dn-linux-aarch64` | `dn-linux-aarch64.tar.gz` | Statically linked ELF |
| Linux i386 | `dn-linux-i386` | `dn-linux-i386.tar.gz` | Statically linked ELF |
| Linux ARMv7 (`armhf`) | `dn-linux-armv7` | `dn-linux-armv7.tar.gz` | Statically linked ELF |
| Linux POWER64 (`ppc64le`) | `dn-linux-ppc64le` | `dn-linux-ppc64le.tar.gz` | Statically linked ELF |
| macOS Universal (ARM64 + x86_64) | `dn-macos-universal` | `dn-macos-universal.tar.gz` | Fat Mach-O (system libraries only) |
| macOS Apple Silicon | `dn-macos-aarch64` | `dn-macos-aarch64.tar.gz` | Native Mach-O arm64 |
| macOS Intel | `dn-macos-x86_64` | `dn-macos-x86_64.tar.gz` | Native Mach-O x86_64 |
| FreeBSD x86_64 | `dn-freebsd-x86_64` | `dn-freebsd-x86_64.tar.gz` | Native FreeBSD ELF |

---

## Usage & CLI Flags

```text
Usage: dn [options]
  /?, -h, --help  Display help message
  -v, --version   Display version and target info
  /C<file>        Specify configuration file
  /S<dir>         Specify swap directory
  /P<file>        Specify palette file
```

Set `DNLNG=RUS` to switch to the embedded Russian UI and CP866 glyph table.

### Command line

```text
dn gui [LEFT [RIGHT]]                  Open the graphical interface
dn tui                                 Open the terminal interface (the default)
dn ls [-a] [-l] [--json] [PATH]        List a folder
dn cp [-f|-n|-k] SOURCE... TARGET      Copy files and folders
dn mv [-f|-n|-k] SOURCE... TARGET      Move or rename
dn rm [-r] [--trash] PATH...           Delete; -r is needed for folders
dn mkdir PATH...                       Create folders, parents included
dn cat FILE...                         Print files
dn hex FILE                            Print a file as hexadecimal
dn find PATTERN [PATH]                 Find files, for example "*.pas;*.inc"
dn tags [--json] [FILE...]             Show the tags of files, or all tags in use
dn tag TAG[,TAG=VALUE] FILE...         Add tags to files
dn tag --init [FOLDER]                 Start a tag database for a folder
dn untag TAG[,TAG=VALUE] FILE...       Remove tags; --all removes every tag
dn tagged [--json] QUERY               Find files by tag, e.g. "boat and year > 2020"
dn meta [--json] FILE...               Show metadata
dn meta --set NAME=VALUE FILE...       Change metadata; --set can be repeated
dn meta --strip FILE...                Remove metadata
dn meta --undo FILE...                 Go back to the version before the last change
dn licenses                            Print the licence of the embedded fonts
```

When a target exists, `-f` replaces it, `-n` skips it and `-k` keeps both. Without one of these, `cp` and `mv` stop and report it. `dn rm` deletes for good unless you add `--trash`. Exit codes: 0 done, 1 something failed, 2 wrong usage.

### Tags and metadata

![Tags beside file names and the metadata of a photo](docs/images/gui-tags-metadata.png)

[TMSU](https://tmsu.org) and [ExifTool](https://exiftool.org) are separate programs and are not part of the `dn` binary. Everything else works without them.

| | Terminal | Window | Command line |
| :--- | :--- | :--- | :--- |
| Tags of the chosen files | F12 | F12 or Alt+F5 | `dn tags`, `dn tag`, `dn untag` |
| Find by tag | Alt-F12 | Alt+F12 or Alt+F6 | `dn tagged` |
| Metadata | Shift-F12 | Shift+F12 or Alt+F3 | `dn meta` |

`dn` looks for each program beside its own binary, then in `PATH`. To name one yourself, set `DNR_TMSU` or `DNR_EXIFTOOL` to its full path.

- **Tags** are stored by TMSU in a `.tmsu` folder, not inside your files. A database covers the folder it was started in and everything below. An existing one is used as it is. Tags follow files that `dn` renames or moves inside that folder. After moving files with another program, or more than 200 at once with `dn`, run `tmsu repair`.
- **Metadata** is stored inside the files. Every change first keeps the previous version as `NAME_original`, and `dn meta --undo` or the Undo command goes back to it. Delete those copies when you no longer need them. They still contain what you removed.
- `--strip` removes everything ExifTool can remove except orientation and colour information. In a PDF, removed metadata can be recovered, so do not rely on it there.
---

## Automated Verification

The GUI and the command line have their own tests (Python standard library only):

```sh
python3 tests/test_gui_cli.py dist/dn-linux-x86_64       # behaviour, needs no display
python3 tests/test_gui_window.py dist/dn-linux-x86_64    # a real window
```

Tests of tags and metadata are skipped when TMSU or ExifTool is missing. They also drive the terminal interface in a pseudo-terminal, which on Windows needs `pywinpty`.

The TUI is verified headlessly in real pseudo-terminals using [`tools/surfaces/dn_surface.py`](tools/surfaces/dn_surface.py) (powered by `surfacekit.py`):

```sh
DN_EXE=dist/dn-linux-x86_64 python3 tools/surfaces/dn_surface.py --json selftest
```

---

## License

DOS Navigator 1.51 Open Source License (Copyright © 1991–1999 RIT Research Labs). All original copyright notices and license headers are preserved in the source files.

The embedded GUI fonts are modified versions of Inter, Source Code Pro and Noto Sans under the SIL Open Font License 1.1, see [RESOURCE/FONTS](RESOURCE/FONTS/README.md).
