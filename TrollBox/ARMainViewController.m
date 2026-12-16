#import "TBCompat.h"
#import "ARMainViewController.h"
#import "ARIPAPatcher.h"
#import <SystemConfiguration/SystemConfiguration.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#import "TBTheme.h"
#import "TBL10n.h"

// ============================================================================
// Private StoreKitUI classes (StoreKitUI.framework). Same signatures as
// Muffinstore's MFSRootViewController. Entitlement needed:
// com.apple.itunesstored.private.
// ============================================================================
@interface SKUIItemStateCenter : NSObject
+ (id)defaultCenter;
- (id)_newPurchasesWithItems:(id)items;
- (void)_performPurchases:(id)purchases
         hasBundlePurchase:(BOOL)purchase
         withClientContext:(id)context
           completionBlock:(id)block;
@end
@interface SKUIItem : NSObject
- (id)initWithLookupDictionary:(id)dict;
@end
@interface SKUIItemOffer : NSObject
- (id)initWithLookupDictionary:(id)dict;
@end
@interface SKUIClientContext : NSObject
+ (id)defaultContext;
@end

@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString*)identifier;
@property (readonly) NSString *bundleIdentifier;
@property (readonly) NSString *localizedName;
@end
@interface LSApplicationWorkspace : NSObject
+ (id)defaultWorkspace;
- (NSArray *)allApplications;
@end

// ============================================================================
// Version picker — every version from the catalog, newest first, one
// colour (2.1.0: no compatibility guessing — Apple decides at download).
// ============================================================================

@class ARVersionPickerVC;
@protocol ARVersionPickerDelegate <NSObject>
- (void)versionPicker:(ARVersionPickerVC *)vc didPickVersionID:(long long)vid
          bundleString:(NSString *)bundleString;
@end

@interface ARVersionPickerVC : UITableViewController
@property (copy) NSArray<NSDictionary *> *versions;   // sorted newest-first
@property (weak) id<ARVersionPickerDelegate> delegate;
@end

@implementation ARVersionPickerVC

- (instancetype)init {
    if ((self = [super initWithStyle:TBInsetGroupedStyle()])) {}
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TBL(@"Pick a version");
    [TBTheme applyToViewController:self];
    self.tableView.backgroundColor = [TBTheme background];
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                       target:self
                                                       action:@selector(didCancel)];
}

- (void)didCancel {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    return self.versions.count;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return TBL(@"Tap a version to download it from the App Store. If the version needs a newer iOS, the App Store may refuse it or serve another version.");
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1
                                                   reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    NSDictionary *v = self.versions[ip.row];
    cell.textLabel.text = v[@"bundle_version"] ?: @"?";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@", v[@"external_identifier"] ?: @""];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSDictionary *v = self.versions[ip.row];
    [self.delegate versionPicker:self
                didPickVersionID:[v[@"external_identifier"] longLongValue]
                    bundleString:v[@"bundle_version"] ?: @"?"];
}

@end

// ============================================================================
// Main AppRepack VC
// ============================================================================

@interface ARMainViewController () <ARVersionPickerDelegate, UIDocumentPickerDelegate>
@property (strong) NSArray *installedApps;
@property (strong) UIAlertController *progressAlert;
@property (copy)   NSString *pendingPatchMinVersion;  // for the Files patcher flow
@end

@implementation ARMainViewController

- (instancetype)init {
    if ((self = [super initWithStyle:TBInsetGroupedStyle()])) {
    }
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = TBL(@"AppRepack");
    [TBTheme applyToViewController:self];
    self.tableView.backgroundColor = self.view.backgroundColor;
    [self loadInstalledApps];
}

- (void)loadInstalledApps {
    Class ws = NSClassFromString(@"LSApplicationWorkspace");
    if (!ws) { self.installedApps = @[]; return; }
    id workspace = [ws performSelector:@selector(defaultWorkspace)];
    NSArray *apps = [workspace performSelector:@selector(allApplications)];
    NSMutableArray *user = [NSMutableArray array];
    for (id a in apps) {
        NSString *type = [a performSelector:@selector(applicationType)];
        if (![type isEqualToString:@"User"]) continue;
        [user addObject:a];
    }
    [user sortUsingComparator:^NSComparisonResult(id a, id b) {
        NSString *na = [a performSelector:@selector(localizedName)];
        NSString *nb = [b performSelector:@selector(localizedName)];
        return [na localizedCaseInsensitiveCompare:nb];
    }];
    self.installedApps = user;
}

