/* WebAssembly's library has no such header. See dnr_wasm.h. */
#ifndef DNR_TERMIOS_H
#define DNR_TERMIOS_H
typedef unsigned int tcflag_t;
typedef unsigned char cc_t;
#define NCCS 32
struct termios {
	tcflag_t c_iflag, c_oflag, c_cflag, c_lflag;
	cc_t c_cc[NCCS];
};
#define VERASE 2
#define VTIME 5
#define VMIN 6
#define IGNBRK 1
#define BRKINT 2
#define PARMRK 010
#define ISTRIP 040
#define INLCR 0100
#define IGNCR 0200
#define ICRNL 0400
#define IXON 02000
#define OPOST 1
#define CSIZE 060
#define CS8 060
#define PARENB 0400
#define ISIG 1
#define ICANON 2
#define ECHO 010
#define ECHONL 0100
#define IEXTEN 0100000
#define TCSANOW 0
#ifdef __cplusplus
extern "C" {
#endif
int tcgetattr(int, struct termios *);
int tcsetattr(int, int, const struct termios *);
#ifdef __cplusplus
}
#endif
#endif
