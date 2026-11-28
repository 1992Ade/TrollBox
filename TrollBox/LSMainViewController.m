#import "LSMainViewController.h"
#import "LSManager.h"
#import "TBTheme.h"
#import "TBL10n.h"
#import <MapKit/MapKit.h>
#import <CoreLocation/CoreLocation.h>

// ============================================================================
// LocSim — 2.0.7 Andromeda-style rebuild.
//
// Layout:
//   • Full-screen MKMapView, blue dot for the user's real position.
//   • Search bar pinned at the top for geocoded lookups.
//   • Bottom status card with Start / Stop / Favorite / Recenter.
//   • FloatingQuickMenu (top-right): 8 pill buttons that open focused
//     sub-sheets — Favorites, Joystick, Timer, Altitude, Route, GPX,
//     App profiles, Bookmarks.
//
// Driving: taps the private CLSimulationManager via LSManager. Sections
// composed below drive it with their own patterns (Joystick writes
// every frame, Route interpolates, Timer bounces back and forth, etc.)
// so that the user's LAST action wins — same pattern Andromeda uses.
//
// Persistence (NSUserDefaults):
//   TBLocSimFavorites       — [{name,lat,lng}]
//   TBLocSimBookmarks       — [{name,lat,lng,altitude,timestamp}]
//   TBLocSimAppProfiles     — {bundleId: {lat,lng,altitude}}
//   TBLocSimAltitude        — double
//
// GPX import: picks a .gpx via UIDocumentPickerViewController and
// simulates a route along its <trkpt> coordinates.
// ============================================================================

static NSString * const kFavoritesKey   = @"TBLocSimFavorites";
static NSString * const kBookmarksKey   = @"TBLocSimBookmarks";
static NSString * const kAppProfilesKey = @"TBLocSimAppProfiles";
static NSString * const kAltitudeKey    = @"TBLocSimAltitude";

#pragma mark - Model objects

@interface LSFavorite : NSObject
@property (copy) NSString *name;
@property (assign) double lat;
@property (assign) double lng;
+ (instancetype)with:(NSDictionary *)d;
- (NSDictionary *)toDict;
@end
@implementation LSFavorite
+ (instancetype)with:(NSDictionary *)d {
    LSFavorite *f = [self new];
    f.name = d[@"name"];
    f.lat  = [d[@"lat"] doubleValue];
    f.lng  = [d[@"lng"] doubleValue];
    return f;
}
- (NSDictionary *)toDict {
    return @{@"name": self.name ?: @"", @"lat": @(self.lat), @"lng": @(self.lng)};
}
@end

@interface LSBookmark : NSObject
@property (copy) NSString *name;
@property (assign) double lat;
@property (assign) double lng;
@property (assign) double altitude;
@property (assign) NSTimeInterval timestamp;
+ (instancetype)with:(NSDictionary *)d;
- (NSDictionary *)toDict;
@end
@implementation LSBookmark
+ (instancetype)with:(NSDictionary *)d {
    LSBookmark *b = [self new];
    b.name       = d[@"name"];
    b.lat        = [d[@"lat"] doubleValue];
    b.lng        = [d[@"lng"] doubleValue];
    b.altitude   = [d[@"altitude"] doubleValue];
    b.timestamp  = [d[@"timestamp"] doubleValue];
    return b;
}
- (NSDictionary *)toDict {
    return @{@"name": self.name ?: @"", @"lat": @(self.lat), @"lng": @(self.lng),
             @"altitude": @(self.altitude), @"timestamp": @(self.timestamp)};
}
@end

#pragma mark - Quick-menu enumeration

typedef NS_ENUM(NSInteger, LSQuickAction) {
    LSQuickFavorites = 0,
    LSQuickJoystick,
    LSQuickTimer,
    LSQuickAltitude,
    LSQuickRoute,
    LSQuickGPX,
    LSQuickAppProfiles,
    LSQuickBookmarks,
    LSQuickCount,
};

#pragma mark - Joystick view

// Small circular pad. Dragging the thumb inside it posts delegate callbacks
// with a normalised <dx,dy> vector (both in [-1, +1]). We feed that into
// an LSManager.setCoord loop at a chosen m/s speed.
@protocol LSJoystickDelegate <NSObject>
- (void)joystickDidMoveDX:(CGFloat)dx dy:(CGFloat)dy;
- (void)joystickDidRelease;
@end

@interface LSJoystickView : UIView
@property (weak) id<LSJoystickDelegate> delegate;
@end

