#import "TBCompat.h"
#import "LSMainViewController.h"
#import "TBL10n.h"
#import "LSManager.h"
#import "TBTheme.h"
#import <MapKit/MapKit.h>
#import <CoreLocation/CoreLocation.h>

// ============================================================================
// LocSim — simplified rewrite.
//
// Previous TrollBox builds added a FloatingQuickMenu with a joystick, a
// timer that bounced between favorites, altitude input, GPX import, and
// per-app profiles. None of those are in Andromeda, so they've been
// removed. What remains, mirroring Andromeda's own LocSim surface:
//
//   - Full-screen MKMapView with showsUserLocation ON (blue dot)
//   - Search bar for named places (MKLocalSearch)
//   - Long-press on the map to drop a pin
//   - Favorites list (saved map pins)
//   - Bookmarks list (named saved locations, same storage model)
//   - Paths list (ordered waypoint lists simulated as linear routes)
//   - Coordinate entry (manual lat/long input)
//   - Simulation toggle (one switch — ON starts, OFF stops)
//   - Recenter button (our own addition: zoom on real position)
//   - "Stop multiple times" setting mirrored from Andromeda
//
// NSUserDefaults keys:
//   TBLocSimFavorites     — [{name,lat,lng}]
//   TBLocSimBookmarks     — [{name,lat,lng}]
//   TBLocSimPaths         — [{name, waypoints:[{lat,lng}]}]
//   TBLocSimStopAttempts  — integer, default 1
// ============================================================================

static NSString * const kFavoritesKey = @"TBLocSimFavorites";
static NSString * const kBookmarksKey = @"TBLocSimBookmarks";
static NSString * const kPathsKey     = @"TBLocSimPaths";
static NSString * const kStopAttemptsKey = @"TBLocSimStopAttempts";
// Set of bundle IDs the user wants to see the fake location.
// Persisted; see +targetedBundleIDs / +setTargetedBundleIDs: for the
// current limits (system-wide simulation).
static NSString * const kTargetedAppsKey = @"TBLocSimTargetedApps";

@interface LSSavedPoint : NSObject
@property (copy) NSString *name;
@property (assign) double lat;
@property (assign) double lng;
+ (instancetype)with:(NSDictionary *)d;
- (NSDictionary *)toDict;
@end
@implementation LSSavedPoint
+ (instancetype)with:(NSDictionary *)d {
    LSSavedPoint *p = [self new];
    p.name = d[@"name"];
    p.lat  = [d[@"lat"] doubleValue];
    p.lng  = [d[@"lng"] doubleValue];
    return p;
}
- (NSDictionary *)toDict {
    return @{@"name": self.name ?: @"", @"lat": @(self.lat), @"lng": @(self.lng)};
}
@end

// ============================================================================
// LSAppsToSpoofViewController — per-app bundle ID selection screen.
//
// Lists every installed user app via LSApplicationWorkspace, with a
// UISwitch per row that toggles membership in the TBLocSimTargetedApps
// persisted set.
//
// Limitation: CLSimulationManager is system-wide. Today the selection
// is persisted but every running app sees the simulation when it's ON.
// The screen is here so the storage + UI exist by the time a per-app
// injection path (via Bootstrap) lands.
// ============================================================================

@interface LSApplicationProxy : NSObject
@property (readonly) NSString *localizedName;
@property (readonly) NSString *applicationIdentifier;
@property (readonly) NSString *applicationType;
@end
@interface LSApplicationWorkspace : NSObject
+ (id)defaultWorkspace;
- (NSArray *)allInstalledApplications;
@end

static NSString * const kTBLocSimTargetedAppsKey = @"TBLocSimTargetedApps";

@interface LSAppsToSpoofViewController : UITableViewController
@property (strong) NSArray *userApps;
@property (strong) NSMutableSet<NSString *> *targeted;
@end

@implementation LSAppsToSpoofViewController

