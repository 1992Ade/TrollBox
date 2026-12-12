#import "ARIPAPatcher.h"
#import "TBL10n.h"
#import "TBProcessUtils.h"
#import "TFMachO.h"
#import <mach-o/loader.h>
#import <mach-o/fat.h>
#import <dlfcn.h>
#import <sys/stat.h>

// ============================================================================
// ARIPAPatcher — MinimumOSVersion patcher for IPAs.
//
// Workflow:
//   1. Unzip the source IPA into a temporary work directory.
//   2. Locate Payload/<App>.app/Info.plist, edit the MinimumOSVersion key.
//   3. Locate the Mach-O executable (its CFBundleExecutable path) and patch
//      the minos field of LC_BUILD_VERSION / LC_VERSION_MIN_IPHONEOS.
//   4. Re-zip Payload/ back into a new .ipa.
//   5. Return the new .ipa path.
//
// (Un)zipping goes through the system libarchive (/usr/lib/libarchive.2.dylib,
// resolved at runtime — same dependency TFDebExtractor already relies on), NOT
// /usr/bin/unzip and /usr/bin/zip. Those binaries do not exist on a stock,
// un-jailbroken iOS, so the previous rootSpawn("/usr/bin/zip") path could only
// ever have worked on a jailbroken device — it broke the "pure TrollStore"
// rule and is why Patch IPA was never usable as shipped.
//
// Minos is encoded as a nibbled u32: 0xMMMMmm00 in LC_VERSION_MIN_IPHONEOS, or
// as an xxxxyy packed format (xxxx.yy.00) in LC_BUILD_VERSION. We rewrite both
// forms if present.
//
// Encryption note: the two patched spots (Info.plist, the minos load command)
// are OUTSIDE the FairPlay-encrypted __TEXT region, so patching an App-Store-
// encrypted IPA is fine for a DOWNGRADE (the older build already targets an OS
// the device runs; iOS decrypts at launch with the account's license). It does
// NOT make an app built for a NEWER iOS run on an older one. We therefore DO
// NOT refuse an encrypted IPA — we surface a non-fatal warning so the user
// knows which of the two situations they're in.
// ============================================================================

// ---------------------------------------------------------------------------
// Runtime libarchive binding (read + write), resolved via dlopen.
// ---------------------------------------------------------------------------
#define AE_IFMT  0170000
#define AE_IFREG 0100000
#define AE_IFDIR 0040000
#define LA_OK 0

typedef struct {
    void *h; BOOL ok;
    // read
    void*  (*read_new)(void);
    int    (*read_support_filter_all)(void*);
    int    (*read_support_format_all)(void*);
    int    (*read_open_filename)(void*, const char*, size_t);
    int    (*read_next_header)(void*, void**);
    const char* (*entry_pathname)(void*);
    long long   (*entry_size)(void*);
    unsigned int(*entry_filetype)(void*);
    unsigned int(*entry_perm)(void*);
    long   (*read_data)(void*, void*, size_t);
    int    (*read_free)(void*);
    // write
    void*  (*write_new)(void);
    int    (*write_set_format_zip)(void*);
    int    (*write_open_filename)(void*, const char*);
    int    (*write_header)(void*, void*);
    long   (*write_data)(void*, const void*, size_t);
    int    (*write_close)(void*);
    int    (*write_free)(void*);
    // entry
    void*  (*entry_new)(void);
    void   (*entry_free)(void*);
    void   (*entry_set_pathname)(void*, const char*);
    void   (*entry_set_size)(void*, long long);
    void   (*entry_set_filetype)(void*, unsigned int);
    void   (*entry_set_perm)(void*, unsigned int);
} LA;

