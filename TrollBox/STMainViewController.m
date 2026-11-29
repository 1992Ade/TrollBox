#import "STMainViewController.h"
#import "TFInjector.h"
#import "TBProcessUtils.h"
#import "TBSpringBoardPrefs.h"
#import "BCMainViewController.h"
#import "TBBootstrapDetect.h"

static NSString * const kSpringBoardBundleID = @"com.apple.springboard";
static NSString * const kHookClearAll = @"libClearAllHook.dylib";

// NSUserDefaults key consumed by TBURLHandler. When OFF, trollbox://killall
// returns early without doing anything, so Back Tap triple-tap becomes a
// no-op without needing the user to unbind it from Settings.
static NSString * const kBackTapTripleTapKey = @"TBBackTapTripleTapKillAllEnabled";

@interface STMainViewController () <UITableViewDataSource, UITableViewDelegate>
@property (strong, nonatomic) UITableView *table;
@property (strong, nonatomic) UISwitch *clearAllSwitch;
@property (strong, nonatomic) UISwitch *tripleTapSwitch;
@property (strong, nonatomic) UISwitch *dontLockSwitch;
@property (assign, nonatomic) BOOL bootstrapAvailable;
@end

@implementation STMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"SpringBoard Tweaks";
    self.view.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.12 alpha:1.0];
    self.bootstrapAvailable = [TBBootstrapDetect isInstalled];

    self.table = [[UITableView alloc] initWithFrame:self.view.bounds
                                              style:UITableViewStyleInsetGrouped];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.table.backgroundColor = self.view.backgroundColor;
    self.table.dataSource = self;
    self.table.delegate = self;
    [self.view addSubview:self.table];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.bootstrapAvailable = [TBBootstrapDetect isInstalled];
    [self.table reloadData];
}

#pragma mark - Hook state

- (BOOL)isHookActive:(NSString *)leaf {
    return [[TFInjector injectedDylibLeafsForAppID:kSpringBoardBundleID]
             containsObject:leaf];
}

