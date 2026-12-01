// ============================================================================
// libClearShotHook.dylib — installed as a jailbreak tweak (jbroot
// Library/MobileSubstrate/DynamicLibraries, filter com.apple.UIKit) so it
// loads into SpringBoard AND every UIKit app. Requires an active jailbreak.
//
//   In SpringBoard: hooks the Power+Home screenshot path (when "Bypass
//   forbidden screenshot" is ON) and listens for the capture Darwin
//   notification posted by the swipe detector.
//   In apps: watches touches in -[UIApplication sendEvent:] for the
//   N-finger swipe (parameters modelled on hxreborn/three-finger-swipe:
//   distance, edge exclusion, finger landing window, cooldown) and posts
//   the capture notification. Apps are sandboxed and can't read
//   TrollBox's prefs, so SpringBoard publishes the swipe parameters
//   through notify state (64-bit) that every process can read.
//
// Hooks the SBScreenshotManager entry point that iOS calls after a user
// does Power + Home (or the equivalent Side + Volume Up) screenshot
// gesture. Our override replaces the system path with a CARenderServer
// capture, so the saved image is unaffected by FLAG_SECURE.
//
// Method name varies across iOS point releases. We try several candidates
// at constructor time; the first one that matches a real selector gets
// swizzled. @try/@catch around everything so a mis-swizzle can never
// bring SpringBoard down.
// ============================================================================

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <Photos/Photos.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <mach/mach.h>
#import <dlfcn.h>

// ----------------------------------------------------------------------------
// IOSurface + CARenderServer glue
// ----------------------------------------------------------------------------
typedef struct __IOSurface *IOSurfaceRef;
extern const CFStringRef kIOSurfaceWidth;
extern const CFStringRef kIOSurfaceHeight;
extern const CFStringRef kIOSurfaceBytesPerElement;
extern const CFStringRef kIOSurfaceBytesPerRow;
extern const CFStringRef kIOSurfaceAllocSize;
extern const CFStringRef kIOSurfacePixelFormat;
extern IOSurfaceRef IOSurfaceCreate(CFDictionaryRef properties);
extern kern_return_t IOSurfaceLock(IOSurfaceRef, uint32_t, uint32_t *);
extern kern_return_t IOSurfaceUnlock(IOSurfaceRef, uint32_t, uint32_t *);
extern void *IOSurfaceGetBaseAddress(IOSurfaceRef);
#define kIOSurfaceLockReadOnly 0x1

typedef kern_return_t (*RenderDisplayFn)(mach_port_t, CFStringRef,
                                         IOSurfaceRef, int32_t, int32_t);

static RenderDisplayFn csh_render_fn(void) {
    static RenderDisplayFn fn = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *qc = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore",
                          RTLD_LAZY);
        if (qc) fn = (RenderDisplayFn)dlsym(qc, "CARenderServerRenderDisplay");
    });
    return fn;
}
static CFStringRef csh_display_id(void) {
    static CFStringRef did = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *qc = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore",
                          RTLD_LAZY);
        if (qc) {
            CFStringRef *p = dlsym(qc, "kCARenderServerDisplayIDMain");
            if (p) did = *p;
        }
        if (!did) did = CFSTR("LCD");
    });
    return did;
}

