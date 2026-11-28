#import "TBURLHandler.h"
#import "TBProcessUtils.h"
#import <Photos/Photos.h>
#import <QuartzCore/QuartzCore.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Intents/Intents.h>
#import <dlfcn.h>
#import <mach/mach.h>

// NSUserDefaults key for the Siri voice-command toggle (About → App
// settings → Voice commands). Off by default — donating an
// NSUserActivity on every launch has a small overhead and surfaces the
// app in Siri Suggestions, which not everyone wants.
static NSString * const kTBSiriEnabledKey = @"TBSiriVoiceCommandsEnabled";

// CARenderServer symbol — same one the ClearShot CSRecordModule uses.
// Resolved at runtime via dlsym so we don't link against the private
// framework at build time. Signature matches Apple's header:
//   kern_return_t CARenderServerRenderDisplay(mach_port_t server_port,
//                                             CFStringRef display_name,
//                                             IOSurfaceRef surface,
//                                             uintptr_t x, uintptr_t y);
typedef kern_return_t (*CARenderServerRenderDisplayFn)(
    mach_port_t, CFStringRef, IOSurfaceRef, uintptr_t, uintptr_t);

@implementation TBURLHandler

+ (BOOL)handleURL:(NSURL *)url earlyLaunch:(BOOL)earlyLaunch {
    if (![url.scheme isEqualToString:@"trollbox"]) return NO;
    NSString *host = url.host.lowercaseString;

    if ([host isEqualToString:@"capture"]) {
        // In early-launch mode the display may still hold the previous
        // app's frame — do the capture immediately. In openURL mode
        // (we were already foreground) the capture happens against our
        // own view, which is useful in-app but not for Back Tap bypass;
        // still, we honour the URL so the behaviour is predictable.
        dispatch_async(dispatch_get_main_queue(), ^{
            [self captureAndSuspend];
        });
        return YES;
    }

    if ([host isEqualToString:@"killall"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self killAllAndSuspend];
        });
        return YES;
    }

    if ([host isEqualToString:@"reclaim"]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self reclaimAndSuspend];
        });
        return YES;
    }

    return NO;
}

#pragma mark - Capture

+ (void)captureAndSuspend {
    UIImage *img = [self captureDisplayFrame];
    if (!img) {
        [self suspendAppAfter:0.3];
        return;
    }
    [self saveImageToPhotos:img completion:^(BOOL ok) {
        // Give Photos a short grace period to commit, then suspend.
        // We can't call exit() — iOS marks that as a crash. Suspending
        // via UIApplication's private _suspend is the right path, with
        // a plain backgrounding fallback.
        [self suspendAppAfter:0.4];
    }];
}

// Pull the frame via CARenderServer — same path CSRecordModule uses for
// video. For a single still, we just read one frame and wrap it in a
// UIImage.
+ (UIImage *)captureDisplayFrame {
    void *handle = dlopen(
        "/System/Library/PrivateFrameworks/BackBoardServices.framework/BackBoardServices",
        RTLD_LAZY);
    CARenderServerRenderDisplayFn fn = NULL;
    if (handle) {
        fn = (CARenderServerRenderDisplayFn)dlsym(handle, "CARenderServerRenderDisplay");
    }
    if (!fn) {
        // Fallback for older iOS where the symbol may live in QuartzCore.
        void *qc = dlopen(
            "/System/Library/Frameworks/QuartzCore.framework/QuartzCore",
            RTLD_LAZY);
        if (qc) fn = (CARenderServerRenderDisplayFn)dlsym(qc, "CARenderServerRenderDisplay");
    }
    if (!fn) return nil;

    CGRect bounds = [UIScreen mainScreen].nativeBounds;
    size_t w = (size_t)bounds.size.width;
    size_t h = (size_t)bounds.size.height;

    // IOSurface allocation — BGRA 32bpp, same format CARenderServer writes.
    NSDictionary *props = @{
        (id)kIOSurfaceWidth:           @(w),
        (id)kIOSurfaceHeight:          @(h),
        (id)kIOSurfaceBytesPerElement: @4,
        (id)kIOSurfacePixelFormat:     @(0x42475241), // 'BGRA'
    };
    IOSurfaceRef surface = IOSurfaceCreate((__bridge CFDictionaryRef)props);
    if (!surface) return nil;

    kern_return_t kr = fn(MACH_PORT_NULL, CFSTR("LCD"), surface, 0, 0);
    if (kr != KERN_SUCCESS) {
        CFRelease(surface);
        return nil;
    }

    IOSurfaceLock(surface, kIOSurfaceLockReadOnly, NULL);
    void *base = IOSurfaceGetBaseAddress(surface);
    size_t bpr = IOSurfaceGetBytesPerRow(surface);

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(base, w, h, 8, bpr, cs,
                                              kCGImageAlphaPremultipliedFirst
                                              | kCGBitmapByteOrder32Little);
    CGImageRef cg = ctx ? CGBitmapContextCreateImage(ctx) : NULL;
    UIImage *out = cg ? [UIImage imageWithCGImage:cg] : nil;
    if (cg)  CGImageRelease(cg);
    if (ctx) CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL);
    CFRelease(surface);
    return out;
}

