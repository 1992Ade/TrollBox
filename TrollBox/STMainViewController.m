#import "STMainViewController.h"
#import "TBTweakInstaller.h"
#import "TBProcessUtils.h"
#import "TBSpringBoardPrefs.h"
#import "TBBootstrapDetect.h"
#import "TBJailbreakBanner.h"
#import "TBTheme.h"
#import "TBL10n.h"

// ============================================================================
// Jailbreak Tweaks — the home of everything that loads into system processes
// through the jailbreak injector (ElleKit / Substrate). Badge Color moved out
// to its own card (it needs no jailbreak). Layout, top to bottom:
//   0  Status      — jailbreak banner (green = active) + Respring + Don't lock
//   1  Clear All   — Clear All button in the app switcher (libClearAllHook)
//   2  Unseen      — install libUnseen + its feature toggles + source link
//   3  Ejector     — remove every jailbreak tweak activated here + respring
// ============================================================================

static NSString * const kHookClearAll = @"libClearAllHook.dylib";
static NSString * const kHookUnseen   = @"libUnseen.dylib";
static NSString * const kUnseenRepo   = @"https://github.com/lessica/unseen";

// Unseen reads these from com.82flex.unseen at load time (constructor), so a
// respring is required for a change to take effect. We write the mobile-user
// domain (CurrentUser/AnyHost) — the same plist unseen reads in backboardd /
// SpringBoard, both running as mobile.
static NSString * const kUnseenDomain = @"com.82flex.unseen";
static NSString * const kU_Enabled    = @"Enabled";
static NSString * const kU_Reveal     = @"DisableUpdateMaskPatchEnabled";
static NSString * const kU_PerApp     = @"ProcessAwareUpdateMaskBypassEnabled";
static NSString * const kU_Shots      = @"ScreenshotActionFilterEnabled";
static NSString * const kU_Capture    = @"CaptureStateMaskEnabled";

static BOOL UnseenPrefBool(NSString *key, BOOL def) {
    CFPropertyListRef v = CFPreferencesCopyValue((__bridge CFStringRef)key,
        (__bridge CFStringRef)kUnseenDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    BOOL r = def;
    if (v) {
        if (CFGetTypeID(v) == CFBooleanGetTypeID()) r = CFBooleanGetValue((CFBooleanRef)v);
        else if (CFGetTypeID(v) == CFNumberGetTypeID()) r = [(__bridge NSNumber *)v boolValue];
        CFRelease(v);
    }
    return r;
}
static void UnseenPrefSet(NSString *key, BOOL val) {
    CFPreferencesSetValue((__bridge CFStringRef)key, (__bridge CFNumberRef)@(val),
        (__bridge CFStringRef)kUnseenDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFPreferencesSynchronize((__bridge CFStringRef)kUnseenDomain,
        kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
}

// Switch tags → what they drive.
enum {
    kTagClearAll = 3000,
    kTagUnseenInstall,
    kTagUEnabled,
    kTagUReveal,
    kTagUPerApp,
    kTagUShots,
    kTagUCapture,
    kTagDontLock,
};

@interface STMainViewController () <UITableViewDataSource, UITableViewDelegate>
@property (strong, nonatomic) UITableView *table;
@property (assign, nonatomic) BOOL jailbreakActive;
@end

@implementation STMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TBL(@"Jailbreak Tweaks");
    [TBTheme applyToViewController:self];
    self.jailbreakActive = [TBBootstrapDetect isActive];

    self.table = [[UITableView alloc] initWithFrame:self.view.bounds
                                              style:UITableViewStyleInsetGrouped];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.table.backgroundColor = [TBTheme background];
    self.table.dataSource = self;
    self.table.delegate = self;
    [self.view addSubview:self.table];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.jailbreakActive = [TBBootstrapDetect isActive];
    [TBTheme applyToViewController:self];
    self.table.backgroundColor = [TBTheme background];
    [self.table reloadData];
}

#pragma mark - Table shape

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    switch (s) {
        case 0: return 2;   // Respring, Don't lock
        case 1: return 1;   // Clear All
        case 2: return 7;   // Install + 5 prefs + source link
        case 3: return 2;   // installed count, remove all
    }
    return 0;
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    if (s != 0) return nil;
    return [TBJailbreakBanner bannerWithWidth:tv.bounds.size.width];
}
- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s {
    if (s != 0) return UITableViewAutomaticDimension;
    return [TBJailbreakBanner bannerWithWidth:tv.bounds.size.width].frame.size.height;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 1) return TBL(@"Clear All");
    if (s == 2) return TBL(@"Unseen — screenshots & hidden layers");
    if (s == 3) return TBL(@"Installed jailbreak tweaks");
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) return TBL(@"These tweaks load into SpringBoard / the render server and need a respring to apply. \"Don't lock\" keeps the device unlocked through the respring.");
    if (s == 1) return TBL(@"Adds a Clear All button to the native app switcher: it closes every app (except TrollBox), empties the switcher and restarts SpringBoard.");
    if (s == 2) return TBL(@"Unseen (by Lessica, MIT) neutralizes the render server flag apps use to block screenshots and screen recording, and hides capture state from apps. It applies system-wide while active. Toggle changes need a respring. Installed into backboardd + SpringBoard via your jailbreak.");
    if (s == 3) return TBL(@"Remove every jailbreak tweak activated here. Do this before updating iOS.");
    return nil;
}