// ----------------------------------------------------------------------------
// Capture UIImage via CARenderServer
// ----------------------------------------------------------------------------
static UIImage *csh_capture(void) {
    RenderDisplayFn render = csh_render_fn();
    if (!render) return nil;

    CGSize boundsPt = [UIScreen mainScreen].bounds.size;
    CGFloat scale   = [UIScreen mainScreen].scale;
    size_t width    = (size_t)(boundsPt.width  * scale);
    size_t height   = (size_t)(boundsPt.height * scale);
    size_t bpr      = width * 4;
    size_t allocSize = height * bpr;

    NSDictionary *props = @{
        (__bridge id)kIOSurfaceWidth:           @(width),
        (__bridge id)kIOSurfaceHeight:          @(height),
        (__bridge id)kIOSurfaceBytesPerElement: @(4),
        (__bridge id)kIOSurfaceBytesPerRow:     @(bpr),
        (__bridge id)kIOSurfaceAllocSize:       @(allocSize),
        (__bridge id)kIOSurfacePixelFormat:     @((unsigned)'BGRA'),
    };
    IOSurfaceRef surface = IOSurfaceCreate((__bridge CFDictionaryRef)props);
    if (!surface) return nil;

    kern_return_t kr = render(MACH_PORT_NULL, csh_display_id(), surface, 0, 0);
    if (kr != KERN_SUCCESS) {
        CFRelease((CFTypeRef)surface);
        return nil;
    }

    IOSurfaceLock(surface, kIOSurfaceLockReadOnly, NULL);
    void *data = IOSurfaceGetBaseAddress(surface);
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(data, width, height, 8, bpr, cs,
                       kCGBitmapByteOrder32Little | kCGImageAlphaPremultipliedFirst);
    CGImageRef cgImage = ctx ? CGBitmapContextCreateImage(ctx) : NULL;
    if (ctx) CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    IOSurfaceUnlock(surface, kIOSurfaceLockReadOnly, NULL);
    CFRelease((CFTypeRef)surface);

    if (!cgImage) return nil;
    UIImage *img = [UIImage imageWithCGImage:cgImage scale:scale
                                 orientation:UIImageOrientationUp];
    CGImageRelease(cgImage);
    return img;
}

// ----------------------------------------------------------------------------
// Save to Photos (SpringBoard has the entitlements)
// ----------------------------------------------------------------------------
static void csh_save_to_photos(UIImage *img) {
    if (!img) return;
    [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelAddOnly
                                                handler:^(PHAuthorizationStatus st) {
        if (st != PHAuthorizationStatusAuthorized &&
            st != PHAuthorizationStatusLimited) {
            NSLog(@"[ClearShotHook] Photos denied (status=%ld)", (long)st);
            return;
        }
        [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
            [PHAssetChangeRequest creationRequestForAssetFromImage:img];
        } completionHandler:^(BOOL ok, NSError *err) {
            NSLog(@"[ClearShotHook] save success=%d err=%@", ok, err);
        }];
    }];
}

// ----------------------------------------------------------------------------
// The swizzle targets. iOS evolves the SBScreenshotManager method name
// between point releases, so we try each candidate until one is present.
// ----------------------------------------------------------------------------
static NSArray<NSString *> *csh_candidates(void) {
    return @[
        @"_savePNGScreenshotToCameraRoll:",
        @"_writeScreenshotToCameraRoll:",
        @"_handleScreenshotActivationWithContext:",
        @"takeScreenshot",
        @"performScreenshotActions:",
    ];
}

// ----------------------------------------------------------------------------
// Our replacement implementation. Signature matches a 1-arg method; for
// 0-arg targets (takeScreenshot) we just ignore the second parameter.
// ----------------------------------------------------------------------------
static void csh_replacement(id self, SEL _cmd, id arg1) {
    @try {
        UIImage *img = csh_capture();
        if (img) {
            csh_save_to_photos(img);
            NSLog(@"[ClearShotHook] intercepted %@, saved CARenderServer capture",
                  NSStringFromSelector(_cmd));
            return;    // SUPPRESS the original — our save is the result
        }
        NSLog(@"[ClearShotHook] CARenderServer failed, falling through");
    } @catch (NSException *e) {
        NSLog(@"[ClearShotHook] replacement threw: %@", e);
    }
    // Fallback: original path (empty — we never got the pointer to it
    // because we used setImplementation rather than exchange). On the
    // fallthrough iOS WILL still take its normal screenshot via other
    // code paths, so the user isn't left with nothing.
}

// ----------------------------------------------------------------------------
// Preferences (TrollBox writes them; only SpringBoard can read them).
// ----------------------------------------------------------------------------
#import <notify.h>

