#import "TBBootstrapDetect.h"
#import <sys/stat.h>
#import <unistd.h>

// Known marker paths that indicate a Bootstrap-class install is present
// on the device. Any ONE of them being readable from our sandbox is a
// positive detection.
//
// Reference (from inspecting Dopamine-roothide 3.0.13's own binary):
//   /.installed_dopamine        Dopamine-roothide install marker
//   /.installed_palera1n        palera1n install marker
//   /.bootstrapped              generic Bootstrap marker (roothide)
//   /.thebootstrapped           TheBootstrapped variant
//   /var/jb/basebin/.version-roothide   roothide Bootstrap basebin
//   /var/jb/basebin/.version    non-roothide Bootstrap basebin
//   /var/jb/basebin/bootstrapd  the Bootstrap daemon itself
//   /var/jb/usr/bin             userland Bootstrap installs tools here
//   /var/jb                     fallback: the jbroot symlink directory
//
// On roothide variants (Dopamine-roothide, Bootstrap-roothide) the real
// jbroot is a random-suffixed directory; /var/jb is usually a symlink
// to it so tooling that expects /var/jb still works.
static NSArray<NSString *> *TBBootstrapMarkers(void) {
    return @[
        @"/.installed_dopamine",
        @"/.installed_palera1n",
        @"/.bootstrapped",
        @"/.thebootstrapped",
        @"/var/jb/basebin/.version-roothide",
        @"/var/jb/basebin/.version",
        @"/var/jb/basebin/bootstrapd",
        @"/var/jb/usr/bin",
        @"/var/jb",
    ];
}

@implementation TBBootstrapDetect

+ (BOOL)pathExists:(NSString *)p {
    struct stat st;
    return lstat([p fileSystemRepresentation], &st) == 0;
}

+ (BOOL)isInstalled {
    for (NSString *p in TBBootstrapMarkers()) {
        if ([self pathExists:p]) return YES;
    }
    return NO;
}

// If we can identify WHICH variant is installed, callers (like the
// diagnostic bundle) can display it. Checks are ordered so the most
// specific marker wins.
+ (NSString *)installedVariant {
    if ([self pathExists:@"/.installed_dopamine"]
     || [self pathExists:@"/var/jb/basebin/.version-roothide"]) {
        return @"Dopamine-roothide";
    }
    if ([self pathExists:@"/.installed_palera1n"]) {
        return @"palera1n";
    }
    if ([self pathExists:@"/var/jb/basebin/bootstrapd"]
     || [self pathExists:@"/.bootstrapped"]
     || [self pathExists:@"/.thebootstrapped"]) {
        return @"Bootstrap";
    }
    if ([self pathExists:@"/var/jb/usr/bin"]
     || [self pathExists:@"/var/jb"]) {
        return @"Unknown jbroot";
    }
    return nil;
}

+ (NSString *)detectionReport {
    NSMutableString *s = [NSMutableString string];
    for (NSString *p in TBBootstrapMarkers()) {
        [s appendFormat:@"  %@ %@\n",
         [self pathExists:p] ? @"✅" : @"❌",
         p];
    }
    NSString *variant = [self installedVariant];
    [s appendFormat:@"\n  Variant: %@\n", variant ?: @"(not detected)"];
    return s;
}

+ (NSString *)requirementMessage {
    return @"Requires a Bootstrap-class install (Dopamine-roothide, "
           @"roothide Bootstrap, palera1n …). Install one of these "
           @"and re-open TrollBox to activate the feature.";
}

@end