static LA laLoad(void) {
    LA la; memset(&la, 0, sizeof(la));
    const char *paths[] = {
        "/usr/lib/libarchive.2.dylib", "libarchive.2.dylib",
        "/usr/lib/libarchive.dylib",   "libarchive.dylib",
    };
    for (size_t i = 0; i < sizeof(paths)/sizeof(paths[0]) && !la.h; i++)
        la.h = dlopen(paths[i], RTLD_NOW);
    if (!la.h) return la;
    #define SYM(f, n) la.f = dlsym(la.h, n)
    SYM(read_new, "archive_read_new");
    SYM(read_support_filter_all, "archive_read_support_filter_all");
    SYM(read_support_format_all, "archive_read_support_format_all");
    SYM(read_open_filename, "archive_read_open_filename");
    SYM(read_next_header, "archive_read_next_header");
    SYM(entry_pathname, "archive_entry_pathname");
    SYM(entry_size, "archive_entry_size");
    SYM(entry_filetype, "archive_entry_filetype");
    SYM(entry_perm, "archive_entry_perm");
    SYM(read_data, "archive_read_data");
    SYM(read_free, "archive_read_free");
    SYM(write_new, "archive_write_new");
    SYM(write_set_format_zip, "archive_write_set_format_zip");
    SYM(write_open_filename, "archive_write_open_filename");
    SYM(write_header, "archive_write_header");
    SYM(write_data, "archive_write_data");
    SYM(write_close, "archive_write_close");
    SYM(write_free, "archive_write_free");
    SYM(entry_new, "archive_entry_new");
    SYM(entry_free, "archive_entry_free");
    SYM(entry_set_pathname, "archive_entry_set_pathname");
    SYM(entry_set_size, "archive_entry_set_size");
    SYM(entry_set_filetype, "archive_entry_set_filetype");
    SYM(entry_set_perm, "archive_entry_set_perm");
    #undef SYM
    la.ok = la.read_new && la.read_support_filter_all && la.read_support_format_all &&
            la.read_open_filename && la.read_next_header && la.entry_pathname &&
            la.entry_size && la.entry_filetype && la.entry_perm && la.read_data &&
            la.read_free && la.write_new && la.write_set_format_zip &&
            la.write_open_filename && la.write_header && la.write_data &&
            la.write_close && la.write_free && la.entry_new && la.entry_free &&
            la.entry_set_pathname && la.entry_set_size && la.entry_set_filetype &&
            la.entry_set_perm;
    return la;
}

@implementation ARIPAPatcher

#pragma mark - Public

+ (NSString *)minimumOSVersionOfIPAAtPath:(NSString *)sourceIPA
                                     error:(NSError **)err {
    NSString *work = [self makeWorkDirForIPA:sourceIPA];
    if (!work) {
        if (err) *err = [self errorWithMessage:@"Couldn't create a work directory."];
        return nil;
    }
    if (![self unzipIPA:sourceIPA toDirectory:work error:err]) {
        [[NSFileManager defaultManager] removeItemAtPath:work error:nil];
        return nil;
    }
    NSString *plistPath = [self infoPlistInsideWorkDir:work];
    if (!plistPath) {
        if (err) *err = [self errorWithMessage:@"No Payload/*.app/Info.plist in IPA."];
        [[NSFileManager defaultManager] removeItemAtPath:work error:nil];
        return nil;
    }
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plistPath];
    NSString *ver = info[@"MinimumOSVersion"];
    [[NSFileManager defaultManager] removeItemAtPath:work error:nil];
    return ver;
}

