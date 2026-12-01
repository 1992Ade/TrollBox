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

// NSUserDefaults keys for toggle persistence.
static NSString * const kABToggleNoFB       = @"TBABToggleNoFB";
static NSString * const kABToggleNoXXX      = @"TBABToggleNoXXX";
static NSString * const kABToggleNoOTA      = @"TBABToggleNoOTA";
static NSString * const kABLastRefreshDate  = @"TBABLastStevenBlackRefresh";
// 2.1.0 — blocklist source: YES = local server on the iPhone, NO = GitHub.
NSString * const kABSourceLocalKey = @"TBABSourceLocal";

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
@property (strong, nonatomic) UISwitch *noFBSwitch;
@property (strong, nonatomic) UISwitch *noXXXSwitch;
@property (strong, nonatomic) UISwitch *noOTASwitch;
@property (strong, nonatomic) UISwitch *superviseSwitch;
@property (strong, nonatomic) UISwitch *localSourceSwitch;
@end

@implementation ABMainViewController

+ (void)initialize {
    if (self != [ABMainViewController class]) return;
    // Local source is the recommended default: it's the only mode that can
    // keep the blocklist current (manual Refresh re-downloads StevenBlack)
    // regardless of the app's build date. registerDefaults only sets this
    // for users who have never chosen a source, so existing installs keep
    // whatever they picked.
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{ kABSourceLocalKey: @YES }];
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
    self.noFBSwitch  = [self switchOn:[d boolForKey:kABToggleNoFB]];
    self.noXXXSwitch = [self switchOn:[d boolForKey:kABToggleNoXXX]];
    self.noOTASwitch = [self switchOn:[d boolForKey:kABToggleNoOTA]];
    self.superviseSwitch = [self switchOn:[TBSupervisionManager isSupervised]];
    self.localSourceSwitch = [self switchOn:[d boolForKey:kABSourceLocalKey]];
    [self.localSourceSwitch addTarget:self action:@selector(didToggleSource:)
                     forControlEvents:UIControlEventValueChanged];

    [self.noFBSwitch  addTarget:self action:@selector(didToggleFilter:)
                forControlEvents:UIControlEventValueChanged];
    [self.noXXXSwitch addTarget:self action:@selector(didToggleFilter:)
                forControlEvents:UIControlEventValueChanged];
    [self.noOTASwitch addTarget:self action:@selector(didToggleFilter:)
                forControlEvents:UIControlEventValueChanged];
    [self.superviseSwitch addTarget:self action:@selector(didToggleSupervise:)
                   forControlEvents:UIControlEventValueChanged];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.superviseSwitch.on = [TBSupervisionManager isSupervised];
    [TBTheme applyToViewController:self];
    self.tableView.backgroundColor = [TBTheme background];
    // Local source: restart the on-device server if iOS stopped it.
    if ([self isLocalSource] && [self isProfileInstalled]) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            [TBPACServer ensureRunning];
            dispatch_async(dispatch_get_main_queue(), ^{ [self.tableView reloadData]; });
        });
    }
    [self.tableView reloadData];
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
// 1: Filters (3 toggles)
// 2: Blocklist source (GitHub / local)
// 3: Supervision (status + toggle)
// 4: Install / Remove
// 5: Blocklist maintenance (dates + refresh button)

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 6; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    switch (s) {
        case 0: return 1;
        case 1: return 3;
        case 2: return 1;
        case 3: return 2;
        case 4: return 2;
        case 5: return 3;
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    switch (s) {
        case 1: return TBL(@"Filters");
        case 2: return TBL(@"Blocklist source");
        case 3: return TBL(@"Supervision");
        case 4: return TBL(@"Profile");
        case 5: return TBL(@"Blocklist maintenance");
    }
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) {
        return TBL(@"Blocks ads, trackers, crypto-miners and anti-revoke endpoints system-wide with a Global HTTP Proxy profile (MYbloXX mechanism) using the MYbloXX + StevenBlack lists. The filtering decision is made on the iPhone: no MITM, no HTTPS decryption, no third-party server sees which sites you visit. Apps that ignore the system proxy are not filtered.");
    }
    if (s == 1) {
        return TBL(@"• Allow Facebook/Instagram login: unblocks only graph.facebook.com + graph.instagram.com.\n• Block adult content: adds ~45 wildcard filters.\n• Block iOS updates: adds MYbloXX's tvOS Beta Software Profile payload, which silences Software Update. Reversible.");
    }
    if (s == 2) {
        return TBL(@"The profile only stores the address of the blocklist (a PAC — a small proxy auto-config script iOS re-reads periodically); the list itself lives at that address.\n\nON — Local (recommended): TrollBox serves the list from this iPhone (127.0.0.1), nothing leaves the device. You keep it current yourself with Refresh below — it re-downloads StevenBlack and the new list is used right away, with no need to reinstall the profile. That's why local stays up to date whatever the app's age. Catch: the local server stops at every reboot, so open TrollBox once after restarting (until then the network runs unfiltered). If a refresh can't reach StevenBlack, the last list stays in use.\n\nOFF — GitHub: iOS reads the PAC straight from TrollBox's GitHub release, so the profile depends on that repo staying online and the list is only as fresh as the last release. Always reachable, no on-device server; GitHub only sees your IP when iOS fetches the list.\n\nChanging the source (or a filter) re-reads a different address, so it requires reinstalling the profile.");
    }
    if (s == 3) {
        return TBL(@"iOS only accepts the Global HTTP Proxy payload on a supervised device. TrollBox spoofs supervision (same mechanism as the Supervise section).");
    }
    if (s == 4) {
        return TBL(@"Installing or removing the profile only takes effect after you restart your iPhone (same as MYbloXX). In local mode, open TrollBox once after the restart to relaunch the list server.");
    }
    if (s == 5) {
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
            BOOL up = [TBPACServer isRunning];
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@\n%@", [self currentConfigurationSummary], listLine,
                up ? TBL(@"Local list server running") : TBL(@"⚠️ Local list server stopped — reopen this screen to restart it")];
        } else if (installed) {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@", [self currentConfigurationSummary], listLine];
        } else {
            cell.detailTextLabel.text = TBL(@"Pick filters below, then tap Install.");
        }
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else if (ip.section == 1) {
        if (ip.row == 0) {
            cell.textLabel.text = TBL(@"Allow Facebook/Instagram login");
            cell.accessoryView = self.noFBSwitch;
        } else if (ip.row == 1) {
            cell.textLabel.text = TBL(@"Block adult content");
            cell.accessoryView = self.noXXXSwitch;
        } else {
            cell.textLabel.text = TBL(@"Block iOS updates");
            cell.accessoryView = self.noOTASwitch;
        }
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else if (ip.section == 2) {
        cell.textLabel.text = TBL(@"Local list (on this iPhone)");
        cell.detailTextLabel.text = [self isLocalSource] ? @"http://127.0.0.1:47321" : TBL(@"GitHub release");
        cell.accessoryView = self.localSourceSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else if (ip.section == 3) {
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

    } else if (ip.section == 4) {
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
    if (ip.section == 4 && ip.row == 0) [self doInstallProfile];
    else if (ip.section == 4 && ip.row == 1) [self doRemoveProfile];
    else if (ip.section == 5 && ip.row == 2) [self doRefreshStevenBlackThen:nil];
}

#pragma mark - Toggle handlers

- (void)didToggleFilter:(UISwitch *)sw {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setBool:self.noFBSwitch.on  forKey:kABToggleNoFB];
    [d setBool:self.noXXXSwitch.on forKey:kABToggleNoXXX];
    [d setBool:self.noOTASwitch.on forKey:kABToggleNoOTA];
    [d synchronize];
}

- (void)didToggleSource:(UISwitch *)sw {
    [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:kABSourceLocalKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    if (!sw.on) [TBPACServer stop];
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
            message:err.localizedDescription ?: @"unknown"];
        sw.on = !sw.on;
        return;
    }
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:3]
                  withRowAnimation:UITableViewRowAnimationAutomatic];
}

