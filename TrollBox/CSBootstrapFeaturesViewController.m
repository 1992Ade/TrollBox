#import "CSBootstrapFeaturesViewController.h"
#import "CSInstaller.h"
#import "CSRecordSettingsViewController.h"
#import "TBBootstrapDetect.h"
#import "TBProcessUtils.h"
#import "TFInjector.h"

static NSString * const kSpringBoardBundleID = @"com.apple.springboard";
static NSString * const kHookClearShot       = @"libClearShotHook.dylib";

// NSUserDefaults keys for the swipe gesture parameters (consumed by
// libClearShotHook.dylib at runtime once injected).
static NSString * const kSwipeFingersKey = @"TBCSSwipeFingers";       // default 3
static NSString * const kSwipeThresholdKey = @"TBCSSwipeThreshold";   // px, default 100
static NSString * const kSwipeDirectionKey = @"TBCSSwipeDirection";   // 0=down, 1=up

@interface CSBootstrapFeaturesViewController ()
@property (assign, nonatomic) BOOL bootstrapAvailable;
@end

@implementation CSBootstrapFeaturesViewController

- (instancetype)init {
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {}
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Bootstrap features";
    self.view.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.12 alpha:1.0];
    self.tableView.backgroundColor = self.view.backgroundColor;
    self.bootstrapAvailable = [TBBootstrapDetect isInstalled];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.bootstrapAvailable = [TBBootstrapDetect isInstalled];
    [self.tableView reloadData];
}

