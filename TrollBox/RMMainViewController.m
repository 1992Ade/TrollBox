#import "TBCompat.h"
#import "RMMainViewController.h"
#import "TBTheme.h"
#import "TBProcessUtils.h"
#import "TBURLHandler.h"
#import "TBTweakTools.h"
#import "TBL10n.h"
#import <objc/message.h>

@interface LSApplicationProxy : NSObject
@property (readonly) NSString *bundleIdentifier;
@property (readonly) NSURL *dataContainerURL;
@end
@interface LSApplicationWorkspace : NSObject
+ (id)defaultWorkspace;
- (NSArray *)allApplications;
@end

// ============================================================================
// Target descriptor — a label + path(s) + how to clean it.
//
// Historical variants:
//   - plain (directory + globPattern): walk directory, delete files matching
//     the pattern — e.g. *.synced files under CrashReporter/Analytics.
//   - orphanContainers: walk app-container GUIDs, delete the whole folder
//     for any bundleId that isn't installed.
//
// New variants added 2026-11-28:
//   - appSubpath: for each installed user app, walk a per-container subpath
//     (e.g. "Library/Caches" or "tmp") and delete everything inside.
//   - whitelistSubdirs: a parent directory + an array of allow-listed
//     subdirectory names to clean under it. Used for system caches where
//     we only want to zap daemon-specific entries, not the whole dir.
// ============================================================================
@interface RMTarget : NSObject
@property (copy)   NSString *title;
@property (copy)   NSString *footer;
@property (copy)   NSString *directory;          // walked recursively
@property (copy)   NSString *globPattern;        // nil = everything under directory
@property (assign) BOOL     needsRoot;           // use rootSpawn /bin/rm as fallback
@property (assign) BOOL     orphanContainers;    // compare against installed apps
@property (assign) BOOL     appSubpath;          // walk per-app subpath
@property (copy)   NSString *perAppRelative;     // e.g. "Library/Caches"
@property (assign) BOOL     whitelistSubdirs;    // only clean specific subdirs
@property (copy)   NSArray<NSString *> *allowedSubdirs;
@property (assign) BOOL     filesTrash;          // Files app "Recently Deleted" (local)
@property (assign) unsigned long long scannedBytes;
@property (assign) BOOL     selected;            // UI toggle state
@end
@implementation RMTarget
@end

@interface RMMainViewController ()
@property (strong) NSArray<RMTarget *> *targets;
@property (assign) BOOL scanned;
@property (strong) UILabel *totalLabel;
@end

@implementation RMMainViewController