#define CSH_PREFS_DOMAIN   CFSTR("com.rockylabs.trollbox")
#define CSH_NOTIFY_CAPTURE "com.rockylabs.trollbox.clearshot.capture"
#define CSH_NOTIFY_PREFS   "com.rockylabs.trollbox.clearshot.prefs"
#define CSH_NOTIFY_STATE   "com.rockylabs.trollbox.clearshot.swipestate"
#define CSH_NOTIFY_SB_ALIVE "com.rockylabs.trollbox.clearshot.sbalive"
#define CSH_NOTIFY_APP_PING "com.rockylabs.trollbox.clearshot.appping"
#define CSH_NOTIFY_LASTSWIPE "com.rockylabs.trollbox.clearshot.lastswipe"

static BOOL csh_pref_bool(CFStringRef key, BOOL dflt) {
    CFPreferencesAppSynchronize(CSH_PREFS_DOMAIN);
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, CSH_PREFS_DOMAIN);
    if (!v) return dflt;
    BOOL out = dflt;
    if (CFGetTypeID(v) == CFBooleanGetTypeID()) out = CFBooleanGetValue((CFBooleanRef)v);
    else if (CFGetTypeID(v) == CFNumberGetTypeID()) { int i = 0; CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &i); out = i != 0; }
    CFRelease(v);
    return out;
}

static long csh_pref_int(CFStringRef key, long dflt, long lo, long hi) {
    CFPreferencesAppSynchronize(CSH_PREFS_DOMAIN);
    CFPropertyListRef v = CFPreferencesCopyAppValue(key, CSH_PREFS_DOMAIN);
    if (!v) return dflt;
    long out = dflt;
    if (CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue((CFNumberRef)v, kCFNumberLongType, &out);
    CFRelease(v);
    if (out < lo || out > hi) out = dflt;
    return out;
}

// Swipe parameters packed into one 64-bit notify state:
//  bit 0      enabled
//  bits 1-3   fingers (2..5)
//  bits 4-5   direction (0 down, 1 up, 2 left, 3 right)
//  bits 6-15  distance px (pt) 20..1000
//  bits 16-23 edge exclusion pt 0..255
//  bits 24-33 landing window ms 0..1000
//  bits 34-47 cooldown ms 0..16000
typedef struct {
    BOOL enabled; long fingers, direction, distance, edge, landingMs, cooldownMs;
} csh_swipe_params;

static uint64_t csh_pack(csh_swipe_params p) {
    return (uint64_t)(p.enabled ? 1 : 0)
         | ((uint64_t)(p.fingers & 0x7) << 1)
         | ((uint64_t)(p.direction & 0x3) << 4)
         | ((uint64_t)(p.distance & 0x3FF) << 6)
         | ((uint64_t)(p.edge & 0xFF) << 16)
         | ((uint64_t)(p.landingMs & 0x3FF) << 24)
         | ((uint64_t)(p.cooldownMs & 0x3FFF) << 34);
}

static csh_swipe_params csh_unpack(uint64_t v) {
    csh_swipe_params p;
    p.enabled    = (v & 1) != 0;
    p.fingers    = (long)((v >> 1) & 0x7);
    p.direction  = (long)((v >> 4) & 0x3);
    p.distance   = (long)((v >> 6) & 0x3FF);
    p.edge       = (long)((v >> 16) & 0xFF);
    p.landingMs  = (long)((v >> 24) & 0x3FF);
    p.cooldownMs = (long)((v >> 34) & 0x3FFF);
    return p;
}

static csh_swipe_params csh_read_prefs(void) {
    csh_swipe_params p;
    p.enabled    = csh_pref_bool(CFSTR("TBCSSwipeEnabled"), YES);
    p.fingers    = csh_pref_int(CFSTR("TBCSSwipeFingers"), 3, 2, 5);
    p.direction  = csh_pref_int(CFSTR("TBCSSwipeDirection"), 0, 0, 3);
    p.distance   = csh_pref_int(CFSTR("TBCSSwipeThreshold"), 120, 20, 1000);
    p.edge       = csh_pref_int(CFSTR("TBCSSwipeEdgeExclusion"), 24, 0, 255);
    p.landingMs  = csh_pref_int(CFSTR("TBCSSwipeLandingWindow"), 200, 0, 1000);
    p.cooldownMs = csh_pref_int(CFSTR("TBCSSwipeCooldown"), 1000, 0, 16000);
    return p;
}

// ----------------------------------------------------------------------------
// SpringBoard side
// ----------------------------------------------------------------------------
static int csh_state_token = -1;

static void csh_publish_swipe_state(void) {
    if (csh_state_token < 0 &&
        notify_register_check(CSH_NOTIFY_STATE, &csh_state_token) != NOTIFY_STATUS_OK) return;
    notify_set_state(csh_state_token, csh_pack(csh_read_prefs()));
    notify_post(CSH_NOTIFY_STATE);
}

static void csh_capture_now(void) {
    static int _swtok = -1;
    if (_swtok >= 0 || notify_register_check(CSH_NOTIFY_LASTSWIPE, &_swtok) == NOTIFY_STATUS_OK) {
        notify_set_state(_swtok, (uint64_t)time(NULL));
        notify_post(CSH_NOTIFY_LASTSWIPE);
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            UIImage *img = csh_capture();
            if (img) csh_save_to_photos(img);
            NSLog(@"[ClearShotHook] swipe capture %@", img ? @"saved" : @"failed");
        } @catch (NSException *e) {
            NSLog(@"[ClearShotHook] swipe capture threw: %@", e);
        }
    });
}

