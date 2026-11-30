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
// screenshot" protection of banking, auth and messenger apps.
//
// 2.1.0: the whole section requires a jailbreak. Without one there is no
// way to trigger a capture while the protected app is on screen on
// TrollStore-era devices (no Back Tap on the iPhone SE 1st gen / X-class
// lineup we target, Voice Control needs a free microphone, a widget makes
// you leave the app). Every row is greyed until a jailbreak is active.
//
//  0: [banner] Control Center modules (Capture + Record) + respring + CC settings
//  1: Gestures tweak — install, Power+Home bypass, N-finger swipe
//  2: Swipe parameters (modelled on hxreborn/three-finger-swipe)
//  3: Video recording settings
//  4: Utilities — test capture, don't lock after respring

static NSString * const kHookClearShot = @"libClearShotHook.dylib";

static NSString * const kBypassPowerHomeKey = @"TBCSBypassPowerHome";
static NSString * const kSwipeEnabledKey    = @"TBCSSwipeEnabled";
static NSString * const kSwipeFingersKey    = @"TBCSSwipeFingers";
static NSString * const kSwipeDirectionKey  = @"TBCSSwipeDirection";
static NSString * const kSwipeDistanceKey   = @"TBCSSwipeThreshold";
static NSString * const kSwipeEdgeKey       = @"TBCSSwipeEdgeExclusion";
static NSString * const kSwipeLandingKey    = @"TBCSSwipeLandingWindow";
static NSString * const kSwipeCooldownKey   = @"TBCSSwipeCooldown";

@interface CSMainViewController () <UITableViewDataSource, UITableViewDelegate>
@property (strong, nonatomic) UITableView *table;
@property (assign, nonatomic) BOOL jailbreakActive;
@end

@implementation CSMainViewController

+ (void)initialize {
    if (self != [CSMainViewController class]) return;
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{
        kBypassPowerHomeKey: @YES, kSwipeEnabledKey: @YES,
        kSwipeFingersKey: @3, kSwipeDirectionKey: @0, kSwipeDistanceKey: @120,
        kSwipeEdgeKey: @24, kSwipeLandingKey: @200, kSwipeCooldownKey: @1000,
    }];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TBL(@"ClearShot");
    [TBTheme applyToViewController:self];
    self.table = [[UITableView alloc] initWithFrame:self.view.bounds
                                              style:UITableViewStyleInsetGrouped];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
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

#pragma mark - Swipe params

- (NSArray<NSDictionary *> *)swipeRows {
    return @[
        @{@"key": kSwipeFingersKey,  @"label": TBL(@"Fingers"),                @"unit": @"",   @"lo": @2,  @"hi": @5},
        @{@"key": kSwipeDirectionKey, @"label": TBL(@"Direction"),             @"unit": @"",   @"lo": @0,  @"hi": @3},
        @{@"key": kSwipeDistanceKey, @"label": TBL(@"Swipe distance"),         @"unit": @"pt", @"lo": @20, @"hi": @1000},
        @{@"key": kSwipeEdgeKey,     @"label": TBL(@"Edge exclusion"),         @"unit": @"pt", @"lo": @0,  @"hi": @255},
        @{@"key": kSwipeLandingKey,  @"label": TBL(@"Finger landing window"),  @"unit": @"ms", @"lo": @0,  @"hi": @1000},
        @{@"key": kSwipeCooldownKey, @"label": TBL(@"Trigger cooldown"),       @"unit": @"ms", @"lo": @0,  @"hi": @16000},
    ];
}

- (NSArray<NSString *> *)directionNames {
    return @[TBL(@"Down"), TBL(@"Up"), TBL(@"Left"), TBL(@"Right")];
}

