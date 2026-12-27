/* The functions of dnr_wasm.h, most of which dn does. Its side is in
 * tools/bundle/office/src/wasi.rs. What fails there comes back as a negative errno.
 *
 * Part of DOS Navigator Revived, under the GPL, version 2, like ELinks. */

#include "dnr_wasm.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>

DNR_HOST(socket) int host_socket(int six);
DNR_HOST(connect) int host_connect(int fd, const void *address, int length, int port);
DNR_HOST(bind) int host_bind(int fd, const void *address, int length, int port);
DNR_HOST(name) int host_name(int fd, int peer, void *address, int *port);
DNR_HOST(sock_error) int host_sock_error(int fd);
DNR_HOST(listen) int host_listen(int fd);
DNR_HOST(accept) int host_accept(int fd);
DNR_HOST(poll) int host_poll(void *fds, int count, int timeout);
DNR_HOST(pipe) int host_pipe(int *fds);
DNR_HOST(lookup) int host_lookup(const char *name, int length, int size, int four, int six);
DNR_HOST(run) int host_run(const char *command, int length, int no_input, const char *file, int file_length);
DNR_HOST(raw) int host_raw(int on);
DNR_HOST(size) int host_size(int *columns_rows);
DNR_HOST(umask) int host_umask(int mask);
DNR_HOST(zone) int host_zone(long long time);

static int
result(int n)
{
	if (n >= 0) return n;
	errno = -n;
	return -1;
}

/* ---- Sockets */

union address {
	struct sockaddr any;
	struct sockaddr_in four;
	struct sockaddr_in6 six;
};

static const void *
parts(const struct sockaddr *sa, int *length, int *port)
{
	const union address *a = (const union address *)sa;

	if (sa->sa_family == AF_INET6) {
		*length = 16;
		*port = ntohs(a->six.sin6_port);
		return &a->six.sin6_addr;
	}
	*length = 4;
	*port = ntohs(a->four.sin_port);
	return &a->four.sin_addr;
}

int
socket(int family, int type, int protocol)
{
	return result(host_socket(family == AF_INET6));
}

int
connect(int fd, const struct sockaddr *sa, socklen_t size)
{
	int length, port;
	const void *address = parts(sa, &length, &port);

	return result(host_connect(fd, address, length, port));
}

int
bind(int fd, const struct sockaddr *sa, socklen_t size)
{
	int length, port;
	const void *address = parts(sa, &length, &port);

	return result(host_bind(fd, address, length, port));
}

static int
name(int fd, int peer, struct sockaddr *sa, socklen_t *size)
{
	union address a;
	char address[16];
	int port, n = result(host_name(fd, peer, address, &port));
	socklen_t whole = n == 16 ? sizeof(a.six) : sizeof(a.four);

	if (n < 0) return -1;
	memset(&a, 0, sizeof(a));
	if (n == 16) {
		a.six.sin6_family = AF_INET6;
		a.six.sin6_port = htons(port);
		memcpy(&a.six.sin6_addr, address, 16);
	} else {
		a.four.sin_family = AF_INET;
		a.four.sin_port = htons(port);
		memcpy(&a.four.sin_addr, address, 4);
	}
	memcpy(sa, &a, *size < whole ? *size : whole);
	*size = whole;
	return 0;
}

int
getsockname(int fd, struct sockaddr *__restrict sa, socklen_t *__restrict size)
{
	return name(fd, 0, sa, size);
}

int
getpeername(int fd, struct sockaddr *__restrict sa, socklen_t *__restrict size)
{
	return name(fd, 1, sa, size);
}

int
listen(int fd, int backlog)
{
	return result(host_listen(fd));
}

int
accept(int fd, struct sockaddr *__restrict sa, socklen_t *__restrict size)
{
	int new_ = result(host_accept(fd));

	if (new_ >= 0 && sa) getpeername(new_, sa, size);
	return new_;
}

int
getsockopt(int fd, int level, int option, void *__restrict value, socklen_t *__restrict size)
{
	int n;

	if (level != SOL_SOCKET || option != SO_ERROR || *size < sizeof(int)) return result(-ENOPROTOOPT);
	n = result(host_sock_error(fd));
	if (n < 0) return -1;
	*(int *)value = n;
	*size = sizeof(int);
	return 0;
}

int
setsockopt(int fd, int level, int option, const void *value, socklen_t size)
{
	return 0;	/* hints about speed only */
}

int
poll(struct pollfd *fds, nfds_t count, int timeout)
{
	int n = host_poll(fds, count, timeout);

	if (n <= -1000) {	/* a signal */
		raise(-n - 1000);
		n = -EINTR;
	}
	return result(n);
}

