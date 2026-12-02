#import "TBDiagnosticsManager.h"
#import <UIKit/UIKit.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>
#import <sys/stat.h>
#import <unistd.h>
#import <errno.h>
#import <stdio.h>
#import <string.h>

// Section classes that currently export diagnostics. A class that doesn't
// conform to TBDiagnosticProvider is simply skipped — this list can grow
// faster than every section catches up.
#import "CSInstaller.h"              // ClearShot — already has diagnosticReport
#import "TBProcessUtils.h"           // for the rootSpawn live-fire test
#import "TBBootstrapDetect.h"        // roothide Bootstrap presence check
#import "TBTweakInstaller.h"         // jailbreak tweaks listing
// Other sections implement the protocol as a category in their own .m.

// SpringBoard bundle ID — same constant TFInjector consumers use.
static NSString * const kTBDiagSpringBoardBundleID = @"com.apple.springboard";

// Written by main() when setuid/setgid refuse — gives us the exact errno
// in the header block instead of just "setuid(0) likely failed".
extern int kTBSetuidErrno;
extern int kTBSetgidErrno;

@implementation TBDiagnosticsManager

+ (NSArray<Class> *)diagnosticProviders {
    return @[
        NSClassFromString(@"ABMainViewController")       ?: (Class)NSNull.class,
        NSClassFromString(@"RSMainViewController")       ?: (Class)NSNull.class,
        NSClassFromString(@"BCMainViewController")       ?: (Class)NSNull.class,
        NSClassFromString(@"CSInstaller")                ?: (Class)NSNull.class,
        NSClassFromString(@"RMMainViewController")       ?: (Class)NSNull.class,
        NSClassFromString(@"ARMainViewController")       ?: (Class)NSNull.class,
        NSClassFromString(@"WFMainViewController")       ?: (Class)NSNull.class,
        NSClassFromString(@"TBSupervisionManager")       ?: (Class)NSNull.class,
    ];
}

// ============================================================================
// Header: who are we, what are we running on
// ============================================================================

+ (NSString *)processIdentityBlock {
    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"pid=%d  uid=%d  euid=%d  gid=%d  egid=%d\n",
     getpid(), getuid(), geteuid(), getgid(), getegid()];

    UIDevice *d = [UIDevice currentDevice];
    struct utsname sys; uname(&sys);
    [s appendFormat:@"device: %@ · iOS %@ · machine %s\n",
     d.model, d.systemVersion, sys.machine];

    NSString *exec = [[NSBundle mainBundle] executablePath];
    [s appendFormat:@"exec: %@\n", exec];

    NSString *bundle = [[NSBundle mainBundle] bundleIdentifier];
    NSString *version = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"];
    NSString *build   = [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleVersion"];
    [s appendFormat:@"bundle: %@ · version %@ (build %@)\n",
     bundle ?: @"(nil)", version ?: @"?", build ?: @"?"];

    if (geteuid() == 0) {
        [s appendString:@"\n✅ Running at euid=0 — all root-owned paths writable.\n"];
    } else {
        [s appendFormat:@"\n⚠️ Not running as root (euid=%d).\n", geteuid()];
        if (kTBSetuidErrno != 0) {
            [s appendFormat:@"   setuid(0) → errno=%d (%s)\n",
             kTBSetuidErrno, strerror(kTBSetuidErrno)];
        }
        if (kTBSetgidErrno != 0) {
            [s appendFormat:@"   setgid(0) → errno=%d (%s)\n",
             kTBSetgidErrno, strerror(kTBSetgidErrno)];
        }
        [s appendString:@"   (not fatal — system writes go through rootSpawn; "
                        @"see rootSpawn liveness below)\n"];
    }
    return s;
}

