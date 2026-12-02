#import "CSMainViewController.h"
#import "CSInstaller.h"
#import "CSRecordSettingsViewController.h"
#import "TBProcessUtils.h"
#import "TBSpringBoardPrefs.h"
#import "TBBootstrapDetect.h"
#import "TBJailbreakBanner.h"
#import "TBTweakInstaller.h"
#import "TBTheme.h"
#import "TBL10n.h"
#import <notify.h>

// ClearShot — screenshots / recordings that ignore the "forbidden
// screenshot" protection of banking, auth and messenger apps. Requires a
// jailbreak: a single tweak (libClearShotHook, filter UIKit) loads into
// SpringBoard and every app and provides, per the toggles below:
//   • the screenshot-protection bypass (app side),
//   • the N-finger swipe capture (app side → SpringBoard capture),
//   • the Control Center module loader (SpringBoard side).
//
// Layout:
//  0: [intro + jailbreak banner] Test capture + live status
//  1: Bypass screenshot protection (main)
//  2: Gestures — N-finger swipe capture
//  3: Swipe parameters (hxreborn/three-finger-swipe model)
//  4: Control Center modules (Capture + Record) + respring + don't-lock
//  5: Video recording settings

static NSString * const kHookClearShot  = @"libClearShotHook.dylib";
// Separate single-feature tweak: present == on (no pref channel).
static NSString * const kHookDetectHide = @"libDetectHideHook.dylib";

static NSString * const kBypassSecureKey = @"TBCSBypassSecure";   // ON once activated
static NSString * const kSwipeEnabledKey = @"TBCSSwipeEnabled";
static NSString * const kSwipeFingersKey = @"TBCSSwipeFingers";
static NSString * const kSwipeDirectionKey = @"TBCSSwipeDirection";
static NSString * const kSwipeDistanceKey = @"TBCSSwipeThreshold";
static NSString * const kSwipeEdgeKey     = @"TBCSSwipeEdgeExclusion";
static NSString * const kSwipeLandingKey  = @"TBCSSwipeLandingWindow";
static NSString * const kSwipeCooldownKey = @"TBCSSwipeCooldown";

#define CSH_NOTIFY_CAPTURE   "com.rockylabs.trollbox.clearshot.capture"
#define CSH_NOTIFY_PREFS     "com.rockylabs.trollbox.clearshot.prefs"
#define CSH_NOTIFY_SB_ALIVE  "com.rockylabs.trollbox.clearshot.sbalive"
#define CSH_NOTIFY_LASTSWIPE "com.rockylabs.trollbox.clearshot.lastswipe"

@interface CSMainViewController () <UITableViewDataSource, UITableViewDelegate>
@property (strong, nonatomic) UITableView *table;
@property (assign, nonatomic) BOOL jailbreakActive;
@end

@implementation CSMainViewController

+ (void)initialize {
    if (self != [CSMainViewController class]) return;
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{
        kBypassSecureKey: @NO, kSwipeEnabledKey: @NO,
        kSwipeFingersKey: @3, kSwipeDirectionKey: @0, kSwipeDistanceKey: @120,
        kSwipeEdgeKey: @24, kSwipeLandingKey: @200, kSwipeCooldownKey: @1000,
    }];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"ClearShot";
    [TBTheme applyToViewController:self];
    self.table = [[UITableView alloc] initWithFrame:self.view.bounds
                                              style:UITableViewStyleInsetGrouped];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.table.dataSource = self;
    self.table.delegate = self;
    [self.view addSubview:self.table];
    [self installIntroHeader];
}

