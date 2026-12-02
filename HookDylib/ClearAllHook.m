// ============================================================================
// libClearAllHook.dylib — jailbreak tweak (filter com.apple.springboard).
//
// Hooks the main app-switcher view controller's viewDidLoad to add a
// "Clear All" button in the top-right corner. Tapping it runs the same
// sequence as TrollBox's Reclaim → Clear All (see cah_perform_clear_all).
// ============================================================================

#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <sys/sysctl.h>
#import <sys/types.h>
#import <signal.h>
#import <errno.h>
#import <dlfcn.h>
#import <unistd.h>

// ----------------------------------------------------------------------------
// Clear-all action — same sequence as TrollBox's Reclaim → Clear All:
//   1. SIGKILL every app process (bundle under /var/containers/Bundle/
//      Application or /Applications) except TrollBox and its local
//      AdBlock server (both run from TrollBox.app);
//   2. delete SpringBoard's persisted switcher list
//      (/var/mobile/Library/SpringBoard/RecentAppLayouts.pb.lzfse);
//   3. SIGKILL SpringBoard itself (we're running inside it) so it can't
//      flush its in-memory switcher list back to disk. It relaunches
//      with an empty app switcher.
// ----------------------------------------------------------------------------
static BOOL cah_is_app_path(NSString *path) {
    if ([path containsString:@"/TrollBox.app/"]) return NO;
    return [path containsString:@"/var/containers/Bundle/Application/"]
        || [path hasPrefix:@"/Applications/"];
}

static NSArray<NSDictionary *> *cah_list_app_processes(void) {
    int mib[3] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL };
    size_t length = 0;
    if (sysctl(mib, 3, NULL, &length, NULL, 0) < 0) return @[];
    length += length / 4;
    struct kinfo_proc *info = malloc(length);
    if (!info) return @[];
    if (sysctl(mib, 3, info, &length, NULL, 0) < 0) { free(info); return @[]; }
    int count = (int)(length / sizeof(struct kinfo_proc));
    int argMax = 0; size_t sz = sizeof(argMax);
    if (sysctl((int[]){ CTL_KERN, KERN_ARGMAX }, 2, &argMax, &sz, NULL, 0) == -1) argMax = 4096;
    NSMutableArray *out = [NSMutableArray array];
    pid_t me = getpid();
    for (int i = 0; i < count; i++) {
        pid_t pid = info[i].kp_proc.p_pid;
        if (pid <= 1 || pid == me) continue;
        size_t s = argMax;
        char *buf = malloc(s);
        if (!buf) continue;
        NSString *path = nil;
        if (sysctl((int[]){ CTL_KERN, KERN_PROCARGS2, pid }, 3, buf, &s, NULL, 0) == 0) {
            path = [NSString stringWithCString:(buf + sizeof(int)) encoding:NSUTF8StringEncoding];
        }
        free(buf);
        if (path.length && cah_is_app_path(path)) [out addObject:@{ @"pid": @(pid), @"path": path }];
    }
    free(info);
    return out;
}

static void cah_perform_clear_all(void) {
    @try {
        for (NSDictionary *d in cah_list_app_processes()) {
            kill([d[@"pid"] intValue], SIGKILL);
        }
        unlink("/var/mobile/Library/SpringBoard/RecentAppLayouts.pb.lzfse");
        NSLog(@"[ClearAllHook] apps killed, switcher list removed — restarting SpringBoard");
        kill(getpid(), SIGKILL);
    } @catch (NSException *e) {
        NSLog(@"[ClearAllHook] clear_all threw: %@", e);
    }
}

// ----------------------------------------------------------------------------
// Insert a UIButton into the app switcher view controller we just loaded.
// ----------------------------------------------------------------------------
#define CAH_BTN_TAG 0xC1EA4A11

static void cah_inject_button(UIViewController *switcherVC) {
    @try {
        UIView *v = switcherVC.view;
        if (!v) return;
        // Idempotency — don't add a second button on a reload.
        if ([v viewWithTag:CAH_BTN_TAG]) return;

        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.tag = CAH_BTN_TAG;
        [b setTitle:@"Clear All" forState:UIControlStateNormal];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        b.backgroundColor = [[UIColor systemRedColor] colorWithAlphaComponent:0.9];
        b.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        b.layer.cornerRadius = 20;
        b.translatesAutoresizingMaskIntoConstraints = NO;
        // Hidden by default; only shown while the switcher is on screen (see
        // the viewWillAppear/Disappear hooks). Without this the button leaked
        // onto ordinary apps, not just the app switcher.
        b.hidden = YES;
        [b addTarget:nil action:@selector(csh_clearAllPressed:)
             forControlEvents:UIControlEventTouchUpInside];
        [v addSubview:b];

        // Bottom-centre.
        UILayoutGuide *g = v.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [b.centerXAnchor constraintEqualToAnchor:g.centerXAnchor],
            [b.bottomAnchor  constraintEqualToAnchor:g.bottomAnchor constant:-20],
            [b.heightAnchor  constraintEqualToConstant:40],
            [b.widthAnchor   constraintEqualToConstant:130],
        ]];
    } @catch (NSException *e) {
        NSLog(@"[ClearAllHook] inject_button threw: %@", e);
    }
}

