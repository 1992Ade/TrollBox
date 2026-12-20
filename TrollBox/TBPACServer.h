#import <Foundation/Foundation.h>

// Ad Blocking — local blocklist (PAC) source.
//
// iOS only accepts http(s) PAC URLs, so the "local" profiles point at
// http://127.0.0.1:47321/<name>.pac, served by TrollBox itself: its own
// executable relaunched with `--pac-server`, raised to the critical jetsam
// band. It keeps running when TrollBox is closed (even from the app
// switcher — tested on 15.8.8); only a restart stops it, and TrollBox starts
// it again at launch / return to the foreground.
//
// History: v2.1–v2.2 had this server, v2.3 replaced it with a jailbreak
// service (trollbox-pacd) because "nothing was blocked once TrollBox was
// closed". The real cause was ProxyPACFallbackAllowed in the profiles, which
// by itself made iOS connect directly. v2.4 drops that setting and the
// jailbreak service: TrollStore is all you need.

extern const uint16_t kABLocalPACPort;   // 47321 — keep in sync with generate-mobileconfigs.py

@interface TBPACServer : NSObject

// Start TrollBox's own server if nothing answers on the port yet.
// Blocking — call off the main thread.
+ (BOOL)ensureRunning;
// Ask TrollBox's own server to exit.
+ (void)stop;

// One /ping: 0 = nothing answers, 1 = TrollBox's own server,
// 2 = the v2.3 jailbreak service (trollbox-pacd), still installed.
+ (NSInteger)serverState;
// YES when a server answers /ping.
+ (BOOL)isRunning;
// Body of GET <path> on 127.0.0.1:47321 (nil if nothing answers);
// *code = HTTP status. Blocking — call off the main thread.
+ (NSData *)fetchBody:(NSString *)path status:(NSInteger *)code;

// Where refreshed PACs are written (Updated_<name>.pac), read by the server:
// /var/mobile/Documents/AdBlockPACs (TrollBox is no-container).
+ (NSString *)updatedPACDirectory;
// Deletes the v2.3 refreshed lists (Updated_MYbloXX.pac / Updated_MYbloXXMax.pac).
+ (void)removeLegacyLists;
// The PACs bundled in the .app (fallback / build date).
+ (NSString *)bundledPACDirectory;

// Entry point for `TrollBox --pac-server <updatedDir> <bundledDir>`. Never returns.
+ (void)runServerWithUpdatedDir:(NSString *)updatedDir bundledDir:(NSString *)bundledDir;

@end