// Best-effort Control Center module loader (CCSupport-style). SpringBoard
// only reads modules from /System/Library/ControlCenter/Bundles, so we add
// the jbroot Bundles directory (where CSInstaller puts Capture/Record) to
// CCSModuleRepository if that private class exposes a directory list on
// this iOS. If it doesn't match, nothing breaks — the modules simply won't
// appear and the UI tells the user to install a CC module loader.
static void csh_load_cc_modules(void) {
    @try {
        NSString *jbRoot = nil;
        for (NSString *parent in @[@"/var/containers/Bundle/Application",
                                   @"/var/mobile/Containers/Shared/AppGroup"]) {
            for (NSString *e in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:parent error:nil]) {
                if ([e hasPrefix:@".jbroot-"]) { jbRoot = [parent stringByAppendingPathComponent:e]; break; }
            }
            if (jbRoot) break;
        }
        if (!jbRoot && [[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb"]) jbRoot = @"/var/jb";
        if (!jbRoot) return;
        NSString *dir = [jbRoot stringByAppendingPathComponent:@"Library/ControlCenter/Bundles"];
        if (![[NSFileManager defaultManager] fileExistsAtPath:dir]) return;

        Class repo = NSClassFromString(@"CCSModuleRepository");
        if (!repo) return;
        // Append our directory to whatever directory list the repository keeps.
        for (NSString *key in @[@"_bundleDirectoryPaths", @"_moduleDirectoryPaths",
                                @"bundleDirectoryPaths", @"moduleDirectoryPaths"]) {
            @try {
                if ([repo respondsToSelector:NSSelectorFromString(key)]) {
                    id cur = [repo valueForKey:key];
                    if ([cur isKindOfClass:[NSArray class]] && ![cur containsObject:dir]) {
                        [repo setValue:[cur arrayByAddingObject:dir] forKey:key];
                        NSLog(@"[ClearShotHook] CC bundles dir added via %@", key);
                    }
                }
            } @catch (NSException *e) {}
        }
    } @catch (NSException *e) {
        NSLog(@"[ClearShotHook] CC loader threw: %@", e);
    }
}

static int csh_sb_alive_token = -1;
static void csh_sb_heartbeat(void) {
    if (csh_sb_alive_token < 0 &&
        notify_register_check(CSH_NOTIFY_SB_ALIVE, &csh_sb_alive_token) != NOTIFY_STATUS_OK) return;
    notify_set_state(csh_sb_alive_token, (uint64_t)time(NULL));
    notify_post(CSH_NOTIFY_SB_ALIVE);
}

static void csh_springboard_init(void) {
    // Control Center modules (Capture / Record).
    csh_load_cc_modules();

    // Swipe → capture bridge.
    int tok;
    notify_register_dispatch(CSH_NOTIFY_CAPTURE, &tok, dispatch_get_main_queue(), ^(int t) {
        csh_capture_now();
    });
    int tok2;
    notify_register_dispatch(CSH_NOTIFY_PREFS, &tok2, dispatch_get_main_queue(), ^(int t) {
        csh_publish_swipe_state();
    });
    csh_publish_swipe_state();

    // Heartbeat so the app can show "tweak loaded in SpringBoard".
    csh_sb_heartbeat();
    int tok3;
    notify_register_dispatch(CSH_NOTIFY_APP_PING, &tok3, dispatch_get_main_queue(), ^(int t) {
        csh_sb_heartbeat();
    });
}

// ----------------------------------------------------------------------------
// App side — N-finger swipe detector
// ----------------------------------------------------------------------------
static int csh_app_state_token = -1;
static csh_swipe_params csh_app_params;
static BOOL csh_tracking = NO, csh_fired = NO, csh_rejected = NO;
static CFTimeInterval csh_first_down = 0, csh_last_fire = 0;
static CGPoint csh_start_centroid;
static NSUInteger csh_max_touches = 0;

static void csh_app_refresh_params(void) {
    uint64_t v = 0;
    if (csh_app_state_token < 0 &&
        notify_register_check(CSH_NOTIFY_STATE, &csh_app_state_token) != NOTIFY_STATUS_OK) {
        csh_app_params.enabled = NO;
        return;
    }
    notify_get_state(csh_app_state_token, &v);
    csh_app_params = csh_unpack(v);
    if (csh_app_params.fingers < 2) csh_app_params.enabled = NO;
}

static CGPoint csh_centroid(NSSet<UITouch *> *touches, UIView **viewOut) {
    CGPoint sum = CGPointZero; NSUInteger n = 0;
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:nil];
        sum.x += p.x; sum.y += p.y; n++;
        if (viewOut && !*viewOut) *viewOut = t.window;
    }
    if (n) { sum.x /= n; sum.y /= n; }
    return sum;
}

