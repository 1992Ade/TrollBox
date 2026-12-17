#import "TBCompat.h"
#import "LSMainViewController.h"
#import "LSManager.h"
#import "TBL10n.h"
#import "TBTheme.h"
#import <MapKit/MapKit.h>
#import <CoreLocation/CoreLocation.h>
#import <sys/sysctl.h>

// ============================================================================
// UIKit replica of Andromeda's LocSim screen (as trimmed by TrollBox) — see
// LocSimUI/Andromeda/*.swift for the original. Section by section:
//   LocSimView.swift      → LSMainViewController
//   CustomMapView.swift   → map + tap / long-press + pin sync
//   FavoritesView.swift   → LSFavoritesViewController / LSAddFavoriteViewController
//   BookMarkHelper.swift  → LSBookmark* (same key, same dictionaries)
//   CoordTransform.swift  → LSWgsToGcj / LSGcjToWgs
//   LocSimPersistedState  → LSState* (same keys, same boot-time check)
// ============================================================================

#pragma mark - CoordTransform (WGS-84 ↔ GCJ-02, mainland China only)

static const double kKrasovskyA = 6378245.0;
static const double kWgs84EE    = 0.00669342162296594323;

static BOOL LSOutOfChina(CLLocationCoordinate2D c) {
    return c.longitude < 72.004 || c.longitude > 137.847 ||
           c.latitude < 0.8293  || c.latitude > 55.8271;
}
static double LSTransformLat(double x, double y) {
    double lat = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * sqrt(fabs(x));
    lat += (20.0 * sin(6.0 * x * M_PI) + 20.0 * sin(2.0 * x * M_PI)) * 2.0 / 3.0;
    lat += (20.0 * sin(y * M_PI) + 40.0 * sin(y / 3.0 * M_PI)) * 2.0 / 3.0;
    lat += (160.0 * sin(y / 12.0 * M_PI) + 320 * sin(y * M_PI / 30.0)) * 2.0 / 3.0;
    return lat;
}
static double LSTransformLon(double x, double y) {
    double lon = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * sqrt(fabs(x));
    lon += (20.0 * sin(6.0 * x * M_PI) + 20.0 * sin(2.0 * x * M_PI)) * 2.0 / 3.0;
    lon += (20.0 * sin(x * M_PI) + 40.0 * sin(x / 3.0 * M_PI)) * 2.0 / 3.0;
    lon += (150.0 * sin(x / 12.0 * M_PI) + 300.0 * sin(x / 30.0 * M_PI)) * 2.0 / 3.0;
    return lon;
}
static CLLocationCoordinate2D LSGeocode(CLLocationCoordinate2D w) {
    double dLat = LSTransformLat(w.longitude - 105.0, w.latitude - 35.0);
    double dLon = LSTransformLon(w.longitude - 105.0, w.latitude - 35.0);
    double radLat = w.latitude / 180.0 * M_PI;
    double magic = sin(radLat);
    magic = 1 - kWgs84EE * magic * magic;
    double sqrtMagic = sqrt(magic);
    dLat = (dLat * 180.0) / ((kKrasovskyA * (1 - kWgs84EE)) / (magic * sqrtMagic) * M_PI);
    dLon = (dLon * 180.0) / (kKrasovskyA / sqrtMagic * cos(radLat) * M_PI);
    return CLLocationCoordinate2DMake(w.latitude + dLat, w.longitude + dLon);
}
static CLLocationCoordinate2D LSWgsToGcj(CLLocationCoordinate2D w) {
    return LSOutOfChina(w) ? w : LSGeocode(w);
}
static CLLocationCoordinate2D LSGcjToWgs(CLLocationCoordinate2D g) {
    if (LSOutOfChina(g)) return g;
    CLLocationCoordinate2D e = LSGeocode(g);
    return CLLocationCoordinate2DMake(g.latitude - (e.latitude - g.latitude),
                                      g.longitude - (e.longitude - g.longitude));
}

#pragma mark - Bookmarks (BookMarkHelper.swift — same key and dictionaries)

static NSString * const kLSBookmarkKey = @"TBLocSimBookmarks";