+ (NSString *)patchedIPAFromIPAAtPath:(NSString *)sourceIPA
                 newMinimumOSVersion:(NSString *)newVersion
                             warning:(NSString **)outWarning
                               error:(NSError **)err {
    if (outWarning) *outWarning = nil;
    if (!sourceIPA.length || !newVersion.length) {
        if (err) *err = [self errorWithMessage:@"Source IPA path or new version empty."];
        return nil;
    }

    NSString *work = [self makeWorkDirForIPA:sourceIPA];
    if (!work) {
        if (err) *err = [self errorWithMessage:@"Couldn't create a work directory."];
        return nil;
    }
    if (![self unzipIPA:sourceIPA toDirectory:work error:err]) {
        [[NSFileManager defaultManager] removeItemAtPath:work error:nil];
        return nil;
    }

    NSString *plistPath = [self infoPlistInsideWorkDir:work];
    if (!plistPath) {
        if (err) *err = [self errorWithMessage:@"No Payload/*.app/Info.plist in IPA."];
        [[NSFileManager defaultManager] removeItemAtPath:work error:nil];
        return nil;
    }

    // 1) Patch Info.plist
    NSMutableDictionary *info = [[NSMutableDictionary alloc]
                                  initWithContentsOfFile:plistPath];
    if (!info) {
        if (err) *err = [self errorWithMessage:@"Info.plist unreadable."];
        [[NSFileManager defaultManager] removeItemAtPath:work error:nil];
        return nil;
    }
    info[@"MinimumOSVersion"] = newVersion;
    if (![info writeToFile:plistPath atomically:YES]) {
        if (err) *err = [self errorWithMessage:@"Couldn't write patched Info.plist."];
        [[NSFileManager defaultManager] removeItemAtPath:work error:nil];
        return nil;
    }

    // 2) Patch the Mach-O executable + check for FairPlay encryption.
    NSString *appDir = [plistPath stringByDeletingLastPathComponent];
    NSString *execName = info[@"CFBundleExecutable"];
    if (execName.length) {
        NSString *execPath = [appDir stringByAppendingPathComponent:execName];
        if ([[NSFileManager defaultManager] fileExistsAtPath:execPath]) {
            if ([TFMachO isEncryptedMachOAtPath:execPath] && outWarning) {
                *outWarning = @"This app's binary is still FairPlay-encrypted "
                    @"(an App Store build). Patching MinimumOSVersion is enough to "
                    @"install an OLDER build on this device (a downgrade) — iOS "
                    @"decrypts it at launch with your Apple ID license. It will NOT "
                    @"make an app built for a NEWER iOS run here: that needs a "
                    @"decrypted build from a compatible device, and the app may "
                    @"still crash on missing APIs.";
            }
            [self patchMachOExecutableAtPath:execPath toVersion:newVersion];
            // Keep the executable executable so the re-zipped IPA is launchable.
            chmod(execPath.fileSystemRepresentation, 0755);
        }
    }

    // 3) Re-zip. Place output in NSTemporaryDirectory with a readable name.
    NSString *base = [[sourceIPA lastPathComponent] stringByDeletingPathExtension];
    NSString *outIPA = [NSTemporaryDirectory() stringByAppendingPathComponent:
                         [NSString stringWithFormat:@"%@-patched-%@.ipa",
                          base, newVersion]];
    [[NSFileManager defaultManager] removeItemAtPath:outIPA error:nil];
    if (![self zipDirectory:work toIPA:outIPA error:err]) {
        [[NSFileManager defaultManager] removeItemAtPath:work error:nil];
        return nil;
    }
    [[NSFileManager defaultManager] removeItemAtPath:work error:nil];
    return outIPA;
}

#pragma mark - Work directory

+ (NSString *)makeWorkDirForIPA:(NSString *)sourceIPA {
    NSString *base = [[sourceIPA lastPathComponent] stringByDeletingPathExtension];
    NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:
                      [NSString stringWithFormat:@"ARWork-%@-%u",
                       base, arc4random()]];
    NSError *err = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:dir
                                   withIntermediateDirectories:YES
                                                    attributes:nil error:&err]) {
        NSLog(@"[ARPatcher] mkdir %@ err=%@", dir, err);
        return nil;
    }
    return dir;
}

#pragma mark - libarchive (un)zip

