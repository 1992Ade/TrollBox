#import "WFMainViewController.h"
#import "TBTheme.h"
#import <SystemConfiguration/CaptiveNetwork.h>
#import <dlfcn.h>

// ============================================================================
// Saved WiFi — via the private WiFiManager C API.
//
// Previous builds queried the keychain directly (SecItemCopyMatching with
// kSecAttrAccessGroup "apple"), which returned nothing on the user's SE1 /
// 15.8.8 — the shared keychain isn't exposed to the main app's euid=501
// context, and iOS 15 moved the WiFi credential storage behind the
// WiFiManager daemon anyway.
//
// WiFiList (EthanArbuckle) uses these private C functions from the
// MobileWiFi private framework, which IS exposed when we claim the
// com.apple.wifi.manager-access entitlement:
//
//   WiFiManagerClientRef  WiFiManagerClientCreate(CFAllocatorRef, int);
//   CFArrayRef            WiFiManagerClientCopyNetworks(WiFiManagerClientRef);
//   CFStringRef           WiFiNetworkGetSSID(WiFiNetworkRef);
//   CFPropertyListRef     WiFiNetworkGetProperty(WiFiNetworkRef, CFStringRef);
//
// Networks come back as opaque refs. SSID is read directly;
// everything else (BSSID, autojoin, lastJoined, security) goes through
// WiFiNetworkGetProperty with a known key string.
// ============================================================================

// Framework path. Linking at runtime via dlopen so an entitlement-stripped
// build doesn't fail to launch when the framework isn't importable.
static NSString * const kMobileWiFiFramework =
    @"/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi";

// Known property keys used by WiFiNetworkGetProperty. Documented in the
// MobileWiFi private headers that leak via theos-sdks + WiFiList.
static NSString * const kWFPropBSSID    = @"BSSID";
static NSString * const kWFPropSecurity = @"WiFiSecurityMode";
static NSString * const kWFPropLastJoin = @"lastJoined";
static NSString * const kWFPropAutoJoin = @"AUTO_JOIN";

typedef const void * WiFiManagerClientRef;
typedef const void * WiFiNetworkRef;

typedef WiFiManagerClientRef (*WiFiManagerClientCreateFn)(CFAllocatorRef, int);
typedef CFArrayRef           (*WiFiManagerClientCopyNetworksFn)(WiFiManagerClientRef);
typedef CFStringRef          (*WiFiNetworkGetSSIDFn)(WiFiNetworkRef);
typedef CFTypeRef            (*WiFiNetworkGetPropertyFn)(WiFiNetworkRef, CFStringRef);

@interface WFNetwork : NSObject
@property (copy) NSString *ssid;
@property (copy) NSString *bssid;
@property (copy) NSString *security;
@property (strong) NSDate *lastJoined;
@property (assign) BOOL autoJoin;
@end
@implementation WFNetwork
@end

@interface WFMainViewController () <UITableViewDataSource, UITableViewDelegate,
                                      UISearchBarDelegate>
@property (strong, nonatomic) UITableView *table;
@property (strong, nonatomic) UISearchBar *searchBar;
@property (strong, nonatomic) UILabel *statusLabel;
@property (strong, nonatomic) NSArray<WFNetwork *> *allNetworks;
@property (strong, nonatomic) NSArray<WFNetwork *> *filteredNetworks;
@property (copy, nonatomic)   NSString *currentSSID;

// Resolved framework symbols. Nil when the framework couldn't load or
// a symbol isn't exported on this iOS version.
@property (assign, nonatomic) WiFiManagerClientCreateFn fnCreate;
@property (assign, nonatomic) WiFiManagerClientCopyNetworksFn fnCopy;
@property (assign, nonatomic) WiFiNetworkGetSSIDFn fnGetSSID;
@property (assign, nonatomic) WiFiNetworkGetPropertyFn fnGetProperty;
@end

@implementation WFMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = @"Saved WiFi";

    [self loadMobileWiFiSymbols];
    [self buildUI];
    [self refreshNetworks];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self refreshNetworks];
}

#pragma mark - UI

- (void)buildUI {
    CGRect b = self.view.bounds;

    self.searchBar = [[UISearchBar alloc] initWithFrame:
                       CGRectMake(0, 100, b.size.width, 44)];
    self.searchBar.delegate = self;
    self.searchBar.placeholder = @"Search SSID…";
    self.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    self.searchBar.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:self.searchBar];

    self.statusLabel = [[UILabel alloc] initWithFrame:
                         CGRectMake(14, 148, b.size.width - 28, 24)];
    self.statusLabel.font = [UIFont systemFontOfSize:12];
    self.statusLabel.textColor = [TBTheme secondaryText];
    self.statusLabel.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.view addSubview:self.statusLabel];

    self.table = [[UITableView alloc] initWithFrame:
                   CGRectMake(0, 176, b.size.width, b.size.height - 176)];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.table.backgroundColor = [TBTheme background];
    self.table.dataSource = self;
    self.table.delegate = self;
    [self.view addSubview:self.table];

    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh
                                                       target:self
                                                       action:@selector(refreshNetworks)];
}

#pragma mark - Symbol loading

- (void)loadMobileWiFiSymbols {
    void *handle = dlopen([kMobileWiFiFramework fileSystemRepresentation],
                           RTLD_LAZY);
    if (!handle) {
        NSLog(@"[TrollBox/WiFi] dlopen MobileWiFi failed: %s", dlerror());
        return;
    }
    self.fnCreate      = (WiFiManagerClientCreateFn)dlsym(handle, "WiFiManagerClientCreate");
    self.fnCopy        = (WiFiManagerClientCopyNetworksFn)dlsym(handle, "WiFiManagerClientCopyNetworks");
    self.fnGetSSID     = (WiFiNetworkGetSSIDFn)dlsym(handle, "WiFiNetworkGetSSID");
    self.fnGetProperty = (WiFiNetworkGetPropertyFn)dlsym(handle, "WiFiNetworkGetProperty");
}

