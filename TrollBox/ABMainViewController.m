#import "ABMainViewController.h"
#import "TBSupervisionManager.h"
#import "TBProcessUtils.h"
#import "TBLocalHTTPServer.h"
#import "TBPACServer.h"
#import "TBTheme.h"
#import "TBL10n.h"

// Private MCProfileConnection — we have the entitlement
// com.apple.managedconfiguration.profiled-access which lets us install /
// remove profiles silently (no "Profile Downloaded" Settings dance).
@interface MCProfileConnection : NSObject
+ (instancetype)sharedConnection;
- (id)installProfileData:(NSData *)data outError:(NSError **)err;
- (id)installProfileAtURL:(NSURL *)url outError:(NSError **)err;
- (id)removeProfileWithIdentifier:(NSString *)identifier outError:(NSError **)err;
- (NSArray *)installedProfilesWithScope:(int)scope;
@end

// NSUserDefaults keys.
// Level (v2.4): 0 = MYbloXX (the original MYbloXX list, Facebook/Instagram
// login allowed — 65 KB, the version known to work), 1 = StevenBlack
// (MYbloXX + StevenBlack master/hosts, deduplicated). v2.3's "No temptation"
// level is gone: its 5.4 MB PAC (and the 3.1 MB Standard one) were most
// likely too big for iOS, which then silently connected DIRECT.
static NSString * const kABModeKey          = @"TBABStrengthMode";
// User-maintained allow / block lists (arrays of host strings). Local mode
// only — a GitHub pre-built PAC can't carry per-user domains.
static NSString * const kABAllowListKey     = @"TBABUserAllowList";
static NSString * const kABBlockListKey     = @"TBABUserBlockList";
static NSString * const kABLastRefreshDate  = @"TBABLastStevenBlackRefresh";

// Strength modes.
typedef NS_ENUM(NSInteger, ABStrengthMode) {
    ABModeMYbloXX     = 0,
    ABModeStevenBlack = 1,
};
// 2.1.0 — blocklist source: YES = local server on the iPhone, NO = GitHub.
NSString * const kABSourceLocalKey = @"TBABSourceLocal";
// v2.4: assets of the rolling release, by its tag name ("latest") —
// /releases/download/latest/<file> is the asset itself. The previous
// /releases/latest/download/<file> asked GitHub for "the release flagged
// Latest" first and redirected there. Keep in sync with generate-mobileconfigs.py.
#define kABReleaseDownloadFormat @"https://github.com/1992Ade/TrollBox/releases/download/latest/%@"

// Must match generate-mobileconfigs.py. The pre-2.1.0 in-app builder used
// com.trollbox.adblock — still recognised for status / removal.
static NSString * const kABProfileIdentifier       = @"com.rockylabs.trollbox.adblock";
static NSString * const kABLegacyProfileIdentifier = @"com.trollbox.adblock";

// Sandbox location where a user-refreshed PAC is cached. If present, overrides
// the bundled baseline.
static NSString *ABSandboxPACPath(NSString *baseName) {
    return [[TBPACServer updatedPACDirectory] stringByAppendingPathComponent:
            [NSString stringWithFormat:@"Updated_%@", baseName]];
}

@interface ABMainViewController ()
@property (strong, nonatomic) UISwitch *superviseSwitch;
@property (strong, nonatomic) UISwitch *localSourceSwitch;
// In-memory mirrors of the user allow / block lists (mutable host strings).
@property (strong, nonatomic) NSMutableArray<NSString *> *allowList;
@property (strong, nonatomic) NSMutableArray<NSString *> *blockList;
@property (strong, nonatomic) UIDocumentInteractionController *debHandoff;
// Last /ping result (probed off the main thread): 0 = nothing answers,
// 1 = TrollBox's own server, 2 = the jailbreak service.
@property (assign, nonatomic) NSInteger serverState;
@property (readonly, nonatomic) BOOL serviceUp;
@end

@implementation ABMainViewController

+ (void)initialize {
    if (self != [ABMainViewController class]) return;
    // Local source is the recommended default: it's the only mode that can
    // keep the blocklist current (manual Refresh re-downloads StevenBlack)
    // regardless of the app's build date. registerDefaults only sets this
    // for users who have never chosen a source, so existing installs keep
    // whatever they picked.
    // v2.3: GitHub is now the default — the local list only stays up
    // permanently with the jailbreak service (see TBPACServer.h).
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{ kABSourceLocalKey: @NO }];
}

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TBL(@"Ad Blocking");
    [TBTheme applyToViewController:self];
    self.tableView.backgroundColor = [TBTheme background];

    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];

    self.allowList = [[self persistedListForKey:kABAllowListKey] mutableCopy];
    self.blockList = [[self persistedListForKey:kABBlockListKey] mutableCopy];

    self.superviseSwitch = [self switchOn:[TBSupervisionManager isSupervised]];
    self.localSourceSwitch = [self switchOn:[d boolForKey:kABSourceLocalKey]];
    [self.localSourceSwitch addTarget:self action:@selector(didToggleSource:)
                     forControlEvents:UIControlEventValueChanged];
    [self.superviseSwitch addTarget:self action:@selector(didToggleSupervise:)
                   forControlEvents:UIControlEventValueChanged];
}

- (ABStrengthMode)currentMode {
    return (ABStrengthMode)[[NSUserDefaults standardUserDefaults] integerForKey:kABModeKey];
}

- (NSArray<NSString *> *)persistedListForKey:(NSString *)key {
    NSArray *a = [[NSUserDefaults standardUserDefaults] arrayForKey:key];
    return [a isKindOfClass:[NSArray class]] ? a : @[];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.superviseSwitch.on = [TBSupervisionManager isSupervised];
    [TBTheme applyToViewController:self];
    self.tableView.backgroundColor = [TBTheme background];
    [self.tableView reloadData];
    [self probeService:nil];
}

- (BOOL)serviceUp { return self.serverState == 2; }

// Pings the local list server off the main thread, then refreshes the table.
// v2.4: in local mode, (re)starts TrollBox's own server first when nothing
// answers (no jailbreak needed).
- (void)probeService:(void (^)(BOOL up))done {
    BOOL local = [self isLocalSource];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (local) [TBPACServer ensureRunning];
        NSInteger st = [TBPACServer serverState];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.serverState = st;
            [self.tableView reloadData];
            if (done) done(st != 0);
        });
    });
}

- (BOOL)isLocalSource {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kABSourceLocalKey];
}

