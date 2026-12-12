#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Ad Blocking "local" blocklist source (2.1.0).
//
// iOS only accepts http(s) for a profile's ProxyPACURL (data: and file://
// are refused at install time), so to keep the filtering 100 % on-device
// TrollBox serves the PAC itself on http://127.0.0.1:47321/<name>.pac.
//
// The server runs as a separate process — TrollBox's own executable
// relaunched with `--pac-server` (same pattern as TrollSpeed's HUD
// process) — so it keeps running when TrollBox is closed, killed by
// Clear All, or removed from the app switcher. It does NOT survive a
// reboot: TrollBox restarts it on its next launch.
//
// v2.2: the server raises itself to the critical jetsam band (it used to be
// the first thing iOS killed under memory pressure, e.g. entering LocSim),
// serves each connection concurrently, and TrollBox also restarts it every
// time the app comes back to the foreground.
extern const uint16_t kABLocalPACPort;   // 47321 — keep in sync with generate-mobileconfigs.py

@interface TBPACServer : NSObject

// Spawn the server process if it isn't answering already.
+ (BOOL)ensureRunning;
// Ask the running server to exit.
+ (void)stop;
// v2.3: on a jailbroken iPhone (iOS 15+) the same list is served by the
// trollbox-pacd LaunchDaemon (.deb embedded in AdBlock/Service, handed to
// Sileo/Zebra). launchd keeps it alive; without it, the in-app server below
// only lives while TrollBox is in the foreground.

// One /ping: 0 = nothing answers, 1 = TrollBox's temporary in-app server,
// 2 = the jailbreak service.
+ (NSInteger)serverState;
// YES when the jailbreak service (trollbox-pacd) answers /ping.
+ (BOOL)isServiceRunning;
// Path of the embedded service package (rootless or roothide flavour).
+ (NSString *)serviceDebPathForRoothide:(BOOL)roothide;

// YES when http://127.0.0.1:47321/ping answers.
+ (BOOL)isRunning;

// Where refreshed PACs are written (Updated_<name>.pac) and where the
// bundled baseline lives. The server prefers the refreshed copy.
+ (NSString *)updatedPACDirectory;
+ (NSString *)bundledPACDirectory;

// Entry point for `TrollBox --pac-server <updatedDir> <bundledDir>`. Never returns.
+ (void)runServerWithUpdatedDir:(NSString *)updatedDir bundledDir:(NSString *)bundledDir;

@end

NS_ASSUME_NONNULL_END
