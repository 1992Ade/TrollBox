#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Jailbreak detection helper (class name kept from 2.0.7 for call-site
// stability; user-facing wording is "jailbreak", not "Bootstrap").
//
// A few features (ClearShot, SpringBoard Tweaks' Clear All hook) need
// SpringBoard injection, which only a jailbreak provides. TrollBox
// does not ship or install one — users pick their own jailbreak
// (Dopamine-roothide is the one we cite as the recommended TrollStore-
// compatible option). We only DETECT it, at two levels:
//
//   Installed — a jbroot exists on disk:
//     • roothide (Dopamine-roothide, roothide Bootstrap): a random
//       directory /var/containers/Bundle/Application/.jbroot-<16 hex>
//       (secondary copy under /var/mobile/Containers/Shared/AppGroup/).
//       roothide never creates /var/jb — that's the whole point of it.
//     • rootless (Dopamine, palera1n rootless, …): /var/jb.
//
//   Active — the jailbreak is actually running this boot (after a
//   reboot it is installed but inactive until re-jailbroken):
//     • a jailbreak daemon is running (jailbreakd, hookd, bootstrapd), or
//     • the jailbreak's systemhook dylib is loaded into our own process.
//
// Snapshot at call time; call again after the user (re)jailbreaks.
@interface TBBootstrapDetect : NSObject

// YES if a jbroot is present on disk (installed, maybe not active).
+ (BOOL)isInstalled;

// YES if the jailbreak is running right now. This is what features gate on.
+ (BOOL)isActive;

// Path of the detected jbroot, nil when none.
+ (nullable NSString *)jbrootPath;

// Absolute path of a userland tool shipped by the jailbreak
// (<jbroot>/usr/bin/<name> or <jbroot>/bin/<name>); falls back to
// /bin/<name>. Stock iOS has no cp/rm/mkdir.
+ (NSString *)jbTool:(NSString *)name;

// "roothide" / "rootless" when installed, nil otherwise.
+ (nullable NSString *)installedVariant;

// One-line status for banners: "Active (roothide)", "Installed but not
// active — re-jailbreak", "Not detected".
+ (NSString *)statusLine;

// Multi-line report for the diagnostic bundle.
+ (NSString *)detectionReport;

// Message shown under greyed-out jailbreak-only features.
+ (NSString *)requirementMessage;

@end

NS_ASSUME_NONNULL_END
