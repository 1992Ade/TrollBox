#import "TBAppDelegate.h"
#import "TBHomeViewController.h"
#import "TBURLHandler.h"
#import "TBPACServer.h"
#import "TBTheme.h"
#import "TBL10n.h"
#import "TBAboutViewController.h"
#import "RSMainViewController.h"
#import "TFInjector.h"

@implementation TBAppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    TBHomeViewController *home = [[TBHomeViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:home];
    self.window.rootViewController = nav;
    [self applyThemeToWindow];
    [self.window makeKeyAndVisible];

    // 2.1.0 — theme / language changes rebuild the whole UI so every
    // screen (and the navigation bar) picks them up, then return to
    // About → App settings where the change was made.
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(rebuildUI)
                                                 name:TBThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(rebuildUI)
                                                 name:TBL10nDidChangeNotification object:nil];

    // Widget / Siri commands (trollbox://killall, trollbox://reclaim).
    NSURL *launchURL = options[UIApplicationLaunchOptionsURLKey];
    if (launchURL) {
        [TBURLHandler handleURL:launchURL earlyLaunch:YES];
    }

    // 2.0.7 — Siri donation. When the "Voice commands" toggle in
    // About → App settings is on, we donate the three shortcut
    // NSUserActivity records at every launch so Siri surfaces them
    // in Suggestions and accepts the invocation phrases. No-op when
    // the toggle is off.
    [TBURLHandler donateSiriShortcutsIfEnabled];

    // 2.1.0 — Ad Blocking local list: the server doesn't survive a
    // reboot, so (re)start it on every launch while the local source is on.
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"TBABSourceLocal"]) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [TBPACServer ensureRunning];
        });
    }

    // 2.1.0 — ResSetter: re-apply the chosen resolution after a reboot
    // (it is only ever written to /var/tmp, which iOS wipes at boot).
    [RSMainViewController reapplyResolutionAtLaunchIfNeeded];

    // Tweaks persist: an App Store update replaces a target app's bundle and
    // wipes our injection. Re-apply any that went missing, from the persisted
    // source. Off the main thread (it re-signs binaries).
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        [TFInjector reinjectAllIfNeeded];
    });
    return YES;
}

- (void)applyThemeToWindow {
    if (@available(iOS 13.0, *)) {
        TBThemeMode m = [TBTheme currentMode];
        self.window.overrideUserInterfaceStyle = (m == TBThemeLight) ? UIUserInterfaceStyleLight
                                               : (m == TBThemeDark)  ? UIUserInterfaceStyleDark
                                                                     : UIUserInterfaceStyleUnspecified;
    }
}

- (void)rebuildUI {
    dispatch_async(dispatch_get_main_queue(), ^{
        [self applyThemeToWindow];
        UINavigationController *nav = [[UINavigationController alloc]
                                        initWithRootViewController:[[TBHomeViewController alloc] init]];
        [nav pushViewController:[[TBAboutViewController alloc] init] animated:NO];
        self.window.rootViewController = nav;
    });
}

// 2.2 — Ad Blocking local list: also restart the server whenever TrollBox
// comes back to the foreground, not only on a cold launch.
- (void)applicationWillEnterForeground:(UIApplication *)application {
    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"TBABSourceLocal"]) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [TBPACServer ensureRunning];
        });
    }
}

// Scheme handler for when the app is already running (widget / Siri).
- (BOOL)application:(UIApplication *)application
            openURL:(NSURL *)url
            options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    return [TBURLHandler handleURL:url earlyLaunch:NO];
}

@end
