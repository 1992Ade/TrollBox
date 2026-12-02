#import "TFInjector.h"
#import "TFMachO.h"
#import "TFCodesign.h"
#import "TFDebExtractor.h"
#import "TBProcessUtils.h"
#import "TBTweakTools.h"

// ============================================================================
// LSApplicationWorkspace private surface we need to resolve app dirs.
// ============================================================================
@interface LSApplicationProxy : NSObject
@property (readonly) NSString *bundleIdentifier;
@property (readonly) NSURL *bundleURL;
@property (readonly) NSString *bundleExecutable;
@property (readonly) NSString *teamID;
+ (instancetype)applicationProxyForIdentifier:(NSString *)bid;
@end
@interface LSApplicationWorkspace : NSObject
+ (id)defaultWorkspace;
- (BOOL)registerApplicationDictionary:(NSDictionary *)dict;
- (BOOL)registerBundleWithInfo:(NSDictionary *)info options:(NSDictionary *)opts
                           type:(NSString *)type
                       progress:(id)progress;
@end

// NSUserDefaults registry of our injections.
static NSString * const kInjectedRegistryKey = @"TBTweaksInjectedDylibs";

// ============================================================================
// Helpers
// ============================================================================

static NSError *TIErr(NSString *msg) {
    return [NSError errorWithDomain:@"TFInjector" code:1
                            userInfo:@{NSLocalizedDescriptionKey: msg ?: @"error"}];
}