- (BOOL)symbolsReady {
    return self.fnCreate && self.fnCopy && self.fnGetSSID;
}

#pragma mark - Query

- (void)refreshNetworks {
    self.currentSSID = [self fetchCurrentSSID];

    if (![self symbolsReady]) {
        self.statusLabel.text = @"MobileWiFi framework unavailable — "
                                 @"check wifi.manager-access entitlement.";
        self.statusLabel.textColor = [UIColor systemOrangeColor];
        self.allNetworks = @[];
        self.filteredNetworks = @[];
        [self.table reloadData];
        return;
    }

    WiFiManagerClientRef client = self.fnCreate(kCFAllocatorDefault, 0);
    if (!client) {
        self.statusLabel.text = @"WiFiManagerClientCreate returned NULL.";
        self.statusLabel.textColor = [UIColor systemRedColor];
        self.allNetworks = @[];
        self.filteredNetworks = @[];
        [self.table reloadData];
        return;
    }

    CFArrayRef raw = self.fnCopy(client);
    NSMutableArray<WFNetwork *> *out = [NSMutableArray array];
    if (raw) {
        CFIndex n = CFArrayGetCount(raw);
        for (CFIndex i = 0; i < n; i++) {
            WiFiNetworkRef net = CFArrayGetValueAtIndex(raw, i);
            if (!net) continue;
            WFNetwork *w = [WFNetwork new];

            CFStringRef ssid = self.fnGetSSID(net);
            if (ssid) w.ssid = (__bridge NSString *)ssid;

            if (self.fnGetProperty) {
                CFTypeRef bssid = self.fnGetProperty(net, (__bridge CFStringRef)kWFPropBSSID);
                if (bssid && CFGetTypeID(bssid) == CFStringGetTypeID()) {
                    w.bssid = (__bridge NSString *)bssid;
                }
                CFTypeRef sec = self.fnGetProperty(net, (__bridge CFStringRef)kWFPropSecurity);
                if (sec && CFGetTypeID(sec) == CFStringGetTypeID()) {
                    w.security = (__bridge NSString *)sec;
                }
                CFTypeRef lj = self.fnGetProperty(net, (__bridge CFStringRef)kWFPropLastJoin);
                if (lj && CFGetTypeID(lj) == CFDateGetTypeID()) {
                    w.lastJoined = (__bridge NSDate *)lj;
                }
                CFTypeRef aj = self.fnGetProperty(net, (__bridge CFStringRef)kWFPropAutoJoin);
                if (aj && CFGetTypeID(aj) == CFBooleanGetTypeID()) {
                    w.autoJoin = CFBooleanGetValue((CFBooleanRef)aj);
                }
            }
            if (w.ssid.length) [out addObject:w];
        }
        CFRelease(raw);
    }
    if (client) CFRelease(client);

    [out sortUsingComparator:^NSComparisonResult(WFNetwork *a, WFNetwork *b) {
        return [a.ssid caseInsensitiveCompare:b.ssid];
    }];

    self.allNetworks      = out;
    self.filteredNetworks = out;
    self.statusLabel.text = [NSString stringWithFormat:
        @"%lu saved · currently on: %@",
        (unsigned long)out.count, self.currentSSID ?: @"not connected"];
    self.statusLabel.textColor = [TBTheme secondaryText];
    [self.table reloadData];
}

- (NSString *)fetchCurrentSSID {
    CFArrayRef ifs = CNCopySupportedInterfaces();
    if (!ifs) return nil;
    NSString *ssid = nil;
    for (CFIndex i = 0; i < CFArrayGetCount(ifs); i++) {
        CFStringRef name = CFArrayGetValueAtIndex(ifs, i);
        CFDictionaryRef info = CNCopyCurrentNetworkInfo(name);
        if (info) {
            NSString *s = (__bridge NSString *)
                          CFDictionaryGetValue(info, kCNNetworkInfoKeySSID);
            if (s) ssid = s;
            CFRelease(info);
        }
    }
    CFRelease(ifs);
    return ssid;
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 1; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return MAX((NSInteger)self.filteredNetworks.count, 1);
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleSubtitle
                             reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];

    if (self.filteredNetworks.count == 0) {
        cell.textLabel.text = @"No saved networks";
        cell.textLabel.textColor = [TBTheme secondaryText];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    WFNetwork *w = self.filteredNetworks[ip.row];
    BOOL isCurrent = [w.ssid isEqualToString:self.currentSSID];
    cell.textLabel.text = isCurrent
        ? [@"● " stringByAppendingString:w.ssid]
        : w.ssid;
    cell.textLabel.textColor = isCurrent
        ? [UIColor systemGreenColor] : [TBTheme primaryText];

    NSMutableArray *bits = [NSMutableArray array];
    if (w.security.length) [bits addObject:w.security];
    if (w.bssid.length)    [bits addObject:w.bssid];
    if (w.autoJoin)        [bits addObject:@"auto-join"];
    cell.detailTextLabel.text = [bits componentsJoinedByString:@"  ·  "];
    cell.detailTextLabel.numberOfLines = 2;
    return cell;
}

#pragma mark - Search

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text {
    if (text.length == 0) {
        self.filteredNetworks = self.allNetworks;
    } else {
        NSPredicate *p = [NSPredicate predicateWithFormat:
                          @"ssid CONTAINS[cd] %@", text];
        self.filteredNetworks = [self.allNetworks filteredArrayUsingPredicate:p];
    }
    [self.table reloadData];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

@end