#pragma mark - PAC selection

- (NSString *)pickedPACBaseName {
    BOOL noFB  = self.noFBSwitch.on;
    BOOL noXXX = self.noXXXSwitch.on;
    if  (noFB && noXXX) return @"MYbloXXnoFBnoXXX.pac";
    if  (noFB)          return @"MYbloXXnoFB.pac";
    if  (noXXX)         return @"MYbloXXnoXXX.pac";
    return @"MYbloXX.pac";
}

// Maps toggles → the matching pre-signed .mobileconfig name on GitHub
// Releases. Parallel to pickedPACBaseName — 4 PACs × 2 OTA variants = 8
// mobileconfigs, same set the Python generator builds.
- (NSString *)pickedReleaseMobileconfigName {
    BOOL noFB  = self.noFBSwitch.on;
    BOOL noXXX = self.noXXXSwitch.on;
    BOOL noOTA = self.noOTASwitch.on;
    NSString *flavor;
    if      (noFB && noXXX) flavor = @"noFBnoXXX";
    else if (noFB)          flavor = @"noFB";
    else if (noXXX)         flavor = @"noXXX";
    else                    flavor = @"Standard";
    NSString *suffix = noOTA ? @"-noOTA" : @"";
    return [NSString stringWithFormat:@"TrollBoxAdBlock-%@%@.mobileconfig",
            flavor, suffix];
}