// The section description goes in the table header (above section 0), so the
// jailbreak banner can be section 0's header on its own — rendered exactly
// like SpringBoard Tweaks (a wrapper view threw its right margin / spacing off).
- (void)installIntroHeader {
    CGFloat w = self.view.bounds.size.width;
    UILabel *intro = [[UILabel alloc] init];
    intro.text = TBL(@"Screenshots and screen recordings that ignore the \"forbidden screenshot\" protection used by banking, authentication and messaging apps.");
    intro.numberOfLines = 0;
    intro.font = [UIFont systemFontOfSize:13];
    intro.textColor = [TBTheme secondaryText];
    intro.textAlignment = NSTextAlignmentJustified;
    CGFloat iw = w - 40;
    CGFloat h = ceil([intro sizeThatFits:CGSizeMake(iw, CGFLOAT_MAX)].height);
    intro.frame = CGRectMake(20, 10, iw, h);
    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, h + 18)];
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [header addSubview:intro];
    self.table.tableHeaderView = header;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.jailbreakActive = [TBBootstrapDetect isActive];
    [TBTheme applyToViewController:self];
    self.table.backgroundColor = [TBTheme background];
    [self.table reloadData];
}

#pragma mark - State helpers

- (BOOL)tweakInstalled { return [TBTweakInstaller isInstalled:kHookClearShot]; }

- (BOOL)anyFeatureOn {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    return [d boolForKey:kBypassSecureKey] || [d boolForKey:kSwipeEnabledKey];
}

- (uint64_t)notifyState:(const char *)name {
    int tok = -1;
    if (notify_register_check(name, &tok) != NOTIFY_STATUS_OK) return 0;
    uint64_t v = 0;
    notify_get_state(tok, &v);
    notify_cancel(tok);
    return v;
}

- (BOOL)springBoardLoaded {
    uint64_t t = [self notifyState:CSH_NOTIFY_SB_ALIVE];
    return t != 0 && (uint64_t)time(NULL) - t < 120;   // heartbeat within 2 min
}

- (void)prefsChanged {
    [[NSUserDefaults standardUserDefaults] synchronize];
    notify_post(CSH_NOTIFY_PREFS);
}

// Install the tweak when any feature is on, remove it when all are off.
- (BOOL)reconcileTweakWithError:(NSError **)err {
    if ([self anyFeatureOn]) {
        if ([self tweakInstalled]) return YES;
        return [TBTweakInstaller installDylibLeaf:kHookClearShot
                                    filterBundles:@[@"com.apple.UIKit"] error:err];
    } else {
        if (![self tweakInstalled]) return YES;
        return [TBTweakInstaller removeDylibLeaf:kHookClearShot error:err];
    }
}

#pragma mark - Swipe param metadata