@implementation LSJoystickView {
    UIView *_thumb;
    CGPoint _center;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return self;
    self.backgroundColor = [[UIColor whiteColor] colorWithAlphaComponent:0.1];
    self.layer.cornerRadius = frame.size.width / 2;
    self.layer.borderWidth = 1;
    self.layer.borderColor = [UIColor colorWithWhite:0.4 alpha:1.0].CGColor;
    _center = CGPointMake(frame.size.width / 2, frame.size.height / 2);
    CGFloat thumbSize = frame.size.width * 0.4;
    _thumb = [[UIView alloc] initWithFrame:CGRectMake(0, 0, thumbSize, thumbSize)];
    _thumb.center = _center;
    _thumb.backgroundColor = [UIColor systemBlueColor];
    _thumb.layer.cornerRadius = thumbSize / 2;
    [self addSubview:_thumb];
    return self;
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    UITouch *t = touches.anyObject;
    CGPoint p = [t locationInView:self];
    CGFloat maxR = self.bounds.size.width / 2 - _thumb.bounds.size.width / 2;
    CGFloat dx = p.x - _center.x;
    CGFloat dy = p.y - _center.y;
    CGFloat r = hypot(dx, dy);
    if (r > maxR) {
        dx = dx * maxR / r;
        dy = dy * maxR / r;
    }
    _thumb.center = CGPointMake(_center.x + dx, _center.y + dy);
    CGFloat nx = dx / maxR;
    CGFloat ny = dy / maxR;
    [self.delegate joystickDidMoveDX:nx dy:ny];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    [self touchesMoved:touches withEvent:e];
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    [UIView animateWithDuration:0.15 animations:^{
        _thumb.center = _center;
    }];
    [self.delegate joystickDidRelease];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    [self touchesEnded:touches withEvent:e];
}
@end

#pragma mark - Main view controller

@interface LSMainViewController () <MKMapViewDelegate,
                                     UISearchBarDelegate,
                                     CLLocationManagerDelegate,
                                     LSJoystickDelegate,
                                     UIDocumentPickerDelegate>
@property (strong, nonatomic) MKMapView *mapView;
@property (strong, nonatomic) UISearchBar *searchBar;
@property (strong, nonatomic) UIView *bottomCard;
@property (strong, nonatomic) UILabel *statusLabel;
@property (strong, nonatomic) UIButton *startBtn;
@property (strong, nonatomic) UIButton *stopBtn;
@property (strong, nonatomic) UIButton *favBtn;
@property (strong, nonatomic) UIButton *recenterBtn;
@property (strong, nonatomic) UIView *quickMenu;
@property (strong, nonatomic) MKPointAnnotation *currentPin;
@property (strong, nonatomic) CLLocationManager *locMgr;

@property (strong, nonatomic) NSMutableArray<LSFavorite *> *favorites;
@property (strong, nonatomic) NSMutableArray<LSBookmark *> *bookmarks;
@property (strong, nonatomic) NSMutableDictionary *appProfiles;
@property (assign, nonatomic) double altitude;

// Joystick driving state.
@property (strong, nonatomic) CADisplayLink *joystickLink;
@property (assign, nonatomic) CGFloat joystickDX;
@property (assign, nonatomic) CGFloat joystickDY;
@property (assign, nonatomic) CLLocationCoordinate2D joystickOrigin;
@property (assign, nonatomic) BOOL joystickActive;

// Route driving state.
@property (strong, nonatomic) NSArray<NSValue *> *routeWaypoints;
@property (assign, nonatomic) NSInteger routeIndex;
@property (strong, nonatomic) NSTimer *routeTimer;
@property (assign, nonatomic) double routeSpeedMps;

// Timer bounce state.
@property (strong, nonatomic) NSTimer *bounceTimer;
@property (assign, nonatomic) CLLocationCoordinate2D bounceA;
@property (assign, nonatomic) CLLocationCoordinate2D bounceB;
@property (assign, nonatomic) BOOL bounceToB;
@end

@implementation LSMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = TBL(@"LS.Title");

    [self loadPersisted];
    [self buildUI];
    [self refreshStatus];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshStatus];
}

#pragma mark - Persistence

- (void)loadPersisted {
    NSArray *arr = [[NSUserDefaults standardUserDefaults] arrayForKey:kFavoritesKey];
    self.favorites = [NSMutableArray array];
    for (NSDictionary *d in arr) [self.favorites addObject:[LSFavorite with:d]];

    arr = [[NSUserDefaults standardUserDefaults] arrayForKey:kBookmarksKey];
    self.bookmarks = [NSMutableArray array];
    for (NSDictionary *d in arr) [self.bookmarks addObject:[LSBookmark with:d]];

    NSDictionary *profs = [[NSUserDefaults standardUserDefaults]
                            dictionaryForKey:kAppProfilesKey];
    self.appProfiles = profs ? [profs mutableCopy] : [NSMutableDictionary dictionary];

    self.altitude = [[NSUserDefaults standardUserDefaults] doubleForKey:kAltitudeKey];
}

