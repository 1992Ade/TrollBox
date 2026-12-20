#import "ABMainViewController.h"
#import <JavaScriptCore/JavaScriptCore.h>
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
// v2.4: local + StevenBlack — YES = download the latest StevenBlack list (at
// install and with Refresh), NO = use the list built into this version.
static NSString * const kABUseLatestListKey = @"TBABUseLatestStevenBlack";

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
// Last /ping result of the jailbreak service (probed off the main thread).
@property (assign, nonatomic) BOOL serviceUp;
// v2.4: its revision / version (see TBPACServer.h); outdated = must reinstall.
@property (assign, nonatomic) NSInteger serviceRev;
@property (copy, nonatomic) NSString *serviceVer;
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
    // Local = jailbreak service only (iOS 15+) — v2.3, confirmed again in v2.4.
    self.localSourceSwitch.enabled = [TBPACServer serviceSupported] || self.localSourceSwitch.on;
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

// Pings the jailbreak service off the main thread, then refreshes the table.
- (void)probeService:(void (^)(BOOL up))done {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSInteger rev = [TBPACServer serviceRevision];
        NSString *ver = rev ? [TBPACServer serviceVersion] : nil;
        BOOL up = rev > 0;
        dispatch_async(dispatch_get_main_queue(), ^{
            self.serviceUp = up;
            self.serviceRev = rev;
            self.serviceVer = ver;
            [self.tableView reloadData];
            if (done) done(up);
        });
    });
}

// Local needs the jailbreak service: explain, offer to install it. Detection
// can be wrong, so it never hard-blocks: "Continue anyway" runs `proceed`.
- (void)presentServiceRequired { [self presentServiceRequiredThen:nil]; }

- (void)presentServiceRequiredThen:(void (^)(void))proceed {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Jailbreak service required")
                         message:TBL(@"The local list only works with TrollBox's jailbreak service (iOS 15 or later), which keeps it running when TrollBox is closed. Install the service, then turn Local on. Without a jailbreak, use GitHub.")
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    if ([TBPACServer serviceSupported]) {
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Install the service")
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *a) { [self offerJailbreakService:nil]; }]];
    }
    if (proceed) {
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Service is installed — continue")
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *a) { proceed(); }]];
    }
    [self presentViewController:ac animated:YES completion:nil];
}

- (BOOL)serviceOutdated {
    return self.serviceUp && self.serviceRev < kTBPACServiceRequiredRev;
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

// v2.4: date of the list inside a bundled PAC, read from its header —
//   MYbloXX:     "// Last Updated: 04/04/21 - 02:56 CST" (MM/dd/yy)
//   StevenBlack: "// List: StevenBlack/hosts master/hosts, 18 December 2026 …"
// Falls back to the app's build date.
- (NSString *)bundledDateForMode:(ABStrengthMode)mode {
    NSString *name = (mode == ABModeStevenBlack) ? @"MYbloXXStevenBlack.pac" : @"MYbloXXOriginal.pac";
    NSString *p = [[TBPACServer bundledPACDirectory] stringByAppendingPathComponent:name];
    NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:p];
    NSData *head = [fh readDataOfLength:800];
    [fh closeFile];
    // Latin-1 never fails on a cut UTF-8 sequence; the dates are ASCII.
    NSString *txt = head ? [[NSString alloc] initWithData:head encoding:NSISOLatin1StringEncoding] : nil;
    NSString *marker = (mode == ABModeStevenBlack) ? @"master/hosts, " : @"Last Updated: ";
    NSRange r = txt ? [txt rangeOfString:marker] : NSMakeRange(NSNotFound, 0);
    if (r.location != NSNotFound) {
        NSString *rest = [txt substringFromIndex:NSMaxRange(r)];
        NSDateFormatter *in = [[NSDateFormatter alloc] init];
        in.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        NSString *raw = nil;
        if (mode == ABModeStevenBlack) {
            NSArray *w = [rest componentsSeparatedByString:@" "];      // 18 December 2026 …
            if (w.count >= 3) raw = [NSString stringWithFormat:@"%@ %@ %@", w[0], w[1], w[2]];
            in.dateFormat = @"d MMMM yyyy";
        } else {
            raw = rest.length >= 8 ? [rest substringToIndex:8] : nil;    // 04/04/21
            in.dateFormat = @"MM/dd/yy";
        }
        NSDate *d = raw ? [in dateFromString:raw] : nil;
        if (d) {
            NSDateFormatter *out = [[NSDateFormatter alloc] init];
            out.dateStyle = NSDateFormatterMediumStyle;
            out.timeStyle = NSDateFormatterNoStyle;
            return [out stringFromDate:d];
        }
    }
    return [self bundledListDate];
}

