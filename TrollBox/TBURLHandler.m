#import "TBURLHandler.h"
#import "TBL10n.h"
#import "TBProcessUtils.h"
#import "TBTweakTools.h"
#import <Photos/Photos.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Intents/Intents.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <sys/sysctl.h>
#import <signal.h>
#import <errno.h>
#import <unistd.h>

// NSUserDefaults key for the Siri voice-command toggle (About → App
// settings → Voice commands). Off by default — donating an
// NSUserActivity on every launch has a small overhead and surfaces the
// app in Siri Suggestions, which not everyone wants.
static NSString * const kTBSiriEnabledKey = @"TBSiriVoiceCommandsEnabled";

@implementation TBURLHandler

+ (BOOL)handleURL:(NSURL *)url earlyLaunch:(BOOL)earlyLaunch {
    if (![url.scheme isEqualToString:@"trollbox"]) return NO;
    NSString *host = url.host.lowercaseString;

    if ([host isEqualToString:@"killall"]) {
        // Widget "Kill All" / Siri. Same sequence as Reclaim → Clear All.
        dispatch_async(dispatch_get_main_queue(), ^{
            [self killAllAndSuspend];
        });
        return YES;
    }

    if ([host isEqualToString:@"reclaim"]) {
        // Widget "Clean up" — don't purge blind: open the Reclaim Memory
        // section so the user runs a scan and sees the sizes before deleting.
        // The notification drives navigation when the app is already up; the
        // pending flag covers a cold launch (home VC reads it when it appears).
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:@"TBPendingOpenReclaim"];
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter]
                postNotificationName:@"TBOpenReclaimSection" object:nil];
        });
        return YES;
    }

    return NO;
}

#pragma mark - Kill all

+ (void)killAllAndSuspend {
    // Clear All (2.1.0). Three steps, in this order:
    //   1. SIGKILL every app process — anything whose executable lives in
    //      /var/containers/Bundle/Application/ or /Applications/ — except
    //      TrollBox itself and its local AdBlock server (both run from
    //      TrollBox.app). Daemons are never touched.
    //   2. Delete SpringBoard's persisted app-switcher list,
    //      /var/mobile/Library/SpringBoard/RecentAppLayouts.pb.lzfse.
    //   3. SIGKILL SpringBoard so it can't write its in-memory switcher
    //      list back. It relaunches with an empty app switcher; TrollBox's
    //      UI goes away with it, the AdBlock server keeps running.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *bundledKillAll = [[[NSBundle mainBundle] bundlePath]
                                     stringByAppendingPathComponent:@"killall"];
        NSUInteger n = 0;
        for (NSDictionary *p in [self runningAppProcesses]) {
            pid_t pid = [p[@"pid"] intValue];
            if (kill(pid, SIGKILL) == 0) { n++; continue; }
            // Not ours to signal (different uid) — the platformised killall can.
            NSString *name = [p[@"path"] lastPathComponent];
            if (name.length && [TBProcessUtils rootSpawn:bundledKillAll args:@[@"-9", name]
                                                  stdOut:NULL stdErr:NULL] == 0) n++;
        }
        NSLog(@"[TrollBox/ClearAll] killed %lu app processes", (unsigned long)n);

        NSString *layouts = @"/var/mobile/Library/SpringBoard/RecentAppLayouts.pb.lzfse";
        if (unlink(layouts.fileSystemRepresentation) != 0 && errno != ENOENT) {
            NSLog(@"[TrollBox/ClearAll] unlink %@ failed: %s", layouts, strerror(errno));
        }

        [TBProcessUtils rootSpawn:bundledKillAll args:@[@"-9", @"SpringBoard"]
                           stdOut:NULL stdErr:NULL];
    });
}

// Every running app process (pid + executable path), TrollBox excluded.
+ (NSArray<NSDictionary *> *)runningAppProcesses {
    int mib[3] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
    size_t len = 0;
    if (sysctl(mib, 3, NULL, &len, NULL, 0) < 0 || len == 0) return @[];
    len += len / 4;
    struct kinfo_proc *procs = malloc(len);
    if (!procs) return @[];
    if (sysctl(mib, 3, procs, &len, NULL, 0) < 0) { free(procs); return @[]; }
    int argMax = 0; size_t sz = sizeof(argMax);
    if (sysctl((int[]){ CTL_KERN, KERN_ARGMAX }, 2, &argMax, &sz, NULL, 0) == -1) argMax = 4096;
    NSMutableArray *out = [NSMutableArray array];
    size_t count = len / sizeof(struct kinfo_proc);
    pid_t me = getpid();
    for (size_t i = 0; i < count; i++) {
        pid_t pid = procs[i].kp_proc.p_pid;
        if (pid <= 1 || pid == me) continue;
        size_t s = argMax;
        char *buf = malloc(s);
        if (!buf) continue;
        NSString *path = nil;
        if (sysctl((int[]){ CTL_KERN, KERN_PROCARGS2, pid }, 3, buf, &s, NULL, 0) == 0) {
            path = [NSString stringWithCString:(buf + sizeof(int)) encoding:NSUTF8StringEncoding];
        }
        free(buf);
        if (!path.length || [path containsString:@"/TrollBox.app/"]) continue;
        if ([path containsString:@"/var/containers/Bundle/Application/"] ||
            [path hasPrefix:@"/Applications/"]) {
            [out addObject:@{ @"pid": @(pid), @"path": path }];
        }
    }
    free(procs);
    return out;
}