// Date the bundled blocklist was built (written by the Makefile).
- (NSString *)bundledListDate {
    NSString *p = [[TBPACServer bundledPACDirectory] stringByAppendingPathComponent:@"BUILD_DATE"];
    NSString *d = [[NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil]
                   stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    return d.length ? d : @"?";
}

// The date the list actually in use was built: the last StevenBlack refresh
// if there was one, otherwise the bundled list's build date.
- (NSString *)effectiveListDate {
    NSDate *last = [[NSUserDefaults standardUserDefaults] objectForKey:kABLastRefreshDate];
    if (last) {
        NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
        fmt.dateStyle = NSDateFormatterMediumStyle;
        fmt.timeStyle = NSDateFormatterNoStyle;
        return [fmt stringFromDate:last];
    }
    return [self bundledListDate];
}

- (UISwitch *)switchOn:(BOOL)on {
    UISwitch *s = [[UISwitch alloc] init];
    s.on = on;
    return s;
}

#pragma mark - Table sections

// 0: Status
// 1: Strength mode (Standard / No temptation)
// 2: Allowlist (local)
// 3: Blocklist (local)
// 4: Blocklist source (GitHub / local)
// 5: Supervision (status + toggle)
// 6: Install / Remove
// 7: Blocklist maintenance (dates + refresh button)

enum { ABSecStatus = 0, ABSecMode, ABSecAllow, ABSecBlock, ABSecSource,
       ABSecSupervise, ABSecProfile, ABSecMaint, ABSecCount };

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return ABSecCount; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    switch (s) {
        case ABSecStatus:    return 1;
        case ABSecMode:      return 2;                          // Standard / No temptation
        case ABSecAllow:     return self.allowList.count + 1;   // +1 "Add"
        case ABSecBlock:     return self.blockList.count + 1;   // +1 "Add"
        case ABSecSource:    return 2;                          // Local toggle + jailbreak service
        case ABSecSupervise: return 2;
        case ABSecProfile:   return 2;
        case ABSecMaint:     return 3;
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    switch (s) {
        case ABSecMode:      return TBL(@"Filtering level");
        case ABSecAllow:     return TBL(@"Allowlist (local)");
        case ABSecBlock:     return TBL(@"Blocklist (local)");
        case ABSecSource:    return TBL(@"Blocklist source");
        case ABSecSupervise: return TBL(@"Supervision");
        case ABSecProfile:   return TBL(@"Profile");
        case ABSecMaint:     return TBL(@"Blocklist maintenance");
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == ABSecStatus) {
        return TBL(@"Blocks ads, trackers, crypto-miners and anti-revoke endpoints system-wide with a Global HTTP Proxy profile (MYbloXX mechanism) using the MYbloXX list (optionally + StevenBlack). The filtering decision is made on the iPhone: no MITM, no HTTPS decryption, no third-party server sees which sites you visit. Facebook/Instagram login always works. Apps that ignore the system proxy are not filtered.");
    }
    if (s == ABSecMode) {
        return TBL(@"• MYbloXX: the original MYbloXX list (ads, trackers, crypto-miners, anti-revoke), Facebook/Instagram login allowed. Small and proven.\n• StevenBlack: MYbloXX plus the StevenBlack list (about 90,000 more domains: malware, phishing, lesser-known trackers). Much bigger list — if ads stop being blocked with it, go back to MYbloXX.");
    }
    if (s == ABSecAllow) {
        return TBL(@"Domains here are never blocked (the PAC returns them directly) — use it to un-break a site caught by a filter, e.g. a bank or a payment page. Local mode only: a GitHub pre-built list can't carry your own domains. Reinstall the profile after editing.");
    }
    if (s == ABSecBlock) {
        return TBL(@"Domains here are always blocked, on top of the chosen level. Local mode only. Reinstall the profile after editing.");
    }
    if (s == ABSecSource) {
        return TBL(@"The profile only stores the address of the blocklist (a PAC — a small proxy auto-config script iOS re-reads periodically); the list itself lives at that address.\n\nOFF — GitHub (default): iOS reads the PAC straight from TrollBox's GitHub release. Works without a jailbreak, whether TrollBox is open or not; the list is as fresh as the last release. GitHub only sees your IP when iOS fetches the list, never the sites you visit.\n\nON — Local: the list is served from this iPhone (127.0.0.1); you keep it current with Refresh below and can add your own allowed / blocked domains. Without a jailbreak, TrollBox serves it itself; iOS may stop that server once you leave TrollBox (reopen TrollBox to restart it). With a jailbreak (iOS 15 or later), the jailbreak service above keeps it running permanently.\n\nChanging the source (or the level) re-reads a different address, so it requires reinstalling the profile.");
    }
    if (s == ABSecSupervise) {
        return TBL(@"iOS only accepts the Global HTTP Proxy payload on a supervised device. TrollBox spoofs supervision (same mechanism as the Supervise section).");
    }
    if (s == ABSecProfile) {
        return TBL(@"Installing or removing the profile only takes effect after you restart your iPhone (same as MYbloXX). In local mode, open TrollBox once after the restart (or re-jailbreak, with the jailbreak service) so the local list is served again.");
    }
    if (s == ABSecMaint) {
        return TBL(@"Refresh is manual: it downloads the latest StevenBlack list and rebuilds the local list, used right away in local mode. Installing the profile also tries a refresh first. A refresh every week or two keeps the list fresh; even months-old lists still block the vast majority. If the download fails, the last list stays in use.");
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleSubtitle
                             reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.detailTextLabel.numberOfLines = 0;

    if (ip.section == 0) {
        BOOL installed = [self isProfileInstalled];
        cell.textLabel.text = installed ? TBL(@"✅ Profile installed") : TBL(@"❌ No profile installed");
        NSString *listLine = TBLF(@"List from %@", [self effectiveListDate]);
        if (installed && [self isLocalSource]) {
            NSString *srv = self.serverState == 2 ? TBL(@"Local list: jailbreak service running (always on)")
                          : self.serverState == 1 ? TBL(@"Local list: TrollBox's own server running (no jailbreak). iOS may stop it once you leave TrollBox.")
                                                  : TBL(@"⚠️ Local list server stopped — reopen this screen to restart it");
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@\n%@", [self currentConfigurationSummary], listLine, srv];
        } else if (installed) {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@", [self currentConfigurationSummary], listLine];
        } else {
            cell.detailTextLabel.text = TBL(@"Pick a level below, then tap Install.");
        }
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else if (ip.section == ABSecMode) {
        ABStrengthMode mode = [self currentMode];
        if (ip.row == ABModeMYbloXX) {
            cell.textLabel.text = @"MYbloXX";
            cell.detailTextLabel.text = TBL(@"Original MYbloXX list, Facebook/Instagram login allowed");
            cell.accessoryType = (mode == ABModeMYbloXX)
                ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        } else {
            cell.textLabel.text = @"StevenBlack";
            cell.detailTextLabel.text = TBL(@"MYbloXX + StevenBlack (much bigger list)");
            cell.accessoryType = (mode == ABModeStevenBlack)
                ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        }

    } else if (ip.section == ABSecAllow) {
        if (ip.row < (NSInteger)self.allowList.count) {
            cell.textLabel.text = self.allowList[ip.row];
            cell.detailTextLabel.text = TBL(@"✓ always allowed");
            cell.detailTextLabel.textColor = [UIColor systemGreenColor];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = TBL(@"＋ Add allowed domain");
            cell.textLabel.textColor = [UIColor systemBlueColor];
        }

    } else if (ip.section == ABSecBlock) {
        if (ip.row < (NSInteger)self.blockList.count) {
            cell.textLabel.text = self.blockList[ip.row];
            cell.detailTextLabel.text = TBL(@"⊘ always blocked");
            cell.detailTextLabel.textColor = [UIColor systemRedColor];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = TBL(@"＋ Add blocked domain");
            cell.textLabel.textColor = [UIColor systemBlueColor];
        }

    } else if (ip.section == ABSecSource && ip.row == 1) {
        BOOL ios15 = [TBPACServer serviceSupported];
        cell.textLabel.text = TBL(@"Install the jailbreak service (Sileo / Zebra)");
        cell.textLabel.textColor = ios15 ? [UIColor systemBlueColor] : [UIColor systemGrayColor];
        cell.detailTextLabel.text = !ios15 ? TBL(@"iOS 15 or later required.")
            : self.serviceUp ? TBL(@"✅ Installed and running.")
                             : TBL(@"Optional: keeps the local list running when TrollBox is closed.");
        cell.selectionStyle = ios15 ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;

    } else if (ip.section == ABSecSource) {
        cell.textLabel.text = TBL(@"Local list (on this iPhone)");
        cell.detailTextLabel.text = [self isLocalSource] ? @"http://127.0.0.1:47321" : TBL(@"GitHub release");
        cell.accessoryView = self.localSourceSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else if (ip.section == ABSecSupervise) {
        if (ip.row == 0) {
            if ([TBSupervisionManager isSupervisedByExternalMDM]) {
                cell.textLabel.text = TBL(@"⚠️ External MDM detected");
                cell.detailTextLabel.text = TBL(@"Don't override — your MDM may push policies.");
            } else if ([TBSupervisionManager isSupervised]) {
                NSString *org = [TBSupervisionManager organizationName];
                cell.textLabel.text = TBL(@"✅ Supervised (spoofed by TrollBox)");
                cell.detailTextLabel.text = org.length ? org : TBL(@"No organisation name set.");
            } else {
                cell.textLabel.text = TBL(@"❌ Not supervised");
                cell.detailTextLabel.text = TBL(@"Required for ad blocking profile install.");
            }
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = TBL(@"Spoof supervision");
            cell.accessoryView = self.superviseSwitch;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        }

    } else if (ip.section == ABSecProfile) {
        if (ip.row == 0) {
            cell.textLabel.text = TBL(@"Install profile");
            cell.textLabel.textColor = [UIColor systemBlueColor];
        } else {
            cell.textLabel.text = TBL(@"Remove profile");
            cell.textLabel.textColor = [UIColor systemOrangeColor];
        }
        cell.textLabel.textAlignment = NSTextAlignmentCenter;

    } else {
        if (ip.row == 0) {
            cell.textLabel.text = TBL(@"Built-in list");
            cell.detailTextLabel.text = [self bundledListDate];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else if (ip.row == 1) {
            NSDate *last = [[NSUserDefaults standardUserDefaults] objectForKey:kABLastRefreshDate];
            cell.textLabel.text = TBL(@"Last refresh");
            if (last) {
                NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
                fmt.dateStyle = NSDateFormatterMediumStyle;
                fmt.timeStyle = NSDateFormatterShortStyle;
                cell.detailTextLabel.text = [fmt stringFromDate:last];
            } else {
                cell.detailTextLabel.text = TBL(@"never (built-in list in use)");
            }
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = TBL(@"Refresh blocklist from StevenBlack");
            cell.textLabel.textColor = [UIColor systemGreenColor];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == ABSecMode) {
        [self selectMode:(ABStrengthMode)ip.row];
    } else if (ip.section == ABSecAllow && ip.row == (NSInteger)self.allowList.count) {
        [self promptAddDomainToList:kABAllowListKey];
    } else if (ip.section == ABSecBlock && ip.row == (NSInteger)self.blockList.count) {
        [self promptAddDomainToList:kABBlockListKey];
    } else if (ip.section == ABSecProfile && ip.row == 0) {
        [self doInstallProfile];
    } else if (ip.section == ABSecProfile && ip.row == 1) {
        [self doRemoveProfile];
    } else if (ip.section == ABSecMaint && ip.row == 2) {
        [self doRefreshStevenBlackThen:nil];
    } else if (ip.section == ABSecSource && ip.row == 1) {
        [self offerJailbreakService:[tv cellForRowAtIndexPath:ip]];
    }
}

#pragma mark - Jailbreak service (v2.3)

// Like ViPER Player: hand the embedded .deb to Sileo / Zebra via "Open in…".
- (void)offerJailbreakService:(UITableViewCell *)cell {
    if (![[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){15, 0, 0}]) return;
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Jailbreak service")
                         message:TBL(@"Which kind of jailbreak? (iOS 15 or later)")
                  preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Rootless (Dopamine, palera1n…)")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { [self handOffServiceDeb:NO from:cell]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"RootHide (Dopamine-RootHide…)")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { [self handOffServiceDeb:YES from:cell]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    ac.popoverPresentationController.sourceView = cell ?: self.view;
    ac.popoverPresentationController.sourceRect = cell ? cell.bounds : self.view.bounds;
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)handOffServiceDeb:(BOOL)roothide from:(UITableViewCell *)cell {
    NSString *src = [TBPACServer serviceDebPathForRoothide:roothide];
    if (!src) {
        [self alert:TBL(@"Package missing")
            message:TBL(@"This build doesn't contain the service package. Download it from the TrollBox GitHub release instead.")];
        return;
    }
    // Copy out of the bundle so the receiving app gets a plain, readable file.
    NSString *dst = [NSTemporaryDirectory() stringByAppendingPathComponent:src.lastPathComponent];
    [[NSFileManager defaultManager] removeItemAtPath:dst error:nil];
    [[NSFileManager defaultManager] copyItemAtPath:src toPath:dst error:nil];
    self.debHandoff = [UIDocumentInteractionController interactionControllerWithURL:[NSURL fileURLWithPath:dst]];
    UIView *v = cell ?: self.view;
    if (![self.debHandoff presentOpenInMenuFromRect:v.bounds inView:v animated:YES]) {
        [self alert:TBL(@"No package manager")
            message:TBL(@"No app can open .deb files. Install Sileo or Zebra from your jailbreak first.")];
    }
}

#pragma mark - Mode + custom-list handlers

- (void)selectMode:(ABStrengthMode)mode {
    if (mode == [self currentMode]) return;
    [[NSUserDefaults standardUserDefaults] setInteger:mode forKey:kABModeKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:ABSecMode]
                  withRowAnimation:UITableViewRowAnimationAutomatic];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:ABSecStatus]
                  withRowAnimation:UITableViewRowAnimationNone];
    if ([self isProfileInstalled]) {
        [self alert:TBL(@"Re-install the profile")
            message:TBL(@"The level changed, so the profile now points at a different list. Tap Install profile to apply it.")];
    }
}

- (NSMutableArray<NSString *> *)listForKey:(NSString *)key {
    return [key isEqualToString:kABAllowListKey] ? self.allowList : self.blockList;
}

- (NSInteger)sectionForListKey:(NSString *)key {
    return [key isEqualToString:kABAllowListKey] ? ABSecAllow : ABSecBlock;
}

- (void)persistList:(NSArray *)list forKey:(NSString *)key {
    [[NSUserDefaults standardUserDefaults] setObject:list forKey:key];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

// Pull a bare lowercase host out of whatever the user typed (scheme / path
// stripped), or nil if it isn't a plausible host.
- (NSString *)normalizeHost:(NSString *)raw {
    NSString *h = [[raw stringByTrimmingCharactersInSet:
                    NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
    NSRange scheme = [h rangeOfString:@"://"];
    if (scheme.location != NSNotFound) h = [h substringFromIndex:scheme.location + 3];
    NSRange slash = [h rangeOfString:@"/"];
    if (slash.location != NSNotFound) h = [h substringToIndex:slash.location];
    while ([h hasPrefix:@"."]) h = [h substringFromIndex:1];
    if (![h containsString:@"."] || h.length < 3) return nil;
    return h;
}

- (void)promptAddDomainToList:(NSString *)key {
    BOOL allow = [key isEqualToString:kABAllowListKey];
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:(allow ? TBL(@"Allow a domain") : TBL(@"Block a domain"))
                         message:TBL(@"Enter a host, e.g. example.com. Applies in local mode; reinstall the profile after editing.")
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"example.com";
        tf.keyboardType = UIKeyboardTypeURL;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Add") style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        NSString *host = [self normalizeHost:ac.textFields.firstObject.text];
        if (!host.length) {
            [self alert:TBL(@"Invalid host") message:TBL(@"That doesn't look like a domain.")];
            return;
        }
        NSMutableArray *list = [self listForKey:key];
        if (![list containsObject:host]) {
            [list addObject:host];
            [self persistList:list forKey:key];
            [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:[self sectionForListKey:key]]
                          withRowAnimation:UITableViewRowAnimationAutomatic];
        }
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == ABSecAllow) return ip.row < (NSInteger)self.allowList.count;
    if (ip.section == ABSecBlock) return ip.row < (NSInteger)self.blockList.count;
    return NO;
}

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style
 forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete) return;
    NSString *key = (ip.section == ABSecAllow) ? kABAllowListKey : kABBlockListKey;
    NSMutableArray *list = [self listForKey:key];
    if (ip.row < (NSInteger)list.count) {
        [list removeObjectAtIndex:ip.row];
        [self persistList:list forKey:key];
        [tv reloadSections:[NSIndexSet indexSetWithIndex:ip.section]
          withRowAnimation:UITableViewRowAnimationAutomatic];
    }
}

- (void)didToggleSource:(UISwitch *)sw {
    [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:kABSourceLocalKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    // v2.4: local works without a jailbreak again (TrollBox's own server).
    if (sw.on) {
        [self probeService:nil];
    } else {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [TBPACServer stop]; });
    }
    [self.tableView reloadData];
    if ([self isProfileInstalled]) {
        [self alert:TBL(@"Re-install the profile")
            message:TBL(@"The installed profile still points to the previous source. Tap Install profile to switch.")];
    }
}

- (void)didToggleSupervise:(UISwitch *)sw {
    if ([TBSupervisionManager isSupervisedByExternalMDM]) {
        [self alert:TBL(@"External MDM")
            message:TBL(@"This device is supervised by an external MDM. "
                    @"TrollBox won't overwrite that configuration.")];
        sw.on = YES;
        return;
    }
    NSError *err = nil;
    BOOL ok;
    if (sw.on) {
        ok = [TBSupervisionManager supervise:nil error:&err];
    } else {
        ok = [TBSupervisionManager unsupervise:&err];
    }
    if (!ok) {
        [self alert:TBL(@"Supervision write failed")
            message:err.localizedDescription ?: TBL(@"unknown")];
        sw.on = !sw.on;
        return;
    }
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:3]
                  withRowAnimation:UITableViewRowAnimationAutomatic];
}