#pragma mark - Table

// 0: Preamble (info card)
// 1: Start from AppStore URL
// 2: Patch an existing IPA from Files
// 3: Installed apps

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }

// 0: preamble card
// 1: Start from AppStore URL
// 2: Installed apps
// 3: Patch an existing IPA (moved to the bottom) + success-rate note
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 2) return MAX((NSInteger)self.installedApps.count, 1);
    return 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 1) return TBL(@"Start from AppStore URL");
    if (s == 2) return TBL(@"Installed apps");
    if (s == 3) return TBL(@"Patch an existing IPA");
    return nil;
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 0) {
        return TBL(@"Port of Muffinstore (mineek) + MinimumOSVersion patcher. Uses iOS's native Store download flow (SKUIItemStateCenter) via your active Apple ID session — TrollBox never sees your password. Version history from apis.bilin.eu.org.");
    }
    if (s == 2) return TBL(@"Tap an installed app to see its version history.");
    if (s == 3) {
        return TBL(@"Pick a .ipa already on your device (Files → Downloads). TrollBox patches its MinimumOSVersion and shares the result to TrollStore for install.\n\nRealistic success rates after a MinimumOSVersion patch (for apps 1 iOS major above):\n  • WebView wrappers (Instagram, X, banking…) : ~95 %\n  • UIKit classics                             : ~60 %\n  • Recent SwiftUI                             : ~30 %\n  • Games / AR / Core ML                       : ~10 %\n  • Apple system apps                          :   ~0 %\n2 majors above: divide by three. 3+ above: forget it.");
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleSubtitle
                             reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.textLabel.textColor = [TBTheme primaryText];
    cell.detailTextLabel.textColor = [TBTheme secondaryText];

    if (ip.section == 0) {
        cell.textLabel.text = TBL(@"📦  AppRepack · install older or newer app versions");
        cell.textLabel.textColor = [TBTheme primaryText];
        cell.textLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
        cell.detailTextLabel.text = TBL(@"Add to purchases, then pick a version. Patch an IPA at the bottom.");
        cell.detailTextLabel.numberOfLines = 0;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    if (ip.section == 1) {
        cell.textLabel.text = TBL(@"Enter AppStore URL…");
        cell.textLabel.textColor = [UIColor systemBlueColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        return cell;
    }
    if (ip.section == 3) {
        cell.textLabel.text = TBL(@"Pick .ipa from Files…");
        cell.textLabel.textColor = [UIColor systemMintColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        return cell;
    }
    // Section 2 — installed apps
    if (self.installedApps.count == 0) {
        cell.textLabel.text = TBL(@"No user apps installed");
        cell.textLabel.textColor = [TBTheme secondaryText];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
    } else {
        id app = self.installedApps[ip.row];
        NSString *name = [app performSelector:@selector(localizedName)];
        NSString *ver = [app respondsToSelector:@selector(shortVersionString)]
                        ? [app performSelector:@selector(shortVersionString)] : nil;
        cell.textLabel.text = ver.length
            ? [NSString stringWithFormat:@"%@ (%@)", name, ver] : name;
        cell.detailTextLabel.text = [app performSelector:@selector(bundleIdentifier)];
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1) { [self promptForURL]; return; }
    if (ip.section == 3) { [self pickIPAFromFiles]; return; }
    if (ip.section == 2) {
        if (self.installedApps.count == 0) return;
        id app = self.installedApps[ip.row];
        NSString *bid = [app performSelector:@selector(bundleIdentifier)];
        [self lookupBundleID:bid];
    }
}

#pragma mark - URL flow

- (void)promptForURL {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"AppStore URL")
                         message:TBL(@"Paste the App Store link to the app you "
                                 @"want an older or newer version of.")
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = TBL(@"https://apps.apple.com/app/idXXXXXXXXX");
        f.autocapitalizationType = UITextAutocapitalizationTypeNone;
        f.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Continue")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        NSString *link = ac.textFields.firstObject.text;
        long long trackId = [self parseTrackIdFromURL:link];
        if (trackId == 0) {
            [self alert:TBL(@"Invalid link") message:TBL(@"Couldn't find an id parameter.")];
            return;
        }
        [self fetchVersionsForTrackId:trackId];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (long long)parseTrackIdFromURL:(NSString *)link {
    NSRange r = [link rangeOfString:@"/id"];
    if (r.location == NSNotFound) return 0;
    NSString *tail = [link substringFromIndex:NSMaxRange(r)];
    return [tail longLongValue];
}

- (void)lookupBundleID:(NSString *)bid {
    [self showProgress:TBL(@"Looking up on iTunes…")];
    NSString *urlStr = [NSString stringWithFormat:
        @"https://itunes.apple.com/lookup?bundleId=%@&limit=1&media=software", bid];
    NSURLSessionDataTask *t = [[NSURLSession sharedSession] dataTaskWithURL:[NSURL URLWithString:urlStr]
        completionHandler:^(NSData *data, NSURLResponse *r, NSError *err) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self dismissProgressAnimated:YES completion:^{
                    if (err || !data) {
                        [self alert:TBL(@"Lookup failed")
                            message:err.localizedDescription ?: TBL(@"empty response")];
                        return;
                    }
                    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data
                                                                          options:0 error:nil];
                    NSArray *results = json[@"results"];
                    if (results.count == 0) {
                        [self alert:TBL(@"No match")
                            message:TBL(@"iTunes doesn't know this bundle ID.")];
                        return;
                    }
                    long long trackId = [results.firstObject[@"trackId"] longLongValue];
                    [self fetchVersionsForTrackId:trackId];
                }];
            });
        }];
    [t resume];
}

