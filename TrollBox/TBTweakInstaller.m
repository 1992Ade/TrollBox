#import "TBTweakInstaller.h"
#import "TBBootstrapDetect.h"
#import "TBProcessUtils.h"
#import "TFCodesign.h"

@implementation TBTweakInstaller

// Tweak-injection folders, per injector:
//  • ElleKit (Dopamine, roothide Dopamine, palera1n/ElleKit) scans
//    <jbroot>/usr/lib/TweakInject — created by ElleKit at its first install.
//  • Substrate/Substitute scan <jbroot>/Library/MobileSubstrate/DynamicLibraries.
// We install into BOTH (creating them) so a tweak loads whichever injector the
// device uses; the irrelevant copy is simply ignored by the other injector.
+ (NSString *)tweakInjectDir { return @"usr/lib/TweakInject"; }
+ (NSString *)legacyDynDir  { return @"Library/MobileSubstrate/DynamicLibraries"; }

+ (NSString *)jbroot { return [TBBootstrapDetect jbrootPath] ?: @"/var/jb"; }

// Both absolute install targets. Kept for install / isInstalled / remove.
+ (NSArray<NSString *> *)allInjectDirs {
    NSString *jb = [self jbroot];
    return @[ [jb stringByAppendingPathComponent:[self tweakInjectDir]],
              [jb stringByAppendingPathComponent:[self legacyDynDir]] ];
}

// Back-compat for callers (diagnostics) that asked for a single dir.
+ (NSString *)dynamicLibrariesDir { return [self allInjectDirs].firstObject; }

// Which tweak injector is actually present. "Jailbreak active" is not enough —
// without an injector loaded into processes, no tweak runs. nil = none found.
+ (NSString *)detectedInjector {
    if (![TBBootstrapDetect isActive]) return nil;
    NSString *jb = [self jbroot];
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL ellekit = [fm fileExistsAtPath:[jb stringByAppendingPathComponent:[self tweakInjectDir]]]
                || [fm fileExistsAtPath:[jb stringByAppendingPathComponent:@"usr/lib/libellekit.dylib"]];
    if (ellekit) return @"ElleKit";
    BOOL substrate = [fm fileExistsAtPath:[jb stringByAppendingPathComponent:@"usr/lib/libsubstrate.dylib"]]
                  || [fm fileExistsAtPath:[jb stringByAppendingPathComponent:@"Library/MobileSubstrate/MobileSubstrate.dylib"]];
    if (substrate) return @"Substrate";
    return nil;
}

+ (BOOL)injectorAvailable { return [self detectedInjector] != nil; }

+ (NSError *)err:(NSString *)msg code:(NSInteger)code {
    return [NSError errorWithDomain:@"TBTweakInstaller" code:code
                           userInfo:@{NSLocalizedDescriptionKey: msg}];
}

+ (int)spawn:(NSString *)tool args:(NSArray *)args errOut:(NSString **)errOut {
    NSString *o = nil, *e = nil;
    int rc = [TBProcessUtils rootSpawn:[TBBootstrapDetect jbTool:tool] args:args stdOut:&o stdErr:&e];
    if (errOut) *errOut = e;
    return rc;
}