#pragma mark - PAC selection

- (NSString *)pickedPACBaseName {
    return ([self currentMode] == ABModeStevenBlack)
        ? @"MYbloXXStevenBlack.pac" : @"MYbloXXOriginal.pac";
}

// Maps the strength mode → the matching pre-signed .mobileconfig name on
// GitHub Releases. 2 levels × 2 sources = 4 mobileconfigs, same set the
// Python generator builds. No OTA, no noFB (FB login is always allowed).
- (NSString *)pickedFlavor {
    return ([self currentMode] == ABModeStevenBlack) ? @"StevenBlack" : @"MYbloXX";
}

- (NSString *)pickedReleaseMobileconfigName {
    NSString *flavor = [self pickedFlavor];
    NSString *source = [self isLocalSource] ? @"local" : @"github";
    return [NSString stringWithFormat:@"TrollBoxAdBlock-%@-%@.mobileconfig",
            flavor, source];
}

- (NSURL *)pickedReleaseMobileconfigURL {
    NSString *name = [self pickedReleaseMobileconfigName];
    NSString *urlStr = [NSString stringWithFormat:
        kABReleaseDownloadFormat, name];
    return [NSURL URLWithString:urlStr];
}

- (NSString *)pickedPACPath {
    NSString *name = [self pickedPACBaseName];
    NSString *sandbox = ABSandboxPACPath(name);
    if ([[NSFileManager defaultManager] fileExistsAtPath:sandbox]) return sandbox;
    NSString *bundled = [[NSBundle mainBundle] pathForResource:
                         [name stringByDeletingPathExtension]
                                                        ofType:@"pac"
                                                   inDirectory:@"AdBlock/PAC"];
    if (!bundled) {
        // Fallback: Makefile may have placed them directly under the .app root/AdBlock/PAC/.
        NSString *appPath = [[NSBundle mainBundle] bundlePath];
        bundled = [appPath stringByAppendingPathComponent:
                   [NSString stringWithFormat:@"AdBlock/PAC/%@", name]];
        if (![[NSFileManager defaultManager] fileExistsAtPath:bundled]) bundled = nil;
    }
    return bundled;
}