// Same choices as MuffinStore's prompt ("Get all versions from server" /
// "Enter version ID manually"), plus TrollBox's "Add to purchases".
- (void)fetchVersionsForTrackId:(long long)trackId {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"What do you want to do?")
                         message:[NSString stringWithFormat:@"App ID %lld", trackId]
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Add to purchases")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self addToPurchases:trackId];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Choose a version (server list)")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self fetchCatalogForTrackId:trackId];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Enter version ID manually")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [self promptForVersionId:trackId];
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

// "Add to purchases": requests a very old version (ID 1 — the manual
// trick) only so the App Store records the app as obtained by this Apple
// ID. Afterwards the App Store page offers the last version compatible
// with this iOS, even for apps whose current version requires a newer iOS.
- (void)addToPurchases:(long long)trackId {
    [self downloadTrack:trackId version:1 completion:^{
        UIAlertController *ac = [UIAlertController
            alertControllerWithTitle:TBL(@"Request sent")
                             message:TBL(@"The app should now be in your purchases. Open its App Store page: the App Store will offer the last version compatible with your iOS. If a download started in the background, you can let it finish or cancel it.")
                      preferredStyle:UIAlertControllerStyleAlert];
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Open App Store page")
                                               style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *x) {
            NSURL *u = [NSURL URLWithString:[NSString stringWithFormat:@"itms-apps://apps.apple.com/app/id%lld", trackId]];
            [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
        }]];
        [self presentViewController:ac animated:YES completion:nil];
    }];
}

