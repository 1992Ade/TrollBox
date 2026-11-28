#import "TBAppSettingsViewController.h"
#import "TBTheme.h"
#import "TBL10n.h"
#import "TBURLHandler.h"

@interface TBAppSettingsViewController ()
@end

@implementation TBAppSettingsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TBL(@"About.AppSettings");
    [TBTheme applyToViewController:self];
    self.tableView.backgroundColor = [TBTheme background];

    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(reloadAfterChange)
            name:TBThemeDidChangeNotification object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(reloadAfterChange)
            name:TBL10nDidChangeNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)reloadAfterChange {
    self.title = TBL(@"About.AppSettings");
    [TBTheme applyToViewController:self];
    self.tableView.backgroundColor = [TBTheme background];
    [self.tableView reloadData];
}

#pragma mark - Table

// 0: Theme (Auto / Light / Dark — single-select)
// 1: Language (8 options — single-select)
// 2: Voice commands (Siri toggle)

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 3;
    if (s == 1) return [TBL10n supportedLanguages].count;
    return 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return TBL(@"About.Theme");
    if (s == 1) return TBL(@"About.Language");
    return @"Siri";
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 2) {
        return @"When ON, TrollBox donates three NSUserActivity shortcuts "
               @"at every launch so Siri can offer \"Kill all apps\", "
               @"\"Clean up\" and \"Screenshot\" as voice commands or "
               @"surface them in Siri Suggestions. The underlying URLs "
               @"are trollbox://killall, trollbox://reclaim and "
               @"trollbox://capture.";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleDefault
                             reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];

    if (ip.section == 0) {
        NSArray *labels = @[
            TBL(@"About.ThemeAuto"),
            TBL(@"About.ThemeLight"),
            TBL(@"About.ThemeDark"),
        ];
        cell.textLabel.text = labels[ip.row];
        TBThemeMode selected = (TBThemeMode)ip.row;
        cell.accessoryType = ([TBTheme currentMode] == selected)
            ? UITableViewCellAccessoryCheckmark
            : UITableViewCellAccessoryNone;
    } else if (ip.section == 1) {
        NSArray *langs = [TBL10n supportedLanguages];
        NSDictionary *lang = langs[ip.row];
        cell.textLabel.text = lang[@"name"];
        cell.accessoryType = [[TBL10n currentLanguage] isEqualToString:lang[@"code"]]
            ? UITableViewCellAccessoryCheckmark
            : UITableViewCellAccessoryNone;
    } else {
        cell.textLabel.text = @"Voice commands";
        UISwitch *sw = [[UISwitch alloc] init];
        sw.on = [TBURLHandler siriVoiceCommandsEnabled];
        [sw addTarget:self action:@selector(didToggleSiri:)
             forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    }
    return cell;
}

- (void)didToggleSiri:(UISwitch *)sw {
    [TBURLHandler setSiriVoiceCommandsEnabled:sw.on];
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        [TBTheme setMode:(TBThemeMode)ip.row];
    } else if (ip.section == 1) {
        NSDictionary *lang = [TBL10n supportedLanguages][ip.row];
        [TBL10n setLanguage:lang[@"code"]];
    }
    // Section 2 (Siri) is handled by the UISwitch in the cell; no row tap.
    // Both notifications fire reloadAfterChange via the observer above —
    // no need to reload here manually.
}

@end
