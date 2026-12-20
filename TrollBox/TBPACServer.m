#import "TBPACServer.h"
#import <sys/socket.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>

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

@end