- (instancetype)init {
    if ((self = [super initWithStyle:TBInsetGroupedStyle()])) {
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TBL(@"Reclaim Memory");
    [TBTheme applyToViewController:self];
    self.tableView.backgroundColor = self.view.backgroundColor;

    self.targets = [self buildTargets];
    for (RMTarget *t in self.targets) t.selected = YES;
}

- (NSArray<RMTarget *> *)buildTargets {
    NSMutableArray *arr = [NSMutableArray array];

    // --- iOS-forgotten log piles ---

    RMTarget *analytics = [RMTarget new];
    analytics.title = TBL(@"Analytics panics");
    analytics.footer = TBL(@"iOS collects crash diagnostics here but never deletes them.");
    analytics.directory = @"/private/var/mobile/Library/Logs/CrashReporter/Analytics";
    analytics.globPattern = @".synced";  // only *.synced files, iOS leaves these
    analytics.needsRoot = NO;
    [arr addObject:analytics];

    RMTarget *crashes = [RMTarget new];
    crashes.title = TBL(@"Crash reports");
    crashes.footer = TBL(@"Per-app crash .ips files piled up in DiagnosticReports.");
    crashes.directory = @"/private/var/mobile/Library/Logs/CrashReporter";
    crashes.globPattern = @".synced";
    crashes.needsRoot = NO;
    [arr addObject:crashes];

    RMTarget *support = [RMTarget new];
    support.title = TBL(@"AppleSupport / Feedback logs");
    support.footer = TBL(@"Logs produced by the Feedback Assistant.");
    support.directory = @"/private/var/mobile/Library/Logs/AppleSupport";
    support.globPattern = nil;
    support.needsRoot = NO;
    [arr addObject:support];

    RMTarget *sysLogs = [RMTarget new];
    sysLogs.title = TBL(@"Rotated system logs");
    sysLogs.footer = TBL(@"Old /var/log/*.log.* files (needs root — works with setuid(0)).");
    sysLogs.directory = @"/private/var/log";
    sysLogs.globPattern = @".log.";  // only rotated ones
    sysLogs.needsRoot = YES;
    [arr addObject:sysLogs];

    RMTarget *orphans = [RMTarget new];
    orphans.title = TBL(@"Orphaned app containers");
    orphans.footer = TBL(@"Data left behind by apps that have been uninstalled.");
    orphans.directory = @"/private/var/mobile/Containers/Data/Application";
    orphans.globPattern = nil;
    orphans.needsRoot = NO;
    orphans.orphanContainers = YES;
    [arr addObject:orphans];

    // --- Per-app data piles (what gets listed under Settings → Storage
    //     → "App Data" in a bloated sum) ---

    RMTarget *appCaches = [RMTarget new];
    appCaches.title = TBL(@"App caches");
    appCaches.footer = TBL(@"Library/Caches of every installed app — apps "
                        @"re-generate these transparently on next use.");
    appCaches.directory = @"/private/var/mobile/Containers/Data/Application";
    appCaches.appSubpath = YES;
    appCaches.perAppRelative = @"Library/Caches";
    [arr addObject:appCaches];

    RMTarget *appTmp = [RMTarget new];
    appTmp.title = TBL(@"App tmp");
    appTmp.footer = TBL(@"tmp/ of every installed app (iOS is supposed to clean "
                     @"these on launch; it often doesn't).");
    appTmp.directory = @"/private/var/mobile/Containers/Data/Application";
    appTmp.appSubpath = YES;
    appTmp.perAppRelative = @"tmp";
    [arr addObject:appTmp];

    // --- System-wide caches (what makes "Système" balloon in Storage) ---

    RMTarget *systemCaches = [RMTarget new];
    systemCaches.title = TBL(@"System caches");
    systemCaches.footer = TBL(@"System-wide Apple caches — safe subset only "
                           @"(skip Spotlight, Photo thumbnails, Messages).");
    systemCaches.directory = @"/private/var/mobile/Library/Caches";
    systemCaches.whitelistSubdirs = YES;
    systemCaches.allowedSubdirs = @[
        @"com.apple.icloud.searchpartyuseragent",
        @"com.apple.dyld",
        @"com.apple.LinkPresentation",
        @"com.apple.AppStore",
        @"com.apple.newsd",
        @"com.apple.VideoSubscriberAccount",
        @"com.apple.icloud.fmfd",
    ];
    [arr addObject:systemCaches];

    RMTarget *daemonCaches = [RMTarget new];
    daemonCaches.title = TBL(@"Daemon caches (safe)");
    daemonCaches.footer = TBL(@"WebKit / nsurlsessiond / Suggestions / CloudKit. "
                           @"Daemons re-build these automatically.");
    daemonCaches.directory = @"/private/var/mobile/Library/Caches";
    daemonCaches.whitelistSubdirs = YES;
    daemonCaches.allowedSubdirs = @[
        @"com.apple.WebKit.Networking",
        @"com.apple.WebKit.WebContent",
        @"com.apple.WebKit.GPU",
        @"com.apple.nsurlsessiond",
        @"com.apple.suggestions",
        @"CloudKit",
    ];
    [arr addObject:daemonCaches];

    // --- Files app "Recently Deleted" (local only) ---
    // Files moves deleted items into hidden .Trash folders instead of
    // erasing them. Only the on-device ones are cleaned; the iCloud Drive
    // trash (Mobile Documents/.Trash) mirrors a server-side state and is
    // left to the Files app.
    RMTarget *filesTrash = [RMTarget new];
    filesTrash.title = TBL(@"Files – Recently Deleted");
    filesTrash.footer = TBL(@"Items deleted in the Files app under On My iPhone "
                         @"(and in apps' own folders) — iOS keeps them for 30 days. "
                         @"The iCloud Drive trash is not touched.");
    filesTrash.filesTrash = YES;
    [arr addObject:filesTrash];

    return arr;
}

#pragma mark - Table

// 2.0.7 layout:
// 0: Quick actions   — Add the widget (row 0), Clear All (row 1)
// 1: Scan button + preamble
// 2: targets
// 3: Reclaim button

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
#if TB_LEGACY
    if (s == 0) return 1;   // ios12: CloseAll guide only (jailbreak tweak does it)
#else
    if (s == 0) return 2;                              // Add widget + Clear All
#endif
    if (s == 1) return 1;                              // Scan
    if (s == 2) return self.targets.count;             // Targets list
    return 1;                                           // Reclaim
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return TBL(@"Quick actions");
    if (s == 2) return TBL(@"Targets");
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) {
#if TB_LEGACY
        return TBL(@"iOS 12 has no Home Screen widgets. On a jailbroken iOS 12, closing every app is done by the CloseAll tweak, right in the app switcher.");
#else
        return TBL(@"The widget puts Kill All and Clean up on your Home Screen. Clear All closes every app (TrollBox and its local Ad Blocking server excepted), empties the app switcher and restarts SpringBoard — system services are never touched.");
#endif
    }
    if (s == 1) {
        return TBL(@"iOS 14+ clears many of its own caches on demand — most "
               @"\"cleanup\" tools are placebo. These targets are the "
               @"ones iOS actually leaves lying around: analytics panics, "
               @"crash reports, support logs, rotated system logs, "
               @"containers from uninstalled apps, per-app caches / tmp, "
               @"and safe system / daemon caches.");
    }
    if (s == 2) {
        if (!self.scanned) return TBL(@"Tap Scan to see how much each target currently holds.");
        return TBL(@"Toggle what you want to purge, then tap Reclaim.");
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleSubtitle
                             reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.textLabel.textColor = [TBTheme primaryText];
    cell.detailTextLabel.textColor = [TBTheme secondaryText];

    if (ip.section == 0 && ip.row == 0) {
#if TB_LEGACY
        cell.textLabel.text = TBL(@"Kill All in the app switcher");
        cell.detailTextLabel.text = TBL(@"Jailbreak tweak to install (iOS 12).");
#else
        cell.textLabel.text = TBL(@"Add the widget");
        cell.detailTextLabel.text = TBL(@"Kill All + Clean up from the Home Screen.");
#endif
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    } else if (ip.section == 0 && ip.row == 1) {
        cell.textLabel.text = TBL(@"Close all apps");
        cell.detailTextLabel.text = TBL(@"Close every app and empty the app switcher.");
        cell.textLabel.textColor = [UIColor systemRedColor];
        cell.textLabel.textAlignment = NSTextAlignmentLeft;
        cell.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    } else if (ip.section == 1) {
        cell.textLabel.text = self.scanned ? TBL(@"Rescan") : TBL(@"Scan");
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;

    } else if (ip.section == 2) {
        RMTarget *t = self.targets[ip.row];
        cell.textLabel.text = t.title;
        cell.detailTextLabel.text = t.footer;
        cell.detailTextLabel.numberOfLines = 0;

        if (self.scanned) {
            UILabel *size = [[UILabel alloc] initWithFrame:CGRectMake(0, 0, 100, 44)];
            size.text = [self humanBytes:t.scannedBytes];
            size.textColor = [UIColor systemGreenColor];
            size.font = [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightSemibold];
            size.textAlignment = NSTextAlignmentRight;
            UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 150, 44)];
            [wrap addSubview:size];
            UISwitch *sw = [[UISwitch alloc] init];
            sw.on = t.selected;
            sw.tag = ip.row;
            [sw addTarget:self action:@selector(toggleTarget:)
                 forControlEvents:UIControlEventValueChanged];
            sw.frame = CGRectMake(100, (44 - sw.frame.size.height) / 2,
                                  sw.frame.size.width, sw.frame.size.height);
            [wrap addSubview:sw];
            cell.accessoryView = wrap;
        }
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else {
        cell.textLabel.text = self.scanned
            ? TBLF(@"Reclaim %@", [self humanBytes:[self selectedTotal]])
            : TBL(@"Scan first");
        cell.textLabel.textColor = self.scanned
            ? [UIColor systemGreenColor] : [UIColor systemGrayColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
#if TB_LEGACY
    if (ip.section == 0 && ip.row == 0) [self showKillAllTweakHelp];
#else
    if (ip.section == 0 && ip.row == 0) [self showAddWidgetHelp];
#endif
    else if (ip.section == 0 && ip.row == 1) [self confirmKillAllApps];
    else if (ip.section == 1) [self doScan];
    else if (ip.section == 3 && self.scanned) [self doReclaim];
}

#pragma mark - Kill All tweak (ios12 build)

#if TB_LEGACY
// iOS 12 has no WidgetKit: point to a free jailbreak tweak that adds a
// kill-all action to the native app switcher instead.
- (void)showKillAllTweakHelp {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Kill All in the app switcher")
                         message:TBL(@"iOS 12 has no widgets. To close every app from the app switcher, install the free jailbreak tweak CloseAll (ETHN, Havoc repo — a default repo of Sileo):\n\n1. Open Sileo (or Zebra / Cydia with the Havoc repo).\n2. Search for CloseAll and install it.\n3. Open the app switcher and tap its close-all button.\n\nCloseAll really closes the apps (SpringBoard's own swipe-away) without a respring.")
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Open the package manager")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self openFirstPackageManager:@[ @"sileo://", @"zbra://", @"cydia://" ]];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)openFirstPackageManager:(NSArray<NSString *> *)urls {
    if (urls.count == 0) return;
    NSArray *rest = [urls subarrayWithRange:NSMakeRange(1, urls.count - 1)];
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:urls.firstObject]
                                       options:@{}
                             completionHandler:^(BOOL ok) {
        if (!ok) dispatch_async(dispatch_get_main_queue(), ^{ [self openFirstPackageManager:rest]; });
    }];
}
#endif

