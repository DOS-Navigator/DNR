# DOS Navigator Revived (DNR)

[![Compiler: Free Pascal 3.2.2+](https://img.shields.io/badge/compiler-Free%20Pascal%203.2.2%2B-green.svg)](https://www.freepascal.org/)
[![Build and Release](https://github.com/DOS-Navigator/DNR/actions/workflows/build-and-release.yml/badge.svg)](https://github.com/DOS-Navigator/DNR/actions/workflows/build-and-release.yml)
[![License: RIT Research Labs Open Source](https://img.shields.io/badge/license-RIT%20Open%20Source-orange.svg)](https://github.com/DOS-Navigator/DNR)

**DOS Navigator Revived (DNR)** is a cross-platform, hardware- and OS-agnostic revival of the classic **DOS Navigator 1.51** orthodox file manager and TUI desktop environment (originally by Stefan Tanurkov, Dmitry Dotsenko, Andrew Zabolotny, and RIT Research Labs).

DNR compiles directly from pure portable Free Pascal into **standalone monolithic single-binary executables** for modern operating systems and CPU architectures — with **zero proprietary tools, zero external runtime libraries (no ncurses, no libc requirement on Linux), zero NASM, and zero external `.DLG`/`.LNG`/`.HLP` files required at runtime**.

One file is two programs: `dn` is the classic terminal interface and `dn --gui` opens a window. Search, tags, metadata, web pages, mail, a calendar, PDF documents, Office files, archives, SFTP and Git are built in, so nothing has to be installed beside it.

![The graphical interface, Night Watch theme](docs/images/gui-night-watch.png)

---

## Highlights

- **Graphical interface (`dn --gui`)**, described in [docs/GUI.md](docs/GUI.md):
  - Two panels, viewer, editor, preview, file search, trash and command output, all usable from the keyboard alone. **F1** lists every key and **Ctrl+P** finds any command by name.
  - Four themes, sharp at any display scaling. Fonts are embedded and drawing is done in software, so it looks the same everywhere and needs no GPU, toolkit or installed font.
  - Windows, X11 (and Wayland through XWayland) and macOS.
- **Several things at once** in both interfaces: files, documents, mail, music and terminals stay open, alone or side by side, and are there again when `dn` starts the next time, see [below](#several-things-at-once).
- **It takes the shape of its place** in both interfaces: panels beside or above each other, one at a time where it is small, and the chosen file beside them where it is wide, see [below](#every-size-of-window-and-terminal).
- **A terminal** in both interfaces: your own shell, one key away from the panels, see [below](#a-terminal).
- **Every alphabet** in both interfaces, in names, in texts and while typing, see [below](#alphabets).
- **Search, tags and metadata** in both interfaces, with fd and ExifTool built in and tags in TMSU's format, see [below](#search-tags-and-metadata).
- **Web pages** as text in both interfaces, with ELinks built in, see [below](#web-pages).
- **Mail** in both interfaces: read, search, answer and send with files, with Himalaya built in, see [below](#mail).
- **PDF documents** in both interfaces: read them, and join, move, turn, delete and copy out pages, with PDFium built in, see [below](#pdf-documents).
- **Word, Excel and PowerPoint files** in both interfaces, new and old formats, without Office, see [below](#word-excel-and-powerpoint).
- **Pictures** in both interfaces: look at them, cut, resize, turn and correct them, also in a terminal, see [below](#pictures).
- **An editor for programs** in both interfaces: it knows about 40 languages, lists what a file defines, and chooses or comments whole pieces, and works with the language servers you have, see [below](#programs).
- **Git and comparing files** in both interfaces: changes, commits, history, branches and servers, without Git being installed, see [below](#git-and-comparing-files).
- **Commands of your own** in both interfaces, a few lines of Lua each, see [below](#commands-of-your-own).
- **Music** in both interfaces: it plays the songs of a folder, one after the other without a gap, and goes on while you work, see [below](#music).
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

### Starting it

```text
dn                          Terminal interface, where you left off
dn LEFT RIGHT               Open these folders, absolute or relative
dn FILE...                  Open files in the terminal editor
dn --gui [LEFT [RIGHT]]     Graphical interface
dn --gui --theme chart      night, chart, classic or contrast
dn --version
dn --licenses               Licences of everything that is built in
```

The command line only starts the program. Working with files is what the two interfaces are for.

### Several things at once

What you open stays open until you close it. In the window these are pages, in the terminal interface they are windows of the desktop.

| | Window (`dn --gui`) | Terminal interface |
| :--- | :--- | :--- |
| List of all, to choose or close one | Alt+0 | Alt-0 |
| The next, the one before | Ctrl+Tab, Ctrl+Shift+Tab | Alt-Tab, Ctrl-Tab |
| Two beside each other | Alt+Z | Alt-Z makes a window smaller or larger, Ctrl-F5 moves it, Window > Tile arranges all |
| Close | Ctrl+W | Ctrl-F4 |

- `dn` opens the next time with what was open: files, documents, tables, pictures, web pages, mail and terminals. In the terminal interface **Autosave Desktop** in the start-up options switches this off.
- Text that is not saved is asked about before `dn` ends.
- The terminal interface keeps its settings beside the program. Where that folder cannot be written it takes the usual one for settings: `%APPDATA%\DNR`, `~/Library/Application Support/DNR` or `~/.config/dnr`.

### Every size of window and terminal
Both interfaces choose the layout that suits the width, the height and the shape there is, at the start and whenever the size changes:

- **Wide:** the panels stand side by side. From about 1700 pixels in the window or 210 columns in a terminal, the chosen file is shown beside them: folded text, a picture, the first page of a document or what is in a folder. **F9** in the window and **Ctrl+Q** in a terminal give that place to the panels, and `dn` remembers it. Files that are only in the cloud are not downloaded for this.
- **Upright:** the panels stand above each other. So do the list and the text of mail, your day, the search, Git and music.
- **Small:** one panel at a time. **Tab** goes to the other one.

A list goes on in a second column when it is longer than the panel, and a short list has size and date instead of empty space. Long lines of prose are folded between words, in two or more columns like a newspaper where one line would be too long to read. **F2** in the viewer turns that off and on, and **Ctrl+F2** does it in the editor of the window. The editor in a terminal does not fold; it moves sideways.

### Archives, other computers and a way back

A panel shows an archive, or a folder of another computer, like any other folder. You look into files, edit, copy, move, rename and delete them with the usual keys.

| | Window (`dn --gui`) | Terminal interface |
| :--- | :--- | :--- |
| Open an archive, leave it | Enter, Backspace | Enter, and Enter on `..` |
| Pack the marked files | Shift+F1 | Shift-F1 |
| Unpack into a folder | Shift+F2 | Shift-F2 |
| Another computer | Alt+F1, "Another computer" | Alt-F1, SFTP |
| Give many files new names | Ctrl+F2 | Alt-F6 |
| Take back the last copying, moving or renaming | Ctrl+Z | Ctrl-Z |

- **Archives:** zip, 7z, tar, and tar with gzip, bzip2, xz, lzma, lzip or zstd. A zip or 7z can have a password. For RAR and others the terminal interface uses the programs you have installed, and the window the program your system uses.
- **Other computers** are reached with SFTP, which every SSH server has. Type `name@computer`, or start with `dn sftp://name@computer/folder`. `dn` reads `.ssh/config` and uses your keys and the SSH agent; otherwise it asks for a password and keeps it only until it ends. The first time it shows the key of the computer, and it does not connect when that key is another one later. For a key with a passphrase it asks for that, unless the agent has the key. Keys of PuTTY (`.ppk`) have to be converted for OpenSSH first.
- A file you edit or open with another program comes as a copy and goes back when it is saved. If that is not possible, the copy stays and `dn` says where.
- There is no trash in archives and on other computers.
- Text that is being changed is kept in the folder `dn-unsaved` beside the settings. If `dn` ends without asking, it offers that text at the next start.

### A terminal

**Alt+J** leads to a terminal in the folder of the panel, and from there back to the panels. What runs in it goes on meanwhile. **Alt+Shift+J** opens another one.

It understands what xterm does: 24-bit colours, the mouse, pasting in one piece, and programs that use the whole screen. Almost every key belongs to the shell. `dn` keeps those of the table above, and:

| | Key |
| :--- | :--- |
| Show what has scrolled away, up to 10,000 lines | Shift with Page Up, Page Down, Home and End, or the wheel |
| Choose text | the mouse; two clicks take a word. With Shift also where a program has the mouse |
| Copy, paste | Ctrl+Shift+C and Ctrl+Shift+V in the window; Ctrl-Ins and Shift-Ins in the terminal interface |

The shell is PowerShell or the command prompt on Windows and your login shell elsewhere. The variable `DNR_SHELL`, or a line `shell=` in `gui.ini`, names another one. Windows needs version 10 from October 2018 or later for this.

### Alphabets

Names of files, texts, mail, documents and what you type can be in any alphabet: Latin with all its accents, Greek, Cyrillic, Hebrew, Arabic, Persian, Hindi, Tamil, Thai, Georgian, Chinese, Japanese, Korean and the others, also mixed.

- The window joins the letters of Arabic and Persian, runs lines from right to left where they should, and composes the signs of Hindi, Tamil or Thai, with [harfrust](https://github.com/harfbuzz/harfrust). It has letters for Latin, Greek and Cyrillic inside; those of other alphabets come from the fonts of your system.
- In the terminal interface each letter has its cell. Joining them and turning the order is the work of the terminal: Windows Terminal, Konsole, mlterm and others do some of it, many do not.
- A text file in UTF-8 is read and written as UTF-8, and one in an old Russian code page stays in that. The search finds words without regard to capitals in Latin, Greek and Cyrillic.
- The main direction of a line is always from left to right. Emoji have one colour. System fonts with PostScript outlines (most `.otf` files) are not used.

### Search, tags and metadata

![Tags beside file names and the metadata of a photo](docs/images/gui-tags-metadata.png)

[fd](https://github.com/sharkdp/fd) and [ExifTool](https://exiftool.org) are inside the `dn` binary, on every platform, and so is the code for tags. There is nothing to install.

| | Terminal | Window |
| :--- | :--- | :--- |
| Find files | Alt-F7 | Alt+F7 |
| Tags of the chosen files | F12 | F12 or Alt+F5 |
| Find by tag | Alt-F12 | Alt+F12 or Alt+F6 |
| Metadata | Shift-F12 | Shift+F12 or Alt+F3 |

- **Searching** takes part of a name or patterns, and conditions: `*.jpg;*.png size:+2M newer:7d`, `report older:2026-01-31`, `src type:folder`, `*.txt;-old*` (without the old ones), `re:^img_\d+` (a regular expression).
- **Tags** are stored in a `.tmsu` folder, not inside your files. The database is that of [TMSU](https://tmsu.org), so you can go on using that program beside `dn`. A database covers the folder it was started in and everything below. An existing one is used as it is. Tags follow files that `dn` renames or moves inside that folder. They do not follow files moved with another program, or more than 200 at once with `dn`.
- **Metadata** is stored inside the files. Every change first keeps the previous version as `NAME_original`, and the Undo command goes back to it. Delete those copies when you no longer need them. They still contain what you removed.
- Removing all metadata leaves orientation and colour information. In a PDF, removed metadata can be recovered, so do not rely on it there.

Nothing is unpacked: these three, ELinks and Himalaya run inside `dn`, which starts itself once more for them and writes no program to the disk. Version 1.52 did, and what it left can be deleted: `%LOCALAPPDATA%\DNR` on Windows, `~/Library/Caches/dnr` on macOS and `~/.cache/dnr` elsewhere. To use another copy of a program, set `DNR_FD`, `DNR_TMSU`, `DNR_EXIFTOOL`, `DNR_ELINKS` or `DNR_HIMALAYA` to its full path. How they are built is in [tools/bundle](tools/bundle/build.py).

### Web pages

**Ctrl-F12** opens the HTML file under the cursor, or asks for an address. The window also has **Ctrl+E** for it. [ELinks](https://github.com/rkd77/elinks) loads the page and lays it out as text; it is inside the `dn` binary too.

- In the **terminal** ELinks takes the whole screen. Arrows move between links, Enter follows one, Left goes back, `g` asks for an address, Esc opens its menu and `q` returns to the panels. Its settings, bookmarks and cookies are in the `elinks` folder beside the settings of the window. ELinks itself speaks English only.
- The **window** has a [page reader](docs/GUI.md#web-pages) of its own. It keeps no cookies and no history.
- Scripts do not run, so pages that consist of a program show little or nothing. Addresses with letters outside the Latin alphabet have to be typed in their `xn--` form.
- HTTPS certificates are always checked, against the authorities of your system and a list from Mozilla that is built in. A page that fails the check is not shown.
- On Windows, ELinks in the terminal needs Windows 10 or later.

### Mail

![The list of messages beside the one that is open](docs/images/gui-mail.png)

**F11** opens your mail, in the terminal and in the window. The first time it asks for your name, address and password, and suggests the servers. [Himalaya](https://github.com/pimalaya/himalaya) talks to them; it is inside the `dn` binary too. The keys are the same in both interfaces, and F1 lists them:

| | Key |
| :--- | :--- |
| Mailboxes and accounts | Alt+F1 |
| New message, reply, reply to all, forward | Ctrl+N, F4, Shift+F4, F2 |
| Save the attached files in the folder of the panel | F5 |
| Move, find, delete | F6, F7, F8 |
| Star, read or unread, mark | Ctrl+D, Ctrl+U, Space |
| While writing: send, attach a file, keep as a draft | F9, F5, F2 |

"Send files by mail" in the Utilities or Tools menu begins a message with the files chosen in the panel.

- **Your password** is kept in the password store of the system: Credential Manager on Windows, Keychain on macOS, and what `secret-tool` uses elsewhere, such as GNOME Keyring or KWallet. Without one, or with `DNR_KEYRING=off`, `dn` asks each time it starts. It is never written to a file or a command line.
- **Which mail:** any IMAP and SMTP server that takes a password. Gmail, iCloud and Yahoo want an app password, which you make in the security settings of the account. Outlook.com and Microsoft 365 no longer take passwords, so they do not work yet. A folder with mail (Maildir) can be typed in place of the incoming server. Accounts set up in Himalaya itself appear in the list, too.
- **Connections** are always encrypted and certificates are always checked. Nothing is sent to a server that fails the check.
- **Messages with a web page inside** are shown as text by ELinks. Pictures and trackers on the web are not loaded, and links open only when you follow them.
- The terminal shows the letters of its code page: CP437, or CP866 with `DNLNG=RUS`. Others appear as `?` there, and are kept as they are when you answer. The window shows them.

### Your day

![Today, with the month and what is under the cursor](docs/images/gui-day.png)

**Alt+F11** opens your appointments, tasks, contacts and notes, in the terminal and in the window. Tab goes from page to page: today, the calendar, tasks, people, notes, accounts. The keys are the same in both interfaces, and F1 lists them:

| | Key |
| :--- | :--- |
| Something new, in one line | Ctrl+N |
| Change, or write in a note | Enter |
| Done, or not | Space |
| Delete, take back | F8, Ctrl+Z |
| The note of this day | F9 |
| A letter to this contact | F2 |
| Find; typing in the list does the same | F7 |
| Accounts, synchronise now | Alt+F1, Ctrl+R |

One line says it all: `Dentist tomorrow 14:00-15:00 @Main street` is an appointment, `Pay the rent friday !!` a task, and `Team meeting monday 10:00 every week #Work` comes again and goes to the list Work. English and Russian are understood. Reminders appear in the corner while `dn` runs, whatever else you do.

- **Your files stay yours.** Everything is in the folder `Day` of your documents: .ics for appointments and tasks, .vcf for people and .md for notes, one file for each. `DNR_DAY` chooses another folder. What another program wrote in them is kept, also when `dn` does not know it.
- **The same on your phone.** Accounts bring your day together with a server that speaks CalDAV and CardDAV, such as Nextcloud, iCloud, Fastmail, mailbox.org, Posteo, GMX, WEB.DE or Yahoo. iCloud, Fastmail and Yahoo want an app password. A calendar that is published on the web (.ics) can be read. When something was changed on both sides, the server has its way and yours is kept beside it. Notes are not sent anywhere.
- **Google and Microsoft** let you sign in in your web browser; `dn` never sees that password. They want every program to be registered first. Until `dn` is, make a registration for a desktop program yourself and write `google=ID SECRET` or `microsoft=ID` in `signin.ini` in the folder with the settings.
- **Passwords** are in the password store of the system, as with mail. Connections are encrypted and certificates are checked.
- Enter on an .ics or .vcf file in the panels adds what is in it, for example an invitation from a letter.

### Search everything

![Files, documents and notes with the word, and where it stands in them](docs/images/gui-search.png)

**Shift+F7** opens one box that finds files by their names and by the words in them, and your appointments, tasks, contacts, notes and mail. Results come while you type, and beside the list you see the places with the words. The keys are the same in the terminal and in the window:

| | Key |
| :--- | :--- |
| All, documents, day, mail, pictures, music, programs, folders | Tab |
| Open at the words | Enter |
| View, edit | F3, F4 |
| Show it in its folder | F9 |
| The folders that are looked through | Alt+F1 |

`"two words"` finds exactly these together and `-word` leaves out what has it. `type:pdf`, `in:letters`, `newer:7d`, `older:2026-01-31` and `size:+2M` narrow it down. Capitals and accents do not matter.

- **Nothing is read before you choose a folder.** The first time `dn` asks where to look. It then reads the files there once, keeps an index of their words, and later reads only what has changed while the search is open.
- **The index stays on this computer:** in `%LOCALAPPDATA%\DNR` on Windows, `~/.local/share/dnr` on Linux and FreeBSD, and the folder with the settings on macOS. `DNR_SEEK` chooses another place. It holds the words of your files, so treat it like them. A folder that you take off is removed from it.
- **It reads** text and programs in old and new encodings, Word, Excel, PowerPoint, OpenDocument, RTF, EPUB, web pages, letters (.eml and Maildir), PDF, and the titles of songs. Of other files it finds the name.
- **Left out** are hidden files and what git ignores. Files that are only in the cloud are not downloaded: their names are found. Scanned pages are pictures, so their words are not found.
- **Mail** is looked for on its server, for accounts whose password `dn` knows. Those letters are not in the index.

**Alt+F7** still finds files by name anywhere, without an index.

### PDF documents

![A PDF in the reader](docs/images/gui-pdf.png)

**F3** on a PDF opens it for reading and **F4** opens its pages for editing, in the terminal and in the window. [PDFium](https://pdfium.googlesource.com/pdfium/), the engine of Chrome, is linked into `dn` itself, so nothing is unpacked for it. The keys are the same in both interfaces, and F1 lists them:

| | Key |
| :--- | :--- |
| Turn pages, go to a page | Left and Right, Ctrl+L |
| Contents, find | Alt+F1, F7 |
| Links, and back | Tab and Enter, Alt+Left |
| Copy the text | Ctrl+C |
| All pages, and back to reading | F4, Enter |
| Mark pages | Space, Shift+arrows |
| Copy pages into a new file, add a file, move pages | F5, Shift+F5, F6 |
| Turn or delete pages | Ctrl+Left and Ctrl+Right, F8 |
| Undo, redo | Ctrl+Z, Ctrl+Y |
| Save, save as | F2, Shift+F2 |

"Join into one PDF" in the File menu makes one document of the PDFs and the JPEG and PNG pictures chosen in the panel.

- The **window** shows the pages as they are printed. The **terminal** shows their text, and F8 switches between lines that fit the screen and every word where it stands on the page. Scanned pages have no text, so they need the window.
- **Nothing changes until you save.** The document is written beside the old one first and then takes its place. `dn` asks before it saves a signed document, because that breaks the signature, and before it overwrites changes of another program.
- Protected documents ask for their password. When the author does not allow changes, `dn` does not change pages or copy them out.
- Text and pictures on a page cannot be edited, and forms cannot be filled in. Scripts inside a document never run.

### Word, Excel and PowerPoint

![A workbook in the reader](docs/images/gui-excel.png)

**F3** reads Word (`.docx`, `.doc`), Excel (`.xlsx`, `.xlsb`, `.xls`) and PowerPoint (`.pptx`, `.ppt`) files, their macro and template variants too, in the terminal and in the window. [office_oxide](https://github.com/yfedoseev/office_oxide) is linked into `dn` itself, so neither Office nor anything else has to be installed.

Word and PowerPoint files become pages and have the keys of [PDF documents](#pdf-documents). F2 saves them as a PDF. A workbook shows its sheets:

| | Key |
| :--- | :--- |
| Next or previous sheet, list of sheets | Tab, Shift+Tab, Alt+F1 |
| Go to a cell, a range or a sheet, like `B12` or `B2:D9` | Ctrl+L |
| To the end of the filled cells | Ctrl+arrows |
| Choose cells, and see their sum | Shift+arrows, Ctrl+A |
| Copy the chosen cells | Ctrl+C |
| Find in all sheets | F7, Shift+F7 |
| Follow a link | Enter |

- These files can be **read, not changed**.
- The pages look much like in Office, but lines and pages may break at other places. Charts, diagrams and shapes show their words, and pictures in the formats EMF, WMF and TIFF show their names. An old `.doc` shows few of its fonts and styles, with its pictures at the end.
- A sheet shows the text, colours and results that the file holds. Nothing is calculated. A formula that was saved without a result shows itself, and dates are always written like 2026-12-27.
- Files protected by a password cannot be opened, and neither can RTF and OpenDocument files.

### Pictures

![Cutting out a part of a picture](docs/images/gui-picture.png)

**F3** shows a picture and **F4** changes it, in the terminal and in the window. A terminal shows two pixels in each character cell, in as many colours as it has: 16 million, 256 or 16. The formats are PNG, JPEG, GIF, WebP, TIFF, BMP, ICO, SVG, TGA, PNM, QOI, DDS and HDR, read by [image](https://github.com/image-rs/image) and [resvg](https://github.com/linebender/resvg), which are linked into `dn` itself.

| | Key |
| :--- | :--- |
| Previous or next picture of the folder | Left, Right, Space |
| Larger, smaller, fit, true size | +, -, 0, 1 |
| Cut out a part, size, light and colour, grey, mirror | F4 |
| Turn | Ctrl+Left, Ctrl+Right |
| Undo, redo | Ctrl+Z, Ctrl+Y |
| Save, save under another name or in another format | F2, Shift+F2 |
| Background | F8 |

- The file changes only when you save. The date, place and camera in a JPEG, PNG or WebP photo stay in it, and a photo that was held upright is saved upright.
- `dn` writes PNG, JPEG, WebP without loss, GIF, TIFF, BMP, ICO, TGA, PNM and QOI, with 8 bits for each colour. Before anything would be lost, such as the other pages of a TIFF, it asks. A moving picture can be saved only as GIF.
- An SVG is drawn sharp at any size, and saved as pixels when it is changed. It cannot load other files.
- AVIF, HEIC, JPEG XL and the raw files of cameras are not read.

### Music

![The music player](docs/images/gui-music.png)

**F3** on a song plays it and then the others of its folder, or only the marked ones. **Ctrl+F11** opens the player from any panel. The music goes on when you close it, and the terminal and the window show what is playing at the bottom. The formats are MP3, AAC, FLAC, ALAC, Ogg Vorbis, Opus, WAV, AIFF and CAF, also inside MP4 and Matroska files, and playlists in M3U and PLS. [Symphonia](https://github.com/pdeljanov/Symphonia) decodes them. It is linked into `dn` itself, so no codecs have to be installed.

| | Key |
| :--- | :--- |
| Play or pause | Space |
| Play the chosen song | Enter |
| Previous, next song | Ctrl+Left, Ctrl+Right |
| Ten seconds back, ahead | Left, Right |
| Louder, quieter | +, - |
| In order, repeat all, repeat this song, mixed | F8 |
| Close, and the music goes on | Esc |

- Songs follow each other without a gap, as on the album.
- The sound goes to waveOut on Windows, Audio Queue on macOS, PulseAudio or PipeWire on Linux, and `/dev/dsp` on FreeBSD. A Linux without one of these sound servers stays silent, and `dn` says so.
- Sound with more than two channels is mixed down to two. AAC of the kind HE-AAC, which some radio stations use, is not played.
- Playing never changes a file. Titles and names are shown as they are written in it.
- The fonts inside \dn\ have Latin, Greek and Cyrillic letters. Others, like Arabic and Chinese, appear as \?\ on the pages. The terminal shows the letters of its code page, as with mail.

### Programs

![The editor](docs/images/gui-editor.png)

**F4** opens a file in the editor and **F3** in the viewer. Both colour it by what the text means and not by its look alone, because [Tree-sitter](https://tree-sitter.github.io) reads it as a program, again after each key and only where it changed. It is linked into `dn` itself, with the grammars of C, C++, C#, Java, Kotlin, Swift, Go, Rust, Zig, Dart, Pascal, assembler, Python, Ruby, Lua, R, PHP, JavaScript, TypeScript, Shell, PowerShell, Batch, SQL, Emacs Lisp, Nix, HTML, CSS, XML, JSON, YAML, TOML, INI, Markdown, Makefile, CMake, Dockerfile and patches.

| | Key |
| :--- | :--- |
| What the file defines: functions, classes, headings; type to find one | Alt+F1 |
| Go to a line, or to a line and column as in `120:5` | Ctrl+L |
| Choose the piece around the cursor, then the next larger one | Alt+Up |
| Back to the smaller piece | Alt+Down |
| Make the chosen lines a comment, and back | Ctrl+/ |

**Language servers.** When a server for the language is installed, such as rust-analyzer, gopls, clangd or typescript-language-server, `dn` offers it. It asks once for each project before it starts one, because a server reads the project and may run programs that belong to it.

![Words to complete, and what is wrong](docs/images/gui-code.png)

| | Key |
| :--- | :--- |
| Complete the word. Words also appear while you type; Tab takes one | Ctrl+Space or Alt+/ |
| What is this? | Alt+F12 |
| Go to where it is defined, and back | F12, Alt+Left |
| Where it is used | Shift+F12 |
| The next problem | Alt+F8 |
| Mend or improve this | Alt+Enter |
| Rename it in the whole project | Shift+F6 |
| Lay out the text | Alt+Shift+F in the window, menu Code in the terminal |
| All of it, and starting or stopping the server | F9 in the window, menu Code in the terminal |

`lsp.ini` in the folder with the settings names a server that `dn` does not know, or switches one off:

```ini
[servers]
lua zig = my-server --stdio
py = off
```

- The name of a file says what language it is, or its first line in a script without a name ending.
- Code inside a Markdown or HTML file, and scripts and styles in a page, have the colours of their own language.
- Saving changes only the lines that you changed. The others stay as they were to the last byte, with their tabs, line ends and blanks, and a script that can be run stays one.
- A text of more than 6 MB is shown without this. Typing never waits for the colours.
- Perl, Scala and Haskell are not among the languages. The window still colours a few others, such as Perl, in a simple way.
- The editor in the terminal holds lines of 254 letters and up to 25,000 of them. It asks before it breaks a longer line that you changed, and does not open a longer file.

### Git and comparing files

![The history of a repository and what a commit changed](docs/images/gui-git.png)

**Ctrl+F8** opens the repository that the folder of the panel is in, and **Ctrl+F7** compares two files: the two that are marked, or the one under the cursor with the one of the same name in the other panel. Git is built in with [libgit2](https://libgit2.org) and does not have to be installed.

| In the repository | Key | Between two files | Key |
| :--- | :--- | :--- | :--- |
| Changes, history, branches | Tab | The next difference, the one before | Space, Backspace |
| The lines beside the list, and back | Right, Left | Copy this difference to the other side | F5 |
| Put into the next commit, or take out | Space | Copy it to the left, to the right | Alt+Left, Alt+Right |
| Commit | F2 | Undo, save | Ctrl+Z, F2 |
| Compare, look at a commit, switch to a branch | Enter | Edit this file | F4 |
| Pull, push, only fetch | F5, F6, Shift+F5 | Only the differences, or everything | F9 |
| Find in the history | F7 | Do not count spaces | Shift+F9 |
| Discard, and bring back what was discarded | F8, Ctrl+Z | | |
| New branch, tag | Ctrl+N, Ctrl+T | | |
| History of this file, who wrote each line | Ctrl+H, Ctrl+B | | |
| Everything else: merge, revert, put changes away | F9 | | |

- Single differences of a file go into a commit too: go to the lines with Right and press Space on them.
- After a merge the files with conflicts stand at the top. Edit them, or take one of the two versions with F9; F2 ends the merge.
- Servers are reached with https and SSH. `dn` uses your SSH keys and agent, or asks for a name and a password or token, and gives those to `git` to keep when that is installed.
- **Ctrl+Shift+F8** shows the history of the file under the cursor. In the terminal interface it is in the menu Utilities, where a repository can also be copied from a server.
- Hooks of the repository, signed commits and large files (LFS) are done by the program `git` where it is installed; without it `dn` says so and changes nothing. Rebasing and submodules are left to `git` altogether.

### Commands of your own

![The commands that fit a text](docs/images/gui-mine.png)

**Alt+F10** shows commands that you wrote yourself, in the panels and in the editor. Each is a file with a few lines of [Lua](https://www.lua.org) in the folder `commands` beside the settings. **Ins** makes a new one with an example in it, **F4** changes one, **F8** deletes it and **F1** lists everything a command can do.

```lua
-- name: Number the lines
-- about: Puts a number before each line
-- key: ctrl+alt+n
-- for: text

local n = 0
dn.replace(((dn.chosen or dn.text):gsub("[^\n]+", function(line)
  n = n + 1
  return n .. ". " .. line
end)))
```

A command gets the marked files and the folders of both panels, or the text of the editor. It can ask for a line, let you choose from a list, read, write, copy and move files, run other programs, and then tell `dn` what to show, to open or to put into the text. A mistake names its line, and `dn` leads you there.

- `for` says where it makes sense: `text` for the editor, `files`, `folder`, or endings such as `jpg png`.
- The key works where `dn` does not use it itself. Ctrl+Alt with a letter is always free.
- Commands run beside `dn`, so one that hangs does not stop it. **Esc** ends it.
- A command may do everything that you may do yourself. Read one that you got from somebody else before you run it.

---

## Automated Verification

The GUI and the command line have their own tests (Python standard library only):

```sh
python3 tests/test_gui_cli.py dist/dn-linux-x86_64       # behaviour, needs no display
python3 tests/test_gui_window.py dist/dn-linux-x86_64    # a real window
```

They also drive the terminal interface in a pseudo-terminal, which on Windows needs `pywinpty`. Tests of searching, tags, metadata, web pages, mail, PDF documents, Office files, pictures, music, programs, Git and your own commands are skipped when `dn` was built without those programs. The mail tests use servers on your own computer, need `openssl` for a certificate, and run against a real IMAP server where Dovecot is installed. The music tests write what is heard to a file and compare it, and play to a PulseAudio server without loudspeakers where `pulseaudio` is installed.

The TUI is verified headlessly in real pseudo-terminals using [`tools/surfaces/dn_surface.py`](tools/surfaces/dn_surface.py) (powered by `surfacekit.py`):

```sh
DN_EXE=dist/dn-linux-x86_64 python3 tools/surfaces/dn_surface.py --json selftest
```

---

## License

DOS Navigator 1.51 Open Source License (Copyright © 1991–1999 RIT Research Labs). All original copyright notices and license headers are preserved in the source files.

The embedded GUI fonts are modified versions of Inter, Source Code Pro and Noto Sans under the SIL Open Font License 1.1, see [RESOURCE/FONTS](RESOURCE/FONTS/README.md).
