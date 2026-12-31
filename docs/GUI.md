# The graphical interface

`dn --gui` opens DOS Navigator Revived in a window. It is the same file as the terminal interface: nothing to install, and no toolkit, font or graphics driver to depend on.

```text
dn --gui                    open where you left off
dn --gui LEFT RIGHT         open two folders, absolute or relative
dn --gui --theme chart      night, chart, classic or contrast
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
| Ctrl+E | Open a web page | F11 | Mail |
| Ctrl+F11 | Music | Shift+F11, Ctrl+Shift+F11 | Play or pause, next song |
| Alt+F11 | Your day | Shift+F7, Ctrl+Shift+F | Search everything |
| Ctrl+F8, Ctrl+Shift+F8 | Git, history of this file | Ctrl+F7 | Compare files |
| Alt+F10 | My commands | Ctrl+F9 | Next theme |
| Shift+F1, Shift+F2 | Pack, unpack | Ctrl+Z | Take back copying, moving, renaming |
| Ctrl+F2 | Rename many | Ctrl+P | Find a command |
| F2, F3, F4 | Rename, view, edit | F1 | Every key |
| Alt+X | Quit | | |

The mouse works too, and calls the same commands.

![Command search](images/gui-commands.png)

## Several things at once

Whatever you open is a page of its own and stays open. A row at the top shows them as soon as there are two.

| Key | Action |
| :--- | :--- |
| Alt+0 | List of all pages; F8 closes one |
| Ctrl+Tab, Ctrl+Shift+Tab | The next page, the one before |
| Alt+Z | Two pages side by side, and back |
| Ctrl+W | Close this page |
| Alt+J | To the terminal, and back to the panels |
| Alt+Shift+J | Another terminal |

The pages are there again when you start `dn --gui` the next time. A program that runs in a terminal is not, only the shell in its folder.

## Every size of window

You need not arrange anything: `dn` takes the layout that suits the width, the height and the shape of its window.

- In a wide window, the chosen file is shown beside the panels, and files stay beside a document you open. **F9** takes the first away, **Alt+Z** the second, and both are remembered.
- In an upright window, such as half of a screen or a turned monitor, the panels stand above each other, and so do the list and the text of mail, your day, the search, Git and music.
- In a small one, there is one panel at a time, with the folder of the other in a line below it. **Tab** goes there.

Lists that are longer than their panel go on in a second column. Prose is folded between words, in the editor too, and stands in columns like a newspaper where a line would be too long to read. Up, Down, Home and End then go by what you see. **F2** in the viewer and **Ctrl+F2** in the editor turn folding off and on. Code is never folded unless you ask for it.

## Finding files

**Alt+F7** searches the folder and everything below it with the built-in [fd](https://github.com/sharkdp/fd). Type part of a name, or patterns such as `*.jpg;*.png`, and add conditions if you need them: `size:+2M`, `size:-10k`, `newer:7d`, `older:2026-01-31`, `type:folder`, `-old*` to leave names out, or `re:` before a regular expression. Hidden and git-ignored files are included.

## Tags and metadata

Tags in the format of [TMSU](https://tmsu.org) and [ExifTool](https://exiftool.org) are built in: the GUI can label files and edit what is stored inside them. The [README](../README.md#search-tags-and-metadata) explains where both are kept.

![Tags and metadata](images/gui-tags-metadata.png)

- **F12** or **Alt+F5** edits the tags of the chosen files. Type to find a tag or make a new one, such as `boat` or `year=2026`, and press Enter. With several files, a dash marks a tag that only some of them have.
- **Alt+F12** or **Alt+F6** finds files by tag. Tab completes a tag. Queries can use `and`, `or`, `not` and comparisons: `boat and year > 2020`.
- **Shift+F12** or **Alt+F3** shows metadata. Type to filter, Enter changes a value, Del clears it, F8 removes everything and F9 goes back to the previous version. With several files a change applies to all of them.
- **F9** in the panels previews the metadata of files that are not text.

## Web pages

**Ctrl+E** or **Ctrl+F12** shows the HTML file under the cursor, or asks for an address. The page appears as text, laid out by the built-in [ELinks](https://github.com/rkd77/elinks), in the theme you use.

![A web page in the reader](images/gui-web.png)

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| Tab, Shift+Tab | Next, previous link | Ctrl+L | Type an address |
| Enter | Open the link | F7, Shift+F7 | Find, find again |
| Backspace, Alt+Left | Back | Ctrl+R | Load again, fitted to the window |
| Alt+Right | Forward | F4 | Open in your web browser |

The reader is for reading: forms cannot be filled in, scripts do not run, and no cookies or history are kept. A page from the web cannot open files on your computer. For forms and logins use F4, or ELinks in the terminal interface.

## Mail

**F11** opens your mail, with the built-in [Himalaya](https://github.com/pimalaya/himalaya). The first time it asks for the account. The [README](../README.md#mail) explains which servers work and where the password is kept.

![Mail](images/gui-mail.png)

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| Enter | Open the message, or its link | Ctrl+N | New message |
| Esc | Back | F4, Shift+F4 | Reply, reply to all |
| Tab | Next link, or the list | F2 | Forward |
| Ctrl+Up, Ctrl+Down | Previous, next message | F5 | Save the attached files |
| Alt+F1 | Mailboxes and accounts | F6 | Move to another mailbox |
| Space, Ctrl+A | Mark one, all | F7, Shift+F7 | Find, find again |
| Ctrl+D | Star | F8 | Move to the trash |
| Ctrl+U | Read or unread | Ctrl+R | Look for new mail |

**F7** in the list searches the mailbox: words, or `from:anna`, `subject:boat`, `is:unread`, `date:3d`.

While you write, **F9** or **Ctrl+Enter** sends, **F5** attaches a file and **F2** keeps a draft. **F4** in Drafts goes on with it. A message that the server refuses stays open with the reason, so nothing you wrote is lost. "Send files by mail" in the Tools menu begins a message with the files chosen in the panel.

## Your day

![Today, with the month and what is under the cursor](images/gui-day.png)

**Alt+F11** shows what today and the next days bring, with the month beside it. Tab goes on to the calendar, tasks, people, notes and accounts.

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| Ctrl+N | Something new, in one line | Enter | Change it |
| Space | Done, or not | F8, Ctrl+Z | Delete, take back |
| F9 | The note of this day | F2 | Write a letter to this contact |
| F7, or letters | Find | Alt+F1 | Accounts |
| Arrows, Page Up, Page Down, Home | Days, months, today | Ctrl+R | Synchronise now |

A reminder appears in the corner of the window, over whatever is open. **Alt+F11** goes to it and **Esc** puts it away. The [README](../README.md#your-day) tells what can be typed, where the files are and which servers work.

## Search everything

![The search with its results and the places with the words](images/gui-search.png)

**Shift+F7** finds files by their names and by the words in them, documents, appointments, tasks, contacts, notes and mail. The first time, choose the folders with **Space**; nothing is read before that.

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| Letters | What to look for | Tab, Shift+Tab | Next, previous kind |
| Up, Down, Page Up, Page Down | Choose a result | Enter | Open it at the words |
| F3, F4 | View, edit | F9 | Show it in its folder |
| Alt+F1 | The folders | Ctrl+N | Another folder |
| Ctrl+R | Read what has changed now | Esc | Empty the box, then close |

The [README](../README.md#search-everything) tells what can be typed, what is read and where the index is.

## PDF documents

**F3** opens a PDF for reading, with [PDFium](https://pdfium.googlesource.com/pdfium/), which is part of `dn` itself.

![A PDF in the reader](images/gui-pdf.png)

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| Left, Right | Previous, next page | Ctrl+= and Ctrl+- | Larger, smaller |
| Space, PgDn, PgUp | Go on, go back | Ctrl+0 | Fit the page again |
| Ctrl+L | Go to a page | F7, Shift+F7 | Find, find again |
| Alt+F1 | Contents | Ctrl+C | Copy the selection or the page |
| Tab, Enter | Next link, follow it | F8 | Dark or white paper |
| Alt+Left, Alt+Right | Back, forward | F4 | All pages |

**F4**, there or in the panel, shows all pages side by side. Mark some with **Space** or **Shift+arrows**, as you mark files. Then **F5** copies them into a new file, **F6** moves them, **F8** deletes them and **Ctrl+Left** and **Ctrl+Right** turn them. **Shift+F5** adds the pages of another PDF.

![All pages of a PDF](images/gui-pdf-pages.png)

**Ctrl+Z** takes back any step, and nothing changes on the disk until you save with **F2** or **Shift+F2**. "Join into one PDF" in the File menu makes one document of the chosen files. The [README](../README.md#pdf-documents) has the limits.

## Word, Excel and PowerPoint files

**F3** opens them with [office_oxide](https://github.com/yfedoseev/office_oxide), which is part of `dn` itself. Word and PowerPoint files have pages and the keys of a PDF. They cannot be changed, and **F2** saves them as a PDF.

![A Word file in the reader](images/gui-word.png)

An Excel file shows its sheets. The line above the cells tells all about the chosen one: its text, formula, note and link.

![A workbook in the reader](images/gui-excel.png)

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| Tab, Shift+Tab | Next, previous sheet | Shift+arrows, Ctrl+A | Choose cells and see their sum |
| Alt+F1 | List of sheets, with the hidden ones | Ctrl+C | Copy, for a spreadsheet or as text |
| Ctrl+L | Go to `B12`, `B2:D9` or a sheet | F7, Shift+F7 | Find, find again |
| Ctrl+arrows | To the end of the filled cells | Enter | Follow the link |
| Ctrl+Home, Ctrl+End | First, last cell | F8 | White paper, or the colours of the theme |

The [README](../README.md#word-excel-and-powerpoint) has the limits.

## Pictures

**F3** shows a picture, and the arrows go through the others of the folder. **F4** opens the list of changes. The preview (**F9**) shows pictures as well.

![Cutting out a part of a picture](images/gui-picture.png)

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| Left, Right, Space | Previous, next picture | F4 | Changes: cut out, size, light, grey, mirror |
| Home, End | First, last picture | Ctrl+Left, Ctrl+Right | Turn |
| Ctrl+=, Ctrl+- or +, - | Larger, smaller | Ctrl+Z, Ctrl+Y | Undo, redo |
| Ctrl+0, Ctrl+1 or 0, 1 | Fit the window, true size | F2, Shift+F2 | Save, save as |
| Arrows, when it is larger than the window | Move it | F8 | Background: plain, white or black |
| Enter | Stop or play a moving picture | Esc | Close |

To cut out a part, move the frame with the arrows, and change its size with **Shift** and the arrows. **Ctrl** makes steps of one pixel. **Enter** cuts it out. For brightness, contrast and colour, **Up** and **Down** choose, **Left** and **Right** change, **Enter** keeps it.

With the mouse, the wheel goes to the next picture, or with **Ctrl** makes it larger. Dragging moves a large picture, or draws the frame.

The [README](../README.md#pictures) has the formats and limits.

## Music

**F3** on a song plays it and then the rest of its folder, or only the marked songs. **Ctrl+F11** opens the player from the panels. When you close it, the music goes on, and the bottom bar shows the song. **Shift+F11** pauses it there and **Ctrl+Shift+F11** goes to the next one.

![The music player](images/gui-music.png)

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| Space | Play or pause | Ctrl+Left, Ctrl+Right | Previous, next song |
| Up, Down, Enter | Choose a song and play it | Left, Right | Ten seconds back, ahead |
| +, - | Louder, quieter | F8 | In order, repeat all, repeat this song, mixed |
| Esc | Close; the music goes on | | |

With the mouse, drag the time or the loudness, and turn the wheel to go through the list. Closing the player while it is paused puts the music away.

The [README](../README.md#music) has the formats and limits.

## Editing programs

**F4** edits a file and **F3** shows it. Programs have colours by what each word is, and so has the preview in the panels.

![The editor](images/gui-editor.png)

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| Alt+F1 | List what is defined; type to find a name | Ctrl+L | Go to a line |
| Alt+Up | Choose the next larger piece | Alt+Down | Back to the smaller one |
| Ctrl+/ | Make the lines a comment, and back | Tab, Shift+Tab | Move the chosen lines right, left |
| F7, Shift+F7 | Find, find next | Ctrl+Z, Ctrl+Y | Undo, redo |

With a language server that you have installed the editor also completes words and shows what is wrong:

![Words to complete, and what is wrong](images/gui-code.png)

| Key | Action | Key | Action |
| :--- | :--- | :--- | :--- |
| Ctrl+Space | Complete the word | Alt+F12 | What is this? |
| F12, Alt+Left | To where it is defined, back | Shift+F12 | Where it is used |
| Alt+F8 | Next problem | Alt+Enter | Mend or improve this |
| Shift+F6 | Rename everywhere | Alt+Shift+F | Lay out the text |
| F9 | All of these, and stopping the server | | |

The [README](../README.md#programs) has the languages, servers and limits.

## Git and comparing files

![The history of a repository](images/gui-git.png)

**Ctrl+F8** opens the repository of this folder: its changes, history and branches. **F9** there lists everything that can be done with the row under the cursor, with the keys. **Ctrl+F7** compares two files side by side; **F5** copies a difference to the other side and **Space** goes to the next one. The [README](../README.md#git-and-comparing-files) has all keys.

## Commands of your own

![The commands that fit a text](images/gui-mine.png)

**Alt+F10** shows the commands that you wrote in Lua. **Ins** makes one, **F4** changes it, **F1** lists what it can do. They are found with **Ctrl+P** too, and may have a key of their own. The [README](../README.md#commands-of-your-own) shows one.

## Themes and size

**Ctrl+F9** changes the theme: Night Watch, Paper Chart, Classic Blue (the colours of DN 1.51) and High Contrast. The accent colour has one meaning everywhere: you are here. `dn --selftest` checks that text in every theme meets the WCAG AA contrast ratio.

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
- Lines have left to right as their main direction, also when all of their letters run the other way.
- On Wayland it runs through XWayland, which desktops normally include. There is no native Wayland backend.
- Copying keeps dates and basic permissions, but not extended attributes or access control lists.
- RAR, ISO and CAB archives open in the program your system uses for them. The others are folders.

## How it is built

The sources are in `src/pascal/gui`, in plain Free Pascal.

| File | Contents |
| :--- | :--- |
| `dngfont.pas`, `dngdraw.pas` | TrueType rasteriser and drawing into a pixel buffer |
| `dngwin.pas`, `dngx11.inc`, `dngcocoa.inc` | Windows, X11 and macOS windows, and one without a display |
| `dngapp.pas`, `dngover.inc`, `dngview.inc` | Panels, dialogs, viewer and editor |
| `dngcmd.pas`, `dngtheme.pas` | The command table (keys, menus and help come from it) and the themes |
| `dngfs.pas`, `dngjob.pas` | Files, trash, copy and move |
| `dngtool.pas`, `dngmeta.inc`, `dngweb.inc` | Running fd, the tags, ExifTool and ELinks, and the dialogs for them. `../TAGMETA.PAS` has those of the terminal interface |
| `dngmail.pas`, `dngmbox.inc` | Accounts, passwords and messages through Himalaya, and the screens for them. `../MAILVIEW.PAS` has those of the terminal interface |
| `dngday.pas`, `dngsync.pas`, `dngdays.inc` | Your day and its accounts, and the screen for them. `../DAYVIEW.PAS` has that of the terminal interface |
| `dnggit.pas`, `dngdiff.pas`, `dnggits.inc` | Git and comparing files, and the screens for them. `../GITVIEW.PAS` and `../DIFFVIEW.PAS` have those of the terminal interface |
| `dnglsp.pas`, `dnglsps.inc` | Language servers, and what the editor shows of them. `../LSPVIEW.PAS` has that of the terminal interface |
| `dngown.pas`, `dngowns.inc` | The user's own commands, and the screens for them. `../OWNVIEW.PAS` has those of the terminal interface |
| `dngseek.pas`, `dngseeks.inc` | The search, and the screen for it. `../SEEKVIEW.PAS` has that of the terminal interface |
| `dngpdf.pas`, `dngpages.inc` | PDF documents through PDFium, and the screens for them. `../PDFVIEW.PAS` has those of the terminal interface |
| `dngsheet.pas`, `dngsheets.inc` | A workbook, and the screen for it. `../SHEETVW.PAS` has that of the terminal interface |
| `dngcli.pas` | The command line |

PDFium is a library inside the binary, made by `tools/bundle/pdf.py`. A damaged document must not take the file manager down with it, so `dn` starts itself a second time to read PDFs and talks to that process through a pipe. The same process reads Office files: `tools/bundle/office` lays out Word and PowerPoint files and hands them to PDFium as a PDF in memory.

fd, ExifTool, ELinks, Himalaya and the tags are in this library, too. `dn --tool fd ...` behaves like the program fd, and that is what both interfaces start. No program is written to the disk for it. ExifTool is written in Perl, which is linked in and takes its modules from the memory of `dn`. The licence of ELinks does not let it become a part of `dn`, so it is a WebAssembly file, the same on every system, and `dn` interprets it: `tools/bundle/office/src/wasi.rs` gives it files, the network, encryption and the terminal.

On Windows two copies called `dn --spare` wait in the background while `dn` is open, and end with it. A tool then starts at once, also on a computer where the virus scanner reads the whole of `dn` each time it is started.

Each platform only has to show a pixel buffer and report events, so everything above that layer is the same code on every system. X11 is spoken directly over its socket, which keeps the Linux binary static.

`--headless` runs the real application without a display. The tests use it, and so do the screenshots on this page:

```sh
python3 tests/test_gui_cli.py dist/dn-linux-x86_64       # behaviour, any system
python3 tests/test_gui_window.py dist/dn-linux-x86_64    # a real window
dn --gui --headless 1280x800 LEFT RIGHT --script down space f5 shot:copy.png
```
