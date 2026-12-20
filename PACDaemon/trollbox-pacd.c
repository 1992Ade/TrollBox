// trollbox-pacd — TrollBox's local Ad Blocking list server, as a jailbreak
// LaunchDaemon (iOS 15+, rootless and RootHide).
//
// Why a daemon: in pure TrollStore the server is a child of TrollBox and iOS
// kills it as soon as TrollBox leaves the foreground (tested on 15.8.8, even
// with TrollSpeed's jetsam sequence). launchd keeps this one alive
// (KeepAlive), starts it with the jailbreak and restarts it if it dies.
//
// Same wire protocol as the in-app server (TBPACServer.m):
//   GET /ping              → "trollbox-pacd" (the app tells it apart from its
//                            own temporary server, which answers "trollbox-pac")
//   GET /MYbloXX*.pac      → the list TrollBox refreshed, else the list shipped
//                            in this package
// Listens on 127.0.0.1 only. It never talks to the network.
//
// Paths, resolved at run time so the same source works rootless and RootHide:
//   refreshed lists: /var/mobile/Documents/AdBlockPACs/Updated_<name>
//                    (TrollBox is no-container: its Documents is mobile's)
//   shipped lists:   <dir of this binary>/../share/trollbox-pacd/<name>

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <libgen.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <netinet/in.h>
#include <pthread.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <unistd.h>

#define PORT 47321   // keep in sync with kABLocalPACPort / generate-mobileconfigs.py
#define UPDATED_DIR "/var/mobile/Documents/AdBlockPACs"

// v2.4: /ping answers "trollbox-pacd rev=<REV> v=<version>" (it used to be
// just "trollbox-pacd", which TrollBox now reads as revision 1).
// Bump TB_PACD_REV whenever TrollBox needs a newer service — new list names
// or format — and kTBPACServiceRequiredRev in TBPACServer.m with it.
//   1 = v2.3 (MYbloXX.pac / MYbloXXMax.pac)
//   2 = v2.4 (MYbloXXOriginal.pac / MYbloXXStevenBlack.pac)
#define TB_PACD_REV 2
#ifndef TB_PACD_VERSION
#define TB_PACD_VERSION "dev"   // build-debs.sh passes the app's version
#endif

static char g_shipped_dir[PATH_MAX];

static void send_all(int fd, const char *p, size_t len) {
    while (len) {
        ssize_t s = send(fd, p, len, 0);
        if (s <= 0) return;
        p += s; len -= (size_t)s;
    }
}

static void respond(int fd, const char *status, const char *type,
                    const char *body, size_t len) {
    char hdr[512];
    int n = snprintf(hdr, sizeof(hdr),
        "HTTP/1.0 %s\r\nServer: trollbox-pacd\r\nContent-Type: %s\r\nContent-Length: %zu\r\n"
        "Cache-Control: no-cache\r\nConnection: close\r\n\r\n", status, type, len);
    // Small bodies (/ping) go out in the same write as the headers.
    if (len && (size_t)n + len < sizeof(hdr)) {
        memcpy(hdr + n, body, len);
        send_all(fd, hdr, (size_t)n + len);
        return;
    }
    send_all(fd, hdr, (size_t)n);
    if (len) send_all(fd, body, len);
}

static char *read_file(const char *path, size_t *len) {
    int fd = open(path, O_RDONLY);
    if (fd < 0) return NULL;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_size <= 0
        || st.st_size > 64 * 1024 * 1024) { close(fd); return NULL; }
    char *buf = malloc((size_t)st.st_size);
    size_t got = 0;
    while (buf && got < (size_t)st.st_size) {
        ssize_t r = read(fd, buf + got, (size_t)st.st_size - got);
        if (r <= 0) break;
        got += (size_t)r;
    }
    close(fd);
    if (!buf || got != (size_t)st.st_size) { free(buf); return NULL; }
    *len = got;
    return buf;
}