- (NSArray<NSDictionary *> *)swipeRows {
    return @[
        @{@"key": kSwipeFingersKey,  @"label": TBL(@"Fingers"),               @"unit": @"",   @"lo": @2,  @"hi": @5},
        @{@"key": kSwipeDirectionKey,@"label": TBL(@"Direction"),             @"unit": @"",   @"lo": @0,  @"hi": @3},
        @{@"key": kSwipeDistanceKey, @"label": TBL(@"Swipe distance"),        @"unit": @"pt", @"lo": @20, @"hi": @1000},
        @{@"key": kSwipeEdgeKey,     @"label": TBL(@"Edge exclusion"),        @"unit": @"pt", @"lo": @0,  @"hi": @255},
        @{@"key": kSwipeLandingKey,  @"label": TBL(@"Finger landing window"), @"unit": @"ms", @"lo": @0,  @"hi": @1000},
        @{@"key": kSwipeCooldownKey, @"label": TBL(@"Trigger cooldown"),      @"unit": @"ms", @"lo": @0,  @"hi": @16000},
    ];
}
- (NSArray<NSString *> *)directionNames {
    return @[TBL(@"Down"), TBL(@"Up"), TBL(@"Left"), TBL(@"Right")];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 7; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    switch (s) {
        case 0: return 1;                      // Test capture
        case 1: return 1;                      // Bypass toggle
        case 2: return 1;                      // Swipe toggle
        case 3: return [self swipeRows].count; // Swipe params
        case 4: return 4;                      // CC modules + respring + don't-lock + CC settings
        case 5: return 1;                      // Record settings
        default: return 1;                     // Hide capture detection
    }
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
    if (s == 1) return TBL(@"Screenshot bypass");
    if (s == 2) return TBL(@"Gestures");
    if (s == 3) return TBL(@"Swipe parameters");
    if (s == 4) return TBL(@"Control Center");
    if (s == 5) return TBL(@"Video recording");
    if (s == 6) return TBL(@"Capture detection");
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) {
        NSMutableString *m = [NSMutableString string];
        [m appendString:[self springBoardLoaded]
            ? TBL(@"Tweak loaded in SpringBoard.")
            : TBL(@"Tweak not loaded in SpringBoard yet — install a feature below and respring.")];
        uint64_t sw = [self notifyState:CSH_NOTIFY_LASTSWIPE];
        if (sw) {
            NSInteger ago = (NSInteger)((uint64_t)time(NULL) - sw);
            [m appendFormat:@"\n%@", TBLF(@"Last swipe capture: %lds ago.", (long)ago)];
        }
        [m appendFormat:@"\n%@", TBL(@"Test capture asks SpringBoard to capture the screen — use it inside a protected app to check the bypass.")];
        return m;
    }
    if (s == 1) {
        return TBL(@"Experimental. ON installs the tweak and neutralises the content-protection flag in apps, so an ordinary Power + Home screenshot and screen recording capture the content again. Apps that protect content another way are unaffected. A respring applies it.");
    }
    if (s == 2) {
        return TBL(@"An N-finger swipe takes an unprotected screenshot from any app (handy when the bypass is off). Uses the same tweak.");
    }
    if (s == 3) {
        return TBL(@"Distance: how far the fingers travel. Edge exclusion: touches starting this close to an edge are ignored. Landing window: all fingers must land within this time. Cooldown: minimum time between two captures.");
    }
    if (s == 4) {
        return TBL(@"Capture and Record tiles for Control Center. If they don't appear after a respring, add them in Settings → Control Center; if the list is empty there, install a Control Center module loader (e.g. CCSupport) from your package manager.");
    }
    if (s == 6) {
        return TBL(@"Stops apps from knowing you captured the screen: forces UIScreen.isCaptured to NO and drops the screenshot / screen-recording notifications, so apps that blur or warn on capture no longer react. Hides the signal only — it does not reveal FLAG_SECURE or DRM content (that's a separate feature). A respring applies it. Installs its own tweak into every app.");
    }
    return nil;
}