+ (BOOL)unzipIPA:(NSString *)ipa toDirectory:(NSString *)dir
           error:(NSError **)err {
    LA la = laLoad();
    if (!la.ok) {
        if (la.h) dlclose(la.h);
        if (err) *err = [self errorWithMessage:
            @"System libarchive isn't available to read the IPA."];
        return NO;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    void *a = la.read_new();
    la.read_support_filter_all(a);
    la.read_support_format_all(a);
    if (la.read_open_filename(a, ipa.fileSystemRepresentation, 1 << 20) != LA_OK) {
        la.read_free(a); dlclose(la.h);
        if (err) *err = [self errorWithMessage:@"Couldn't open the IPA (not a zip?)."];
        return NO;
    }
    BOOL ok = YES;
    void *entry = NULL;
    while (la.read_next_header(a, &entry) == LA_OK) {
        const char *cnm = la.entry_pathname(entry);
        if (!cnm) continue;
        NSString *name = [NSString stringWithUTF8String:cnm] ?: @"";
        if ([name hasPrefix:@"./"]) name = [name substringFromIndex:2];
        if (name.length == 0) continue;
        // Guard against path traversal (../ or absolute) in a crafted IPA.
        if ([name hasPrefix:@"/"] || [name containsString:@".."]) continue;

        unsigned int ft = la.entry_filetype(entry) & AE_IFMT;
        unsigned int perm = la.entry_perm(entry);
        NSString *dest = [dir stringByAppendingPathComponent:name];
        if (ft == AE_IFDIR) {
            [fm createDirectoryAtPath:dest withIntermediateDirectories:YES
                           attributes:nil error:nil];
            continue;
        }
        if (ft != AE_IFREG) continue;
        [fm createDirectoryAtPath:dest.stringByDeletingLastPathComponent
      withIntermediateDirectories:YES attributes:nil error:nil];
        NSMutableData *out = [NSMutableData data];
        uint8_t buf[65536];
        for (;;) {
            long n = la.read_data(a, buf, sizeof(buf));
            if (n < 0) { ok = NO; break; }
            if (n == 0) break;
            [out appendBytes:buf length:(NSUInteger)n];
        }
        if (!ok) break;
        if ([out writeToFile:dest atomically:YES] && perm)
            chmod(dest.fileSystemRepresentation, perm);
    }
    la.read_free(a);
    dlclose(la.h);
    if (!ok && err) *err = [self errorWithMessage:@"IPA read error (corrupt zip?)."];
    return ok;
}

+ (BOOL)zipDirectory:(NSString *)dir toIPA:(NSString *)outIPA
               error:(NSError **)err {
    LA la = laLoad();
    if (!la.ok) {
        if (la.h) dlclose(la.h);
        if (err) *err = [self errorWithMessage:
            @"System libarchive isn't available to write the IPA."];
        return NO;
    }
    NSFileManager *fm = [NSFileManager defaultManager];
    void *a = la.write_new();
    la.write_set_format_zip(a);
    if (la.write_open_filename(a, outIPA.fileSystemRepresentation) != LA_OK) {
        la.write_free(a); dlclose(la.h);
        if (err) *err = [self errorWithMessage:@"Couldn't create the output IPA."];
        return NO;
    }

    // Only the Payload/ subtree goes into the IPA, with relative paths.
    NSString *payloadRoot = [dir stringByAppendingPathComponent:@"Payload"];
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:payloadRoot];
    BOOL ok = YES;
    for (NSString *rel in en) {
        NSString *abs = [payloadRoot stringByAppendingPathComponent:rel];
        NSDictionary *attrs = [en fileAttributes];
        NSString *type = attrs[NSFileType];
        NSString *arcName = [@"Payload" stringByAppendingPathComponent:rel];

        void *e = la.entry_new();
        la.entry_set_pathname(e, arcName.fileSystemRepresentation);
        if ([type isEqualToString:NSFileTypeDirectory]) {
            la.entry_set_filetype(e, AE_IFDIR);
            la.entry_set_perm(e, 0755);
            la.entry_set_size(e, 0);
            if (la.write_header(a, e) != LA_OK) ok = NO;
            la.entry_free(e);
            if (!ok) break;
            continue;
        }
        if (![type isEqualToString:NSFileTypeRegular]) { la.entry_free(e); continue; }

        NSData *d = [NSData dataWithContentsOfFile:abs];
        if (!d) { la.entry_free(e); continue; }
        unsigned int mode = (unsigned int)[attrs filePosixPermissions] ?: 0644;
        la.entry_set_filetype(e, AE_IFREG);
        la.entry_set_perm(e, mode);
        la.entry_set_size(e, (long long)d.length);
        if (la.write_header(a, e) != LA_OK) { la.entry_free(e); ok = NO; break; }
        const uint8_t *p = d.bytes; size_t left = d.length;
        while (left > 0) {
            long w = la.write_data(a, p, left);
            if (w <= 0) { ok = NO; break; }
            p += w; left -= (size_t)w;
        }
        la.entry_free(e);
        if (!ok) break;
    }

    la.write_close(a);
    la.write_free(a);
    dlclose(la.h);
    if (!ok) {
        [fm removeItemAtPath:outIPA error:nil];
        if (err) *err = [self errorWithMessage:@"Failed to write the patched IPA."];
    }
    return ok;
}

#pragma mark - Payload inspection

+ (NSString *)infoPlistInsideWorkDir:(NSString *)workDir {
    NSString *payload = [workDir stringByAppendingPathComponent:@"Payload"];
    NSArray *entries = [[NSFileManager defaultManager]
                         contentsOfDirectoryAtPath:payload error:nil];
    for (NSString *name in entries) {
        if (![name hasSuffix:@".app"]) continue;
        NSString *plist = [NSString stringWithFormat:@"%@/%@/Info.plist",
                           payload, name];
        if ([[NSFileManager defaultManager] fileExistsAtPath:plist]) {
            return plist;
        }
    }
    return nil;
}

