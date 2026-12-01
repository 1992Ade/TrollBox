#import "WFMainViewController.h"
#import "TBTheme.h"
#import "TBL10n.h"
#import <CoreImage/CoreImage.h>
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
// WiFiList (EthanArbuckle; TrollStore build from Mikasa-san/TrollStore-Apps)
// uses these private C functions from the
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
// 2.1.0 — the WiFiList functions that read the password and the type
// (strings from WiFiList.ipa: _WiFiNetworkCopyPassword, _WiFiNetworkIsWPA/WEP/EAP).
typedef CFStringRef          (*WiFiNetworkCopyPasswordFn)(WiFiNetworkRef);
typedef Boolean              (*WiFiNetworkIsFn)(WiFiNetworkRef);
// WiFiList's forget path: WiFiManagerClientRemoveNetwork(client, network).
typedef void                 (*WiFiManagerClientRemoveNetworkFn)(WiFiManagerClientRef, WiFiNetworkRef);
typedef CFStringRef          (*WiFiNetworkGetSSIDFn2)(WiFiNetworkRef);

// Forgets the saved network whose SSID matches `ssid`. Returns YES if a
// matching network was found and removed. Opens its own MobileWiFi client
// so the detail screen doesn't depend on the list controller's dlsyms.
static BOOL TBWiFiForgetNetworkNamed(NSString *ssid) {
    if (!ssid.length) return NO;
    void *h = dlopen("/System/Library/Frameworks/MobileWiFi.framework/MobileWiFi", RTLD_LAZY);
    if (!h) h = dlopen("/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi", RTLD_LAZY);
    if (!h) return NO;
    WiFiManagerClientCreateFn create = (WiFiManagerClientCreateFn)dlsym(h, "WiFiManagerClientCreate");
    WiFiManagerClientCopyNetworksFn copy = (WiFiManagerClientCopyNetworksFn)dlsym(h, "WiFiManagerClientCopyNetworks");
    WiFiNetworkGetSSIDFn2 getSSID = (WiFiNetworkGetSSIDFn2)dlsym(h, "WiFiNetworkGetSSID");
    WiFiManagerClientRemoveNetworkFn remove = (WiFiManagerClientRemoveNetworkFn)dlsym(h, "WiFiManagerClientRemoveNetwork");
    if (!create || !copy || !getSSID || !remove) return NO;
    WiFiManagerClientRef client = create(kCFAllocatorDefault, 0);
    if (!client) return NO;
    BOOL removed = NO;
    CFArrayRef nets = copy(client);
    if (nets) {
        for (CFIndex i = 0; i < CFArrayGetCount(nets); i++) {
            WiFiNetworkRef net = CFArrayGetValueAtIndex(nets, i);
            CFStringRef s = getSSID(net);
            if (s && [ssid isEqualToString:(__bridge NSString *)s]) {
                remove(client, net);
                removed = YES;
            }
        }
        CFRelease(nets);
    }
    CFRelease(client);
    return removed;
}

@interface WFNetwork : NSObject
@property (copy) NSString *ssid;
@property (copy) NSString *bssid;
@property (copy) NSString *security;
@property (strong) NSDate *lastJoined;
@property (assign) BOOL autoJoin;
@property (copy) NSString *password;   // nil when none / not readable
@property (copy) NSString *type;       // WPA / WEP / EAP / nopass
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
@property (assign, nonatomic) WiFiNetworkCopyPasswordFn fnCopyPassword;
@property (assign, nonatomic) WiFiNetworkIsFn fnIsWPA, fnIsWEP, fnIsEAP;
@end

// ============================================================================
// Network detail — port of WiFiList's Network Info / Share screen:
// SSID, password (copy), QR code ("WIFI:S:…;T:…;P:…;H:…;;" via
// CIQRCodeGenerator) and the share sheet. Enterprise networks can't be
// shared (same as WiFiList).
// ============================================================================
@interface WFDetailViewController : UITableViewController
@property (strong) WFNetwork *network;
@property (strong) UIImage *qrImage;
@end

@implementation WFDetailViewController

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (BOOL)isEAP { return [self.network.type isEqualToString:@"EAP"]; }

static NSString *WFEscape(NSString *s) {
    NSMutableString *m = [NSMutableString string];
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c == '\\' || c == ';' || c == ',' || c == ':' || c == '"') [m appendString:@"\\"];
        [m appendFormat:@"%C", c];
    }
    return m;
}

- (NSString *)qrMessage {
    return [NSString stringWithFormat:@"WIFI:S:%@;T:%@;P:%@;H:%@;;",
            WFEscape(self.network.ssid ?: @""), self.network.type ?: @"nopass",
            WFEscape(self.network.password ?: @""), @"false"];
}

