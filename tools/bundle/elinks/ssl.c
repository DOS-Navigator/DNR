/* TLS for ELinks with Mbed TLS, in place of src/network/ssl/ssl.c
 *
 * ELinks is under the GPL, version 2 only, which rules out OpenSSL. Mbed TLS may
 * be used under the GPL. This file is part of DOS Navigator Revived and is under
 * the GPL, version 2, like ELinks.
 *
 * Certificates are always checked. Trusted are Mozilla's list, which is compiled
 * in, and what the system trusts, as in any other browser. */

#ifdef HAVE_CONFIG_H
#include "config.h"
#endif

#ifdef WIN32
#include <winsock2.h>
#include <windows.h>
#include <wincrypt.h>
#endif

#include <stdio.h>
#include <string.h>

#include <mbedtls/ctr_drbg.h>
#include <mbedtls/entropy.h>
#include <mbedtls/platform_util.h>
#include <mbedtls/ssl.h>
#include <mbedtls/version.h>
#include <psa/crypto.h>

#include "elinks.h"

#include "config/options.h"
#include "intl/libintl.h"
#include "main/module.h"
#include "network/connection.h"
#include "network/socket.h"
#include "network/ssl/dnr_tls.h"
#include "network/ssl/ssl.h"
#include "util/error.h"
#include "util/memory.h"
#include "util/random.h"
#include "util/string.h"

extern const unsigned char dnr_ca_pem[];	/* ends with a zero byte */
extern const size_t dnr_ca_pem_size;

static mbedtls_entropy_context entropy;
static mbedtls_ctr_drbg_context drbg;
static mbedtls_x509_crt trusted;
/* [1] checks certificates, [0] is for those who switched that off. They never change
 * while connections use them. */
static mbedtls_ssl_config config[2];
static int have_random, have_tls;

static int
init_random(void)
{
	if (have_random) return 1;
	mbedtls_entropy_init(&entropy);
	mbedtls_ctr_drbg_init(&drbg);
	if (mbedtls_ctr_drbg_seed(&drbg, mbedtls_entropy_func, &entropy,
				  (const unsigned char *)"elinks", 6))
		return 0;
	have_random = 1;
	return 1;
}

#ifdef WIN32
/* Windows trusts some authorities for e-mail or programs only */
static int
is_for_servers(PCCERT_CONTEXT cert)
{
	union { CERT_ENHKEY_USAGE usage; char room[4096]; } u;
	DWORD i, size = sizeof(u);

	if (!CertGetEnhancedKeyUsage(cert, 0, &u.usage, &size)) return 0;
	/* none: for everything, or for nothing */
	if (!u.usage.cUsageIdentifier) return GetLastError() == (DWORD)CRYPT_E_NOT_FOUND;
	for (i = 0; i < u.usage.cUsageIdentifier; i++)
		if (!strcmp(u.usage.rgpszUsageIdentifier[i], szOID_PKIX_KP_SERVER_AUTH)) return 1;
	return 0;
}
#endif

static void
trust_system(void)
{
#ifdef WIN32
	HCERTSTORE store = CertOpenSystemStoreA(0, "ROOT");
	PCCERT_CONTEXT cert = NULL;

	if (!store) return;
	while ((cert = CertEnumCertificatesInStore(store, cert)))
		if ((cert->dwCertEncodingType & X509_ASN_ENCODING) && is_for_servers(cert))
			mbedtls_x509_crt_parse_der(&trusted, cert->pbCertEncoded, cert->cbCertEncoded);
	CertCloseStore(store, 0);
#else
	static const char *const files[] = {
		"/etc/ssl/certs/ca-certificates.crt",	/* Debian, Arch, Alpine */
		"/etc/pki/tls/certs/ca-bundle.crt",	/* Fedora */
		"/etc/ssl/ca-bundle.pem",		/* openSUSE */
		"/etc/ssl/cert.pem",			/* FreeBSD, macOS */
	};
	size_t i;

	/* The first one that can be read. Certificates of a kind that
	 * Mbed TLS does not know are left out. */
	for (i = 0; i < sizeof(files) / sizeof(*files); i++)
		if (mbedtls_x509_crt_parse_file(&trusted, files[i]) >= 0)
			break;
#endif
}

