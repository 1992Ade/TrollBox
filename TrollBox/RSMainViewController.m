#import "RSMainViewController.h"
#import "TBProcessUtils.h"
#import "TBSpringBoardPrefs.h"
#import "TBTheme.h"
#import "TBL10n.h"
#import <dlfcn.h>
#import <sys/stat.h>
#import <unistd.h>

static NSString * const kGfxPlist =
    @"/var/mobile/Library/Preferences/com.apple.iokit.IOMobileGraphicsFamily.plist";
static NSString * const kTmpDir =
    @"/private/var/tmp/com.haoict.iokit.IOMobileGraphicsFamily";
static NSString * const kTmpPlist =
    @"/private/var/tmp/com.haoict.iokit.IOMobileGraphicsFamily/com.apple.iokit.IOMobileGraphicsFamily.plist";
static NSString * const kSymlinkTarget =
    @"../../../tmp/com.haoict.iokit.IOMobileGraphicsFamily/com.apple.iokit.IOMobileGraphicsFamily.plist";

static NSString * const kGfxCanvasWidth  = @"canvas_width";
static NSString * const kGfxCanvasHeight = @"canvas_height";

static NSString * const kFactorKey   = @"TBResSetterFactor";
static NSString * const kEnabledKey  = @"TBResSetterEnabled";   // auto re-apply at launch
static NSString * const kNativeWKey  = @"TBResSetterNativeWidth";
static NSString * const kNativeHKey  = @"TBResSetterNativeHeight";

static const double kFactorMin = 1.0;
static const double kFactorMax = 1.5;

@interface RSMainViewController () <UITableViewDataSource, UITableViewDelegate>
@property (strong, nonatomic) UITableView *table;
@property (assign, nonatomic) double factor;
@property (strong, nonatomic) UISlider *factorSlider;
@property (strong, nonatomic) UILabel *factorReadout;
@property (weak, nonatomic) UILabel *targetLabel;
@property (strong, nonatomic) UISwitch *applySwitch;
@property (strong, nonatomic) UISwitch *dontLockSwitch;
@end

@implementation RSMainViewController

#pragma mark - Model (class side, shared with the launch check)

+ (NSUserDefaults *)d { return [NSUserDefaults standardUserDefaults]; }

// YES when the system plist is our symlink into /var/tmp.
+ (BOOL)overrideActive {
    struct stat st;
    if (lstat(kGfxPlist.fileSystemRepresentation, &st) != 0) return NO;
    return S_ISLNK(st.st_mode);
}

// Values currently in effect (following the symlink); zero if none.
+ (CGSize)activeSize {
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfFile:kGfxPlist];
    double w = [dict[kGfxCanvasWidth] doubleValue], h = [dict[kGfxCanvasHeight] doubleValue];
    if (w <= 0 || h <= 0) return CGSizeZero;
    return CGSizeMake(w, h);
}

// MobileGestalt physical panel size — used only if no native was saved
// while a custom resolution is already in effect.
+ (CGSize)gestaltPanelSize {
    void *mg = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY);
    if (!mg) return CGSizeZero;
    CFTypeRef (*MGCopyAnswer)(CFStringRef) = dlsym(mg, "MGCopyAnswer");
    if (!MGCopyAnswer) return CGSizeZero;
    CFTypeRef w = MGCopyAnswer(CFSTR("main-screen-width"));
    CFTypeRef h = MGCopyAnswer(CFSTR("main-screen-height"));
    double ww = 0, hh = 0;
    if (w && CFGetTypeID(w) == CFNumberGetTypeID()) CFNumberGetValue(w, kCFNumberDoubleType, &ww);
    if (h && CFGetTypeID(h) == CFNumberGetTypeID()) CFNumberGetValue(h, kCFNumberDoubleType, &hh);
    if (w) CFRelease(w);
    if (h) CFRelease(h);
    return (ww > 0 && hh > 0) ? CGSizeMake(ww, hh) : CGSizeZero;
}

+ (CGSize)portrait:(CGSize)s {
    return CGSizeMake(MIN(s.width, s.height), MAX(s.width, s.height));
}

