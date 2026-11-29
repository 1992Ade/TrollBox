#import "RSMainViewController.h"
#import "TBProcessUtils.h"
#import "TBSpringBoardPrefs.h"
#import "TBTheme.h"
#import <sys/stat.h>
#import <unistd.h>

// ============================================================================
// ResSetter — rewritten around a single ON/OFF toggle.
//
// Reference: haoict ResolutionSetterSwift 1.1 (uploaded IPA probed for the
// real paths + keys). The binary targets:
//   /private/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist
// with 4 keys: canvas_width / canvas_height / screenWidth / screenHeight.
//
// The write is direct — /var/mobile/Library/Preferences is W_OK at euid=501
// (confirmed by Diagnostics), so no rootSpawn needed.
//
// Factor is bounded [1.0, 1.5] — anything below 1.0 is useless.
// Factor applies to BOTH axes so the native panel ratio is preserved.
//
// UI model: a single toggle "Apply scale factor".
//   OFF -> delete the plist, slider snaps back to ×1.0.
//   ON  -> write the plist with the slider's current factor applied to
//          both axes, propose a respring.
// No separate Apply / Reset buttons — the toggle IS the apply/reset.
// ============================================================================

static NSString * const kGfxPlist =
    @"/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist";

static NSString * const kFactorKey = @"TBResSetterFactor";

static NSString * const kGfxCanvasWidth  = @"canvas_width";
static NSString * const kGfxCanvasHeight = @"canvas_height";
static NSString * const kGfxScreenWidth  = @"screenWidth";
static NSString * const kGfxScreenHeight = @"screenHeight";

static const double kFactorMin = 1.0;
static const double kFactorMax = 1.5;

@interface RSMainViewController () <UITableViewDataSource, UITableViewDelegate>
@property (strong, nonatomic) UITableView *table;
@property (assign, nonatomic) double factor;
@property (strong, nonatomic) UISlider *factorSlider;
@property (strong, nonatomic) UILabel *factorReadout;
@property (strong, nonatomic) UISwitch *applySwitch;
@property (strong, nonatomic) UISwitch *dontLockSwitch;
@end

@implementation RSMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = @"ResSetter";
    self.factor = [self loadSavedFactor];

    self.table = [[UITableView alloc] initWithFrame:self.view.bounds
                                              style:UITableViewStyleInsetGrouped];
    self.table.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.table.backgroundColor = [TBTheme background];
    self.table.dataSource = self;
    self.table.delegate = self;
    [self.view addSubview:self.table];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.table reloadData];
}

#pragma mark - Factor persistence

- (double)loadSavedFactor {
    double f = [[NSUserDefaults standardUserDefaults] doubleForKey:kFactorKey];
    if (f < kFactorMin || f > kFactorMax) f = kFactorMin;
    return f;
}