- (void)saveFavorites {
    NSMutableArray *dicts = [NSMutableArray array];
    for (LSFavorite *f in self.favorites) [dicts addObject:[f toDict]];
    [[NSUserDefaults standardUserDefaults] setObject:dicts forKey:kFavoritesKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)saveBookmarks {
    NSMutableArray *dicts = [NSMutableArray array];
    for (LSBookmark *b in self.bookmarks) [dicts addObject:[b toDict]];
    [[NSUserDefaults standardUserDefaults] setObject:dicts forKey:kBookmarksKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)saveAppProfiles {
    [[NSUserDefaults standardUserDefaults] setObject:self.appProfiles
                                              forKey:kAppProfilesKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

- (void)saveAltitude {
    [[NSUserDefaults standardUserDefaults] setDouble:self.altitude forKey:kAltitudeKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - UI

- (void)buildUI {
    CGRect b = self.view.bounds;

    // Full-screen map.
    self.mapView = [[MKMapView alloc] initWithFrame:b];
    self.mapView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.mapView.delegate = self;
    self.mapView.showsCompass = YES;
    self.mapView.showsScale = YES;
    self.mapView.showsUserLocation = YES;
    [self.view addSubview:self.mapView];

    // Pin-drop gesture.
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc]
                                         initWithTarget:self
                                                 action:@selector(didLongPressMap:)];
    [self.mapView addGestureRecognizer:lp];

    // Search bar, floating at the top.
    self.searchBar = [[UISearchBar alloc] initWithFrame:
                       CGRectMake(12, 56, b.size.width - 24, 44)];
    self.searchBar.placeholder = TBL(@"LS.Title");
    self.searchBar.delegate = self;
    self.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    self.searchBar.backgroundColor = [[TBTheme cellBackground] colorWithAlphaComponent:0.9];
    self.searchBar.layer.cornerRadius = 12;
    self.searchBar.layer.masksToBounds = YES;
    self.searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:self.searchBar];

    // Bottom status card.
    CGFloat cardH = 140;
    self.bottomCard = [[UIView alloc] initWithFrame:
                        CGRectMake(12, b.size.height - cardH - 24,
                                   b.size.width - 24, cardH)];
    self.bottomCard.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                        UIViewAutoresizingFlexibleTopMargin;
    self.bottomCard.backgroundColor = [[TBTheme cellBackground] colorWithAlphaComponent:0.95];
    self.bottomCard.layer.cornerRadius = 16;
    [self.view addSubview:self.bottomCard];

    self.statusLabel = [[UILabel alloc] initWithFrame:
                         CGRectMake(14, 10, self.bottomCard.bounds.size.width - 28, 48)];
    self.statusLabel.textColor = [TBTheme primaryText];
    self.statusLabel.font = [UIFont systemFontOfSize:13];
    self.statusLabel.numberOfLines = 0;
    [self.bottomCard addSubview:self.statusLabel];

    CGFloat btnY = 70;
    CGFloat btnW = (self.bottomCard.bounds.size.width - 14 * 2 - 8 * 3) / 4;
    self.startBtn    = [self pillButton:TBL(@"LS.StartSim")
                                      x:14 y:btnY w:btnW
                                  color:[UIColor systemGreenColor]
                                 action:@selector(didTapStart)];
    self.stopBtn     = [self pillButton:TBL(@"LS.StopSim")
                                      x:14 + (btnW + 8) y:btnY w:btnW
                                  color:[UIColor systemRedColor]
                                 action:@selector(didTapStop)];
    self.favBtn      = [self pillButton:TBL(@"LS.AddFavorite")
                                      x:14 + (btnW + 8) * 2 y:btnY w:btnW
                                  color:[UIColor systemYellowColor]
                                 action:@selector(didTapAddFavorite)];
    self.recenterBtn = [self pillButton:TBL(@"LS.Recenter")
                                      x:14 + (btnW + 8) * 3 y:btnY w:btnW
                                  color:[UIColor systemBlueColor]
                                 action:@selector(didTapRecenter)];
    for (UIButton *b in @[self.startBtn, self.stopBtn, self.favBtn, self.recenterBtn]) {
        [self.bottomCard addSubview:b];
    }

    // Floating quick menu — top-right column of 8 small pill icons.
    [self buildQuickMenu];

    // Location manager for the user position.
    self.locMgr = [[CLLocationManager alloc] init];
    self.locMgr.delegate = self;
    self.locMgr.desiredAccuracy = kCLLocationAccuracyHundredMeters;
    if ([self.locMgr respondsToSelector:@selector(requestWhenInUseAuthorization)]) {
        [self.locMgr requestWhenInUseAuthorization];
    }
}

- (UIButton *)pillButton:(NSString *)title
                       x:(CGFloat)x y:(CGFloat)y w:(CGFloat)w
                   color:(UIColor *)color
                  action:(SEL)sel {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(x, y, w, 52);
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.titleLabel.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    b.titleLabel.adjustsFontSizeToFitWidth = YES;
    b.titleLabel.minimumScaleFactor = 0.7;
    b.titleLabel.textAlignment = NSTextAlignmentCenter;
    b.titleLabel.numberOfLines = 2;
    b.backgroundColor = color;
    b.layer.cornerRadius = 12;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return b;
}

- (void)buildQuickMenu {
    CGFloat pillSize = 44;
    CGFloat gap = 8;
    CGFloat columnX = self.view.bounds.size.width - pillSize - 12;
    CGFloat topY = 110;

    self.quickMenu = [[UIView alloc] initWithFrame:
                       CGRectMake(columnX, topY, pillSize,
                                  (pillSize + gap) * LSQuickCount)];
    self.quickMenu.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
    [self.view addSubview:self.quickMenu];

    // Icon glyph per action. Pure Unicode so no asset dependency.
    NSArray *glyphs  = @[@"★", @"⬆︎", @"⏱", @"⇞", @"⇢", @"📄", @"🧩", @"🔖"];
    NSArray *actions = @[@(LSQuickFavorites), @(LSQuickJoystick), @(LSQuickTimer),
                         @(LSQuickAltitude), @(LSQuickRoute), @(LSQuickGPX),
                         @(LSQuickAppProfiles), @(LSQuickBookmarks)];
    for (NSInteger i = 0; i < LSQuickCount; i++) {
        UIButton *pill = [UIButton buttonWithType:UIButtonTypeCustom];
        pill.frame = CGRectMake(0, i * (pillSize + gap), pillSize, pillSize);
        [pill setTitle:glyphs[i] forState:UIControlStateNormal];
        pill.titleLabel.font = [UIFont systemFontOfSize:18];
        pill.tintColor = [UIColor whiteColor];
        [pill setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        pill.backgroundColor = [[TBTheme cellBackground] colorWithAlphaComponent:0.9];
        pill.layer.cornerRadius = pillSize / 2;
        pill.layer.borderWidth = 0.5;
        pill.layer.borderColor = [TBTheme border].CGColor;
        pill.tag = [actions[i] integerValue];
        [pill addTarget:self action:@selector(didTapQuickMenu:)
         forControlEvents:UIControlEventTouchUpInside];
        [self.quickMenu addSubview:pill];
    }
}

#pragma mark - Status

- (void)refreshStatus {
    if ([LSManager isSimulating]) {
        CLLocationCoordinate2D c = [LSManager simulatedCoordinate];
        self.statusLabel.text = [NSString stringWithFormat:
                                 @"● %.5f, %.5f  alt=%.0fm",
                                 c.latitude, c.longitude, self.altitude];
        self.statusLabel.textColor = [UIColor systemGreenColor];
    } else {
        self.statusLabel.text = @"○ idle";
        self.statusLabel.textColor = [TBTheme secondaryText];
    }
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
    MKCoordinateRegion r = MKCoordinateRegionMakeWithDistance(c, 1000, 1000);
    [self.mapView setRegion:r animated:YES];
}

#pragma mark - Core actions

- (void)didTapStart {
    if (!self.currentPin) {
        [self alert:TBL(@"LS.Title")
            message:@"Long-press the map to pick a coordinate first."];
        return;
    }
    [LSManager startSimulationAt:self.currentPin.coordinate
                        altitude:self.altitude];
    [self refreshStatus];
}

- (void)didTapStop {
    [self stopAllDrivers];
    [LSManager stopSimulation];
    [self refreshStatus];
}

- (void)didTapAddFavorite {
    if (!self.currentPin) return;
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"LS.AddFavorite")
                         message:nil
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Name";
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Save")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        LSFavorite *f = [LSFavorite new];
        f.name = ac.textFields.firstObject.text ?: @"Unnamed";
        f.lat  = self.currentPin.coordinate.latitude;
        f.lng  = self.currentPin.coordinate.longitude;
        [self.favorites addObject:f];
        [self saveFavorites];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)didTapRecenter {
    CLLocation *loc = self.locMgr.location ?: self.mapView.userLocation.location;
    if (!loc) {
        [self alert:TBL(@"LS.Recenter") message:@"No fix yet."];
        return;
    }
    MKCoordinateRegion r = MKCoordinateRegionMakeWithDistance(loc.coordinate, 500, 500);
    [self.mapView setRegion:r animated:YES];
}

#pragma mark - Quick menu dispatch

- (void)didTapQuickMenu:(UIButton *)sender {
    switch ((LSQuickAction)sender.tag) {
        case LSQuickFavorites:    [self openFavorites];   break;
        case LSQuickJoystick:     [self openJoystick];    break;
        case LSQuickTimer:        [self openTimer];       break;
        case LSQuickAltitude:     [self openAltitude];    break;
        case LSQuickRoute:        [self openRoute];       break;
        case LSQuickGPX:          [self openGPX];         break;
        case LSQuickAppProfiles:  [self openAppProfiles]; break;
        case LSQuickBookmarks:    [self openBookmarks];   break;
        default: break;
    }
}

#pragma mark - Favorites sheet

- (void)openFavorites {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"LS.Favorites")
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    for (LSFavorite *f in self.favorites) {
        [ac addAction:[UIAlertAction
            actionWithTitle:[NSString stringWithFormat:@"%@ (%.4f, %.4f)",
                             f.name, f.lat, f.lng]
                      style:UIAlertActionStyleDefault
                    handler:^(UIAlertAction *a) {
            [self dropPinAt:CLLocationCoordinate2DMake(f.lat, f.lng) name:f.name];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentActionSheet:ac fromView:self.quickMenu];
}

#pragma mark - Joystick sheet

- (void)openJoystick {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [TBTheme background];
    CGRect bounds = [UIScreen mainScreen].bounds;
    CGFloat size = MIN(bounds.size.width, bounds.size.height) * 0.6;
    LSJoystickView *stick = [[LSJoystickView alloc] initWithFrame:
                              CGRectMake((bounds.size.width - size) / 2,
                                         (bounds.size.height - size) / 2,
                                         size, size)];
    stick.delegate = self;
    [vc.view addSubview:stick];

    UILabel *hint = [[UILabel alloc] initWithFrame:
                      CGRectMake(20, 80, bounds.size.width - 40, 60)];
    hint.text = @"Drag the thumb to walk. Simulated coordinates update "
                @"at ~10 Hz. Release to stop. Current speed: 1.4 m/s (walking).";
    hint.textColor = [TBTheme secondaryText];
    hint.numberOfLines = 0;
    hint.font = [UIFont systemFontOfSize:13];
    hint.textAlignment = NSTextAlignmentCenter;
    [vc.view addSubview:hint];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:TBL(@"Common.Close") forState:UIControlStateNormal];
    [close setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    close.backgroundColor = [UIColor systemGrayColor];
    close.layer.cornerRadius = 10;
    close.frame = CGRectMake(20, bounds.size.height - 100, bounds.size.width - 40, 44);
    [close addTarget:self action:@selector(dismissPresented) forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:close];

    vc.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:vc animated:YES completion:nil];

    // Lock the origin to the current simulated coordinate (or the dropped
    // pin if we haven't started yet).
    if ([LSManager isSimulating]) {
        self.joystickOrigin = [LSManager simulatedCoordinate];
    } else if (self.currentPin) {
        self.joystickOrigin = self.currentPin.coordinate;
        [LSManager startSimulationAt:self.joystickOrigin altitude:self.altitude];
    }
    self.joystickActive = YES;
    self.joystickLink = [CADisplayLink displayLinkWithTarget:self
                                                    selector:@selector(tickJoystick)];
    self.joystickLink.preferredFramesPerSecond = 10;
    [self.joystickLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)joystickDidMoveDX:(CGFloat)dx dy:(CGFloat)dy {
    self.joystickDX = dx;
    self.joystickDY = dy;
}
- (void)joystickDidRelease {
    self.joystickDX = 0;
    self.joystickDY = 0;
}

- (void)tickJoystick {
    if (!self.joystickActive) return;
    if (fabs(self.joystickDX) + fabs(self.joystickDY) < 0.01) return;
    // ~1.4 m/s walking, 10 Hz → 0.14 m per tick. 1° lat ≈ 111_000 m.
    double step = 0.14;
    double degPerMetreLat = 1.0 / 111000.0;
    double degPerMetreLng = 1.0 / (111000.0 * cos(self.joystickOrigin.latitude * M_PI / 180.0));
    self.joystickOrigin = CLLocationCoordinate2DMake(
        self.joystickOrigin.latitude  - self.joystickDY * step * degPerMetreLat,
        self.joystickOrigin.longitude + self.joystickDX * step * degPerMetreLng);
    [LSManager setCoord:self.joystickOrigin altitude:self.altitude];
    [self refreshStatus];
}

- (void)dismissPresented {
    self.joystickActive = NO;
    [self.joystickLink invalidate];
    self.joystickLink = nil;
    [self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Timer (bounce between two points)

- (void)openTimer {
    if (self.favorites.count < 2) {
        [self alert:TBL(@"LS.Timer")
            message:@"Save at least two favorites first — the timer bounces "
                    @"between the two you pick."];
        return;
    }
    UIAlertController *pickA = [UIAlertController
        alertControllerWithTitle:@"Pick A"
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    for (LSFavorite *f in self.favorites) {
        [pickA addAction:[UIAlertAction actionWithTitle:f.name
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
            CLLocationCoordinate2D A = CLLocationCoordinate2DMake(f.lat, f.lng);
            [self pickTimerBWithA:A];
        }]];
    }
    [pickA addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                              style:UIAlertActionStyleCancel handler:nil]];
    [self presentActionSheet:pickA fromView:self.quickMenu];
}

- (void)pickTimerBWithA:(CLLocationCoordinate2D)A {
    UIAlertController *pickB = [UIAlertController
        alertControllerWithTitle:@"Pick B"
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    for (LSFavorite *f in self.favorites) {
        [pickB addAction:[UIAlertAction actionWithTitle:f.name
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *a) {
            CLLocationCoordinate2D B = CLLocationCoordinate2DMake(f.lat, f.lng);
            [self askBounceIntervalWithA:A B:B];
        }]];
    }
    [pickB addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                              style:UIAlertActionStyleCancel handler:nil]];
    [self presentActionSheet:pickB fromView:self.quickMenu];
}

- (void)askBounceIntervalWithA:(CLLocationCoordinate2D)A B:(CLLocationCoordinate2D)B {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"LS.Timer")
                         message:@"Switch every N seconds"
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = @"60";
        tf.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"LS.StartSim")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        NSTimeInterval seconds = ac.textFields.firstObject.text.doubleValue;
        if (seconds < 1) seconds = 60;
        [self stopAllDrivers];
        self.bounceA = A;
        self.bounceB = B;
        self.bounceToB = NO;
        [LSManager startSimulationAt:A altitude:self.altitude];
        self.bounceTimer = [NSTimer scheduledTimerWithTimeInterval:seconds
                                                            repeats:YES
                                                              block:^(NSTimer *t) {
            self.bounceToB = !self.bounceToB;
            CLLocationCoordinate2D c = self.bounceToB ? self.bounceB : self.bounceA;
            [LSManager setCoord:c altitude:self.altitude];
            [self refreshStatus];
        }];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Altitude input

- (void)openAltitude {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"LS.Altitude")
                         message:@"Set the fake altitude (metres)"
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = [NSString stringWithFormat:@"%.0f", self.altitude];
        tf.keyboardType = UIKeyboardTypeDecimalPad;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Save")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        self.altitude = ac.textFields.firstObject.text.doubleValue;
        [self saveAltitude];
        if ([LSManager isSimulating]) {
            [LSManager setCoord:[LSManager simulatedCoordinate]
                        altitude:self.altitude];
        }
        [self refreshStatus];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Route (linear interp between favorites)

- (void)openRoute {
    if (self.favorites.count < 2) {
        [self alert:TBL(@"LS.Route")
            message:@"Save at least two favorites first — the route runs "
                    @"through them in the order you tap."];
        return;
    }
    UIAlertController *pick = [UIAlertController
        alertControllerWithTitle:TBL(@"LS.Route")
                         message:@"Tap favorites in order, then tap Start."
                  preferredStyle:UIAlertControllerStyleActionSheet];
    NSMutableArray *ordered = [NSMutableArray array];
    for (LSFavorite *f in self.favorites) {
        [pick addAction:[UIAlertAction actionWithTitle:f.name
                                                 style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *a) {
            [ordered addObject:[NSValue valueWithMKCoordinate:
                                CLLocationCoordinate2DMake(f.lat, f.lng)]];
            if (ordered.count >= 2) {
                [self askRouteSpeedWithWaypoints:ordered];
            } else {
                [self openRoute];
            }
        }]];
    }
    [pick addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                             style:UIAlertActionStyleCancel handler:nil]];
    [self presentActionSheet:pick fromView:self.quickMenu];
}

- (void)askRouteSpeedWithWaypoints:(NSArray<NSValue *> *)wp {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"LS.Route")
                         message:@"Speed in m/s (1.4 = walk, 5 = bike, 15 = drive)"
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = @"1.4";
        tf.keyboardType = UIKeyboardTypeDecimalPad;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"LS.StartSim")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self startRoute:wp speed:MAX(0.1, ac.textFields.firstObject.text.doubleValue)];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)startRoute:(NSArray<NSValue *> *)waypoints speed:(double)mps {
    [self stopAllDrivers];
    self.routeWaypoints = waypoints;
    self.routeIndex    = 0;
    self.routeSpeedMps = mps;
    CLLocationCoordinate2D start = [waypoints.firstObject MKCoordinateValue];
    [LSManager startSimulationAt:start altitude:self.altitude];
    self.routeTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                       repeats:YES
                                                         block:^(NSTimer *t) {
        [self tickRoute];
    }];
}

