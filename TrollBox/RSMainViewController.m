#import "RSMainViewController.h"
#import "TBProcessUtils.h"
#import "TBSpringBoardPrefs.h"
#import <sys/stat.h>
#import <unistd.h>

// ============================================================================
// 2.0.7 — ResSetter SAFE rewrite.
//
// Prior builds (2.0.0, 2.0.2) went through:
//   stage plist in /private/var/tmp → rootSpawn /bin/cp into
//   /var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist
// plus a LaunchDaemon to re-apply the chosen size at boot.
//
// Both ideas were wrong, and one of them bricked the user's SE1 in 2.0.0
// (black screen, DFU restore). The actual facts, confirmed by inspecting
// the latest haoict ResolutionSetterSwift IPA AND by the user's own
// testing:
//
//   1. The gfx plist lives under /var/mobile/Library/Preferences/ which
//      is UID 501 / mobile. Our process runs at euid 501, so we can
//      -[NSDictionary writeToURL:] it DIRECTLY — no rootSpawn, no cp,
//      no LaunchDaemon to copy a backup over it at boot. iOS reads it
//      at every backboardd start, so writing once persists natively.
//      This is literally what haoict's app does.
//
//   2. The factor must preserve the panel ratio. SE1 is 320×568 points,
//      640×1136 native pixels. Setting canvas_width/screenWidth to
//      native × F and canvas_height/screenHeight to native × F keeps
//      aspect ratio 1:1 with the panel. Scaling only one axis stretches
//      the image, which may or may not boot but is never what the user
//      asked for.
//
//   3. Factor is BOUNDED [0.5, 1.5]. Values below 0.5 produce canvases
//      iOS refuses (text ends up bigger than the screen); values above
//      1.5 can boot but push UI elements off-screen on an SE1. The
//      upstream UI slider covers roughly [0.5, 2.0] but their own
//      warning calls anything past 1.5 "experimental".
//
//   4. We write exactly 4 keys, all 4 to the SAME two numbers:
//        canvas_width  = native_long  × F     (= landscape long side)
//        canvas_height = native_short × F     (= landscape short side)
//        screenWidth   = canvas_width         (same number)
//        screenHeight  = canvas_height        (same number)
//      Mirror of haoict. canvas_* are backboardd's, screen* are read
//      by SpringBoard for its own layout.
//
//   5. Readback verification — after writing, we read the plist back
//      from disk and compare the 4 keys to what we wrote. If any one
//      doesn't match, we DON'T offer the respring (never leave the
//      user one tap from a black screen they can't verify).
//
//   6. No LaunchDaemon. haoict doesn't install one; the plist persists
//      on its own. Our 2.0.0-2.0.6 daemon code is simply gone.
//
// Reset path mirrors the write path: delete the plist directly with
// NSFileManager (same UID 501 ownership), reset NSUserDefaults factor,
// and recommend a respring to pick up the native size.
// ============================================================================

// Landing path iOS reads at every backboardd start.
static NSString * const kGfxPlist =
    @"/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist";

// NSUserDefaults keys.
static NSString * const kFactorKey      = @"TBResSetterFactor";
static NSString * const kLastWidthKey   = @"TBResSetterLastWidth";
static NSString * const kLastHeightKey  = @"TBResSetterLastHeight";

// The gfx plist keys ResSetter writes.
static NSString * const kGfxCanvasWidth  = @"canvas_width";
static NSString * const kGfxCanvasHeight = @"canvas_height";
static NSString * const kGfxScreenWidth  = @"screenWidth";
static NSString * const kGfxScreenHeight = @"screenHeight";

// Slider bounds — tightened to [0.5, 1.5] in 2.0.7.
static const double kFactorMin = 0.5;
static const double kFactorMax = 1.5;

// ============================================================================

