### What is new

- **`dn` no longer writes programs to the disk.** Version 1.52 unpacked fd, TMSU, ExifTool, ELinks and Himalaya into a cache folder before it could use them. Now they run inside `dn`. You can delete what 1.52 left: `%LOCALAPPDATA%\DNR` on Windows, `~/Library/Caches/dnr` on macOS, `~/.cache/dnr` elsewhere.
- Messages with a web page inside are no longer written to a temporary file to show them.
- **Tags** are now handled by code of `dn` itself. It uses the same database as TMSU, so existing tags stay, and TMSU works beside it.
- **ELinks** is the same program on every system now, and looks and works the same everywhere. Very long pages take longer to load than before.
- ExifTool on Windows is the same as elsewhere now. It no longer has some extra modules, which read compressed metadata in a few rare formats.

Not tried on real hardware: sound on macOS and FreeBSD.