- (BOOL)usesLatestList {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    return [d objectForKey:kABUseLatestListKey] ? [d boolForKey:kABUseLatestListKey] : YES;
}

// The Maintenance section (refresh) only makes sense for the local
// StevenBlack list: GitHub lists are rebuilt by each release, and the
// original MYbloXX list never changes.
- (BOOL)showsMaintenance {
    return [self isLocalSource] && [self currentMode] == ABModeStevenBlack;
}

// The date of the list actually in use: the last StevenBlack refresh in
// local mode with "latest list" on, otherwise the built-in list's date.
- (NSString *)effectiveListDate {
    NSDate *last = [[NSUserDefaults standardUserDefaults] objectForKey:kABLastRefreshDate];
    if (last && [self showsMaintenance] && [self usesLatestList]) {
        NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
        fmt.dateStyle = NSDateFormatterMediumStyle;
        fmt.timeStyle = NSDateFormatterNoStyle;
        return [fmt stringFromDate:last];
    }
    return [self bundledDateForMode:[self currentMode]];
}

- (UISwitch *)switchOn:(BOOL)on {
    UISwitch *s = [[UISwitch alloc] init];
    s.on = on;
    return s;
}

#pragma mark - Table sections

// v2.4 order:
// 0: Status
// 1: Filtering level (MYbloXX / StevenBlack)
// 2: Blocklist source (GitHub / local + jailbreak service)
// 3: Allowlist  — shown only when Local is on
// 4: Blocklist  — shown only when Local is on
// 5: Install / Remove
// 6: Blocklist maintenance (dates + refresh button)
// 7: Supervision (status + toggle) — last