/* Not with poll() of the library, which knows no errors */
int
select(int n, fd_set *__restrict r, fd_set *__restrict w, fd_set *__restrict e, struct timeval *__restrict t)
{
	struct pollfd *fds = calloc(n + 1, sizeof(*fds));
	int i, count = 0, found = 0, ready;

	if (!fds) return result(-ENOMEM);
	for (i = 0; i < n; i++) {
		int events = (r && FD_ISSET(i, r) ? POLLIN : 0) | (w && FD_ISSET(i, w) ? POLLOUT : 0);

		if (!events && !(e && FD_ISSET(i, e))) continue;
		fds[count].fd = i;
		fds[count++].events = events;
	}
	ready = poll(fds, count, t ? t->tv_sec * 1000 + (t->tv_usec + 999) / 1000 : -1);
	if (ready >= 0) {
		for (i = 0; i < count; i++) {
			int fd = fds[i].fd, got = fds[i].revents;
			int in = r && FD_ISSET(fd, r) && (got & (POLLIN | POLLHUP | POLLERR));
			int out = w && FD_ISSET(fd, w) && (got & (POLLOUT | POLLERR));

			if (r && !in) FD_CLR(fd, r);
			if (w && !out) FD_CLR(fd, w);
			if (e) FD_CLR(fd, e);
			found += in + out;
		}
	}
	free(fds);
	return ready < 0 ? -1 : found;
}

int
dnr_lookup(const char *host)
{
	return result(host_lookup(host, strlen(host), sizeof(struct sockaddr_storage), AF_INET, AF_INET6));
}

int
getaddrinfo(const char *__restrict node, const char *__restrict service,
	    const struct addrinfo *__restrict hints, struct addrinfo **__restrict found)
{
	return EAI_FAIL;	/* dnr_lookup() does this */
}

void
freeaddrinfo(struct addrinfo *found)
{
}

/* ---- The terminal */

static struct termios terminal = { 0, OPOST, 0, ECHO | ICANON | IEXTEN | ISIG, { 0 } };

int
tcgetattr(int fd, struct termios *t)
{
	*t = terminal;
	t->c_cc[VERASE] = 127;
	return 0;
}

int
tcsetattr(int fd, int when, const struct termios *t)
{
	int n = result(host_raw(!(t->c_lflag & ICANON)));

	if (n >= 0) terminal = *t;
	return n < 0 ? -1 : 0;
}

int
ioctl(int fd, int request, ...)
{
	struct winsize *size;
	int columns_rows[2];
	__builtin_va_list more;

	if (request != TIOCGWINSZ) return result(-ENOTTY);
	if (result(host_size(columns_rows)) < 0) return -1;
	__builtin_va_start(more, request);
	size = __builtin_va_arg(more, struct winsize *);
	__builtin_va_end(more);
	memset(size, 0, sizeof(*size));
	size->ws_col = columns_rows[0];
	size->ws_row = columns_rows[1];
	return 0;
}

/* ---- Programs */

int
dnr_run(const char *command, int no_input, const char *file)
{
	return result(host_run(command, strlen(command), no_input, file, strlen(file)));
}

int
system(const char *command)
{
	char c;
	int fd;

	if (!command) return 1;
	fd = dnr_run(command, 0, "");
	if (fd < 0) return -1;
	while (read(fd, &c, 1) < 0 && errno == EAGAIN) {
		struct pollfd p = { fd, POLLIN, 0 };

		poll(&p, 1, -1);
	}
	close(fd);
	return 0;
}

int
pipe(int *fds)
{
	return result(host_pipe(fds));
}

pid_t
waitpid(pid_t pid, int *status, int options)
{
	return result(-ECHILD);
}

int
getuid(void)
{
	return 1;	/* ELinks only wants to know whether it is 0 */
}

int
geteuid(void)
{
	return 1;
}

/* ---- Files */

/* The library starts in /, wherever dn is */
__attribute__((constructor)) static void
start_here(void)
{
	const char *here = getenv("DNR_HERE");

	if (here) chdir(here);
}

mode_t
umask(mode_t mask)
{
	return host_umask(mask);
}

int
chmod(const char *file, mode_t mode)
{
	return 0;	/* they were made with the right umask */
}

static int
any_name(char *end)
{
	static const char letters[] = "abcdefghijklmnopqrstuvwxyz012345";
	unsigned char random[6];
	int i;

	if (getentropy(random, 6)) return -1;
	for (i = 0; i < 6; i++) end[i] = letters[random[i] & 31];
	return 0;
}

char *
tempnam(const char *folder, const char *start)
{
	size_t n;
	char *name_;

	if (!folder) folder = getenv("TMPDIR");
	if (!folder || !*folder) folder = "/tmp";
	n = strlen(folder) + strlen(start) + 8;
	name_ = malloc(n);
	if (!name_) return NULL;
	strcat(strcat(strcpy(name_, folder), "/"), start);
	name_[n - 1] = 0;
	if (any_name(name_ + n - 7)) {
		free(name_);
		return NULL;
	}
	return name_;
}

int
mkstemp(char *name_)
{
	size_t n = strlen(name_);
	int fd, tries;

	if (n < 6 || strcmp(name_ + n - 6, "XXXXXX")) return result(-EINVAL);
	for (tries = 0; tries < 100; tries++) {
		if (any_name(name_ + n - 6)) return -1;
		fd = open(name_, O_RDWR | O_CREAT | O_EXCL, 0600);
		if (fd >= 0 || errno != EEXIST) return fd;
	}
	return -1;
}

/* ---- Time. The library only knows UTC. */

struct tm *
localtime_r(const time_t *__restrict t, struct tm *__restrict into)
{
	time_t here = *t + host_zone(*t);

	return gmtime_r(&here, into);
}

struct tm *
localtime(const time_t *t)
{
	static struct tm into;

	return localtime_r(t, &into);
}
