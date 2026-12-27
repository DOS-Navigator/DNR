/* WebAssembly's library has no such header. See dnr_wasm.h. */
#ifndef DNR_IOCTL_H
#define DNR_IOCTL_H
#define TIOCGWINSZ 0x5413
struct winsize { unsigned short ws_row, ws_col, ws_xpixel, ws_ypixel; };
int ioctl(int, int, ...);
#endif