enum { ABSecStatus = 0, ABSecMode, ABSecSource, ABSecAllow, ABSecBlock,
       ABSecProfile, ABSecMaint, ABSecSupervise, ABSecCount };

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return ABSecCount; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    switch (s) {
        case ABSecStatus:    return 1;
        case ABSecMode:      return 2;                          // Standard / No temptation
        case ABSecAllow:     return [self isLocalSource] ? self.allowList.count + 1 : 0;   // +1 "Add"
        case ABSecBlock:     return [self isLocalSource] ? self.blockList.count + 1 : 0;   // +1 "Add"
        case ABSecSource:    return 2;                          // Local toggle + jailbreak service
        case ABSecSupervise: return 2;
        case ABSecProfile:   return 3;   // Install, Remove, Test the list
        case ABSecMaint:     return ![self showsMaintenance] ? 0 : ([self usesLatestList] ? 3 : 2);
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if ((s == ABSecAllow || s == ABSecBlock) && ![self isLocalSource]) return nil;
    if (s == ABSecMaint && ![self showsMaintenance]) return nil;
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
    if ((s == ABSecAllow || s == ABSecBlock) && ![self isLocalSource]) return nil;
    if (s == ABSecMaint && ![self showsMaintenance]) return nil;
    if (s == ABSecStatus) {
        return TBL(@"Blocks ads, trackers, crypto-miners and anti-revoke endpoints system-wide with a Global HTTP Proxy profile (MYbloXX mechanism) using the MYbloXX or the StevenBlack list. The filtering decision is made on the iPhone: no MITM, no HTTPS decryption, no third-party server sees which sites you visit. Facebook/Instagram login always works. Apps that ignore the system proxy are not filtered.");
    }
    if (s == ABSecMode) {
        return TBL(@"• MYbloXX: the original MYbloXX list — about 2,300 domains plus some 300 keyword rules (\"ads\", \"banner\", \"track\"…). The keywords also catch ad servers nobody listed, but can block a legitimate site whose address contains one of them (false positives). Very small.\n• StevenBlack: only the StevenBlack list — about 90,000 domains, checked and updated by its maintainers. Only what is listed is blocked (and its subdomains): no keyword rules, so almost no false positives, but a brand-new ad server gets through until it's listed. Bigger (about 1 MB). Recommended.\n\nFacebook/Instagram login works with both.");
    }
    if (s == ABSecAllow) {
        return TBL(@"Domains here are never blocked (the PAC returns them directly) — use it to un-break a site caught by a filter, e.g. a bank or a payment page. Local mode only: a GitHub pre-built list can't carry your own domains. Reinstall the profile after editing.");
    }
    if (s == ABSecBlock) {
        return TBL(@"Domains here are always blocked, on top of the chosen level. Local mode only. Reinstall the profile after editing.");
    }
    if (s == ABSecSource) {
        return TBL(@"The profile only stores the address of the blocklist (a PAC — a small proxy auto-config script iOS re-reads periodically); the list itself lives at that address.\n\nOFF — GitHub (default): iOS reads the PAC straight from TrollBox's GitHub release. Works without a jailbreak, whether TrollBox is open or not; the list is as fresh as the last release. GitHub only sees your IP when iOS fetches the list, never the sites you visit.\n\nON — Local: the list is served from this iPhone (127.0.0.1); you keep it current with Refresh below and can add your own allowed / blocked domains. To keep working when TrollBox is closed, local needs a jailbreak (iOS 15 or later): install the jailbreak service above with Sileo or Zebra. Local can't be turned on without it — without a jailbreak, use GitHub.\n\nChanging the source (or the level) re-reads a different address, so it requires reinstalling the profile.");
    }
    if (s == ABSecSupervise) {
        return TBL(@"iOS only accepts the Global HTTP Proxy payload on a supervised device. TrollBox spoofs supervision (same mechanism as the Supervise section).");
    }
    if (s == ABSecProfile) {
        return TBL(@"Installing the profile takes effect right away — no restart. To change the level or the source, just install the new profile: it replaces the old one, still without a restart. Only removing the profile needs a restart of the iPhone to take full effect. In local mode, the jailbreak service starts again on its own once you re-jailbreak after a restart.");
    }
    if (s == ABSecMaint) {
        if (![self usesLatestList]) {
            return TBL(@"The local list uses the StevenBlack list built into this version of TrollBox, plus your own allowed / blocked domains. Nothing is downloaded. Turn the switch on to download the latest StevenBlack list instead.");
        }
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
            NSString *srv = [self serviceOutdated]
                ? TBL(@"⚠️ The jailbreak service is outdated: it doesn't know this version's lists, so nothing may be blocked. Reinstall it below.")
                : self.serviceUp
                ? TBL(@"Local list: jailbreak service running (always on)")
                : TBL(@"⚠️ Local list inactive: the jailbreak service isn't running. Install it below (iOS 15+ jailbreak) or switch to GitHub.");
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
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@",
                TBL(@"Original MYbloXX list, Facebook/Instagram login allowed"),
                TBLF(@"Built-in list: %@", [self bundledDateForMode:ABModeMYbloXX])];
            cell.accessoryType = (mode == ABModeMYbloXX)
                ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
        } else {
            cell.textLabel.text = @"StevenBlack";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@",
                TBL(@"StevenBlack list only, about 90,000 domains — recommended"),
                TBLF(@"Built-in list: %@", [self bundledDateForMode:ABModeStevenBlack])];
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
            : [self serviceOutdated] ? TBLF(@"⚠️ Outdated (%@) — tap to install the version of this TrollBox.",
                                             self.serviceVer ?: TBL(@"v2.3 or older"))
            : self.serviceUp ? (self.serviceVer ? TBLF(@"✅ Installed and running (%@).", self.serviceVer)
                                                : TBL(@"✅ Installed and running."))
                             : TBL(@"Required for the local list: keeps it running when TrollBox is closed.");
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
        } else if (ip.row == 1) {
            cell.textLabel.text = TBL(@"Remove profile");
            cell.textLabel.textColor = [UIColor systemOrangeColor];
        } else {
            cell.textLabel.text = TBL(@"Test the list");
            cell.textLabel.textColor = [UIColor systemBlueColor];
        }
        cell.textLabel.textAlignment = NSTextAlignmentCenter;

    } else {
        if (ip.row == 0) {
            // v2.4: built-in list of this build, or the latest StevenBlack list.
            cell.textLabel.text = TBL(@"Download the latest list");
            cell.detailTextLabel.text = [self usesLatestList]
                ? TBL(@"On: StevenBlack's latest list, downloaded at install and with Refresh.")
                : TBLF(@"Off: the list built into this version (%@).", [self bundledDateForMode:ABModeStevenBlack]);
            UISwitch *sw = [self switchOn:[self usesLatestList]];
            [sw addTarget:self action:@selector(didToggleLatestList:)
                forControlEvents:UIControlEventValueChanged];
            cell.accessoryView = sw;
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
            if (![self usesLatestList]) {
                cell.textLabel.text = TBL(@"List in use");
                cell.detailTextLabel.text = TBLF(@"Built-in list: %@", [self bundledDateForMode:ABModeStevenBlack]);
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
    } else if (ip.section == ABSecProfile && ip.row == 2) {
        [self doTestList];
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
    [self.tableView reloadData];   // Maintenance shows for StevenBlack only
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
    if (sw.on) {
        // v2.3: no local list without the jailbreak service.
        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:kABSourceLocalKey];
        sw.on = NO;
        if (![TBPACServer serviceSupported]) {
            [self alert:TBL(@"Jailbreak service required") message:TBL(@"iOS 15 or later required.")];
            return;
        }
        void (^enable)(void) = ^{
            sw.on = YES;
            [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kABSourceLocalKey];
            [self.tableView reloadData];
            if ([self isProfileInstalled]) {
                [self alert:TBL(@"Re-install the profile")
                    message:TBL(@"The installed profile still points to the previous source. Tap Install profile to switch.")];
            }
        };
        [self probeService:^(BOOL up) {
            if (!up) { [self presentServiceRequiredThen:enable]; return; }
            enable();
        }];
        return;
    }
    [self.tableView reloadData];
    if ([self isProfileInstalled]) {
        [self alert:TBL(@"Re-install the profile")
            message:TBL(@"The installed profile still points to the previous source. Tap Install profile to switch.")];
    }
}

// v2.4: built-in list ↔ latest StevenBlack list (local, StevenBlack level).
// The local profile's address doesn't change — the service serves the
// rebuilt list right away, no reinstall.
- (void)didToggleLatestList:(UISwitch *)sw {
    [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:kABUseLatestListKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self.tableView reloadData];
    if (sw.on) {
        [self doRefreshStevenBlackThen:nil];
        return;
    }
    BOOL ok = [self writeBuiltInStevenBlackList];
    if (ok) {
        [self alert:TBL(@"Built-in list")
            message:TBLF(@"The local list now uses the StevenBlack list built into this version (%@). No need to reinstall the profile.",
                         [self bundledDateForMode:ABModeStevenBlack])];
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
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:ABSecSupervise]
                  withRowAnimation:UITableViewRowAnimationAutomatic];
    // Same notice as the Supervise section: iOS only re-reads the supervision
    // flag at boot (tested on iOS 12 and 15) — until the restart, installing
    // the profile is still refused.
    [self alert:TBL(@"Done")
        message:sw.on
            ? TBL(@"Supervision spoofed. Restart the device to apply it (a respring isn't enough).")
            : TBL(@"Spoof removed. Restart the device to apply it (a respring isn't enough).")];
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
    [self probeService:^(BOOL up) {
        if (!up) { [self presentServiceRequiredThen:^{ [self refreshThenInstallLocal]; }]; return; }
        [self refreshThenInstallLocal];
    }];
}