- (void)prefsChanged {
    [[NSUserDefaults standardUserDefaults] synchronize];
    // SpringBoard (with the tweak loaded) re-reads and republishes the
    // swipe parameters to every app.
    notify_post("com.rockylabs.trollbox.clearshot.prefs");
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 5; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    switch (s) {
        case 0: return 3;
        case 1: return 3;
        case 2: return [self swipeRows].count;
        case 3: return 1;
        default: return 2;
    }
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    if (s != 0) return nil;
    UIView *wrap = [[UIView alloc] init];
    TBJailbreakBanner *b = [TBJailbreakBanner bannerWithWidth:tv.bounds.size.width];
    UILabel *intro = [[UILabel alloc] init];
    intro.text = TBL(@"Screenshots and screen recordings that ignore the \"forbidden screenshot\" protection used by banking, authentication and messaging apps.");
    intro.numberOfLines = 0;
    intro.font = [UIFont systemFontOfSize:13];
    intro.textColor = [TBTheme secondaryText];
    CGFloat w = tv.bounds.size.width - 40;
    CGSize fit = [intro sizeThatFits:CGSizeMake(w, CGFLOAT_MAX)];
    intro.frame = CGRectMake(20, 8, w, ceil(fit.height));
    CGRect bf = b.frame; bf.origin.y = CGRectGetMaxY(intro.frame); b.frame = bf;
    UILabel *hdr = [[UILabel alloc] initWithFrame:CGRectMake(20, CGRectGetMaxY(bf) + 6, w, 20)];
    hdr.text = [TBL(@"Control Center modules") uppercaseString];
    hdr.font = [UIFont systemFontOfSize:13];
    hdr.textColor = [TBTheme secondaryText];
    [wrap addSubview:intro]; [wrap addSubview:b]; [wrap addSubview:hdr];
    wrap.frame = CGRectMake(0, 0, tv.bounds.size.width, CGRectGetMaxY(hdr.frame) + 4);
    return wrap;
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s {
    if (s != 0) return UITableViewAutomaticDimension;
    return [self tableView:tv viewForHeaderInSection:0].frame.size.height;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 1) return TBL(@"Gestures");
    if (s == 2) return TBL(@"Swipe parameters");
    if (s == 3) return TBL(@"Video recording");
    if (s == 4) return TBL(@"Utilities");
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) {
        return TBL(@"Installs the Capture and Record tiles into your jailbreak. They also need a Control Center module loader from your package manager (e.g. CCSupport). After the respring, add them in Settings → Control Center.");
    }
    if (s == 1) {
        return TBL(@"The gestures tweak is installed into your jailbreak and loaded by SpringBoard and apps. Power + Home: the normal screenshot is replaced by an unprotected one. Swipe: the multi-finger swipe below takes an unprotected screenshot from any app.");
    }
    if (s == 2) {
        return TBL(@"Distance: how far the fingers must travel. Edge exclusion: touches starting this close to a screen edge are ignored. Landing window: all fingers must land within this time. Cooldown: minimum time between two captures.");
    }
    if (s == 4) {
        return TBL(@"Test capture grabs the current screen from inside TrollBox — useful to check that capturing works on this device.");
    }
    return nil;
}