- (void)tickRoute {
    if (self.routeIndex + 1 >= (NSInteger)self.routeWaypoints.count) {
        [self.routeTimer invalidate];
        self.routeTimer = nil;
        return;
    }
    CLLocationCoordinate2D here = [LSManager simulatedCoordinate];
    CLLocationCoordinate2D next = [self.routeWaypoints[self.routeIndex + 1]
                                    MKCoordinateValue];
    CLLocation *a = [[CLLocation alloc] initWithLatitude:here.latitude
                                                longitude:here.longitude];
    CLLocation *b = [[CLLocation alloc] initWithLatitude:next.latitude
                                                longitude:next.longitude];
    double distance = [a distanceFromLocation:b];
    if (distance < self.routeSpeedMps) {
        [LSManager setCoord:next altitude:self.altitude];
        self.routeIndex++;
    } else {
        double fraction = self.routeSpeedMps / distance;
        CLLocationCoordinate2D step = CLLocationCoordinate2DMake(
            here.latitude  + (next.latitude  - here.latitude)  * fraction,
            here.longitude + (next.longitude - here.longitude) * fraction);
        [LSManager setCoord:step altitude:self.altitude];
    }
    [self refreshStatus];
}

#pragma mark - GPX import

- (void)openGPX {
    UIDocumentPickerViewController *pick;
    if (@available(iOS 14.0, *)) {
        pick = [[UIDocumentPickerViewController alloc]
                 initForOpeningContentTypes:@[]];
    } else {
        pick = [[UIDocumentPickerViewController alloc]
                 initWithDocumentTypes:@[@"public.xml", @"com.topografix.gpx"]
                                inMode:UIDocumentPickerModeImport];
    }
    pick.delegate = self;
    pick.allowsMultipleSelection = NO;
    [self presentViewController:pick animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
    didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;
    [url startAccessingSecurityScopedResource];
    NSData *data = [NSData dataWithContentsOfURL:url];
    [url stopAccessingSecurityScopedResource];

    NSArray *points = [self parseGPX:data];
    if (points.count < 2) {
        [self alert:TBL(@"LS.GPX")
            message:@"No trackpoints found in that GPX."];
        return;
    }
    [self askRouteSpeedWithWaypoints:points];
}

// Tiny GPX parser — looks for <trkpt lat="…" lon="…">. Good enough for
// most GPX files (OSMAnd, Strava, Komoot).
- (NSArray<NSValue *> *)parseGPX:(NSData *)data {
    NSString *xml = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!xml) return @[];
    NSMutableArray<NSValue *> *out = [NSMutableArray array];
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"<trkpt\\s+lat=\"([\\-0-9.]+)\"\\s+lon=\"([\\-0-9.]+)\""
                             options:0 error:nil];
    [re enumerateMatchesInString:xml options:0 range:NSMakeRange(0, xml.length)
                      usingBlock:^(NSTextCheckingResult *m, NSMatchingFlags flags, BOOL *stop) {
        double lat = [[xml substringWithRange:[m rangeAtIndex:1]] doubleValue];
        double lng = [[xml substringWithRange:[m rangeAtIndex:2]] doubleValue];
        [out addObject:[NSValue valueWithMKCoordinate:
                        CLLocationCoordinate2DMake(lat, lng)]];
    }];
    return out;
}

