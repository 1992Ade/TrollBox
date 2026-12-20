#import "TBPACServer.h"
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <spawn.h>
#import <signal.h>
#import <fcntl.h>
#import <errno.h>

// Private XNU memorystatus API (sys/kern_memorystatus.h is not in the public
// iOS SDK). Values copied from the header TrollSpeed ships
// (Lessica/TrollSpeed headers/kern_memorystatus.h).
extern int memorystatus_control(uint32_t command, int32_t pid, uint32_t flags,
                                void *buffer, size_t buffersize);
extern int proc_track_dirty(pid_t pid, uint32_t flags);
#define TB_MEMORYSTATUS_CMD_SET_PRIORITY_PROPERTIES    2
#define TB_MEMORYSTATUS_CMD_SET_JETSAM_HIGH_WATER_MARK 5
#define TB_MEMORYSTATUS_CMD_SET_JETSAM_TASK_LIMIT      6
#define TB_MEMORYSTATUS_CMD_SET_PROCESS_IS_MANAGED     16
#define TB_MEMORYSTATUS_CMD_SET_PROCESS_IS_FREEZABLE   18
#define TB_JETSAM_PRIORITY_CRITICAL                    19
typedef struct { int32_t priority; uint64_t user_data; } tb_memorystatus_priority_properties_t;


extern char **environ;
// Private persona spawn attributes (same as TBProcessUtils rootSpawn).
#define POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE 1
extern int posix_spawnattr_set_persona_np(const posix_spawnattr_t *__restrict, uid_t, uint32_t);
extern int posix_spawnattr_set_persona_uid_np(const posix_spawnattr_t *__restrict, uid_t);
extern int posix_spawnattr_set_persona_gid_np(const posix_spawnattr_t *__restrict, uid_t);


const uint16_t kABLocalPACPort = 47321;

@implementation TBPACServer

+ (NSString *)updatedPACDirectory {
    NSArray *dirs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    NSString *dir = [dirs.firstObject stringByAppendingPathComponent:@"AdBlockPACs"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES
                                               attributes:nil error:nil];
    return dir;
}

+ (void)removeLegacyLists {
    // v2.3 refreshed lists (3–5 MB, names no longer used since v2.4).
    for (NSString *n in @[@"Updated_MYbloXX.pac", @"Updated_MYbloXXMax.pac"]) {
        [[NSFileManager defaultManager] removeItemAtPath:
            [[self updatedPACDirectory] stringByAppendingPathComponent:n] error:nil];
    }
}

+ (NSString *)bundledPACDirectory {
    return [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"AdBlock/PAC"];
}

// Tiny blocking HTTP GET to 127.0.0.1:47321. Reads until the server closes
// the connection: the service sends headers and body in separate writes, so
// a single recv() could return only the headers (→ false "not running").
// v2.4: the whole body of GET <path> on the local server (Ad Blocking's
// "Test the list"); *code = HTTP status, 0 when nothing answers.
+ (NSData *)fetchBody:(NSString *)path status:(NSInteger *)code {
    if (code) *code = 0;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return nil;
    struct timeval tv = { .tv_sec = 5, .tv_usec = 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(kABLocalPACPort);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) { close(fd); return nil; }
    NSString *req = [NSString stringWithFormat:@"GET %@ HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n", path];
    const char *r = req.UTF8String;
    send(fd, r, strlen(r), 0);
    NSMutableData *all = [NSMutableData data];
    char buf[65536];
    for (;;) {
        ssize_t n = recv(fd, buf, sizeof(buf), 0);
        if (n <= 0) break;
        [all appendBytes:buf length:(NSUInteger)n];
        if (all.length > 64u * 1024 * 1024) break;
    }
    close(fd);
    NSData *sep = [@"\r\n\r\n" dataUsingEncoding:NSASCIIStringEncoding];
    NSRange h = [all rangeOfData:sep options:0 range:NSMakeRange(0, all.length)];
    if (h.location == NSNotFound) return nil;
    NSString *head = [[NSString alloc] initWithData:[all subdataWithRange:NSMakeRange(0, h.location)]
                                           encoding:NSISOLatin1StringEncoding];
    NSArray *w = [[[head componentsSeparatedByString:@"\r\n"] firstObject] componentsSeparatedByString:@" "];
    if (code && w.count >= 2) *code = [w[1] integerValue];
    return [all subdataWithRange:NSMakeRange(NSMaxRange(h), all.length - NSMaxRange(h))];
}

const NSInteger kTBPACServiceRequiredRev = 2;   // keep in sync with TB_PACD_REV (trollbox-pacd.c)

+ (NSInteger)serviceRevision {
    NSString *resp = [self request:@"/ping"];
    if (![resp containsString:@"200"] || ![resp containsString:@"trollbox-pacd"]) return 0;
    NSRange r = [resp rangeOfString:@"rev="];
    if (r.location == NSNotFound) return 1;
    return MAX(1, [[resp substringFromIndex:NSMaxRange(r)] integerValue]);
}

