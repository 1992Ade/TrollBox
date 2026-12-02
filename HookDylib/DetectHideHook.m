// ============================================================================
// libDetectHideHook.dylib — installed as a jailbreak tweak (jbroot
// TweakInject / DynamicLibraries, filter com.apple.UIKit) so it loads into
// every UIKit app. Requires an active jailbreak. Complements ClearShot:
// ClearShot defeats FLAG_SECURE for *our* capture; this hides the
// screen-RECORDING state from apps.
//
// It is a single feature, so install == on (like ClearAll).
//
// SCOPE — deliberately minimal and safe. It swizzles exactly ONE public,
// read-only getter:
//
//   -[UIScreen isCaptured]  → always NO
//
// so apps that blur/hide content while the screen is being recorded or
// mirrored no longer react.
//
// It does NOT touch NSNotificationCenter. An earlier version swizzled
// -[NSNotificationCenter addObserver:…] to drop registrations for
// UIScreenCapturedDidChangeNotification / UIApplicationUserDidTakeScreenshot
// so apps wouldn't be told. That broke every UIKit app (black screen on
// launch, then crash): UIKit ITSELF registers internal observers for those
// notifications, and dropping their registration corrupts UIKit's own state.
// Hiding the screenshot *notification* safely needs a far more surgical hook
// (per-app, not a global registration filter) — out of scope here. This hook
// now limits itself to isCaptured, which cannot break UIKit internals.
//
// Everything is wrapped in @try/@catch so a mis-swizzle can never bring an
// app down. Public API + runtime swizzling, so it is version-robust across
// iOS 11–18 with no hard-coded offsets.
// ============================================================================

#import <UIKit/UIKit.h>
#import <objc/runtime.h>

static BOOL dh_isCaptured(id self, SEL _cmd) {
    return NO;
}

__attribute__((constructor))
static void dh_init(void) {
    @try {
        // NEVER touch SpringBoard or any Apple system process. The filter is
        // com.apple.UIKit, which loads this into SpringBoard too; swizzling
        // isCaptured there breaks SpringBoard's own capture pipeline and the
        // respring never completes — an endless boot loop (the user had to
        // pull the dylib with Filza to recover). Capture-detection hiding is
        // only wanted in third-party apps, so bail out of every com.apple.*
        // bundle. This also keeps us out of Settings, the App Switcher, etc.
        NSString *bid = [[NSBundle mainBundle] bundleIdentifier];
        if (!bid || [bid hasPrefix:@"com.apple."]) return;

        if (![UIScreen instancesRespondToSelector:@selector(isCaptured)]) return;
        Method m = class_getInstanceMethod([UIScreen class], @selector(isCaptured));
        if (m) method_setImplementation(m, (IMP)dh_isCaptured);
    } @catch (__unused NSException *e) {}
}