#pragma mark - Add widget

- (void)showAddWidgetHelp {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Add the TrollBox widget")
                         message:TBL(@"iOS doesn't let an app add its own widget, so it's a few taps:\n\n1. Go to the Home Screen.\n2. Long-press an empty area, then tap + (top-left).\n3. Search for TrollBox and pick the medium size (the only one that shows both buttons).\n4. Tap Add Widget.\n\nThe widget's Kill All runs Clear All; Clean up runs the cleanup.")
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Go to Home Screen")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        // Suspend to the Home Screen so the user can long-press right away.
        @try {
            id app = [UIApplication sharedApplication];
            if ([app respondsToSelector:@selector(suspend)]) {
                ((void (*)(id, SEL))objc_msgSend)(app, @selector(suspend));
            }
        } @catch (NSException *e) {}
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Kill All Apps

- (void)confirmKillAllApps {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Close all apps")
                         message:TBL(@"Close every app, empty the app switcher and restart SpringBoard (the screen goes black for a few seconds).")
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Close all apps")
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *a) {
        // Same sequence as the widget's Kill All (trollbox://killall).
        [TBURLHandler killAllAndSuspend];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)toggleTarget:(UISwitch *)sw {
    self.targets[sw.tag].selected = sw.on;
    // Reclaim button lives in section 3 in the 2.0.7 layout (was 2).
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:3]
                  withRowAnimation:UITableViewRowAnimationNone];
}