// Our own registry (what we injected) merged with the live Mach-O LC_LOAD_DYLIB
// entries under Frameworks/. We treat a load command pointing at
// `@executable_path/Frameworks/<leaf>` as "injected" regardless of whether
// WE wrote it or an external tool did.
static NSMutableDictionary *tfReadRegistry(void) {
    NSDictionary *d = [[NSUserDefaults standardUserDefaults]
                        dictionaryForKey:kInjectedRegistryKey];
    return d ? [d mutableCopy] : [NSMutableDictionary dictionary];
}
static void tfWriteRegistry(NSDictionary *d) {
    [[NSUserDefaults standardUserDefaults] setObject:d forKey:kInjectedRegistryKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

@implementation TFInjector

#pragma mark - Public

+ (NSString *)appDirForBundleId:(NSString *)bundleId {
    Class proxyC = NSClassFromString(@"LSApplicationProxy");
    if (!proxyC) return nil;
    LSApplicationProxy *p = [proxyC applicationProxyForIdentifier:bundleId];
    return p.bundleURL.path;
}

// The host app's code-signing team identifier, read from LSApplicationProxy
// exactly like TrollFools (`proxy.teamID()`). ct_bypass stamps this into the
// regenerated signature; a wrong/absent teamID makes CoreTrust reject the
// modified binary. nil is tolerated (ct_bypass falls back to its default).
+ (NSString *)teamIDForBundleId:(NSString *)bundleId {
    Class proxyC = NSClassFromString(@"LSApplicationProxy");
    if (!proxyC) return nil;
    LSApplicationProxy *p = [proxyC applicationProxyForIdentifier:bundleId];
    NSString *tid = nil;
    @try { tid = p.teamID; } @catch (__unused id e) { tid = nil; }
    return tid.length ? tid : nil;
}

+ (NSArray<NSString *> *)injectedDylibLeafsForAppID:(NSString *)bundleId {
    NSString *appDir = [self appDirForBundleId:bundleId];
    if (!appDir) return @[];

    NSString *execName = [self executableNameInApp:appDir];
    NSString *execPath = [appDir stringByAppendingPathComponent:execName];
    NSArray *refs = [TFMachO dylibReferencesInMachOAtPath:execPath error:nil];

    NSMutableSet *leafs = [NSMutableSet set];
    for (NSString *ref in refs) {
        // Only user-injected dylibs land under Frameworks/. System dylibs
        // start with /System, /usr, @rpath, etc.
        if ([ref containsString:@"@executable_path/Frameworks/"]) {
            [leafs addObject:[ref lastPathComponent]];
        } else if ([ref containsString:@"@rpath/"]) {
            // might be ours too if we wrote an @rpath form; include leaf
            // only when it also exists under Frameworks/ (= we put it there)
            NSString *leaf = [ref lastPathComponent];
            NSString *fwPath = [appDir stringByAppendingPathComponent:
                                [@"Frameworks/" stringByAppendingString:leaf]];
            if ([[NSFileManager defaultManager] fileExistsAtPath:fwPath]) {
                [leafs addObject:leaf];
            }
        }
    }
    return [leafs allObjects];
}

+ (NSString *)injectDylibAtPath:(NSString *)src
                      intoAppID:(NSString *)bundleId
                          error:(NSError **)err {
    NSString *appDir = [self appDirForBundleId:bundleId];
    if (!appDir) { if (err) *err = TIErr(@"Target app's bundle URL couldn't be resolved."); return nil; }
    NSString *execName = [self executableNameInApp:appDir];
    if (!execName) { if (err) *err = TIErr(@"Target app has no CFBundleExecutable in Info.plist."); return nil; }
    NSString *execPath = [appDir stringByAppendingPathComponent:execName];
    NSString *frameworksDir = [appDir stringByAppendingPathComponent:@"Frameworks"];

    // Host app's team ID — stamped into every ct_bypass signature below so the
    // injected dylib, the Substrate framework and the patched main executable
    // all pass CoreTrust and the app relaunches.
    NSString *teamID = [self teamIDForBundleId:bundleId];

    NSFileManager *fm = [NSFileManager defaultManager];

    // If the user picked a package (.deb / .zip) instead of a bare .dylib,
    // crack it open first and inject the .dylib inside — otherwise ldid is
    // handed the ar archive and fails with "unknown header magic". Any
    // .bundle resources are copied next to the dylib in Frameworks.
    NSString *extractDir = nil;
    NSArray<NSString *> *extractedBundles = @[];
    if ([TFDebExtractor isPackagePath:src]) {
        extractDir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [@"tbpkg-" stringByAppendingString:[[NSUUID UUID] UUIDString]]];
        NSError *xe = nil;
        NSArray<NSString *> *items = [TFDebExtractor extractPackageAtPath:src
                                                                   toDir:extractDir error:&xe];
        if (!items) {
            [fm removeItemAtPath:extractDir error:nil];
            if (err) *err = xe ?: TIErr(@"Couldn't unpack the package.");
            return nil;
        }
        NSString *dylib = nil;
        NSMutableArray *bundles = [NSMutableArray array];
        for (NSString *it in items) {
            NSString *e = it.pathExtension.lowercaseString;
            if ([e isEqualToString:@"dylib"]) { if (!dylib) dylib = it; }
            else if ([e isEqualToString:@"bundle"]) [bundles addObject:it];
        }
        if (!dylib) {
            [fm removeItemAtPath:extractDir error:nil];
            if (err) *err = TIErr(@"No .dylib found inside the package.");
            return nil;
        }
        src = dylib;
        extractedBundles = bundles;
    }

    NSString *leafname = [src lastPathComponent];

    // Staging dir we own. The TweakTools binaries run as root and (unlike
    // the jailbreak's own cp) read it fine, then write the root-owned
    // Frameworks directory.
    NSString *work = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [@"tbinj-" stringByAppendingString:[[NSUUID UUID] UUIDString]]];
    [fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *extractDirForCleanup = extractDir;
    void (^cleanup)(void) = ^{
        [fm removeItemAtPath:work error:nil];
        if (extractDirForCleanup) [fm removeItemAtPath:extractDirForCleanup error:nil];
    };

    // 1) stage the dylib.
    NSString *stagedDylib = [work stringByAppendingPathComponent:leafname];
    NSError *cpErr = nil;
    [fm removeItemAtPath:stagedDylib error:nil];
    if (![fm copyItemAtPath:src toPath:stagedDylib error:&cpErr]) {
        cleanup(); if (err) *err = cpErr ?: TIErr(@"Couldn't stage the dylib."); return nil;
    }

    // 2) if the dylib links a Substrate library, bring CydiaSubstrate.framework
    //    along and point the load command at it inside the app.
    BOOL usesSubstrate = NO;
    NSArray *dylibRefs = [TFMachO dylibReferencesInMachOAtPath:stagedDylib error:nil];
    for (NSString *ref in dylibRefs) {
        NSString *low = ref.lowercaseString;
        if ([low containsString:@"substrate"] || [low containsString:@"libsubstrate"]) {
            usesSubstrate = YES;
            NSString *newRef = @"@executable_path/Frameworks/CydiaSubstrate.framework/CydiaSubstrate";
            NSString *o=nil,*e=nil;
            [TBTweakTools runTool:@"install_name_tool" args:@[@"-change", ref, newRef, stagedDylib] stdOut:&o stdErr:&e];
        }
    }
    NSString *stagedSubstrate = nil;
    if (usesSubstrate) {
        NSString *fwSrc = [TBTweakTools cydiaSubstrateFrameworkPath];
        if (!fwSrc) { cleanup(); if (err) *err = TIErr(@"Tweak needs CydiaSubstrate but the framework isn't bundled."); return nil; }
        stagedSubstrate = [work stringByAppendingPathComponent:@"CydiaSubstrate.framework"];
        if (![fm copyItemAtPath:fwSrc toPath:stagedSubstrate error:&cpErr]) {
            cleanup(); if (err) *err = cpErr ?: TIErr(@"Couldn't stage CydiaSubstrate."); return nil;
        }
        NSString *fwBin = [stagedSubstrate stringByAppendingPathComponent:@"CydiaSubstrate"];
        [TFCodesign signInjectedDylibAtPath:fwBin teamID:teamID error:nil];
    }

    // 3) pseudo-sign + CoreTrust-bypass the dylib (TrollFools signs every
    //    injected Mach-O, not only the main executable).
    NSError *signErr = nil;
    if (![TFCodesign signInjectedDylibAtPath:stagedDylib teamID:teamID error:&signErr]) {
        cleanup(); if (err) *err = signErr; return nil;
    }

    // 4) stage a writable copy of the executable, add the load command,
    //    preserve its entitlements, then re-sign.
    NSString *stagedExec = [work stringByAppendingPathComponent:execName];
    if (![TBTweakTools copyFrom:execPath to:stagedExec error:&signErr] ||
        ![TBTweakTools chownMobile:stagedExec error:&signErr]) {
        cleanup(); if (err) *err = signErr; return nil;
    }
    [fm setAttributes:@{NSFilePosixPermissions:@0644} ofItemAtPath:stagedExec error:nil];

    // Back up the pristine executable the first time we touch this app, so
    // eject can restore it verbatim instead of gambling on reversing the load
    // command + re-signing (which left YouTube unlaunchable). Only written
    // once: on a later inject execPath is already modified, and the backup
    // already exists, so we keep the real original.
    [TBTweakTools mkdirP:frameworksDir error:NULL];
    NSString *tbBackup = [frameworksDir stringByAppendingPathComponent:
                          [NSString stringWithFormat:@".%@.tbbackup", execName]];
    if (![fm fileExistsAtPath:tbBackup]) {
        [TBTweakTools copyFrom:execPath to:tbBackup error:NULL];
        [TBTweakTools chownRoot:tbBackup error:nil];
    }

    NSString *loadName = [@"@executable_path/Frameworks/" stringByAppendingString:leafname];
    NSError *patchErr = nil;
    if (![TFMachO addDylibReference:loadName toMachOAtPath:stagedExec error:&patchErr]) {
        cleanup(); if (err) *err = patchErr; return nil;
    }

    // Preserve existing entitlements (ldid -e dumps them).
    NSString *entPath = nil;
    NSString *entXML = nil;
    if ([TBTweakTools runTool:@"ldid" args:@[@"-e", execPath] stdOut:&entXML stdErr:NULL] == 0 &&
        [entXML containsString:@"<plist"]) {
        entPath = [work stringByAppendingPathComponent:@"ent.plist"];
        [entXML writeToFile:entPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    if (![TFCodesign signMainExecutableAtPath:stagedExec entitlements:entPath teamID:teamID error:&signErr]) {
        cleanup(); if (err) *err = signErr; return nil;
    }

    // 5) place everything as root.
    if (![TBTweakTools mkdirP:frameworksDir error:&signErr]) { cleanup(); if (err) *err = signErr; return nil; }
    NSString *dstDylib = [frameworksDir stringByAppendingPathComponent:leafname];
    [TBTweakTools remove:dstDylib error:nil];
    if (![TBTweakTools copyFrom:stagedDylib to:dstDylib error:&signErr]) { cleanup(); if (err) *err = signErr; return nil; }
    // Resource bundles extracted from a .deb/.zip, placed next to the dylib.
    for (NSString *b in extractedBundles) {
        NSString *dstB = [frameworksDir stringByAppendingPathComponent:b.lastPathComponent];
        [TBTweakTools remove:dstB error:nil];
        if ([TBTweakTools copyFrom:b to:dstB error:NULL]) {
            [TBTweakTools chownRoot:dstB error:nil];
        }
    }
    if (stagedSubstrate) {
        NSString *dstFw = [frameworksDir stringByAppendingPathComponent:@"CydiaSubstrate.framework"];
        if (![fm fileExistsAtPath:dstFw]) {
            if (![TBTweakTools copyFrom:stagedSubstrate to:dstFw error:&signErr]) { cleanup(); if (err) *err = signErr; return nil; }
            [TBTweakTools chownRoot:dstFw error:nil];
        }
    }
    if (![TBTweakTools copyFrom:stagedExec to:execPath error:&signErr]) { cleanup(); if (err) *err = signErr; return nil; }
    [TBTweakTools chownRoot:dstDylib error:nil];
    [TBTweakTools chownRoot:execPath error:nil];
    cleanup();

    NSMutableDictionary *reg = tfReadRegistry();
    NSMutableArray *list = [(reg[bundleId] ?: @[]) mutableCopy];
    if (![list containsObject:leafname]) [list addObject:leafname];
    reg[bundleId] = list;
    tfWriteRegistry(reg);

    [self kickLaunchServicesForApp:bundleId];
    return leafname;
}

+ (BOOL)ejectDylibLeaf:(NSString *)leafname
             fromAppID:(NSString *)bundleId
                 error:(NSError **)err {
    NSString *appDir = [self appDirForBundleId:bundleId];
    if (!appDir) { if (err) *err = TIErr(@"Target app's bundle URL couldn't be resolved."); return NO; }
    NSString *execName = [self executableNameInApp:appDir];
    NSString *execPath = [appDir stringByAppendingPathComponent:execName];
    NSString *frameworksDir = [appDir stringByAppendingPathComponent:@"Frameworks"];
    NSString *dylibPath = [frameworksDir stringByAppendingPathComponent:leafname];
    NSString *teamID = [self teamIDForBundleId:bundleId];

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *work = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [@"tbejc-" stringByAppendingString:[[NSUUID UUID] UUIDString]]];
    [fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:nil];
    void (^cleanup)(void) = ^{ [fm removeItemAtPath:work error:nil]; };

    NSString *tbBackup = [frameworksDir stringByAppendingPathComponent:
                          [NSString stringWithFormat:@".%@.tbbackup", execName]];

    // Helper: restore the pristine backup wholesale (last resort — removes
    // every injection for this app at once). Used only if the per-asset
    // removal below fails to produce a launchable binary.
    BOOL (^restoreFromBackup)(void) = ^BOOL{
        if (![fm fileExistsAtPath:tbBackup]) return NO;
        if (![TBTweakTools copyFrom:tbBackup to:execPath error:NULL]) return NO;
        [TBTweakTools chownRoot:execPath error:nil];
        for (NSString *leaf in [self injectedDylibLeafsForAppID:bundleId]) {
            [TBTweakTools remove:[frameworksDir stringByAppendingPathComponent:leaf] error:nil];
        }
        [TBTweakTools remove:dylibPath error:nil];
        [TBTweakTools remove:tbBackup error:nil];
        NSMutableDictionary *reg0 = tfReadRegistry();
        [reg0 removeObjectForKey:bundleId];
        tfWriteRegistry(reg0);
        return YES;
    };

    // Primary path — per-asset eject, exactly like TrollFools: pull only THIS
    // dylib's load command out of the main executable, re-sign (preserving
    // entitlements + CoreTrust bypass with the app's teamID), and leave every
    // other injection in place. No wholesale executable restore.
    NSString *stagedExec = [work stringByAppendingPathComponent:execName];
    NSError *e = nil;
    if (![TBTweakTools copyFrom:execPath to:stagedExec error:&e] ||
        ![TBTweakTools chownMobile:stagedExec error:&e]) {
        if (restoreFromBackup()) { cleanup(); [self kickLaunchServicesForApp:bundleId]; return YES; }
        cleanup(); if (err) *err = e; return NO;
    }
    [fm setAttributes:@{NSFilePosixPermissions:@0644} ofItemAtPath:stagedExec error:nil];

    NSString *loadName = [@"@executable_path/Frameworks/" stringByAppendingString:leafname];
    NSUInteger n = [TFMachO removeDylibReference:loadName fromMachOAtPath:stagedExec error:nil];
    if (n == 0) {
        [TFMachO removeDylibReference:[@"@rpath/" stringByAppendingString:leafname]
                     fromMachOAtPath:stagedExec error:nil];
    }

    NSString *entPath = nil, *entXML = nil;
    if ([TBTweakTools runTool:@"ldid" args:@[@"-e", execPath] stdOut:&entXML stdErr:NULL] == 0 &&
        [entXML containsString:@"<plist"]) {
        entPath = [work stringByAppendingPathComponent:@"ent.plist"];
        [entXML writeToFile:entPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    if (![TFCodesign signMainExecutableAtPath:stagedExec entitlements:entPath teamID:teamID error:&e] ||
        ![TBTweakTools copyFrom:stagedExec to:execPath error:&e]) {
        // Re-sign or write-back failed → fall back to the pristine backup.
        if (restoreFromBackup()) { cleanup(); [self kickLaunchServicesForApp:bundleId]; return YES; }
        cleanup(); if (err) *err = e; return NO;
    }
    [TBTweakTools chownRoot:execPath error:nil];
    [TBTweakTools remove:dylibPath error:nil];
    cleanup();

    NSMutableDictionary *reg = tfReadRegistry();
    NSMutableArray *list = [(reg[bundleId] ?: @[]) mutableCopy];
    [list removeObject:leafname];
    if (list.count) {
        reg[bundleId] = list;
    } else {
        // Last injection gone — drop the registry entry and the now-useless
        // executable backup so we don't keep a full copy around.
        [reg removeObjectForKey:bundleId];
        [TBTweakTools remove:tbBackup error:nil];
    }
    tfWriteRegistry(reg);

    [self kickLaunchServicesForApp:bundleId];
    return YES;
}

#pragma mark - Helpers

+ (NSString *)executableNameInApp:(NSString *)appDir {
    NSString *plist = [appDir stringByAppendingPathComponent:@"Info.plist"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plist];
    return info[@"CFBundleExecutable"];
}

// Nudge Launch Services so SpringBoard re-reads the modified app bundle.
// Different iOS versions ship different reregister entry points; we try the
// documented one first and fall back to killall SpringBoard-adjacents via
// rootSpawn uicache if that exists, with every failure swallowed.
+ (void)kickLaunchServicesForApp:(NSString *)bundleId {
    @try {
        Class wsC = NSClassFromString(@"LSApplicationWorkspace");
        if (wsC) {
            id ws = [wsC performSelector:@selector(defaultWorkspace)];
            if ([ws respondsToSelector:@selector(registerApplicationDictionary:)]) {
                [ws registerApplicationDictionary:@{ @"ApplicationType": @"User",
                                                     @"CFBundleIdentifier": bundleId }];
            }
        }
    } @catch (NSException *e) {
        NSLog(@"[TFInjector] LS reregister threw: %@", e);
    }
    // Best-effort uicache (Procursus / TrollStore tooling); not fatal.
    [TBProcessUtils rootSpawn:@"/usr/bin/uicache" args:@[@"-p", [self appDirForBundleId:bundleId] ?: @""]
                       stdOut:NULL stdErr:NULL];
}

@end