#pragma mark - Table
// 0: Status / instructions
// 1: CC modules — Capture + Record install toggles
// 2: Native gesture hook — SpringBoard dylib inject
// 3: Swipe gesture params — fingers, threshold, direction
// 4: Record settings link (push)

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 5; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 1;
    if (s == 1) return 1;   // Single row — installModuleReturningError: installs both
    if (s == 2) return 1;
    if (s == 3) return 3;
    return 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 1) return @"Control Center modules";
    if (s == 2) return @"Native gesture bypass";
    if (s == 3) return @"Swipe gesture parameters";
    if (s == 4) return @"Video recording";
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) {
        if (self.bootstrapAvailable) {
            NSString *v = [TBBootstrapDetect installedVariant] ?: @"Bootstrap";
            return [NSString stringWithFormat:
                @"✅ %@ detected — every row below is active.", v];
        }
        return [NSString stringWithFormat:
            @"⚠ No Bootstrap-class install detected. Every row below is "
            @"greyed out until a Bootstrap-class jailbreak is installed.\n\n%@",
            [TBBootstrapDetect requirementMessage]];
    }
    if (s == 1) {
        return @"Installs the ClearShotModule / ClearShotRecordModule bundles "
               @"into /Library/ControlCenter/Bundles/. iOS mounts them when "
               @"Control Center opens, giving you a tile that captures via "
               @"CARenderServer. Bootstrap is needed because writing to "
               @"/Library/ requires the sealed system volume to be "
               @"writable.";
    }
    if (s == 2) {
        return @"Injects libClearShotHook.dylib into SpringBoard via TFInjector. "
               @"Once active, Power + Home screenshots bypass FLAG_SECURE "
               @"system-wide and 3-finger swipes trigger the capture module.";
    }
    if (s == 3) {
        return @"Swipe gesture parameters consumed by libClearShotHook when "
               @"injected. Fingers: how many simultaneously. Threshold: how "
               @"many pixels of travel to register the gesture. Direction: "
               @"which way to swipe.";
    }
    if (s == 4) {
        return @"Video recording configuration (framerate, bitrate, codec, "
               @"output folder). Only active when the Record CC module is "
               @"installed.";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleSubtitle
                             reuseIdentifier:nil];
    cell.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1.0];
    cell.detailTextLabel.textColor = [UIColor lightGrayColor];
    cell.detailTextLabel.numberOfLines = 0;

    BOOL enabled = self.bootstrapAvailable;
    cell.textLabel.textColor = enabled ? [UIColor whiteColor]
                                       : [UIColor colorWithWhite:0.5 alpha:1.0];
    cell.userInteractionEnabled = enabled;

    if (ip.section == 0) {
        cell.textLabel.text = enabled ? @"Bootstrap detected ✅"
                                      : @"Bootstrap NOT detected";
        NSString *variant = [TBBootstrapDetect installedVariant];
        cell.detailTextLabel.text = variant ?: @"Install Dopamine-roothide, "
                                                @"Bootstrap, or palera1n to activate.";
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else if (ip.section == 1) {
        cell.textLabel.text = @"Install Capture + Record modules";
        BOOL cap = [CSInstaller isModuleInstalled];
        BOOL rec = [CSInstaller isRecordModuleInstalled];
        cell.detailTextLabel.text = (cap && rec) ? @"Both installed"
                                    : cap        ? @"Capture only installed"
                                    : rec        ? @"Record only installed"
                                                  : @"Not installed";
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = (cap || rec);
        sw.enabled = enabled;
        sw.tag = 101;
        [sw addTarget:self action:@selector(didToggleCCSwitch:)
            forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else if (ip.section == 2) {
        cell.textLabel.text = @"Inject SpringBoard hook";
        BOOL injected = [[TFInjector injectedDylibLeafsForAppID:kSpringBoardBundleID]
                           containsObject:kHookClearShot];
        cell.detailTextLabel.text = injected
            ? @"Injected — FLAG_SECURE bypass active for native gestures."
            : @"Off — Power+Home screenshots fall back to the normal flow.";
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = injected;
        sw.enabled = enabled;
        sw.tag = 103;
        [sw addTarget:self action:@selector(didToggleHookSwitch:)
            forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else if (ip.section == 3) {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        if (ip.row == 0) {
            NSInteger f = [d integerForKey:kSwipeFingersKey];
            if (f < 2) f = 3;
            cell.textLabel.text = @"Swipe fingers";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld", (long)f];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else if (ip.row == 1) {
            NSInteger t = [d integerForKey:kSwipeThresholdKey];
            if (t < 20) t = 100;
            cell.textLabel.text = @"Swipe threshold (px)";
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%ld px", (long)t];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        } else {
            NSInteger dir = [d integerForKey:kSwipeDirectionKey];
            cell.textLabel.text = @"Swipe direction";
            cell.detailTextLabel.text = (dir == 1) ? @"Up" : @"Down";
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        cell.selectionStyle = enabled ? UITableViewCellSelectionStyleDefault
                                       : UITableViewCellSelectionStyleNone;

    } else {
        cell.textLabel.text = @"Record settings…";
        cell.detailTextLabel.text = @"Framerate, bitrate, output folder";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = enabled ? UITableViewCellSelectionStyleDefault
                                       : UITableViewCellSelectionStyleNone;
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (!self.bootstrapAvailable) return;

    if (ip.section == 3) {
        if (ip.row == 2) {
            // Direction: binary toggle via action sheet.
            UIAlertController *ac = [UIAlertController
                alertControllerWithTitle:@"Swipe direction"
                                 message:nil
                          preferredStyle:UIAlertControllerStyleActionSheet];
            [ac addAction:[UIAlertAction actionWithTitle:@"Down"
                                                   style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction *a) {
                [[NSUserDefaults standardUserDefaults] setInteger:0 forKey:kSwipeDirectionKey];
                [[NSUserDefaults standardUserDefaults] synchronize];
                [self.tableView reloadData];
            }]];
            [ac addAction:[UIAlertAction actionWithTitle:@"Up"
                                                   style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction *a) {
                [[NSUserDefaults standardUserDefaults] setInteger:1 forKey:kSwipeDirectionKey];
                [[NSUserDefaults standardUserDefaults] synchronize];
                [self.tableView reloadData];
            }]];
            [ac addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                                   style:UIAlertActionStyleCancel handler:nil]];
            UITableViewCell *cell = [tv cellForRowAtIndexPath:ip];
            ac.popoverPresentationController.sourceView = cell;
            ac.popoverPresentationController.sourceRect = cell.bounds;
            [self presentViewController:ac animated:YES completion:nil];
        } else {
            // Fingers / threshold: numeric prompt.
            NSString *key = (ip.row == 0) ? kSwipeFingersKey : kSwipeThresholdKey;
            NSString *title = (ip.row == 0) ? @"Swipe fingers"
                                             : @"Swipe threshold (px)";
            UIAlertController *ac = [UIAlertController
                alertControllerWithTitle:title
                                 message:nil
                          preferredStyle:UIAlertControllerStyleAlert];
            [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
                NSInteger v = [[NSUserDefaults standardUserDefaults] integerForKey:key];
                if (ip.row == 0 && v < 2) v = 3;
                if (ip.row == 1 && v < 20) v = 100;
                tf.text = [NSString stringWithFormat:@"%ld", (long)v];
                tf.keyboardType = UIKeyboardTypeNumberPad;
            }];
            [ac addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                                   style:UIAlertActionStyleCancel handler:nil]];
            [ac addAction:[UIAlertAction actionWithTitle:@"Save"
                                                   style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction *a) {
                NSInteger v = ac.textFields.firstObject.text.integerValue;
                if (ip.row == 0 && (v < 2 || v > 5)) v = 3;
                if (ip.row == 1 && (v < 20 || v > 500)) v = 100;
                [[NSUserDefaults standardUserDefaults] setInteger:v forKey:key];
                [[NSUserDefaults standardUserDefaults] synchronize];
                [self.tableView reloadData];
            }]];
            [self presentViewController:ac animated:YES completion:nil];
        }

    } else if (ip.section == 4) {
        CSRecordSettingsViewController *vc = [[CSRecordSettingsViewController alloc] init];
        [self.navigationController pushViewController:vc animated:YES];
    }
}

