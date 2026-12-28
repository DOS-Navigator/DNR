### What is new

- **Archives are folders.** Enter opens .zip, .7z, .tar and its compressed kinds in the panel, in both interfaces. Look, edit, copy, rename and delete in them as anywhere else. **Shift+F1** packs, **Shift+F2** unpacks. A .zip or .7z can have a password (AES-256).
- **Other computers are folders too**, through SFTP: Alt+F1 leads there. It uses your keys, those with a passphrase too, and your `.ssh/config`, or asks for a password.
- **Ctrl+Z in the panel takes back** the last copying, moving or renaming.
- **Many names at once.** Alt-F6, Ctrl+F2 in the window, gives the marked files new names after a pattern and shows them before anything changes.
- **Text that was not saved is offered again** when `dn` ended without asking, for example because the power failed.
- Copying in the terminal interface knows names of any length and alphabet and files above 4 GB.
- After looking at pictures or hearing music in the terminal interface the cursor stands on the last file that was shown.
- Leaving a folder that is gone no longer ends the terminal interface.

Known limits: RAR archives need a program that is installed. Keys of PuTTY (.ppk) have to be converted for OpenSSH first.