- (NSURL *)pickedReleaseMobileconfigURL {
    NSString *name = [self pickedReleaseMobileconfigName];
    NSString *urlStr = [NSString stringWithFormat:
        @"https://github.com/1992Ade/TrollBox/releases/latest/download/%@", name];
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
    if (self.noFBSwitch.on)  [bits addObject:@"FB login OK"];
    if (self.noXXXSwitch.on) [bits addObject:@"adults blocked"];
    if (self.noOTASwitch.on) [bits addObject:@"iOS updates blocked"];
    if (bits.count == 0)     [bits addObject:@"standard"];
    return [bits componentsJoinedByString:@", "];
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
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                BOOL up = [TBPACServer ensureRunning];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!up) {
                        [self alert:TBL(@"Local server failed")
                            message:TBL(@"TrollBox couldn't start its local list server. Switch the blocklist source to GitHub, or try again.")];
                        return;
                    }
                    [self chooseInstallRoute];
                });
            });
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
        @"https://github.com/1992Ade/TrollBox/releases/latest/download/%@", [self pickedPACBaseName]]];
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
        [NSString stringWithFormat:
         @"The profile is in your Files app.\n\n"
         @"1. Open the Files app.\n"
         @"2. Browse to where you just saved %@.\n"
         @"3. Tap the file. iOS routes you to Settings.\n"
         @"4. Settings shows \"Profile Downloaded\" at the top of "
            @"the General page — tap it.\n"
         @"5. Tap Install (top right), enter your passcode, confirm "
            @"Install.\n"
         @"6. The profile is now active system-wide. Come back here "
            @"to see the status change to \"Installed\".",
         filename];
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
//   - Single Global HTTP Proxy payload (or two if noOTA)
//   - ProxyPACURL points to an https:// asset on our GitHub release so
//     iOS fetches the fresh merged PAC at proxy resolution time. We
//     don't inline the PAC as a data: URL because iOS 14+ rejects
//     those for ProxyPACURL.
- (NSString *)pickedProfileFileName {
    BOOL noFB  = self.noFBSwitch.on;
    BOOL noXXX = self.noXXXSwitch.on;
    NSString *flavor = (noFB && noXXX) ? @"noFBnoXXX" : noFB ? @"noFB" : noXXX ? @"noXXX" : @"Standard";
    return [NSString stringWithFormat:@"TrollBoxAdBlock-%@%@-%@.mobileconfig", flavor,
            self.noOTASwitch.on ? @"-noOTA" : @"", [self isLocalSource] ? @"local" : @"github"];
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
    NSString *pacName = [self pickedPACBaseName];   // e.g. MYbloXX.pac
    NSString *pacURL = [self isLocalSource]
        ? [NSString stringWithFormat:@"http://127.0.0.1:%u/%@", kABLocalPACPort, pacName]
        : [NSString stringWithFormat:@"https://github.com/1992Ade/TrollBox/releases/latest/download/%@", pacName];

    NSString *proxyTplPath = [self templatePath:@"proxy-payload.plist"];
    NSMutableDictionary *proxyPayload = [[NSMutableDictionary alloc]
        initWithContentsOfFile:proxyTplPath];
    if (!proxyPayload) {
        [self alert:TBL(@"Template missing")
            message:[NSString stringWithFormat:
                     @"proxy-payload.plist template not found at:\n%@",
                     proxyTplPath]];
        return nil;
    }
    proxyPayload[@"ProxyPACURL"] = pacURL;
    proxyPayload[@"PayloadUUID"] = [[NSUUID UUID] UUIDString];

    NSMutableArray *payloads = [NSMutableArray arrayWithObject:proxyPayload];
    if (self.noOTASwitch.on) {
        NSString *otaTplPath = [self templatePath:@"tvos-beta-payload.plist"];
        NSMutableDictionary *otaPayload = [[NSMutableDictionary alloc]
            initWithContentsOfFile:otaTplPath];
        if (otaPayload) {
            otaPayload[@"PayloadUUID"] = [[NSUUID UUID] UUIDString];
            [payloads addObject:otaPayload];
        }
    }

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
            message:plistErr.localizedDescription ?: @"unknown"];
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
            @"MCProfileConnection isn't exposed in this build."];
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
                @"The private removeProfileWithIdentifier:outError: selector "
                @"isn't exposed in this iOS build."];
            return;
        }
        // NSInvocation call — same defensive pattern as isProfileInstalled.
        // Direct message with the wrong signature was the crash vector.
        NSMethodSignature *sig = [mc methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments < 4) {
            [self offerSettingsRemovalWithReason:
                @"The removeProfileWithIdentifier:outError: signature can't be "
                @"resolved on this iOS build."];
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
            [NSString stringWithFormat:@"The private remove API raised an "
                                        @"exception:\n%@", threwReason]];
        return;
    }
    if (err) {
        [self offerSettingsRemovalWithReason:
            [NSString stringWithFormat:@"The private remove API returned:\n%@\n"
                                        @"(domain %@, code %ld)",
             err.localizedDescription ?: @"unknown",
             err.domain ?: @"?", (long)err.code]];
        return;
    }

    [TBPACServer stop];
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
                         message:[NSString stringWithFormat:
                                  @"%@\n\nOpen Settings → General → VPN & "
                                  @"Device Management to remove the profile "
                                  @"yourself.", reason]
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
    UIAlertController *progress = [UIAlertController
        alertControllerWithTitle:TBL(@"Refreshing")
                         message:TBL(@"Downloading StevenBlack hosts…")
                  preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:progress animated:YES completion:nil];

    NSURL *url = [NSURL URLWithString:
        @"https://raw.githubusercontent.com/StevenBlack/hosts/master/hosts"];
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

    // For each of our 4 base PACs, re-write the bad_da_host_JSON with the
    // union of the existing block list + the fresh domains.
    NSArray *bases = @[ @"MYbloXX.pac", @"MYbloXXnoFB.pac",
                        @"MYbloXXnoXXX.pac", @"MYbloXXnoFBnoXXX.pac" ];
    NSInteger updated = 0;
    for (NSString *name in bases) {
        NSString *src = [[NSBundle mainBundle] pathForResource:
                         [name stringByDeletingPathExtension]
                                                        ofType:@"pac"
                                                   inDirectory:@"AdBlock/PAC"];
        if (!src) {
            NSString *appPath = [[NSBundle mainBundle] bundlePath];
            src = [appPath stringByAppendingPathComponent:
                   [NSString stringWithFormat:@"AdBlock/PAC/%@", name]];
        }
        NSString *pac = [NSString stringWithContentsOfFile:src
                                                 encoding:NSUTF8StringEncoding
                                                    error:nil];
        if (!pac) continue;

        NSString *merged = [self mergePAC:pac withDomains:domains isNoFB:[name containsString:@"noFB"]];
        NSString *dst = ABSandboxPACPath(name);
        if ([merged writeToFile:dst atomically:YES
                       encoding:NSUTF8StringEncoding error:nil]) {
            updated++;
        }
    }

    [[NSUserDefaults standardUserDefaults] setObject:[NSDate date] forKey:kABLastRefreshDate];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self.tableView reloadData];

    if (!quiet) {
        [self alert:TBL(@"Refreshed")
            message:TBLF(@"Updated %ld of 4 lists with %lu domains from StevenBlack. The local list uses them right away.",
                         (long)updated, (unsigned long)domains.count)];
    }
    return updated > 0;
}