#pragma mark - Toggles

- (void)didToggleCCSwitch:(UISwitch *)sw {
    if (sw.on) {
        NSError *err = nil;
        if (![CSInstaller installModuleReturningError:&err]) {
            sw.on = NO;
            [self alert:@"Install failed"
                message:err.localizedDescription ?: @"unknown"];
            return;
        }
    } else {
        // Uninstall via direct rm on the CC install paths. CSInstaller
        // exposes the paths but no symmetrical uninstall method; we reuse
        // the path helpers and NSFileManager removeItemAtPath:.
        NSFileManager *fm = [NSFileManager defaultManager];
        NSArray *paths = @[
            [CSInstaller systemInstallPath]       ?: @"",
            [CSInstaller recordSystemInstallPath] ?: @"",
        ];
        for (NSString *p in paths) {
            if (p.length == 0) continue;
            if ([fm fileExistsAtPath:p]) {
                NSError *rmErr = nil;
                if (![fm removeItemAtPath:p error:&rmErr]) {
                    sw.on = YES;
                    [self alert:@"Remove failed"
                        message:[NSString stringWithFormat:@"%@\n%@",
                                 p, rmErr.localizedDescription ?: @"unknown"]];
                    return;
                }
            }
        }
    }
    [self promptRespring];
}

- (void)didToggleHookSwitch:(UISwitch *)sw {
    NSString *src = [[[NSBundle mainBundle] bundlePath]
                      stringByAppendingPathComponent:kHookClearShot];
    if (sw.on) {
        NSError *err = nil;
        NSString *out = [TFInjector injectDylibAtPath:src
                                             intoAppID:kSpringBoardBundleID
                                                 error:&err];
        if (!out) {
            sw.on = NO;
            [self alert:@"Inject failed"
                message:[NSString stringWithFormat:@"%@\n\nPath tried:\n%@",
                         err.localizedDescription ?: @"unknown", src]];
            return;
        }
    } else {
        NSError *err = nil;
        BOOL ok = [TFInjector ejectDylibLeaf:kHookClearShot
                                   fromAppID:kSpringBoardBundleID
                                       error:&err];
        if (!ok) {
            sw.on = YES;
            [self alert:@"Eject failed" message:err.localizedDescription ?: @"unknown"];
            return;
        }
    }
    [self promptRespring];
}

- (void)promptRespring {
    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:@"Done"
                              message:@"Respring now to pick up the change?"
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Later"
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Respring now"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [TBProcessUtils forceRespring];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