- (UISwitch *)switchOn:(BOOL)on enabled:(BOOL)enabled tag:(NSInteger)tag {
    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = on; sw.enabled = enabled; sw.tag = tag;
    [sw addTarget:self action:@selector(didToggle:) forControlEvents:UIControlEventValueChanged];
    return sw;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1
                                                   reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.textLabel.numberOfLines = 0;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    BOOL jb = self.jailbreakActive;
    UIColor *disabled = [[TBTheme secondaryText] colorWithAlphaComponent:0.6];
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];

    if (ip.section == 0) {
        cell.textLabel.text = TBL(@"Test capture");
        BOOL en = jb && [self tweakInstalled];
        cell.textLabel.textColor = en ? [UIColor systemBlueColor] : disabled;
        cell.selectionStyle = en ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;

    } else if (ip.section == 1) {
        cell.textLabel.text = TBL(@"Bypass screenshot protection");
        cell.accessoryView = [self switchOn:[d boolForKey:kBypassSecureKey] enabled:jb tag:1];
        if (!jb) cell.textLabel.textColor = disabled;

    } else if (ip.section == 2) {
        cell.textLabel.text = TBLF(@"%ld-finger swipe capture", (long)[d integerForKey:kSwipeFingersKey]);
        cell.accessoryView = [self switchOn:[d boolForKey:kSwipeEnabledKey] enabled:jb tag:2];
        if (!jb) cell.textLabel.textColor = disabled;

    } else if (ip.section == 3) {
        NSDictionary *row = [self swipeRows][ip.row];
        long v = [d integerForKey:row[@"key"]];
        cell.textLabel.text = row[@"label"];
        if ([row[@"key"] isEqualToString:kSwipeDirectionKey]) {
            cell.detailTextLabel.text = [self directionNames][MAX(0, MIN(3, v))];
        } else {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld %@", v, row[@"unit"]];
        }
        BOOL en = jb && [d boolForKey:kSwipeEnabledKey];
        if (!en) cell.textLabel.textColor = disabled;
        cell.accessoryType = en ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        cell.selectionStyle = en ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;

    } else if (ip.section == 4) {
        if (ip.row == 0) {
            BOOL cap = [CSInstaller isModuleInstalled], rec = [CSInstaller isRecordModuleInstalled];
            cell.textLabel.text = TBL(@"Capture + Record modules");
            cell.accessoryView = [self switchOn:(cap || rec) enabled:jb tag:3];
            if (!jb) cell.textLabel.textColor = disabled;
        } else if (ip.row == 1) {
            cell.textLabel.text = TBL(@"Respring now");
            cell.textLabel.textColor = jb ? [UIColor systemOrangeColor] : disabled;
            cell.selectionStyle = jb ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        } else if (ip.row == 2) {
            cell.textLabel.text = TBL(@"Don't lock device after respring");
            cell.accessoryView = [self switchOn:[TBSpringBoardPrefs dontLockActive] enabled:YES tag:4];
        } else {
            cell.textLabel.text = TBL(@"Open Control Center settings");
            cell.textLabel.textColor = jb ? [UIColor systemBlueColor] : disabled;
            cell.selectionStyle = jb ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        }

    } else if (ip.section == 5) {
        cell.textLabel.text = TBL(@"Record settings");
        BOOL en = jb && [CSInstaller isRecordModuleInstalled];
        if (!en) cell.textLabel.textColor = disabled;
        cell.accessoryType = en ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        cell.selectionStyle = en ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;

    } else {   // section 6 — Hide capture detection
        cell.textLabel.text = TBL(@"Hide capture detection");
        cell.accessoryView = [self switchOn:[TBTweakInstaller isInstalled:kHookDetectHide]
                                    enabled:jb tag:5];
        if (!jb) cell.textLabel.textColor = disabled;
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    BOOL jb = self.jailbreakActive;
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (ip.section == 0 && jb && [self tweakInstalled]) {
        [self testCapture];
    } else if (ip.section == 3 && jb && [d boolForKey:kSwipeEnabledKey]) {
        [self editSwipeRow:[self swipeRows][ip.row]];
    } else if (ip.section == 4 && jb) {
        if (ip.row == 1) [CSInstaller respring];
        if (ip.row == 3) {
            NSURL *u = [NSURL URLWithString:@"App-Prefs:root=ControlCenter"];
            [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
        }
    } else if (ip.section == 5 && jb && [CSInstaller isRecordModuleInstalled]) {
        [self.navigationController pushViewController:[[CSRecordSettingsViewController alloc] init]
                                             animated:YES];
    }
}

#pragma mark - Toggles

- (void)didToggle:(UISwitch *)sw {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSError *err = nil;
    switch (sw.tag) {
        case 1:   // bypass
            [d setBool:sw.on forKey:kBypassSecureKey];
            if (![self reconcileTweakWithError:&err]) {
                [d setBool:!sw.on forKey:kBypassSecureKey]; sw.on = !sw.on;
                [self alert:TBL(@"Failed") message:err.localizedDescription]; return;
            }
            [self prefsChanged];
            [self promptRespring];
            break;
        case 2:   // swipe
            [d setBool:sw.on forKey:kSwipeEnabledKey];
            if (![self reconcileTweakWithError:&err]) {
                [d setBool:!sw.on forKey:kSwipeEnabledKey]; sw.on = !sw.on;
                [self alert:TBL(@"Failed") message:err.localizedDescription]; return;
            }
            [self prefsChanged];
            [self promptRespring];
            break;
        case 3: {  // CC modules
            BOOL ok = sw.on ? [CSInstaller installModuleReturningError:&err]
                            : [CSInstaller uninstallModulesReturningError:&err];
            if (!ok) { sw.on = !sw.on; [self alert:TBL(@"Failed") message:err.localizedDescription]; return; }
            [self promptRespring];
            break;
        }
        case 4:   // don't lock
            if (![TBSpringBoardPrefs setDontLockActive:sw.on error:&err]) {
                sw.on = !sw.on;
                [self alert:TBL(@"Write failed") message:err.localizedDescription];
            }
            return;
        case 5: {  // hide capture detection — its own single-feature tweak
            BOOL ok = sw.on
                ? [TBTweakInstaller installDylibLeaf:kHookDetectHide
                                       filterBundles:@[@"com.apple.UIKit"] error:&err]
                : [TBTweakInstaller removeDylibLeaf:kHookDetectHide error:&err];
            if (!ok) {
                sw.on = !sw.on;
                [self alert:TBL(@"Failed") message:err.localizedDescription ?: @"unknown"];
                return;
            }
            [self promptRespring];
            break;
        }
    }
    [self.table reloadData];
}

- (void)editSwipeRow:(NSDictionary *)row {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSString *key = row[@"key"];
    if ([key isEqualToString:kSwipeDirectionKey]) {
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:row[@"label"] message:nil
                                                             preferredStyle:UIAlertControllerStyleActionSheet];
        NSArray *names = [self directionNames];
        for (NSInteger i = 0; i < (NSInteger)names.count; i++) {
            [ac addAction:[UIAlertAction actionWithTitle:names[i] style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction *a) {
                [d setInteger:i forKey:key];
                [self prefsChanged];
                [self.table reloadData];
            }]];
        }
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        ac.popoverPresentationController.sourceView = self.view;
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    long lo = [row[@"lo"] longValue], hi = [row[@"hi"] longValue];
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:row[@"label"]
                         message:[NSString stringWithFormat:@"%ld – %ld %@", lo, hi, row[@"unit"]]
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.keyboardType = UIKeyboardTypeNumberPad;
        tf.text = [NSString stringWithFormat:@"%ld", (long)[d integerForKey:key]];
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Save") style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        long v = ac.textFields.firstObject.text.integerValue;
        v = MAX(lo, MIN(hi, v));
        [d setInteger:v forKey:key];
        [self prefsChanged];
        [self.table reloadData];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Test capture

- (void)flashScreen {
    UIWindow *win = UIApplication.sharedApplication.windows.firstObject;
    if (!win) return;
    UIView *flash = [[UIView alloc] initWithFrame:win.bounds];
    flash.backgroundColor = [UIColor whiteColor];
    flash.userInteractionEnabled = NO;
    [win addSubview:flash];
    [UIView animateWithDuration:0.35 animations:^{ flash.alpha = 0; }
                     completion:^(BOOL f) { [flash removeFromSuperview]; }];
}

- (void)testCapture {
    // Go through SpringBoard (same path as the swipe): it captures the real
    // screen, so inside a protected app with the bypass ON you get the
    // content. Here (inside TrollBox) it captures TrollBox.
    [self flashScreen];
    notify_post(CSH_NOTIFY_CAPTURE);
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Capture requested")
                         message:TBL(@"SpringBoard captured the screen and saved it to Photos. To test the bypass, turn Bypass ON, respring, open a protected app and use Power + Home or the swipe there.")
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)promptRespring {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:TBL(@"Respring")
                                                                message:TBL(@"Respring now to apply the change?")
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Later") style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Respring now") style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { [CSInstaller respring]; }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg ?: @""
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
