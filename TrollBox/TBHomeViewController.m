#import "TBHomeViewController.h"
#import "TBTheme.h"
#import "TBL10n.h"
#import "BCMainViewController.h"
#import "LSMainViewController.h"
#import <dlfcn.h>
#import <objc/message.h>
#import "SVMainViewController.h"
#import "TWMainViewController.h"
#import "RSMainViewController.h"
#import "ADMainViewController.h"
#import "ABMainViewController.h"
#import "RMMainViewController.h"
#import "ARMainViewController.h"
#import "STMainViewController.h"
#import "WFMainViewController.h"
#import "TBAboutViewController.h"

// Badge Color is pushed from SpringBoard Tweaks' Appearance row now —
// imported there, not at the top-level grid anymore.

typedef UIViewController *(^TBSectionFactory)(void);

@interface TBSection : NSObject
@property (copy) NSString *ident;     // stable id (English name) for ordering
@property (copy) NSString *title;
@property (copy) NSString *subtitle;
@property (copy) NSString *symbol;
@property (strong) UIColor *tint;
@property (copy) TBSectionFactory factory;
@end
@implementation TBSection
@end

@interface TBHomeViewController () <UICollectionViewDataSource, UICollectionViewDelegate>
@property (strong, nonatomic) UICollectionView *grid;
@property (strong, nonatomic) NSArray<TBSection *> *sections;
@end

@implementation TBHomeViewController

// LocSim = Andromeda's SwiftUI screen, built into
// TrollBox.app/Frameworks/LocSimUI.dylib (iOS 15+, like Andromeda).
// On iOS 14, or if the dylib can't be loaded, the older built-in LocSim
// screen is used instead.
+ (UIViewController *)locSimViewController {
    if (@available(iOS 15.0, *)) {
        static void *handle = NULL;
        if (!handle) {
            NSString *path = [[[NSBundle mainBundle] bundlePath]
                              stringByAppendingPathComponent:@"Frameworks/LocSimUI.dylib"];
            handle = dlopen(path.fileSystemRepresentation, RTLD_NOW);
            if (!handle) NSLog(@"[TrollBox/LocSim] dlopen failed: %s", dlerror());
        }
        Class host = NSClassFromString(@"TBLocSimHost");
        SEL make = NSSelectorFromString(@"makeViewController");
        if (host && [host respondsToSelector:make]) {
            UIViewController *vc = ((UIViewController *(*)(id, SEL))objc_msgSend)(host, make);
            if (vc) return vc;
        }
    }
    return [[LSMainViewController alloc] init];
}


- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = @"TrollBox";
    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *a = [[UINavigationBarAppearance alloc] init];
        [a configureWithOpaqueBackground];
        a.backgroundColor = self.view.backgroundColor;
        a.titleTextAttributes = @{ NSForegroundColorAttributeName: [TBTheme primaryText] };
        a.largeTitleTextAttributes = @{ NSForegroundColorAttributeName: [TBTheme primaryText] };
        self.navigationController.navigationBar.standardAppearance = a;
        self.navigationController.navigationBar.scrollEdgeAppearance = a;
        self.navigationController.navigationBar.prefersLargeTitles = YES;
    }

    [self buildSections];
    [self buildGrid];

    [[NSNotificationCenter defaultCenter] addObserver:self
        selector:@selector(openReclaimSection)
            name:@"TBOpenReclaimSection" object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Re-apply the card order in case it was changed on the reorder screen.
    [self buildSections];
    [self.grid reloadData];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    // Cold-launch path for the widget's "Clean up": open Reclaim once.
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if ([d boolForKey:@"TBPendingOpenReclaim"]) {
        [d removeObjectForKey:@"TBPendingOpenReclaim"];
        [self openReclaimSection];
    }
}

