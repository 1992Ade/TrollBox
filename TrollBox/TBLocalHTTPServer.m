#import "TBLocalHTTPServer.h"
#import <UIKit/UIKit.h>
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>

static int        sListenFd       = -1;
static NSData    *sPayload        = nil;
static NSString  *sContentType    = nil;
static NSString  *sPath           = nil;
static dispatch_source_t sSource  = nil;
static dispatch_source_t sTimeout = nil;
static UIBackgroundTaskIdentifier sBgTask = 0;   // UIBackgroundTaskInvalid

@implementation TBLocalHTTPServer

+ (nullable NSURL *)serveData:(NSData *)data
                   contentType:(NSString *)contentType
                          path:(NSString *)path {
    if (!data.length || !contentType.length || !path.length) return nil;
    [self stop];

    int fd = socket(PF_INET, SOCK_STREAM, 0);
    if (fd < 0) return nil;

    int yes = 1;
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));

    // Bind to 127.0.0.1 on an ephemeral port (port=0 asks the kernel
    // for a free one).
    struct sockaddr_in addr = {0};
    addr.sin_family      = AF_INET;
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    addr.sin_port        = 0;
    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
        close(fd);
        return nil;
    }

    // Read back the kernel-assigned port.
    socklen_t len = sizeof(addr);
    if (getsockname(fd, (struct sockaddr *)&addr, &len) < 0) {
        close(fd);
        return nil;
    }
    int port = ntohs(addr.sin_port);

    if (listen(fd, 4) < 0) {
        close(fd);
        return nil;
    }

    sListenFd    = fd;
    sPayload     = [data copy];
    sContentType = [contentType copy];
    sPath        = [path hasPrefix:@"/"] ? [path copy]
                                         : [@"/" stringByAppendingString:path];

    // GCD source wakes up every time a new client connects.
    sSource = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, fd, 0,
                                      dispatch_get_global_queue(
                                        QOS_CLASS_USER_INITIATED, 0));
    // v2.4: each connection on its own, with a read timeout. Safari often
    // opens a speculative connection first and sends nothing on it; handled
    // inline with a blocking recv(), that socket stalled the server and the
    // real request was never answered — the page didn't load the first
    // time (worked on the second try). Same fix as TBPACServer in v2.2.
    NSData *payload = sPayload;
    NSString *type = sContentType, *servedPath = sPath;
    dispatch_queue_t clients = dispatch_queue_create("trollbox.profile.clients", DISPATCH_QUEUE_CONCURRENT);
    dispatch_source_set_event_handler(sSource, ^{
        struct sockaddr_in peer = {0};
        socklen_t plen = sizeof(peer);
        int client = accept(fd, (struct sockaddr *)&peer, &plen);
        if (client < 0) return;
        struct timeval tv = { .tv_sec = 5, .tv_usec = 0 };
        setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(client, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
        int one = 1;
        setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
        dispatch_async(clients, ^{
            [self handleClient:client payload:payload contentType:type path:servedPath];
            close(client);
        });
    });
    dispatch_resume(sSource);

    // v2.4: Safari comes to the front right away and TrollBox would be
    // suspended within seconds — ask iOS for background time so the server
    // still answers while Safari (cold-launched the first time) loads.
    if (sBgTask == UIBackgroundTaskInvalid) {
        sBgTask = [[UIApplication sharedApplication]
                   beginBackgroundTaskWithName:@"TrollBoxProfileServer"
                             expirationHandler:^{ [self stop]; }];
    }

    // Auto-stop after 60 s so an abandoned install doesn't leave the
    // socket bound forever.
    sTimeout = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                       dispatch_get_main_queue());
    dispatch_source_set_timer(sTimeout,
        dispatch_time(DISPATCH_TIME_NOW, (int64_t)(60 * NSEC_PER_SEC)),
        DISPATCH_TIME_FOREVER, (uint64_t)(1 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(sTimeout, ^{ [self stop]; });
    dispatch_resume(sTimeout);

    NSString *urlStr = [NSString stringWithFormat:@"http://127.0.0.1:%d%@",
                        port, sPath];
    return [NSURL URLWithString:urlStr];
}

// Minimal request parser — we only care that the client issued GET
// against our path, then we blast the response and close. No keep-
// alive, no Range, no HEAD.
+ (void)handleClient:(int)fd payload:(NSData *)payload
          contentType:(NSString *)contentType path:(NSString *)servedPath {
    char buf[1024];
    ssize_t n = recv(fd, buf, sizeof(buf) - 1, 0);
    if (n <= 0) return;
    buf[n] = 0;

    NSString *req = [[NSString alloc] initWithBytes:buf length:(NSUInteger)n
                                           encoding:NSUTF8StringEncoding];
    // This server exists only to hand our one payload to Safari for the install,
    // then self-stops. So serve it for our path — and if the request can't be
    // decoded, still serve it (a delivered config beats a failed install). We
    // only 404 when the request decodes AND clearly targets a different path.
    BOOL targetOK = (req == nil) || [req rangeOfString:servedPath].location != NSNotFound;

    NSString *status = targetOK ? @"200 OK" : @"404 Not Found";
    NSData   *body   = targetOK ? payload : [NSData data];

    NSString *header = [NSString stringWithFormat:
        @"HTTP/1.0 %@\r\n"
        @"Content-Type: %@\r\n"
        @"Content-Length: %lu\r\n"
        @"Content-Disposition: attachment; filename=\"TrollBox.mobileconfig\"\r\n"
        @"Connection: close\r\n"
        @"\r\n",
        status, contentType, (unsigned long)body.length];
    NSData *headerData = [header dataUsingEncoding:NSUTF8StringEncoding];

    const char *hp = headerData.bytes;
    size_t hLeft = headerData.length;
    while (hLeft) {
        ssize_t s = send(fd, hp, hLeft, 0);
        if (s <= 0) break;
        hp += s; hLeft -= s;
    }

    const char *bp = body.bytes;
    size_t bLeft = body.length;
    while (bLeft) {
        ssize_t s = send(fd, bp, bLeft, 0);
        if (s <= 0) break;
        bp += s; bLeft -= s;
    }
}

+ (void)stop {
    if (sBgTask != UIBackgroundTaskInvalid) {
        UIBackgroundTaskIdentifier t = sBgTask;
        sBgTask = UIBackgroundTaskInvalid;
        dispatch_async(dispatch_get_main_queue(), ^{
            [[UIApplication sharedApplication] endBackgroundTask:t];
        });
    }
    if (sSource)  { dispatch_source_cancel(sSource);  sSource  = nil; }
    if (sTimeout) { dispatch_source_cancel(sTimeout); sTimeout = nil; }
    if (sListenFd >= 0) { close(sListenFd); sListenFd = -1; }
    sPayload = nil;
    sContentType = nil;
    sPath = nil;
}

@end