// Native resolution, portrait (width < height). Saved once — the first
// time it's measured with no TrollBox resolution in effect — and never
// overwritten afterwards, whatever the factor.
+ (CGSize)nativeSize {
    double w = [[self d] doubleForKey:kNativeWKey], h = [[self d] doubleForKey:kNativeHKey];
    if (w > 0 && h > 0) return CGSizeMake(w, h);
    CGSize n = CGSizeZero;
    struct stat st;
    BOOL anyFile = lstat(kGfxPlist.fileSystemRepresentation, &st) == 0;   // symlink or older real file
    if (!anyFile) {
        n = [self portrait:[UIScreen mainScreen].nativeBounds.size];
    } else {
        n = [self portrait:[self gestaltPanelSize]];
        if (n.width <= 0) n = [self portrait:[UIScreen mainScreen].nativeBounds.size];
    }
    if (n.width > 0) {
        [[self d] setDouble:n.width forKey:kNativeWKey];
        [[self d] setDouble:n.height forKey:kNativeHKey];
    }
    return n;
}

+ (double)savedFactor {
    double f = [[self d] doubleForKey:kFactorKey];
    return (f < kFactorMin || f > kFactorMax) ? kFactorMin : f;
}

+ (CGSize)targetForFactor:(double)f {
    CGSize n = [self nativeSize];
    return CGSizeMake(round(n.width * f), round(n.height * f));
}

+ (void)restartDisplayServices {
    NSString *killall = [[[NSBundle mainBundle] bundlePath] stringByAppendingPathComponent:@"killall"];
    [TBProcessUtils rootSpawn:killall args:@[@"cfprefsd"] stdOut:NULL stdErr:NULL];
    [TBProcessUtils rootSpawn:killall args:@[@"backboardd"] stdOut:NULL stdErr:NULL];
}

// haoict write: /var/tmp plist + symlink. Returns an error string or nil.
+ (NSString *)writeSize:(CGSize)size {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:kTmpDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSDictionary *dict = @{ kGfxCanvasWidth: @((NSInteger)size.width),
                            kGfxCanvasHeight: @((NSInteger)size.height) };
    if (![dict writeToFile:kTmpPlist atomically:YES]) {
        return [NSString stringWithFormat:@"Could not write %@", kTmpPlist];
    }
    // Replace whatever is at the system path (an older real file — e.g. one
    // written permanently by TrollBox ≤ 2.0.9 — or a previous symlink).
    unlink(kGfxPlist.fileSystemRepresentation);
    if (symlink(kSymlinkTarget.fileSystemRepresentation, kGfxPlist.fileSystemRepresentation) != 0) {
        return [NSString stringWithFormat:@"symlink failed: %s", strerror(errno)];
    }
    CGSize back = [self activeSize];
    if ((NSInteger)back.width != (NSInteger)size.width || (NSInteger)back.height != (NSInteger)size.height) {
        return [NSString stringWithFormat:@"Readback mismatch: wrote %d × %d, read %d × %d",
                (int)size.width, (int)size.height, (int)back.width, (int)back.height];
    }
    return nil;
}

+ (void)removeOverride {
    unlink(kGfxPlist.fileSystemRepresentation);
    unlink(kTmpPlist.fileSystemRepresentation);
}

+ (void)reapplyResolutionAtLaunchIfNeeded {
    if (![[self d] boolForKey:kEnabledKey]) return;
    CGSize target = [self targetForFactor:[self savedFactor]];
    CGSize active = [self activeSize];
    if ((NSInteger)active.width == (NSInteger)target.width &&
        (NSInteger)active.height == (NSInteger)target.height && [self overrideActive]) return;

    // Different (typically: after a reboot) → re-apply, with a 10 s
    // countdown so a bad resolution can never lock you out.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIViewController *top = UIApplication.sharedApplication.windows.firstObject.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
        if (!top) return;
        __block int remaining = 10;
        NSString *(^msg)(void) = ^NSString *{
            return TBLF(@"Re-applying %d × %d in %d s (the screen restarts).", (int)target.width, (int)target.height, remaining);
        };
        UIAlertController *ac = [UIAlertController alertControllerWithTitle:TBL(@"ResSetter")
                                                                    message:msg()
                                                             preferredStyle:UIAlertControllerStyleAlert];
        __block NSTimer *timer = nil;
        void (^apply)(void) = ^{
            [timer invalidate];
            NSString *err = [self writeSize:target];
            if (err) { NSLog(@"[TrollBox/ResSetter] %@", err); return; }
            [self restartDisplayServices];
        };
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel and turn off") style:UIAlertActionStyleCancel
                                             handler:^(UIAlertAction *a) {
            [timer invalidate];
            [[self d] setBool:NO forKey:kEnabledKey];
        }]];
        [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Apply now") style:UIAlertActionStyleDefault
                                             handler:^(UIAlertAction *a) { apply(); }]];
        [top presentViewController:ac animated:YES completion:nil];
        timer = [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
            remaining--;
            ac.message = msg();
            if (remaining <= 0) {
                [t invalidate];
                [ac dismissViewControllerAnimated:YES completion:^{ apply(); }];
            }
        }];
    });
}

