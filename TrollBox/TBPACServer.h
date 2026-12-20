#import <Foundation/Foundation.h>

// Ad Blocking — local blocklist (PAC) source.
//
// iOS only accepts http(s) PAC URLs, so the "local" profiles point at
// http://127.0.0.1:47321/<name>.pac. Since v2.3 that address is served ONLY
// by the jailbreak service trollbox-pacd (PACDaemon/, iOS 15+): a launchd
// daemon that stays up when TrollBox is closed and restarts by itself.
//
// The in-app server of v2.1–v2.2 is gone: in pure TrollStore it was a child
// of TrollBox and iOS killed it as soon as the user switched apps (tested on
// 15.8.8, even with TrollSpeed's jetsam sequence). v2.4 brought it back to
// re-test with the small lists: same result (always "running" when looked
// at from TrollBox, which restarted it, but nothing blocked while browsing).
// Without a jailbreak the GitHub source is the only one.
//
// TrollBox only writes the refreshed lists (updatedPACDirectory) — the
// service reads them from there — and talks to the service over /ping.

extern const uint16_t kABLocalPACPort;   // 47321 — keep in sync with generate-mobileconfigs.py and PACDaemon

@interface TBPACServer : NSObject

// v2.4: body of GET <path> on 127.0.0.1:47321 (nil if nothing answers);
// *code = HTTP status. Blocking — call off the main thread.
+ (NSData *)fetchBody:(NSString *)path status:(NSInteger *)code;
// v2.4: revision of the running jailbreak service — 0 = not running,
// 1 = v2.3 or older (no revision in its /ping), else the number it reports.
// TrollBox needs at least kTBPACServiceRequiredRev; below that the service
// must be reinstalled (its shipped lists have the wrong names).
extern const NSInteger kTBPACServiceRequiredRev;
+ (NSInteger)serviceRevision;
// The version it reports ("2.4.0"), nil if none.
+ (NSString *)serviceVersion;
// YES when the jailbreak service (trollbox-pacd) answers /ping.
+ (BOOL)isServiceRunning;

// YES on iOS 15+ (the service packages target rootless / RootHide jailbreaks).
+ (BOOL)serviceSupported;

// Path of the embedded service package (rootless or RootHide flavour).
+ (NSString *)serviceDebPathForRoothide:(BOOL)roothide;

// Where refreshed PACs are written (Updated_<name>.pac) — read by the service:
// /var/mobile/Documents/AdBlockPACs (TrollBox is no-container).
+ (NSString *)updatedPACDirectory;
// v2.4: deletes the v2.3 refreshed lists (Updated_MYbloXX.pac / Updated_MYbloXXMax.pac).
+ (void)removeLegacyLists;
// The PACs bundled in the .app (fallback / build date).
+ (NSString *)bundledPACDirectory;

@end
