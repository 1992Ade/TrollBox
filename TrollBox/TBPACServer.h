#import <Foundation/Foundation.h>

// Ad Blocking — local blocklist (PAC) source.
//
// iOS only accepts http(s) PAC URLs, so the "local" profiles point at
// http://127.0.0.1:47321/<name>.pac. Two servers can answer there:
//
//   - the jailbreak service trollbox-pacd (PACDaemon/, iOS 15+): a launchd
//     daemon that stays up when TrollBox is closed and restarts by itself;
//   - v2.4: TrollBox's own server again (as in v2.1–v2.2), for iPhones
//     without a jailbreak — TrollBox's executable relaunched with
//     `--pac-server`, raised to the critical jetsam band. v2.3 removed it
//     because ads came back when leaving TrollBox; at the time the PACs were
//     3–5 MB, so v2.4 brings it back to re-test with the slimmed lists.
//
// The service takes priority: on start it asks the in-app server to /quit.

extern const uint16_t kABLocalPACPort;   // 47321 — keep in sync with generate-mobileconfigs.py and PACDaemon

@interface TBPACServer : NSObject

// Start TrollBox's own server if nothing answers on the port yet (the
// jailbreak service counts as running). Blocking — call off the main thread.
+ (BOOL)ensureRunning;
// Ask TrollBox's own server to exit (the jailbreak service refuses /quit).
+ (void)stop;

// One /ping: 0 = nothing answers, 1 = TrollBox's own server,
// 2 = the jailbreak service.
+ (NSInteger)serverState;
// YES when either server answers /ping.
+ (BOOL)isRunning;
// YES when the jailbreak service (trollbox-pacd) answers /ping.
+ (BOOL)isServiceRunning;

// YES on iOS 15+ (the service packages target rootless / RootHide jailbreaks).
+ (BOOL)serviceSupported;

// Path of the embedded service package (rootless or RootHide flavour).
+ (NSString *)serviceDebPathForRoothide:(BOOL)roothide;

// Where refreshed PACs are written (Updated_<name>.pac) — read by both
// servers: /var/mobile/Documents/AdBlockPACs (TrollBox is no-container).
+ (NSString *)updatedPACDirectory;
// Deletes the v2.3 refreshed lists (Updated_MYbloXX.pac / Updated_MYbloXXMax.pac).
+ (void)removeLegacyLists;
// The PACs bundled in the .app (fallback / build date).
+ (NSString *)bundledPACDirectory;

// Entry point for `TrollBox --pac-server <updatedDir> <bundledDir>`. Never returns.
+ (void)runServerWithUpdatedDir:(NSString *)updatedDir bundledDir:(NSString *)bundledDir;

@end
