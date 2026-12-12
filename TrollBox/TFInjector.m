#import "TFInjector.h"
#import "TBL10n.h"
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
                            userInfo:@{NSLocalizedDescriptionKey: msg ? TBL(msg) : @"error"}];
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

// Per-injection file manifest: { bundleId: { leaf: [display paths] } }. Lets
// the Tweaks detail show, under each injected patch, exactly which files it
// dropped into the app (the dylib, its .bundle(s), dependencies, substrate).
static NSString * const kInjectedFilesKey = @"TBTweaksInjectedFiles";
static NSMutableDictionary *tfReadFilesReg(void) {
    NSDictionary *d = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kInjectedFilesKey];
    return d ? [d mutableCopy] : [NSMutableDictionary dictionary];
}
static void tfWriteFilesReg(NSDictionary *d) {
    [[NSUserDefaults standardUserDefaults] setObject:d forKey:kInjectedFilesKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
static void tfSetFilesFor(NSString *bundleId, NSString *leaf, NSArray *files) {
    NSMutableDictionary *reg = tfReadFilesReg();
    NSMutableDictionary *perApp = [(reg[bundleId] ?: @{}) mutableCopy];
    perApp[leaf] = files;
    reg[bundleId] = perApp;
    tfWriteFilesReg(reg);
}
static void tfClearFilesFor(NSString *bundleId, NSString *leaf) {
    NSMutableDictionary *reg = tfReadFilesReg();
    NSMutableDictionary *perApp = [(reg[bundleId] ?: @{}) mutableCopy];
    [perApp removeObjectForKey:leaf];
    if (perApp.count) reg[bundleId] = perApp; else [reg removeObjectForKey:bundleId];
    tfWriteFilesReg(reg);
}

// Persist store — a copy of each injection's ORIGINAL source (.deb / .dylib),
// kept in Application Support. An App Store update replaces the target app's
// bundle and wipes our injection; at TrollBox launch we re-run the exact same
// inject from this copy. Layout: <AppSupport>/TrollBox/Persist/<bundleId>/<leaf>/<origName>
static NSString *tfPersistRoot(void) {
    NSString *as = [NSSearchPathForDirectoriesInDomains(
        NSApplicationSupportDirectory, NSUserDomainMask, YES) firstObject];
    return [as stringByAppendingPathComponent:@"TrollBox/Persist"];
}
static NSString *tfPersistDir(NSString *bundleId, NSString *leaf) {
    return [[tfPersistRoot() stringByAppendingPathComponent:bundleId]
            stringByAppendingPathComponent:leaf];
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

// Injectable binaries inside the app's Frameworks/: each Foo.framework's
// executable (Foo.framework/Foo) and bare .dylib files. Mirrors TrollFools'
// frameworkMachOsInBundle. Hidden entries (our .bak / .tbbackup) are skipped.
+ (NSArray<NSString *> *)frameworkMachOsInApp:(NSString *)appDir {
    NSString *fwDir = [appDir stringByAppendingPathComponent:@"Frameworks"];
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:fwDir isDirectory:&isDir] || !isDir) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *entry in [fm contentsOfDirectoryAtPath:fwDir error:nil]) {
        if ([entry hasPrefix:@"."]) continue;
        NSString *full = [fwDir stringByAppendingPathComponent:entry];
        NSString *ext = entry.pathExtension.lowercaseString;
        if ([ext isEqualToString:@"framework"]) {
            NSString *bin = [full stringByAppendingPathComponent:
                             [entry stringByDeletingPathExtension]];
            if ([TFMachO isMachOAtPath:bin]) [out addObject:bin];
        } else if ([ext isEqualToString:@"dylib"]) {
            if ([TFMachO isMachOAtPath:full]) [out addObject:full];
        }
    }
    return out;
}