#pragma mark - App profiles

- (void)openAppProfiles {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"LS.AppProfiles")
                         message:@"Per-bundleID coordinates. Save the "
                                 @"current position under a bundle, then "
                                 @"apply it the next time you open that app."
                  preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"Save current for bundle…"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self askBundleAndSaveProfile];
    }]];
    for (NSString *bid in self.appProfiles) {
        NSDictionary *d = self.appProfiles[bid];
        NSString *label = [NSString stringWithFormat:@"%@ → %.3f, %.3f",
                           bid,
                           [d[@"lat"] doubleValue],
                           [d[@"lng"] doubleValue]];
        [ac addAction:[UIAlertAction actionWithTitle:label
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *a) {
            CLLocationCoordinate2D c = CLLocationCoordinate2DMake(
                [d[@"lat"] doubleValue], [d[@"lng"] doubleValue]);
            self.altitude = [d[@"altitude"] doubleValue];
            [self saveAltitude];
            [self dropPinAt:c name:bid];
            [LSManager startSimulationAt:c altitude:self.altitude];
            [self refreshStatus];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentActionSheet:ac fromView:self.quickMenu];
}

- (void)askBundleAndSaveProfile {
    if (!self.currentPin) {
        [self alert:TBL(@"LS.AppProfiles") message:@"Drop a pin first."];
        return;
    }
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"LS.AppProfiles")
                         message:@"Bundle ID (com.example.app)"
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"com.example.app";
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Save")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        NSString *bid = ac.textFields.firstObject.text;
        if (!bid.length) return;
        self.appProfiles[bid] = @{
            @"lat": @(self.currentPin.coordinate.latitude),
            @"lng": @(self.currentPin.coordinate.longitude),
            @"altitude": @(self.altitude),
        };
        [self saveAppProfiles];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Bookmarks

- (void)openBookmarks {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"LS.Bookmarks")
                         message:nil
                  preferredStyle:UIAlertControllerStyleActionSheet];
    [ac addAction:[UIAlertAction actionWithTitle:@"Bookmark current state"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self addBookmarkFromCurrent];
    }]];
    // Sorted newest first.
    NSArray *sorted = [self.bookmarks sortedArrayUsingComparator:
                       ^NSComparisonResult(LSBookmark *a, LSBookmark *b) {
        return b.timestamp < a.timestamp ? NSOrderedAscending : NSOrderedDescending;
    }];
    for (LSBookmark *b in sorted) {
        NSDate *d = [NSDate dateWithTimeIntervalSince1970:b.timestamp];
        NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
        fmt.dateFormat = @"MMM d HH:mm";
        NSString *label = [NSString stringWithFormat:@"%@ · %.3f, %.3f (%@)",
                           b.name, b.lat, b.lng, [fmt stringFromDate:d]];
        [ac addAction:[UIAlertAction actionWithTitle:label
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *a) {
            CLLocationCoordinate2D c = CLLocationCoordinate2DMake(b.lat, b.lng);
            self.altitude = b.altitude;
            [self saveAltitude];
            [self dropPinAt:c name:b.name];
            [LSManager startSimulationAt:c altitude:self.altitude];
            [self refreshStatus];
        }]];
    }
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentActionSheet:ac fromView:self.quickMenu];
}