static NSArray<NSDictionary *> *LSBookmarkRetrieve(void) {
    NSArray *a = [[NSUserDefaults standardUserDefaults] arrayForKey:kLSBookmarkKey];
    return [a isKindOfClass:[NSArray class]] ? a : @[];
}
static double LSBookmarkLong(NSDictionary *b) {
    // "long" (Andromeda); older TrollBox LocSim builds wrote "lng".
    id v = b[@"long"] ?: b[@"lng"];
    return [v doubleValue];
}
static void LSSuccessVibrate(void) {
    [[UINotificationFeedbackGenerator new] notificationOccurred:UINotificationFeedbackTypeSuccess];
}
static void LSBookmarkSave(double lat, double lon, NSString *name) {
    NSMutableArray *a = [LSBookmarkRetrieve() mutableCopy];
    [a addObject:@{ @"name": name ?: @"", @"lat": @(lat), @"long": @(lon) }];
    [[NSUserDefaults standardUserDefaults] setObject:a forKey:kLSBookmarkKey];
    LSSuccessVibrate();
}
static void LSBookmarkDeleteAt(NSInteger i) {
    NSMutableArray *a = [LSBookmarkRetrieve() mutableCopy];
    if (i < 0 || i >= (NSInteger)a.count) return;
    [a removeObjectAtIndex:i];
    [[NSUserDefaults standardUserDefaults] setObject:a forKey:kLSBookmarkKey];
}

#pragma mark - Persisted state (LocSimPersistedState — same keys)

static NSString * const kLSActiveKey = @"TBLocSimActive";
static NSString * const kLSLatKey    = @"TBLocSimLat";
static NSString * const kLSLongKey   = @"TBLocSimLong";
static NSString * const kLSBootKey   = @"TBLocSimBootTime";
static NSString * const kLSPinLatKey  = @"TBLocSimPinLat";
static NSString * const kLSPinLongKey = @"TBLocSimPinLong";
static NSString * const kLSPinSetKey  = @"TBLocSimPinSet";

static NSInteger LSBootTime(void) {
    struct timeval tv; size_t size = sizeof(tv);
    int mib[2] = { CTL_KERN, KERN_BOOTTIME };
    if (sysctl(mib, 2, &tv, &size, NULL, 0) != 0) return 0;
    return (NSInteger)tv.tv_sec;
}
static void LSStateSavePin(CLLocationCoordinate2D w) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setBool:YES forKey:kLSPinSetKey];
    [d setDouble:w.latitude forKey:kLSPinLatKey];
    [d setDouble:w.longitude forKey:kLSPinLongKey];
}
static void LSStateClearPin(void) {
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:kLSPinSetKey];
}
static BOOL LSStateLastPin(CLLocationCoordinate2D *out) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (![d boolForKey:kLSPinSetKey]) return NO;
    *out = CLLocationCoordinate2DMake([d doubleForKey:kLSPinLatKey], [d doubleForKey:kLSPinLongKey]);
    return YES;
}
static void LSStateSave(CLLocationCoordinate2D w) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d setBool:YES forKey:kLSActiveKey];
    [d setDouble:w.latitude forKey:kLSLatKey];
    [d setDouble:w.longitude forKey:kLSLongKey];
    [d setInteger:LSBootTime() forKey:kLSBootKey];
}
static void LSStateClear(void) {
    [[NSUserDefaults standardUserDefaults] setBool:NO forKey:kLSActiveKey];
}
// A reboot ends the simulation: a state saved before the last boot is stale.
static BOOL LSStateActive(CLLocationCoordinate2D *out) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if (![d boolForKey:kLSActiveKey]) return NO;
    if ([d integerForKey:kLSBootKey] != LSBootTime()) { LSStateClear(); return NO; }
    *out = CLLocationCoordinate2DMake([d doubleForKey:kLSLatKey], [d doubleForKey:kLSLongKey]);
    return YES;
}

#pragma mark - Small UI helpers

static UIColor *LSIndigo(void) { return [UIColor systemIndigoColor]; }   // shimmed on iOS 12

static UIColor *LSSecondaryText(void) {
    if (@available(iOS 13.0, *)) return [UIColor secondaryLabelColor];
    return [TBTheme secondaryText];
}

// SF Symbol at a given point size / weight (iOS 13+), or the bundled PNG
// template (iOS 12, TBCompat) — callers size the image view.
static UIImage *LSSymbol(NSString *name, CGFloat pointSize, UIFontWeight weight) {
    if (@available(iOS 13.0, *)) {
        UIImageSymbolWeight w = weight >= UIFontWeightBold ? UIImageSymbolWeightBold
                              : weight >= UIFontWeightSemibold ? UIImageSymbolWeightSemibold
                              : UIImageSymbolWeightRegular;
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:w];
        return [UIImage systemImageNamed:name withConfiguration:cfg];
    }
    return [UIImage systemImageNamed:name];
}

