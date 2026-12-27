/* WebAssembly's library has no such header. See dnr_wasm.h. */
#ifndef DNR_NETDB_H
#define DNR_NETDB_H
#include <sys/socket.h>
#define EAI_FAIL -4
#define NI_MAXHOST 1025
struct addrinfo {
	int ai_flags, ai_family, ai_socktype, ai_protocol;
	socklen_t ai_addrlen;
	struct sockaddr *ai_addr;
	char *ai_canonname;
	struct addrinfo *ai_next;
};
#ifdef __cplusplus
extern "C" {
#endif
int getaddrinfo(const char *__restrict, const char *__restrict,
		const struct addrinfo *__restrict, struct addrinfo **__restrict);
void freeaddrinfo(struct addrinfo *);
#ifdef __cplusplus
}
#endif
#endif