#pragma mark - Scan

- (unsigned long long)selectedTotal {
    unsigned long long total = 0;
    for (RMTarget *t in self.targets) if (t.selected) total += t.scannedBytes;
    return total;
}

- (void)doScan {
    UIAlertController *progress = [UIAlertController
        alertControllerWithTitle:TBL(@"Scanning")
                         message:TBL(@"Walking filesystem…")
                  preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progress animated:YES completion:nil];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        for (RMTarget *t in self.targets) {
            t.scannedBytes = [self scanTarget:t];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [progress dismissViewControllerAnimated:YES completion:^{
                self.scanned = YES;
                [self.tableView reloadData];
            }];
        });
    });
}

- (unsigned long long)scanTarget:(RMTarget *)t {
    if (t.filesTrash) {
        unsigned long long total = 0;
        for (NSString *dir in [self filesTrashDirectories])
            total += [self scanDirectory:dir pattern:nil];
        return total;
    }
    if (t.orphanContainers)   return [self scanOrphanedContainers:t.directory];
    if (t.appSubpath)         return [self scanAppSubpath:t.directory
                                              perAppRelative:t.perAppRelative];
    if (t.whitelistSubdirs)   return [self scanWhitelistedSubdirs:t.directory
                                                              names:t.allowedSubdirs];
    return [self scanDirectory:t.directory pattern:t.globPattern];
}