// UIImageView showing a symbol, centred in a box; iOS 12's PNGs are scaled
// to roughly the SF Symbol's visual size.
static UIImageView *LSSymbolView(NSString *name, CGFloat pointSize, UIFontWeight weight, UIColor *tint) {
    UIImageView *iv = [[UIImageView alloc] initWithImage:LSSymbol(name, pointSize, weight)];
    iv.tintColor = tint;
    iv.contentMode = UIViewContentModeCenter;
    if (@available(iOS 13.0, *)) {} else {
        iv.contentMode = UIViewContentModeScaleAspectFit;
        CGFloat s = pointSize * 1.25;
        iv.frame = CGRectMake(0, 0, s, s);
        iv.translatesAutoresizingMaskIntoConstraints = NO;
        [iv.widthAnchor constraintEqualToConstant:s].active = YES;
        [iv.heightAnchor constraintEqualToConstant:s].active = YES;
    }
    iv.userInteractionEnabled = NO;
    return iv;
}

static UIViewController *LSTopController(void) {
    UIViewController *top = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if (w.isKeyWindow) { top = w.rootViewController; break; }
    }
    if (!top) top = UIApplication.sharedApplication.windows.firstObject.rootViewController;
    while (top.presentedViewController) top = top.presentedViewController;
    return top;
}

// UIApplication.alert (AndromedaSupport.swift): title/body localised, one OK.
static void LSAlert(NSString *title, NSString *body) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:TBL(title)
                                                                    message:TBL(body)
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
        [LSTopController() presentViewController:ac animated:YES completion:nil];
    });
}

#pragma mark - Round control ("pastille")

@interface LSRoundButton : UIButton
@property (strong, nonatomic) UIImageView *icon;
@property (assign, nonatomic) CGFloat side;
@end
@implementation LSRoundButton
+ (instancetype)withSymbol:(NSString *)symbol color:(UIColor *)color size:(CGFloat)size
                  iconSize:(CGFloat)iconSize shadow:(CGFloat)shadowOpacity radius:(CGFloat)radius
                         y:(CGFloat)y border:(CGFloat)border alpha:(CGFloat)bgAlpha {
    LSRoundButton *b = [LSRoundButton buttonWithType:UIButtonTypeCustom];
    b.side = size;
    b.translatesAutoresizingMaskIntoConstraints = NO;
    [b.widthAnchor constraintEqualToConstant:size].active = YES;
    [b.heightAnchor constraintEqualToConstant:size].active = YES;
    b.layer.cornerRadius = size / 2;
    b.layer.borderWidth = 1;
    b.layer.borderColor = [UIColor colorWithWhite:1 alpha:border].CGColor;
    b.layer.shadowOffset = CGSizeMake(0, y);
    b.layer.shadowRadius = radius;
    b.layer.shadowOpacity = (float)shadowOpacity;
    [b applyColor:color alpha:bgAlpha];
    b.icon = LSSymbolView(symbol, iconSize, UIFontWeightBold, [UIColor whiteColor]);
    b.icon.translatesAutoresizingMaskIntoConstraints = NO;
    [b addSubview:b.icon];
    [b.icon.centerXAnchor constraintEqualToAnchor:b.centerXAnchor].active = YES;
    [b.icon.centerYAnchor constraintEqualToAnchor:b.centerYAnchor].active = YES;
    return b;
}
- (void)applyColor:(UIColor *)color alpha:(CGFloat)bgAlpha {
    self.backgroundColor = [color colorWithAlphaComponent:bgAlpha];
    self.layer.shadowColor = color.CGColor;
}
- (void)setHighlighted:(BOOL)h {
    [super setHighlighted:h];
    self.alpha = h ? 0.6 : 1.0;
}
@end

#pragma mark - Add favourite sheet (FavoritesView.addFavoriteSheet)

@interface LSAddFavoriteViewController : UITableViewController <UITextFieldDelegate>
@property (assign, nonatomic) double lat, lon;
@property (copy, nonatomic) void (^onSaved)(void);
@property (strong, nonatomic) UITextField *nameField;
@end