- (UIImage *)makeQR {
    CIFilter *f = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    [f setValue:[[self qrMessage] dataUsingEncoding:NSUTF8StringEncoding] forKey:@"inputMessage"];
    [f setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *img = [f.outputImage imageByApplyingTransform:CGAffineTransformMakeScale(10, 10)];
    if (!img) return nil;
    CIContext *ctx = [CIContext context];
    CGImageRef cg = [ctx createCGImage:img fromRect:img.extent];
    if (!cg) return nil;
    UIImage *out = [UIImage imageWithCGImage:cg];
    CGImageRelease(cg);
    return out;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.network.ssid;
    [TBTheme applyToViewController:self];
    self.tableView.backgroundColor = [TBTheme background];
    if (![self isEAP]) self.qrImage = [self makeQR];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction
                                                      target:self action:@selector(share)];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? 3 : 1; }

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return TBL(@"Network Info");
    if (s == 1) return TBL(@"Share WiFi Network");
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) return TBL(@"Tap the password to copy it.");
    if (s == 1) return [self isEAP] ? TBL(@"Sharing Enterprise networks is not supported") : nil;
    return TBL(@"Removes this network from the saved list. If iCloud Keychain is on, it may come back from your other Apple devices.");
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    return (ip.section == 1 && self.qrImage) ? 260 : UITableViewAutomaticDimension;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (ip.section == 0) {
        if (ip.row == 0) { cell.textLabel.text = TBL(@"SSID"); cell.detailTextLabel.text = self.network.ssid; }
        else if (ip.row == 1) {
            cell.textLabel.text = TBL(@"Password");
            cell.detailTextLabel.text = self.network.password.length ? self.network.password
                : ([self.network.type isEqualToString:@"nopass"] ? TBL(@"(open network)") : TBL(@"(not available)"));
            cell.detailTextLabel.numberOfLines = 0;
            if (self.network.password.length) cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        } else { cell.textLabel.text = TBL(@"Security"); cell.detailTextLabel.text = self.network.type; }
        return cell;
    }
    if (ip.section == 2) {
        cell.textLabel.text = TBL(@"Delete this network");
        cell.textLabel.textColor = [UIColor systemRedColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        return cell;
    }
    if (self.qrImage) {
        UIImageView *iv = [[UIImageView alloc] initWithImage:self.qrImage];
        iv.contentMode = UIViewContentModeScaleAspectFit;
        iv.layer.magnificationFilter = kCAFilterNearest;
        iv.frame = CGRectMake(0, 10, tv.bounds.size.width - 40, 240);
        iv.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [cell.contentView addSubview:iv];
    } else {
        cell.textLabel.text = TBL(@"Sharing Enterprise networks is not supported");
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 2) { [self confirmDelete]; return; }
    if (ip.section == 0 && ip.row == 1 && self.network.password.length) {
        [UIPasteboard generalPasteboard].string = self.network.password;
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:TBL(@"Copied") message:nil
                                                             preferredStyle:UIAlertControllerStyleAlert];
        [self presentViewController:ac animated:YES completion:^{
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                [ac dismissViewControllerAnimated:YES completion:nil];
            });
        }];
    }
}

- (void)confirmDelete {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBLF(@"Delete \"%@\"?", self.network.ssid ?: @"")
                         message:TBL(@"This removes the network from the saved list.")
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Delete") style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *a) {
        BOOL ok = TBWiFiForgetNetworkNamed(self.network.ssid);
        if (ok) {
            [self.navigationController popViewControllerAnimated:YES];
        } else {
            UIAlertController *e = [UIAlertController alertControllerWithTitle:TBL(@"Delete failed")
                message:TBL(@"The network couldn't be removed. It may need an active Wi-Fi connection.")
                preferredStyle:UIAlertControllerStyleAlert];
            [e addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:e animated:YES completion:nil];
        }
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)share {
    if ([self isEAP]) return;
    NSMutableArray *items = [NSMutableArray array];
    [items addObject:[NSString stringWithFormat:@"WiFi: %@\n%@: %@", self.network.ssid,
                      TBL(@"Password"), self.network.password ?: @"—"]];
    if (self.qrImage) [items addObject:self.qrImage];
    UIActivityViewController *av = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    av.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItem;
    [self presentViewController:av animated:YES completion:nil];
}

@end

@implementation WFMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = TBL(@"Saved WiFi");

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
    self.searchBar.placeholder = TBL(@"Search SSID…");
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
    self.fnCopyPassword = (WiFiNetworkCopyPasswordFn)dlsym(handle, "WiFiNetworkCopyPassword");
    self.fnIsWPA = (WiFiNetworkIsFn)dlsym(handle, "WiFiNetworkIsWPA");
    self.fnIsWEP = (WiFiNetworkIsFn)dlsym(handle, "WiFiNetworkIsWEP");
    self.fnIsEAP = (WiFiNetworkIsFn)dlsym(handle, "WiFiNetworkIsEAP");
}

- (BOOL)symbolsReady {
    return self.fnCreate && self.fnCopy && self.fnGetSSID;
}

#pragma mark - Query

- (void)refreshNetworks {
    self.currentSSID = [self fetchCurrentSSID];

    if (![self symbolsReady]) {
        self.statusLabel.text = TBL(@"MobileWiFi framework unavailable — "
                                 @"check wifi.manager-access entitlement.");
        self.statusLabel.textColor = [UIColor systemOrangeColor];
        self.allNetworks = @[];
        self.filteredNetworks = @[];
        [self.table reloadData];
        return;
    }

    WiFiManagerClientRef client = self.fnCreate(kCFAllocatorDefault, 0);
    if (!client) {
        self.statusLabel.text = TBL(@"WiFiManagerClientCreate returned NULL.");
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
            if (self.fnIsEAP && self.fnIsEAP(net))      w.type = @"EAP";
            else if (self.fnIsWPA && self.fnIsWPA(net)) w.type = @"WPA";
            else if (self.fnIsWEP && self.fnIsWEP(net)) w.type = @"WEP";
            else                                        w.type = @"nopass";
            if (self.fnCopyPassword && ![w.type isEqualToString:@"nopass"]) {
                CFStringRef pw = self.fnCopyPassword(net);
                if (pw) w.password = CFBridgingRelease(pw);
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
        cell.textLabel.text = TBL(@"No saved networks");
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
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (self.filteredNetworks.count == 0) return;
    WFDetailViewController *vc = [[WFDetailViewController alloc] init];
    vc.network = self.filteredNetworks[ip.row];
    [self.navigationController pushViewController:vc animated:YES];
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
