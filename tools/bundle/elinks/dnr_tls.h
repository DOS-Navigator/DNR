/* What ssl.c and socket.c share. See ssl.c. */

#ifndef DNR_TLS_H
#define DNR_TLS_H

#include <mbedtls/net_sockets.h>
#include <mbedtls/ssl.h>

struct dnr_tls {
	mbedtls_ssl_context ssl;
	mbedtls_net_context net;
};

#endif
