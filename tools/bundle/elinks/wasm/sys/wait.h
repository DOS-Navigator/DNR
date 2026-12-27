/* WebAssembly's library has no such header. See dnr_wasm.h. */
#ifndef DNR_WAIT_H
#define DNR_WAIT_H
#include <sys/types.h>
#define WNOHANG 1
pid_t waitpid(pid_t, int *, int);
#endif