#pragma mark - Install / remove

- (NSString *)currentConfigurationSummary {
    NSMutableArray *bits = [NSMutableArray array];
    [bits addObject:[self pickedFlavor]];
    if (self.allowList.count) [bits addObject:TBLF(@"%lu allowed", (unsigned long)self.allowList.count)];
    if (self.blockList.count) [bits addObject:TBLF(@"%lu blocked", (unsigned long)self.blockList.count)];
    return [bits componentsJoinedByString:@" · "];
}

- (NSArray *)installedProfilesForScope:(int)scope on:(id)mc {
    @try {
        NSMethodSignature *sig = [mc methodSignatureForSelector:
                                  @selector(installedProfilesWithScope:)];
        if (!sig) return nil;
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = mc;
        inv.selector = @selector(installedProfilesWithScope:);
        [inv setArgument:&scope atIndex:2];
        [inv invoke];
        void *raw = NULL;
        [inv getReturnValue:&raw];
        NSArray *out = (__bridge NSArray *)raw;
        return [out isKindOfClass:[NSArray class]] ? out : nil;
    } @catch (NSException *e) {
        return nil;
    }
}

// Pulls an identifier out of whatever installedProfilesWithScope: returns —
// across iOS 14/15/16 the element is sometimes an MCProfile (identifier /
// profileIdentifier / payloadIdentifier), sometimes a plain dictionary.
- (NSString *)identifierOfProfileObject:(id)prof {
    for (NSString *sel in @[@"profileIdentifier", @"identifier", @"payloadIdentifier"]) {
        @try {
            if ([prof respondsToSelector:NSSelectorFromString(sel)]) {
                id v = [prof performSelector:NSSelectorFromString(sel)];
                if ([v isKindOfClass:[NSString class]]) return v;
            }
        } @catch (NSException *e) {}
    }
    @try {
        if ([prof isKindOfClass:[NSDictionary class]]) {
            for (NSString *k in @[@"PayloadIdentifier", @"ProfileIdentifier", @"identifier"]) {
                id v = prof[k];
                if ([v isKindOfClass:[NSString class]]) return v;
            }
        }
    } @catch (NSException *e) {}
    return nil;
}