@interface RSMainViewController () <UITableViewDataSource, UITableViewDelegate>
@property (strong, nonatomic) UITableView *table;
@property (assign, nonatomic) double factor;
@property (strong, nonatomic) UISlider *factorSlider;
@property (strong, nonatomic) UILabel *factorReadout;
@property (strong, nonatomic) UISwitch *dontLockSwitch;
@end

@implementation RSMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.12 alpha:1.0];
    self.title = @"ResSetter";

    [self loadFactor];

    self.table = [[UITableView alloc] initWithFrame:self.view.bounds
                                              style:UITableViewStyleInsetGrouped];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.table.backgroundColor = self.view.backgroundColor;
    self.table.dataSource = self;
    self.table.delegate = self;
    [self.view addSubview:self.table];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.table reloadData];
}

#pragma mark - Factor persistence

- (void)loadFactor {
    double f = [[NSUserDefaults standardUserDefaults] doubleForKey:kFactorKey];
    if (f < kFactorMin || f > kFactorMax) f = 1.0;
    self.factor = f;
}

- (void)saveFactor:(double)f {
    self.factor = f;
    [[NSUserDefaults standardUserDefaults] setDouble:f forKey:kFactorKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - Device native (LANDSCAPE form)

// iOS expects canvas_width / canvas_height in the gfx plist to be the
// landscape-orientation form of the panel (width = long side, height =
// short side). UIScreen.nativeBounds returns portrait form on a portrait
// phone, so we MAX / MIN on the way out. Same convention haoict uses.
- (CGSize)deviceNativeSize {
    UIScreen *s = [UIScreen mainScreen];
    CGRect nb = [s respondsToSelector:@selector(nativeBounds)] ? s.nativeBounds : s.bounds;
    CGFloat longer  = MAX(nb.size.width, nb.size.height);
    CGFloat shorter = MIN(nb.size.width, nb.size.height);
    return CGSizeMake(longer, shorter);
}

// Same convention for "Current" — read whatever's in the plist, normalize.
- (CGSize)currentPixelSize {
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kGfxPlist];
    NSNumber *w = d[kGfxCanvasWidth];
    NSNumber *h = d[kGfxCanvasHeight];
    if (w.doubleValue > 0 && h.doubleValue > 0) {
        CGFloat longer  = MAX(w.doubleValue, h.doubleValue);
        CGFloat shorter = MIN(w.doubleValue, h.doubleValue);
        return CGSizeMake(longer, shorter);
    }
    return [self deviceNativeSize];
}

// Target preserves the native ratio: factor applies equally to both axes.
- (CGSize)targetPixelSize {
    CGSize n = [self deviceNativeSize];
    return CGSizeMake(round(n.width * self.factor),
                      round(n.height * self.factor));
}

#pragma mark - Table layout
// 0: This device (Native + Current)
// 1: Multiplier (slider, target preview, apply)
// 2: Reset to native
// 3: Don't-lock mirror

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 2;         // native + current
    if (s == 1) return 3;         // slider row, target row, apply row
    if (s == 2) return 1;         // reset
    return 1;                      // don't-lock mirror
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return @"This device";
    if (s == 1) return @"Multiplier";
    if (s == 2) return @"Recover";
    return @"Persistence";
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 1) {
        return @"Slide between ×0.50 and ×1.50. Target = native × factor "
               @"on BOTH axes, so the panel ratio is preserved.\n\n"
               @"The plist is written directly into the mobile-owned "
               @"preferences folder — no root helper, no LaunchDaemon. iOS "
               @"re-reads it at every backboardd start, so the resolution "
               @"persists natively across reboots. If the screen becomes "
               @"unusable, hit Reset below (or reboot and the plist can "
               @"be removed from Files).";
    }
    if (s == 2) {
        return @"Deletes the gfx plist iOS reads at boot and the "
               @"NSUserDefaults factor. Respring after to return to the "
               @"native panel size. The file is mobile-owned so the "
               @"delete goes through -[NSFileManager removeItemAtPath:].";
    }
    if (s == 3) {
        return @"Writes SBDontLockAfterCrash = YES to SpringBoard's "
               @"managed prefs. Mirrored in SpringBoard Tweaks, Badge "
               @"Color and ClearShot — change any one, all four stay in "
               @"sync.";
    }
    return nil;
}

