#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Installs TrollBox's hook dylibs as regular jailbreak tweaks:
//   <jbroot>/Library/MobileSubstrate/DynamicLibraries/<name>.dylib
//   <jbroot>/Library/MobileSubstrate/DynamicLibraries/<name>.plist  (filter)
// The jailbreak's tweak loader (ElleKit / TweakLoader) injects them on the
// next launch of the filtered processes. Requires an active jailbreak
// (TBBootstrapDetect isActive) — stock iOS can't modify SpringBoard.
@interface TBTweakInstaller : NSObject

+ (NSString *)dynamicLibrariesDir;

// `leaf` is the dylib file name inside TrollBox.app (e.g. libClearShotHook.dylib).
// `bundles` is the tweak filter (e.g. @[@"com.apple.springboard"] or @[@"com.apple.UIKit"]).
+ (BOOL)installDylibLeaf:(NSString *)leaf
           filterBundles:(NSArray<NSString *> *)bundles
                   error:(NSError **)error;

+ (BOOL)removeDylibLeaf:(NSString *)leaf error:(NSError **)error;

+ (BOOL)isInstalled:(NSString *)leaf;

// Leaves of every TrollBox tweak currently installed.
+ (NSArray<NSString *> *)installedLeafs;

@end

NS_ASSUME_NONNULL_END
