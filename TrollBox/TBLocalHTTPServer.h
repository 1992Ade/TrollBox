#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// 2.0.7 — tiny single-file HTTP server for localhost:<port>.
//
// Why: iOS refuses to install a .mobileconfig from a data: URL (what
// we had before for the in-app path) and from a file:// URL (which
// routes to Safari as "download" rather than "profile install"). The
// one URL scheme that lands the file in Settings → Profile Downloaded
// without the Files round-trip is an http:// URL that Safari fetches
// and recognises as PKCS#7. So we spin up a localhost server bound to
// an ephemeral port, serve the mobileconfig with the right MIME, open
// http://127.0.0.1:<port>/profile.mobileconfig in Safari, wait a
// short grace period for Safari to fetch, then shut down.
//
// Implementation: one CFSocket listener + CFStream read/write. No
// GCDWebServer dependency. One connection is enough: Safari fetches
// once and we exit.
@interface TBLocalHTTPServer : NSObject

// Start on an ephemeral port serving `data` at
// http://127.0.0.1:<port>/<path>. Returns the full URL, or nil on
// failure. `contentType` goes into the Content-Type header — pass
// @"application/x-apple-aspen-config" for mobileconfig.
+ (nullable NSURL *)serveData:(NSData *)data
                   contentType:(NSString *)contentType
                          path:(NSString *)path;

// Explicitly stop any running server. Called automatically 60 s after
// it starts (v2.4; it also holds a background task until then), but exposed here in case the UI wants to
// stop sooner.
+ (void)stop;

@end

NS_ASSUME_NONNULL_END