+ (void)saveImageToPhotos:(UIImage *)img
               completion:(void (^)(BOOL ok))done {
    [PHPhotoLibrary requestAuthorization:^(PHAuthorizationStatus st) {
        if (st != PHAuthorizationStatusAuthorized) {
            if (done) done(NO);
            return;
        }
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetCreationRequest creationRequestForAssetFromImage:img];
        } completionHandler:^(BOOL ok, NSError * _Nullable err) {
            if (err) NSLog(@"[TrollBox/URL] Photos save err=%@", err);
            if (done) done(ok);
        }];
    }];
}

#pragma mark - Kill all

+ (void)killAllAndSuspend {
    NSString *bundledKillAll = [[[NSBundle mainBundle] bundlePath]
                                 stringByAppendingPathComponent:@"killall"];
    // -9 every user app except SpringBoard and ourselves. The bundled
    // killall is TrollStore-platformised (listed in TSRootBinaries) so
    // it can SIGKILL root-owned processes. We can't name each app one
    // by one — instead we spawn a shell that enumerates pids via ps
    // and kills every one that's not us, launchd, SpringBoard, or a
    // few critical system daemons. Simpler alternative: kill backboardd
    // which cascades to every UIKit app, but that also respawns
    // SpringBoard and feels like a full respring to the user. The
    // pid-by-pid path lands the user back on their home screen with
    // every app closed.
    //
    // We go through rootSpawn /bin/sh -c '...' so the bundled killall
    // is selected on PATH; it runs as uid 0 thanks to TSRootBinaries.
    NSString *script = [NSString stringWithFormat:
        @"PATH=%@:$PATH; "
        @"for pid in $(ps -A -o pid=,comm= | "
        @"awk '$2 !~ /launchd$|SpringBoard$|TrollBox$|backboardd$|CommCenter$/{print $1}'); do "
        @"  kill -9 $pid 2>/dev/null; "
        @"done",
        [[NSBundle mainBundle] bundlePath]];
    NSString *out = nil, *err = nil;
    int rc = [TBProcessUtils rootSpawn:@"/bin/sh"
                                  args:@[@"-c", script]
                                stdOut:&out stdErr:&err];
    NSLog(@"[TrollBox/URL] killall rc=%d stdout=%@ stderr=%@",
          rc, out ?: @"", err ?: @"");
    [self suspendAppAfter:0.5];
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
                    // Root-owned targets fall back to rootSpawn /bin/rm -f.
                    [TBProcessUtils rootSpawn:@"/bin/rm"
                                          args:@[@"-rf", full]
                                        stdOut:NULL stdErr:NULL];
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
                        title:@"Kill all apps"
                       phrase:@"Kill all apps"];
    [self donateActivityForURL:@"trollbox://reclaim"
                        title:@"Clean up"
                       phrase:@"Clean up with TrollBox"];
    [self donateActivityForURL:@"trollbox://capture"
                        title:@"Screenshot"
                       phrase:@"Screenshot with TrollBox"];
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