#pragma mark - View

- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = TBL(@"ResSetter");
    self.factor = [RSMainViewController savedFactor];
    [RSMainViewController nativeSize];   // capture + save native now if not yet saved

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

- (BOOL)enabled { return [[NSUserDefaults standardUserDefaults] boolForKey:kEnabledKey]; }

#pragma mark - Table
// 0: This device (native + current)
// 1: Factor slider
// 2: Target + Apply toggle (+ "apply new size" when ON and changed)
// 3: Don't-lock mirror

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 4; }

- (BOOL)targetDiffersFromActive {
    CGSize t = [RSMainViewController targetForFactor:self.factor];
    CGSize a = [RSMainViewController activeSize];
    return (NSInteger)t.width != (NSInteger)a.width || (NSInteger)t.height != (NSInteger)a.height;
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s {
    if (s == 0) return 2;
    if (s == 1) return 1;
    if (s == 2) return ([self enabled] && [self targetDiffersFromActive]) ? 3 : 2;
    return 1;
}

- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s {
    if (s == 0) return TBL(@"This device");
    if (s == 1) return TBL(@"Factor");
    if (s == 2) return TBL(@"Apply");
    return TBL(@"Persistence");
}

- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s == 1) {
        return TBL(@"Applied to both axes so the screen ratio is preserved. Range ×1.00 – ×1.50.");
    }
    if (s == 2) {
        return TBL(@"ON applies the target resolution (the screen restarts for a few seconds). A reboot always restores the native resolution; while this toggle is ON, TrollBox re-applies your resolution when you open it after a reboot — with a 10-second countdown you can cancel. OFF restores the native resolution.");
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
            CGSize n = [RSMainViewController nativeSize];
            cell.textLabel.text = TBL(@"Native resolution");
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%d × %d", (int)n.width, (int)n.height];
        } else {
            BOOL ov = [RSMainViewController overrideActive];
            CGSize a = [RSMainViewController activeSize];
            cell.textLabel.text = TBL(@"Current");
            if (ov && a.width > 0) {
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%d × %d  (%@)",
                                             (int)a.width, (int)a.height, TBL(@"TrollBox")];
            } else {
                CGSize nat = [RSMainViewController nativeSize];
                cell.detailTextLabel.text = [NSString stringWithFormat:@"%d × %d  (%@)",
                                             (int)nat.width, (int)nat.height, TBL(@"native")];
            }
        }

    } else if (ip.section == 1) {
        [self installSliderInto:cell];

    } else if (ip.section == 2) {
        if (ip.row == 0) {
            cell.textLabel.text = TBL(@"Target");
            self.targetLabel = cell.detailTextLabel;
            [self updateTargetLabel];
        } else if (ip.row == 1) {
            cell.textLabel.text = TBL(@"Apply resolution");
            if (!self.applySwitch) {
                self.applySwitch = [[UISwitch alloc] init];
                [self.applySwitch addTarget:self action:@selector(didToggleApply:)
                            forControlEvents:UIControlEventValueChanged];
            }
            self.applySwitch.on = [self enabled];
            cell.accessoryView = self.applySwitch;
        } else {
            cell.textLabel.text = TBL(@"Apply the new target now");
            cell.textLabel.textColor = [UIColor systemBlueColor];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        }

    } else {
        cell.textLabel.text = TBL(@"Don't lock device after respring");
        BOOL on = [TBSpringBoardPrefs dontLockActive];
        cell.detailTextLabel.text = on ? TBL(@"On") : TBL(@"Off");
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

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 2 && ip.row == 2) [self confirmApply];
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
    // Only when the finger lifts do we rebuild the section (its row count
    // changes with "apply new target"), so dragging never reloads the table.
    [self.factorSlider addTarget:self action:@selector(didEndSlide:)
                 forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];

    self.factorReadout = [[UILabel alloc] init];
    self.factorReadout.font = [UIFont monospacedDigitSystemFontOfSize:17 weight:UIFontWeightSemibold];
    self.factorReadout.textColor = [TBTheme primaryText];
    self.factorReadout.textAlignment = NSTextAlignmentRight;
    self.factorReadout.text = [NSString stringWithFormat:@"×%.2f", self.factor];

    UILabel *header = [[UILabel alloc] init];
    header.text = TBL(@"Factor (both axes)");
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