- (void)persistFactor:(double)f {
    self.factor = f;
    [[NSUserDefaults standardUserDefaults] setDouble:f forKey:kFactorKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

#pragma mark - Device native + target

// Landscape form — iOS writes canvas_width as the long side.
- (CGSize)deviceNativeSize {
    UIScreen *s = [UIScreen mainScreen];
    CGRect nb = [s respondsToSelector:@selector(nativeBounds)] ? s.nativeBounds : s.bounds;
    CGFloat longer  = MAX(nb.size.width, nb.size.height);
    CGFloat shorter = MIN(nb.size.width, nb.size.height);
    return CGSizeMake(longer, shorter);
}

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

// Target = native × factor, ON BOTH AXES — ratio preserved.
- (CGSize)targetPixelSize {
    CGSize n = [self deviceNativeSize];
    return CGSizeMake(round(n.width  * self.factor),
                      round(n.height * self.factor));
}

- (BOOL)isCurrentlyApplied {
    return [[NSFileManager defaultManager] fileExistsAtPath:kGfxPlist];
}

#pragma mark - Table

// 0: This device (native + current)
// 1: Factor slider
// 2: Target preview + Apply toggle
// 3: Don't-lock mirror

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 2;
    if (s == 1) return 1;
    if (s == 2) return 2;
    return 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return @"This device";
    if (s == 1) return @"Factor";
    if (s == 2) return @"Apply";
    return @"Persistence";
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 1) {
        return @"Factor is applied to BOTH axes so the native panel ratio "
               @"is preserved. Range: ×1.00 to ×1.50.";
    }
    if (s == 2) {
        return @"ON writes the gfx plist and prompts for a respring. "
               @"OFF deletes the plist (reset to native) and resets the "
               @"slider to ×1.00. A respring is needed either way for iOS "
               @"to pick up the change.";
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [[UITableViewCell alloc]
                              initWithStyle:UITableViewCellStyleSubtitle
                             reuseIdentifier:nil];
    [TBTheme applyToTableCell:cell];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;

    if (ip.section == 0) {
        if (ip.row == 0) {
            CGSize n = [self deviceNativeSize];
            cell.textLabel.text = @"Native hardware panel";
            cell.detailTextLabel.text = [NSString stringWithFormat:
                                         @"%d × %d pixels",
                                         (int)n.width, (int)n.height];
        } else {
            CGSize c = [self currentPixelSize];
            cell.textLabel.text = @"Current";
            cell.detailTextLabel.text = [NSString stringWithFormat:
                                         @"%d × %d pixels%@",
                                         (int)c.width, (int)c.height,
                                         [self isCurrentlyApplied]
                                           ? @"  (TrollBox applied)"
                                           : @"  (native)"];
        }

    } else if (ip.section == 1) {
        [self installSliderInto:cell];

    } else if (ip.section == 2) {
        if (ip.row == 0) {
            CGSize t = [self targetPixelSize];
            cell.textLabel.text = @"Target";
            cell.detailTextLabel.text = [NSString stringWithFormat:
                                         @"%d × %d pixels  (×%.2f both axes)",
                                         (int)t.width, (int)t.height,
                                         self.factor];
        } else {
            cell.textLabel.text = @"Apply scale factor";
            if (!self.applySwitch) {
                self.applySwitch = [[UISwitch alloc] init];
                [self.applySwitch addTarget:self action:@selector(didToggleApply:)
                            forControlEvents:UIControlEventValueChanged];
            }
            self.applySwitch.on = [self isCurrentlyApplied];
            cell.accessoryView = self.applySwitch;
        }

    } else {
        cell.textLabel.text = @"Don't lock device after respring";
        BOOL on = [TBSpringBoardPrefs dontLockActive];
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
    if (ip.section == 1) return 72;
    return UITableViewAutomaticDimension;
}

#pragma mark - Slider

- (void)installSliderInto:(UITableViewCell *)cell {
    for (UIView *v in [cell.contentView.subviews copy]) [v removeFromSuperview];

    self.factorSlider = [[UISlider alloc] init];
    self.factorSlider.minimumValue = (float)kFactorMin;
    self.factorSlider.maximumValue = (float)kFactorMax;
    self.factorSlider.value        = (float)self.factor;
    self.factorSlider.tintColor    = [UIColor systemBlueColor];
    [self.factorSlider addTarget:self action:@selector(didSlide:)
                 forControlEvents:UIControlEventValueChanged];

    self.factorReadout = [[UILabel alloc] init];
    self.factorReadout.font = [UIFont monospacedDigitSystemFontOfSize:17
                                                               weight:UIFontWeightSemibold];
    self.factorReadout.textColor = [TBTheme primaryText];
    self.factorReadout.textAlignment = NSTextAlignmentRight;
    self.factorReadout.text = [NSString stringWithFormat:@"×%.2f", self.factor];

    UILabel *header = [[UILabel alloc] init];
    header.text = @"Factor (both axes)";
    header.textColor = [TBTheme primaryText];
    header.font = [UIFont systemFontOfSize:15];

    for (UIView *v in @[header, self.factorSlider, self.factorReadout]) {
        v.translatesAutoresizingMaskIntoConstraints = NO;
        [cell.contentView addSubview:v];
    }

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

- (void)didSlide:(UISlider *)s {
    double v = round(s.value * 100.0) / 100.0;
    if (v < kFactorMin) v = kFactorMin;
    if (v > kFactorMax) v = kFactorMax;
    [self persistFactor:v];
    self.factorReadout.text = [NSString stringWithFormat:@"×%.2f", self.factor];
    // Target row reflects the new factor.
    [self.table reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:2]]
                      withRowAnimation:UITableViewRowAnimationNone];
}

#pragma mark - Apply toggle

- (void)didToggleApply:(UISwitch *)sw {
    if (sw.on) {
        [self applyFactor];
    } else {
        [self removePlistAndResetSlider];
    }
}

- (void)applyFactor {
    CGSize t = [self targetPixelSize];
    NSInteger w = (NSInteger)t.width;
    NSInteger h = (NSInteger)t.height;

    // Merge with whatever is already there so we don't blow away sibling
    // keys iOS may have added.
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    NSDictionary *existing = [NSDictionary dictionaryWithContentsOfFile:kGfxPlist];
    if (existing) [d addEntriesFromDictionary:existing];
    // Four keys, same two numbers — exactly what haoict writes.
    d[kGfxCanvasWidth]  = @(w);
    d[kGfxCanvasHeight] = @(h);
    d[kGfxScreenWidth]  = @(w);
    d[kGfxScreenHeight] = @(h);

    NSError *err = nil;
    if (![d writeToURL:[NSURL fileURLWithPath:kGfxPlist] error:&err]) {
        [self alert:@"Write failed"
            message:[NSString stringWithFormat:@"%@\nPath: %@",
                     err.localizedDescription ?: @"unknown", kGfxPlist]];
        self.applySwitch.on = NO;
        return;
    }

    // Readback sanity: did the 4 keys land exactly as we wrote them?
    NSDictionary *back = [NSDictionary dictionaryWithContentsOfURL:
                          [NSURL fileURLWithPath:kGfxPlist] error:nil];
    for (NSString *k in @[kGfxCanvasWidth, kGfxCanvasHeight,
                          kGfxScreenWidth, kGfxScreenHeight]) {
        NSNumber *want = d[k];
        NSNumber *got  = back[k];
        if (!got || ![got isEqualToNumber:want]) {
            [self alert:@"Readback mismatch"
                message:[NSString stringWithFormat:@"%@: wrote %@, read %@",
                         k, want, got ?: @"(missing)"]];
            self.applySwitch.on = NO;
            return;
        }
    }

    [self.table reloadData];
    [self promptRespringWithMessage:
        [NSString stringWithFormat:@"%d × %d written and verified. "
                                    @"Respring now to pick up the new size?",
                                    (int)w, (int)h]];
}

- (void)removePlistAndResetSlider {
    if (access([kGfxPlist fileSystemRepresentation], F_OK) == 0) {
        NSError *err = nil;
        if (![[NSFileManager defaultManager] removeItemAtPath:kGfxPlist error:&err]) {
            [self alert:@"Remove failed"
                message:err.localizedDescription ?: @"unknown"];
            self.applySwitch.on = YES;   // snap back to show it's still applied
            return;
        }
    }

    // Slider back to ×1.00.
    [self persistFactor:kFactorMin];
    if (self.factorSlider) self.factorSlider.value = (float)kFactorMin;
    if (self.factorReadout) {
        self.factorReadout.text = [NSString stringWithFormat:@"×%.2f", self.factor];
    }

    [self.table reloadData];
    [self promptRespringWithMessage:@"Reset to native. Respring now?"];
}

- (void)promptRespringWithMessage:(NSString *)msg {
    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:@"Done"
                              message:msg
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

#pragma mark - Don't-lock mirror

- (void)didToggleDontLock:(UISwitch *)sw {
    NSError *err = nil;
    if (![TBSpringBoardPrefs setDontLockActive:sw.on error:&err]) {
        sw.on = !sw.on;
        [self alert:@"Write failed" message:err.localizedDescription ?: @"unknown"];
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
