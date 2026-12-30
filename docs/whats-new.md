### What is new since 1.52.1

**Working in it all day**

- **Several things stay open.** Files, documents, tables, pictures, web pages, mail, music and terminals no longer replace each other. In the window they are pages, in the terminal interface windows. **Alt+0** lists them, **Alt+Z** puts two side by side in the window, and they are there again when `dn` starts the next time.
- **A terminal.** **Alt+J** leads to your own shell in the folder of the panel, and back. Programs that use the whole screen, the mouse and 24-bit colours work in it.
- **Every alphabet.** Names, texts and what you type can be Greek, Persian, Hebrew, Hindi, Thai, Chinese and so on, also mixed, in both interfaces.
- **Your day.** **Alt+F11** opens appointments, tasks, contacts and notes. One line makes something new: `Dentist tomorrow 14:00-15:00 @Main street`. They are ordinary .ics, .vcf and .md files in the folder `Day` of your documents, and accounts synchronise with servers that speak CalDAV and CardDAV, such as Nextcloud, iCloud or Fastmail.
- **Search everything.** **Shift+F7** finds files by their names and by the words in them, and your appointments, tasks, contacts, notes and mail. You choose the folders, nothing is read before that, and the index stays on your computer.

**Files**

- **Archives are folders.** Enter opens .zip, .7z, .tar and its compressed kinds in the panel. **Shift+F1** packs, **Shift+F2** unpacks. A .zip or .7z can have a password (AES-256).
- **Other computers are folders too**, through SFTP: Alt+F1 leads there. It uses your keys and your `.ssh/config`, or asks for a password.
- **Ctrl+Z in the panel takes back** the last copying, moving or renaming.
- **Many names at once.** Ctrl+F2 in the window, Alt-F6 in the terminal interface, gives the marked files new names after a pattern and shows them before anything changes.
- **Text that was not saved is offered again** when `dn` ended without asking, for example because the power failed.

**Programs**

- **Git.** **Ctrl+F8** shows changes, history and branches, commits, merges, pulls and pushes, without Git being installed.
- **Compare files.** **Ctrl+F7** shows two files side by side and copies differences from one to the other.
- **Language servers.** The editor completes words, shows problems, goes to definitions and renames across the project, with the servers that you have installed. `dn` asks before it starts one for a project.
- **Commands of your own.** **Alt+F10** shows commands written in Lua. They work with the marked files or the text in the editor, can ask questions, and may have their own key.

**Changed keys**

- In the terminal interface **Alt-J** opens the terminal and no longer justifies a paragraph; Ctrl-B J still does. **Alt-F10** shows your own commands and no longer sets custom video mode 1, which is in the menu. **Shift-F7** no longer formats a diskette; that is in the menu "Disk".
- **Next song** is Ctrl+Shift+F11, no longer Alt+F11.
- The menu entries for serial links and dialling are gone. They did nothing any more.

**Mended**

- The terminal interface copies names of any length and alphabet and files above 4 GB, shows names on Windows that it replaced with question marks before, and edits UTF-8 as UTF-8.
- Leaving a folder that is gone no longer ends the terminal interface.
- Files made in summer time show their right time in winter, and the other way round. The terminal interface was an hour off, and so was the window outside Windows.
- On Linux, macOS and FreeBSD the clock follows `TZ`.

Known limits: Google and Microsoft want `dn` to be registered with them before it can use their calendars; until that is done, the README tells how to use a registration of your own. The words on scanned pages are not found. RAR archives need a program that is installed. Terminals need Windows 10 from October 2018 or later. Rebasing and submodules are left to the program `git`, and hooks, signed commits and large files (LFS) need it to be installed.
