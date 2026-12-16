#import "TBCompat.h"
#import "TBSectionOrderViewController.h"
#import "TBHomeViewController.h"
#import "TBTheme.h"
#import "TBL10n.h"

@interface TBSectionOrderViewController () <UITableViewDataSource, UITableViewDelegate>
@property (strong, nonatomic) UITableView *table;
@property (strong, nonatomic) NSMutableArray<NSDictionary *> *items;
@end

@implementation TBSectionOrderViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TBL(@"Order of sections");
    [TBTheme applyToViewController:self];

    self.items = [[TBHomeViewController orderedSectionCards] mutableCopy];

    self.table = [[UITableView alloc] initWithFrame:self.view.bounds
                                              style:TBInsetGroupedStyle()];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.table.backgroundColor = [TBTheme background];
    self.table.dataSource = self;
    self.table.delegate = self;
    self.table.editing = YES;   // always editing so the drag handles are visible
    [self.view addSubview:self.table];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:TBL(@"Reset") style:UIBarButtonItemStylePlain
               target:self action:@selector(didTapReset)];
}

#pragma mark - Table

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return self.items.count;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return TBL(@"Drag to reorder the Home screen cards. Put the ones you use most at the top.");
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault
                                                   reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    NSDictionary *it = self.items[ip.row];
    cell.textLabel.text = it[@"title"];
    // iOS 12: +[UIImage systemImageNamed:] is provided by TBCompat (PNGs).
    cell.imageView.image = [UIImage systemImageNamed:it[@"symbol"]];
    cell.imageView.tintColor = it[@"tint"];
    cell.showsReorderControl = YES;
    return cell;
}

- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip { return YES; }
- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip { return YES; }

// Reorder only — no delete control, no indent.
- (UITableViewCellEditingStyle)tableView:(UITableView *)tv
         editingStyleForRowAtIndexPath:(NSIndexPath *)ip {
    return UITableViewCellEditingStyleNone;
}
- (BOOL)tableView:(UITableView *)tv shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)ip {
    return NO;
}

- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from
      toIndexPath:(NSIndexPath *)to {
    NSDictionary *moved = self.items[from.row];
    [self.items removeObjectAtIndex:from.row];
    [self.items insertObject:moved atIndex:to.row];
    [self persist];
}

- (void)persist {
    NSMutableArray<NSString *> *idents = [NSMutableArray array];
    for (NSDictionary *it in self.items) {
        if (it[@"ident"]) [idents addObject:it[@"ident"]];
    }
    [TBHomeViewController saveSectionOrder:idents];
}

- (void)didTapReset {
    [TBHomeViewController resetSectionOrder];
    self.items = [[TBHomeViewController orderedSectionCards] mutableCopy];
    [self.table reloadData];
}

@end
