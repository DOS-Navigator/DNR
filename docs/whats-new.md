### What is new since 1.57.1

- **`dn` takes the shape of its window and its terminal.** Panels stand side by side, above each other or one at a time, whatever suits the width and the height, and the chosen file is shown beside them where it is wide: from about 1700 pixels, or 210 columns in a terminal. Mail, your day, the search, Git and music do the same with their lists and texts. **F9** in the window and **Ctrl+Q** in a terminal turn the file beside the panels off and on.
- **No empty halves.** A long list goes on in the next column, a short one shows size and date. Prose is folded between words and stands in columns where one line would be too long to read, also while you edit it in the window (**Ctrl+F2** unfolds).
- **Small terminals work.** From 40 columns, the bars at the top and the bottom shorten their words instead of losing keys, and a dialog that is larger than the screen follows the field you are in. Terminals with up to 500 columns are used to the edge; before, `dn` could end in very wide ones.
- **A file that cannot be read is not shown as empty.** When another program had locked a file, the editor of the terminal interface showed it without its text, and saving then would have lost it. Now `dn` says that it cannot be read, and files that others are writing, such as logs, open.
- **The clock stays a clock.** After a key with Shift or Ctrl, a number or the date could flash in its place in a terminal.
- **Changes to your calendar by other programs** are noticed also when they come right after the last one and the text is as long as before.

### What was new in 1.57.1

- **Descriptions are not lost any more.** When a file was copied, moved or renamed in the terminal interface and the `descript.ion` or `files.bbs` of its new folder could not be written, for example because it was read-only or open in another program, version 1.57.0 moved the file but lost its description without saying so. Now the description stays at the old place, and `dn` says why.
- **Searching everything no longer jumps to the folders while you type.** When `dn` started its search slowly, it could put the list of folders in the place of the results, and Enter then let it read the first of them, the desktop, instead of opening what was found. If a folder is ticked under "Where" that you did not choose, take it off with Space: its index goes with it.
- **Unsaved text** is offered again also when `dn` ended in the moment in which it kept that text for the first time.
- **No first letter is lost in the window.** After an arrow key or a function key, `dn --gui` dropped the next character when it came from a key without a shortcut of its own: `ö`, `ß` or `é`, the decimal key, the `<` beside the left Shift, the emoji panel, the touch keyboard or an input method. A new folder `.config` could become `config`.

All that came with 1.57.0, such as the terminal, archives and other computers as folders, your day, searching everything, Git and language servers, is in the [notes of version 1.57.0](https://github.com/DOS-Navigator/DNR/releases/tag/v1.57.0).