+ (NSString *)serviceVersion {
    NSString *resp = [self request:@"/ping"];
    NSRange r = [resp rangeOfString:@" v="];
    if (r.location == NSNotFound) return nil;
    NSString *v = [resp substringFromIndex:NSMaxRange(r)];
    NSRange end = [v rangeOfCharacterFromSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    return end.location == NSNotFound ? v : [v substringToIndex:end.location];
}

+ (NSString *)request:(NSString *)path {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return nil;
    struct timeval tv = { .tv_sec = 2, .tv_usec = 0 };
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    int one = 1;
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(kABLocalPACPort);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) { close(fd); return nil; }
    NSString *req = [NSString stringWithFormat:@"GET %@ HTTP/1.0\r\nHost: 127.0.0.1\r\n\r\n", path];
    const char *r = req.UTF8String;
    send(fd, r, strlen(r), 0);
    char buf[1024];
    size_t got = 0;
    while (got < sizeof(buf) - 1) {
        ssize_t n = recv(fd, buf + got, sizeof(buf) - 1 - got, 0);
        if (n <= 0) break;
        got += (size_t)n;
    }
    close(fd);
    if (got == 0) return nil;
    buf[got] = 0;
    return [[NSString alloc] initWithBytes:buf length:got encoding:NSUTF8StringEncoding]
        ?: [[NSString alloc] initWithBytes:buf length:got encoding:NSISOLatin1StringEncoding];
}

// v2.4: either server answers /ping. The in-app one says "trollbox-pac",
// the jailbreak service "trollbox-pacd".
+ (BOOL)isRunning {
    NSString *resp = [self request:@"/ping"];
    return [resp containsString:@"200"] && [resp containsString:@"trollbox-pac"];
}

+ (NSInteger)serverState {
    NSString *resp = [self request:@"/ping"];
    if (![resp containsString:@"200"]) return 0;
    if ([resp containsString:@"trollbox-pacd"]) return 2;
    return [resp containsString:@"trollbox-pac"] ? 1 : 0;
}

+ (BOOL)isServiceRunning {
    // Up to 3 tries: a busy daemon or a slow first connection must not
    // read as "service missing".
    for (int i = 0; i < 3; i++) {
        NSString *resp = [self request:@"/ping"];
        if ([resp containsString:@"200"] && [resp containsString:@"trollbox-pacd"]) return YES;
        usleep(300 * 1000);
    }
    return NO;
}

+ (BOOL)serviceSupported {
    return [[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){15, 0, 0}];
}

+ (NSString *)serviceDebPathForRoothide:(BOOL)roothide {
    NSString *dir = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"AdBlock/Service"];
    NSString *suffix = roothide ? @"_iphoneos-arm64e.deb" : @"_iphoneos-arm64.deb";
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]) {
        if ([f hasPrefix:@"trollbox-pacd_"] && [f hasSuffix:suffix])
            return [dir stringByAppendingPathComponent:f];
    }
    return nil;
}

+ (void)stop {
    [self request:@"/quit"];
}

+ (BOOL)ensureRunning {
    if ([self isRunning]) return YES;
    NSString *exe = [[NSBundle mainBundle] executablePath];
    const char *argv[] = {
        exe.lastPathComponent.UTF8String, "--pac-server",
        [self updatedPACDirectory].fileSystemRepresentation,
        [self bundledPACDirectory].fileSystemRepresentation,
        NULL
    };
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    // Own process group, like TrollSpeed's HUD spawn.
    posix_spawnattr_setpgroup(&attr, 0);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETPGROUP);
    posix_spawnattr_set_persona_np(&attr, 99, POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE);
    posix_spawnattr_set_persona_uid_np(&attr, 0);
    posix_spawnattr_set_persona_gid_np(&attr, 0);
    pid_t pid = 0;
    int rc = posix_spawn(&pid, exe.fileSystemRepresentation, NULL, &attr,
                         (char *const *)argv, environ);
    posix_spawnattr_destroy(&attr);
    if (rc != 0) {
        NSLog(@"[TrollBox/PAC] spawn failed: %s", strerror(rc));
        return NO;
    }
    // Give it a moment to bind.
    for (int i = 0; i < 20; i++) {
        usleep(100 * 1000);
        if ([self isRunning]) return YES;
    }
    return NO;
}

#pragma mark - Server side

static void tb_send_all(int fd, const void *buf, size_t len) {
    const char *p = buf;
    while (len) {
        ssize_t s = send(fd, p, len, 0);
        if (s <= 0) return;
        p += s; len -= (size_t)s;
    }
}

static void tb_respond(int fd, NSString *status, NSString *type, NSData *body) {
    NSString *hdr = [NSString stringWithFormat:
        @"HTTP/1.0 %@\r\nContent-Type: %@\r\nContent-Length: %lu\r\n"
        @"Cache-Control: no-cache\r\nConnection: close\r\n\r\n",
        status, type, (unsigned long)body.length];
    NSData *h = [hdr dataUsingEncoding:NSUTF8StringEncoding];
    tb_send_all(fd, h.bytes, h.length);
    if (body.length) tb_send_all(fd, body.bytes, body.length);
}