- (NSString *)mergePAC:(NSString *)pac withDomains:(NSSet *)fresh isNoFB:(BOOL)isNoFB {
    // Locate the bad_da_host_JSON={...} block, parse, union with fresh,
    // re-serialise.
    NSRange r = [pac rangeOfString:@"bad_da_host_JSON={"];
    if (r.location == NSNotFound) return pac;  // leave the PAC as-is

    NSUInteger start = NSMaxRange(r) - 1;  // points at '{'
    NSInteger depth = 0;
    NSUInteger end = start;
    for (NSUInteger i = start; i < pac.length; i++) {
        unichar c = [pac characterAtIndex:i];
        if (c == '{') depth++;
        else if (c == '}') {
            depth--;
            if (depth == 0) { end = i + 1; break; }
        }
    }
    if (end <= start) return pac;

    NSString *jsonText = [pac substringWithRange:NSMakeRange(start, end - start)];
    NSData *jsonData = [jsonText dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *existing = [NSJSONSerialization JSONObjectWithData:jsonData
                                                              options:0
                                                                error:nil];
    NSMutableSet *all = [NSMutableSet setWithArray:existing.allKeys];
    [all unionSet:fresh];
    if (isNoFB) {
        [all removeObject:@"graph.facebook.com"];
        [all removeObject:@"graph.instagram.com"];
    }

    // Serialise deterministically.
    NSArray *sorted = [all.allObjects sortedArrayUsingSelector:@selector(compare:)];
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

#pragma mark - Helpers

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