static int valid_pac_name(const char *n) {
    size_t l = strlen(n);
    return strncmp(n, "MYbloXX", 7) == 0 && l > 4 && l < 128
        && strcmp(n + l - 4, ".pac") == 0
        && !strchr(n, '/') && !strstr(n, "..");
}

static void *handle(void *arg) {
    int c = (int)(intptr_t)arg;
    struct timeval tv = { .tv_sec = 2, .tv_usec = 0 };
    setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    int one = 1;
    setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));

    char req[2048];
    ssize_t n = recv(c, req, sizeof(req) - 1, 0);
    if (n <= 0) { close(c); return NULL; }
    req[n] = 0;

    // "GET /path?query HTTP/1.x"
    char *path = strchr(req, ' ');
    if (!path) { close(c); return NULL; }
    path++;
    char *end = strpbrk(path, " ?\r\n");
    if (end) *end = 0;

    if (strcmp(path, "/ping") == 0) {
        char pong[96];
        int pl = snprintf(pong, sizeof(pong), "trollbox-pacd rev=%d v=%s", TB_PACD_REV, TB_PACD_VERSION);
        respond(c, "200 OK", "text/plain", pong, (size_t)pl);
    } else if (strcmp(path, "/quit") == 0) {
        // TrollBox stops its own temporary server with /quit; the service
        // is managed by launchd (uninstall the package to stop it).
        respond(c, "403 Forbidden", "text/plain", "", 0);
    } else {
        const char *name = strrchr(path, '/');
        name = name ? name + 1 : path;
        char *body = NULL; size_t len = 0;
        if (valid_pac_name(name)) {
            char p[PATH_MAX];
            snprintf(p, sizeof(p), "%s/Updated_%s", UPDATED_DIR, name);
            body = read_file(p, &len);
            if (!body) {
                snprintf(p, sizeof(p), "%s/%s", g_shipped_dir, name);
                body = read_file(p, &len);
            }
        }
        if (body) respond(c, "200 OK", "application/x-ns-proxy-autoconfig", body, len);
        else      respond(c, "404 Not Found", "text/plain", "", 0);
        free(body);
    }
    close(c);
    return NULL;
}

int main(void) {
    signal(SIGPIPE, SIG_IGN);

    char exe[PATH_MAX], real[PATH_MAX];
    uint32_t sz = sizeof(exe);
    if (_NSGetExecutablePath(exe, &sz) != 0 || !realpath(exe, real)) strcpy(real, exe);
    // <jbroot>/usr/libexec/trollbox-pacd → <jbroot>/usr/share/trollbox-pacd
    snprintf(g_shipped_dir, sizeof(g_shipped_dir), "%s/../share/trollbox-pacd",
             dirname(real));

    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return 1;
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(PORT);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);

    // TrollBox's temporary server may still hold the port: ask it to quit,
    // then retry for a while (launchd would relaunch us anyway).
    for (int i = 0; bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0; i++) {
        if (i == 0) {
            int q = socket(AF_INET, SOCK_STREAM, 0);
            if (q >= 0 && connect(q, (struct sockaddr *)&addr, sizeof(addr)) == 0) {
                const char *r = "GET /quit HTTP/1.0\r\n\r\n";
                send(q, r, strlen(r), 0);
            }
            if (q >= 0) close(q);
        }
        if (i > 60) return 1;
        sleep(1);
    }
    if (listen(fd, 32) != 0) return 1;
    fprintf(stderr, "trollbox-pacd: serving on 127.0.0.1:%d (shipped lists: %s)\n",
            PORT, g_shipped_dir);

    for (;;) {
        int c = accept(fd, NULL, NULL);
        if (c < 0) { if (errno != EINTR) usleep(100000); continue; }
        pthread_t t;
        if (pthread_create(&t, NULL, handle, (void *)(intptr_t)c) == 0) pthread_detach(t);
        else close(c);
    }
}
