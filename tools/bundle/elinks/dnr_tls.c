/* TLS for ELinks, in place of src/network/ssl/ssl.c and socket.c
 *
 * dn does the encryption, as it does files and the network: see wasm/dnr_wasm.h and,
 * for its side, tools/bundle/office/src/wasi.rs. There, what is read from and written
 * to the number of a socket is encrypted once dnr_tls_start() was called for it.
 *
 * This file is part of DOS Navigator Revived and is under the GPL, version 2, like
 * ELinks.
 *
 * Certificates are always checked. Trusted are Mozilla's list, which is compiled
 * in, and what the system trusts, as in any other browser. */

#ifdef HAVE_CONFIG_H
#include "config.h"
#endif

#include <errno.h>
#include <string.h>
#include <unistd.h>

#include "elinks.h"

#include "config/options.h"
#include "intl/libintl.h"
#include "main/module.h"
#include "main/select.h"
#include "network/connection.h"
#include "network/socket.h"
#include "network/ssl/socket.h"
#include "network/ssl/ssl.h"
#include "protocol/uri.h"
#include "util/error.h"
#include "util/memory.h"
#include "util/random.h"
#include "util/string.h"

DNR_HOST(tls_start) int dnr_tls_start(int fd, const char *name, int name_length, int verify,
				      const char *file, int file_length);
/* 0: complete, 1: waits to read, 2: waits to write, else what is wrong */
DNR_HOST(tls_shake) int dnr_tls_shake(int fd);
DNR_HOST(tls_about) int dnr_tls_about(int fd, char *into, int size);

enum { TLS_FAILED = -1, TLS_WRONG_NAME = -2, TLS_EXPIRED = -3, TLS_UNTRUSTED = -4 };

static const char *
get_name_tls(struct module *module)
{
	return "TLS";
}

static union option_info tls_options[] = {
	INIT_OPT_TREE("connection", N_("SSL"),
		"ssl", OPT_SORT,
		N_("SSL options.")),

	INIT_OPT_BOOL("connection.ssl", N_("Verify certificates"),
		"cert_verify", OPT_ZERO, 1,
		N_("Verify the peer's SSL certificate.")),

	INIT_OPT_BOOL("connection.ssl", N_("Use HTTPS by default"),
		"https_by_default", OPT_ZERO, 1,
		N_("Use HTTPS when a URL scheme is not provided.")),

	INIT_OPT_STRING("connection.ssl", N_("Trusted CA file"),
		"trusted_ca_file", OPT_ZERO, "",
		N_("The location of a file containing certificates of "
		"trusted certification authorities in PEM format. "
		"ELinks then trusts certificates issued by these CAs.")),

	NULL_OPTION_INFO,
};

struct module ssl_module = struct_module(
	/* name: */		N_("SSL"),
	/* options: */		tls_options,
	/* events: */		NULL,
	/* submodules: */	NULL,
	/* data: */		NULL,
	/* init: */		NULL,
	/* done: */		NULL,
	/* getname: */		get_name_tls
);

int
init_ssl_connection(struct socket *socket, const char *server_name)
{
	const char *file = get_opt_str("connection.ssl.trusted_ca_file", NULL);
	int verify = socket->verify && !!get_opt_bool("connection.ssl.cert_verify", NULL);

	if (dnr_tls_start(socket->fd, server_name, strlen(server_name), verify, file, strlen(file)) < 0)
		return S_SSL_ERROR;
	socket->ssl = socket;	/* only tells that there is one */
	return S_OK;
}

void
done_ssl_connection(struct socket *socket)
{
	socket->ssl = NULL;
}

char *
get_ssl_connection_cipher(struct socket *socket)
{
	char about[100];
	int n = dnr_tls_about(socket->fd, about, sizeof(about));

	return n > 0 ? memacpy(about, n) : NULL;
}

/* Used for passwords in digest authentication and the like, so it must not fail quietly */
void
random_nonce(unsigned char buf[], size_t size)
{
	while (size) {
		size_t n = size < 256 ? size : 256;

		if (getentropy(buf, n))
			INTERNAL("No random numbers");
		buf += n;
		size -= n;
	}
}

static void ssl_want(struct socket *socket);

/* Goes on with the handshake: 0 when it is complete, 1 when it has to wait, else what is wrong */
static int
handshake(struct socket *socket)
{
	int ret = dnr_tls_shake(socket->fd);

	if (ret <= 0) return ret;
	set_handlers(socket->fd,
		     ret == 1 ? (select_handler_T)ssl_want : NULL,
		     ret == 2 ? (select_handler_T)ssl_want : NULL,
		     (select_handler_T)dns_exception, socket);
	return 1;
}

static int
reason(int ret)
{
	switch (ret) {
	case TLS_WRONG_NAME: return S_SSL_WRONG_NAME;
	case TLS_EXPIRED: return S_SSL_EXPIRED;
	case TLS_UNTRUSTED: return S_SSL_UNTRUSTED;
	}
	return S_SSL_ERROR;
}

static void
ssl_want(struct socket *socket)
{
	int ret = handshake(socket);

	if (ret > 0) return;
	if (!ret) {
		clear_handlers(socket->fd);
		complete_connect_socket(socket, NULL, NULL);
		return;
	}
	/* A certificate is not going to be better on the next try */
	if (ret == TLS_FAILED) socket->ops->retry(socket, connection_state(S_SSL_ERROR));
	else socket->ops->done(socket, connection_state(reason(ret)));
}

/* Returns -1 on error or when it is not complete yet, 0 on success */
int
ssl_connect(struct socket *socket)
{
	struct connection *conn = (struct connection *)socket->conn;
	char *server_name = get_uri_string(conn->proxied_uri, URI_DNS_HOST);
	int ret;

	if (!server_name) {
		socket->ops->done(socket, connection_state(S_OUT_OF_MEM));
		return -1;
	}
	ret = init_ssl_connection(socket, server_name);
	mem_free(server_name);
	if (ret == S_SSL_ERROR) {
		socket->ops->done(socket, connection_state(S_SSL_ERROR));
		return -1;
	}

	ret = handshake(socket);
	if (!ret) return 0;
	if (ret > 0) socket->ops->set_state(socket, connection_state(S_SSL_NEG));
	else if (ret == TLS_FAILED) connect_socket(socket, connection_state(S_SSL_ERROR));
	else socket->ops->done(socket, connection_state(reason(ret)));
	return -1;
}

ssize_t
ssl_write(struct socket *socket, char *data, int len)
{
	ssize_t n = write(socket->fd, data, len);

	if (n > 0) return n;
	if (n < 0 && errno == EAGAIN) return -1;
	if (!n || errno == ECONNRESET || errno == EPIPE) return SOCKET_CANT_WRITE;
	errno = S_SSL_ERROR;
	return SOCKET_INTERNAL_ERROR;
}

ssize_t
ssl_read(struct socket *socket, char *data, int len)
{
	ssize_t n = read(socket->fd, data, len);

	if (n > 0) return n;
	if (n < 0 && errno == EAGAIN) return SOCKET_SSL_WANT_READ;
	if (!n || errno == ECONNRESET) return SOCKET_CANT_READ;
	errno = S_SSL_ERROR;
	return SOCKET_INTERNAL_ERROR;
}

int
ssl_close(struct socket *socket)
{
	done_ssl_connection(socket);
	return 0;
}