@implementation LSAddFavoriteViewController
- (instancetype)init { return [super initWithStyle:UITableViewStyleGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = TBL(@"Add Favorite");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:TBL(@"Cancel")
        style:UIBarButtonItemStylePlain target:self action:@selector(cancel)];
    self.nameField = [[UITextField alloc] init];
    self.nameField.placeholder = TBL(@"e.g. Home, Work, Park...");
    self.nameField.clearButtonMode = UITextFieldViewModeWhileEditing;
    self.nameField.textColor = [TBTheme primaryText];
    [self.nameField addTarget:self action:@selector(nameChanged) forControlEvents:UIControlEventEditingChanged];
}
- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)nameChanged {
    [self.tableView reloadRowsAtIndexPaths:@[ [NSIndexPath indexPathForRow:0 inSection:2] ]
                          withRowAnimation:UITableViewRowAnimationNone];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return 1; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return TBL(@"Location Name");
    if (s == 1) return TBL(@"Current Location");
    return nil;
}
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 1 ? TBL(@"Your current simulated coordinates will be saved automatically.") : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    [TBTheme applyToTableCell:c];
    c.selectionStyle = UITableViewCellSelectionStyleNone;
    if (ip.section == 0) {
        self.nameField.translatesAutoresizingMaskIntoConstraints = NO;
        [c.contentView addSubview:self.nameField];
        [NSLayoutConstraint activateConstraints:@[
            [self.nameField.leadingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.leadingAnchor],
            [self.nameField.trailingAnchor constraintEqualToAnchor:c.contentView.layoutMarginsGuide.trailingAnchor],
            [self.nameField.topAnchor constraintEqualToAnchor:c.contentView.topAnchor],
            [self.nameField.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor],
            [self.nameField.heightAnchor constraintGreaterThanOrEqualToConstant:44],
        ]];
    } else if (ip.section == 1) {
        c.imageView.image = LSSymbol(@"mappin.circle.fill", 17, UIFontWeightRegular);
        c.imageView.tintColor = LSIndigo();
        c.textLabel.text = [NSString stringWithFormat:@"%.6f, %.6f", self.lat, self.lon];
        c.textLabel.font = [UIFont fontWithName:@"Menlo" size:14] ?: [UIFont systemFontOfSize:14];
        c.textLabel.textColor = LSSecondaryText();
    } else {
        BOOL enabled = self.nameField.text.length > 0;
        c.selectionStyle = enabled ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
        c.imageView.image = LSSymbol(@"star.fill", 17, UIFontWeightRegular);
        c.imageView.tintColor = LSIndigo();
        c.textLabel.text = TBL(@"Save Current Location");
        c.textLabel.textColor = LSIndigo();
        c.contentView.alpha = enabled ? 1.0 : 0.4;
    }
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section != 2 || self.nameField.text.length == 0) return;
    LSBookmarkSave(self.lat, self.lon, self.nameField.text);
    void (^cb)(void) = self.onSaved;
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(); }];
}
@end

#pragma mark - Favourites (FavoritesView.swift)

@interface LSFavoritesViewController : UITableViewController
@property (assign, nonatomic) double currentLat, currentLong;
@property (copy, nonatomic) void (^onSelect)(double lat, double lon, NSString *name);
@property (strong, nonatomic) NSArray<NSDictionary *> *bookmarks;
@end

@implementation LSFavoritesViewController

- (instancetype)init { return [super initWithStyle:TBInsetGroupedStyle()]; }

- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = TBL(@"Favorites");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:TBL(@"Close")
        style:UIBarButtonItemStylePlain target:self action:@selector(close)];
    UIButton *plus = [UIButton buttonWithType:UIButtonTypeSystem];
    [plus setImage:LSSymbol(@"plus.circle.fill", 20, UIFontWeightRegular) forState:UIControlStateNormal];
    plus.tintColor = LSIndigo();
    plus.frame = CGRectMake(0, 0, 32, 32);
    if (@available(iOS 13.0, *)) {} else plus.imageView.contentMode = UIViewContentModeScaleAspectFit;
    [plus addTarget:self action:@selector(showAdd) forControlEvents:UIControlEventTouchUpInside];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:plus];

    // LinearGradient(indigo 0.08 → black 0.03)
    UIView *bg = [[UIView alloc] init];
    bg.backgroundColor = [TBTheme background];
    CAGradientLayer *g = [CAGradientLayer layer];
    g.colors = @[ (id)[LSIndigo() colorWithAlphaComponent:0.08].CGColor,
                  (id)[[UIColor blackColor] colorWithAlphaComponent:0.03].CGColor ];
    g.frame = CGRectMake(0, 0, 2000, 3000);
    [bg.layer addSublayer:g];
    self.tableView.backgroundView = bg;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload];
}

