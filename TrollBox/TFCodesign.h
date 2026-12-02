// ============================================================================
// TFCodesign — ad-hoc re-sign a Mach-O after we patched its load commands.
//
// Modified Mach-O binaries break their existing code signature, so iOS
// refuses to launch the app until we regenerate a valid LC_CODE_SIGNATURE
// payload. The simplest tool for the job is `ldid -S`, bundled with every
// TrollStore toolchain, Procursus bootstrap, and most jailbroken devices.
// We probe a handful of common install paths and invoke the first one we
// find via rootSpawn (we're already at euid=0 thanks to setuid(0)).
//
// If no ldid is installed anywhere we can find it, the method returns
// failure with a clear error message pointing the user at where to get it.
// Nothing in TFCodesign writes outside the file it was asked to sign.
// ============================================================================

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TFCodesign : NSObject

// Ad-hoc sign the Mach-O at `path`, replacing whatever LC_CODE_SIGNATURE
// payload was there before. `entitlementsPath` is optional — pass nil to
// just sign with no entitlements (enough for tweak injection into a third-
// party app that doesn't need our entitlements).
+ (BOOL)signMachOAtPath:(NSString *)path
       entitlementsPath:(nullable NSString *)entitlementsPath
                  error:(NSError **)err;

// Path to the ldid we'll use (first match in a known list), or nil if none
// is available. Cached across calls.
+ (nullable NSString *)availableLdidPath;

// Sign an injected dylib / framework binary the TrollFools way: ad-hoc
// pseudo-sign with ldid (no entitlements), then CoreTrust bypass stamping
// the host app's `teamID` (pass nil to let ct_bypass use its default).
// Every injected Mach-O must pass CoreTrust, not just the main executable.
+ (BOOL)signInjectedDylibAtPath:(NSString *)path
                         teamID:(nullable NSString *)teamID
                          error:(NSError **)error;

// Sign a main executable whose load commands were modified. Faithful to
// TrollFools' cmdCoreTrustBypass: pseudo-sign with ldid preserving the app's
// own `entitlements` (nil = none), then `ct_bypass -r -i <path> -t <teamID>`.
// The teamID MUST be the host app's real team identifier, otherwise CoreTrust
// rejects the signature and the app refuses to relaunch.
+ (BOOL)signMainExecutableAtPath:(NSString *)path
                    entitlements:(nullable NSString *)entitlementsPath
                          teamID:(nullable NSString *)teamID
                           error:(NSError **)error;

@end

NS_ASSUME_NONNULL_END
