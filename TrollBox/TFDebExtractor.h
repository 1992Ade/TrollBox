// TFDebExtractor — pull the .dylib(s) and .bundle(s) out of a Debian package
// (.deb) or a .zip, so the Tweaks flow can inject a tweak the user picked as
// a package instead of a bare .dylib. Mirrors TrollFools' preprocessAssets.
//
// A .deb is an `ar` archive whose data.tar.{gz,xz,lzma,bz2,zst} holds the
// filesystem; a .zip is a plain archive. Both are read with the system
// libarchive (dlopen'd), which handles ar + tar + every common compression,
// so no decompressor is reimplemented here. Extraction is unprivileged —
// everything lands in a dir the app owns.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface TFDebExtractor : NSObject

// YES if the path looks like a package we can crack open (.deb / .zip).
+ (BOOL)isPackagePath:(NSString *)path;

// Extract a .deb/.zip into `dir`. On success returns the extracted top-level
// items (absolute paths under `dir`): the .dylib files first, then any
// .bundle directories. Returns nil and sets `err` on failure.
+ (nullable NSArray<NSString *> *)extractPackageAtPath:(NSString *)packagePath
                                                 toDir:(NSString *)dir
                                                 error:(NSError **)err;

@end

NS_ASSUME_NONNULL_END