#pragma mark - Table cells

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleSubtitle
                             reuseIdentifier:nil];
    cell.backgroundColor = [UIColor colorWithWhite:0.14 alpha:1.0];
    cell.textLabel.textColor = [UIColor whiteColor];
    cell.detailTextLabel.textColor = [UIColor lightGrayColor];
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.accessoryView = nil;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.textAlignment = NSTextAlignmentLeft;
    cell.textLabel.font = [UIFont systemFontOfSize:17];

    if (ip.section == 0) {
        if (ip.row == 0) {
            CGSize n = [self deviceNativeSize];
            cell.textLabel.text = @"Native hardware panel";
            cell.detailTextLabel.text = [NSString stringWithFormat:
                                         @"%d × %d pixels (landscape)",
                                         (int)n.width, (int)n.height];
        } else {
            CGSize c = [self currentPixelSize];
            cell.textLabel.text = @"Current";
            cell.detailTextLabel.text = [NSString stringWithFormat:
                                         @"%d × %d pixels",
                                         (int)c.width, (int)c.height];
        }

    } else if (ip.section == 1) {
        if (ip.row == 0) {
            cell.textLabel.text = nil;
            cell.detailTextLabel.text = nil;
            [self installSliderCell:cell];

        } else if (ip.row == 1) {
            CGSize t = [self targetPixelSize];
            cell.textLabel.text = @"Target";
            cell.detailTextLabel.text = [NSString stringWithFormat:
                                         @"%d × %d pixels",
                                         (int)t.width, (int)t.height];

        } else {
            cell.textLabel.text = @"Apply";
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.textLabel.textAlignment = NSTextAlignmentCenter;
            cell.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        }

    } else if (ip.section == 2) {
        cell.textLabel.text = @"Reset to native";
        cell.textLabel.textColor = [UIColor systemRedColor];
        cell.textLabel.textAlignment = NSTextAlignmentCenter;
        cell.textLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;

    } else {
        cell.textLabel.text = @"Don't lock device after respring";
        BOOL on = [self dontLockActive];
        cell.detailTextLabel.text = on
            ? @"SBDontLockAfterCrash = YES."
            : @"Off — passcode prompt returns after respring.";
        if (!self.dontLockSwitch) {
            self.dontLockSwitch = [[UISwitch alloc] init];
            [self.dontLockSwitch addTarget:self action:@selector(didToggleDontLock:)
                           forControlEvents:UIControlEventValueChanged];
        }
        self.dontLockSwitch.on = on;
        cell.accessoryView = self.dontLockSwitch;
    }
    return cell;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 1 && ip.row == 0) return 72;
    return UITableViewAutomaticDimension;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1 && ip.row == 2) [self confirmApply];
    else if (ip.section == 2)           [self confirmReset];
}

#pragma mark - Slider cell

