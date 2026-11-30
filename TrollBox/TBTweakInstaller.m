#import "TBTweakInstaller.h"
#import "TBBootstrapDetect.h"
#import "TBProcessUtils.h"

@implementation TBTweakInstaller

+ (NSString *)dynamicLibrariesDir {
    NSString *jb = [TBBootstrapDetect jbrootPath] ?: @"/var/jb";
    return [jb stringByAppendingPathComponent:@"Library/MobileSubstrate/DynamicLibraries"];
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
    NSString *src = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:leaf];
    NSString *dir = [self dynamicLibrariesDir];
    NSString *dst = [dir stringByAppendingPathComponent:leaf];
    NSString *plistDst = [[dst stringByDeletingPathExtension] stringByAppendingPathExtension:@"plist"];

    // Filter plist, staged in our tmp dir then copied as root.
    NSDictionary *filter = @{ @"Filter": @{ @"Bundles": bundles } };
    NSString *tmpPlist = [NSTemporaryDirectory() stringByAppendingPathComponent:
                          [[leaf stringByDeletingPathExtension] stringByAppendingPathExtension:@"plist"]];
    if (![filter writeToFile:tmpPlist atomically:YES]) {
        if (error) *error = [self err:@"Could not write the tweak filter plist." code:2];
        return NO;
    }

    NSString *e = nil;
    [self spawn:@"mkdir" args:@[@"-p", dir] errOut:NULL];
    int rc = [self spawn:@"cp" args:@[@"-f", src, dst] errOut:&e];
    if (rc != 0) {
        if (error) *error = [self err:[NSString stringWithFormat:@"cp %@ → %@ failed (exit %d)\n%@", src, dst, rc, e ?: @""] code:3];
        return NO;
    }
    rc = [self spawn:@"cp" args:@[@"-f", tmpPlist, plistDst] errOut:&e];
    if (rc != 0) {
        if (error) *error = [self err:[NSString stringWithFormat:@"cp %@ failed (exit %d)\n%@", plistDst, rc, e ?: @""] code:4];
        return NO;
    }
    [self spawn:@"chmod" args:@[@"644", dst, plistDst] errOut:NULL];
    [[NSFileManager defaultManager] removeItemAtPath:tmpPlist error:nil];
    return YES;
}

+ (BOOL)removeDylibLeaf:(NSString *)leaf error:(NSError **)error {
    NSString *dst = [[self dynamicLibrariesDir] stringByAppendingPathComponent:leaf];
    NSString *plistDst = [[dst stringByDeletingPathExtension] stringByAppendingPathExtension:@"plist"];
    NSString *e = nil;
    int rc = [self spawn:@"rm" args:@[@"-f", dst, plistDst] errOut:&e];
    if (rc != 0) {
        if (error) *error = [self err:[NSString stringWithFormat:@"rm failed (exit %d)\n%@", rc, e ?: @""] code:5];
        return NO;
    }
    return YES;
}

+ (BOOL)isInstalled:(NSString *)leaf {
    return [[NSFileManager defaultManager] fileExistsAtPath:
            [[self dynamicLibrariesDir] stringByAppendingPathComponent:leaf]];
}

+ (NSArray<NSString *> *)installedLeafs {
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *leaf in @[@"libClearShotHook.dylib", @"libClearAllHook.dylib"]) {
        if ([self isInstalled:leaf]) [out addObject:leaf];
    }
    return out;
}

@end