- (void)promptForVersionId:(long long)trackId {
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBL(@"Version ID")
                         message:TBL(@"Enter the App Store version ID (external identifier). 1 = oldest possible.")
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"1";
        f.keyboardType = UIKeyboardTypeNumberPad;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Download") style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        long long vid = ac.textFields.firstObject.text.longLongValue;
        if (vid <= 0) { [self alert:TBL(@"Invalid version ID") message:@""]; return; }
        [self downloadTrack:trackId version:vid completion:nil];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)fetchCatalogForTrackId:(long long)trackId {
    [self showProgress:TBL(@"Fetching version history…")];
    NSString *histURL = [NSString stringWithFormat:@"https://apis.bilin.eu.org/history/%lld", trackId];
    [[[NSURLSession sharedSession] dataTaskWithURL:[NSURL URLWithString:histURL]
      completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSArray *catalog = nil;
        if (!e && d) {
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:d options:0 error:nil];
            if ([json isKindOfClass:[NSDictionary class]]) catalog = json[@"data"];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self dismissProgressAnimated:YES completion:^{
                if (![catalog isKindOfClass:[NSArray class]] || catalog.count == 0) {
                    // Empty list happens: fall back to manual entry / Add to purchases.
                    UIAlertController *ac = [UIAlertController
                        alertControllerWithTitle:TBL(@"No version list")
                                         message:TBL(@"The version server has nothing for this app. You can still add it to your purchases or enter a version ID manually.")
                                  preferredStyle:UIAlertControllerStyleAlert];
                    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Add to purchases") style:UIAlertActionStyleDefault
                                                         handler:^(UIAlertAction *x) { [self addToPurchases:trackId]; }]];
                    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Enter version ID manually") style:UIAlertActionStyleDefault
                                                         handler:^(UIAlertAction *x) { [self promptForVersionId:trackId]; }]];
                    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
                    [self presentViewController:ac animated:YES completion:nil];
                    return;
                }
                NSArray *sorted = [catalog sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                    return [[b[@"bundle_version"] description] compare:[a[@"bundle_version"] description]
                                                               options:NSNumericSearch];
                }];
                ARVersionPickerVC *picker = [[ARVersionPickerVC alloc] init];
                picker.versions = sorted;
                picker.delegate = self;
                objc_setAssociatedObject(picker, "trackId", @(trackId), OBJC_ASSOCIATION_RETAIN);
                UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
                nav.modalPresentationStyle = UIModalPresentationFormSheet;
                [self presentViewController:nav animated:YES completion:nil];
            }];
        });
    }] resume];
}

#pragma mark - ARVersionPickerDelegate

- (void)versionPicker:(ARVersionPickerVC *)vc didPickVersionID:(long long)vid
          bundleString:(NSString *)bundleString {
    NSNumber *tid = objc_getAssociatedObject(vc, "trackId");
    [vc dismissViewControllerAnimated:YES completion:^{
        [self downloadTrack:tid.longLongValue version:vid completion:nil];
    }];
}

#pragma mark - Store download (SKUIItemStateCenter path)

// Same request as MuffinStore's downloadAppWithAppId:versionId:
// (needs the com.apple.itunesstored.private entitlement).
- (void)downloadTrack:(long long)trackId version:(long long)versionId
           completion:(void (^_Nullable)(void))completion {
    [self showProgress:TBL(@"Sending App Store request…")];
    NSString *adamId = [NSString stringWithFormat:@"%lld", trackId];
    NSString *pricingParameters = @"pricingParameter";
    NSString *appExtVrsId = [NSString stringWithFormat:@"%lld", versionId];
    NSString *installed = @"0";
    NSString *offer;
    if (versionId == 0) {
        offer = [NSString stringWithFormat:@"productType=C&price=0&salableAdamId=%@&pricingParameters=%@&clientBuyId=1&installed=%@&trolled=1",
                 adamId, pricingParameters, installed];
    } else {
        offer = [NSString stringWithFormat:@"productType=C&price=0&salableAdamId=%@&pricingParameters=%@&appExtVrsId=%@&clientBuyId=1&installed=%@&trolled=1",
                 adamId, pricingParameters, appExtVrsId, installed];
    }

    Class itemC   = NSClassFromString(@"SKUIItem");
    Class offerC  = NSClassFromString(@"SKUIItemOffer");
    Class ctrC    = NSClassFromString(@"SKUIItemStateCenter");
    Class ctxC    = NSClassFromString(@"SKUIClientContext");
    if (!itemC || !offerC || !ctrC || !ctxC) {
        [self dismissProgressAnimated:YES completion:^{
            [self alert:TBL(@"StoreKitUI missing")
                message:TBL(@"Private SKUI* classes aren't exposed in this build.")];
        }];
        return;
    }

    SKUIItemOffer *so = [[offerC alloc] initWithLookupDictionary:@{ @"buyParams": offer }];
    SKUIItem *item = [[itemC alloc] initWithLookupDictionary:@{ @"_itemOffer": adamId }];
    [item setValue:so forKey:@"_itemOffer"];
    [item setValue:@"iosSoftware" forKey:@"_itemKindString"];
    if (versionId != 0) [item setValue:@(versionId) forKey:@"_versionIdentifier"];

    SKUIItemStateCenter *center = [ctrC performSelector:@selector(defaultCenter)];
    NSArray *items = @[item];
    [center _performPurchases:[center _newPurchasesWithItems:items]
             hasBundlePurchase:NO
             withClientContext:[ctxC performSelector:@selector(defaultContext)]
               completionBlock:^(id result) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self dismissProgressAnimated:YES completion:^{
                if (completion) { completion(); return; }
                [self alert:TBL(@"Request sent")
                    message:TBL(@"The App Store download runs in the background — watch the app icon on the Home Screen.")];
            }];
        });
    }];
}