+ (BOOL)installDylibLeaf:(NSString *)leaf
           filterBundles:(NSArray<NSString *> *)bundles
                   error:(NSError **)error {
    if (![TBBootstrapDetect isActive]) {
        if (error) *error = [self err:[TBBootstrapDetect requirementMessage] code:1];
        return NO;
    }
    if (![self injectorAvailable]) {
        if (error) *error = [self err:@"No tweak injector found. A jailbreak alone "
            @"doesn't load tweaks — install ElleKit (or any tweak from Sileo/your "
            @"package manager, which pulls it in), then try again." code:8];
        return NO;
    }
    NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
    NSString *stem = [leaf stringByDeletingPathExtension];
    NSString *src = [bundlePath stringByAppendingPathComponent:leaf];
    // The filter .plist is pre-generated at build time and shipped next to
    // the dylib inside TrollBox.app (see Makefile). We cp it straight from
    // the bundle, NOT from a staged /var/tmp copy: under roothide the
    // jailbreak's cp sees a virtualised /var/tmp that doesn't match where
    // an un-jailbroken app writes, so staging there fails with
    // "No such file or directory" (the 2.1.0 bug). The app bundle path is
    // a real, non-virtualised path that the jailbreak's cp reads fine —
    // that's why the dylib copy already worked.
    NSString *plistSrc = [bundlePath stringByAppendingPathComponent:
                          [stem stringByAppendingPathExtension:@"plist"]];
    NSString *plistLeaf = [stem stringByAppendingPathExtension:@"plist"];
    BOOL haveShippedPlist = [[NSFileManager defaultManager] fileExistsAtPath:plistSrc];

    // Install into every injector folder (ElleKit's TweakInject + Substrate's
    // DynamicLibraries), creating each, so the tweak loads whichever injector
    // the device runs. At least one copy must succeed.
    NSString *e = nil;
    BOOL anyOK = NO;
    NSError *lastErr = nil;
    for (NSString *dir in [self allInjectDirs]) {
        NSString *dst = [dir stringByAppendingPathComponent:leaf];
        NSString *plistDst = [dir stringByAppendingPathComponent:plistLeaf];
        [self spawn:@"mkdir" args:@[@"-p", dir] errOut:NULL];
        int rc = [self spawn:@"cp" args:@[@"-f", src, dst] errOut:&e];
        if (rc != 0) {
            lastErr = [self err:[NSString stringWithFormat:@"cp %@ → %@ failed (exit %d)\n%@", src, dst, rc, e ?: @""] code:3];
            continue;
        }
        if (haveShippedPlist) {
            rc = [self spawn:@"cp" args:@[@"-f", plistSrc, plistDst] errOut:&e];
            if (rc != 0) { lastErr = [self err:[NSString stringWithFormat:@"cp %@ failed (exit %d)\n%@", plistDst, rc, e ?: @""] code:4]; continue; }
        } else {
            NSError *pe = nil;
            if (![self writeFilterPlistBundles:bundles toJBRootPath:plistDst error:&pe]) { lastErr = pe; continue; }
        }
        [self spawn:@"chmod" args:@[@"644", dst, plistDst] errOut:NULL];
        // Ad-hoc re-sign the installed dylib. The copy carries TrollStore's
        // bundle signature, which ElleKit on roothide does not treat as a
        // loadable tweak — a tweak is expected to be ad-hoc signed (what
        // Sileo's ldid -S does on install), which roothide's amfid patch
        // then accepts. Without this the dylib sits in TweakInject but the
        // injector skips it: "installed but not functional". Best-effort —
        // a sign failure is recorded but doesn't undo a good copy.
        NSError *se = nil;
        if (![TFCodesign signMachOAtPath:dst entitlementsPath:nil error:&se]) {
            lastErr = se ?: [self err:@"ad-hoc sign failed" code:9];
        }
        anyOK = YES;
    }
    if (!anyOK && error) *error = lastErr ?: [self err:@"no injector folder was writable" code:7];
    return anyOK;
}

// Fallback: write a MobileSubstrate filter plist at a jbroot path, as root,
// without a staging file the jailbreak tools can't see. We hand the XML to
// `tee` from the jailbreak so the write happens in the jailbreak's own
// filesystem view.
+ (BOOL)writeFilterPlistBundles:(NSArray<NSString *> *)bundles
                   toJBRootPath:(NSString *)plistDst
                          error:(NSError **)error {
    NSMutableString *items = [NSMutableString string];
    for (NSString *b in bundles) [items appendFormat:@"<string>%@</string>", b];
    NSString *xml = [NSString stringWithFormat:
        @"<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
        @"<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">"
        @"<plist version=\"1.0\"><dict><key>Filter</key><dict>"
        @"<key>Bundles</key><array>%@</array></dict></dict></plist>", items];
    // Our XML and bundle ids contain no single quotes, so single-quoting
    // both the content and the destination is safe. The whole write runs
    // from the jailbreak's sh so it lands in the jailbreak's FS view.
    NSString *cmd = [NSString stringWithFormat:@"printf '%%s' '%@' > '%@'", xml, plistDst];
    NSString *o = nil, *e = nil;
    int rc = [TBProcessUtils rootSpawn:[TBBootstrapDetect jbTool:@"sh"]
                                  args:@[@"-c", cmd] stdOut:&o stdErr:&e];
    if (rc != 0) {
        if (error) *error = [self err:[NSString stringWithFormat:@"writing filter plist failed (exit %d)\n%@", rc, e ?: @""] code:6];
        return NO;
    }
    return YES;
}

+ (BOOL)removeDylibLeaf:(NSString *)leaf error:(NSError **)error {
    NSString *stem = [leaf stringByDeletingPathExtension];
    NSMutableArray *paths = [NSMutableArray array];
    for (NSString *dir in [self allInjectDirs]) {
        [paths addObject:[dir stringByAppendingPathComponent:leaf]];
        [paths addObject:[dir stringByAppendingPathComponent:[stem stringByAppendingPathExtension:@"plist"]]];
    }
    NSString *e = nil;
    int rc = [self spawn:@"rm" args:[@[@"-f"] arrayByAddingObjectsFromArray:paths] errOut:&e];
    if (rc != 0) {
        if (error) *error = [self err:[NSString stringWithFormat:@"rm failed (exit %d)\n%@", rc, e ?: @""] code:5];
        return NO;
    }
    return YES;
}

+ (BOOL)isInstalled:(NSString *)leaf {
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *dir in [self allInjectDirs]) {
        if ([fm fileExistsAtPath:[dir stringByAppendingPathComponent:leaf]]) return YES;
    }
    return NO;
}

+ (NSArray<NSString *> *)installedLeafs {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *leaf in @[@"libClearShotHook.dylib", @"libClearAllHook.dylib",
                             @"libBadgeColorHook.dylib", @"libDetectHideHook.dylib"]) {
        if ([self isInstalled:leaf]) [out addObject:leaf];
    }
    return out;
}

@end
