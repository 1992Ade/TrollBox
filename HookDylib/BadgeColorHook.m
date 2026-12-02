// ============================================================================
// libBadgeColorHook.dylib — jailbreak tweak (filter com.apple.springboard).
//
// Recolours the NUMBER drawn inside every app badge. The badge background
// colour is handled app-side by Badge Color's .cpbitmap replacement (no
// jailbreak needed); the digit colour, however, is drawn live by
// SpringBoard, so recolouring it needs a hook that runs inside SpringBoard.
//
// TrollBox (Badge Color → Apply) writes the chosen colour as a hex string
// to the shared preferences domain com.rockylabs.trollbox under the key
// TBBadgeNumberColor and posts com.rockylabs.trollbox.badge.prefs. This
// tweak reads that key and tints the badge label(s) accordingly; an empty
// / missing value means "leave the system colour alone".
// ============================================================================

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <notify.h>

#define BCH_PREFS_DOMAIN  CFSTR("com.rockylabs.trollbox")
#define BCH_PREFS_KEY     CFSTR("TBBadgeNumberColor")
#define BCH_NOTIFY_PREFS  "com.rockylabs.trollbox.badge.prefs"

// ----------------------------------------------------------------------------
// Cached colour, refreshed on the prefs notification (and once at load).
// ----------------------------------------------------------------------------
static UIColor *bch_color = nil;   // nil = don't override

static UIColor *bch_hex_to_color(NSString *hex) {
    if (![hex isKindOfClass:[NSString class]]) return nil;
    if (![hex hasPrefix:@"#"] || hex.length != 7) return nil;
    unsigned int rgb = 0;
    if (![[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&rgb]) return nil;
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8)  & 0xFF) / 255.0
                            blue:(rgb         & 0xFF) / 255.0
                           alpha:1.0];
}

static void bch_reload_pref(void) {
    CFPreferencesAppSynchronize(BCH_PREFS_DOMAIN);
    CFPropertyListRef v = CFPreferencesCopyAppValue(BCH_PREFS_KEY, BCH_PREFS_DOMAIN);
    UIColor *c = nil;
    if (v && CFGetTypeID(v) == CFStringGetTypeID()) {
        c = bch_hex_to_color((__bridge NSString *)v);
    }
    if (v) CFRelease(v);
    bch_color = c;
}

// ----------------------------------------------------------------------------
// Walk a badge view's subtree and tint every UILabel we find. SBIconBadgeView
// draws the count in a UILabel (sometimes nested); tinting all of them is
// robust across the iOS 14/15/16 layout drift without us having to know the
// exact private subview name.
// ----------------------------------------------------------------------------
static void bch_tint_labels(UIView *view, UIColor *color) {
    if (!view) return;
    if ([view isKindOfClass:[UILabel class]]) {
        ((UILabel *)view).textColor = color;
    }
    for (UIView *sub in view.subviews) bch_tint_labels(sub, color);
}

// ----------------------------------------------------------------------------
// Swizzle -[SBIconBadgeView layoutSubviews]: after SpringBoard lays the badge
// out (and sets its own colour), we re-tint the digit to the chosen colour.
// ----------------------------------------------------------------------------
// Tint `view` now and again on the next runloop. SpringBoard frequently sets
// the badge digit's own colour AFTER layoutSubviews returns (iOS 15/16), so a
// single synchronous pass gets overwritten; the deferred pass lands last.
static void bch_tint_now_and_deferred(UIView *view, UIColor *color) {
    if (!view || !color) return;
    bch_tint_labels(view, color);
    __weak UIView *weakView = view;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *v = weakView;
        if (v) bch_tint_labels(v, color);
    });
}

typedef void (*layoutSubviews_t)(id self, SEL _cmd);
static layoutSubviews_t bch_orig_layoutSubviews = NULL;

static void bch_hooked_layoutSubviews(id self, SEL _cmd) {
    if (bch_orig_layoutSubviews) bch_orig_layoutSubviews(self, _cmd);
    @try {
        if (bch_color && [self isKindOfClass:[UIView class]]) {
            bch_tint_now_and_deferred((UIView *)self, bch_color);
        }
    } @catch (NSException *e) {
        NSLog(@"[BadgeColorHook] tint threw: %@", e);
    }
}

typedef void (*didMoveToWindow_t)(id self, SEL _cmd);
static didMoveToWindow_t bch_orig_didMoveToWindow = NULL;

static void bch_hooked_didMoveToWindow(id self, SEL _cmd) {
    if (bch_orig_didMoveToWindow) bch_orig_didMoveToWindow(self, _cmd);
    @try {
        if (bch_color && [self isKindOfClass:[UIView class]]) {
            bch_tint_now_and_deferred((UIView *)self, bch_color);
        }
    } @catch (NSException *e) {
        NSLog(@"[BadgeColorHook] didMoveToWindow tint threw: %@", e);
    }
}

// Recursively find every SBIconBadgeView under `view` and re-tint it.
static void bch_walk_and_retint(UIView *view, Class badgeC, UIColor *color) {
    if (!view) return;
    if ([view isKindOfClass:badgeC]) bch_tint_now_and_deferred(view, color);
    for (UIView *sub in view.subviews) bch_walk_and_retint(sub, badgeC, color);
}

// Re-tint every badge currently on screen (used when the colour changes so it
// takes effect without a respring).
static void bch_retint_all_visible(void) {
    if (!bch_color) return;
    Class badgeC = NSClassFromString(@"SBIconBadgeView");
    if (!badgeC) return;
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        bch_walk_and_retint(w, badgeC, bch_color);
    }
}

__attribute__((constructor))
static void bch_init(void) {
    @try {
        bch_reload_pref();

        int tok = -1;
        notify_register_dispatch(BCH_NOTIFY_PREFS, &tok,
                                 dispatch_get_main_queue(), ^(int t) {
            bch_reload_pref();
            // Nudge a relayout so the new colour takes effect without a respring.
            [[NSNotificationCenter defaultCenter]
                postNotificationName:@"SBApplicationBadgeChangedNotification" object:nil];
            bch_retint_all_visible();
        });

        Class c = NSClassFromString(@"SBIconBadgeView");
        if (!c) { NSLog(@"[BadgeColorHook] SBIconBadgeView not found"); return; }

        Method m = class_getInstanceMethod(c, @selector(layoutSubviews));
        if (m) {
            bch_orig_layoutSubviews = (layoutSubviews_t)method_getImplementation(m);
            method_setImplementation(m, (IMP)bch_hooked_layoutSubviews);
            NSLog(@"[BadgeColorHook] hooked -[SBIconBadgeView layoutSubviews]");
        } else {
            NSLog(@"[BadgeColorHook] layoutSubviews not found");
        }

        Method m2 = class_getInstanceMethod(c, @selector(didMoveToWindow));
        if (m2) {
            bch_orig_didMoveToWindow = (didMoveToWindow_t)method_getImplementation(m2);
            method_setImplementation(m2, (IMP)bch_hooked_didMoveToWindow);
            NSLog(@"[BadgeColorHook] hooked -[SBIconBadgeView didMoveToWindow]");
        }
    } @catch (NSException *e) {
        NSLog(@"[BadgeColorHook] init threw: %@ — SpringBoard untouched", e);
    }
}
