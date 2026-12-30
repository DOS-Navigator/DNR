### What is new since 1.57.0

- **Descriptions are not lost any more.** When a file was copied, moved or renamed in the terminal interface and the `descript.ion` or `files.bbs` of its new folder could not be written, for example because it was read-only or open in another program, version 1.57.0 moved the file but lost its description without saying so. Now the description stays at the old place, and `dn` says why.
- **Searching everything no longer jumps to the folders while you type.** When `dn` started its search slowly, it could put the list of folders in the place of the results, and Enter then let it read the first of them, the desktop, instead of opening what was found. If a folder is ticked under "Where" that you did not choose, take it off with Space: its index goes with it.
- **Unsaved text** is offered again also when `dn` ended in the moment in which it kept that text for the first time.
- **No first letter is lost in the window.** After an arrow key or a function key, `dn --gui` dropped the next character when it came from a key without a shortcut of its own: `ö`, `ß` or `é`, the decimal key, the `<` beside the left Shift, the emoji panel, the touch keyboard or an input method. A new folder `.config` could become `config`.

All that came with 1.57.0, such as the terminal, archives and other computers as folders, your day, searching everything, Git and language servers, is in the [notes of version 1.57.0](https://github.com/DOS-Navigator/DNR/releases/tag/v1.57.0).