- (BOOL)identifierIsOurs:(NSString *)ident {
    return [ident isKindOfClass:[NSString class]] &&
           ([ident isEqualToString:kABProfileIdentifier] ||
            [ident isEqualToString:kABLegacyProfileIdentifier]);
}

- (BOOL)isProfileInstalled {
    // Our profile installs at PayloadScope = System, so a scope-0 (user)
    // query misses it. Prefer installedProfileIdentifiers (scope-agnostic,
    // returns NSString ids); fall back to querying BOTH user (0) and
    // system (1) scopes and reading the id under its several possible names.
    // Every private-API step is wrapped — on failure we report NO rather
    // than crash the first time the section opens.
    @try {
        Class mcClass = NSClassFromString(@"MCProfileConnection");
        if (!mcClass || ![mcClass respondsToSelector:@selector(sharedConnection)]) return NO;
        id mc = [mcClass sharedConnection];
        if (!mc) return NO;

        // 1) installedProfileIdentifiers → NSArray<NSString *>
        @try {
            SEL idsSel = NSSelectorFromString(@"installedProfileIdentifiers");
            if ([mc respondsToSelector:idsSel]) {
                id ids = [mc performSelector:idsSel];
                if ([ids isKindOfClass:[NSArray class]]) {
                    for (id ident in ids) if ([self identifierIsOurs:ident]) return YES;
                }
            }
        } @catch (NSException *e) {}

        // 2) installedProfilesWithScope: for user + system
        if ([mc respondsToSelector:@selector(installedProfilesWithScope:)]) {
            for (int scope = 0; scope <= 1; scope++) {
                for (id prof in [self installedProfilesForScope:scope on:mc]) {
                    if ([self identifierIsOurs:[self identifierOfProfileObject:prof]]) return YES;
                }
            }
        }
    } @catch (NSException *outer) {
        NSLog(@"[TrollBox/AdBlock] isProfileInstalled outer catch: %@", outer);
    }
    return NO;
}

- (void)doInstallProfile {
    // 0. Must be supervised.
    if (![TBSupervisionManager isSupervised]) {
        [self alert:TBL(@"Supervision required")
            message:TBL(@"Turn on \"Spoof supervision\" first. iOS refuses the Global HTTP Proxy payload on non-supervised devices.")];
        return;
    }
    if ([self isLocalSource]) [self prepareLocalThenInstall];
    else                      [self prepareGitHubThenInstall];
}

// Local source: refresh the list first; if that fails, offer the built-in
// list (with its build date). Then make sure the local server is up.
- (void)prepareLocalThenInstall {
    [self doRefreshStevenBlackThen:^(BOOL ok) {
        void (^go)(void) = ^{
            [self probeService:^(BOOL up) {
                if (!up) {
                    [self alert:TBL(@"Local server failed")
                        message:TBL(@"TrollBox couldn't start its local list server. Switch the blocklist source to GitHub, or try again.")];
                    return;
                }
                [self chooseInstallRoute];
            }];
        };
        if (ok) { go(); return; }
        UIAlertController *ac = [UIAlertController
            alertControllerWithTitle:TBL(@"Couldn't refresh the list")
                             message:TBLF(@"Install with the built-in list from %@ instead?", [self bundledListDate])
                      preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Use built-in list") style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *x) { go(); }]];
        [self presentViewController:ac animated:YES completion:nil];
    }];
}

// GitHub source: check that the list is online before installing. If
// it isn't, offer the local source with the built-in list.
- (void)prepareGitHubThenInstall {
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:
        kABReleaseDownloadFormat, [self pickedPACBaseName]]];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.HTTPMethod = @"HEAD";
    req.timeoutInterval = 15;
    [[[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSInteger code = [r isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)r).statusCode : 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (code >= 200 && code < 400) { [self chooseInstallRoute]; return; }
            UIAlertController *ac = [UIAlertController
                alertControllerWithTitle:TBL(@"GitHub list unreachable")
                                 message:TBLF(@"Use the local list instead (built-in list from %@, refreshed if possible)?", [self bundledListDate])
                          preferredStyle:UIAlertControllerStyleAlert];
            [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
            [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Use local list") style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction *x) {
                self.localSourceSwitch.on = YES;
                [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kABSourceLocalKey];
                [self.tableView reloadData];
                [self prepareLocalThenInstall];
            }]];
            [self presentViewController:ac animated:YES completion:nil];
        });
    }] resume];
}

- (void)chooseInstallRoute {
    // Two install paths only:
    //   1. Localhost HTTP server + Safari — we spin up a 127.0.0.1
    //      listener that serves our in-app-built mobileconfig with the
    //      right Content-Type; Safari recognises it and routes to
    //      Settings → Profile Downloaded.
    //   2. Save to Files — user installs manually from Files afterwards.
    UIAlertController *choose = [UIAlertController
        alertControllerWithTitle:TBL(@"Install the Ad Blocking profile")
                         message:TBL(@"1. Safari: TrollBox opens the profile in Safari, which sends it to Settings → Profile Downloaded.\n\n2. Save to Files: save the profile, then tap it in Files (at the root of On My iPhone) to install.\n\nAfter installing in Settings, restart your iPhone — ad blocking only takes effect after a restart.")
                  preferredStyle:UIAlertControllerStyleActionSheet];
    [choose addAction:[UIAlertAction actionWithTitle:TBL(@"Safari")
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *a) {
        [self doInstallProfileInApp];   // builds profileData then calls installViaLocalHTTPServer:
    }]];
    [choose addAction:[UIAlertAction actionWithTitle:TBL(@"Save to Files")
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *a) {
        [self buildAndShareToFiles];
    }]];
    [choose addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                               style:UIAlertActionStyleCancel handler:nil]];
    choose.popoverPresentationController.sourceView = self.view;
    choose.popoverPresentationController.sourceRect =
        CGRectMake(self.view.bounds.size.width/2, self.view.bounds.size.height/2, 1, 1);
    [self presentViewController:choose animated:YES completion:nil];
}

// Save-to-Files helper: builds the profileData and hands it to the share sheet
// with the post-save guide, without going through MCProfileConnection.
- (void)buildAndShareToFiles {
    NSData *profileData = [self buildProfileData];
    if (!profileData) return;
    [self shareProfileFallback:profileData];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self showPostSaveGuideForFilename:@"TrollBoxAdBlock.mobileconfig"];
    });
}

// Short "what to do next" sheet shown after the file lands in Files.
// Replaces the previous "Install failed" alert that led the user to
// think something was broken.
- (void)showPostSaveGuideForFilename:(NSString *)filename {
    NSString *steps =
        TBLF(@"The profile is in your Files app.\n\n"
         @"1. Open the Files app.\n"
         @"2. Browse to where you just saved %@.\n"
         @"3. Tap the file. iOS routes you to Settings.\n"
         @"4. Settings shows \"Profile Downloaded\" at the top of "
            @"the General page — tap it.\n"
         @"5. Tap Install (top right), enter your passcode, confirm "
            @"Install.\n"
         @"6. The profile is now active system-wide. Come back here "
            @"to see the status change to \"Installed\".",
         filename);
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Next: install from Files")
                         message:steps
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Open Settings")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [[UIApplication sharedApplication] openURL:
            [NSURL URLWithString:UIApplicationOpenSettingsURLString]
                                           options:@{}
                                 completionHandler:nil];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK")
                                           style:UIAlertActionStyleCancel
                                         handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

