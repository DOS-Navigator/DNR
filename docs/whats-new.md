### What is new since 1.57.0

- **Descriptions are not lost any more.** When a file was copied, moved or renamed in the terminal interface and the `descript.ion` or `files.bbs` of its new folder could not be written, for example because it was read-only or open in another program, version 1.57.0 moved the file but lost its description without saying so. Now the description stays at the old place, and `dn` says why.
- **Unsaved text is offered more reliably.** On Linux, macOS and FreeBSD it could happen that `dn` ended without asking, kept the text, and did not offer it at the next start, because a helper program that `dn` had just started was still there. Such a text is in the folder `dn-unsaved` beside the settings, and version 1.57.1 offers it unless that helper still runs.

All that came with 1.57.0, such as the terminal, archives and other computers as folders, your day, searching everything, Git and language servers, is in the [notes of version 1.57.0](https://github.com/DOS-Navigator/DNR/releases/tag/v1.57.0).
