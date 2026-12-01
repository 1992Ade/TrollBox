#import "STMainViewController.h"
#import "TBTweakInstaller.h"
#import "TBProcessUtils.h"
#import "TBSpringBoardPrefs.h"
#import "BCMainViewController.h"
#import "TBBootstrapDetect.h"
#import "TBJailbreakBanner.h"
#import "TBTheme.h"
#import "TBL10n.h"

static NSString * const kHookClearAll = @"libClearAllHook.dylib";

// SpringBoard Tweaks.
//  0: Quick actions (respring)                  — TrollStore
//  1: Appearance (Badge Color)                   — TrollStore
//  2: Persistence (Don't lock after respring)   — TrollStore
//  3: Jailbreak — Clear All in app switcher      — jailbreak only (banner)
//  4: Installed tweaks + remove all              — jailbreak only
@interface STMainViewController () <UITableViewDataSource, UITableViewDelegate>
@property (strong, nonatomic) UITableView *table;
@property (strong, nonatomic) UISwitch *clearAllSwitch;
@property (strong, nonatomic) UISwitch *dontLockSwitch;
@property (assign, nonatomic) BOOL jailbreakActive;
@end

@implementation STMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TBL(@"SpringBoard Tweaks");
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

#pragma mark - Table
// 0: Quick actions — Respring now (0) + Don't lock after respring (1)
// 1: Appearance — Badge Color
// 2: Jailbreak — Clear All in app switcher (banner header)
// 3: Installed tweaks + remove all

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 2;
    if (s == 3) return 2;
    return 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return TBL(@"Quick actions");
    if (s == 1) return TBL(@"Appearance");
    if (s == 3) return TBL(@"Installed TrollBox tweaks");
    return nil;   // section 2 uses the jailbreak banner as header
}

- (UIView *)tableView:(UITableView *)tv viewForHeaderInSection:(NSInteger)s {
    if (s != 2) return nil;
    return [TBJailbreakBanner bannerWithWidth:tv.bounds.size.width];
}

- (CGFloat)tableView:(UITableView *)tv heightForHeaderInSection:(NSInteger)s {
    if (s != 2) return UITableViewAutomaticDimension;
    return [TBJailbreakBanner bannerWithWidth:tv.bounds.size.width].frame.size.height;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) {
        return TBL(@"Respring kills SpringBoard immediately — pending visual changes are picked up on the next launch.");
    }
    if (s == 1) {
        return TBL(@"Badge Color recolors SpringBoard notification badges system-wide. Needs a respring.");
    }
    if (s == 2) {
        return TBL(@"Adds a Clear All button to the native app switcher. It closes every app (except TrollBox), empties the app switcher and restarts SpringBoard. Installed as a tweak in your jailbreak; a respring loads it.");
    }
    if (s == 3) {
        return TBL(@"Before updating iOS, remove the TrollBox tweaks.");
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleSubtitle
                             reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.detailTextLabel.numberOfLines = 0;
    UIColor *disabled = [[TBTheme secondaryText] colorWithAlphaComponent:0.6];

    if (ip.section == 0 && ip.row == 0) {
        cell.textLabel.text = TBL(@"Respring now");
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];

    } else if (ip.section == 0 && ip.row == 1) {
        cell.textLabel.text = TBL(@"Don't lock device after respring");
        BOOL on = [TBSpringBoardPrefs dontLockActive];
        cell.detailTextLabel.text = on ? TBL(@"On") : TBL(@"Off");
        if (!self.dontLockSwitch) {
            self.dontLockSwitch = [[UISwitch alloc] init];
            [self.dontLockSwitch addTarget:self action:@selector(didToggleDontLock:)
                          forControlEvents:UIControlEventValueChanged];
        }
        self.dontLockSwitch.on = on;
        cell.accessoryView = self.dontLockSwitch;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else if (ip.section == 1) {
        cell.textLabel.text = TBL(@"Badge Color");
        cell.detailTextLabel.text = TBL(@"Recolor SpringBoard notification badges");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

    } else if (ip.section == 2) {
        cell.textLabel.text = TBL(@"Clear All in app switcher");
        if (!self.clearAllSwitch) {
            self.clearAllSwitch = [[UISwitch alloc] init];
            [self.clearAllSwitch addTarget:self action:@selector(didToggleClearAll:)
                          forControlEvents:UIControlEventValueChanged];
        }
        self.clearAllSwitch.on = [TBTweakInstaller isInstalled:kHookClearAll];
        self.clearAllSwitch.enabled = self.jailbreakActive;
        cell.accessoryView = self.clearAllSwitch;
        if (!self.jailbreakActive) cell.textLabel.textColor = disabled;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;

    } else {
        if (ip.row == 0) {
            NSArray *leafs = [TBTweakInstaller installedLeafs];
            cell.textLabel.text = TBLF(@"%lu TrollBox tweak(s) installed", (unsigned long)leafs.count);
            cell.detailTextLabel.text = leafs.count ? [leafs componentsJoinedByString:@"\n"] : @"—";
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
        } else {
            cell.textLabel.text = TBL(@"Remove all TrollBox tweaks + respring");
            cell.textLabel.textColor = self.jailbreakActive ? [UIColor systemRedColor] : disabled;
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.userInteractionEnabled = self.jailbreakActive;
        }
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0 && ip.row == 0) {
        [TBProcessUtils forceRespring];
    } else if (ip.section == 1) {
        [self.navigationController pushViewController:[[BCMainViewController alloc] init]
                                             animated:YES];
    } else if (ip.section == 3 && ip.row == 1 && self.jailbreakActive) {
        [self confirmRemoveAll];
    }
}

#pragma mark - Toggles

- (void)didToggleClearAll:(UISwitch *)sw {
    if (!self.jailbreakActive) { sw.on = NO; return; }
    NSError *err = nil;
    BOOL ok = sw.on
        ? [TBTweakInstaller installDylibLeaf:kHookClearAll
                               filterBundles:@[@"com.apple.springboard"] error:&err]
        : [TBTweakInstaller removeDylibLeaf:kHookClearAll error:&err];
    if (!ok) {
        sw.on = !sw.on;
        [self alert:TBL(@"Failed") message:err.localizedDescription ?: @"unknown"];
        return;
    }
    [self.table reloadData];
    [self promptRespring];
}

- (void)didToggleDontLock:(UISwitch *)sw {
    NSError *err = nil;
    if (![TBSpringBoardPrefs setDontLockActive:sw.on error:&err]) {
        sw.on = !sw.on;
        [self alert:TBL(@"Write failed") message:err.localizedDescription ?: @"unknown"];
        return;
    }
    [self.table reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:1 inSection:0]]
                     withRowAnimation:UITableViewRowAnimationNone];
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

- (void)confirmRemoveAll {
    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:TBL(@"Remove all")
                              message:TBL(@"Remove every TrollBox tweak from your jailbreak, then respring.")
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Remove + respring")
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