// Builds the full mobileconfig NSData from the current toggles. Nil on
// error (with an alert already shown).
//
// Layout mirrors the format verified to install on 15.8.8:
//   - PayloadScope = System (missing before, crucial)
//   - Single Global HTTP Proxy payload
//   - ProxyPACURL points to an https:// asset on our GitHub release so
//     iOS fetches the fresh merged PAC at proxy resolution time. We
//     don't inline the PAC as a data: URL because iOS 14+ rejects
//     those for ProxyPACURL.
- (NSString *)pickedProfileFileName {
    NSString *flavor = [self pickedFlavor];
    return [NSString stringWithFormat:@"TrollBoxAdBlock-%@-%@.mobileconfig", flavor,
            [self isLocalSource] ? @"local" : @"github"];
}

// 2.1.0 — the 16 profile variants are generated and CMS-signed by CI
// (MYbloXX/scripts/generate-mobileconfigs.py) and embedded in the app, so
// they open as profiles from Files as well as Safari. The in-app builder
// below is only a fallback for local builds without CI assets (unsigned:
// Safari route only).
- (NSData *)buildProfileData {
    NSString *signedPath = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:
        [@"AdBlock/Profiles" stringByAppendingPathComponent:[self pickedProfileFileName]]];
    NSData *signedData = [NSData dataWithContentsOfFile:signedPath];
    if (signedData.length) return signedData;
    return [self buildUnsignedProfileData];
}

- (NSData *)buildUnsignedProfileData {
    NSString *pacName = [self pickedPACBaseName];   // e.g. MYbloXXOriginal.pac
    NSString *pacURL = [self isLocalSource]
        ? [NSString stringWithFormat:@"http://127.0.0.1:%u/%@", kABLocalPACPort, pacName]
        : [NSString stringWithFormat:kABReleaseDownloadFormat, pacName];

    NSString *proxyTplPath = [self templatePath:@"proxy-payload.plist"];
    NSMutableDictionary *proxyPayload = [[NSMutableDictionary alloc]
        initWithContentsOfFile:proxyTplPath];
    if (!proxyPayload) {
        [self alert:TBL(@"Template missing")
            message:TBLF(@"proxy-payload.plist template not found at:\n%@",
                     proxyTplPath)];
        return nil;
    }
    proxyPayload[@"ProxyPACURL"] = pacURL;
    // v2.4: like the original MYbloXX profile, the GitHub source has no
    // direct-connection fallback — a PAC iOS can't load must show (no
    // internet) instead of silently letting everything through. Local keeps
    // it: TrollBox's own server can be stopped by iOS at any time.
    if (![self isLocalSource]) [proxyPayload removeObjectForKey:@"ProxyPACFallbackAllowed"];
    proxyPayload[@"PayloadUUID"] = [[NSUUID UUID] UUIDString];

    NSMutableArray *payloads = [NSMutableArray arrayWithObject:proxyPayload];

    NSDictionary *mobileconfig = @{
        @"PayloadContent":           payloads,
        @"PayloadDescription":       @"Blocks ads and trackers system-wide.",
        @"PayloadDisplayName":       @"TrollBox Ad Blocking",
        @"PayloadIdentifier":        kABProfileIdentifier,
        @"PayloadOrganization":      @"TrollBox",
        @"PayloadRemovalDisallowed": @NO,
        @"PayloadScope":             @"System",
        @"PayloadType":              @"Configuration",
        @"PayloadUUID":              [[NSUUID UUID] UUIDString],
        @"PayloadVersion":           @1,
    };

    NSError *plistErr = nil;
    NSData *profileData = [NSPropertyListSerialization
                            dataWithPropertyList:mobileconfig
                                          format:NSPropertyListXMLFormat_v1_0
                                         options:0
                                           error:&plistErr];
    if (!profileData) {
        [self alert:TBL(@"Serialize failed")
            message:plistErr.localizedDescription ?: TBL(@"unknown")];
        return nil;
    }
    return profileData;
}

// Localhost + Safari install. The top-level chooser routes here.
- (void)doInstallProfileInApp {
    NSData *profileData = [self buildProfileData];
    if (!profileData) return;
    [self installViaLocalHTTPServer:profileData];
}

// 2.0.7 — localhost HTTP install path. Serves the mobileconfig to
// Safari over http://127.0.0.1:<port>/TrollBoxAdBlock.mobileconfig,
// opens Safari pointing at that URL, then leaves the server up for
// 30 s while Safari fetches and routes the user to Settings → Profile
// Downloaded. This bypasses two separate iOS limitations:
//
//   • data: URLs over a certain length (our PAC-embedded profile is
//     big) crash the profile parser with "invalid signature" even when
//     the content is well-formed.
//   • file:// URLs through the share sheet route Safari's "download"
//     code path (a prompt), not its "profile" code path (which goes
//     straight to Settings).
//
// Safari treats http://127.0.0.1 as "same-origin-ish" and does not
// require HTTPS for the profile fetch, so the local server works.
- (void)installViaLocalHTTPServer:(NSData *)profileData {
    NSURL *url = [TBLocalHTTPServer
                   serveData:profileData
                 contentType:@"application/x-apple-aspen-config"
                        path:@"/TrollBoxAdBlock.mobileconfig"];
    if (!url) {
        [self alert:TBL(@"Localhost server failed")
            message:TBL(@"Couldn't bind to 127.0.0.1. Try the Files path "
                    @"instead.")];
        return;
    }
    // Safari is the only browser we're sure will recognise the PKCS#7
    // magic + Content-Type combination and route the file to Settings.
    [[UIApplication sharedApplication] openURL:url options:@{}
                              completionHandler:^(BOOL ok) {
        if (!ok) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self alert:TBL(@"Safari refused the URL")
                    message:url.absoluteString];
            });
        }
    }];
}

- (void)shareProfileFallback:(NSData *)data {
    // Write to Documents/ rather than tmp so the file is actually visible in
    // Files.app under TrollBox (requires UIFileSharingEnabled +
    // LSSupportsOpeningDocumentsInPlace in Info.plist). tmp lived in a path
    // Files.app never surfaces, so even if the Activity sheet had shown,
    // the file would have looked lost.
    NSArray *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory,
                                                         NSUserDomainMask, YES);
    NSString *destDir = docs.firstObject ?: NSTemporaryDirectory();
    NSString *dest = [destDir stringByAppendingPathComponent:
                      @"TrollBoxAdBlock.mobileconfig"];
    [data writeToFile:dest atomically:YES];
    UIActivityViewController *av = [[UIActivityViewController alloc]
                                     initWithActivityItems:@[[NSURL fileURLWithPath:dest]]
                                     applicationActivities:nil];
    [self presentViewController:av animated:YES completion:nil];
}