- (void)openReclaimSection {
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"TBPendingOpenReclaim"];
    if (self.navigationController.topViewController != self) {
        [self.navigationController popToViewController:self animated:NO];
    }
    [self.navigationController pushViewController:[[RMMainViewController alloc] init] animated:YES];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)buildSections {
    NSMutableArray *s = [NSMutableArray array];

    // Order fixed 2026-11-28 (post-swap):
    //   1  LocSim
    //   2  Ad Blocking
    //   3  Reclaim Space
    //   4  AppRepack
    //   5  SpringBoard Tweaks  (contains Badge Color + Clear All + Don't Lock)
    //   6  ResSetter           (2.0.2: write path ported from haoict's IPA)
    //   7  ClearShot
    //   8  Supervise
    //   9  Tweaks
    //   10 Saved WiFi
    //   11 About Device
    //   12 About
    // Jaility dropped; standalone Badge Color merged into SpringBoard Tweaks.

    [s addObject:[self section:TBL(@"LocSim")
                      subtitle:TBL(@"Simulated GPS location")
                        symbol:@"location.fill"
                          tint:[UIColor systemGreenColor]
                       factory:^UIViewController *{ return [TBHomeViewController locSimViewController]; }]];

    [s addObject:[self section:TBL(@"Ad Blocking")
                      subtitle:TBL(@"MYbloXX-style global HTTP proxy blocker")
                        symbol:@"shield.lefthalf.filled"
                          tint:[UIColor systemRedColor]
                       factory:^UIViewController *{ return [[ABMainViewController alloc] init]; }]];

    [s addObject:[self section:TBL(@"Reclaim Memory")
                      subtitle:TBL(@"Free up RAM (Clear All) and storage (caches, logs)")
                        symbol:@"trash.fill"
                          tint:[UIColor systemBrownColor]
                       factory:^UIViewController *{ return [[RMMainViewController alloc] init]; }]];

    [s addObject:[self section:TBL(@"AppRepack")
                      subtitle:TBL(@"Install older or newer app versions")
                        symbol:@"shippingbox.fill"
                          tint:[UIColor systemMintColor]
                       factory:^UIViewController *{ return [[ARMainViewController alloc] init]; }]];

    [s addObject:[self section:TBL(@"Badge Color")
                      subtitle:TBL(@"Recolor SpringBoard notification badges")
                        symbol:@"app.badge.fill"
                          tint:[UIColor systemPinkColor]
                       factory:^UIViewController *{ return [[BCMainViewController alloc] init]; }]];

    [s addObject:[self section:TBL(@"ResSetter")
                      subtitle:TBL(@"Display resolution multiplier")
                        symbol:@"rectangle.expand.vertical"
                          tint:[UIColor systemYellowColor]
                       factory:^UIViewController *{ return [[RSMainViewController alloc] init]; }]];

    [s addObject:[self section:TBL(@"Jailbreak Tweaks")
                      subtitle:TBL(@"Unseen screenshots, Clear All, eject (jailbreak)")
                        symbol:@"lock.open.fill"
                          tint:[UIColor systemBlueColor]
                       factory:^UIViewController *{ return [[STMainViewController alloc] init]; }]];

    [s addObject:[self section:TBL(@"Supervise")
                      subtitle:TBL(@"Fake org name, supervised flag")
                        symbol:@"eye.fill"
                          tint:[UIColor systemPurpleColor]
                       factory:^UIViewController *{ return [[SVMainViewController alloc] init]; }]];

    [s addObject:[self section:TBL(@"Tweaks")
                      subtitle:TBL(@"Inject dylibs / bundles into apps")
                        symbol:@"wrench.and.screwdriver.fill"
                          tint:[UIColor systemOrangeColor]
                       factory:^UIViewController *{ return [[TWMainViewController alloc] init]; }]];

    [s addObject:[self section:TBL(@"Saved WiFi")
                      subtitle:TBL(@"View, reveal password, forget networks")
                        symbol:@"wifi"
                          tint:[UIColor systemCyanColor]
                       factory:^UIViewController *{ return [[WFMainViewController alloc] init]; }]];

    [s addObject:[self section:TBL(@"About Device")
                      subtitle:TBL(@"Battery, CPU, RAM, network, diagnostics")
                        symbol:@"iphone"
                          tint:[UIColor systemTealColor]
                       factory:^UIViewController *{ return [[ADMainViewController alloc] init]; }]];

    [s addObject:[self section:TBL(@"About")
                      subtitle:TBL(@"Settings, version, credits, license")
                        symbol:@"info.circle.fill"
                          tint:[UIColor systemGrayColor]
                       factory:^UIViewController *{ return [[TBAboutViewController alloc] init]; }]];

    // Stable ids in default order — parallel to the cards above. Used only
    // for persisting a custom order; never localized. Keep in sync if a card
    // is added or removed.
    NSArray<NSString *> *idents = @[
        @"LocSim", @"Ad Blocking", @"Reclaim Memory", @"AppRepack",
        @"Badge Color", @"ResSetter", @"Jailbreak Tweaks", @"Supervise",
        @"Tweaks", @"Saved WiFi", @"About Device", @"About" ];
    for (NSUInteger i = 0; i < s.count && i < idents.count; i++) {
        ((TBSection *)s[i]).ident = idents[i];
    }
    self.sections = [TBHomeViewController applyOrder:s];
}

// Persisted custom order of the home cards (array of idents). Absent = default.
static NSString * const kHomeOrderKey = @"TBHomeSectionOrder";