- (void)installSliderCell:(UITableViewCell *)cell {
    for (UIView *v in [cell.contentView.subviews copy]) [v removeFromSuperview];

    if (!self.factorSlider) {
        self.factorSlider = [[UISlider alloc] init];
        self.factorSlider.minimumValue = (float)kFactorMin;
        self.factorSlider.maximumValue = (float)kFactorMax;
        self.factorSlider.tintColor    = [UIColor systemBlueColor];
        [self.factorSlider addTarget:self action:@selector(didSlideFactor:)
                     forControlEvents:UIControlEventValueChanged];
    }
    self.factorSlider.value = (float)self.factor;

    if (!self.factorReadout) {
        self.factorReadout = [[UILabel alloc] init];
        self.factorReadout.font = [UIFont monospacedDigitSystemFontOfSize:17
                                                                   weight:UIFontWeightSemibold];
        self.factorReadout.textColor = [UIColor whiteColor];
        self.factorReadout.textAlignment = NSTextAlignmentRight;
    }
    self.factorReadout.text = [NSString stringWithFormat:@"×%.2f", self.factor];

    UILabel *header = [[UILabel alloc] init];
    header.text = @"Factor (both axes)";
    header.textColor = [UIColor whiteColor];
    header.font = [UIFont systemFontOfSize:15];
    header.translatesAutoresizingMaskIntoConstraints = NO;

    self.factorSlider.translatesAutoresizingMaskIntoConstraints = NO;
    self.factorReadout.translatesAutoresizingMaskIntoConstraints = NO;

    [cell.contentView addSubview:header];
    [cell.contentView addSubview:self.factorReadout];
    [cell.contentView addSubview:self.factorSlider];

    [NSLayoutConstraint activateConstraints:@[
        [header.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:20],
        [header.topAnchor     constraintEqualToAnchor:cell.contentView.topAnchor constant:10],

        [self.factorReadout.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-20],
        [self.factorReadout.centerYAnchor  constraintEqualToAnchor:header.centerYAnchor],
        [self.factorReadout.widthAnchor    constraintEqualToConstant:72],

        [self.factorSlider.leadingAnchor  constraintEqualToAnchor:cell.contentView.leadingAnchor constant:20],
        [self.factorSlider.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-20],
        [self.factorSlider.topAnchor      constraintEqualToAnchor:header.bottomAnchor constant:8],
        [self.factorSlider.bottomAnchor   constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-8],
    ]];
}

- (void)didSlideFactor:(UISlider *)s {
    double v = round(s.value * 100.0) / 100.0;
    if (v < kFactorMin) v = kFactorMin;
    if (v > kFactorMax) v = kFactorMax;
    [self saveFactor:v];
    self.factorReadout.text = [NSString stringWithFormat:@"×%.2f", self.factor];
    [self.table reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:1 inSection:1]]
                      withRowAnimation:UITableViewRowAnimationNone];
}

#pragma mark - Core write path (direct writeToURL — mobile-owned)

// Returns a human-readable error string on failure, or nil on success.
// Writes to the destination directly, then reads the file back and
// verifies the 4 keys match what we wrote. No rootSpawn, no cp, no
// staging. The destination is UID 501 / mobile so writeToURL succeeds
// at euid 501.
- (NSString *)writeAndVerifyGfxPlist:(NSDictionary *)d {
    NSError *writeErr = nil;
    if (![d writeToURL:[NSURL fileURLWithPath:kGfxPlist] error:&writeErr]) {
        return [NSString stringWithFormat:@"Write failed: %@\nPath: %@",
                writeErr.localizedDescription ?: @"unknown",
                kGfxPlist];
    }

    // Readback verification. We force a fresh read (NSDictionary
    // dictionaryWithContentsOfURL: options:error:) rather than the
    // deprecated contentsOfFile: path which can hit a cached version.
    NSError *readErr = nil;
    NSDictionary *back = [NSDictionary dictionaryWithContentsOfURL:
                          [NSURL fileURLWithPath:kGfxPlist]
                                                             error:&readErr];
    if (!back) {
        return [NSString stringWithFormat:@"Readback failed: %@",
                readErr.localizedDescription ?: @"unknown"];
    }
    for (NSString *k in @[kGfxCanvasWidth, kGfxCanvasHeight,
                          kGfxScreenWidth, kGfxScreenHeight]) {
        NSNumber *want = d[k];
        NSNumber *got  = back[k];
        if (!got || ![got isEqualToNumber:want]) {
            return [NSString stringWithFormat:
                    @"Readback mismatch for %@: wrote %@, read %@",
                    k, want, got ?: @"(missing)"];
        }
    }
    return nil;
}

#pragma mark - Apply