- (void)refreshThenInstallLocal {
    if ([self serviceOutdated]) {
        UIAlertController *ac = [UIAlertController
            alertControllerWithTitle:TBL(@"Jailbreak service outdated")
                             message:TBL(@"The installed jailbreak service is older than this TrollBox and doesn't know its lists: the local profile would block nothing. Install the service of this version first.")
                      preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Install the service")
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *a) { [self offerJailbreakService:nil]; }]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    [self doRefreshStevenBlackThen:^(BOOL ok) {
        void (^go)(void) = ^{ [self chooseInstallRoute]; };
        if (ok) { go(); return; }
        UIAlertController *ac = [UIAlertController
            alertControllerWithTitle:TBL(@"Couldn't refresh the list")
                             message:TBLF(@"Install with the built-in list from %@ instead?", [self bundledListDate])
                      preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Use built-in list") style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *x) {
            // Rebuild from the built-in StevenBlack list so your own allowed /
            // blocked domains still apply.
            NSSet *builtIn = [self bundledStevenBlackHosts];
            if (builtIn.count) [self writeLocalPACWithFreshDomains:builtIn];
            go();
        }]];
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
            if (!self.serviceUp) {
                // No jailbreak service → no local fallback.
                [self alert:TBL(@"GitHub list unreachable")
                    message:TBL(@"The list on GitHub can't be reached right now. Check your connection and try again.")];
                return;
            }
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
                         message:TBL(@"1. Safari: TrollBox opens the profile in Safari, which sends it to Settings → Profile Downloaded.\n\n2. Save to Files: save the profile, then tap it in Files (at the root of On My iPhone) to install.\n\nAd blocking starts as soon as the profile is installed in Settings — no restart needed.")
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

// The address the profile of the current level + source points at.
- (NSString *)pickedPACURL {
    NSString *pacName = [self pickedPACBaseName];
    return [self isLocalSource]
        ? [NSString stringWithFormat:@"http://127.0.0.1:%u/%@", kABLocalPACPort, pacName]
        : [NSString stringWithFormat:kABReleaseDownloadFormat, pacName];
}

// v2.4 — "Test the list": fetch the PAC from the profile's address (as iOS
// does), then run it with JavaScriptCore and ask it about a few hosts. Tells
// apart "the list can't be fetched", "the list doesn't run" and "the list
// doesn't block" without guessing.
- (void)doTestList {
    NSString *urlStr = [self pickedPACURL];
    UIAlertController *progress = [UIAlertController alertControllerWithTitle:TBL(@"Test the list")
                                                                      message:urlStr
                                                               preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progress animated:YES completion:nil];
    if ([self isLocalSource]) {
        // Straight to the local service over a socket (no App Transport
        // Security, no proxy in the way).
        NSString *name = [self pickedPACBaseName];
        NSString *path = [@"/" stringByAppendingString:name];
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            NSInteger code = 0;
            NSData *data = [TBPACServer fetchBody:path status:&code];
            NSString *report = [self testReportForPAC:data code:code error:nil url:urlStr];
            // What the service can serve under this name: TrollBox's list
            // first, then the copy shipped in the service package.
            NSMutableString *files = [NSMutableString string];
            NSFileManager *fm = [NSFileManager defaultManager];
            for (NSString *f in @[ ABSandboxPACPath(name),
                                   [@"/var/jb/usr/share/trollbox-pacd" stringByAppendingPathComponent:name] ]) {
                NSDictionary *a = [fm attributesOfItemAtPath:f error:nil];
                [files appendFormat:@"\n%@ %@%@", a ? @"✅" : @"❌", f,
                    a ? [@" — " stringByAppendingString:[NSByteCountFormatter stringFromByteCount:(long long)[a fileSize]
                                                         countStyle:NSByteCountFormatterCountStyleFile]] : @""];
            }
            report = [report stringByAppendingFormat:@"\n\n%@%@", TBL(@"Files the service looks for:"), files];
            NSInteger rev = [TBPACServer serviceRevision];
            if (rev) {
                NSString *v = [TBPACServer serviceVersion] ?: TBL(@"v2.3 or older");
                report = [report stringByAppendingFormat:@"\n\n%@",
                    rev < kTBPACServiceRequiredRev ? TBLF(@"⚠️ Jailbreak service %@ — outdated, reinstall it.", v)
                                                   : TBLF(@"Jailbreak service %@", v)];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                [progress dismissViewControllerAnimated:YES completion:^{
                    [self alert:TBL(@"Test the list") message:report];
                }];
            });
        });
        return;
    }
    NSURLSessionConfiguration *cfg = [NSURLSessionConfiguration ephemeralSessionConfiguration];
    cfg.timeoutIntervalForRequest = 15;
    cfg.connectionProxyDictionary = @{};   // fetch it directly, not through the proxy being tested
    [[[NSURLSession sessionWithConfiguration:cfg] dataTaskWithURL:[NSURL URLWithString:urlStr]
        completionHandler:^(NSData *data, NSURLResponse *resp, NSError *error) {
        NSInteger code = [resp isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)resp).statusCode : 0;
        NSString *report = [self testReportForPAC:data code:code error:error url:urlStr];
        dispatch_async(dispatch_get_main_queue(), ^{
            [progress dismissViewControllerAnimated:YES completion:^{
                [self alert:TBL(@"Test the list") message:report];
            }];
        });
    }] resume];
}

