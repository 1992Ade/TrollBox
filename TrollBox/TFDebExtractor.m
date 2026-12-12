#import "TFDebExtractor.h"
#import "TBL10n.h"
#import <dlfcn.h>
#import <sys/stat.h>

// ---------------------------------------------------------------------------
// Minimal libarchive binding, resolved at runtime. iOS ships libarchive at
// /usr/lib/libarchive.2.dylib; we dlopen it so there's no link-time dep.
// ---------------------------------------------------------------------------
#define AE_IFMT  0170000
#define AE_IFREG 0100000
#define AE_IFDIR 0040000
#define ARCHIVE_OK 0
#define ARCHIVE_EOF 1

typedef struct { void *h; BOOL ok;
    void*  (*read_new)(void);
    int    (*support_filter_all)(void*);
    int    (*support_format_all)(void*);
    int    (*open_filename)(void*, const char*, size_t);
    int    (*open_memory)(void*, const void*, size_t);
    int    (*next_header)(void*, void**);
    const char* (*entry_pathname)(void*);
    long long   (*entry_size)(void*);
    unsigned int(*entry_filetype)(void*);
    long   (*read_data)(void*, void*, size_t);
    int    (*read_free)(void*);
} LA;

static LA laLoad(void) {
    LA la; memset(&la, 0, sizeof(la));
    const char *paths[] = {
        "/usr/lib/libarchive.2.dylib", "libarchive.2.dylib",
        "/usr/lib/libarchive.dylib",   "libarchive.dylib",
    };
    for (size_t i = 0; i < sizeof(paths)/sizeof(paths[0]) && !la.h; i++) {
        la.h = dlopen(paths[i], RTLD_NOW);
    }
    if (!la.h) return la;
    #define SYM(f, n) la.f = dlsym(la.h, n)
    SYM(read_new, "archive_read_new");
    SYM(support_filter_all, "archive_read_support_filter_all");
    SYM(support_format_all, "archive_read_support_format_all");
    SYM(open_filename, "archive_read_open_filename");
    SYM(open_memory, "archive_read_open_memory");
    SYM(next_header, "archive_read_next_header");
    SYM(entry_pathname, "archive_entry_pathname");
    SYM(entry_size, "archive_entry_size");
    SYM(entry_filetype, "archive_entry_filetype");
    SYM(read_data, "archive_read_data");
    SYM(read_free, "archive_read_free");
    #undef SYM
    la.ok = la.read_new && la.support_filter_all && la.support_format_all &&
            la.open_filename && la.open_memory && la.next_header &&
            la.entry_pathname && la.entry_size && la.entry_filetype &&
            la.read_data && la.read_free;
    return la;
}

// Read the current entry's data fully into an NSData.
static NSData *laReadEntry(LA *la, void *a, long long size) {
    NSMutableData *out = [NSMutableData dataWithCapacity:(size > 0 ? (NSUInteger)size : 65536)];
    uint8_t buf[65536];
    for (;;) {
        long n = la->read_data(a, buf, sizeof(buf));
        if (n < 0) return nil;        // read error
        if (n == 0) break;            // end of entry
        [out appendBytes:buf length:(NSUInteger)n];
    }
    return out;
}

@implementation TFDebExtractor

+ (BOOL)isPackagePath:(NSString *)path {
    NSString *e = path.pathExtension.lowercaseString;
    return [e isEqualToString:@"deb"] || [e isEqualToString:@"zip"];
}

+ (NSError *)err:(NSString *)m { return [NSError errorWithDomain:@"TFDebExtractor" code:1
    userInfo:@{NSLocalizedDescriptionKey: m ? TBL(m) : @"error"}]; }

// Pull data.tar.* bytes out of a .deb (ar archive). Returns nil if not found.
+ (NSData *)dataTarballFromDeb:(LA *)la path:(NSString *)debPath error:(NSError **)err {
    void *a = la->read_new();
    la->support_filter_all(a);
    la->support_format_all(a);
    if (la->open_filename(a, debPath.fileSystemRepresentation, 10240) != ARCHIVE_OK) {
        la->read_free(a);
        if (err) *err = [self err:@"Couldn't open the .deb (not an ar archive?)."];
        return nil;
    }
    void *entry = NULL; NSData *tarData = nil;
    while (la->next_header(a, &entry) == ARCHIVE_OK) {
        const char *nm = la->entry_pathname(entry);
        if (nm && strncmp(nm, "data.tar", 8) == 0) {
            tarData = laReadEntry(la, a, la->entry_size(entry));
            break;
        }
    }
    la->read_free(a);
    if (!tarData && err) *err = [self err:@"No data.tar archive inside the .deb."];
    return tarData;
}