- (unsigned long long)scanDirectory:(NSString *)dir pattern:(NSString *)pattern {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDirectoryEnumerator *e = [fm enumeratorAtPath:dir];
    unsigned long long total = 0;
    NSString *rel;
    while ((rel = [e nextObject])) {
        if (pattern && ![rel containsString:pattern]) continue;
        NSString *full = [dir stringByAppendingPathComponent:rel];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular]) {
            total += [attrs[NSFileSize] unsignedLongLongValue];
        }
    }
    return total;
}

- (unsigned long long)scanOrphanedContainers:(NSString *)containersDir {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSSet *installedBundles = [self installedBundleIDs];
    // Containers are named by GUID; the actual bundleIdentifier lives in each
    // container's .com.apple.mobile_container_manager.metadata.plist.
    NSArray *guids = [fm contentsOfDirectoryAtPath:containersDir error:nil];
    unsigned long long total = 0;
    for (NSString *guid in guids) {
        NSString *containerPath = [containersDir stringByAppendingPathComponent:guid];
        NSString *metaPath = [containerPath stringByAppendingPathComponent:
                              @".com.apple.mobile_container_manager.metadata.plist"];
        NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:metaPath];
        NSString *bid = meta[@"MCMMetadataIdentifier"];
        if (bid && ![installedBundles containsObject:bid]) {
            total += [self scanDirectory:containerPath pattern:nil];
        }
    }
    return total;
}

- (NSSet *)installedBundleIDs {
    NSMutableSet *s = [NSMutableSet set];
    Class wsClass = NSClassFromString(@"LSApplicationWorkspace");
    if (!wsClass) return s;
    id ws = [wsClass performSelector:@selector(defaultWorkspace)];
    NSArray *apps = [ws performSelector:@selector(allApplications)];
    for (id app in apps) {
        NSString *bid = [app performSelector:@selector(bundleIdentifier)];
        if (bid) [s addObject:bid];
    }
    return s;
}

#pragma mark - App-subpath (Library/Caches, tmp, …)

- (unsigned long long)scanAppSubpath:(NSString *)containersDir
                        perAppRelative:(NSString *)relPath {
    // For every installed app's data container, size up <container>/<relPath>.
    NSFileManager *fm = [NSFileManager defaultManager];
    NSSet *installed = [self installedBundleIDs];
    NSArray *guids = [fm contentsOfDirectoryAtPath:containersDir error:nil];
    unsigned long long total = 0;
    for (NSString *guid in guids) {
        NSString *containerPath = [containersDir stringByAppendingPathComponent:guid];
        NSString *metaPath = [containerPath stringByAppendingPathComponent:
                              @".com.apple.mobile_container_manager.metadata.plist"];
        NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:metaPath];
        NSString *bid = meta[@"MCMMetadataIdentifier"];
        // Only count containers whose app is still installed — orphans are
        // handled by the dedicated "Orphaned app containers" target.
        if (!bid || ![installed containsObject:bid]) continue;
        NSString *subPath = [containerPath stringByAppendingPathComponent:relPath];
        total += [self scanDirectory:subPath pattern:nil];
    }
    return total;
}

#pragma mark - Files app trash