- (void)doRemoveProfile {
    // Short-circuit when nothing is installed under our identifier — the
    // private remove API throws on a missing profile on some iOS versions
    // and that uncaught NSException was crashing the whole app.
    if (![self isProfileInstalled]) {
        [self alert:TBL(@"Nothing to remove")
            message:TBL(@"No TrollBox Ad Blocking profile is currently installed.")];
        return;
    }

    Class mcClass = NSClassFromString(@"MCProfileConnection");
    if (!mcClass) {
        [self offerSettingsRemovalWithReason:
            TBL(@"MCProfileConnection isn't exposed in this build.")];
        return;
    }

    __block NSError *err = nil;
    __block BOOL threw   = NO;
    __block NSString *threwReason = nil;

    @try {
        id mc = [mcClass sharedConnection];
        SEL sel = NSSelectorFromString(@"removeProfileWithIdentifier:outError:");
        if (!mc || ![mc respondsToSelector:sel]) {
            [self offerSettingsRemovalWithReason:
                TBL(@"The private removeProfileWithIdentifier:outError: selector "
                @"isn't exposed in this iOS build.")];
            return;
        }
        // NSInvocation call — same defensive pattern as isProfileInstalled.
        // Direct message with the wrong signature was the crash vector.
        NSMethodSignature *sig = [mc methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments < 4) {
            [self offerSettingsRemovalWithReason:
                TBL(@"The removeProfileWithIdentifier:outError: signature can't be "
                @"resolved on this iOS build.")];
            return;
        }
        for (NSString *identifier in @[kABProfileIdentifier, kABLegacyProfileIdentifier]) {
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
            inv.target   = mc;
            inv.selector = sel;
            NSString *ident = identifier;
            NSError *__autoreleasing localErr = nil;
            NSError *__autoreleasing *errPtr  = &localErr;
            [inv setArgument:&ident  atIndex:2];
            [inv setArgument:&errPtr atIndex:3];
            [inv invoke];
            if (localErr && !err) err = localErr;
        }
        if (![self isProfileInstalled]) err = nil;
    } @catch (NSException *e) {
        threw = YES;
        threwReason = [NSString stringWithFormat:@"%@: %@", e.name, e.reason];
    }

    if (threw) {
        [self offerSettingsRemovalWithReason:
            TBLF(@"The private remove API raised an "
                                        @"exception:\n%@", threwReason)];
        return;
    }
    if (err) {
        [self offerSettingsRemovalWithReason:
            TBLF(@"The private remove API returned:\n%@\n"
                                        @"(domain %@, code %ld)",
             err.localizedDescription ?: TBL(@"unknown"),
             err.domain ?: @"?", (long)err.code)];
        return;
    }

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ [TBPACServer stop]; });
    [self alert:TBL(@"Removed") message:TBL(@"Ad Blocking profile removed. Restart your iPhone for ad blocking to stop completely.")];
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0]
                  withRowAnimation:UITableViewRowAnimationAutomatic];
}

// Guaranteed-working fallback for any remove failure: hand the user straight
// to the Settings page that lists installed profiles. One tap there and they
// can remove it themselves, no private API involved.
- (void)offerSettingsRemovalWithReason:(NSString *)reason {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Remove via Settings")
                         message:TBLF(@"%@\n\nOpen Settings → General → VPN & "
                                  @"Device Management to remove the profile "
                                  @"yourself.", reason)
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Open Settings")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        NSURL *u = [NSURL URLWithString:
            @"App-Prefs:root=General&path=ManagedConfigurationList"];
        if ([[UIApplication sharedApplication] canOpenURL:u]) {
            [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
        } else {
            [[UIApplication sharedApplication] openURL:
                [NSURL URLWithString:UIApplicationOpenSettingsURLString]
                                               options:@{} completionHandler:nil];
        }
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Template path lookup

- (NSString *)templatePath:(NSString *)name {
    NSString *bundled = [[NSBundle mainBundle] pathForResource:
                         [name stringByDeletingPathExtension]
                                                        ofType:[name pathExtension]
                                                   inDirectory:@"AdBlock/Templates"];
    if (bundled) return bundled;
    NSString *appPath = [[NSBundle mainBundle] bundlePath];
    NSString *fallback = [appPath stringByAppendingPathComponent:
                           [NSString stringWithFormat:@"AdBlock/Templates/%@", name]];
    return fallback;
}

#pragma mark - StevenBlack refresh

- (void)doRefreshStevenBlackThen:(void (^_Nullable)(BOOL ok))done {
    // v2.4: the MYbloXX level is the original list, which StevenBlack doesn't
    // change — only rebuild it with the user's own allow / block lists.
    if ([self currentMode] == ABModeMYbloXX) {
        BOOL ok = [self writeLocalPACWithFreshDomains:[NSSet set]];
        if (done) { done(ok); return; }
        [self alert:TBL(@"Nothing to download")
            message:TBL(@"The MYbloXX level uses the original MYbloXX list, which doesn't change. Your allowed / blocked domains were applied. Choose the StevenBlack level to download StevenBlack.")];
        return;
    }
    UIAlertController *progress = [UIAlertController
        alertControllerWithTitle:TBL(@"Refreshing")
                         message:TBL(@"Downloading StevenBlack hosts…")
                  preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progress animated:YES completion:nil];

    NSURL *url = [NSURL URLWithString:@"https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"];
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:url];
    req.timeoutInterval = 30;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:req
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [progress dismissViewControllerAnimated:YES completion:^{
                    if (error || !data.length) {
                        if (done) { done(NO); return; }
                        [self alert:TBL(@"Update didn't happen")
                            message:TBLF(@"Couldn't reach the StevenBlack server, so the list wasn't updated — the last list (from %@) stays in use.\n\n(%@)",
                                         [self effectiveListDate], error.localizedDescription ?: TBL(@"empty response"))];
                        return;
                    }
                    BOOL ok = [self mergeStevenBlackData:data quiet:(done != nil)];
                    if (done) done(ok);
                }];
            });
        }];
    [task resume];
}

- (BOOL)mergeStevenBlackData:(NSData *)hostsData quiet:(BOOL)quiet {
    NSString *hosts = [[NSString alloc] initWithData:hostsData encoding:NSUTF8StringEncoding];
    if (!hosts) {
        if (!quiet) [self alert:TBL(@"Parse failed") message:TBL(@"StevenBlack hosts file isn't UTF-8.")];
        return NO;
    }
    // Parse "0.0.0.0 domain.tld" lines (ignoring comments / IPv6 / localhost).
    NSMutableSet *domains = [NSMutableSet set];
    [hosts enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
        NSString *trimmed = [line stringByTrimmingCharactersInSet:
                             NSCharacterSet.whitespaceCharacterSet];
        if ([trimmed hasPrefix:@"#"] || trimmed.length == 0) return;
        NSArray *parts = [trimmed componentsSeparatedByCharactersInSet:
                           NSCharacterSet.whitespaceCharacterSet];
        if (parts.count < 2) return;
        if (![parts[0] isEqualToString:@"0.0.0.0"]) return;
        NSString *dom = [parts[1] lowercaseString];
        if (dom.length > 3 && [dom containsString:@"."] && ![dom hasPrefix:@"#"]) {
            [domains addObject:dom];
        }
    }];

    BOOL ok = [self writeLocalPACWithFreshDomains:domains];

    [[NSUserDefaults standardUserDefaults] setObject:[NSDate date] forKey:kABLastRefreshDate];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self.tableView reloadData];

    if (!quiet) {
        [self alert:TBL(@"Refreshed")
            message:TBLF(@"Rebuilt the %@ list with %lu domains from StevenBlack. The local list uses it right away.",
                         [self pickedFlavor], (unsigned long)domains.count)];
    }
    return ok;
}

