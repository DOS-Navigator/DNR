/* What ELinks needs of a Unix that WebAssembly does not have. Every source file of
 * ELinks gets to see this first. The functions are in dnr_wasm.c.
 *
 * Part of DOS Navigator Revived, under the GPL, version 2, like ELinks. */

#ifndef DNR_WASM_H
#define DNR_WASM_H

#include <stddef.h>
#include <poll.h>
#include <signal.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>

/* Being stopped with Ctrl-Z is not for a program that dn runs */
#undef SIGSTOP
#undef SIGTSTP
#undef SIGTTIN
#undef SIGTTOU

#ifndef SO_ERROR
#define SO_ERROR 4
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* The library has these too, but they can do less there */
#define DNR_OWN(name) __asm__("dnr_" #name)
int accept(int, struct sockaddr *__restrict, socklen_t *__restrict) DNR_OWN(accept);
int chmod(const char *, mode_t) DNR_OWN(chmod);
int getsockopt(int, int, int, void *__restrict, socklen_t *__restrict) DNR_OWN(getsockopt);
int ioctl(int, int, ...) DNR_OWN(ioctl);
struct tm *localtime(const time_t *) DNR_OWN(localtime);
struct tm *localtime_r(const time_t *__restrict, struct tm *__restrict) DNR_OWN(localtime_r);
int poll(struct pollfd *, nfds_t, int) DNR_OWN(poll);
int select(int, fd_set *__restrict, fd_set *__restrict, fd_set *__restrict, struct timeval *__restrict) DNR_OWN(select);

int bind(int, const struct sockaddr *, socklen_t);
int connect(int, const struct sockaddr *, socklen_t);
int getpeername(int, struct sockaddr *__restrict, socklen_t *__restrict);
int getsockname(int, struct sockaddr *__restrict, socklen_t *__restrict);
int listen(int, int);
int setsockopt(int, int, int, const void *, socklen_t);
int socket(int, int, int);

int getuid(void);
int geteuid(void);
int mkstemp(char *);
int pipe(int *);
int system(const char *);
char *tempnam(const char *, const char *);
mode_t umask(mode_t);

/* These are dn's own */
#define DNR_HOST(name) __attribute__((import_module("dn"), import_name(#name)))

/* Looks a name up in the background. What it returns can be read as an int with the
 * number of addresses, and then as many struct sockaddr_storage. */
int dnr_lookup(const char *name);

/* Runs a command in the background. What it returns can be read when it has ended.
 * It then deletes a file, unless its name is empty. */
int dnr_run(const char *command, int no_input, const char *delete_);

#ifdef __cplusplus
}
#endif

#endif