- (void)reload {
    self.bookmarks = LSBookmarkRetrieve();
    [self.tableView reloadData];
    [self updateEmptyState];
}

- (void)updateEmptyState {
    UIView *bg = self.tableView.backgroundView;
    [[bg viewWithTag:77] removeFromSuperview];
    if (self.bookmarks.count) return;
    UIStackView *st = [[UIStackView alloc] init];
    st.tag = 77;
    st.axis = UILayoutConstraintAxisVertical;
    st.alignment = UIStackViewAlignmentCenter;
    st.spacing = 16;
    UIImageView *icon = LSSymbolView(@"star.slash", 50, UIFontWeightRegular,
                                     [LSSecondaryText() colorWithAlphaComponent:0.5]);
    UILabel *t = [UILabel new];
    t.text = TBL(@"No Favorites Yet");
    t.font = [UIFont systemFontOfSize:18 weight:UIFontWeightSemibold];
    t.textColor = LSSecondaryText();
    UILabel *s = [UILabel new];
    s.text = TBL(@"Tap + to save your current location");
    s.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    s.textColor = [LSSecondaryText() colorWithAlphaComponent:0.7];
    s.numberOfLines = 0;
    s.textAlignment = NSTextAlignmentCenter;
    [st addArrangedSubview:icon];
    [st addArrangedSubview:t];
    [st addArrangedSubview:s];
    st.translatesAutoresizingMaskIntoConstraints = NO;
    [bg addSubview:st];
    [st.centerXAnchor constraintEqualToAnchor:bg.centerXAnchor].active = YES;
    [st.centerYAnchor constraintEqualToAnchor:bg.centerYAnchor].active = YES;
    [st.widthAnchor constraintLessThanOrEqualToAnchor:bg.widthAnchor constant:-40].active = YES;
}

- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)showAdd {
    LSAddFavoriteViewController *a = [LSAddFavoriteViewController new];
    a.lat = self.currentLat;
    a.lon = self.currentLong;
    __weak typeof(self) ws = self;
    a.onSaved = ^{ [ws reload]; };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:a];
    [self presentViewController:nav animated:YES completion:nil];
}