#pragma mark - Patch IPA from Files

- (void)pickIPAFromFiles {
    NSArray *types;
    if (@available(iOS 14.0, *)) {
        types = @[ [UTType typeWithFilenameExtension:@"ipa"] ?: UTTypeData ];
        UIDocumentPickerViewController *dp =
            [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types
                                                                    asCopy:YES];
        dp.delegate = self;
        [self presentViewController:dp animated:YES completion:nil];
    } else {
        // iOS 12/13 (ios12 build): pre-UTType document picker, import a copy.
        UIDocumentPickerViewController *dp =
            [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[ @"public.data", @"com.apple.itunes.ipa" ]
                                                                   inMode:UIDocumentPickerModeImport];
        dp.delegate = self;
        [self presentViewController:dp animated:YES completion:nil];
    }
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller
   didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *url = urls.firstObject;
    if (!url) return;

    // Read current version first, so the "new version" dialog shows context.
    NSError *err = nil;
    NSString *current = [ARIPAPatcher minimumOSVersionOfIPAAtPath:url.path error:&err];
    NSString *device = [UIDevice currentDevice].systemVersion;
    NSString *msg = TBLF(@"Current MinimumOSVersion: %@\nYour iOS: %@\n\n"
                      @"Patch to:",
                      current ?: TBL(@"(unknown)"), device);

    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:TBL(@"Patch IPA")
                              message:msg
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = device;    // suggest the device OS version
        f.keyboardType = UIKeyboardTypeDecimalPad;
    }];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel")
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Patch")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        NSString *target = ac.textFields.firstObject.text;
        [self patchIPAAtPath:url.path toVersion:target];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)patchIPAAtPath:(NSString *)path toVersion:(NSString *)ver {
    [self showProgress:TBL(@"Patching IPA…")];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *err = nil;
        NSString *warning = nil;
        NSString *outIPA = [ARIPAPatcher patchedIPAFromIPAAtPath:path
                                           newMinimumOSVersion:ver
                                                       warning:&warning
                                                         error:&err];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self dismissProgressAnimated:YES completion:^{
                if (!outIPA) {
                    [self alert:TBL(@"Patch failed")
                        message:err.localizedDescription ?: TBL(@"unknown")];
                    return;
                }
                void (^share)(void) = ^{
                    // Share sheet for TrollStore handoff.
                    NSURL *url = [NSURL fileURLWithPath:outIPA];
                    UIActivityViewController *av =
                        [[UIActivityViewController alloc] initWithActivityItems:@[url]
                                                         applicationActivities:nil];
                    av.popoverPresentationController.sourceView = self.view;
                    av.popoverPresentationController.sourceRect =
                        CGRectMake(self.view.bounds.size.width/2, 0, 1, 1);
                    [self presentViewController:av animated:YES completion:nil];
                };
                if (warning.length) {
                    // Non-fatal: the IPA was patched, but the user should know
                    // an encrypted binary only installs as a downgrade.
                    UIAlertController *ac = [UIAlertController
                        alertControllerWithTitle:TBL(@"Patched — one note")
                                         message:TBL(warning)
                                  preferredStyle:UIAlertControllerStyleAlert];
                    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Continue")
                                                           style:UIAlertActionStyleDefault
                                                         handler:^(UIAlertAction *a) { share(); }]];
                    [self presentViewController:ac animated:YES completion:nil];
                } else {
                    share();
                }
            }];
        });
    });
}

#pragma mark - Progress alert

- (void)showProgress:(NSString *)msg {
    self.progressAlert = [UIAlertController
        alertControllerWithTitle:TBL(@"Working")
                         message:msg
                  preferredStyle:UIAlertControllerStyleAlert];
    [self presentViewController:self.progressAlert animated:YES completion:nil];
}

- (void)dismissProgressAnimated:(BOOL)animated completion:(void (^)(void))c {
    if (self.progressAlert) {
        [self.progressAlert dismissViewControllerAnimated:animated completion:c];
        self.progressAlert = nil;
    } else if (c) c();
}

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
