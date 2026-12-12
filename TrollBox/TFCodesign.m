#import "TFCodesign.h"
#import "TBL10n.h"
#import "TBProcessUtils.h"
#import "TBTweakTools.h"

// Known ldid locations across the TrollStore / jailbreak / Procursus
// ecosystem. First match wins; the list is ordered newest → oldest.
static NSArray<NSString *> *tfKnownLdidPaths(void) {
    return @[
        @"/var/jb/usr/bin/ldid",                         // Dopamine rootless jb
        @"/var/jb/opt/procursus/usr/bin/ldid",           // older Procursus
        @"/usr/local/bin/ldid",                          // TrollFools custom install
        @"/usr/bin/ldid",                                // classic Procursus
        @"/Applications/TrollStore.app/ldid",            // TrollStore bundled
        @"/var/containers/Bundle/Application/TrollStore.app/ldid",
    ];
}

@implementation TFCodesign

+ (NSString *)availableLdidPath {
    static dispatch_once_t once;
    static NSString *found = nil;
    dispatch_once(&once, ^{
        NSFileManager *fm = [NSFileManager defaultManager];
        // Prefer the ldid we ship in TweakTools so signing never depends on
        // what the user installed.
        NSString *bundled = [TBTweakTools toolPath:@"ldid"];
        if (bundled) { found = bundled; return; }
        for (NSString *p in tfKnownLdidPaths()) {
            if ([fm isExecutableFileAtPath:p]) { found = p; break; }
        }
        if (!found) NSLog(@"[TFCodesign] no ldid found");
    });
    return found;
}

// Verify the file really is a Mach-O (or fat) before handing it to ldid, so
// a bad input gives a clear, actionable error naming the file and its header
// instead of ldid's opaque "unknown header magic are you sure that is a
// mach-o?". A 0-byte file (e.g. a copy that silently failed under roothide's
// path virtualisation) is the usual cause.
+ (BOOL)validateMachOAtPath:(NSString *)path error:(NSError **)err {
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:path]) {
        if (err) *err = [NSError errorWithDomain:@"TFCodesign" code:10 userInfo:@{NSLocalizedDescriptionKey:
            [NSString stringWithFormat:@"Nothing to sign at %@ (file missing — a prior copy likely failed).", path]}];
        return NO;
    }
    NSData *head = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (head.length < 4) {
        if (err) *err = [NSError errorWithDomain:@"TFCodesign" code:11 userInfo:@{NSLocalizedDescriptionKey:
            [NSString stringWithFormat:@"%@ is %lu bytes — not a Mach-O. The copy to this path produced an empty/partial file.",
             path, (unsigned long)head.length]}];
        return NO;
    }
    uint32_t magic = 0;
    [head getBytes:&magic length:4];
    // Thin (LE/BE, 32/64) and fat (LE/BE) Mach-O magics.
    static const uint32_t ok[] = {
        0xfeedface, 0xcefaedfe, 0xfeedfacf, 0xcffaedfe,   // thin
        0xcafebabe, 0xbebafeca, 0xcafebabf, 0xbfbafeca,   // fat (incl. 64-bit)
    };
    for (size_t i = 0; i < sizeof(ok)/sizeof(ok[0]); i++) {
        if (magic == ok[i]) return YES;
    }
    if (err) *err = [NSError errorWithDomain:@"TFCodesign" code:12 userInfo:@{NSLocalizedDescriptionKey:
        [NSString stringWithFormat:@"%@ is not a Mach-O (header magic 0x%08x). Pick a .dylib, not an archive, bundle or script.",
         path, magic]}];
    return NO;
}