// Builds the local PAC for the active level from the bundled original MYbloXX
// list + `fresh` (StevenBlack, empty for the MYbloXX level) + the user lists,
// and writes it where both local servers read it (Updated_<name>).
- (BOOL)writeLocalPACWithFreshDomains:(NSSet *)fresh {
    NSString *basePac = [[TBPACServer bundledPACDirectory] stringByAppendingPathComponent:@"MYbloXXOriginal.pac"];
    NSString *pac = [NSString stringWithContentsOfFile:basePac encoding:NSUTF8StringEncoding error:nil];
    if (!pac) {
        [self alert:TBL(@"Build failed") message:TBL(@"Base PAC template is missing from the app bundle.")];
        return NO;
    }
    NSString *merged = [self buildPAC:pac blockedDomains:fresh];
    return [merged writeToFile:ABSandboxPACPath([self pickedPACBaseName]) atomically:YES
                      encoding:NSUTF8StringEncoding error:nil];
}

// The PAC looks a host up twice: as is, and as its base domain (the last two
// labels, its domainpart_RegExp). So an entry whose base domain is listed too
// is never needed — dropping those keeps the exact same blocking with a much
// smaller file (v2.4; same rule as merge-stevenblack.py). ASCII hosts only,
// so the match is identical to the PAC's JavaScript regex.
static NSString *ABBaseDomain(NSString *h) {
    static NSRegularExpression *re;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression regularExpressionWithPattern:
              @"^(?:[A-Za-z0-9_-]+\\.)*((?:[A-Za-z0-9_-]+\\.)[a-zA-Z0-9-]{2,24})\\.?"
                                                       options:0 error:nil];
    });
    NSTextCheckingResult *m = [re firstMatchInString:h options:0 range:NSMakeRange(0, h.length)];
    if (!m || [m rangeAtIndex:1].location == NSNotFound) return h;
    // JS replace(re, "$1"): matched prefix → group 1, the rest kept.
    return [[h substringWithRange:[m rangeAtIndex:1]]
            stringByAppendingString:[h substringFromIndex:NSMaxRange(m.range)]];
}

static NSArray<NSString *> *ABDeduplicatedHosts(NSSet<NSString *> *hosts) {
    NSCharacterSet *bad = [[NSCharacterSet characterSetWithCharactersInString:
                            @"abcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet];
    NSMutableArray *out = [NSMutableArray arrayWithCapacity:hosts.count];
    for (NSString *h in hosts) {
        if ([h rangeOfCharacterFromSet:bad].location == NSNotFound) {
            NSString *base = ABBaseDomain(h);
            if (![base isEqualToString:h] && [hosts containsObject:base]) continue;
        }
        [out addObject:h];
    }
    return out;
}

// Replace var_name={...} in the PAC with the sorted key set, deterministically.
- (NSString *)replaceJSONVar:(NSString *)varName inPAC:(NSString *)pac withKeys:(NSArray<NSString *> *)keys {
    NSString *needle = [varName stringByAppendingString:@"={"];
    NSRange r = [pac rangeOfString:needle];
    if (r.location == NSNotFound) return pac;
    NSUInteger start = NSMaxRange(r) - 1;   // points at '{'
    NSInteger depth = 0;
    NSUInteger end = start;
    for (NSUInteger i = start; i < pac.length; i++) {
        unichar c = [pac characterAtIndex:i];
        if (c == '{') depth++;
        else if (c == '}') { depth--; if (depth == 0) { end = i + 1; break; } }
    }
    if (end <= start) return pac;

    NSArray *sorted = [keys sortedArrayUsingSelector:@selector(compare:)];
    NSMutableString *out = [NSMutableString stringWithCapacity:sorted.count * 40];
    [out appendString:@"{"];
    for (NSUInteger i = 0; i < sorted.count; i++) {
        if (i > 0) [out appendString:@","];
        [out appendFormat:@"\"%@\":null", sorted[i]];
    }
    [out appendString:@"}"];
    NSMutableString *merged = [pac mutableCopy];
    [merged replaceCharactersInRange:NSMakeRange(start, end - start) withString:out];
    return merged;
}

// Parse the existing keys of var_name={...} in the PAC.
- (NSArray<NSString *> *)keysOfJSONVar:(NSString *)varName inPAC:(NSString *)pac {
    NSString *needle = [varName stringByAppendingString:@"={"];
    NSRange r = [pac rangeOfString:needle];
    if (r.location == NSNotFound) return @[];
    NSUInteger start = NSMaxRange(r) - 1;
    NSInteger depth = 0;
    NSUInteger end = start;
    for (NSUInteger i = start; i < pac.length; i++) {
        unichar c = [pac characterAtIndex:i];
        if (c == '{') depth++;
        else if (c == '}') { depth--; if (depth == 0) { end = i + 1; break; } }
    }
    if (end <= start) return @[];
    NSString *jsonText = [pac substringWithRange:NSMakeRange(start, end - start)];
    NSDictionary *d = [NSJSONSerialization JSONObjectWithData:
                       [jsonText dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    return [d isKindOfClass:[NSDictionary class]] ? d.allKeys : @[];
}

// Merge the fresh StevenBlack domains + the user lists into the PAC, keeping
// Facebook/Instagram login always allowed (same policy as the CI builder).
- (NSString *)buildPAC:(NSString *)pac blockedDomains:(NSSet *)fresh {
    NSArray *fbAllow = @[ @"graph.facebook.com", @"graph.instagram.com" ];

    // Block list.
    NSMutableSet *blocked = [NSMutableSet setWithArray:
                             [self keysOfJSONVar:@"bad_da_host_JSON" inPAC:pac]];
    [blocked unionSet:fresh];
    for (NSString *h in self.blockList) [blocked addObject:h];
    for (NSString *h in fbAllow) [blocked removeObject:h];
    pac = [self replaceJSONVar:@"bad_da_host_JSON" inPAC:pac withKeys:ABDeduplicatedHosts(blocked)];

    // Allow list (good_da_host_JSON returns DIRECT).
    NSMutableSet *allowed = [NSMutableSet setWithArray:
                             [self keysOfJSONVar:@"good_da_host_JSON" inPAC:pac]];
    for (NSString *h in fbAllow) [allowed addObject:h];
    for (NSString *h in self.allowList) [allowed addObject:h];
    pac = [self replaceJSONVar:@"good_da_host_JSON" inPAC:pac withKeys:allowed.allObjects];

    // v2.4: the allowlist never worked — MYbloXX ships it switched off
    // (good_da_host_exact_flag=!1) and checks it only after its wildcard
    // rules. Switch it on and check it first, so an allowed domain (or any
    // subdomain of an allowed base domain) really always goes DIRECT.
    pac = [pac stringByReplacingOccurrencesOfString:@"good_da_host_exact_flag=!1"
                                         withString:@"good_da_host_exact_flag=!0"];
    pac = [pac stringByReplacingOccurrencesOfString:@"function FindProxyForURL(l,n){"
        withString:@"function FindProxyForURL(l,n){if(hasOwnProperty(good_da_host_JSON,n)||hasOwnProperty(good_da_host_JSON,n.replace(domainpart_RegExp,\"$1\")))return\"DIRECT\";"];
    return pac;
}

#pragma mark - Helpers

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