// Show/hide the button as the switcher appears and disappears, so it never
// shows on top of a regular app.
static void cah_set_button_visible(UIViewController *switcherVC, BOOL visible) {
    @try {
        UIView *b = [switcherVC.view viewWithTag:CAH_BTN_TAG];
        if (b) {
            [switcherVC.view bringSubviewToFront:b];
            b.hidden = !visible;
        }
    } @catch (__unused NSException *e) {}
}

// Install this as an instance method on every candidate switcher class so
// a tap routes back here.
@interface NSObject (CAHClearAll)
- (void)csh_clearAllPressed:(id)sender;
@end
@implementation NSObject (CAHClearAll)
- (void)csh_clearAllPressed:(id)sender {
    cah_perform_clear_all();
}
@end

// ----------------------------------------------------------------------------
// Swizzle viewDidLoad on the switcher view controller(s). The class name
// has drifted across iOS 14/15/16: SBMainSwitcherViewController,
// SBAppSwitcherViewController, SBFluidSwitcherViewController. We try each
// and hook the first one that resolves.
// ----------------------------------------------------------------------------
// SBMainSwitcherViewController is the switcher controller whose visibility
// actually tracks the app switcher opening/closing. SBFluidSwitcherViewController
// (iOS 15) is a PERSISTENT backdrop — its view never leaves the hierarchy, so
// viewWillAppear:/Disappear: never fire for it and a button parented there
// stays visible over every app. That was the bug. We target the main switcher
// controller and drive the button off -setVisible:, its real show/hide signal.
static NSArray<NSString *> *cah_switcher_classes(void) {
    return @[
        @"SBMainSwitcherViewController",
        @"SBFluidSwitcherViewController",
        @"SBAppSwitcherController",
        @"SBAppSwitcherViewController",
    ];
}

typedef void (*viewDidLoad_t)(id self, SEL _cmd);
static viewDidLoad_t cah_orig_viewDidLoad = NULL;

static void cah_hooked_viewDidLoad(id self, SEL _cmd) {
    if (cah_orig_viewDidLoad) cah_orig_viewDidLoad(self, _cmd);
    cah_inject_button(self);   // create it hidden; -setVisible: reveals it
}

// -[SBMainSwitcherViewController setVisible:] — the authoritative app-switcher
// show/hide signal. YES as you enter the switcher, NO as you leave it.
typedef void (*setVisible_t)(id self, SEL _cmd, BOOL visible);
static setVisible_t cah_orig_setVisible = NULL;

static void cah_hooked_setVisible(id self, SEL _cmd, BOOL visible) {
    if (cah_orig_setVisible) cah_orig_setVisible(self, _cmd, visible);
    @try {
        cah_inject_button(self);              // ensure it exists
        cah_set_button_visible(self, visible);
    } @catch (__unused NSException *e) {}
}

// Fallback for versions where -setVisible: isn't present: the VC lifecycle.
typedef void (*viewAppear_t)(id self, SEL _cmd, BOOL animated);
static viewAppear_t cah_orig_willAppear = NULL;
static viewAppear_t cah_orig_willDisappear = NULL;

static void cah_hooked_willAppear(id self, SEL _cmd, BOOL animated) {
    if (cah_orig_willAppear) cah_orig_willAppear(self, _cmd, animated);
    cah_inject_button(self);
    cah_set_button_visible(self, YES);
}
static void cah_hooked_willDisappear(id self, SEL _cmd, BOOL animated) {
    if (cah_orig_willDisappear) cah_orig_willDisappear(self, _cmd, animated);
    cah_set_button_visible(self, NO);
}

__attribute__((constructor))
static void cah_init(void) {
    @try {
        for (NSString *name in cah_switcher_classes()) {
            Class c = NSClassFromString(name);
            if (!c) continue;
            Method m = class_getInstanceMethod(c, @selector(viewDidLoad));
            if (!m) continue;
            cah_orig_viewDidLoad = (viewDidLoad_t)method_getImplementation(m);
            method_setImplementation(m, (IMP)cah_hooked_viewDidLoad);

            // Primary: the real visibility setter, so the button only shows
            // while the app switcher is up and never leaks onto running apps.
            BOOL boundVisibility = NO;
            Method sv = class_getInstanceMethod(c, @selector(setVisible:));
            if (sv) {
                cah_orig_setVisible = (setVisible_t)method_getImplementation(sv);
                method_setImplementation(sv, (IMP)cah_hooked_setVisible);
                boundVisibility = YES;
            }

            // Fallback: VC appearance lifecycle (only meaningful on classes
            // whose view is actually presented/dismissed per switcher open).
            Method wa = class_getInstanceMethod(c, @selector(viewWillAppear:));
            if (wa) {
                cah_orig_willAppear = (viewAppear_t)method_getImplementation(wa);
                method_setImplementation(wa, (IMP)cah_hooked_willAppear);
            }
            Method wd = class_getInstanceMethod(c, @selector(viewWillDisappear:));
            if (wd) {
                cah_orig_willDisappear = (viewAppear_t)method_getImplementation(wd);
                method_setImplementation(wd, (IMP)cah_hooked_willDisappear);
            }
            NSLog(@"[ClearAllHook] hooked %@ (setVisible:=%d)", name, boundVisibility);
            return;
        }
        NSLog(@"[ClearAllHook] no switcher candidate matched");
    } @catch (NSException *e) {
        NSLog(@"[ClearAllHook] init threw: %@ — SpringBoard untouched", e);
    }
}