// Choose the Mach-O we insert the tweak's load command into. App Store apps
// ship a FairPlay-encrypted main executable that ct_bypass cannot re-sign, so
// (exactly like TrollFools) we target an UNENCRYPTED framework binary the app
// loads at launch. Preference: a framework referenced by the main exec → any
// unencrypted framework → the main exec itself only if it isn't encrypted.
// Returns nil (+ *err) when every candidate is encrypted/unreadable.
+ (NSString *)injectTargetForAppDir:(NSString *)appDir
                           execPath:(NSString *)execPath
                              error:(NSError **)err {
    NSArray<NSString *> *fwMachOs = [self frameworkMachOsInApp:appDir];
    NSArray *execRefs = [TFMachO dylibReferencesInMachOAtPath:execPath error:nil];

    // Never pick one of our own injected dylibs (or the bundled CydiaSubstrate)
    // as a host — the tweak must ride a binary the app itself loads.
    NSString *bundleId = [[NSBundle bundleWithPath:appDir] bundleIdentifier];
    NSSet *ourInjections = bundleId
        ? [NSSet setWithArray:[self injectedDylibLeafsForAppID:bundleId]] : [NSSet set];

    NSMutableArray *linked = [NSMutableArray array];
    NSMutableArray *others = [NSMutableArray array];
    for (NSString *mo in fwMachOs) {
        if ([TFMachO isEncryptedMachOAtPath:mo]) continue;
        NSString *leaf = mo.lastPathComponent;
        if ([ourInjections containsObject:leaf] ||
            [leaf isEqualToString:@"CydiaSubstrate"]) continue;
        BOOL isLinked = NO;
        for (NSString *ref in execRefs) {
            if ([ref.lastPathComponent isEqualToString:leaf]) { isLinked = YES; break; }
        }
        if (isLinked) [linked addObject:mo]; else [others addObject:mo];
    }
    if (linked.count) return linked.firstObject;
    if (others.count) return others.firstObject;

    if (![TFMachO isEncryptedMachOAtPath:execPath]) return execPath;

    if (err) *err = TIErr(@"No eligible Mach-O: the main executable is encrypted (App Store "
        @"DRM) and no unencrypted framework was found in Frameworks/. Reinstall "
        @"the app from the App Store (avoid Asspp / NoAppThinning).");
    return nil;
}

// Every binary the tweak's load command could live in: the framework targets
// plus the main executable. Used by eject + the injected-list scan so we find
// our load command wherever injectTarget put it.
+ (NSArray<NSString *> *)candidateMachOsInApp:(NSString *)appDir execPath:(NSString *)execPath {
    NSMutableArray *all = [[self frameworkMachOsInApp:appDir] mutableCopy];
    if (execPath.length) [all addObject:execPath];
    return all;
}

+ (NSArray<NSString *> *)injectedDylibLeafsForAppID:(NSString *)bundleId {
    if (!bundleId) return @[];
    // The registry (written on every inject/eject) is the source of truth for
    // what WE injected. This method is called once per app in the Tweaks list,
    // so it MUST stay cheap: read the registry and keep only leaves whose dylib
    // still sits in Frameworks/. No Mach-O parsing here — scanning every
    // framework binary of every app on screen is what crashed the section.
    NSArray *reg = tfReadRegistry()[bundleId];
    if (![reg isKindOfClass:[NSArray class]] || reg.count == 0) return @[];

    NSString *appDir = [self appDirForBundleId:bundleId];
    if (!appDir) return @[];
    NSString *frameworksDir = [appDir stringByAppendingPathComponent:@"Frameworks"];
    NSFileManager *fm = [NSFileManager defaultManager];

    NSMutableArray *leafs = [NSMutableArray array];
    for (NSString *leaf in reg) {
        if (![leaf isKindOfClass:[NSString class]]) continue;
        NSString *p = [frameworksDir stringByAppendingPathComponent:leaf];
        if ([fm fileExistsAtPath:p]) [leafs addObject:leaf];
    }
    return leafs;
}