- (void)confirmApply {
    CGSize t = [self targetPixelSize];
    NSString *msg = [NSString stringWithFormat:
                     @"Apply %d × %d pixels (native × %.2f on both axes)?\n\n"
                     @"The file is written directly, verified by readback, "
                     @"then you'll be asked to respring. If the screen "
                     @"becomes unusable at this factor, use Reset below "
                     @"(or reboot and delete the file from Files).",
                     (int)t.width, (int)t.height, self.factor];
    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:@"Apply resolution"
                              message:msg
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Apply"
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *a) {
        [self applyTargetSize:t];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)applyTargetSize:(CGSize)t {
    NSInteger w = (NSInteger)t.width;
    NSInteger h = (NSInteger)t.height;

    // Merge with the existing plist (preserve any iOS-written sibling keys).
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    NSDictionary *existing = [NSDictionary dictionaryWithContentsOfFile:kGfxPlist];
    if (existing) [d addEntriesFromDictionary:existing];
    d[kGfxCanvasWidth]  = @(w);
    d[kGfxCanvasHeight] = @(h);
    d[kGfxScreenWidth]  = @(w);
    d[kGfxScreenHeight] = @(h);

    NSString *err = [self writeAndVerifyGfxPlist:d];
    if (err) {
        // DON'T offer the respring on a failed verify — the user is one
        // tap from a black screen they can't check for.
        [self alert:@"Apply failed" message:err];
        return;
    }

    [[NSUserDefaults standardUserDefaults] setInteger:w forKey:kLastWidthKey];
    [[NSUserDefaults standardUserDefaults] setInteger:h forKey:kLastHeightKey];
    [[NSUserDefaults standardUserDefaults] synchronize];

    [self.table reloadData];

    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:@"Applied"
                              message:@"Plist written and verified. Respring "
                                      @"now to pick up the new size?"
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Later"
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Respring now"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [TBProcessUtils forceRespring];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Reset

- (void)confirmReset {
    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:@"Reset to native"
                              message:@"Delete the gfx plist and the saved "
                                      @"factor, then respring to return to "
                                      @"the native panel size."
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Reset + respring"
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *a) {
        [self performReset];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)performReset {
    NSMutableArray<NSString *> *log = [NSMutableArray array];

    if (access([kGfxPlist fileSystemRepresentation], F_OK) != 0) {
        [log addObject:[NSString stringWithFormat:@"— %@ (absent)", kGfxPlist]];
    } else {
        NSError *rmErr = nil;
        BOOL ok = [[NSFileManager defaultManager] removeItemAtPath:kGfxPlist
                                                              error:&rmErr];
        if (ok) {
            [log addObject:[NSString stringWithFormat:@"✅ %@", kGfxPlist]];
        } else {
            [log addObject:[NSString stringWithFormat:@"❌ %@: %@",
                            kGfxPlist,
                            rmErr.localizedDescription ?: @"unknown"]];
        }
    }

    NSUserDefaults *u = [NSUserDefaults standardUserDefaults];
    [u removeObjectForKey:kFactorKey];
    [u removeObjectForKey:kLastWidthKey];
    [u removeObjectForKey:kLastHeightKey];
    [u synchronize];
    self.factor = 1.0;
    [log addObject:@"✅ NSUserDefaults (factor + last size)"];

    [self.table reloadData];

    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:@"Reset done"
                              message:[log componentsJoinedByString:@"\n"]
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Later"
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Respring now"
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *a) {
        [TBProcessUtils forceRespring];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Don't lock after respring (via shared TBSpringBoardPrefs)

- (BOOL)dontLockActive { return [TBSpringBoardPrefs dontLockActive]; }

- (void)didToggleDontLock:(UISwitch *)sw {
    NSError *err = nil;
    if (![TBSpringBoardPrefs setDontLockActive:sw.on error:&err]) {
        sw.on = !sw.on;
        [self alert:@"Write failed"
            message:err.localizedDescription ?: @"unknown"];
        return;
    }
    [self.table reloadSections:[NSIndexSet indexSetWithIndex:3]
              withRowAnimation:UITableViewRowAnimationAutomatic];
}

#pragma mark - Alerts

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