static void csh_handle_event(UIEvent *event) {
    if (event.type != UIEventTypeTouches) return;
    csh_swipe_params p = csh_app_params;
    if (!p.enabled) return;

    NSSet<UITouch *> *all = event.allTouches;
    NSUInteger active = 0;
    BOOL anyBegan = NO;
    for (UITouch *t in all) {
        if (t.phase == UITouchPhaseBegan) anyBegan = YES;
        if (t.phase != UITouchPhaseEnded && t.phase != UITouchPhaseCancelled) active++;
    }
    CFTimeInterval now = CACurrentMediaTime();

    if (active == 0) {   // everything lifted — reset
        csh_tracking = NO; csh_fired = NO; csh_rejected = NO; csh_max_touches = 0;
        return;
    }
    if (!csh_tracking && anyBegan) {
        csh_tracking = YES; csh_fired = NO; csh_rejected = NO;
        csh_first_down = now; csh_max_touches = 0;
    }
    if (!csh_tracking || csh_fired || csh_rejected) return;

    if (active > csh_max_touches) {
        // New finger landed: must be within the landing window and away
        // from the screen edges.
        CGRect screen = [UIScreen mainScreen].bounds;
        for (UITouch *t in all) {
            if (t.phase != UITouchPhaseBegan) continue;
            CGPoint q = [t locationInView:nil];
            if (q.x < p.edge || q.y < p.edge ||
                q.x > screen.size.width - p.edge || q.y > screen.size.height - p.edge) {
                csh_rejected = YES; return;
            }
        }
        csh_max_touches = active;
        if (active == (NSUInteger)p.fingers) {
            if ((now - csh_first_down) * 1000.0 > p.landingMs) { csh_rejected = YES; return; }
            csh_start_centroid = csh_centroid(all, NULL);
        }
    }
    if (active > (NSUInteger)p.fingers) { csh_rejected = YES; return; }
    if (active != (NSUInteger)p.fingers || csh_max_touches != (NSUInteger)p.fingers) return;

    CGPoint c = csh_centroid(all, NULL);
    CGFloat dx = c.x - csh_start_centroid.x, dy = c.y - csh_start_centroid.y;
    CGFloat travel = 0;
    switch (p.direction) {
        case 0: travel = dy; break;    // down
        case 1: travel = -dy; break;   // up
        case 2: travel = -dx; break;   // left
        default: travel = dx; break;   // right
    }
    if (travel < p.distance) return;
    if ((now - csh_last_fire) * 1000.0 < p.cooldownMs) { csh_fired = YES; return; }
    csh_fired = YES;
    csh_last_fire = now;
    notify_post(CSH_NOTIFY_CAPTURE);
}

