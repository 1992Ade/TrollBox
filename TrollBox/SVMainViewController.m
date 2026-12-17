#import "TBCompat.h"
#import "SVMainViewController.h"
#import "TBL10n.h"
#import "TBProcessUtils.h"
#import "TBSupervisionManager.h"
#import "TBTheme.h"

// ============================================================================
// Supervise — one toggle "Spoof supervision" (ON / OFF).
// ON  -> write CloudConfigurationDetails.plist with IsSupervised=YES
//        (+ OrganizationName if set), prompt respring.
// OFF -> write the same plist with IsSupervised=NO, prompt respring.
// ============================================================================

@interface SVMainViewController () <UITableViewDataSource, UITableViewDelegate>
@property (strong, nonatomic) UITableView *table;
@property (strong, nonatomic) UITextField *orgNameField;
@property (strong, nonatomic) UISwitch *spoofSwitch;
@end

@implementation SVMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = TBL(@"Supervise");

    self.table = [[UITableView alloc] initWithFrame:self.view.bounds
                                              style:TBInsetGroupedStyle()];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.table.backgroundColor = [TBTheme background];
    self.table.dataSource = self;
    self.table.delegate = self;
    [self.view addSubview:self.table];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.table reloadData];
}

#pragma mark - Table

// 0: Status
// 1: Organisation name
// 2: Spoof supervision toggle

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return TBL(@"Status");
    if (s == 1) return TBL(@"Organisation");
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 1) {
        return TBL(@"Optional display name iOS shows on the Lock Screen "
               @"and in Settings → General → VPN & Device Management.");
    }
    if (s == 2) {
        return [TBL(@"Spoofs the supervision flag iOS reads locally — iOS "
               @"treats this device as supervised in Settings, Lock "
               @"Screen, Global HTTP Proxy profile support (Ad Blocking "
               @"relies on this) and the 'Is Supervised' API. A real "
               @"MDM server would still see this device as unmanaged; "
               @"the spoof is local only.")
            stringByAppendingFormat:@" %@",
            TBL(@"It takes effect after a restart of the device (a respring isn't enough).")];
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleSubtitle
                             reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if (ip.section == 0) {
        BOOL isSup = [TBSupervisionManager isSupervised];
        NSString *org = [TBSupervisionManager organizationName];
        BOOL mdm = [TBSupervisionManager isSupervisedByExternalMDM];
        if (mdm) {
            cell.textLabel.text = org.length
                ? TBLF(@"⚠ External MDM (%@)", org)
                : TBL(@"⚠ External MDM detected");
            cell.textLabel.textColor = [UIColor systemOrangeColor];
        } else if (isSup) {
            cell.textLabel.text = org.length
                ? TBLF(@"✅ Spoofed as %@", org)
                : TBL(@"✅ Spoofed (no organisation)");
            cell.textLabel.textColor = [UIColor systemGreenColor];
        } else {
            cell.textLabel.text = TBL(@"⚪ Not spoofed");
        }

    } else if (ip.section == 1) {
        if (!self.orgNameField) {
            self.orgNameField = [[UITextField alloc] init];
            self.orgNameField.placeholder = TBL(@"Organisation name (optional)");
            self.orgNameField.autocapitalizationType = UITextAutocapitalizationTypeWords;
            self.orgNameField.autocorrectionType = UITextAutocorrectionTypeNo;
            self.orgNameField.returnKeyType = UIReturnKeyDone;
        }
        self.orgNameField.textColor = [TBTheme primaryText];
        self.orgNameField.text = [TBSupervisionManager organizationName] ?: @"";
        self.orgNameField.frame = CGRectInset(cell.contentView.bounds, 16, 4);
        self.orgNameField.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [cell.contentView addSubview:self.orgNameField];

    } else {
        cell.textLabel.text = TBL(@"Spoof supervision");
        if (!self.spoofSwitch) {
            self.spoofSwitch = [[UISwitch alloc] init];
            [self.spoofSwitch addTarget:self action:@selector(didToggleSpoof:)
                        forControlEvents:UIControlEventValueChanged];
        }
        self.spoofSwitch.on = [TBSupervisionManager isSupervised];
        cell.accessoryView = self.spoofSwitch;
    }
    return cell;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 1) return 48;
    return UITableViewAutomaticDimension;
}

#pragma mark - Toggle

- (void)didToggleSpoof:(UISwitch *)sw {
    [self.orgNameField resignFirstResponder];
    NSError *err = nil;
    BOOL ok;
    if (sw.on) {
        NSString *org = [self.orgNameField.text
                         stringByTrimmingCharactersInSet:
                         NSCharacterSet.whitespaceAndNewlineCharacterSet];
        ok = [TBSupervisionManager supervise:org error:&err];
    } else {
        ok = [TBSupervisionManager unsupervise:&err];
    }
    if (!ok) {
        sw.on = !sw.on;
        [self alert:TBL(@"Write failed") message:err.localizedDescription ?: TBL(@"unknown")];
        return;
    }

    // Tested (iOS 12 and 15): the supervision flag is only re-read at boot —
    // a respring isn't enough, the device has to be restarted.
    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:TBL(@"Done")
                              message:sw.on
                                ? TBL(@"Supervision spoofed. Restart the device to apply it (a respring isn't enough).")
                                : TBL(@"Spoof removed. Restart the device to apply it (a respring isn't enough).")
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK")
                                           style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
    [self.table reloadSections:[NSIndexSet indexSetWithIndex:0]
              withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