static int
init_tls(void)
{
	char *ca_file;
	int i, bad;

	if (have_tls) return 1;
	if (!init_random() || psa_crypto_init() != PSA_SUCCESS) return 0;

	mbedtls_x509_crt_init(&trusted);
	bad = mbedtls_x509_crt_parse(&trusted, dnr_ca_pem, dnr_ca_pem_size) < 0;
	for (i = 0; i < 2; i++) {
		mbedtls_ssl_config_init(&config[i]);
		if (mbedtls_ssl_config_defaults(&config[i], MBEDTLS_SSL_IS_CLIENT, MBEDTLS_SSL_TRANSPORT_STREAM,
						MBEDTLS_SSL_PRESET_DEFAULT))
			bad = 1;
		mbedtls_ssl_conf_authmode(&config[i], i ? MBEDTLS_SSL_VERIFY_REQUIRED : MBEDTLS_SSL_VERIFY_NONE);
		mbedtls_ssl_conf_rng(&config[i], mbedtls_ctr_drbg_random, &drbg);
		mbedtls_ssl_conf_ca_chain(&config[i], &trusted, NULL);
	}
	if (bad) {
		mbedtls_ssl_config_free(&config[0]);
		mbedtls_ssl_config_free(&config[1]);
		mbedtls_x509_crt_free(&trusted);
		return 0;
	}
	trust_system();
	ca_file = get_opt_str("connection.ssl.trusted_ca_file", NULL);
	if (*ca_file) mbedtls_x509_crt_parse_file(&trusted, ca_file);
	have_tls = 1;
	return 1;
}

static void
done_tls(struct module *module)
{
	if (have_tls) {
		mbedtls_ssl_config_free(&config[0]);
		mbedtls_ssl_config_free(&config[1]);
		mbedtls_x509_crt_free(&trusted);
		have_tls = 0;
	}
	if (have_random) {
		mbedtls_ctr_drbg_free(&drbg);
		mbedtls_entropy_free(&entropy);
		have_random = 0;
	}
}

static const char *
get_name_tls(struct module *module)
{
	return MBEDTLS_VERSION_STRING_FULL;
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
	/* done: */		done_tls,
	/* getname: */		get_name_tls
);

int
init_ssl_connection(struct socket *socket, const char *server_name)
{
	struct dnr_tls *tls;
	int verify = socket->verify && !!get_opt_bool("connection.ssl.cert_verify", NULL);

	if (!init_tls()) return S_SSL_ERROR;

	tls = (struct dnr_tls *)mem_calloc(1, sizeof(*tls));
	if (!tls) return S_SSL_ERROR;

	mbedtls_ssl_init(&tls->ssl);
	/* The name is both sent to the server and compared with the certificate */
	if (mbedtls_ssl_setup(&tls->ssl, &config[verify])
	    || mbedtls_ssl_set_hostname(&tls->ssl, server_name)) {
		mbedtls_ssl_free(&tls->ssl);
		mem_free(tls);
		return S_SSL_ERROR;
	}
	socket->ssl = tls;
	return S_OK;
}

void
done_ssl_connection(struct socket *socket)
{
	struct dnr_tls *tls = (struct dnr_tls *)socket->ssl;

	if (!tls) return;
	mbedtls_ssl_free(&tls->ssl);
	mem_free(tls);
	socket->ssl = NULL;
}

char *
get_ssl_connection_cipher(struct socket *socket)
{
	struct dnr_tls *tls = (struct dnr_tls *)socket->ssl;
	struct string str;

	if (!init_string(&str)) return NULL;
	add_format_to_string(&str, "%s - %s", mbedtls_ssl_get_version(&tls->ssl),
			     mbedtls_ssl_get_ciphersuite(&tls->ssl));
	return str.source;
}

/* Used for passwords in digest authentication and the like, so it must not fail quietly */
void
random_nonce(unsigned char buf[], size_t size)
{
	while (size) {
		size_t n = size < MBEDTLS_CTR_DRBG_MAX_REQUEST ? size : MBEDTLS_CTR_DRBG_MAX_REQUEST;

		if (!init_random() || mbedtls_ctr_drbg_random(&drbg, buf, n))
			INTERNAL("No random numbers");
		buf += n;
		size -= n;
	}
}
