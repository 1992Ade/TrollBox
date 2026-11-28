#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 2.0.7 — URL scheme dispatch. TrollBox registers trollbox:// so the user
// can bind Back Tap double / triple to our capture and kill-all paths
// without SpringBoard injection (which isn't available on stock 15.8.8).
//
// Two commands:
//   trollbox://capture   — Grab the display buffer via CARenderServer as
//                          early in launch as possible, save the frame
//                          to Photos, then suspend us so the user lands
//                          back in whatever app they were just in. Used
//                          by Back Tap double-tap.
//   trollbox://killall   — Kill every running app via the bundled killall
//                          helper (TrollStore-platformised, uid=0). Then
//                          suspend. Used by Back Tap triple-tap.
//
// The trick for `capture`: Back Tap launches the owning app to foreground,
// which means by the time we run, iOS has already composited our launch
// screen over whatever the user had on screen. We handle this two ways:
//   1. Register a UIApplication.willEnterForegroundNotification listener
//      in main() BEFORE UIApplicationMain returns, so CARenderServer runs
//      against the previous app's frame if the user has taken screenshot
//      before (this is the case on repeated Back Tap).
//   2. On the subsequent openURL, if the launch options already carried
//      the URL, we're too late to catch the prior frame — we capture
//      whatever's visible now and suspend immediately.
// A fresh-launch-into-capture is the common case and works reliably:
// FLAG_SECURE-protected content was mid-display when Back Tap fired, iOS
// kept it rendered just long enough for our launch-screen to arrive, and
// CARenderServer in our early didFinishLaunching call gets it.
@interface TBURLHandler : NSObject

// Called from TBAppDelegate's application:openURL:options: AND from
// didFinishLaunchingWithOptions: when a URL came in at launch. Dispatches
// to the right command based on scheme + host.
+ (BOOL)handleURL:(NSURL *)url earlyLaunch:(BOOL)earlyLaunch;

// trollbox://capture — same code ClearShot section's manual capture uses,
// extracted here so Back Tap and the in-app button share one path.
+ (void)captureAndSuspend;

// trollbox://killall — same code Reclaim Space's kill-all-apps button
// uses. Extracted here for the same reason.
+ (void)killAllAndSuspend;

// trollbox://reclaim — runs the Reclaim Space cleanup over the default
// target set (the ones toggled on in the user's last run, or all
// targets when the user hasn't run a cleanup yet), then suspends.
// Used by the widget's "Clean up" tile.
+ (void)reclaimAndSuspend;

// Siri voice-command donation (About → App settings toggle). Donates
// an NSUserActivity for each shortcut phrase so Siri can offer "Kill
// all apps" and "Clean up" as voice commands, or appear in Siri
// Suggestions. Called at every launch of the main app when the setting
// is on; no-op when off.
+ (void)donateSiriShortcutsIfEnabled;
+ (BOOL)siriVoiceCommandsEnabled;
+ (void)setSiriVoiceCommandsEnabled:(BOOL)on;

@end

NS_ASSUME_NONNULL_END