// ============================================================================
// Live rootSpawn test — the single most important signal in this report.
//
// 2.0.7 change: we spawn the bundled `killall --help` instead of
// /usr/bin/id. Rationale:
//   1. The TSRootBinaries key in our Info.plist platformises ONLY the
//      binaries we ship inside the app (TrollBox + killall). TrollStore
//      doesn't platformise /usr/bin/id for us — spawning it tested a
//      different code path than our actual production spawns.
//   2. killall --help prints a short usage banner to stderr and exits
//      with a predictable code (0 on BSD killall, which is what haoict's
//      IPA ships from macOS). If the spawn succeeds and we see "usage",
//      the TSRootBinaries platformisation worked and the production
//      killall SpringBoard call will succeed too.
//   3. If the spawn fails (ENOENT, EACCES, exit !=0 with no usage text)
//      that's the same failure mode ResSetter's respring would hit —
//      so we catch the real problem before shipping.
// ============================================================================
+ (NSString *)rootSpawnLivenessBlock {
    NSMutableString *s = [NSMutableString string];

    NSString *bundledKillAll = [[[NSBundle mainBundle] bundlePath]
                                 stringByAppendingPathComponent:@"killall"];
    [s appendFormat:@"Target: %@\n", bundledKillAll];
    if (access([bundledKillAll fileSystemRepresentation], F_OK) != 0) {
        [s appendString:@"  ❌ bundled killall is missing from the .app — "
                        @"after-stage didn't copy Resources/killall. The "
                        @"Reclaim Memory kill-all-apps feature won't work "
                        @"without it.\n"];
        return s;
    }

    // `killall -l` lists the signals and exits 0 on BSD / macOS killall.
    // Any non-empty stdout containing signal names (HUP, KILL, ...)
    // proves the binary ran at uid 0 under persona_np.
    NSString *out = nil, *err = nil;
    int rc = [TBProcessUtils rootSpawn:bundledKillAll
                                  args:@[@"-l"]
                                stdOut:&out stdErr:&err];
    [s appendFormat:@"rootSpawn killall -l → exit=%d\n", rc];

    NSString *trimmedOut = [out stringByTrimmingCharactersInSet:
                            [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    NSString *trimmedErr = [err stringByTrimmingCharactersInSet:
                            [NSCharacterSet whitespaceAndNewlineCharacterSet]];

    if (trimmedOut.length) [s appendFormat:@"  stdout: %@\n", trimmedOut];
    if (trimmedErr.length) [s appendFormat:@"  stderr: %@\n", trimmedErr];

    BOOL sawSignalList = ([trimmedOut containsString:@"HUP"] && [trimmedOut containsString:@"KILL"])
                      || ([trimmedErr containsString:@"HUP"] && [trimmedErr containsString:@"KILL"]);
    if (rc == 0 || sawSignalList) {
        [s appendString:@"  ✅ bundled killall ran — TSRootBinaries "
                        @"platformisation took, production kill/respring "
                        @"paths are OK.\n"];
    } else {
        [s appendString:@"  ❌ killall refused to run. Either "
                        @"TSRootBinaries isn't taking, or the bundled "
                        @"binary is missing its signature.\n"];
    }
    return s;
}

// ============================================================================
// TrollBox tweaks installed in the jailbreak (2.1.0 — ClearShot gestures,
// Clear All in the app switcher). Installed as regular tweaks under
// the jailbreak injector folder (ElleKit TweakInject, with a legacy fallback).
// ============================================================================
+ (NSString *)springBoardInjectionBlock {
    NSMutableString *s = [NSMutableString string];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *jb = [TBBootstrapDetect jbrootPath];

    // The injector is what actually loads tweaks into processes. Without one,
    // a jailbreak injects nothing — this is the first thing to check.
    NSString *injector = [TBTweakInstaller detectedInjector];
    [s appendFormat:@"  Injector: %@\n", injector ?: @"❌ none — install ElleKit (or any tweak)"];

    if (jb) {
        [s appendFormat:@"  jbroot: %@\n", jb];
        // Scan every candidate folder: does it exist, and does it hold .dylibs?
        NSArray *rel = @[@"usr/lib/TweakInject", @"Library/MobileSubstrate/DynamicLibraries"];
        for (NSString *r in rel) {
            NSString *p = [jb stringByAppendingPathComponent:r];
            BOOL exists = [fm fileExistsAtPath:p];
            NSInteger dylibs = 0;
            if (exists) {
                for (NSString *f in [fm contentsOfDirectoryAtPath:p error:NULL])
                    if ([f.pathExtension isEqualToString:@"dylib"]) dylibs++;
            }
            [s appendFormat:@"  %@ %@%@\n", exists ? @"✅" : @"❌", r,
                 exists ? [NSString stringWithFormat:@" (%ld dylib)", (long)dylibs] : @""];
        }
    }
    NSArray<NSString *> *leafs = [TBTweakInstaller installedLeafs];
    if (leafs.count == 0) {
        [s appendString:@"  No TrollBox tweak installed (ClearShot, Clear All in "
                        @"the app switcher, Badge number colour are off).\n"];
        return s;
    }
    [s appendString:@"  TrollBox tweaks installed:\n"];
    for (NSString *leaf in leafs) [s appendFormat:@"    • %@\n", leaf];
    return s;
}

// ============================================================================
// Jailbreak presence. Several features (SpringBoard hooks for
// ClearShot's 3-finger-swipe screenshot / video record, Clear All) only
// work on a Bootstrap-capable device. The UI greys those features out
// when Bootstrap isn't detected, so the diagnostic surfaces the same
// answer in text form.
// ============================================================================
+ (NSString *)bootstrapBlock {
    return [TBBootstrapDetect detectionReport];
}

// ============================================================================
// Writability checks for every root-owned path TrollBox writes to
// ============================================================================

+ (NSString *)writabilityBlock {
    NSArray *paths = @[
        @"/var/mobile/Library/Preferences",                    // ResSetter gfx plist
        @"/var/Managed Preferences/mobile",                    // Don't-Lock-After-Respring
        @"/var/mobile/Library/Caches/MappedImageCache/Persistent", // Badge Color
        @"/var/containers/Shared/SystemGroup",                 // Supervise
        @"/var/mobile/Library/Logs/CrashReporter/Analytics",   // Reclaim Space
        @"/var/mobile/Library/Logs/CrashReporter",             // Reclaim Space
        @"/var/mobile/Library/Logs/AppleSupport",              // Reclaim Space
        @"/var/log",                                           // Reclaim Space system logs
        @"/var/mobile/Containers/Data/Application",            // Reclaim Space orphans
        @"/var/mobile/Library/Caches",                         // Reclaim Space system caches
    ];
    NSMutableString *s = [NSMutableString string];
    for (NSString *p in paths) {
        const char *cp = [p fileSystemRepresentation];
        errno = 0;
        BOOL exists = (access(cp, F_OK) == 0);
        int existsErrno = errno;
        errno = 0;
        BOOL writable = (access(cp, W_OK) == 0);
        int writeErrno = errno;

        NSString *marker;
        NSString *extra = @"";
        if (!exists) {
            // Split ENOENT (truly missing, we'll create it via rootSpawn
            // when needed) from EACCES (parent not traversable, which is
            // a signal the sandbox isn't fully off).
            if (existsErrno == ENOENT) {
                marker = @"— ";
                extra = @"  (does not exist)";
            } else {
                marker = @"— ";
                extra = [NSString stringWithFormat:@"  (F_OK errno=%d %s)",
                         existsErrno, strerror(existsErrno)];
            }
        } else if (writable) {
            marker = @"✅";
        } else {
            marker = @"❌";
            extra = [NSString stringWithFormat:@"  (W_OK errno=%d %s — rootSpawn required)",
                     writeErrno, strerror(writeErrno)];
        }
        [s appendFormat:@"  %@ %@%@\n", marker, p, extra];
    }
    return s;
}

// ============================================================================
// Per-section diagnostics via TBDiagnosticProvider conformance
// ============================================================================

+ (NSString *)sectionBlock {
    NSMutableString *s = [NSMutableString string];
    for (Class c in [self diagnosticProviders]) {
        if (c == (Class)NSNull.class || !c) continue;
        if (![c respondsToSelector:@selector(diagnosticInfo)]) continue;
        NSString *info = nil;
        @try {
            info = [c performSelector:@selector(diagnosticInfo)];
        } @catch (NSException *e) {
            info = [NSString stringWithFormat:@"⚠️ %@ threw while gathering diagnostics: %@",
                    NSStringFromClass(c), e];
        }
        if (info.length) {
            [s appendFormat:@"\n── %@ ──\n%@\n", NSStringFromClass(c), info];
        }
    }
    return s;
}

// ============================================================================
// Full report assembly
// ============================================================================

+ (NSString *)fullReport {
    NSMutableString *r = [NSMutableString string];

    [r appendString:@"═══════════ TrollBox diagnostic report ═══════════\n\n"];
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    [r appendFormat:@"Generated: %@\n\n", [fmt stringFromDate:[NSDate date]]];

    [r appendString:@"─── Process identity ───\n"];
    [r appendString:[self processIdentityBlock]];

    [r appendString:@"\n─── Writability checks ───\n"];
    [r appendString:[self writabilityBlock]];

    [r appendString:@"\n─── rootSpawn liveness ───\n"];
    [r appendString:[self rootSpawnLivenessBlock]];

    [r appendString:@"\n─── TrollBox tweaks (jailbreak) ───\n"];
    [r appendString:[self springBoardInjectionBlock]];

    [r appendString:@"\n─── Jailbreak ───\n"];
    [r appendString:[self bootstrapBlock]];

    [r appendString:@"\n─── Section diagnostics ───\n"];
    [r appendString:[self sectionBlock]];

    [r appendString:@"\n═══════════ end of report ═══════════\n"];
    return r;
}

@end