- (void)updateTargetLabel {
    CGSize t = [RSMainViewController targetForFactor:self.factor];
    self.targetLabel.text = [NSString stringWithFormat:@"%d × %d  (×%.2f)",
                             (int)t.width, (int)t.height, self.factor];
}

- (void)didSlide:(UISlider *)s {
    double v = round(s.value * 100.0) / 100.0;
    v = MAX(kFactorMin, MIN(kFactorMax, v));
    self.factor = v;
    [[NSUserDefaults standardUserDefaults] setDouble:v forKey:kFactorKey];
    // Live, cheap updates only — no table reload while the finger is down.
    self.factorReadout.text = [NSString stringWithFormat:@"×%.2f", v];
    [self updateTargetLabel];
}

- (void)didEndSlide:(UISlider *)s {
    [self.table reloadSections:[NSIndexSet indexSetWithIndex:2]
              withRowAnimation:UITableViewRowAnimationNone];
}

#pragma mark - Apply / reset

- (void)didToggleApply:(UISwitch *)sw {
    if (sw.on) {
        [self confirmApply];
    } else {
        [[NSUserDefaults standardUserDefaults] setBool:NO forKey:kEnabledKey];
        [RSMainViewController removeOverride];
        self.factor = kFactorMin;
        [[NSUserDefaults standardUserDefaults] setDouble:kFactorMin forKey:kFactorKey];
        [self.table reloadData];
        [self alert:TBL(@"Native resolution")
            message:TBL(@"The screen restarts to apply the native resolution.")
           continue:^{ [RSMainViewController restartDisplayServices]; }];
    }
}

- (void)confirmApply {
    CGSize t = [RSMainViewController targetForFactor:self.factor];
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:TBLF(@"Apply %d × %d?", (int)t.width, (int)t.height)
                         message:TBL(@"The screen restarts for a few seconds. If the result is unusable, reboot the iPhone: the native resolution always comes back. TrollBox will then ask before re-applying it.")
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Cancel") style:UIAlertActionStyleCancel
                                         handler:^(UIAlertAction *a) { self.applySwitch.on = [self enabled]; }]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Apply") style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        NSString *err = [RSMainViewController writeSize:t];
        if (err) {
            self.applySwitch.on = [self enabled];
            [self alert:TBL(@"Failed") message:err continue:nil];
            return;
        }
        [[NSUserDefaults standardUserDefaults] setBool:YES forKey:kEnabledKey];
        [[NSUserDefaults standardUserDefaults] synchronize];
        [RSMainViewController restartDisplayServices];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)didToggleDontLock:(UISwitch *)sw {
    NSError *err = nil;
    if (![TBSpringBoardPrefs setDontLockActive:sw.on error:&err]) {
        sw.on = !sw.on;
        [self alert:TBL(@"Write failed") message:err.localizedDescription ?: @"unknown" continue:nil];
        return;
    }
    [self.table reloadSections:[NSIndexSet indexSetWithIndex:3]
              withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (void)alert:(NSString *)title message:(NSString *)msg continue:(void (^)(void))next {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { if (next) next(); }]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