// Every existing local "Recently Deleted" folder, found at run time so it
// works on any device / iOS version (container UUIDs differ per device):
//   • On My iPhone: the shared container of the app group
//     group.com.apple.FileProvider.LocalStorage → File Provider Storage/.Trash
//   • each installed app's own Documents/.Trash (On My iPhone › <App>)
- (NSArray<NSString *> *)filesTrashDirectories {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray *dirs = [NSMutableArray array];
    NSString *meta = @".com.apple.mobile_container_manager.metadata.plist";
    BOOL isDir = NO;

    NSString *groups = @"/private/var/mobile/Containers/Shared/AppGroup";
    for (NSString *guid in [fm contentsOfDirectoryAtPath:groups error:nil]) {
        NSString *c = [groups stringByAppendingPathComponent:guid];
        NSDictionary *m = [NSDictionary dictionaryWithContentsOfFile:
                           [c stringByAppendingPathComponent:meta]];
        if (![m[@"MCMMetadataIdentifier"] isEqual:@"group.com.apple.FileProvider.LocalStorage"]) continue;
        NSString *trash = [c stringByAppendingPathComponent:@"File Provider Storage/.Trash"];
        if ([fm fileExistsAtPath:trash isDirectory:&isDir] && isDir) [dirs addObject:trash];
    }

    NSString *apps = @"/private/var/mobile/Containers/Data/Application";
    NSSet *installed = [self installedBundleIDs];
    for (NSString *guid in [fm contentsOfDirectoryAtPath:apps error:nil]) {
        NSString *c = [apps stringByAppendingPathComponent:guid];
        NSDictionary *m = [NSDictionary dictionaryWithContentsOfFile:
                           [c stringByAppendingPathComponent:meta]];
        NSString *bid = m[@"MCMMetadataIdentifier"];
        if (!bid || ![installed containsObject:bid]) continue;   // orphans: own target
        NSString *trash = [c stringByAppendingPathComponent:@"Documents/.Trash"];
        if ([fm fileExistsAtPath:trash isDirectory:&isDir] && isDir) [dirs addObject:trash];
    }
    return dirs;
}

#pragma mark - Whitelisted subdirs under a parent

- (unsigned long long)scanWhitelistedSubdirs:(NSString *)parent
                                         names:(NSArray<NSString *> *)names {
    NSFileManager *fm = [NSFileManager defaultManager];
    unsigned long long total = 0;
    for (NSString *name in names) {
        NSString *path = [parent stringByAppendingPathComponent:name];
        if ([fm fileExistsAtPath:path]) {
            total += [self scanDirectory:path pattern:nil];
        }
    }
    return total;
}

#pragma mark - Reclaim

- (void)doReclaim {
    unsigned long long total = [self selectedTotal];
    NSString *msg = TBLF(@"About to delete %@ across %ld categories. Continue?",
        [self humanBytes:total],
        (long)[[self.targets valueForKeyPath:@"@sum.selected"] integerValue]);
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Reclaim space")
                         message:msg
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Reclaim")
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *a) {
        [self performReclaim];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)performReclaim {
    unsigned long long freed = 0;
    NSUInteger failures = 0;
    for (RMTarget *t in self.targets) {
        if (!t.selected) continue;
        unsigned long long before = t.scannedBytes;
        failures += [self cleanTarget:t];
        unsigned long long after = [self scanTarget:t];
        freed += (before > after) ? (before - after) : 0;
        t.scannedBytes = after;
    }
    [self.tableView reloadData];
    NSString *msg = TBLF(@"Freed %@. Thanks for cleaning up.",
                          [self humanBytes:freed]);
    if (failures > 0) {
        msg = [msg stringByAppendingString:
               TBLF(@"\n\n(%lu files couldn't be deleted — see About Device → Diagnostics.)",
                    (unsigned long)failures)];
    }
    [self alert:TBL(@"Done") message:msg];
}

// Returns the number of files that failed to delete so we can report back to
// the user instead of pretending everything went fine.
- (NSUInteger)cleanTarget:(RMTarget *)t {
    if (t.filesTrash) {
        NSUInteger fails = 0;
        for (NSString *dir in [self filesTrashDirectories])
            fails += [self deleteContentsOfDirectory:dir needsRoot:NO];
        return fails;
    }
    if (t.orphanContainers)  return [self cleanOrphanedContainers:t];
    if (t.appSubpath)        return [self cleanAppSubpath:t];
    if (t.whitelistSubdirs)  return [self cleanWhitelistedSubdirs:t];
    return [self cleanPlainDirectory:t];
}

- (NSUInteger)cleanOrphanedContainers:(RMTarget *)t {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSSet *installed = [self installedBundleIDs];
    NSArray *guids = [fm contentsOfDirectoryAtPath:t.directory error:nil];
    NSUInteger fails = 0;
    for (NSString *guid in guids) {
        NSString *path = [t.directory stringByAppendingPathComponent:guid];
        NSString *metaPath = [path stringByAppendingPathComponent:
                              @".com.apple.mobile_container_manager.metadata.plist"];
        NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:metaPath];
        NSString *bid = meta[@"MCMMetadataIdentifier"];
        if (bid && ![installed containsObject:bid]) {
            NSError *err = nil;
            if (![fm removeItemAtPath:path error:&err]) {
                NSLog(@"[TrollBox/Reclaim] orphan rm %@ err=%@", path, err);
                fails++;
            }
        }
    }
    return fails;
}

