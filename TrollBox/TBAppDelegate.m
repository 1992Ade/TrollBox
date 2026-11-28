#import "TBAppDelegate.h"
#import "TBHomeViewController.h"
#import "TBURLHandler.h"

@implementation TBAppDelegate

- (BOOL)application:(UIApplication *)application
    didFinishLaunchingWithOptions:(NSDictionary *)options {
    self.window = [[UIWindow alloc] initWithFrame:[[UIScreen mainScreen] bounds]];
    TBHomeViewController *home = [[TBHomeViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:home];
    self.window.rootViewController = nav;
    [self.window makeKeyAndVisible];

    // 2.0.7 — Back Tap bridge. iOS boots us via a URL when the user has
    // bound Back Tap double / triple to our scheme in Settings. We handle
    // the URL as early as possible so the display buffer CARenderServer
    // reads still carries the frame from the app the user was JUST in,
    // before our launch screen fully takes over. In practice that gives
    // us the FLAG_SECURE content behind the system capture block.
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
    return YES;
}

// Scheme handler for when the app is already running. Back Tap can also
// invoke us while we're foregrounded (user already had TrollBox open);
// in that case iOS routes through here rather than didFinishLaunching.
- (BOOL)application:(UIApplication *)application
            openURL:(NSURL *)url
            options:(NSDictionary<UIApplicationOpenURLOptionsKey, id> *)options {
    return [TBURLHandler handleURL:url earlyLaunch:NO];
}

@end
