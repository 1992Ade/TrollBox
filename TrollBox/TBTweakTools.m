#import "TBTweakTools.h"
#import "TBProcessUtils.h"

@implementation TBTweakTools

// The tools live at the app bundle ROOT (next to the main executable and the
// killall helper), like TrollFools, so TrollStore signs and entitles them at
// install — in a subfolder AMFI refused to spawn them (ldid rc=-1).
+ (NSString *)toolsDir {
    return [[NSBundle mainBundle] bundlePath];
}

// Tweaks is TrollStore-only, like TrollFools: always the bundled tools,
// never the jailbreak's.
+ (NSString *)toolPath:(NSString *)name {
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
