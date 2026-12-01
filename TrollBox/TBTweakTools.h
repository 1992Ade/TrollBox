#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// TrollFools' own binaries, shipped inside TrollBox.app/TweakTools and run
// as root by TrollBox. Because TrollBox is a plain TrollStore app (not a
// jailbroken process), these children are not subject to roothide's path
// handling, so they read our staging files and write the target app's
// root-owned Frameworks directory reliably — which the "no permission for
// Frameworks" error on the previous build was about.
@interface TBTweakTools : NSObject

// Absolute path of a bundled tool (cp, mkdir, chown, rm, mv, ldid,
// ct_bypass, insert_dylib, install_name_tool, optool), or nil if missing.
+ (nullable NSString *)toolPath:(NSString *)name;

// TrollBox.app/TweakTools
+ (NSString *)toolsDir;

// Path of the shipped CydiaSubstrate.framework (unzipped at build time).
+ (nullable NSString *)cydiaSubstrateFrameworkPath;

// Run a bundled tool as root. Returns exit code (-1 on spawn failure);
// stdout/stderr optional.
+ (int)runTool:(NSString *)name
          args:(NSArray<NSString *> *)args
        stdOut:(NSString *_Nullable *_Nullable)outp
        stdErr:(NSString *_Nullable *_Nullable)errp;

// Root file ops via the bundled coreutils.
+ (BOOL)mkdirP:(NSString *)dir error:(NSError **)error;
+ (BOOL)copyFrom:(NSString *)src to:(NSString *)dst error:(NSError **)error;   // cp -a
+ (BOOL)remove:(NSString *)path error:(NSError **)error;                        // rm -rf
+ (BOOL)chownRoot:(NSString *)path error:(NSError **)error;                     // chown -R 0:0
+ (BOOL)chownMobile:(NSString *)path error:(NSError **)error;                   // chown -R 501:501

@end

NS_ASSUME_NONNULL_END