static UIColor *LSCategoryColor(NSString *name) {
    NSString *n = name.lowercaseString;
    if ([n containsString:@"home"])   return [UIColor systemGreenColor];
    if ([n containsString:@"work"])   return [UIColor systemBlueColor];
    if ([n containsString:@"gym"])    return [UIColor systemOrangeColor];
    if ([n containsString:@"school"]) return [UIColor systemPurpleColor];
    return LSIndigo();
}
static NSString *LSCategoryIcon(NSString *name) {
    NSDictionary *m = @{ @"Home": @"house.fill", @"Work": @"briefcase.fill",
                         @"Gym": @"figure.run", @"School": @"graduationcap.fill" };
    return m[name] ?: @"mappin.circle.fill";
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return (NSInteger)self.bookmarks.count;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    [TBTheme applyToTableCell:c];
    NSDictionary *b = self.bookmarks[ip.row];
    NSString *name = [b[@"name"] isKindOfClass:[NSString class]] ? b[@"name"] : @"Unknown";
    double lat = [b[@"lat"] doubleValue], lon = LSBookmarkLong(b);
    UIColor *cc = LSCategoryColor(name);

    UIView *circle = [UIView new];
    circle.backgroundColor = [cc colorWithAlphaComponent:0.15];
    circle.layer.cornerRadius = 22;
    circle.translatesAutoresizingMaskIntoConstraints = NO;
    [circle.widthAnchor constraintEqualToConstant:44].active = YES;
    [circle.heightAnchor constraintEqualToConstant:44].active = YES;
    UIImageView *ci = LSSymbolView(LSCategoryIcon(name), 18, UIFontWeightRegular, cc);
    ci.translatesAutoresizingMaskIntoConstraints = NO;
    [circle addSubview:ci];
    [ci.centerXAnchor constraintEqualToAnchor:circle.centerXAnchor].active = YES;
    [ci.centerYAnchor constraintEqualToAnchor:circle.centerYAnchor].active = YES;

    UILabel *n = [UILabel new];
    n.text = name;
    n.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    n.textColor = [TBTheme primaryText];
    UILabel *co = [UILabel new];
    co.text = [NSString stringWithFormat:@"%.4f, %.4f", lat, lon];
    co.font = [UIFont fontWithName:@"Menlo" size:11] ?: [UIFont systemFontOfSize:11];
    co.textColor = LSSecondaryText();
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[ n, co ]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 3;

    UIView *chip = [UIView new];
    chip.backgroundColor = [LSIndigo() colorWithAlphaComponent:0.1];
    chip.layer.cornerRadius = 15;
    chip.translatesAutoresizingMaskIntoConstraints = NO;
    [chip.widthAnchor constraintEqualToConstant:30].active = YES;
    [chip.heightAnchor constraintEqualToConstant:30].active = YES;
    UIImageView *li = LSSymbolView(@"location.fill", 14, UIFontWeightRegular, LSIndigo());
    li.translatesAutoresizingMaskIntoConstraints = NO;
    [chip addSubview:li];
    [li.centerXAnchor constraintEqualToAnchor:chip.centerXAnchor].active = YES;
    [li.centerYAnchor constraintEqualToAnchor:chip.centerYAnchor].active = YES;

    UIView *spacer = [UIView new];
    [spacer setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ circle, texts, spacer, chip ]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.alignment = UIStackViewAlignmentCenter;
    row.spacing = 14;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [c.contentView addSubview:row];
    UILayoutGuide *m = c.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [row.leadingAnchor constraintEqualToAnchor:m.leadingAnchor],
        [row.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
        [row.topAnchor constraintEqualToAnchor:c.contentView.topAnchor constant:8],
        [row.bottomAnchor constraintEqualToAnchor:c.contentView.bottomAnchor constant:-8],
    ]];
    return c;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *b = self.bookmarks[ip.row];
    NSString *name = [b[@"name"] isKindOfClass:[NSString class]] ? b[@"name"] : @"Unknown";
    double lat = [b[@"lat"] doubleValue], lon = LSBookmarkLong(b);
    void (^cb)(double, double, NSString *) = self.onSelect;
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(lat, lon, name); }];
}

- (BOOL)tableView:(UITableView *)tv canEditRowAtIndexPath:(NSIndexPath *)ip { return YES; }

- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)style
forRowAtIndexPath:(NSIndexPath *)ip {
    if (style != UITableViewCellEditingStyleDelete) return;
    LSBookmarkDeleteAt(ip.row);
    self.bookmarks = LSBookmarkRetrieve();
    [tv deleteRowsAtIndexPaths:@[ ip ] withRowAnimation:UITableViewRowAnimationAutomatic];
    [self updateEmptyState];
}
@end

#pragma mark - LocSim screen (LocSimView.swift + CustomMapView.swift)

@interface LSMainViewController () <MKMapViewDelegate>
@property (strong, nonatomic) MKMapView *mapView;
@property (strong, nonatomic) CLLocationManager *realLocManager;
@property (strong, nonatomic) MKPointAnnotation *droppedPin;
@property (assign, nonatomic) BOOL hasPin;                       // tappedCoordinate != nil
@property (assign, nonatomic) CLLocationCoordinate2D pin;        // map (GCJ) space
@property (assign, nonatomic) BOOL isSpoofing;
@property (assign, nonatomic) double lat, lon;                   // WGS84 — spoofed / saved
@property (strong, nonatomic) LSRoundButton *pinSlashButton;
@property (strong, nonatomic) LSRoundButton *playButton;
@end