#pragma mark - Cells

- (UITableViewCell *)switchCell:(NSString *)title on:(BOOL)on tag:(NSInteger)tag enabled:(BOOL)enabled {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.textLabel.text = title;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (!enabled) cell.textLabel.textColor = [[TBTheme secondaryText] colorWithAlphaComponent:0.6];
    UISwitch *sw = [[UISwitch alloc] init];
    sw.tag = tag;
    sw.on = on;
    sw.enabled = enabled;
    [sw addTarget:self action:@selector(didToggleSwitch:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    BOOL jb = self.jailbreakActive;
    UIColor *disabled = [[TBTheme secondaryText] colorWithAlphaComponent:0.6];

    // Section 0 — Respring + Don't lock
    if (ip.section == 0 && ip.row == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        [TBTheme applyToTableCell:cell];
        cell.textLabel.text = TBL(@"Respring now");
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        return cell;
    }
    if (ip.section == 0 && ip.row == 1) {
        return [self switchCell:TBL(@"Don't lock device after respring")
                             on:[TBSpringBoardPrefs dontLockActive] tag:kTagDontLock enabled:YES];
    }

    // Section 1 — Clear All
    if (ip.section == 1) {
        UITableViewCell *cell = [self switchCell:TBL(@"Clear All in app switcher")
                                              on:[TBTweakInstaller isInstalled:kHookClearAll]
                                             tag:kTagClearAll enabled:jb];
        return cell;
    }

    // Section 2 — Unseen
    if (ip.section == 2) {
        BOOL installed = [TBTweakInstaller isInstalled:kHookUnseen];
        if (ip.row == 0) {
            return [self switchCell:TBL(@"Install Unseen") on:installed tag:kTagUnseenInstall enabled:jb];
        }
        if (ip.row == 6) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
            [TBTheme applyToTableCell:cell];
            cell.textLabel.text = TBL(@"View source / latest version");
            cell.detailTextLabel.text = @"github.com/lessica/unseen";
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        // rows 1..5 — feature toggles (only meaningful once installed)
        BOOL on = jb && installed;
        struct { NSString *title; NSString *key; NSInteger tag; BOOL def; } rows[5] = {
            { TBL(@"Enabled (master)"),               kU_Enabled, kTagUEnabled, YES },
            { TBL(@"Reveal hidden layers"),           kU_Reveal,  kTagUReveal,  YES },
            { TBL(@"Per-app aware bypass"),           kU_PerApp,  kTagUPerApp,  NO  },
            { TBL(@"Allow screenshots in blocked apps"), kU_Shots, kTagUShots,  YES },
            { TBL(@"Hide capture state from apps"),   kU_Capture, kTagUCapture, YES },
        };
        int i = (int)ip.row - 1;
        UITableViewCell *cell = [self switchCell:rows[i].title
                                              on:UnseenPrefBool(rows[i].key, rows[i].def)
                                             tag:rows[i].tag enabled:on];
        return cell;
    }

    // Section 3 — Ejector
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.detailTextLabel.numberOfLines = 0;
    if (ip.row == 0) {
        NSArray *leafs = [TBTweakInstaller installedLeafs];
        cell.textLabel.text = TBLF(@"%lu jailbreak tweak(s) installed", (unsigned long)leafs.count);
        cell.detailTextLabel.text = leafs.count ? [leafs componentsJoinedByString:@"\n"] : @"—";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        cell.textLabel.text = TBL(@"Eject all jailbreak tweaks + respring");
        cell.textLabel.textColor = jb ? [UIColor systemRedColor] : disabled;
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.userInteractionEnabled = jb;
    }
    return cell;
}

#pragma mark - Selection

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0 && ip.row == 0) {
        [TBProcessUtils forceRespring];
    } else if (ip.section == 2 && ip.row == 6) {
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:kUnseenRepo]
                                           options:@{} completionHandler:nil];
    } else if (ip.section == 3 && ip.row == 1 && self.jailbreakActive) {
        [self confirmEjectAll];
    }
}