+ (NSArray<NSString *> *)injectedFilesForAppID:(NSString *)bundleId leaf:(NSString *)leaf {
    if (!bundleId || !leaf) return @[];
    NSDictionary *perApp = tfReadFilesReg()[bundleId];
    NSArray *files = [perApp isKindOfClass:[NSDictionary class]] ? perApp[leaf] : nil;
    return [files isKindOfClass:[NSArray class]] ? files : @[];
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

    // Original source the user picked (.deb or .dylib). We persist a copy of
    // THIS so an app update (which wipes the injection) can be auto-repaired at
    // TrollBox launch by re-running the exact same inject.
    NSString *origSrc = src;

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
    NSArray<NSString *> *extractedDeps = @[];   // extra dylibs/frameworks from a .deb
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
        NSMutableArray *deps = [NSMutableArray array];   // extra dylibs/frameworks
        for (NSString *it in items) {
            NSString *e = it.pathExtension.lowercaseString;
            if ([e isEqualToString:@"dylib"]) {
                if (!dylib) dylib = it;        // first = the tweak's main dylib
                else [deps addObject:it];      // the rest = dependencies
            } else if ([e isEqualToString:@"framework"]) {
                [deps addObject:it];
            } else if ([e isEqualToString:@"bundle"]) {
                [bundles addObject:it];
            }
        }
        if (!dylib) {
            [fm removeItemAtPath:extractDir error:nil];
            if (err) *err = TIErr(@"No .dylib found inside the package.");
            return nil;
        }
        src = dylib;
        extractedBundles = bundles;
        extractedDeps = deps;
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

    // 4) choose the Mach-O to patch. App Store apps have a FairPlay-encrypted
    //    main executable ct_bypass can't re-sign, so we inject into an
    //    unencrypted framework the app loads at launch (TrollFools strategy).
    NSString *targetMachO = [self injectTargetForAppDir:appDir execPath:execPath error:&signErr];
    if (!targetMachO) { cleanup(); if (err) *err = signErr; return nil; }
    BOOL targetIsMainExec = [targetMachO isEqualToString:execPath];
    NSString *targetLeaf = targetMachO.lastPathComponent;

    // Stage a writable copy of the target binary.
    NSString *stagedExec = [work stringByAppendingPathComponent:targetLeaf];
    if (![TBTweakTools copyFrom:targetMachO to:stagedExec error:&signErr] ||
        ![TBTweakTools chownMobile:stagedExec error:&signErr]) {
        cleanup(); if (err) *err = signErr; return nil;
    }
    [fm setAttributes:@{NSFilePosixPermissions:@0644} ofItemAtPath:stagedExec error:nil];

    // Back up the pristine target binary (sibling .tbbackup), once, so eject
    // has a verbatim fallback if the per-asset re-sign ever fails.
    [TBTweakTools mkdirP:frameworksDir error:NULL];
    NSString *tbBackup = [targetMachO stringByAppendingPathExtension:@"tbbackup"];
    if (![fm fileExistsAtPath:tbBackup]) {
        [TBTweakTools copyFrom:targetMachO to:tbBackup error:NULL];
        [TBTweakTools chownRoot:tbBackup error:nil];
    }

    NSString *loadName = [@"@executable_path/Frameworks/" stringByAppendingString:leafname];
    NSError *patchErr = nil;
    if (![TFMachO addDylibReference:loadName toMachOAtPath:stagedExec error:&patchErr]) {
        cleanup(); if (err) *err = patchErr; return nil;
    }

    // Re-sign: the main executable keeps its own entitlements; a framework
    // binary signs plain (no entitlements), both followed by CoreTrust bypass.
    if (targetIsMainExec) {
        NSString *entPath = nil, *entXML = nil;
        if ([TBTweakTools runTool:@"ldid" args:@[@"-e", execPath] stdOut:&entXML stdErr:NULL] == 0 &&
            [entXML containsString:@"<plist"]) {
            entPath = [work stringByAppendingPathComponent:@"ent.plist"];
            [entXML writeToFile:entPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        if (![TFCodesign signMainExecutableAtPath:stagedExec entitlements:entPath teamID:teamID error:&signErr]) {
            cleanup(); if (err) *err = signErr; return nil;
        }
    } else {
        if (![TFCodesign signInjectedDylibAtPath:stagedExec teamID:teamID error:&signErr]) {
            cleanup(); if (err) *err = signErr; return nil;
        }
    }

    // 5) place everything as root.
    if (![TBTweakTools mkdirP:frameworksDir error:&signErr]) { cleanup(); if (err) *err = signErr; return nil; }
    NSString *dstDylib = [frameworksDir stringByAppendingPathComponent:leafname];
    [TBTweakTools remove:dstDylib error:nil];
    if (![TBTweakTools copyFrom:stagedDylib to:dstDylib error:&signErr]) { cleanup(); if (err) *err = signErr; return nil; }
    // Resource bundles (e.g. YTLite.bundle) go at the APP BUNDLE ROOT, exactly
    // like TrollFools' injectBundles (bundleURL.appendingPathComponent(name)).
    // Tweaks resolve their bundle via [NSBundle mainBundle].bundlePath + name,
    // so placing it in Frameworks/ made YTLite report "bundle missing".
    for (NSString *b in extractedBundles) {
        NSString *dstB = [appDir stringByAppendingPathComponent:b.lastPathComponent];
        [TBTweakTools remove:dstB error:nil];
        if ([TBTweakTools copyFrom:b to:dstB error:NULL]) {
            [TBTweakTools chownRoot:dstB error:nil];
        }
    }
    // Dependency dylibs / frameworks the main dylib links — placed in
    // Frameworks/ (resolves @rpath/@loader_path references). Signed like any
    // injected binary so they pass CoreTrust. Install names referencing an
    // absolute rootless path (/var/jb/...) still won't resolve on TrollStore,
    // but @rpath/@loader_path deps (the common case) now load.
    for (NSString *dep in extractedDeps) {
        NSString *dstDep = [frameworksDir stringByAppendingPathComponent:dep.lastPathComponent];
        [TBTweakTools remove:dstDep error:nil];
        if ([TBTweakTools copyFrom:dep to:dstDep error:NULL]) {
            NSString *depBin = dstDep;
            if ([dep.pathExtension.lowercaseString isEqualToString:@"framework"]) {
                depBin = [dstDep stringByAppendingPathComponent:
                          [dep.lastPathComponent stringByDeletingPathExtension]];
            }
            [TFCodesign signInjectedDylibAtPath:depBin teamID:teamID error:nil];
            [TBTweakTools chownRoot:dstDep error:nil];
        }
    }
    if (stagedSubstrate) {
        NSString *dstFw = [frameworksDir stringByAppendingPathComponent:@"CydiaSubstrate.framework"];
        if (![fm fileExistsAtPath:dstFw]) {
            if (![TBTweakTools copyFrom:stagedSubstrate to:dstFw error:&signErr]) { cleanup(); if (err) *err = signErr; return nil; }
            [TBTweakTools chownRoot:dstFw error:nil];
        }
    }
    if (![TBTweakTools copyFrom:stagedExec to:targetMachO error:&signErr]) { cleanup(); if (err) *err = signErr; return nil; }
    [TBTweakTools chownRoot:dstDylib error:nil];
    [TBTweakTools chownRoot:targetMachO error:nil];
    cleanup();

    NSMutableDictionary *reg = tfReadRegistry();
    NSMutableArray *list = [(reg[bundleId] ?: @[]) mutableCopy];
    if (![list containsObject:leafname]) [list addObject:leafname];
    reg[bundleId] = list;
    tfWriteRegistry(reg);

    // Record exactly which files this patch dropped into the app, for display.
    NSMutableArray *manifest = [NSMutableArray arrayWithObject:
        [@"Frameworks/" stringByAppendingString:leafname]];
    for (NSString *b in extractedBundles) [manifest addObject:b.lastPathComponent]; // app root
    for (NSString *d in extractedDeps)
        [manifest addObject:[@"Frameworks/" stringByAppendingString:d.lastPathComponent]];
    if (stagedSubstrate) [manifest addObject:@"Frameworks/CydiaSubstrate.framework"];
    tfSetFilesFor(bundleId, leafname, manifest);

    // Persist the original source so an app update can be auto-repaired at
    // launch (see reinjectAllIfNeeded). Best-effort — never fails the inject.
    if (origSrc.length && [fm fileExistsAtPath:origSrc]) {
        NSString *pdir = tfPersistDir(bundleId, leafname);
        // When re-injecting from the persisted copy (reinjectAllIfNeeded),
        // origSrc already lives INSIDE pdir — wiping pdir here would delete the
        // very file we then try to copy, so the persisted source would be lost
        // after the first app-update repair. Only (re)persist when the source
        // comes from outside pdir.
        if (![origSrc hasPrefix:[pdir stringByAppendingString:@"/"]]) {
            [fm removeItemAtPath:pdir error:nil];
            if ([fm createDirectoryAtPath:pdir withIntermediateDirectories:YES attributes:nil error:nil]) {
                [fm copyItemAtPath:origSrc
                            toPath:[pdir stringByAppendingPathComponent:origSrc.lastPathComponent]
                             error:nil];
            }
        }
    }

    [self kickLaunchServicesForApp:bundleId];
    return leafname;
}

// Repair injections wiped by an app update. For every registered injection
// whose dylib is no longer present in the app's Frameworks/, re-run the inject
// from the persisted original source. Safe to call on every TrollBox launch;
// it only touches apps whose injection actually went missing. Slow (re-signs),
// so callers should run it off the main thread.
+ (void)reinjectAllIfNeeded {
    NSDictionary *reg = tfReadRegistry();
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *bundleId in reg.allKeys) {
        NSArray *leafs = reg[bundleId];
        if (![leafs isKindOfClass:[NSArray class]]) continue;
        NSString *appDir = [self appDirForBundleId:bundleId];
        if (!appDir) continue;   // app uninstalled — leave the registry for now
        NSString *fwDir = [appDir stringByAppendingPathComponent:@"Frameworks"];
        for (NSString *leaf in leafs) {
            if (![leaf isKindOfClass:[NSString class]]) continue;
            if ([fm fileExistsAtPath:[fwDir stringByAppendingPathComponent:leaf]]) continue; // intact
            NSString *pdir = tfPersistDir(bundleId, leaf);
            NSString *src = nil;
            for (NSString *f in [fm contentsOfDirectoryAtPath:pdir error:nil]) {
                if (![f hasPrefix:@"."]) { src = [pdir stringByAppendingPathComponent:f]; break; }
            }
            if (src) [self injectDylibAtPath:src intoAppID:bundleId error:nil];
        }
    }
}

+ (BOOL)ejectDylibLeaf:(NSString *)leafname
             fromAppID:(NSString *)bundleId
                 error:(NSError **)err {
    NSString *appDir = [self appDirForBundleId:bundleId];
    if (!appDir) { if (err) *err = TIErr(@"Target app's bundle URL couldn't be resolved."); return NO; }
    NSString *execName = [self executableNameInApp:appDir];
    if (!execName) { if (err) *err = TIErr(@"Target app has no CFBundleExecutable in Info.plist."); return NO; }
    NSString *execPath = [appDir stringByAppendingPathComponent:execName];
    NSString *frameworksDir = [appDir stringByAppendingPathComponent:@"Frameworks"];
    NSString *dylibPath = [frameworksDir stringByAppendingPathComponent:leafname];
    NSString *teamID = [self teamIDForBundleId:bundleId];

    NSString *loadName = [@"@executable_path/Frameworks/" stringByAppendingString:leafname];
    NSString *rpathName = [@"@rpath/" stringByAppendingString:leafname];

    // Find the Mach-O that actually carries this tweak's load command — it may
    // be the main executable or (the usual case now) one of the frameworks.
    NSString *targetMachO = nil;
    for (NSString *cand in [self candidateMachOsInApp:appDir execPath:execPath]) {
        NSArray *refs = [TFMachO dylibReferencesInMachOAtPath:cand error:nil];
        if ([refs containsObject:loadName] || [refs containsObject:rpathName]) {
            targetMachO = cand; break;
        }
    }

    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *work = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [@"tbejc-" stringByAppendingString:[[NSUUID UUID] UUIDString]]];
    [fm createDirectoryAtPath:work withIntermediateDirectories:YES attributes:nil error:nil];
    void (^cleanup)(void) = ^{ [fm removeItemAtPath:work error:nil]; };

    // The load command is already gone (or we never tracked where): just drop
    // the dylib file and the registry entry so the UI reflects reality.
    if (!targetMachO) {
        [TBTweakTools remove:dylibPath error:nil];
        [fm removeItemAtPath:tfPersistDir(bundleId, leafname) error:nil];
        tfClearFilesFor(bundleId, leafname);
        NSMutableDictionary *reg = tfReadRegistry();
        NSMutableArray *list = [(reg[bundleId] ?: @[]) mutableCopy];
        [list removeObject:leafname];
        if (list.count) reg[bundleId] = list; else [reg removeObjectForKey:bundleId];
        tfWriteRegistry(reg);
        cleanup();
        [self kickLaunchServicesForApp:bundleId];
        return YES;
    }

    BOOL targetIsMainExec = [targetMachO isEqualToString:execPath];
    NSString *targetLeaf = targetMachO.lastPathComponent;
    NSString *tbBackup = [targetMachO stringByAppendingPathExtension:@"tbbackup"];

    // Last-resort fallback: restore the pristine target binary from its backup.
    // Since every injection for an app goes into the same target, this yields a
    // clean, launchable binary; we then strip all our dylib files + registry.
    BOOL (^restoreFromBackup)(void) = ^BOOL{
        if (![fm fileExistsAtPath:tbBackup]) return NO;
        if (![TBTweakTools copyFrom:tbBackup to:targetMachO error:NULL]) return NO;
        [TBTweakTools chownRoot:targetMachO error:nil];
        for (NSString *leaf in [self injectedDylibLeafsForAppID:bundleId]) {
            [TBTweakTools remove:[frameworksDir stringByAppendingPathComponent:leaf] error:nil];
        }
        [TBTweakTools remove:dylibPath error:nil];
        [TBTweakTools remove:tbBackup error:nil];
        [fm removeItemAtPath:[tfPersistRoot() stringByAppendingPathComponent:bundleId] error:nil];
        NSMutableDictionary *reg0 = tfReadRegistry();
        [reg0 removeObjectForKey:bundleId];
        tfWriteRegistry(reg0);
        NSMutableDictionary *freg = tfReadFilesReg();
        [freg removeObjectForKey:bundleId];
        tfWriteFilesReg(freg);
        return YES;
    };

    // Primary path — per-asset eject (TrollFools): pull only THIS dylib's load
    // command out of the target, re-sign, leave other injections in place.
    NSString *stagedExec = [work stringByAppendingPathComponent:targetLeaf];
    NSError *e = nil;
    if (![TBTweakTools copyFrom:targetMachO to:stagedExec error:&e] ||
        ![TBTweakTools chownMobile:stagedExec error:&e]) {
        if (restoreFromBackup()) { cleanup(); [self kickLaunchServicesForApp:bundleId]; return YES; }
        cleanup(); if (err) *err = e; return NO;
    }
    [fm setAttributes:@{NSFilePosixPermissions:@0644} ofItemAtPath:stagedExec error:nil];

    NSUInteger n = [TFMachO removeDylibReference:loadName fromMachOAtPath:stagedExec error:nil];
    if (n == 0) {
        [TFMachO removeDylibReference:rpathName fromMachOAtPath:stagedExec error:nil];
    }

    BOOL signedOK;
    if (targetIsMainExec) {
        NSString *entPath = nil, *entXML = nil;
        if ([TBTweakTools runTool:@"ldid" args:@[@"-e", execPath] stdOut:&entXML stdErr:NULL] == 0 &&
            [entXML containsString:@"<plist"]) {
            entPath = [work stringByAppendingPathComponent:@"ent.plist"];
            [entXML writeToFile:entPath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        }
        signedOK = [TFCodesign signMainExecutableAtPath:stagedExec entitlements:entPath teamID:teamID error:&e];
    } else {
        signedOK = [TFCodesign signInjectedDylibAtPath:stagedExec teamID:teamID error:&e];
    }
    if (!signedOK || ![TBTweakTools copyFrom:stagedExec to:targetMachO error:&e]) {
        if (restoreFromBackup()) { cleanup(); [self kickLaunchServicesForApp:bundleId]; return YES; }
        cleanup(); if (err) *err = e; return NO;
    }
    [TBTweakTools chownRoot:targetMachO error:nil];
    [TBTweakTools remove:dylibPath error:nil];
    [fm removeItemAtPath:tfPersistDir(bundleId, leafname) error:nil];
    cleanup();
    tfClearFilesFor(bundleId, leafname);

    NSMutableDictionary *reg = tfReadRegistry();
    NSMutableArray *list = [(reg[bundleId] ?: @[]) mutableCopy];
    [list removeObject:leafname];
    if (list.count) {
        reg[bundleId] = list;
    } else {
        // Last injection gone — drop the registry entry and the now-useless
        // target backup so we don't keep a full copy around.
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
    // Best-effort uicache — only if it actually exists (jailbreak/Procursus
    // tooling). It is NOT present on stock iOS, where the LSApplicationWorkspace
    // reregister above is the real refresh; spawning a missing path is a no-op
    // we skip rather than fire blindly.
    NSString *appDir = [self appDirForBundleId:bundleId] ?: @"";
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *uic in @[ @"/var/jb/usr/bin/uicache", @"/usr/bin/uicache" ]) {
        if ([fm isExecutableFileAtPath:uic]) {
            [TBProcessUtils rootSpawn:uic args:@[@"-p", appDir] stdOut:NULL stdErr:NULL];
            break;
        }
    }
}

@end
