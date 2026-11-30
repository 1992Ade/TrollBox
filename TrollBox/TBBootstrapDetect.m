#import "TBBootstrapDetect.h"
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <mach-o/dyld.h>
#import <unistd.h>

// roothide jbroot locations (see roothide/Bootstrap bootstrap.m:
// "/var/containers/Bundle/Application/.jbroot-%016llX" and the secondary
// "/var/mobile/Containers/Shared/AppGroup/.jbroot-%016llX").
static NSArray<NSString *> *TBJBRootParents(void) {
    return @[ @"/var/containers/Bundle/Application",
              @"/var/mobile/Containers/Shared/AppGroup" ];
}

// Daemons that only run while a jailbreak is active.
static NSArray<NSString *> *TBJBDaemonNames(void) {
    return @[ @"jailbreakd", @"hookd", @"bootstrapd" ];
}

@implementation TBBootstrapDetect

+ (BOOL)pathExists:(NSString *)p {
    struct stat st;
    return lstat([p fileSystemRepresentation], &st) == 0;
}

+ (NSString *)roothideJBRoot {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *parent in TBJBRootParents()) {
        NSArray *entries = [fm contentsOfDirectoryAtPath:parent error:nil];
        for (NSString *e in entries) {
            if ([e hasPrefix:@".jbroot-"] && e.length == 8 + 16) {
                return [parent stringByAppendingPathComponent:e];
            }
        }
    }
    return nil;
}

+ (NSString *)jbrootPath {
    NSString *rh = [self roothideJBRoot];
    if (rh) return rh;
    if ([self pathExists:@"/var/jb"]) return @"/var/jb";
    return nil;
}

+ (NSString *)jbTool:(NSString *)name {
    NSString *jb = [self jbrootPath];
    if (jb) {
        for (NSString *dir in @[@"usr/bin", @"bin"]) {
            NSString *p = [[jb stringByAppendingPathComponent:dir] stringByAppendingPathComponent:name];
            if ([[NSFileManager defaultManager] fileExistsAtPath:p]) return p;
        }
    }
    return [@"/bin" stringByAppendingPathComponent:name];
}

+ (BOOL)isInstalled {
    return [self jbrootPath] != nil;
}

+ (NSString *)installedVariant {
    if ([self roothideJBRoot]) return @"roothide";
    if ([self pathExists:@"/var/jb"]) return @"rootless";
    return nil;
}

// Names (p_comm, 16 chars max) of every running process. Works because
// TrollBox runs without sandbox; returns an empty array otherwise.
+ (NSArray<NSString *> *)runningProcessNames {
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size == 0) return @[];
    size += size / 4;
    struct kinfo_proc *procs = malloc(size);
    if (!procs) return @[];
    if (sysctl(mib, 4, procs, &size, NULL, 0) != 0) { free(procs); return @[]; }
    NSMutableArray *names = [NSMutableArray array];
    size_t n = size / sizeof(struct kinfo_proc);
    for (size_t i = 0; i < n; i++) {
        NSString *name = [NSString stringWithUTF8String:procs[i].kp_proc.p_comm];
        if (name.length) [names addObject:name];
    }
    free(procs);
    return names;
}

+ (NSString *)runningJailbreakDaemon {
    NSArray *names = [self runningProcessNames];
    for (NSString *d in TBJBDaemonNames()) {
        if ([names containsObject:d]) return d;
    }
    return nil;
}

+ (BOOL)systemhookLoaded {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *name = _dyld_get_image_name(i);
        if (!name) continue;
        if (strstr(name, "/basebin/systemhook") || strstr(name, "/.jbroot-")) return YES;
    }
    return NO;
}

+ (BOOL)isActive {
    return [self runningJailbreakDaemon] != nil || [self systemhookLoaded];
}

+ (NSString *)statusLine {
    NSString *variant = [self installedVariant];
    if ([self isActive]) {
        return [NSString stringWithFormat:@"Active (%@)", variant ?: @"jailbreak"];
    }
    if (variant) {
        return [NSString stringWithFormat:@"Installed (%@) but not active — re-jailbreak with your jailbreak app", variant];
    }
    return @"Not detected";
}

+ (NSString *)detectionReport {
    NSMutableString *s = [NSMutableString string];
    NSString *rh = [self roothideJBRoot];
    [s appendFormat:@"  %@ roothide jbroot (.jbroot-*)%@\n",
        rh ? @"✅" : @"❌", rh ? [@" → " stringByAppendingString:rh] : @""];
    [s appendFormat:@"  %@ /var/jb (rootless)\n",
        [self pathExists:@"/var/jb"] ? @"✅" : @"❌"];
    NSString *daemon = [self runningJailbreakDaemon];
    [s appendFormat:@"  %@ jailbreak daemon running%@\n",
        daemon ? @"✅" : @"❌", daemon ? [@": " stringByAppendingString:daemon] : @""];
    [s appendFormat:@"  %@ systemhook loaded in TrollBox\n",
        [self systemhookLoaded] ? @"✅" : @"❌"];
    [s appendFormat:@"\n  Status: %@\n", [self statusLine]];
    return s;
}

+ (NSString *)requirementMessage {
    return @"Requires an active jailbreak with tweak injection — for "
           @"example Dopamine-roothide (github.com/roothide/Dopamine-roothide), "
           @"the jailbreak recommended for TrollStore devices. Jailbreak, then "
           @"re-open TrollBox.";
}

@end