@implementation LSMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"LocSim";
    [TBTheme applyToViewController:self];
    self.view.backgroundColor = [TBTheme background];

    // ---- CustomMapView.makeUIView
    MKMapView *map = [[MKMapView alloc] init];
    map.delegate = self;
    map.showsUserLocation = YES;
    map.layer.cornerRadius = 15;
    map.layer.masksToBounds = YES;
    map.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:map];
    // .ignoresSafeArea(.all, edges: [.top, .leading, .trailing])
    [NSLayoutConstraint activateConstraints:@[
        [map.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [map.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [map.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [map.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
    ]];
    self.mapView = map;

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
    [map addGestureRecognizer:tap];
    // TrollBox addition: long-press chooses the point (haptic).
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleLongPress:)];
    [map addGestureRecognizer:lp];

    // Ask for location permission as soon as LocSim opens (blue dot + recenter).
    self.realLocManager = [[CLLocationManager alloc] init];
    if ([CLLocationManager authorizationStatus] == kCLAuthorizationStatusNotDetermined) {
        [self.realLocManager requestWhenInUseAuthorization];
    }

    // ---- Floating controls, bottom → top: recenter-real, play/stop,
    // recenter-chosen, (pin slash), +, star. 16 pt from the right edge,
    // 32 pt above the bottom, 14 pt apart.
    UIColor *indigo = LSIndigo();
    LSRoundButton *star  = [self pastille:@"star.fill" color:indigo size:52 icon:20 action:@selector(showFavorites)];
    LSRoundButton *plus  = [self pastille:@"plus" color:indigo size:52 icon:20 action:@selector(addCurrentToFavorites)];
    self.pinSlashButton  = [self pastille:@"mappin.slash" color:indigo size:52 icon:20 action:@selector(forgetPin)];
    LSRoundButton *scope = [self pastille:@"scope" color:indigo size:52 icon:20 action:@selector(recenterChosen)];
    self.playButton = [LSRoundButton withSymbol:@"play.fill" color:[UIColor systemGreenColor] size:60
                                       iconSize:24 shadow:0.35 radius:8 y:4 border:0.25 alpha:1.0];
    [self.playButton addTarget:self action:@selector(toggleSpoof) forControlEvents:UIControlEventTouchUpInside];
    LSRoundButton *real  = [self pastille:@"location.fill" color:[UIColor systemBlueColor] size:60 icon:24
                                   action:@selector(recenterReal)];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:
                          @[ star, plus, self.pinSlashButton, scope, self.playButton, real ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 14;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-32],
    ]];
    [self refreshControls];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self restoreSpoofState];   // .onAppear
}

- (LSRoundButton *)pastille:(NSString *)symbol color:(UIColor *)color size:(CGFloat)size
                       icon:(CGFloat)iconSize action:(SEL)action {
    LSRoundButton *b = [LSRoundButton withSymbol:symbol color:color size:size iconSize:iconSize
                                          shadow:0.3 radius:6 y:3 border:0.2 alpha:0.9];
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return b;
}

// Play ▶ green ↔ stop ⏹ red; pin-slash only with a pin and no spoof.
- (void)refreshControls {
    UIColor *c = self.isSpoofing ? [UIColor systemRedColor] : [UIColor systemGreenColor];
    [self.playButton applyColor:c alpha:1.0];
    self.playButton.icon.image = LSSymbol(self.isSpoofing ? @"stop.fill" : @"play.fill", 24, UIFontWeightBold);
    self.pinSlashButton.hidden = !(self.hasPin && !self.isSpoofing);
}

#pragma mark Pin (tappedCoordinate)

- (void)setChosenPin:(CLLocationCoordinate2D)gcj {
    self.hasPin = YES;
    self.pin = gcj;
    [self syncPin];
    LSStateSavePin(LSGcjToWgs(gcj));   // .onChange(of: tappedCoordinate)
    [self refreshControls];
}

- (void)forgetPin {
    self.hasPin = NO;
    [self syncPin];
    LSStateClearPin();
    [self refreshControls];
}

- (void)syncPin {
    if (!self.hasPin) {
        if (self.droppedPin) { [self.mapView removeAnnotation:self.droppedPin]; self.droppedPin = nil; }
        return;
    }
    if (self.droppedPin) {
        self.droppedPin.coordinate = self.pin;
    } else {
        MKPointAnnotation *p = [MKPointAnnotation new];
        p.coordinate = self.pin;
        [self.mapView addAnnotation:p];
        self.droppedPin = p;
    }
}

- (void)handleTap:(UITapGestureRecognizer *)g {
    CGPoint pt = [g locationInView:self.mapView];
    [self setChosenPin:[self.mapView convertPoint:pt toCoordinateFromView:self.mapView]];
}

- (void)handleLongPress:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    CGPoint pt = [g locationInView:self.mapView];
    [self setChosenPin:[self.mapView convertPoint:pt toCoordinateFromView:self.mapView]];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
}

- (void)moveTo:(CLLocationCoordinate2D)center span:(double)span {
    [self.mapView setRegion:MKCoordinateRegionMake(center, MKCoordinateSpanMake(span, span)) animated:YES];
}

#pragma mark Recenter