- (NSString *)testReportForPAC:(NSData *)data code:(NSInteger)code error:(NSError *)error url:(NSString *)url {
    NSMutableString *r = [NSMutableString stringWithFormat:@"%@\n\n", url];
    if (error || code != 200 || data.length == 0) {
        [r appendFormat:TBL(@"❌ The list can't be fetched (HTTP %ld%@). iOS then connects directly: nothing is blocked."),
            (long)code, error ? [@", " stringByAppendingString:error.localizedDescription] : @""];
        return r;
    }
    [r appendFormat:TBL(@"Size: %@"), [NSByteCountFormatter stringFromByteCount:(long long)data.length
                                                                      countStyle:NSByteCountFormatterCountStyleFile]];
    NSString *src = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!src) { [r appendString:@"\n"]; [r appendString:TBL(@"❌ The list isn't valid text (UTF-8).")]; return r; }
    NSString *first = [[src componentsSeparatedByString:@"\n"] firstObject];
    if (first.length > 70) first = [[first substringToIndex:70] stringByAppendingString:@"…"];
    [r appendFormat:@"\n%@", first];

    JSContext *js = [[JSContext alloc] init];
    __block NSString *jsError = nil;
    js.exceptionHandler = ^(JSContext *c, JSValue *e) { jsError = [e toString]; };
    // The standard PAC helpers MYbloXX's list may call (DNS answers faked).
    [js evaluateScript:
        @"function shExpMatch(s,p){return new RegExp('^'+p.replace(/[.+^${}()|[\\]\\\\]/g,'\\\\$&').replace(/\\*/g,'.*').replace(/\\?/g,'.')+'$').test(s);}"
        @"function isPlainHostName(h){return h.indexOf('.')<0;}"
        @"function dnsDomainIs(h,d){return h.length>=d.length&&h.substring(h.length-d.length)==d;}"
        @"function localHostOrDomainIs(h,d){return h==d||d.indexOf(h+'.')==0;}"
        @"function isResolvable(h){return true;} function dnsResolve(h){return '93.184.216.34';}"
        @"function isInNet(){return false;} function myIpAddress(){return '192.168.1.2';}"
        @"function dnsDomainLevels(h){return h.split('.').length-1;} function alert(){}"
        @"function weekdayRange(){return true;} function dateRange(){return true;} function timeRange(){return true;}"];
    NSDate *t0 = [NSDate date];
    [js evaluateScript:src];
    NSTimeInterval loadMs = -[t0 timeIntervalSinceNow] * 1000.0;
    if (jsError) { [r appendFormat:@"\n❌ %@ %@", TBL(@"The list doesn't run:"), jsError]; return r; }
    JSValue *fn = js[@"FindProxyForURL"];
    if (fn.isUndefined) { [r appendFormat:@"\n❌ %@", TBL(@"The list has no FindProxyForURL function.")]; return r; }
    [r appendFormat:@"\n%@", TBLF(@"Loaded in %.0f ms", loadMs)];
    for (NSArray *t in @[ @[@"doubleclick.net", @YES], @[@"googleads.g.doubleclick.net", @YES],
                          @[@"www.google.com", @NO], @[@"graph.facebook.com", @NO] ]) {
        NSString *host = t[0];
        NSString *res = [[fn callWithArguments:@[ [NSString stringWithFormat:@"https://%@/", host], host ]] toString];
        BOOL blocked = res.length && ![res isEqualToString:@"DIRECT"];
        BOOL good = blocked == [t[1] boolValue];
        [r appendFormat:@"\n%@ %@ → %@", good ? @"✅" : @"❌", host,
            blocked ? TBL(@"blocked") : TBL(@"not blocked")];
    }
    if (jsError) [r appendFormat:@"\n❌ %@", jsError];
    return r;
}