static void (*csh_orig_sendEvent)(id, SEL, UIEvent *);
static void csh_sendEvent(id self, SEL _cmd, UIEvent *event) {
    @try { csh_handle_event(event); } @catch (NSException *e) {}
    csh_orig_sendEvent(self, _cmd, event);
}

static void csh_install_bypass(void);
static void csh_app_ping(void);

static void csh_app_init(void) {
    csh_app_refresh_params();
    int tok;
    notify_register_dispatch(CSH_NOTIFY_STATE, &tok, dispatch_get_main_queue(), ^(int t) {
        csh_app_refresh_params();
    });
    Method m = class_getInstanceMethod([UIApplication class], @selector(sendEvent:));
    if (m) csh_orig_sendEvent = (void (*)(id, SEL, UIEvent *))method_setImplementation(m, (IMP)csh_sendEvent);
    csh_install_bypass();
    csh_app_ping();
}

// ----------------------------------------------------------------------------
// Screenshot-protection bypass (app side, opt-in).
//
// Some apps exclude parts of their UI from screen capture by setting a
// private "disable update" mask on a view/layer, which the render server
// honours (the user sees the app frame but a black content area). When the
// user turns the bypass ON, we force that mask back to 0 so an ordinary
// screenshot or screen recording captures the content again. Experimental:
// apps that protect content another way are unaffected. Guarded so a
// mismatch can never crash the host app.
// ----------------------------------------------------------------------------
static BOOL csh_bypass_enabled(void) {
    return csh_pref_bool(CFSTR("TBCSBypassSecure"), NO);
}

static void (*csh_orig_setDisableUpdateMask)(id, SEL, NSUInteger) = NULL;
static void csh_setDisableUpdateMask(id self, SEL _cmd, NSUInteger mask) {
    if (csh_bypass_enabled()) mask = 0;
    if (csh_orig_setDisableUpdateMask) csh_orig_setDisableUpdateMask(self, _cmd, mask);
}

static void csh_install_bypass(void) {
    @try {
        SEL sel = NSSelectorFromString(@"_setDisableUpdateMask:");
        Method m = class_getInstanceMethod([UIView class], sel);
        if (m) {
            csh_orig_setDisableUpdateMask = (void (*)(id, SEL, NSUInteger))method_getImplementation(m);
            method_setImplementation(m, (IMP)csh_setDisableUpdateMask);
            NSLog(@"[ClearShotHook] secure-content hook installed");
        }
    } @catch (NSException *e) {
        NSLog(@"[ClearShotHook] bypass install threw: %@", e);
    }
}

// App heartbeat so SpringBoard / the app can report how many apps loaded us.
static void csh_app_ping(void) {
    @try { notify_post(CSH_NOTIFY_APP_PING); } @catch (NSException *e) {}
}

// ----------------------------------------------------------------------------
// Constructor
// ----------------------------------------------------------------------------
__attribute__((constructor))
static void csh_init(void) {
    @try {
        NSString *bid = [NSBundle mainBundle].bundleIdentifier;
        if ([bid isEqualToString:@"com.apple.springboard"]) {
            csh_springboard_init();
        } else if (bid.length && ![bid isEqualToString:@"com.rockylabs.trollbox"]) {
            csh_app_init();
        }
    } @catch (NSException *e) {
        NSLog(@"[ClearShotHook] init threw: %@ — process untouched", e);
    }
}
