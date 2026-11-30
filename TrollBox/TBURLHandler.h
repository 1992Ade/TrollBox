#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// URL scheme dispatch (trollbox://), used by the Home Screen widget and
// Siri voice commands:
//   trollbox://killall  — Clear All (kill apps, empty the app switcher,
//                         restart SpringBoard)
//   trollbox://reclaim  — Reclaim Space cleanup, then suspend
// (trollbox://capture was removed in 2.1.0 — ClearShot is jailbreak-only.)
@interface TBURLHandler : NSObject

// Called from TBAppDelegate's application:openURL:options: AND from
// didFinishLaunchingWithOptions: when a URL came in at launch. Dispatches
// to the right command based on scheme + host.
+ (BOOL)handleURL:(NSURL *)url earlyLaunch:(BOOL)earlyLaunch;

// trollbox://killall — Clear All: kills every app except TrollBox,
// empties the app switcher and restarts SpringBoard. Shared by the
// widget, Siri and Reclaim Space's Clear All button.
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
