/* netcon.c - The DL11 console on a TCP port (see netcon.h) */
#include "netcon.h"

#include <stdio.h>
#include <string.h>

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
typedef SOCKET sock_t;
#define BAD_SOCK INVALID_SOCKET
#define sock_close closesocket
static void nonblocking(sock_t s)
{
    u_long on = 1;
    ioctlsocket(s, FIONBIO, &on);
}
static int would_block(void)
{
    return WSAGetLastError() == WSAEWOULDBLOCK;
}
#else
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <unistd.h>
typedef int sock_t;
#define BAD_SOCK (-1)
#define sock_close close
static void nonblocking(sock_t s)
{
    fcntl(s, F_SETFL, fcntl(s, F_GETFL, 0) | O_NONBLOCK);
}
static int would_block(void)
{
    return errno == EAGAIN || errno == EWOULDBLOCK;
}
#endif

static sock_t lsock = BAD_SOCK, csock = BAD_SOCK;
static unsigned char obuf[4096];
static size_t olen;

int netcon_open(int port, char *err, int errlen)
{
#ifdef _WIN32
    WSADATA wd;
    if (WSAStartup(MAKEWORD(2, 2), &wd) != 0) {
        snprintf(err, errlen, "--tcp: no sockets (WSAStartup)");
        return -1;
    }
#endif
    lsock = socket(AF_INET, SOCK_STREAM, 0);
    if (lsock == BAD_SOCK) {
        snprintf(err, errlen, "--tcp: no socket");
        return -1;
    }
    int on = 1;
    setsockopt(lsock, SOL_SOCKET, SO_REUSEADDR, (const char *)&on, sizeof on);
    struct sockaddr_in a;
    memset(&a, 0, sizeof a);
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);     /* this machine only */
    a.sin_port = htons((unsigned short)port);
    if (bind(lsock, (struct sockaddr *)&a, sizeof a) != 0 || listen(lsock, 1) != 0) {
        snprintf(err, errlen, "--tcp: port %d is taken or not allowed", port);
        sock_close(lsock);
        lsock = BAD_SOCK;
        return -1;
    }
    nonblocking(lsock);
    return 0;
}

static void drop(void)
{
    if (csock != BAD_SOCK)
        sock_close(csock);
    csock = BAD_SOCK;
    olen = 0;
}

size_t netcon_poll(char *buf, size_t cap)
{
    if (lsock == BAD_SOCK)
        return 0;
    if (csock == BAD_SOCK) {
        csock = accept(lsock, NULL, NULL);
        if (csock == BAD_SOCK)
            return 0;
        nonblocking(csock);
        int on = 1;                     /* the answers go out at once */
        setsockopt(csock, IPPROTO_TCP, TCP_NODELAY, (const char *)&on, sizeof on);
    }
    int n = recv(csock, buf, (int)cap, 0);
    if (n > 0)
        return (size_t)n;
    if (n == 0 || !would_block())       /* closed by the program, or an error */
        drop();
    return 0;
}

void netcon_put(unsigned char ch)
{
    if (csock == BAD_SOCK)
        return;
    if (olen == sizeof obuf)
        netcon_flush();
    if (olen < sizeof obuf)
        obuf[olen++] = ch;
}

void netcon_flush(void)
{
    size_t done = 0;
    while (csock != BAD_SOCK && done < olen) {
        int n = send(csock, (const char *)obuf + done, (int)(olen - done), 0);
        if (n > 0)
            done += (size_t)n;
        else if (n < 0 && would_block())
            break;                      /* the rest, next time */
        else
            drop();
    }
    if (csock == BAD_SOCK)
        olen = 0;
    else if (done) {
        memmove(obuf, obuf + done, olen - done);
        olen -= done;
    }
}

void netcon_close(void)
{
    netcon_flush();
    drop();
    if (lsock != BAD_SOCK)
        sock_close(lsock);
    lsock = BAD_SOCK;
#ifdef _WIN32
    WSACleanup();
#endif
}