#pragma mark - Table layout
// 0: Quick actions (respring)
// 1: Appearance (Badge Color push)
// 2: Hooks — Clear All toggle (Bootstrap-gated)
// 3: Back Tap — triple-tap killall toggle (NOT gated)
// 4: Persistence (Don't Lock mirror)
// 5: SpringBoard state + uninject-all

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 6; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 5) return 2;
    return 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return @"Quick actions";
    if (s == 1) return @"Appearance";
    if (s == 2) return @"Hooks";
    if (s == 3) return @"Back Tap";
    if (s == 4) return @"Persistence";
    return @"SpringBoard state";
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) {
        return @"Kills SpringBoard immediately — pending visual changes are "
               @"picked up on the next launch.";
    }
    if (s == 1) {
        return @"Badge Color recolors SpringBoard notification pips system-wide. "
               @"Writes a bitmap to the SpringBoard icon cache. Needs a respring.";
    }
    if (s == 2) {
        if (self.bootstrapAvailable) {
            return @"Each toggle injects a dylib into SpringBoard via TFInjector. "
                   @"A respring picks up the change. Toggle off to eject + respring.\n\n"
                   @"⚠ Before updating iOS, use \"Uninject all SB hooks\" below "
                   @"so SpringBoard launches clean on the new system version.";
        }
        return [NSString stringWithFormat:
            @"Hooks greyed out — SpringBoard dylib injection isn't available on "
            @"stock 15.8.8 (sealed system volume). Install a Bootstrap-class "
            @"jailbreak (Dopamine-roothide, Bootstrap, palera1n) and these toggles "
            @"come alive.\n\n%@",
            [TBBootstrapDetect requirementMessage]];
    }
    if (s == 3) {
        return @"When ON, trollbox://killall (bound to Back Tap triple-tap in "
               @"Settings → Accessibility → Touch → Back Tap) terminates every "
               @"user app except SpringBoard, backboardd, CommCenter, locationd "
               @"and TrollBox. Works WITHOUT Bootstrap — relies on the TrollStore-"
               @"platformised killall bundled in the .app, via sysctl + killall "
               @"by name. Turn OFF to make Back Tap triple-tap a no-op without "
               @"unbinding it from Settings.";
    }
    if (s == 4) {
        return @"Mirrored toggle: this is the same SBDontLockAfterCrash key "
               @"Badge Color and ClearShot write. Change any one, all three "
               @"sections stay in sync.";
    }
    if (s == 5) {
        NSArray *leafs = [TFInjector injectedDylibLeafsForAppID:kSpringBoardBundleID];
        if (leafs.count == 0) return @"No TrollBox hooks are currently injected into SpringBoard.";
        return [NSString stringWithFormat:@"Injected now: %@",
                 [leafs componentsJoinedByString:@", "]];
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleSubtitle
                             reuseIdentifier:nil];
    cell.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1.0];
    cell.textLabel.textColor = [UIColor whiteColor];
    cell.detailTextLabel.textColor = [UIColor lightGrayColor];
    cell.detailTextLabel.numberOfLines = 0;

    if (ip.section == 0) {
        cell.textLabel.text = @"Respring now";
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    } else if (ip.section == 1) {
        cell.textLabel.text = @"Badge Color";
        cell.detailTextLabel.text = @"Recolor SpringBoard notification badges";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    } else if (ip.section == 2) {
        cell.textLabel.text = @"Clear All in app switcher";
        cell.detailTextLabel.text = self.bootstrapAvailable
            ? @"Adds a Clear All button to the native app switcher."
            : @"Requires Bootstrap — see footer.";
        if (!self.clearAllSwitch) {
            self.clearAllSwitch = [[UISwitch alloc] init];
            [self.clearAllSwitch addTarget:self action:@selector(didToggleClearAll:)
                            forControlEvents:UIControlEventValueChanged];
        }
        self.clearAllSwitch.on = [self isHookActive:kHookClearAll];
        self.clearAllSwitch.enabled = self.bootstrapAvailable;
        cell.accessoryView = self.clearAllSwitch;
        cell.textLabel.textColor = self.bootstrapAvailable
            ? [UIColor whiteColor] : [UIColor colorWithWhite:0.5 alpha:1.0];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else if (ip.section == 3) {
        cell.textLabel.text = @"Back Tap triple-tap → kill all apps";
        BOOL on = [[NSUserDefaults standardUserDefaults] boolForKey:kBackTapTripleTapKey];
        cell.detailTextLabel.text = on
            ? @"Active — trollbox://killall closes every user app."
            : @"Off — trollbox://killall is a no-op.";
        if (!self.tripleTapSwitch) {
            self.tripleTapSwitch = [[UISwitch alloc] init];
            [self.tripleTapSwitch addTarget:self action:@selector(didToggleTripleTap:)
                             forControlEvents:UIControlEventValueChanged];
        }
        self.tripleTapSwitch.on = on;
        cell.accessoryView = self.tripleTapSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else if (ip.section == 4) {
        cell.textLabel.text = @"Don't lock device after respring";
        BOOL on = [TBSpringBoardPrefs dontLockActive];
        cell.detailTextLabel.text = on
            ? @"SBDontLockAfterCrash = YES."
            : @"Off — passcode prompt returns after respring.";
        if (!self.dontLockSwitch) {
            self.dontLockSwitch = [[UISwitch alloc] init];
            [self.dontLockSwitch addTarget:self action:@selector(didToggleDontLock:)
                           forControlEvents:UIControlEventValueChanged];
        }
        self.dontLockSwitch.on = on;
        cell.accessoryView = self.dontLockSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else {
        if (ip.row == 0) {
            NSArray *leafs = [TFInjector injectedDylibLeafsForAppID:kSpringBoardBundleID];
            cell.textLabel.text = [NSString stringWithFormat:
                @"%lu dylib%@ injected into SpringBoard",
                (unsigned long)leafs.count, leafs.count == 1 ? @"" : @"s"];
            cell.detailTextLabel.text = leafs.count
                ? [leafs componentsJoinedByString:@"\n"]
                : @"SpringBoard is untouched.";
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = @"Uninject all SB hooks + respring";
            cell.textLabel.textColor = [UIColor systemRedColor];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        [TBProcessUtils forceRespring];
    } else if (ip.section == 1) {
        [self.navigationController pushViewController:[[BCMainViewController alloc] init]
                                             animated:YES];
    } else if (ip.section == 5 && ip.row == 1) {
        [self confirmNuke];
    }
}

#pragma mark - Toggles

- (void)didToggleClearAll:(UISwitch *)sw {
    if (!self.bootstrapAvailable) {
        sw.on = NO;
        return;
    }
    [self toggleHook:kHookClearAll on:sw.on sender:sw];
}

- (void)didToggleTripleTap:(UISwitch *)sw {
    [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:kBackTapTripleTapKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self.table reloadSections:[NSIndexSet indexSetWithIndex:3]
              withRowAnimation:UITableViewRowAnimationNone];
}

- (void)didToggleDontLock:(UISwitch *)sw {
    NSError *err = nil;
    if (![TBSpringBoardPrefs setDontLockActive:sw.on error:&err]) {
        sw.on = !sw.on;
        [self alert:@"Write failed" message:err.localizedDescription ?: @"unknown"];
        return;
    }
    [self.table reloadSections:[NSIndexSet indexSetWithIndex:4]
              withRowAnimation:UITableViewRowAnimationNone];
}

- (void)toggleHook:(NSString *)leaf on:(BOOL)on sender:(UISwitch *)sw {
    NSString *src = [[[NSBundle mainBundle] bundlePath]
                      stringByAppendingPathComponent:leaf];
    if (on) {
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
        BOOL ok = [TFInjector ejectDylibLeaf:leaf
                                   fromAppID:kSpringBoardBundleID
                                       error:&err];
        if (!ok) {
            sw.on = YES;
            [self alert:@"Eject failed"
                message:err.localizedDescription ?: @"unknown"];
            return;
        }
    }
    // Propose a respring to apply the change immediately.
    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:@"Hook changed"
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

- (void)confirmNuke {
    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:@"Uninject all"
                              message:@"Eject every TrollBox dylib currently "
                                      @"injected into SpringBoard, then respring."
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Uninject + respring"
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *a) {
        NSArray *leafs = [TFInjector injectedDylibLeafsForAppID:kSpringBoardBundleID];
        for (NSString *leaf in leafs) {
            [TFInjector ejectDylibLeaf:leaf
                             fromAppID:kSpringBoardBundleID
                                 error:NULL];
        }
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