- (NSData *)buildUnsignedProfileData {
    NSString *pacURL = [self pickedPACURL];   // e.g. …/MYbloXXOriginal.pac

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
    // it: the jailbreak service isn't running until you re-jailbreak after a
    // restart.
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
    // v2.4: "Download the latest list" off → the built-in StevenBlack list.
    if (![self usesLatestList]) {
        BOOL ok = [self writeBuiltInStevenBlackList];
        if (done) done(ok);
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

// Builds the local PAC for the active level and writes it where the jailbreak
// service reads it (Updated_<name>):
//   MYbloXX     → the bundled original MYbloXX PAC + the user lists;
//   StevenBlack → the pure StevenBlack PAC (v2.4): `fresh` + the user
//                 blocklist, from AdBlock/Templates/stevenblack-pac.js — the
//                 same template and rule as the CI (merge-stevenblack.py).
- (BOOL)writeLocalPACWithFreshDomains:(NSSet *)fresh {
    NSString *merged = nil;
    if ([self currentMode] == ABModeStevenBlack) {
        merged = [self buildStevenBlackPAC:fresh];
    } else {
        NSString *basePac = [[TBPACServer bundledPACDirectory] stringByAppendingPathComponent:@"MYbloXXOriginal.pac"];
        NSString *pac = [NSString stringWithContentsOfFile:basePac encoding:NSUTF8StringEncoding error:nil];
        if (pac) merged = [self buildPAC:pac blockedDomains:fresh];
    }
    if (!merged) {
        [self alert:TBL(@"Build failed") message:TBL(@"Base PAC template is missing from the app bundle.")];
        return NO;
    }
    // v2.4: a failed write used to go unnoticed — the service then had no
    // list under this name and the profile let everything through.
    NSString *dest = ABSandboxPACPath([self pickedPACBaseName]);
    NSError *err = nil;
    if (![merged writeToFile:dest atomically:YES encoding:NSUTF8StringEncoding error:&err]) {
        [self alert:TBL(@"Write failed")
            message:[NSString stringWithFormat:@"%@\n\n%@", dest, err.localizedDescription ?: TBL(@"unknown")]];
        return NO;
    }
    return YES;
}

// Hosts already covered by a listed parent domain are left out: the PAC walks
// a host's parents, so the result is the same with a smaller file.
static NSArray<NSString *> *ABWithoutCoveredHosts(NSSet<NSString *> *hosts) {
    NSMutableArray *keep = [NSMutableArray arrayWithCapacity:hosts.count];
    for (NSString *h in hosts) {
        BOOL covered = NO;
        NSRange r = [h rangeOfString:@"."];
        while (r.location != NSNotFound) {
            NSString *parent = [h substringFromIndex:r.location + 1];
            if ([hosts containsObject:parent]) { covered = YES; break; }
            r = [parent rangeOfString:@"."];
            if (r.location != NSNotFound) r.location += h.length - parent.length;
        }
        if (!covered) [keep addObject:h];
    }
    return [keep sortedArrayUsingSelector:@selector(compare:)];
}

// Same host filter as merge-stevenblack.py: lowercase a-z 0-9 . _ - only.
static NSSet<NSString *> *ABCleanHosts(id<NSFastEnumeration> raw) {
    NSCharacterSet *bad = [[NSCharacterSet characterSetWithCharactersInString:
                            @"abcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet];
    NSMutableSet *out = [NSMutableSet set];
    for (NSString *x in raw) {
        NSString *h = [x lowercaseString];
        while ([h hasSuffix:@"."]) h = [h substringToIndex:h.length - 1];
        if (h.length < 3 || ![h containsString:@"."] || [h isEqualToString:@"0.0.0.0"]) continue;
        if ([h rangeOfCharacterFromSet:bad].location != NSNotFound) continue;
        [out addObject:h];
    }
    return out;
}

- (NSString *)buildStevenBlackPAC:(NSSet *)fresh {
    NSString *tpl = [NSString stringWithContentsOfFile:[self templatePath:@"stevenblack-pac.js"]
                                              encoding:NSUTF8StringEncoding error:nil];
    if (!tpl) return nil;
    NSMutableSet *blocked = [ABCleanHosts(fresh) mutableCopy];
    [blocked unionSet:ABCleanHosts(self.blockList)];
    NSMutableSet *allowed = [ABCleanHosts(self.allowList) mutableCopy];
    [allowed addObjectsFromArray:@[ @"graph.facebook.com", @"graph.instagram.com" ]];
    NSArray *keep = ABWithoutCoveredHosts(blocked);
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"yyyy-MM-dd";
    NSString *pac = tpl;
    pac = [pac stringByReplacingOccurrencesOfString:@"__TB_BLOCK__" withString:[keep componentsJoinedByString:@"|"]];
    pac = [pac stringByReplacingOccurrencesOfString:@"__TB_ALLOW__"
            withString:[[allowed.allObjects sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"|"]];
    pac = [pac stringByReplacingOccurrencesOfString:@"__TB_DATE__"
            withString:[NSString stringWithFormat:@"refreshed in TrollBox on %@", [fmt stringFromDate:[NSDate date]]]];
    pac = [pac stringByReplacingOccurrencesOfString:@"__TB_COUNT__"
            withString:[NSString stringWithFormat:@"%lu", (unsigned long)keep.count]];
    return pac;
}

// Rebuilds the local StevenBlack list from the built-in one (+ user lists).
// If this build has no built-in StevenBlack list (CI couldn't fetch it),
// the refreshed file is removed so the service serves its own copy.
- (BOOL)writeBuiltInStevenBlackList {
    NSSet *hosts = [self bundledStevenBlackHosts];
    if (hosts.count == 0) {
        [[NSFileManager defaultManager] removeItemAtPath:ABSandboxPACPath(@"MYbloXXStevenBlack.pac") error:nil];
        return YES;
    }
    return [self writeLocalPACWithFreshDomains:hosts];
}

// The StevenBlack hosts inside the bundled pure PAC (its TB_BLOCK string),
// used when a refresh fails so the user's own lists still apply.
- (NSSet *)bundledStevenBlackHosts {
    NSString *p = [[TBPACServer bundledPACDirectory] stringByAppendingPathComponent:@"MYbloXXStevenBlack.pac"];
    NSString *pac = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil];
    NSRange a = [pac rangeOfString:@"var TB_BLOCK = \""];
    if (!pac || a.location == NSNotFound) return nil;
    NSUInteger start = NSMaxRange(a);
    NSRange b = [pac rangeOfString:@"\"" options:0 range:NSMakeRange(start, pac.length - start)];
    if (b.location == NSNotFound) return nil;
    return [NSSet setWithArray:[[pac substringWithRange:NSMakeRange(start, b.location - start)]
                                componentsSeparatedByString:@"|"]];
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
    pac = [self replaceJSONVar:@"bad_da_host_JSON" inPAC:pac withKeys:blocked.allObjects];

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
