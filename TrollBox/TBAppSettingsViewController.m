#import "TBCompat.h"
#import "TBAppSettingsViewController.h"
#import "TBTheme.h"
#import "TBL10n.h"
#import "TBURLHandler.h"
#import "TBSectionOrderViewController.h"

@interface TBAppSettingsViewController ()
@end

@implementation TBAppSettingsViewController

- (instancetype)init {
    return [super initWithStyle:TBInsetGroupedStyle()];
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
// 2: Order of home tiles (push to the reorder screen) — it's an app-level
//    layout setting, so it sits here alongside Theme and Language.
// 3: Voice commands (Siri toggle)

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 3;
    if (s == 1) return [TBL10n supportedLanguages].count;
    return 1;   // sections 2 (tile order) and 3 (Siri) each have one row
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return TBL(@"About.Theme");
    if (s == 1) return TBL(@"About.Language");
    if (s == 2) return TBL(@"Home tiles");
    return TBL(@"Siri");
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 2) {
        return TBL(@"Reorder the tiles on the home screen.");
    }
    if (s == 3) {
        return TBL(@"When ON, TrollBox donates two NSUserActivity shortcuts at every launch so Siri can offer \"Kill all apps\" and \"Clean up\" as voice commands or surface them in Siri Suggestions. The underlying URLs are trollbox://killall and trollbox://reclaim.");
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
    } else if (ip.section == 2) {
        cell.textLabel.text = TBL(@"Order of sections");
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else {
        cell.textLabel.text = TBL(@"Voice commands");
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
    } else if (ip.section == 2) {
        [self.navigationController pushViewController:[[TBSectionOrderViewController alloc] init]
                                            animated:YES];
    }
    // Section 3 (Siri) is handled by the UISwitch in the cell; no row tap.
    // Both notifications fire reloadAfterChange via the observer above —
    // no need to reload here manually.
}

@end