#pragma mark - Mach-O patch

// Pack "MM.mm.pp" into the 32-bit encoding used by both LC_VERSION_MIN_* and
// LC_BUILD_VERSION: (MM << 16) | (mm << 8) | pp.
+ (uint32_t)packVersion:(NSString *)v {
    NSArray *parts = [v componentsSeparatedByString:@"."];
    uint32_t M = parts.count > 0 ? [parts[0] intValue] : 0;
    uint32_t m = parts.count > 1 ? [parts[1] intValue] : 0;
    uint32_t p = parts.count > 2 ? [parts[2] intValue] : 0;
    return (M << 16) | (m << 8) | p;
}

+ (void)patchMachOExecutableAtPath:(NSString *)path toVersion:(NSString *)ver {
    NSMutableData *data = [NSMutableData dataWithContentsOfFile:path];
    if (!data.length) return;
    uint32_t packed = [self packVersion:ver];

    const uint8_t *bytes = data.bytes;
    uint32_t magic = *(const uint32_t *)bytes;

    if (magic == FAT_MAGIC || magic == FAT_CIGAM ||
        magic == FAT_MAGIC_64 || magic == FAT_CIGAM_64) {
        BOOL swap = (magic == FAT_CIGAM || magic == FAT_CIGAM_64);
        const struct fat_header *fh = (const struct fat_header *)bytes;
        uint32_t nfat = swap ? CFSwapInt32(fh->nfat_arch) : fh->nfat_arch;
        const struct fat_arch *arch = (const struct fat_arch *)(bytes + sizeof(*fh));
        for (uint32_t i = 0; i < nfat; i++) {
            uint32_t off = swap ? CFSwapInt32(arch[i].offset) : arch[i].offset;
            [self patchSliceAtOffset:off inData:data toPackedVersion:packed];
        }
    } else {
        [self patchSliceAtOffset:0 inData:data toPackedVersion:packed];
    }

    [data writeToFile:path atomically:YES];
}

+ (void)patchSliceAtOffset:(uint32_t)offset
                    inData:(NSMutableData *)data
           toPackedVersion:(uint32_t)packed {
    if (offset + sizeof(struct mach_header_64) > data.length) return;
    uint8_t *base = data.mutableBytes + offset;
    uint32_t magic = *(uint32_t *)base;
    BOOL is64 = (magic == MH_MAGIC_64 || magic == MH_CIGAM_64);
    uint32_t ncmds = 0;
    uint32_t cmdsOff = 0;
    if (is64) {
        struct mach_header_64 *mh = (struct mach_header_64 *)base;
        ncmds = mh->ncmds;
        cmdsOff = sizeof(struct mach_header_64);
    } else if (magic == MH_MAGIC || magic == MH_CIGAM) {
        struct mach_header *mh = (struct mach_header *)base;
        ncmds = mh->ncmds;
        cmdsOff = sizeof(struct mach_header);
    } else {
        return; // not a Mach-O at this offset
    }

    uint8_t *cmd = base + cmdsOff;
    uint8_t *end = (uint8_t *)data.mutableBytes + data.length;
    for (uint32_t i = 0; i < ncmds; i++) {
        if (cmd + sizeof(struct load_command) > end) break;
        struct load_command *lc = (struct load_command *)cmd;
        if (lc->cmdsize < sizeof(struct load_command) || cmd + lc->cmdsize > end) break;
        if (lc->cmd == LC_VERSION_MIN_IPHONEOS) {
            uint32_t *verSlot = (uint32_t *)(cmd + 8);  // skip cmd + cmdsize
            *verSlot = packed;
        } else if (lc->cmd == LC_BUILD_VERSION) {
            uint32_t *minosSlot = (uint32_t *)(cmd + 12);  // cmd + cmdsize + platform
            *minosSlot = packed;
        }
        cmd += lc->cmdsize;
    }
}

#pragma mark - Error helper

+ (NSError *)errorWithMessage:(NSString *)msg {
    return [NSError errorWithDomain:@"ARIPAPatcher" code:1
                            userInfo:@{NSLocalizedDescriptionKey: msg ? TBL(msg) : @"error"}];
}

@end
