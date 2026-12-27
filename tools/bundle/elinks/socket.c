/* Encrypted sockets for ELinks with Mbed TLS, in place of src/network/ssl/socket.c
 *
 * Part of DOS Navigator Revived, under the GPL, version 2, like ELinks. See ssl.c. */

#ifdef HAVE_CONFIG_H
#include "config.h"
#endif

#ifdef WIN32
#include <winsock2.h>
#endif

#include <errno.h>
#include <string.h>

#include <mbedtls/x509.h>

#include "elinks.h"

#include "main/select.h"
#include "network/connection.h"
#include "network/socket.h"
#include "network/ssl/dnr_tls.h"
#include "network/ssl/socket.h"
#include "network/ssl/ssl.h"
#include "protocol/uri.h"
#include "util/memory.h"

/* On Windows, ELinks adds this to socket numbers to tell them from files */
#ifdef WIN32
#define SOCK_SHIFT 1024
#else
#define SOCK_SHIFT 0
#endif

static void ssl_want(struct socket *socket);

/* Goes on with the handshake: 1 when it is complete, 0 when it has to wait, else -1 */
static int
handshake(struct socket *socket)
{
	struct dnr_tls *tls = (struct dnr_tls *)socket->ssl;
	int ret = mbedtls_ssl_handshake(&tls->ssl);

	if (!ret) return 1;
	if (ret != MBEDTLS_ERR_SSL_WANT_READ && ret != MBEDTLS_ERR_SSL_WANT_WRITE)
		return -1;
	set_handlers(socket->fd,
		     ret == MBEDTLS_ERR_SSL_WANT_READ ? (select_handler_T)ssl_want : NULL,
		     ret == MBEDTLS_ERR_SSL_WANT_WRITE ? (select_handler_T)ssl_want : NULL,
		     (select_handler_T)dns_exception, socket);
	return 0;
}

/* What was wrong. A certificate is not going to be better on the next try. */
static int
failure(struct socket *socket)
{
	uint32_t flags = mbedtls_ssl_get_verify_result(&((struct dnr_tls *)socket->ssl)->ssl);

	if (!flags || flags == (uint32_t)-1) return S_SSL_ERROR;
	if (flags & MBEDTLS_X509_BADCERT_CN_MISMATCH) return S_SSL_WRONG_NAME;
	if (flags & (MBEDTLS_X509_BADCERT_EXPIRED | MBEDTLS_X509_BADCERT_FUTURE)) return S_SSL_EXPIRED;
	return S_SSL_UNTRUSTED;
}

static void
ssl_want(struct socket *socket)
{
	int why;

	switch (handshake(socket)) {
	case 0:
		return;
	case 1:
		clear_handlers(socket->fd);
		complete_connect_socket(socket, NULL, NULL);
		return;
	}
	why = failure(socket);
	if (why == S_SSL_ERROR) socket->ops->retry(socket, connection_state(why));
	else socket->ops->done(socket, connection_state(why));
}

/* Returns -1 on error or when it is not complete yet, 0 on success */
int
ssl_connect(struct socket *socket)
{
	struct connection *conn = (struct connection *)socket->conn;
	char *server_name = get_uri_string(conn->proxied_uri, URI_DNS_HOST);
	struct dnr_tls *tls;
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

	tls = (struct dnr_tls *)socket->ssl;
	tls->net.fd = socket->fd - SOCK_SHIFT;
	mbedtls_ssl_set_bio(&tls->ssl, &tls->net, mbedtls_net_send, mbedtls_net_recv, NULL);

	switch (handshake(socket)) {
	case 1:
		return 0;
	case 0:
		socket->ops->set_state(socket, connection_state(S_SSL_NEG));
		return -1;
	}
	ret = failure(socket);
	if (ret == S_SSL_ERROR) connect_socket(socket, connection_state(ret));
	else socket->ops->done(socket, connection_state(ret));
	return -1;
}

ssize_t
ssl_write(struct socket *socket, char *data, int len)
{
	int ret = mbedtls_ssl_write(&((struct dnr_tls *)socket->ssl)->ssl, (unsigned char *)data, len);

	if (ret > 0) return ret;
	if (ret == MBEDTLS_ERR_SSL_WANT_READ || ret == MBEDTLS_ERR_SSL_WANT_WRITE) return -1;
	if (!ret || ret == MBEDTLS_ERR_NET_CONN_RESET) return SOCKET_CANT_WRITE;
	errno = S_SSL_ERROR;
	return SOCKET_INTERNAL_ERROR;
}

/* The caller has room for a whole record. Nothing is left in Mbed TLS then,
 * which select() would not tell about. */
ssize_t
ssl_read(struct socket *socket, char *data, int len)
{
	int ret = mbedtls_ssl_read(&((struct dnr_tls *)socket->ssl)->ssl, (unsigned char *)data, len);

	if (ret > 0) return ret;
	switch (ret) {
	case MBEDTLS_ERR_SSL_WANT_READ:
	case MBEDTLS_ERR_SSL_WANT_WRITE:
	case MBEDTLS_ERR_SSL_RECEIVED_NEW_SESSION_TICKET:
		return SOCKET_SSL_WANT_READ;
	case 0:
	case MBEDTLS_ERR_SSL_PEER_CLOSE_NOTIFY:
	case MBEDTLS_ERR_SSL_CONN_EOF:
	case MBEDTLS_ERR_NET_CONN_RESET:
		return SOCKET_CANT_READ;
	}
	errno = S_SSL_ERROR;
	return SOCKET_INTERNAL_ERROR;
}

int
ssl_close(struct socket *socket)
{
	if (socket->ssl) mbedtls_ssl_close_notify(&((struct dnr_tls *)socket->ssl)->ssl);
	done_ssl_connection(socket);
	return 0;
}
