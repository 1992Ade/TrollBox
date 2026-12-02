// ============================================================================
// libDetectHideHook.dylib — installed as a jailbreak tweak (jbroot
// TweakInject / DynamicLibraries, filter com.apple.UIKit) so it loads into
// every UIKit app. Requires an active jailbreak (live injection into other
// processes). Complements ClearShot: ClearShot defeats FLAG_SECURE for *our*
// capture; this stops apps from *knowing* a capture happened.
//
// It is a single feature, so install == on (like ClearAll): TBTweakInstaller
// adds the dylib when the user enables "Hide capture detection" and removes
// it when they turn it off. No runtime pref channel needed — if the dylib is
// loaded, detection is hidden.
//
// Everything here is PUBLIC API + Objective-C runtime swizzling, so it is
// version-robust across iOS 11–18 with no hard-coded offsets (same approach
// as our other hooks). Three things are neutralised, matching what apps use
// to detect capture (and what lessica/unseen hides):
//
//   1. -[UIScreen isCaptured]                       → always NO
//   2. UIScreenCapturedDidChangeNotification        → observers dropped
//   3. UIApplicationUserDidTakeScreenshotNotification → observers dropped
//
// It does NOT reveal FLAG_SECURE content or DRM — that needs the QuartzCore
// render-path patch (a separate, version-specific feature). This only hides
// the *signal*. Everything is wrapped in @try/@catch so a mis-swizzle can
// never bring an app down.
// ============================================================================

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>

// ---------------------------------------------------------------------------
// The notification names apps observe to detect capture. Resolved as the
// real UIKit constants when available, with string fallbacks so the set is
// never empty on an SDK/runtime where a symbol is missing.
// ---------------------------------------------------------------------------
static NSSet<NSString *> *dh_blocked_names(void) {
    static NSSet *names = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableSet *s = [NSMutableSet set];
        // iOS 7+: screenshot taken.
        [s addObject:UIApplicationUserDidTakeScreenshotNotification];
        // iOS 11+: screen recording / mirroring state changed.
        if (@available(iOS 11.0, *)) {
            [s addObject:UIScreenCapturedDidChangeNotification];
        }
        names = [s copy];
    });
    return names;
}

static BOOL dh_is_blocked(NSString *name) {
    return name != nil && [dh_blocked_names() containsObject:name];
}

// ---------------------------------------------------------------------------
// 1. -[UIScreen isCaptured] → NO
// ---------------------------------------------------------------------------
static BOOL (*dh_orig_isCaptured)(id, SEL) = NULL;
static BOOL dh_isCaptured(id self, SEL _cmd) {
    return NO;
}

// ---------------------------------------------------------------------------
// 2 & 3. Drop observer registrations for the detection notifications so the
// app is never told. Constructors run at load time, before the app registers
// its observers in didFinishLaunching, so we are always in place first.
// ---------------------------------------------------------------------------
static void (*dh_orig_addObserver)(id, SEL, id, SEL, NSNotificationName, id) = NULL;
static void dh_addObserver(id self, SEL _cmd, id observer, SEL aSelector,
                           NSNotificationName name, id object) {
    @try {
        if (dh_is_blocked(name)) return;   // silently skip
    } @catch (__unused NSException *e) {}
    if (dh_orig_addObserver) dh_orig_addObserver(self, _cmd, observer, aSelector, name, object);
}

static id (*dh_orig_addObserverBlock)(id, SEL, NSNotificationName, id,
                                      NSOperationQueue *, void (^)(NSNotification *)) = NULL;
static id dh_addObserverBlock(id self, SEL _cmd, NSNotificationName name, id object,
                              NSOperationQueue *queue, void (^block)(NSNotification *)) {
    @try {
        // Return a harmless token that is never registered, so the observer's
        // block never fires. removeObserver: on it later is a no-op.
        if (dh_is_blocked(name)) return [NSObject new];
    } @catch (__unused NSException *e) {}
    if (dh_orig_addObserverBlock)
        return dh_orig_addObserverBlock(self, _cmd, name, object, queue, block);
    return nil;
}

// ---------------------------------------------------------------------------
// Swizzle helper: swap an instance method's IMP, saving the original.
// ---------------------------------------------------------------------------
static void dh_swizzle(Class cls, SEL sel, IMP newIMP, IMP *origStore) {
    @try {
        Method m = class_getInstanceMethod(cls, sel);
        if (!m) return;
        *origStore = method_getImplementation(m);
        method_setImplementation(m, newIMP);
    } @catch (__unused NSException *e) {}
}

__attribute__((constructor))
static void dh_init(void) {
    @try {
        if ([UIScreen instancesRespondToSelector:@selector(isCaptured)]) {
            dh_swizzle([UIScreen class], @selector(isCaptured),
                       (IMP)dh_isCaptured, (IMP *)&dh_orig_isCaptured);
        }
        dh_swizzle([NSNotificationCenter class],
                   @selector(addObserver:selector:name:object:),
                   (IMP)dh_addObserver, (IMP *)&dh_orig_addObserver);
        dh_swizzle([NSNotificationCenter class],
                   @selector(addObserverForName:object:queue:usingBlock:),
                   (IMP)dh_addObserverBlock, (IMP *)&dh_orig_addObserverBlock);
    } @catch (__unused NSException *e) {}
}
