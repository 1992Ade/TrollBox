#import "TBTweakTools.h"
#import "TBProcessUtils.h"
#import "TBBootstrapDetect.h"

@implementation TBTweakTools

+ (NSString *)toolsDir {
    return [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"TweakTools"];
}

// On a jailbroken device, the jailbreak's own binaries (ldid, cp, mkdir,
// chown, rm, mv in <jbroot>/usr/bin or /bin) are already valid to AMFI, so
// posix_spawn runs them. The bundled TrollFools binaries are ad-hoc signed
// and AMFI can refuse to spawn them — that's the "ldid rc=-1" on roothide.
// Prefer the jailbreak's tool when present; fall back to the bundled one
// (the TrollStore-only path for non-jailbroken devices).
+ (NSString *)jailbreakToolPath:(NSString *)name {
    NSString *jb = [TBBootstrapDetect jbrootPath];
    if (!jb) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *d in @[@"usr/bin", @"bin", @"usr/local/bin"]) {
        NSString *p = [[jb stringByAppendingPathComponent:d] stringByAppendingPathComponent:name];
        if ([fm isExecutableFileAtPath:p]) return p;
    }
    return nil;
}

+ (NSString *)toolPath:(NSString *)name {
    NSString *jbTool = [self jailbreakToolPath:name];
    if (jbTool) return jbTool;

    NSString *p = [[self toolsDir] stringByAppendingPathComponent:name];
    // iOS 15 ships a dedicated cp-15 / mv-15 in TrollFools; prefer it.
    if (([name isEqualToString:@"cp"] || [name isEqualToString:@"mv"])) {
        if (@available(iOS 16, *)) { /* use plain */ }
        else {
            NSString *v = [[self toolsDir] stringByAppendingPathComponent:
                           [name stringByAppendingString:@"-15"]];
            if ([[NSFileManager defaultManager] isExecutableFileAtPath:v]) return v;
        }
    }
    return [[NSFileManager defaultManager] isExecutableFileAtPath:p] ? p : nil;
}

+ (NSString *)cydiaSubstrateFrameworkPath {
    NSString *p = [[self toolsDir] stringByAppendingPathComponent:@"CydiaSubstrate.framework"];
    return [[NSFileManager defaultManager] fileExistsAtPath:p] ? p : nil;
}

+ (int)runTool:(NSString *)name
          args:(NSArray<NSString *> *)args
        stdOut:(NSString *_Nullable *_Nullable)outp
        stdErr:(NSString *_Nullable *_Nullable)errp {
    NSString *tool = [self toolPath:name];
    if (!tool) {
        if (errp) *errp = [NSString stringWithFormat:@"%@ not found in TweakTools", name];
        return -1;
    }
    return [TBProcessUtils rootSpawn:tool args:args stdOut:outp stdErr:errp];
}

+ (NSError *)err:(NSString *)m rc:(int)rc detail:(NSString *)d {
    return [NSError errorWithDomain:@"TBTweakTools" code:(rc ?: 1)
        userInfo:@{NSLocalizedDescriptionKey:
            [NSString stringWithFormat:@"%@%@", m, d.length ? [@"\n" stringByAppendingString:d] : @""]}];
}

+ (BOOL)mkdirP:(NSString *)dir error:(NSError **)error {
    NSString *e = nil;
    int rc = [self runTool:@"mkdir" args:@[@"-p", dir] stdOut:NULL stdErr:&e];
    if (rc != 0) { if (error) *error = [self err:@"mkdir failed" rc:rc detail:e]; return NO; }
    return YES;
}

+ (BOOL)copyFrom:(NSString *)src to:(NSString *)dst error:(NSError **)error {
    NSString *e = nil;
    int rc = [self runTool:@"cp" args:@[@"-a", @"-f", src, dst] stdOut:NULL stdErr:&e];
    if (rc != 0) { if (error) *error = [self err:@"cp failed" rc:rc detail:e]; return NO; }
    return YES;
}

+ (BOOL)remove:(NSString *)path error:(NSError **)error {
    NSString *e = nil;
    int rc = [self runTool:@"rm" args:@[@"-rf", path] stdOut:NULL stdErr:&e];
    if (rc != 0) { if (error) *error = [self err:@"rm failed" rc:rc detail:e]; return NO; }
    return YES;
}

+ (BOOL)chownRoot:(NSString *)path error:(NSError **)error {
    NSString *e = nil;
    int rc = [self runTool:@"chown" args:@[@"-R", @"0:0", path] stdOut:NULL stdErr:&e];
    if (rc != 0) { if (error) *error = [self err:@"chown root failed" rc:rc detail:e]; return NO; }
    return YES;
}

+ (BOOL)chownMobile:(NSString *)path error:(NSError **)error {
    NSString *e = nil;
    int rc = [self runTool:@"chown" args:@[@"-R", @"501:501", path] stdOut:NULL stdErr:&e];
    if (rc != 0) { if (error) *error = [self err:@"chown mobile failed" rc:rc detail:e]; return NO; }
    return YES;
}

@end
