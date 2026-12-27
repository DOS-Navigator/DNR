### What is new

- **A graphical interface** in the same file: `dn --gui`. Every function has a key, in the same place as in the terminal.
- **Search** in files and folders (fd), **tags** (TMSU) and **metadata** (ExifTool) in both interfaces.
- **Web pages** (ELinks) and **mail** (Himalaya) without leaving the panels.
- **PDF documents:** read and search them, and turn, move, copy, delete or join pages (PDFium).
- **Word, Excel and PowerPoint files:** read, and save as PDF. Old and new formats.
- **Pictures:** viewer, previews and simple changes, SVG included.
- **Music:** a player that goes on while you work, without gaps between songs.
- **Programs in the editors:** colours for about forty languages, a list of definitions, choosing by pieces, and comments (Tree-sitter).
- **The terminal's editor no longer damages files.** Earlier releases turned tabs into blanks when saving, gave every line a Windows line end, and on 64-bit systems dropped everything after line 8,190. Now only the lines that you changed are written anew.
- **Repairs:** the file dialog of the terminal works again on Linux and no longer crashes on Windows, names with spaces are kept, several marked files can be copied, and the Windows programs can be moved in memory and run in an app container.

The programs are larger now, because all of this is inside them. In the terminal's editor, Ctrl+L goes to a line; the last search is repeated with Shift+F7 only.

Not tried on real hardware: sound on macOS and FreeBSD.