// The server is spawned by TrollBox itself, outside launchd/RunningBoard, so
// the kernel files it in the lowest jetsam band: the first process killed when
// memory gets tight (opening MapKit in LocSim on a 2 GB device was enough).
// It runs as root, which is all memorystatus_control needs to raise its own
// band and drop its memory limit — same trick as TrollSpeed's HUD process.
static void tb_protect_from_jetsam(void) {
    // Same sequence as TrollSpeed's BypassJetsamByProcess() (its HUD is spawned
    // from the app exactly like this server and survives app switches).
    pid_t me = getpid();
    tb_memorystatus_priority_properties_t props = { TB_JETSAM_PRIORITY_CRITICAL, 0 };
    int rc[6];
    rc[0] = memorystatus_control(TB_MEMORYSTATUS_CMD_SET_PRIORITY_PROPERTIES, me, 0, &props, sizeof(props));
    rc[1] = memorystatus_control(TB_MEMORYSTATUS_CMD_SET_JETSAM_HIGH_WATER_MARK, me, -1, NULL, 0);
    rc[2] = memorystatus_control(TB_MEMORYSTATUS_CMD_SET_JETSAM_TASK_LIMIT, me, 0, NULL, 0);
    // Unmanaged = RunningBoard/assertiond no longer re-bands (or freezes) it
    // along with the app that spawned it.
    rc[3] = memorystatus_control(TB_MEMORYSTATUS_CMD_SET_PROCESS_IS_MANAGED, me, 0, NULL, 0);
    rc[4] = memorystatus_control(TB_MEMORYSTATUS_CMD_SET_PROCESS_IS_FREEZABLE, me, 0, NULL, 0);
    rc[5] = proc_track_dirty(me, 0);
    NSLog(@"[TrollBox/PAC] jetsam setup rc=%d %d %d %d %d %d",
          rc[0], rc[1], rc[2], rc[3], rc[4], rc[5]);
}

// One request on its own connection. Runs on a concurrent queue so a client
// that opens a socket and sends nothing (Safari preconnects) can no longer
// stall /ping and the PAC fetches behind it.
static void tb_handle_client(int c, NSString *updatedDir, NSString *bundledDir) {
    @autoreleasepool {
        struct timeval tv = { .tv_sec = 2, .tv_usec = 0 };
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
        int one = 1;
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
        char buf[2048];
        ssize_t n = recv(c, buf, sizeof(buf) - 1, 0);
        if (n <= 0) { close(c); return; }
        buf[n] = 0;
        NSString *req = [NSString stringWithUTF8String:buf] ?: @"";
        NSString *line = [req componentsSeparatedByString:@"\r\n"].firstObject ?: @"";
        NSArray *parts = [line componentsSeparatedByString:@" "];
        NSString *path = parts.count > 1 ? parts[1] : @"/";
        NSRange q = [path rangeOfString:@"?"];
        if (q.location != NSNotFound) path = [path substringToIndex:q.location];

        if ([path isEqualToString:@"/ping"]) {
            tb_respond(c, @"200 OK", @"text/plain", [@"trollbox-pac" dataUsingEncoding:NSUTF8StringEncoding]);
        } else if ([path isEqualToString:@"/quit"]) {
            tb_respond(c, @"200 OK", @"text/plain", [@"bye" dataUsingEncoding:NSUTF8StringEncoding]);
            close(c);
            exit(0);
        } else {
            NSString *name = path.lastPathComponent;
            NSData *body = nil;
            if ([name hasPrefix:@"MYbloXX"] && [name hasSuffix:@".pac"] && ![name containsString:@".."]) {
                NSString *upd = [updatedDir stringByAppendingPathComponent:
                                 [@"Updated_" stringByAppendingString:name]];
                body = [NSData dataWithContentsOfFile:upd]
                    ?: [NSData dataWithContentsOfFile:[bundledDir stringByAppendingPathComponent:name]];
            }
            if (body) tb_respond(c, @"200 OK", @"application/x-ns-proxy-autoconfig", body);
            else      tb_respond(c, @"404 Not Found", @"text/plain", [NSData data]);
        }
        close(c);
    }
}

+ (void)runServerWithUpdatedDir:(NSString *)updatedDir bundledDir:(NSString *)bundledDir {
    signal(SIGPIPE, SIG_IGN);
    tb_protect_from_jetsam();
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) exit(1);
    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
    struct sockaddr_in addr = {0};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(kABLocalPACPort);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);   // never reachable from the network
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(fd, 16) != 0) {
        // Another instance already owns the port.
        exit(0);
    }
    NSLog(@"[TrollBox/PAC] serving on 127.0.0.1:%u", kABLocalPACPort);
    dispatch_queue_t q = dispatch_queue_create("trollbox.pac.clients", DISPATCH_QUEUE_CONCURRENT);
    for (;;) {
        int c = accept(fd, NULL, NULL);
        if (c < 0) { if (errno == EINTR) continue; usleep(100000); continue; }
        dispatch_async(q, ^{ tb_handle_client(c, updatedDir, bundledDir); });
    }
}

@end
