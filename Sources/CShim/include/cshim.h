#ifndef YUANFTP_CSHIM_H
#define YUANFTP_CSHIM_H

#include <stdint.h>
#include <stddef.h>
#include <sys/types.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <netdb.h>
#include <poll.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>

#include <openssl/ssl.h>
#include <openssl/err.h>
#include <openssl/x509.h>
#include <openssl/x509v3.h>
#include <openssl/pem.h>

#include <libssh2.h>
#include <libssh2_sftp.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Opens a non-blocking TCP connection with timeout (in milliseconds).
/// Returns socket fd >= 0 on success, or negative errno on failure.
int yuan_tcp_connect(const char *host, uint16_t port, int timeout_ms, char *peer_ip_out, size_t peer_ip_len);

/// Creates a listening TCP socket bound to an ephemeral port on the local interface address.
/// Returns listen fd >= 0 on success, or negative errno on failure.
int yuan_tcp_listen(const char *bind_ip, uint16_t *port_out);

/// Accepts an incoming TCP connection with timeout (in milliseconds).
int yuan_tcp_accept(int listen_fd, int timeout_ms);

/// Waits for fd readability or writability with timeout (in milliseconds).
/// Returns > 0 if ready, 0 on timeout, < 0 on error.
int yuan_poll_fd(int fd, int for_write, int timeout_ms);

/// Returns peer IPv4/IPv6 string for a connected socket.
int yuan_get_peer_ip(int fd, char *buf, size_t len);

/// Returns local IPv4/IPv6 string for a connected socket.
int yuan_get_local_ip(int fd, char *buf, size_t len);

/// Helper to call fcntl(fd, F_SETFL, ...) cleanly from Swift.
int yuan_set_nonblocking(int fd, int nonblocking);

/// Helper to read latest OpenSSL error string.
void yuan_ssl_last_error(char *buf, size_t len);

/// Sets OpenSSL verify callback to trust self-signed certs if trust_all != 0.
void yuan_ssl_ctx_configure(SSL_CTX *ctx, int trust_all);

/// Sets SNI hostname on SSL handle.
int yuan_ssl_set_sni(SSL *ssl, const char *hostname);

/// Helper for libssh2 keyboard-interactive auth using a stored password.
int yuan_libssh2_kbdint_auth(LIBSSH2_SESSION *session, const char *username, const char *password);

/// Helper to create a UDP socket configured with receive timeout.
int yuan_udp_socket(int timeout_ms, int ipv6);

/// Helper to send UDP datagram to host/port.
ssize_t yuan_udp_send(int fd, const void *buf, size_t len, const struct sockaddr *addr, socklen_t addr_len);

/// Helper to receive UDP datagram and capture sender address.
ssize_t yuan_udp_recv(int fd, void *buf, size_t len, struct sockaddr_storage *from_addr, socklen_t *from_len);

/// Resolve UDP address.
int yuan_resolve_udp(const char *host, uint16_t port, struct sockaddr_storage *out_addr, socklen_t *out_len, int *out_family);

/// Gets port from sockaddr.
uint16_t yuan_sockaddr_port(const struct sockaddr *addr);

/// Sets port on sockaddr.
void yuan_sockaddr_set_port(struct sockaddr *addr, uint16_t port);

#ifdef __cplusplus
}
#endif

#endif /* YUANFTP_CSHIM_H */