+ (BOOL)signMachOAtPath:(NSString *)path
       entitlementsPath:(NSString *)entitlementsPath
                  error:(NSError **)err {
    if (![self validateMachOAtPath:path error:err]) return NO;
    NSString *ldid = [self availableLdidPath];
    if (!ldid) {
        if (err) *err = [NSError errorWithDomain:@"TFCodesign" code:1
                                         userInfo:@{NSLocalizedDescriptionKey:
            TBL(@"ldid not found. Install it via sbreload / Procursus, or copy "
            @"the one bundled with TrollFools to /usr/local/bin/ldid.")}];
        return NO;
    }

    NSMutableArray *args = [NSMutableArray array];
    if (entitlementsPath.length) {
        [args addObject:[@"-S" stringByAppendingString:entitlementsPath]];
    } else {
        [args addObject:@"-S"];
    }
    [args addObject:path];

    NSString *out = nil, *errStr = nil;
    int rc = [TBProcessUtils rootSpawn:ldid args:args stdOut:&out stdErr:&errStr];
    if (rc != 0) {
        if (err) *err = [NSError errorWithDomain:@"TFCodesign" code:2
                                         userInfo:@{NSLocalizedDescriptionKey:
            [NSString stringWithFormat:@"ldid rc=%d%@%@",
             rc,
             errStr.length ? [@"\nstderr: " stringByAppendingString:errStr] : @"",
             out.length    ? [@"\nstdout: " stringByAppendingString:out]    : @""]}];
        return NO;
    }
    return YES;
}

// CoreTrust bypass, exactly as TrollFools' cmdCoreTrustBypass:
// `ct_bypass -r -i <path> -t <teamID>`. This is THE step that lets a Mach-O
// whose load commands we modified pass CoreTrust and relaunch. Our bundled
// ct_bypass (the very tool TrollFools ships) understands -i / -r / -t / -o /
// -I but NOT -e, so entitlements are never handed here — they are applied by
// the ldid pseudo-sign that runs *before* this call. We sign in place (-r),
// never spawning a second output path.
+ (BOOL)ctBypassAtPath:(NSString *)path teamID:(NSString *)teamID error:(NSError **)err {
    NSString *ctb = [TBTweakTools toolPath:@"ct_bypass"];
    if (!ctb) {
        if (err) *err = [NSError errorWithDomain:@"TFCodesign" code:3
                                         userInfo:@{NSLocalizedDescriptionKey:
            TBL(@"ct_bypass not found in TweakTools. Without it a modified app "
            @"can't relaunch: CoreTrust rejects the signature.")}];
        return NO;
    }
    NSMutableArray *args = [NSMutableArray arrayWithObjects:@"-r", @"-i", path, nil];
    if (teamID.length) { [args addObject:@"-t"]; [args addObject:teamID]; }

    NSString *o = nil, *e = nil;
    int rc = [TBProcessUtils rootSpawn:ctb args:args stdOut:&o stdErr:&e];
    if (rc != 0) {
        if (err) *err = [NSError errorWithDomain:@"TFCodesign" code:4
                                         userInfo:@{NSLocalizedDescriptionKey:
            [NSString stringWithFormat:@"ct_bypass rc=%d%@%@",
             rc,
             e.length ? [@"\nstderr: " stringByAppendingString:e] : @"",
             o.length ? [@"\nstdout: " stringByAppendingString:o] : @""]}];
        return NO;
    }
    return YES;
}

+ (BOOL)signInjectedDylibAtPath:(NSString *)path
                         teamID:(NSString *)teamID
                          error:(NSError **)err {
    // 1) ad-hoc pseudo-sign (no entitlements for a plain dylib/framework bin).
    if (![self signMachOAtPath:path entitlementsPath:nil error:err]) return NO;
    // 2) CoreTrust bypass so the injected binary itself is accepted on launch.
    return [self ctBypassAtPath:path teamID:teamID error:err];
}

+ (BOOL)signMainExecutableAtPath:(NSString *)path
                    entitlements:(NSString *)entitlementsPath
                          teamID:(NSString *)teamID
                           error:(NSError **)err {
    // 1) pseudo-sign preserving the app's own entitlements (ldid -S<ents>).
    //    signMachOAtPath validates the Mach-O magic first.
    if (![self signMachOAtPath:path entitlementsPath:entitlementsPath error:err]) return NO;
    // 2) CoreTrust bypass with the host app's real team ID — without it the
    //    signature is rejected and the app will not relaunch after injection.
    return [self ctBypassAtPath:path teamID:teamID error:err];
}

@end
