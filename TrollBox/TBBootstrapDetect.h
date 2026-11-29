#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 2.0.7 — roothide Bootstrap detection helper. Several features in the
// app need SpringBoard dylib injection (ClearShot's 3-finger-swipe
// screenshot and video capture, SpringBoard Tweaks' Clear All). On a
// stock 15.8.8 install SpringBoard can't be hooked — the sealed system
// volume blocks writes to /System/Library/LaunchDaemons/, the only
// mechanism we have is TrollFools, and TrollFools itself says in its
// README "except Apple apps". The user confirmed Cowabunga's SpringBoard
// hook is MacDirtyCow-based and patched on 15.8+.
//
// The one escape hatch that works on 15.8.8 is roothide Bootstrap, a
// TrollStore-based semi-jailbreak that stages a jbroot at /var/jb and
// exposes basebin + bootstrapd for SpringBoard-hook injection without
// MacDirtyCow. We don't integrate with it directly — the user installs
// Bootstrap separately if they want — but we DETECT it so features that
// need SpringBoard injection are greyed out with the message
// "requires Bootstrap" instead of silently failing.
//
// Detection is purely presence-of-file:
//   - /var/jb/basebin/bootstrapd : the daemon itself
//   - /var/jb/usr/bin/killall   : a Bootstrap-installed userland utility
//   - /var/jb                    : the jbroot directory
//
// Any one of these being present is a positive. Missing all three means
// Bootstrap isn't installed. This is a snapshot at call time — if the
// user installs or removes Bootstrap mid-session the feature state
// won't live-update; recall -[isInstalled] again.
@interface TBBootstrapDetect : NSObject

// YES if ANY Bootstrap-class install is detected (Dopamine-roothide,
// Bootstrap, palera1n, …).
+ (BOOL)isInstalled;

// Named variant when we can identify it (Dopamine-roothide, Bootstrap,
// palera1n, Unknown jbroot) — nil when nothing is detected.
+ (NSString *)installedVariant;

// A short description of the detection state — for inclusion in the
// diagnostic report. Lists each probed path with ✅ / ❌.
+ (NSString *)detectionReport;

// Localized message shown in the UI (as a cell subtitle, an alert body,
// or a footer) when a Bootstrap-only feature is tapped on a device
// without Bootstrap installed.
+ (NSString *)requirementMessage;

@end

NS_ASSUME_NONNULL_END
