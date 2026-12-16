#import "TBCompat.h"
#import "TWLegacyViewController.h"
#import "TBTheme.h"
#import "TBL10n.h"

@implementation TWLegacyViewController

- (instancetype)init {
    return [super initWithStyle:TBInsetGroupedStyle()];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TBL(@"Tweaks");
    [TBTheme applyToViewController:self];
    self.tableView.backgroundColor = [TBTheme background];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return s == 0 ? 1 : 0;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return TBL(@"Tweaks on iOS 12");
    if (s == 1) return TBL(@"Load a .dylib yourself");
    return TBL(@"Choose which apps get which tweaks");
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) {
        return TBL(@"On a jailbroken iOS 12 device, tweaks are loaded by Cydia Substrate (or the injector your jailbreak ships: Substitute, libhooker). TrollBox's TrollStore injector is therefore not needed and is not included in this build: install your tweaks from your package manager.");
    }
    if (s == 1) {
        return TBL(@"Copy the .dylib and its .plist filter (same name) into /Library/MobileSubstrate/DynamicLibraries, then respring. The .plist lists the bundle IDs of the apps to inject.");
    }
    return TBL(@"Choicy (opa334, free, BigBoss repo) enables or disables each tweak app by app. If your jailbreak uses libhooker, use libhooker-configurator instead.");
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                                   reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.textLabel.text = TBL(@"Open the package manager");
    cell.textLabel.textColor = [UIColor systemBlueColor];
    cell.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    [self openFirstOf:@[ @"sileo://", @"zbra://", @"cydia://" ]];
}

// Tries Sileo, then Zebra, then Cydia.
- (void)openFirstOf:(NSArray<NSString *> *)urls {
    if (urls.count == 0) {
        UIAlertController *ac = [UIAlertController
            alertControllerWithTitle:TBL(@"No package manager")
                             message:TBL(@"Sileo, Zebra or Cydia wasn't found. Install one from your jailbreak app.")
                      preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [self presentViewController:ac animated:YES completion:nil];
        return;
    }
    NSURL *u = [NSURL URLWithString:urls.firstObject];
    NSArray *rest = [urls subarrayWithRange:NSMakeRange(1, urls.count - 1)];
    [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:^(BOOL ok) {
        if (!ok) dispatch_async(dispatch_get_main_queue(), ^{ [self openFirstOf:rest]; });
    }];
}

@end
