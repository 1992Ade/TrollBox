#import "TBBootstrapDetect.h"
#import <sys/stat.h>
#import <unistd.h>

// Paths roothide Bootstrap stages when installed. The daemon is the
// strongest signal — a user with a residual /var/jb directory from an
// older install won't trigger the first test, only the third.
static NSString * const kBootstrapDaemon = @"/var/jb/basebin/bootstrapd";
static NSString * const kBootstrapKillAll = @"/var/jb/usr/bin/killall";
static NSString * const kBootstrapRoot   = @"/var/jb";

@implementation TBBootstrapDetect

+ (BOOL)pathExists:(NSString *)p {
    struct stat st;
    return lstat([p fileSystemRepresentation], &st) == 0;
}

+ (BOOL)isInstalled {
    // Any one of the three being present counts as a positive — the
    // daemon alone is enough, and if the daemon is gone but /var/jb and
    // basebin tools are still around that's Bootstrap-staged state too.
    return [self pathExists:kBootstrapDaemon]
        || [self pathExists:kBootstrapKillAll]
        || [self pathExists:kBootstrapRoot];
}

+ (NSString *)detectionReport {
    NSMutableString *s = [NSMutableString string];
    NSArray *paths = @[kBootstrapDaemon, kBootstrapKillAll, kBootstrapRoot];
    for (NSString *p in paths) {
        [s appendFormat:@"  %@ %@\n",
         [self pathExists:p] ? @"✅" : @"❌",
         p];
    }
    [s appendFormat:@"\n  Bootstrap %@\n",
     [self isInstalled] ? @"detected" : @"NOT detected"];
    return s;
}

+ (NSString *)requirementMessage {
    return @"Requires roothide Bootstrap. This feature needs SpringBoard "
           @"dylib injection, which stock 15.8.8 blocks. Install Bootstrap "
           @"from https://github.com/roothide/Bootstrap and re-open TrollBox.";
}

@end