// Walk a tar (or zip) archive and write out .dylib files and .bundle trees.
+ (BOOL)extractArchive:(LA *)la
                openOn:(int(^)(void *a))opener
                 toDir:(NSString *)dir
                dylibs:(NSMutableArray<NSString *> *)dylibs
               bundles:(NSMutableArray<NSString *> *)bundles
                 error:(NSError **)err {
    NSFileManager *fm = [NSFileManager defaultManager];
    void *a = la->read_new();
    la->support_filter_all(a);
    la->support_format_all(a);
    if (opener(a) != ARCHIVE_OK) {
        la->read_free(a);
        if (err) *err = [self err:@"Couldn't read the package's data archive."];
        return NO;
    }
    NSMutableSet *seenBundles = [NSMutableSet set];
    void *entry = NULL;
    while (la->next_header(a, &entry) == ARCHIVE_OK) {
        const char *cnm = la->entry_pathname(entry);
        if (!cnm) continue;
        NSString *name = [NSString stringWithUTF8String:cnm] ?: @"";
        // Normalise a leading "./".
        if ([name hasPrefix:@"./"]) name = [name substringFromIndex:2];
        if (name.length == 0) continue;
        unsigned int ft = la->entry_filetype(entry) & AE_IFMT;

        // A file that lives inside some *.bundle/ — recreate it under
        // dir/<bundleName>/<relpath> so the tweak's resources travel with it.
        NSRange br = [name rangeOfString:@".bundle/"];
        if (br.location != NSNotFound) {
            NSString *bundleFullName = [name substringToIndex:br.location + 7]; // up to ".bundle"
            NSString *bundleLeaf = bundleFullName.lastPathComponent;
            NSString *rel = [name substringFromIndex:br.location + 8];          // after ".bundle/"
            NSString *destBundle = [dir stringByAppendingPathComponent:bundleLeaf];
            if (![seenBundles containsObject:bundleLeaf]) {
                [seenBundles addObject:bundleLeaf];
                [bundles addObject:destBundle];
            }
            NSString *dest = rel.length ? [destBundle stringByAppendingPathComponent:rel] : destBundle;
            if ((ft == AE_IFDIR) || rel.length == 0) {
                [fm createDirectoryAtPath:dest withIntermediateDirectories:YES attributes:nil error:nil];
            } else if (ft == AE_IFREG) {
                [fm createDirectoryAtPath:dest.stringByDeletingLastPathComponent
              withIntermediateDirectories:YES attributes:nil error:nil];
                NSData *d = laReadEntry(la, a, la->entry_size(entry));
                if (d) [d writeToFile:dest atomically:YES];
            }
            continue;
        }

        // A top-level (or nested) .dylib — flatten to dir/<basename>.
        if (ft == AE_IFREG && [name.pathExtension.lowercaseString isEqualToString:@"dylib"]) {
            NSString *leaf = name.lastPathComponent;
            if ([leaf hasPrefix:@"."]) continue;
            NSString *dest = [dir stringByAppendingPathComponent:leaf];
            NSData *d = laReadEntry(la, a, la->entry_size(entry));
            if (d && [d writeToFile:dest atomically:YES]) [dylibs addObject:dest];
        }
    }
    la->read_free(a);
    return YES;
}

+ (NSArray<NSString *> *)extractPackageAtPath:(NSString *)packagePath
                                        toDir:(NSString *)dir
                                        error:(NSError **)err {
    LA la = laLoad();
    if (!la.ok) {
        if (err) *err = [self err:@"System libarchive isn't available to unpack the package. Provide the .dylib directly."];
        if (la.h) dlclose(la.h);
        return nil;
    }
    [[NSFileManager defaultManager] createDirectoryAtPath:dir
                              withIntermediateDirectories:YES attributes:nil error:nil];

    NSMutableArray<NSString *> *dylibs = [NSMutableArray array];
    NSMutableArray<NSString *> *bundles = [NSMutableArray array];
    BOOL ok;
    NSString *ext = packagePath.pathExtension.lowercaseString;

    if ([ext isEqualToString:@"deb"]) {
        NSData *tar = [self dataTarballFromDeb:&la path:packagePath error:err];
        if (!tar) { dlclose(la.h); return nil; }
        // Keep the tar bytes alive for the duration of the read.
        __block NSData *tarRef = tar;
        ok = [self extractArchive:&la
                           openOn:^int(void *a) { return la.open_memory(a, tarRef.bytes, tarRef.length); }
                            toDir:dir dylibs:dylibs bundles:bundles error:err];
    } else { // .zip
        const char *p = packagePath.fileSystemRepresentation;
        ok = [self extractArchive:&la
                           openOn:^int(void *a) { return la.open_filename(a, p, 10240); }
                            toDir:dir dylibs:dylibs bundles:bundles error:err];
    }
    dlclose(la.h);
    if (!ok) return nil;
    if (dylibs.count == 0) {
        if (err) *err = [self err:@"No .dylib found inside the package."];
        return nil;
    }
    // Dylibs first, then bundles.
    NSMutableArray<NSString *> *out = [NSMutableArray arrayWithArray:dylibs];
    [out addObjectsFromArray:bundles];
    return out;
}

@end