#pragma mark - Reclaim

+ (void)reclaimAndSuspend {
    // Delete a reasonable set of well-known iOS pile-ups in the
    // background. We keep this list in sync with RMMainViewController's
    // Targets — anything a tap on Reclaim's "Reclaim" button would nuke
    // can be nuked from here with the same safety margins (no Spotlight,
    // no Photo thumbnails, no Messages).
    //
    // Runs off the main queue so the URL return trip doesn't block.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray<NSString *> *targets = @[
            @"/private/var/mobile/Library/Logs/CrashReporter/Analytics",
            @"/private/var/mobile/Library/Logs/CrashReporter",
            @"/private/var/mobile/Library/Logs/AppleSupport",
            @"/private/var/mobile/Library/Caches/com.apple.dyld",
            @"/private/var/mobile/Library/Caches/com.apple.LinkPresentation",
            @"/private/var/mobile/Library/Caches/com.apple.WebKit.Networking",
            @"/private/var/mobile/Library/Caches/com.apple.WebKit.WebContent",
            @"/private/var/mobile/Library/Caches/com.apple.nsurlsessiond",
        ];
        NSFileManager *fm = [NSFileManager defaultManager];
        for (NSString *dir in targets) {
            NSArray *children = [fm contentsOfDirectoryAtPath:dir error:nil];
            for (NSString *name in children) {
                NSString *full = [dir stringByAppendingPathComponent:name];
                NSError *err = nil;
                if (![fm removeItemAtPath:full error:&err]) {
                    // Root-owned targets fall back to the bundled `rm` (stock
                    // iOS has no /bin/rm; the TweakTools rm is signed with
                    // platform-application so it spawns under TrollStore).
                    if ([TBTweakTools runTool:@"rm" args:@[@"-rf", full]
                                       stdOut:NULL stdErr:NULL] != 0) {
                        [TBProcessUtils rootSpawn:@"/bin/rm" args:@[@"-rf", full]
                                           stdOut:NULL stdErr:NULL];
                    }
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self suspendAppAfter:0.3];
        });
    });
}

#pragma mark - Siri voice commands

+ (BOOL)siriVoiceCommandsEnabled {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kTBSiriEnabledKey];
}

+ (void)setSiriVoiceCommandsEnabled:(BOOL)on {
    [[NSUserDefaults standardUserDefaults] setBool:on forKey:kTBSiriEnabledKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    if (on) [self donateSiriShortcutsIfEnabled];
}

+ (void)donateSiriShortcutsIfEnabled {
    if (![self siriVoiceCommandsEnabled]) return;
    [self donateActivityForURL:@"trollbox://killall"
                        title:TBL(@"Kill all apps")
                       phrase:TBL(@"Kill all apps")];
    [self donateActivityForURL:@"trollbox://reclaim"
                        title:TBL(@"Clean up")
                       phrase:TBL(@"Clean up with TrollBox")];
}

+ (void)donateActivityForURL:(NSString *)url
                        title:(NSString *)title
                       phrase:(NSString *)phrase {
    NSUserActivity *a = [[NSUserActivity alloc]
                          initWithActivityType:
                          [NSString stringWithFormat:@"com.rockylabs.trollbox.%@",
                           [[url pathComponents] lastObject] ?: @"act"]];
    a.title = title;
    a.webpageURL = [NSURL URLWithString:url];
    a.eligibleForSearch = YES;
    a.eligibleForPrediction = YES;
    if (@available(iOS 12.0, *)) {
        a.suggestedInvocationPhrase = phrase;
    }
    a.userInfo = @{@"url": url};
    [a becomeCurrent];
}

#pragma mark - Suspend

// iOS 15 still exposes -[UIApplication _suspend]. If that's gone on an
// unexpected build, we fall back to the Home-button simulation (post a
// resignActive + a 0-duration dispatch into background).
+ (void)suspendAppAfter:(NSTimeInterval)delay {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                  (int64_t)(delay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIApplication *app = [UIApplication sharedApplication];
        SEL suspendSel = NSSelectorFromString(@"_suspend");
        if ([app respondsToSelector:suspendSel]) {
            IMP imp = [app methodForSelector:suspendSel];
            void (*call)(id, SEL) = (void (*)(id, SEL))imp;
            call(app, suspendSel);
        } else {
            // Last resort: ask the system to hide the keyboard then
            // request background entry via a private selector.
            SEL homeSel = NSSelectorFromString(@"suspend");
            if ([app respondsToSelector:homeSel]) {
                IMP imp = [app methodForSelector:homeSel];
                void (*call)(id, SEL) = (void (*)(id, SEL))imp;
                call(app, homeSel);
            }
        }
    });
}

@end
