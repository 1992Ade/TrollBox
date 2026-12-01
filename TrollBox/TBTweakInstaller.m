#import "TBTweakInstaller.h"
#import "TBBootstrapDetect.h"
#import "TBProcessUtils.h"

@implementation TBTweakInstaller

// Where the active jailbreak's injector looks for tweaks. roothide Dopamine
// (and standard Dopamine) use ElleKit, which scans <jbroot>/usr/lib/TweakInject.
// The legacy <jbroot>/Library/MobileSubstrate/DynamicLibraries only works when
// the bootstrap made a compat symlink to TweakInject — not guaranteed — which
// is why tweaks copied there installed but never loaded. Prefer TweakInject.
+ (NSString *)tweakInjectDir { return @"usr/lib/TweakInject"; }
+ (NSString *)legacyDynDir  { return @"Library/MobileSubstrate/DynamicLibraries"; }

+ (NSString *)dynamicLibrariesDir {
    NSString *jb = [TBBootstrapDetect jbrootPath] ?: @"/var/jb";
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *ti = [jb stringByAppendingPathComponent:[self tweakInjectDir]];
    NSString *dl = [jb stringByAppendingPathComponent:[self legacyDynDir]];
    // Prefer whichever the bootstrap actually provides; default to TweakInject
    // (the modern ElleKit location) when neither exists yet so we create it.
    if ([fm fileExistsAtPath:ti]) return ti;
    if ([fm fileExistsAtPath:dl]) return dl;
    return ti;
}

// Every directory a tweak of ours might live in, for isInstalled / remove.
+ (NSArray<NSString *> *)allInjectDirs {
    NSString *jb = [TBBootstrapDetect jbrootPath] ?: @"/var/jb";
    return @[ [jb stringByAppendingPathComponent:[self tweakInjectDir]],
              [jb stringByAppendingPathComponent:[self legacyDynDir]] ];
}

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
    NSString *dir = [self dynamicLibrariesDir];
    NSString *dst = [dir stringByAppendingPathComponent:leaf];
    NSString *plistDst = [dir stringByAppendingPathComponent:
                          [stem stringByAppendingPathExtension:@"plist"]];

    NSString *e = nil;
    [self spawn:@"mkdir" args:@[@"-p", dir] errOut:NULL];

    int rc = [self spawn:@"cp" args:@[@"-f", src, dst] errOut:&e];
    if (rc != 0) {
        if (error) *error = [self err:[NSString stringWithFormat:@"cp %@ → %@ failed (exit %d)\n%@", src, dst, rc, e ?: @""] code:3];
        return NO;
    }

    // Prefer the shipped filter plist; if it's somehow missing from the
    // bundle, build one from `bundles` directly at the destination via a
    // root write helper (plutil-free) so install still succeeds.
    if ([[NSFileManager defaultManager] fileExistsAtPath:plistSrc]) {
        rc = [self spawn:@"cp" args:@[@"-f", plistSrc, plistDst] errOut:&e];
        if (rc != 0) {
            if (error) *error = [self err:[NSString stringWithFormat:@"cp %@ failed (exit %d)\n%@", plistDst, rc, e ?: @""] code:4];
            return NO;
        }
    } else {
        if (![self writeFilterPlistBundles:bundles toJBRootPath:plistDst error:error]) return NO;
    }

    [self spawn:@"chmod" args:@[@"644", dst, plistDst] errOut:NULL];
    return YES;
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
                             @"libBadgeColorHook.dylib"]) {
        if ([self isInstalled:leaf]) [out addObject:leaf];
    }
    return out;
}

@end