// Reorder a default-order section array by the saved ident order. Any card
// not named in the saved order (a newly added one, say) keeps its default
// position, appended after the saved ones in default order — so adding a
// card later never breaks a user's saved arrangement.
+ (NSArray<TBSection *> *)applyOrder:(NSArray<TBSection *> *)defaultSections {
    NSArray *saved = [[NSUserDefaults standardUserDefaults] arrayForKey:kHomeOrderKey];
    if (![saved isKindOfClass:[NSArray class]] || saved.count == 0) return defaultSections;
    NSMutableDictionary<NSString *, TBSection *> *byId = [NSMutableDictionary dictionary];
    for (TBSection *sec in defaultSections) if (sec.ident) byId[sec.ident] = sec;
    NSMutableArray<TBSection *> *ordered = [NSMutableArray array];
    NSMutableSet<NSString *> *used = [NSMutableSet set];
    for (NSString *ident in saved) {
        TBSection *sec = byId[ident];
        if (sec && ![used containsObject:ident]) { [ordered addObject:sec]; [used addObject:ident]; }
    }
    for (TBSection *sec in defaultSections) {
        if (sec.ident && ![used containsObject:sec.ident]) {
            [ordered addObject:sec]; [used addObject:sec.ident];
        }
    }
    return ordered.count ? ordered : defaultSections;
}

// For the reorder screen: the cards in their current effective order, as
// light dicts (ident / title / symbol / tint) — no factories.
+ (NSArray<NSDictionary *> *)orderedSectionCards {
    TBHomeViewController *h = [[TBHomeViewController alloc] init];
    [h buildSections];
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    for (TBSection *sec in h.sections) {
        if (!sec.ident) continue;
        [out addObject:@{ @"ident": sec.ident,
                          @"title": sec.title ?: sec.ident,
                          @"symbol": sec.symbol ?: @"square.fill",
                          @"tint": sec.tint ?: [UIColor systemGrayColor] }];
    }
    return out;
}

+ (void)saveSectionOrder:(NSArray<NSString *> *)idents {
    [[NSUserDefaults standardUserDefaults] setObject:idents forKey:kHomeOrderKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

+ (void)resetSectionOrder {
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:kHomeOrderKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (TBSection *)section:(NSString *)title
              subtitle:(NSString *)subtitle
                symbol:(NSString *)symbol
                  tint:(UIColor *)tint
               factory:(TBSectionFactory)factory {
    TBSection *s = [[TBSection alloc] init];
    s.title = title; s.subtitle = subtitle;
    s.symbol = symbol; s.tint = tint;
    s.factory = factory;
    return s;
}

- (void)buildGrid {
    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    layout.minimumInteritemSpacing = 14;
    layout.minimumLineSpacing = 14;
    layout.sectionInset = UIEdgeInsetsMake(16, 16, 16, 16);

    self.grid = [[UICollectionView alloc] initWithFrame:self.view.bounds
                                   collectionViewLayout:layout];
    self.grid.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.grid.backgroundColor = self.view.backgroundColor;
    self.grid.dataSource = self;
    self.grid.delegate = self;
    [self.grid registerClass:UICollectionViewCell.class
     forCellWithReuseIdentifier:@"card"];
    [self.view addSubview:self.grid];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    UICollectionViewFlowLayout *l = (UICollectionViewFlowLayout *)self.grid.collectionViewLayout;
    CGFloat side = self.view.bounds.size.width;
    CGFloat cellW = floor((side - 16 * 2 - 14) / 2.0);
    l.itemSize = CGSizeMake(cellW, 110);
}

#pragma mark - Collection

- (NSInteger)collectionView:(UICollectionView *)cv numberOfItemsInSection:(NSInteger)s {
    return self.sections.count;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)cv
                   cellForItemAtIndexPath:(NSIndexPath *)ip {
    UICollectionViewCell *cell = [cv dequeueReusableCellWithReuseIdentifier:@"card"
                                                               forIndexPath:ip];
    for (UIView *v in cell.contentView.subviews) [v removeFromSuperview];

    TBSection *s = self.sections[ip.item];
    cell.contentView.backgroundColor = [TBTheme cellBackground];
    cell.contentView.layer.cornerRadius = 16;
    cell.contentView.layer.masksToBounds = YES;

    CGFloat w = cell.contentView.bounds.size.width;

    UIImageView *icon = [[UIImageView alloc] initWithFrame:CGRectMake(14, 12, 28, 28)];
    icon.contentMode = UIViewContentModeScaleAspectFit;
    icon.tintColor = s.tint;
    if (@available(iOS 13.0, *)) {
        icon.image = [UIImage systemImageNamed:s.symbol];
    }
    [cell.contentView addSubview:icon];

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(14, 48, w - 28, 22)];
    title.text = s.title;
    title.textColor = [TBTheme primaryText];
    title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    [cell.contentView addSubview:title];

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(14, 70, w - 28, 34)];
    sub.text = s.subtitle;
    sub.textColor = [TBTheme secondaryText];
    sub.font = [UIFont systemFontOfSize:12];
    sub.numberOfLines = 2;
    [cell.contentView addSubview:sub];

    return cell;
}

- (void)collectionView:(UICollectionView *)cv didSelectItemAtIndexPath:(NSIndexPath *)ip {
    [cv deselectItemAtIndexPath:ip animated:YES];
    TBSection *s = self.sections[ip.item];
    UIViewController *vc = s.factory();
    [self.navigationController pushViewController:vc animated:YES];
}

@end