- (void)addBookmarkFromCurrent {
    if (!self.currentPin && ![LSManager isSimulating]) {
        [self alert:TBL(@"LS.Bookmarks") message:@"Nothing to bookmark yet."];
        return;
    }
    CLLocationCoordinate2D c = [LSManager isSimulating]
        ? [LSManager simulatedCoordinate]
        : self.currentPin.coordinate;

    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"LS.Bookmarks")
                         message:nil
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"Name";
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Save")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        LSBookmark *b = [LSBookmark new];
        b.name      = ac.textFields.firstObject.text ?: @"Unnamed";
        b.lat       = c.latitude;
        b.lng       = c.longitude;
        b.altitude  = self.altitude;
        b.timestamp = [[NSDate date] timeIntervalSince1970];
        [self.bookmarks addObject:b];
        [self saveBookmarks];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Driver management

- (void)stopAllDrivers {
    [self.routeTimer invalidate];
    self.routeTimer = nil;
    [self.bounceTimer invalidate];
    self.bounceTimer = nil;
    self.joystickActive = NO;
    [self.joystickLink invalidate];
    self.joystickLink = nil;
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
        if (!item) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self alert:TBL(@"LS.Title") message:@"No match."];
            });
            return;
        }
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
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Common.OK")
                                           style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - CLLocationManager

- (void)locationManager:(CLLocationManager *)m
     didUpdateLocations:(NSArray<CLLocation *> *)locs {}

@end
