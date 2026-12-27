### What is new

- **`dn` no longer writes programs to the disk.** Version 1.52 unpacked fd, TMSU, ExifTool, ELinks and Himalaya into a cache folder before it could use them. Now they run inside `dn`. You can delete what 1.52 left: `%LOCALAPPDATA%\DNR` on Windows, `~/Library/Caches/dnr` on macOS, `~/.cache/dnr` elsewhere.
- Messages with a web page inside are no longer written to a temporary file to show them.
- **Tags** are now handled by code of `dn` itself. It uses the same database as TMSU, so existing tags stay, and TMSU works beside it.
- **ELinks** is the same program on every system now, and looks and works the same everywhere. Very long pages take longer to load than before.
- ExifTool on Windows is the same as elsewhere now. It no longer has some extra modules, which read compressed metadata in a few rare formats.
- **Macs with Apple silicon:** version 1.52 read the size and the date of every file wrongly there. Text files opened read-only, copies lost their date, and the built-in programs did not start. If you copied or moved files between disks with it, their dates may be wrong. The contents came out right when we tested that.
- The terminal interface no longer hangs in a folder whose path has more than 80 characters.
- Documents, web pages and mail open also when the home folder does not exist.
- On Windows two copies of `dn` wait in the background while it is open, so that tools start at once. They end with it.

Not tried on real hardware: sound on macOS and FreeBSD.