#pragma mark - Toggles

- (void)didToggleSwitch:(UISwitch *)sw {
    switch (sw.tag) {
        case kTagDontLock: {
            NSError *err = nil;
            if (![TBSpringBoardPrefs setDontLockActive:sw.on error:&err]) {
                sw.on = !sw.on;
                [self alert:TBL(@"Write failed") message:err.localizedDescription ?: @"unknown"];
            }
            return;
        }
        case kTagClearAll:
            [self installTweak:kHookClearAll filters:@[@"com.apple.springboard"] sender:sw];
            return;
        case kTagUnseenInstall:
            [self installTweak:kHookUnseen
                       filters:@[@"com.apple.backboardd", @"com.apple.springboard"] sender:sw];
            return;
        case kTagUEnabled:  UnseenPrefSet(kU_Enabled, sw.on); [self promptRespring]; return;
        case kTagUReveal:   UnseenPrefSet(kU_Reveal,  sw.on); [self promptRespring]; return;
        case kTagUPerApp:   UnseenPrefSet(kU_PerApp,  sw.on); [self promptRespring]; return;
        case kTagUShots:    UnseenPrefSet(kU_Shots,   sw.on); [self promptRespring]; return;
        case kTagUCapture:  UnseenPrefSet(kU_Capture, sw.on); [self promptRespring]; return;
    }
}

- (void)installTweak:(NSString *)leaf filters:(NSArray *)filters sender:(UISwitch *)sw {
    if (!self.jailbreakActive) { sw.on = NO; return; }
    NSError *err = nil;
    BOOL ok = sw.on
        ? [TBTweakInstaller installDylibLeaf:leaf filterBundles:filters error:&err]
        : [TBTweakInstaller removeDylibLeaf:leaf error:&err];
    if (!ok) {
        sw.on = !sw.on;
        [self alert:TBL(@"Failed") message:err.localizedDescription ?: @"unknown"];
        return;
    }
    [self.table reloadData];
    [self promptRespring];
}

- (void)promptRespring {
    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:TBL(@"Tweak changed")
                              message:TBL(@"Respring now to pick up the change?")
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Later")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Respring now")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [TBProcessUtils forceRespring];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)confirmEjectAll {
    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:TBL(@"Eject all")
                              message:TBL(@"Remove every jailbreak tweak activated here, then respring.")
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Eject + respring")
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *a) {
        for (NSString *leaf in [TBTweakInstaller installedLeafs]) {
            [TBTweakInstaller removeDylibLeaf:leaf error:NULL];
        }
        [TBProcessUtils forceRespring];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