- (UISwitch *)switchOn:(BOOL)on enabled:(BOOL)enabled tag:(NSInteger)tag {
    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = on;
    sw.enabled = enabled;
    sw.tag = tag;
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
    BOOL tweakOn = [TBTweakInstaller isInstalled:kHookClearShot];

    if (ip.section == 0) {
        if (ip.row == 0) {
            BOOL cap = [CSInstaller isModuleInstalled], rec = [CSInstaller isRecordModuleInstalled];
            cell.textLabel.text = TBL(@"Capture + Record modules");
            cell.accessoryView = [self switchOn:(cap || rec) enabled:jb tag:100];
        } else if (ip.row == 1) {
            cell.textLabel.text = TBL(@"Respring now");
            cell.textLabel.textColor = jb ? [UIColor systemOrangeColor] : disabled;
            cell.selectionStyle = jb ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = TBL(@"Open Control Center settings");
            cell.textLabel.textColor = jb ? [UIColor systemBlueColor] : disabled;
            cell.selectionStyle = jb ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        }
        if (!jb && ip.row == 0) cell.textLabel.textColor = disabled;

    } else if (ip.section == 1) {
        if (ip.row == 0) {
            cell.textLabel.text = TBL(@"Gestures tweak installed");
            cell.accessoryView = [self switchOn:tweakOn enabled:jb tag:110];
            if (!jb) cell.textLabel.textColor = disabled;
        } else if (ip.row == 1) {
            cell.textLabel.text = TBL(@"Bypass on Power + Home screenshot");
            cell.accessoryView = [self switchOn:[d boolForKey:kBypassPowerHomeKey] enabled:(jb && tweakOn) tag:111];
            if (!(jb && tweakOn)) cell.textLabel.textColor = disabled;
        } else {
            cell.textLabel.text = TBLF(@"%ld-finger swipe capture", (long)[d integerForKey:kSwipeFingersKey]);
            cell.accessoryView = [self switchOn:[d boolForKey:kSwipeEnabledKey] enabled:(jb && tweakOn) tag:112];
            if (!(jb && tweakOn)) cell.textLabel.textColor = disabled;
        }

    } else if (ip.section == 2) {
        NSDictionary *row = [self swipeRows][ip.row];
        long v = [d integerForKey:row[@"key"]];
        cell.textLabel.text = row[@"label"];
        if ([row[@"key"] isEqualToString:kSwipeDirectionKey]) {
            NSArray *names = [self directionNames];
            cell.detailTextLabel.text = names[MAX(0, MIN(3, v))];
        } else {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld %@", v, row[@"unit"]];
        }
        BOOL en = jb && tweakOn;
        if (!en) cell.textLabel.textColor = disabled;
        cell.accessoryType = en ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        cell.selectionStyle = en ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;

    } else if (ip.section == 3) {
        cell.textLabel.text = TBL(@"Record settings");
        BOOL en = jb && [CSInstaller isRecordModuleInstalled];
        if (!en) cell.textLabel.textColor = disabled;
        cell.accessoryType = en ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        cell.selectionStyle = en ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;

    } else {
        if (ip.row == 0) {
            cell.textLabel.text = TBL(@"Test capture");
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        } else {
            cell.textLabel.text = TBL(@"Don't lock device after respring");
            cell.accessoryView = [self switchOn:[TBSpringBoardPrefs dontLockActive] enabled:YES tag:140];
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    BOOL jb = self.jailbreakActive;
    BOOL tweakOn = [TBTweakInstaller isInstalled:kHookClearShot];
    if (ip.section == 0 && jb) {
        if (ip.row == 1) [CSInstaller respring];
        if (ip.row == 2) {
            NSURL *u = [NSURL URLWithString:@"App-Prefs:root=ControlCenter"];
            [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
        }
    } else if (ip.section == 2 && jb && tweakOn) {
        [self editSwipeRow:[self swipeRows][ip.row]];
    } else if (ip.section == 3 && jb && [CSInstaller isRecordModuleInstalled]) {
        [self.navigationController pushViewController:[[CSRecordSettingsViewController alloc] init]
                                             animated:YES];
    } else if (ip.section == 4 && ip.row == 0) {
        [self testCapture];
    }
}

#pragma mark - Actions

- (void)didToggle:(UISwitch *)sw {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSError *err = nil;
    switch (sw.tag) {
        case 100: {
            BOOL ok = sw.on ? [CSInstaller installModuleReturningError:&err]
                            : [CSInstaller uninstallModulesReturningError:&err];
            if (!ok) { sw.on = !sw.on; [self alert:TBL(@"Failed") message:err.localizedDescription]; return; }
            [self promptRespring];
            break;
        }
        case 110: {
            BOOL ok = sw.on
                ? [TBTweakInstaller installDylibLeaf:kHookClearShot filterBundles:@[@"com.apple.UIKit"] error:&err]
                : [TBTweakInstaller removeDylibLeaf:kHookClearShot error:&err];
            if (!ok) { sw.on = !sw.on; [self alert:TBL(@"Failed") message:err.localizedDescription]; return; }
            [self promptRespring];
            break;
        }
        case 111:
            [d setBool:sw.on forKey:kBypassPowerHomeKey];
            [self prefsChanged];
            [self promptRespring];   // the Power+Home hook is installed at SpringBoard launch
            break;
        case 112:
            [d setBool:sw.on forKey:kSwipeEnabledKey];
            [self prefsChanged];
            break;
        case 140:
            if (![TBSpringBoardPrefs setDontLockActive:sw.on error:&err]) {
                sw.on = !sw.on;
                [self alert:TBL(@"Write failed") message:err.localizedDescription];
            }
            return;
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

- (void)testCapture {
    NSString *path = nil;
    UIImage *shot = [CSInstaller captureCurrentScreenReportingPath:&path];
    if (!shot) {
        [self alert:TBL(@"Capture failed") message:path ?: @"—"];
        return;
    }
    [CSInstaller saveImageToPhotos:shot completion:^(BOOL ok, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self alert:ok ? TBL(@"Saved to Photos") : TBL(@"Save failed")
                message:ok ? path : (err.localizedDescription ?: @"unknown")];
        });
    }];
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