- (void)recenterReal {
    CLLocation *loc = self.realLocManager.location;
    if (!loc) {
        LSAlert(@"No location yet",
                @"Your real position isn't available yet — make sure Location access is allowed.");
        return;
    }
    [self moveTo:LSWgsToGcj(loc.coordinate) span:0.005];
}

- (void)recenterChosen {
    BOOL have = self.hasPin;
    CLLocationCoordinate2D c = self.pin;
    if (!have && self.isSpoofing) {
        c = LSWgsToGcj(CLLocationCoordinate2DMake(self.lat, self.lon));
        have = YES;
    }
    if (!have) {
        LSAlert(@"No point chosen", @"Tap the map or pick a favourite first.");
        return;
    }
    [self moveTo:c span:0.005];
}

#pragma mark Spoof control

- (void)beginSpoofWGS:(CLLocationCoordinate2D)wgs {
    self.lat = wgs.latitude;
    self.lon = wgs.longitude;
    CLLocation *location = [[CLLocation alloc] initWithCoordinate:wgs altitude:0
                                               horizontalAccuracy:5 verticalAccuracy:5
                                                        timestamp:[NSDate date]];
    [LSManager startWithLocation:location];
    self.isSpoofing = YES;
    LSStateSave(wgs);
    LSSuccessVibrate();
    [self refreshControls];
}

- (void)toggleSpoof {
    if (self.isSpoofing) {
        [LSManager stopSimulation];
        self.isSpoofing = NO;
        LSStateClear();
        // The pin stays (remembered); the "pin slash" button removes it.
        LSSuccessVibrate();
        [self refreshControls];
    } else if (self.hasPin) {
        [self beginSpoofWGS:LSGcjToWgs(self.pin)];
    } else {
        LSAlert(@"Pick a point", @"Tap or long-press the map to choose where to spoof.");
    }
}

#pragma mark Persisted state

// The simulation keeps running in locationd after this screen is left;
// bring the pin, the map position and the red stop button back.
- (void)restoreSpoofState {
    if (self.isSpoofing) return;
    CLLocationCoordinate2D wgs;
    if (!LSStateActive(&wgs)) {
        // No running spoof: bring back the last pin, if any.
        CLLocationCoordinate2D p;
        if (self.hasPin || !LSStateLastPin(&p)) return;
        CLLocationCoordinate2D gcj = LSWgsToGcj(p);
        self.hasPin = YES;
        self.pin = gcj;
        [self syncPin];
        [self moveTo:gcj span:0.005];
        [self refreshControls];
        return;
    }
    self.lat = wgs.latitude;
    self.lon = wgs.longitude;
    self.isSpoofing = YES;
    CLLocationCoordinate2D gcj = LSWgsToGcj(wgs);
    self.hasPin = YES;
    self.pin = gcj;
    [self syncPin];
    [self moveTo:gcj span:0.005];
    [self refreshControls];
}

#pragma mark Favourites

- (void)showFavorites {
    LSFavoritesViewController *f = [LSFavoritesViewController new];
    f.currentLat = self.lat;
    f.currentLong = self.lon;
    __weak typeof(self) ws = self;
    // Choose the favourite (pin + center); the user presses play to spoof.
    f.onSelect = ^(double favLat, double favLong, NSString *name) {
        CLLocationCoordinate2D gcj = LSWgsToGcj(CLLocationCoordinate2DMake(favLat, favLong));
        [ws setChosenPin:gcj];
        [ws moveTo:gcj span:0.01];
    };
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:f];
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)addCurrentToFavorites {
    if (self.lat == 0 && self.lon == 0) {
        LSAlert(@"No point chosen", @"Choose a point on the map (or start a spoof) first.");
        return;
    }
    double lat = self.lat, lon = self.lon;
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Save favourite")
                         message:[NSString stringWithFormat:@"%.6f, %.6f", lat, lon]
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = TBL(@"Name (e.g. Home, Work)");
    }];
    __weak UIAlertController *wac = ac;
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        NSString *name = [wac.textFields.firstObject.text
                          stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (name.length == 0) return;
        LSBookmarkSave(lat, lon, wac.textFields.firstObject.text);
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark MKMapViewDelegate

- (MKAnnotationView *)mapView:(MKMapView *)mv viewForAnnotation:(id<MKAnnotation>)annotation {
    return nil;   // user location: system blue dot; chosen pin: default pin
}

@end