- (instancetype)init {
    if ((self = [super initWithStyle:TBInsetGroupedStyle()])) {}
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TBL(@"Apps to spoof");
    [TBTheme applyToViewController:self];
    self.tableView.backgroundColor = [TBTheme background];

    // Load the persisted set.
    NSArray *persisted = [[NSUserDefaults standardUserDefaults]
                           arrayForKey:kTBLocSimTargetedAppsKey];
    self.targeted = persisted ? [NSMutableSet setWithArray:persisted]
                              : [NSMutableSet set];

    // Enumerate installed user apps via LSApplicationWorkspace.
    id ws = [NSClassFromString(@"LSApplicationWorkspace")
             performSelector:@selector(defaultWorkspace)];
    NSArray *all = [ws performSelector:@selector(allInstalledApplications)];
    NSMutableArray *filtered = [NSMutableArray array];
    for (LSApplicationProxy *p in all) {
        if ([[p valueForKey:@"applicationType"] isEqualToString:@"User"]) {
            [filtered addObject:p];
        }
    }
    [filtered sortUsingComparator:^NSComparisonResult(id a, id b) {
        NSString *na = [a valueForKey:@"localizedName"] ?: @"";
        NSString *nb = [b valueForKey:@"localizedName"] ?: @"";
        return [na caseInsensitiveCompare:nb];
    }];
    self.userApps = filtered;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return MAX((NSInteger)self.userApps.count, 1);
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return TBL(@"Toggle the apps you want to see the fake location. Current "
           @"TrollBox simulation is system-wide; per-app targeting will "
           @"route via injection when a jailbreak is available.");
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleSubtitle
                             reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if (self.userApps.count == 0) {
        cell.textLabel.text = TBL(@"No user apps installed");
        cell.textLabel.textColor = [TBTheme secondaryText];
        return cell;
    }
    LSApplicationProxy *p = self.userApps[ip.row];
    NSString *bid = [p valueForKey:@"applicationIdentifier"];
    cell.textLabel.text = [p valueForKey:@"localizedName"];
    cell.detailTextLabel.text = bid;

    UISwitch *sw = [[UISwitch alloc] init];
    sw.on = [self.targeted containsObject:bid];
    sw.tag = ip.row;
    [sw addTarget:self action:@selector(didToggleApp:)
       forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = sw;
    return cell;
}

- (void)didToggleApp:(UISwitch *)sw {
    LSApplicationProxy *p = self.userApps[sw.tag];
    NSString *bid = [p valueForKey:@"applicationIdentifier"];
    if (sw.on) [self.targeted addObject:bid];
    else       [self.targeted removeObject:bid];
    [[NSUserDefaults standardUserDefaults] setObject:[self.targeted allObjects]
                                              forKey:kTBLocSimTargetedAppsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

@end

@interface LSMainViewController () <MKMapViewDelegate,
                                     UISearchBarDelegate,
                                     CLLocationManagerDelegate>
@property (strong, nonatomic) MKMapView *mapView;
@property (strong, nonatomic) UISearchBar *searchBar;
@property (strong, nonatomic) UIView *controlCard;
@property (strong, nonatomic) UISwitch *simSwitch;
@property (strong, nonatomic) UIButton *favoritesBtn;
@property (strong, nonatomic) UIButton *bookmarksBtn;
@property (strong, nonatomic) UIButton *pathsBtn;
@property (strong, nonatomic) UIButton *coordBtn;
@property (strong, nonatomic) UIButton *recenterBtn;
@property (strong, nonatomic) MKPointAnnotation *currentPin;
@property (strong, nonatomic) CLLocationManager *locMgr;
@property (strong, nonatomic) NSMutableArray<LSSavedPoint *> *favorites;
@property (strong, nonatomic) NSMutableArray<LSSavedPoint *> *bookmarks;
@property (strong, nonatomic) NSMutableArray<NSDictionary *>  *paths;   // {name, waypoints:[{lat,lng}]}
@end

@implementation LSMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = TBL(@"LocSim");
    [self loadPersisted];
    [self buildUI];
}

- (void)loadPersisted {
    NSArray *fav = [[NSUserDefaults standardUserDefaults] arrayForKey:kFavoritesKey];
    self.favorites = [NSMutableArray array];
    for (NSDictionary *d in fav) [self.favorites addObject:[LSSavedPoint with:d]];

    NSArray *bm = [[NSUserDefaults standardUserDefaults] arrayForKey:kBookmarksKey];
    self.bookmarks = [NSMutableArray array];
    for (NSDictionary *d in bm) [self.bookmarks addObject:[LSSavedPoint with:d]];

    NSArray *ph = [[NSUserDefaults standardUserDefaults] arrayForKey:kPathsKey];
    self.paths = ph ? [ph mutableCopy] : [NSMutableArray array];
}

- (void)persistFavorites {
    NSMutableArray *a = [NSMutableArray array];
    for (LSSavedPoint *p in self.favorites) [a addObject:[p toDict]];
    [[NSUserDefaults standardUserDefaults] setObject:a forKey:kFavoritesKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
- (void)persistBookmarks {
    NSMutableArray *a = [NSMutableArray array];
    for (LSSavedPoint *p in self.bookmarks) [a addObject:[p toDict]];
    [[NSUserDefaults standardUserDefaults] setObject:a forKey:kBookmarksKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}
- (void)persistPaths {
    [[NSUserDefaults standardUserDefaults] setObject:self.paths forKey:kPathsKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - UI

- (void)buildUI {
    CGRect b = self.view.bounds;

    // Full-screen map with showsUserLocation (blue dot).
    self.mapView = [[MKMapView alloc] initWithFrame:b];
    self.mapView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.mapView.delegate = self;
    self.mapView.showsUserLocation = YES;
    self.mapView.showsCompass = YES;
    self.mapView.showsScale = YES;
    [self.view addSubview:self.mapView];

    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc]
                                         initWithTarget:self action:@selector(didLongPressMap:)];
    [self.mapView addGestureRecognizer:lp];

    // Search bar floating at the top.
    self.searchBar = [[UISearchBar alloc] initWithFrame:
                       CGRectMake(12, 56, b.size.width - 24, 44)];
    self.searchBar.placeholder = TBL(@"Search a place…");
    self.searchBar.delegate = self;
    self.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    self.searchBar.backgroundColor = [[TBTheme cellBackground] colorWithAlphaComponent:0.9];
    self.searchBar.layer.cornerRadius = 12;
    self.searchBar.layer.masksToBounds = YES;
    self.searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:self.searchBar];

    // Recenter button — our own addition on top of Andromeda.
    self.recenterBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    self.recenterBtn.frame = CGRectMake(b.size.width - 56, 112, 44, 44);
    [self.recenterBtn setImage:[UIImage systemImageNamed:@"location.fill"]
                      forState:UIControlStateNormal];
    self.recenterBtn.backgroundColor = [[TBTheme cellBackground] colorWithAlphaComponent:0.9];
    self.recenterBtn.layer.cornerRadius = 22;
    self.recenterBtn.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.recenterBtn addTarget:self action:@selector(didTapRecenter)
                forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.recenterBtn];

    // Bottom control card.
    CGFloat cardH = 210;
    self.controlCard = [[UIView alloc] initWithFrame:
                        CGRectMake(12, b.size.height - cardH - 20,
                                   b.size.width - 24, cardH)];
    self.controlCard.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                        UIViewAutoresizingFlexibleTopMargin;
    self.controlCard.backgroundColor = [[TBTheme cellBackground] colorWithAlphaComponent:0.95];
    self.controlCard.layer.cornerRadius = 16;
    [self.view addSubview:self.controlCard];
    [self buildControlCard];

    // CoreLocation for the recenter button's real-position fetch.
    self.locMgr = [[CLLocationManager alloc] init];
    self.locMgr.delegate = self;
    if ([self.locMgr respondsToSelector:@selector(requestWhenInUseAuthorization)]) {
        [self.locMgr requestWhenInUseAuthorization];
    }
}

- (void)buildControlCard {
    CGFloat w = self.controlCard.bounds.size.width;

    // Simulation toggle row.
    UILabel *simLabel = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, w - 100, 28)];
    simLabel.text = TBL(@"Simulate location");
    simLabel.textColor = [TBTheme primaryText];
    simLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [self.controlCard addSubview:simLabel];

    self.simSwitch = [[UISwitch alloc] initWithFrame:CGRectMake(w - 65, 8, 50, 32)];
    self.simSwitch.on = [LSManager isSimulating];
    [self.simSwitch addTarget:self action:@selector(didToggleSim:)
             forControlEvents:UIControlEventValueChanged];
    [self.controlCard addSubview:self.simSwitch];

    // Four action buttons: Favorites / Bookmarks / Paths / Coordinates.
    CGFloat btnTop = 54;
    CGFloat btnH = 44;
    CGFloat gap = 8;
    CGFloat btnW = (w - 14 * 2 - gap * 3) / 4;
    NSArray *titles = @[TBL(@"Favorites"), TBL(@"Bookmarks"), TBL(@"Paths"), TBL(@"Enter coords")];
    NSArray *selectors = @[
        [NSValue valueWithPointer:@selector(didTapFavorites)],
        [NSValue valueWithPointer:@selector(didTapBookmarks)],
        [NSValue valueWithPointer:@selector(didTapPaths)],
        [NSValue valueWithPointer:@selector(didTapEnterCoords)],
    ];
    for (NSInteger i = 0; i < 4; i++) {
        UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
        b.frame = CGRectMake(14 + i * (btnW + gap), btnTop, btnW, btnH);
        [b setTitle:titles[i] forState:UIControlStateNormal];
        [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        b.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.titleLabel.minimumScaleFactor = 0.7;
        b.backgroundColor = [UIColor systemBlueColor];
        b.layer.cornerRadius = 10;
        [b addTarget:self action:[(NSValue *)selectors[i] pointerValue]
         forControlEvents:UIControlEventTouchUpInside];
        [self.controlCard addSubview:b];
    }

    // "Save pin" + "Apps to spoof" row.
    CGFloat row2Y = 110;
    CGFloat row2H = 36;
    CGFloat row2W = (w - 14 * 2 - gap) / 2;
    UIButton *saveBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    saveBtn.frame = CGRectMake(14, row2Y, row2W, row2H);
    [saveBtn setTitle:TBL(@"Save pin as…") forState:UIControlStateNormal];
    [saveBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    saveBtn.backgroundColor = [UIColor colorWithWhite:0.3 alpha:1.0];
    saveBtn.layer.cornerRadius = 8;
    saveBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [saveBtn addTarget:self action:@selector(didTapSaveCurrentPin)
      forControlEvents:UIControlEventTouchUpInside];
    [self.controlCard addSubview:saveBtn];

    UIButton *appsBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    appsBtn.frame = CGRectMake(14 + row2W + gap, row2Y, row2W, row2H);
    [appsBtn setTitle:TBL(@"Apps to spoof") forState:UIControlStateNormal];
    [appsBtn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    appsBtn.backgroundColor = [UIColor colorWithWhite:0.3 alpha:1.0];
    appsBtn.layer.cornerRadius = 8;
    appsBtn.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [appsBtn addTarget:self action:@selector(didTapAppsToSpoof)
       forControlEvents:UIControlEventTouchUpInside];
    [self.controlCard addSubview:appsBtn];

    UILabel *hint = [[UILabel alloc] initWithFrame:CGRectMake(14, 158, w - 28, 44)];
    hint.text = TBL(@"Long-press the map to drop a pin. Toggle ON to simulate. "
                @"Current sim is system-wide; per-app targeting shown as a "
                @"toggle list, will route via per-app injection when a jailbreak "
                @"is available.");
    hint.textColor = [TBTheme secondaryText];
    hint.font = [UIFont systemFontOfSize:10];
    hint.numberOfLines = 4;
    [self.controlCard addSubview:hint];
}

#pragma mark - Apps to spoof

- (void)didTapAppsToSpoof {
    LSAppsToSpoofViewController *vc = [[LSAppsToSpoofViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
}

#pragma mark - Map gestures

- (void)didLongPressMap:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    CGPoint p = [g locationInView:self.mapView];
    CLLocationCoordinate2D c = [self.mapView convertPoint:p toCoordinateFromView:self.mapView];
    [self dropPinAt:c name:nil];
}

- (void)dropPinAt:(CLLocationCoordinate2D)c name:(NSString *)name {
    if (self.currentPin) [self.mapView removeAnnotation:self.currentPin];
    self.currentPin = [[MKPointAnnotation alloc] init];
    self.currentPin.coordinate = c;
    self.currentPin.title = name ?: [NSString stringWithFormat:@"%.5f, %.5f",
                                      c.latitude, c.longitude];
    [self.mapView addAnnotation:self.currentPin];
    MKCoordinateRegion r = MKCoordinateRegionMakeWithDistance(c, 1500, 1500);
    [self.mapView setRegion:r animated:YES];
}

#pragma mark - Simulation toggle

- (void)didToggleSim:(UISwitch *)sw {
    if (sw.on) {
        if (!self.currentPin) {
            sw.on = NO;
            [self alert:TBL(@"Drop a pin first")
                message:TBL(@"Long-press the map or pick a Favorite / Bookmark / Path first.")];
            return;
        }
        [LSManager startSimulationAt:self.currentPin.coordinate altitude:0];
    } else {
        // Stop-multiple-times setting (Andromeda feature) — some apps hold
        // the simulated fix after a single stop call, repeat N times.
        NSInteger attempts = [[NSUserDefaults standardUserDefaults] integerForKey:kStopAttemptsKey];
        if (attempts < 1) attempts = 1;
        for (NSInteger i = 0; i < attempts; i++) {
            [LSManager stopSimulation];
        }
    }
}

#pragma mark - Recenter

- (void)didTapRecenter {
    CLLocation *loc = self.locMgr.location ?: self.mapView.userLocation.location;
    if (!loc) {
        [self alert:TBL(@"No location")
            message:TBL(@"CoreLocation hasn't produced a fix yet. Try again in a few seconds.")];
        return;
    }
    MKCoordinateRegion r = MKCoordinateRegionMakeWithDistance(loc.coordinate, 500, 500);
    [self.mapView setRegion:r animated:YES];
}

#pragma mark - Favorites

- (void)didTapFavorites {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Favorites")
                         message:self.favorites.count ? nil : TBL(@"No favorites yet.")
                  preferredStyle:UIAlertControllerStyleActionSheet];
    for (LSSavedPoint *f in self.favorites) {
        [ac addAction:[UIAlertAction
            actionWithTitle:[NSString stringWithFormat:@"%@  (%.3f, %.3f)",
                             f.name, f.lat, f.lng]
                      style:UIAlertActionStyleDefault
                    handler:^(UIAlertAction *a) {
            [self dropPinAt:CLLocationCoordinate2DMake(f.lat, f.lng) name:f.name];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentActionSheet:ac fromView:self.controlCard];
}

- (void)didTapBookmarks {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Bookmarks")
                         message:self.bookmarks.count ? nil : TBL(@"No bookmarks yet.")
                  preferredStyle:UIAlertControllerStyleActionSheet];
    for (LSSavedPoint *bm in self.bookmarks) {
        [ac addAction:[UIAlertAction
            actionWithTitle:[NSString stringWithFormat:@"%@  (%.3f, %.3f)",
                             bm.name, bm.lat, bm.lng]
                      style:UIAlertActionStyleDefault
                    handler:^(UIAlertAction *a) {
            [self dropPinAt:CLLocationCoordinate2DMake(bm.lat, bm.lng) name:bm.name];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentActionSheet:ac fromView:self.controlCard];
}

- (void)didTapPaths {
    if (self.paths.count == 0) {
        [self alert:TBL(@"No paths")
            message:TBL(@"Add favorites first, then build a path by picking them in order.")];
        return;
    }
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Paths")
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSDictionary *p in self.paths) {
        NSArray *wps = p[@"waypoints"] ?: @[];
        [ac addAction:[UIAlertAction
            actionWithTitle:TBLF(@"%@  (%lu points)",
                             p[@"name") ?: TBL(@"Unnamed"),
                             (unsigned long)wps.count]
                      style:UIAlertActionStyleDefault
                    handler:^(UIAlertAction *a) {
            [self startPathSimulation:wps];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentActionSheet:ac fromView:self.controlCard];
}

// Simple path simulation: move between waypoints at a fixed walking speed
// (1.4 m/s) using a timer that interpolates each second.
- (void)startPathSimulation:(NSArray<NSDictionary *> *)waypoints {
    if (waypoints.count < 2) {
        [self alert:TBL(@"Path too short") message:TBL(@"A path needs at least two waypoints.")];
        return;
    }
    CLLocationCoordinate2D start = CLLocationCoordinate2DMake(
        [waypoints.firstObject[@"lat"] doubleValue],
        [waypoints.firstObject[@"lng"] doubleValue]);
    [LSManager startSimulationAt:start altitude:0];
    __block NSInteger idx = 0;
    __block CLLocationCoordinate2D here = start;
    [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
        if (!self.simSwitch.on || idx + 1 >= (NSInteger)waypoints.count) {
            [t invalidate];
            return;
        }
        CLLocationCoordinate2D next = CLLocationCoordinate2DMake(
            [waypoints[idx + 1][@"lat"] doubleValue],
            [waypoints[idx + 1][@"lng"] doubleValue]);
        CLLocation *a = [[CLLocation alloc] initWithLatitude:here.latitude longitude:here.longitude];
        CLLocation *b = [[CLLocation alloc] initWithLatitude:next.latitude longitude:next.longitude];
        double distance = [a distanceFromLocation:b];
        double speedMps = 1.4;
        if (distance < speedMps) {
            here = next;
            idx++;
        } else {
            double f = speedMps / distance;
            here.latitude  += (next.latitude  - here.latitude)  * f;
            here.longitude += (next.longitude - here.longitude) * f;
        }
        [LSManager setCoord:here altitude:0];
    }];
    self.simSwitch.on = YES;
}

- (void)didTapEnterCoords {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Enter coordinates")
                         message:nil
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = TBL(@"Latitude (e.g. 48.8566)");
        tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = TBL(@"Longitude (e.g. 2.3522)");
        tf.keyboardType = UIKeyboardTypeNumbersAndPunctuation;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Drop pin")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        double lat = ac.textFields[0].text.doubleValue;
        double lng = ac.textFields[1].text.doubleValue;
        if (fabs(lat) < 0.001 && fabs(lng) < 0.001) return;
        [self dropPinAt:CLLocationCoordinate2DMake(lat, lng) name:nil];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)didTapSaveCurrentPin {
    if (!self.currentPin) {
        [self alert:TBL(@"No pin") message:TBL(@"Long-press the map or enter coordinates first.")];
        return;
    }
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Save pin")
                         message:TBL(@"Save to Favorites or Bookmarks?")
                  preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Save to Favorites")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self promptName:^(NSString *name) {
            LSSavedPoint *p = [LSSavedPoint new];
            p.name = name;
            p.lat  = self.currentPin.coordinate.latitude;
            p.lng  = self.currentPin.coordinate.longitude;
            [self.favorites addObject:p];
            [self persistFavorites];
        }];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Save to Bookmarks")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self promptName:^(NSString *name) {
            LSSavedPoint *p = [LSSavedPoint new];
            p.name = name;
            p.lat  = self.currentPin.coordinate.latitude;
            p.lng  = self.currentPin.coordinate.longitude;
            [self.bookmarks addObject:p];
            [self persistBookmarks];
        }];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentActionSheet:ac fromView:self.controlCard];
}

- (void)promptName:(void (^)(NSString *name))onName {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Name")
                         message:nil
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = TBL(@"Name");
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Save")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        NSString *n = ac.textFields.firstObject.text;
        if (n.length == 0) n = TBL(@"Unnamed");
        onName(n);
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Search

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
    NSString *q = searchBar.text;
    if (!q.length) return;
    MKLocalSearchRequest *req = [[MKLocalSearchRequest alloc] init];
    req.naturalLanguageQuery = q;
    MKLocalSearch *s = [[MKLocalSearch alloc] initWithRequest:req];
    [s startWithCompletionHandler:^(MKLocalSearchResponse *resp, NSError *err) {
        MKMapItem *item = resp.mapItems.firstObject;
        if (!item) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            [self dropPinAt:item.placemark.coordinate name:item.name];
        });
    }];
}

#pragma mark - Helpers

- (void)presentActionSheet:(UIAlertController *)ac fromView:(UIView *)v {
    ac.popoverPresentationController.sourceView = v;
    ac.popoverPresentationController.sourceRect = v.bounds;
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)locationManager:(CLLocationManager *)m
     didUpdateLocations:(NSArray<CLLocation *> *)locs {}

@end