- (NSUInteger)cleanPlainDirectory:(RMTarget *)t {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSDirectoryEnumerator *e = [fm enumeratorAtPath:t.directory];
    NSString *rel;
    NSUInteger fails = 0;
    while ((rel = [e nextObject])) {
        if (t.globPattern && ![rel containsString:t.globPattern]) continue;
        NSString *full = [t.directory stringByAppendingPathComponent:rel];
        NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];
        if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        if (![self deleteFile:full needsRoot:t.needsRoot]) fails++;
    }
    return fails;
}

- (NSUInteger)cleanAppSubpath:(RMTarget *)t {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSSet *installed = [self installedBundleIDs];
    NSArray *guids = [fm contentsOfDirectoryAtPath:t.directory error:nil];
    NSUInteger fails = 0;
    for (NSString *guid in guids) {
        NSString *containerPath = [t.directory stringByAppendingPathComponent:guid];
        NSString *metaPath = [containerPath stringByAppendingPathComponent:
                              @".com.apple.mobile_container_manager.metadata.plist"];
        NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:metaPath];
        NSString *bid = meta[@"MCMMetadataIdentifier"];
        if (!bid || ![installed containsObject:bid]) continue;
        NSString *subPath = [containerPath stringByAppendingPathComponent:t.perAppRelative];
        fails += [self deleteContentsOfDirectory:subPath needsRoot:NO];
    }
    return fails;
}

- (NSUInteger)cleanWhitelistedSubdirs:(RMTarget *)t {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSUInteger fails = 0;
    for (NSString *name in t.allowedSubdirs) {
        NSString *path = [t.directory stringByAppendingPathComponent:name];
        if ([fm fileExistsAtPath:path]) {
            fails += [self deleteContentsOfDirectory:path needsRoot:NO];
        }
    }
    return fails;
}

// Deletes the children of `dir` but keeps the dir itself so iOS doesn't
// recreate it empty during the next operation.
- (NSUInteger)deleteContentsOfDirectory:(NSString *)dir needsRoot:(BOOL)needsRoot {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *children = [fm contentsOfDirectoryAtPath:dir error:nil];
    NSUInteger fails = 0;
    for (NSString *name in children) {
        NSString *full = [dir stringByAppendingPathComponent:name];
        if (![self deleteFile:full needsRoot:needsRoot]) fails++;
    }
    return fails;
}

// Common delete path with error capture + rootSpawn fallback.
- (BOOL)deleteFile:(NSString *)path needsRoot:(BOOL)needsRoot {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSError *err = nil;
    if ([fm removeItemAtPath:path error:&err]) return YES;
    // If the file is root-owned and setuid(0) didn't elevate, fall back to
    // rootSpawn /bin/rm to force it.
    if (needsRoot || [err.domain isEqualToString:NSCocoaErrorDomain]) {
        // Bundled `rm` first (stock iOS has no /bin/rm); /bin/rm only as a
        // last resort for jailbroken devices where it does exist.
        int rc = [TBTweakTools runTool:@"rm" args:@[@"-rf", path]
                                stdOut:NULL stdErr:NULL];
        if (rc != 0) rc = [TBProcessUtils rootSpawn:@"/bin/rm" args:@[@"-rf", path]
                                             stdOut:NULL stdErr:NULL];
        if (rc == 0) return YES;
        NSLog(@"[TrollBox/Reclaim] rm %@ err=%@ (rootSpawn rc=%d)", path, err, rc);
    } else {
        NSLog(@"[TrollBox/Reclaim] rm %@ err=%@", path, err);
    }
    return NO;
}

#pragma mark - Helpers

- (NSString *)humanBytes:(unsigned long long)bytes {
    NSByteCountFormatter *f = [[NSByteCountFormatter alloc] init];
    f.countStyle = NSByteCountFormatterCountStyleBinary;
    return [f stringFromByteCount:(long long)bytes];
}

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
