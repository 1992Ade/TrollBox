#import "TBCompat.h"
#import "BCMainViewController.h"
#import "TBTheme.h"
#import "TBL10n.h"
#import "TBProcessUtils.h"
#import "TBSpringBoardPrefs.h"
#import <notify.h>

// Same path Cowabunga's BadgeChanger.swift targets. SpringBoard reads this
// file when drawing a badge; replacing it changes every badge system-wide.
static NSString * const kBadgeBitmapPath =
    @"/var/mobile/Library/Caches/MappedImageCache/Persistent/"
    @"SBIconBadgeView.BadgeBackground:26:26.cpbitmap";

// NSUserDefaults keys for persist-on-apply. Written when the user taps
// Apply (not on every slider drag) so abandoned tweaks don't overwrite
// the user's last confirmed choice.
static NSString * const kBCPersistHexKey    = @"TBBadgeColorLastHex";
static NSString * const kBCPersistRadiusKey = @"TBBadgeColorLastRadius";
static NSString * const kBCPersistAlphaKey  = @"TBBadgeColorLastAlpha";
// Digit-colour feature removed: on iOS 15 SpringBoard renders the badge
// number as an image, not a tintable UILabel, so the hook couldn't recolour
// it reliably. The badge BACKGROUND colour (the .cpbitmap, no jailbreak) is
// the whole feature now; the number stays the system white.

// Shape slider = Cowabunga's radius (size of the drawn ellipse), limited to
// its useful half: 1 (square) … 12 (perfect circle) over the whole travel.
// Beyond 12 the Home Screen badge gets no rounder (the old right half only
// pushed the preview towards a diamond). Preview: Cowabunga's heuristic,
// badgeDot 38px wide, cornerRadius = 38 * radius / 24 (19 = circle at 12).
static const CGFloat kBCCircleRadius = 12.0;

static NSString *BCColorToHex(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return [NSString stringWithFormat:@"#%02X%02X%02X",
            (int)roundf(r * 255), (int)roundf(g * 255), (int)roundf(b * 255)];
}
static UIColor *BCHexToColor(NSString *hex) {
    if (![hex hasPrefix:@"#"] || hex.length != 7) return nil;
    unsigned int rgb = 0;
    [[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&rgb];
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8)  & 0xFF) / 255.0
                            blue:(rgb         & 0xFF) / 255.0
                           alpha:1.0];
}

// Private UIImage selector that writes a Core-Animation-compatible bitmap
// file. Same one Cowabunga uses via its `Dynamic` runtime helper; we go
// straight through performSelector so we don't drag a dependency in.
@interface UIImage (CSPrivateCPBitmap)
- (void)writeToCPBitmapFile:(NSString *)path flags:(int)flags;
@end

@interface BCMainViewController ()
@property (strong, nonatomic) UIScrollView *scrollView;
@property (strong, nonatomic) UIView *contentView;
@property (strong, nonatomic) UIView *previewIcon;
@property (strong, nonatomic) UIView *badgeDot;
@property (strong, nonatomic) UILabel *badgeCount;
@property (strong, nonatomic) UILabel *statusLabel;
@property (strong, nonatomic) UISwitch *dontLockSwitch;

// Current picker state.
@property (strong, nonatomic) UIColor *chosenColor;
@property (assign, nonatomic) CGFloat  chosenRadius;  // 1…24, same range as upstream
@property (assign, nonatomic) CGFloat  chosenAlpha;   // 0…1 badge opacity (Cowabunga)

// Haptic generator for the perfect-circle detent. Kept as a property so
// we can prepare() it once (reduces first-fire latency) and then reuse.
@end

@implementation BCMainViewController

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Resync the mirror in case a sibling section (ResSetter, ClearShot,
    // SpringBoard Tweaks) changed SBDontLockAfterCrash while we were gone.
    self.dontLockSwitch.on = [TBSpringBoardPrefs dontLockActive];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = TBL(@"Badge Color");

    // Restore last-applied choice first; fall back to defaults only if the
    // user has never tapped Apply (= no persisted values yet).
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSString *savedHex = [d stringForKey:kBCPersistHexKey];
    UIColor *savedColor = savedHex ? BCHexToColor(savedHex) : nil;
    self.chosenColor  = savedColor ?: [UIColor systemRedColor];
    CGFloat savedRadius = [d doubleForKey:kBCPersistRadiusKey];
    // Default = the centre of the slider, the perfect-circle detent.
    self.chosenRadius = (savedRadius > 0 ? MIN(savedRadius, kBCCircleRadius) : kBCCircleRadius);
    // Opacity: 0 is a legitimate value (fully transparent), so a missing key
    // can't be told from a saved 0 by the value alone — gate on the key's
    // presence and default to fully opaque.
    self.chosenAlpha = ([d objectForKey:kBCPersistAlphaKey] != nil)
                        ? [d doubleForKey:kBCPersistAlphaKey] : 1.0;

    [self buildUI];
    [self refreshPreview];
    [self refreshStatus];
}

#pragma mark - UI

// 2.0.7: wrapped the whole screen in a UIScrollView so the user can
// reach the Reset button + the Don't-lock mirror on SE1 (small screen)
// without the layout being cut off at the bottom. buildUI now populates
// self.contentView, which the scroll view resizes to fit.
- (void)buildUI {
    CGFloat w = self.view.bounds.size.width;

    self.scrollView = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    self.scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                       UIViewAutoresizingFlexibleHeight;
    self.scrollView.backgroundColor = self.view.backgroundColor;
    self.scrollView.alwaysBounceVertical = YES;
    if (@available(iOS 11.0, *)) {
        self.scrollView.contentInsetAdjustmentBehavior =
            UIScrollViewContentInsetAdjustmentAlways;
    }
    [self.view addSubview:self.scrollView];

    self.contentView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, w, 0)];
    self.contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.scrollView addSubview:self.contentView];

    CGFloat y = 20;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 40)];
    title.text = TBL(@"Badge Color");
    title.textColor = [TBTheme primaryText];
    title.font = [UIFont systemFontOfSize:30 weight:UIFontWeightBold];
    [self.contentView addSubview:title];
    y += 48;

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 80)];
    sub.text = TBL(@"Replaces the system badge bitmap SpringBoard uses for "
               @"notification pips, system-wide. Pick a colour and a radius, "
               @"tap Apply, then respring.");
    sub.textColor = [TBTheme secondaryText];
    sub.font = [UIFont systemFontOfSize:14];
    sub.numberOfLines = 0;
    [self.contentView addSubview:sub];
    y += 90;

    // iOS 16+ warning. Upstream's UI hides this feature entirely there; we
    // keep it visible but tell the user so they're not surprised.
    if (@available(iOS 16.0, *)) {
        UILabel *warn = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 40)];
        warn.text = TBL(@"⚠️ iOS 16+ no longer honours this cache for most "
                    @"badges. You can still try — the file will be written "
                    @"— but you may see no change after respring.");
        warn.textColor = [UIColor systemYellowColor];
        warn.font = [UIFont systemFontOfSize:12];
        warn.numberOfLines = 0;
        [self.contentView addSubview:warn];
        y += 48;
    }

    // Live preview — use our own app icon under the badge so the preview
    // actually looks like a real home-screen icon with a notification pip,
    // not a dark grey square. The Makefile's after-stage step drops icon-N.png
    // at the root of the .app bundle, so [UIImage imageNamed:] finds them.
    CGFloat iconSize = 110;
    CGFloat iconX = (w - iconSize) / 2.0;
    UIImageView *iconView = [[UIImageView alloc] initWithFrame:
                             CGRectMake(iconX, y, iconSize, iconSize)];
    UIImage *icon = [UIImage imageNamed:@"icon-120"]
                 ?: [UIImage imageNamed:@"icon-180"]
                 ?: [UIImage imageNamed:@"icon-152"]
                 ?: [UIImage imageNamed:@"icon-60@2x"]
                 ?: [UIImage imageNamed:@"AppIcon"];
    iconView.image = icon;
    iconView.contentMode = UIViewContentModeScaleAspectFill;
    iconView.layer.cornerRadius = iconSize * 0.22;
    iconView.layer.masksToBounds = YES;
    // Fallback tint if no icon resource is available (e.g. a dev build run
    // outside the staging path) — a dark card still reads as "an icon" with
    // the badge pip on top.
    if (!icon) iconView.backgroundColor = [UIColor colorWithWhite:0.25 alpha:1.0];
    self.previewIcon = iconView;
    [self.contentView addSubview:self.previewIcon];

    // The badge is added to the contentView (NOT previewIcon) so it isn't
    // clipped by the icon's masksToBounds. On SpringBoard the real badge
    // pip extends beyond the icon corner; Cowabunga's preview mirrors that.
    // Our prior build parented it to previewIcon which clipped everything
    // outside the icon's bounds — visually wrong. Coordinates are absolute
    // in self.contentView.
    CGFloat badgeSize = 38;
    CGFloat badgeX = CGRectGetMaxX(iconView.frame) - badgeSize/2 - 2;
    CGFloat badgeY = CGRectGetMinY(iconView.frame) - badgeSize/2 + 2;
    self.badgeDot = [[UIView alloc] initWithFrame:CGRectMake(badgeX, badgeY,
                                                              badgeSize, badgeSize)];
    [self.contentView addSubview:self.badgeDot];

    self.badgeCount = [[UILabel alloc] initWithFrame:self.badgeDot.bounds];
    self.badgeCount.text = @"1";
    self.badgeCount.textColor = [UIColor whiteColor];   // system badge digit colour
    self.badgeCount.font = [UIFont systemFontOfSize:22 weight:UIFontWeightSemibold];
    self.badgeCount.textAlignment = NSTextAlignmentCenter;
    [self.badgeDot addSubview:self.badgeCount];

    y += iconSize + 24;

    // Status label.
    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 20)];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.font = [UIFont systemFontOfSize:12];
    [self.contentView addSubview:self.statusLabel];
    y += 28;

    // Color picker row.
    UILabel *colLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, y, 140, 44)];
    colLabel.text = TBL(@"Badge colour");
    colLabel.textColor = [TBTheme primaryText];
    colLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [self.contentView addSubview:colLabel];

    UIButton *colBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    colBtn.frame = CGRectMake(w - 20 - 44, y, 44, 44);
    colBtn.backgroundColor = self.chosenColor;
    colBtn.layer.cornerRadius = 10;
    colBtn.layer.borderColor = [UIColor whiteColor].CGColor;
    colBtn.layer.borderWidth = 1;
    colBtn.tag = 1001;
    [colBtn addTarget:self action:@selector(didTapPickColor) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:colBtn];
    y += 56;

    // Shape slider row: square (1, left) → perfect circle (12, right).
    UILabel *radLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, y, 240, 20)];
    radLabel.text = TBL(@"Shape (square → circle)");
    radLabel.textColor = [TBTheme primaryText];
    radLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [self.contentView addSubview:radLabel];

    UISlider *radSlider = [[UISlider alloc] initWithFrame:CGRectMake(20, y + 22, w - 40, 32)];
    radSlider.minimumValue = 1;
    radSlider.maximumValue = kBCCircleRadius;
    radSlider.value = self.chosenRadius;
    radSlider.tintColor = [UIColor systemPinkColor];
    radSlider.tag = 1002;   // read by -didTapReset to snap the slider back to default
    [radSlider addTarget:self action:@selector(didChangeRadius:)
         forControlEvents:UIControlEventValueChanged];
    [self.contentView addSubview:radSlider];

    // End labels: square at the left, circle at the right.
    UILabel *sq = [[UILabel alloc] initWithFrame:CGRectMake(20, y + 22 + 32, 80, 14)];
    sq.text = TBL(@"Square"); sq.font = [UIFont systemFontOfSize:11];
    sq.textColor = [TBTheme secondaryText];
    [self.contentView addSubview:sq];
    UILabel *ci = [[UILabel alloc] initWithFrame:CGRectMake(w - 20 - 80, y + 22 + 32, 80, 14)];
    ci.text = TBL(@"Circle"); ci.font = [UIFont systemFontOfSize:11];
    ci.textColor = [TBTheme secondaryText]; ci.textAlignment = NSTextAlignmentRight;
    [self.contentView addSubview:ci];
    y += 76;

    // Opacity slider row (Cowabunga BadgeChanger alpha). 0 = invisible badge,
    // 1 = solid. The drawn circle carries an alpha channel (non-opaque
    // context) so a value < 1 lets the icon/wallpaper show through the badge.
    UILabel *opLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, y, 240, 20)];
    opLabel.text = TBL(@"Opacity");
    opLabel.textColor = [TBTheme primaryText];
    opLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [self.contentView addSubview:opLabel];

    UILabel *opVal = [[UILabel alloc] initWithFrame:CGRectMake(w - 20 - 60, y, 60, 20)];
    opVal.text = [NSString stringWithFormat:@"%d%%", (int)lround(self.chosenAlpha * 100)];
    opVal.textColor = [TBTheme secondaryText];
    opVal.font = [UIFont systemFontOfSize:13];
    opVal.textAlignment = NSTextAlignmentRight;
    opVal.tag = 1004;   // updated live in -didChangeAlpha:
    [self.contentView addSubview:opVal];

    UISlider *opSlider = [[UISlider alloc] initWithFrame:CGRectMake(20, y + 22, w - 40, 32)];
    opSlider.minimumValue = 0.0;
    opSlider.maximumValue = 1.0;
    opSlider.value = self.chosenAlpha;
    opSlider.tintColor = [UIColor systemPinkColor];
    opSlider.tag = 1005;   // read by -didTapReset to snap back to 100%
    [opSlider addTarget:self action:@selector(didChangeAlpha:)
       forControlEvents:UIControlEventValueChanged];
    [self.contentView addSubview:opSlider];
    y += 68;

    // Apply + Reset buttons.
    UIButton *apply = [self makeButton:TBL(@"Apply")
                                     y:y
                                 color:[UIColor systemBlueColor]
                                action:@selector(didTapApply)];
    (void)apply;
    y += 62;

    [self makeButton:TBL(@"Reset (delete badge bitmap)")
                   y:y
               color:[UIColor colorWithWhite:0.22 alpha:1.0]
              action:@selector(didTapReset)];
    y += 72;

    // Don't-lock-after-respring mirror. Badge Color Apply triggers a
    // respring too, so we expose the same toggle here as a convenience.
    // TBSpringBoardPrefs talks to the same SBDontLockAfterCrash key that
    // ResSetter, ClearShot and SpringBoard Tweaks hit — all four stay in
    // sync automatically.
    UILabel *dlLabel = [[UILabel alloc] initWithFrame:
                         CGRectMake(20, y, w - 40 - 60, 32)];
    dlLabel.text = TBL(@"Don't lock after respring");
    dlLabel.textColor = [TBTheme primaryText];
    dlLabel.font = [UIFont systemFontOfSize:14];
    [self.contentView addSubview:dlLabel];

    self.dontLockSwitch = [[UISwitch alloc] initWithFrame:
                           CGRectMake(w - 20 - 50, y, 50, 32)];
    self.dontLockSwitch.on = [TBSpringBoardPrefs dontLockActive];
    [self.dontLockSwitch addTarget:self action:@selector(didToggleDontLock:)
                    forControlEvents:UIControlEventValueChanged];
    [self.contentView addSubview:self.dontLockSwitch];
    y += 42;

    UILabel *footer = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 80)];
    footer.text = TBL(@"Apply writes the new bitmap, then prompts for a respring. "
                  @"Reset deletes the file so iOS falls back to the default red. "
                  @"Don't-lock toggle is mirrored from SpringBoard Tweaks.");
    footer.textColor = [TBTheme secondaryText];
    footer.font = [UIFont systemFontOfSize:12];
    footer.numberOfLines = 0;
    [self.contentView addSubview:footer];
    y += 90;

    // Size the content view + scroll view's contentSize so everything
    // fits and the user can scroll if the screen is short (SE1).
    CGRect cf = self.contentView.frame;
    cf.size.height = y;
    self.contentView.frame = cf;
    self.scrollView.contentSize = CGSizeMake(w, y);
}

- (void)didToggleDontLock:(UISwitch *)sw {
    NSError *err = nil;
    if (![TBSpringBoardPrefs setDontLockActive:sw.on error:&err]) {
        sw.on = !sw.on;
        [self alert:TBL(@"Write failed") message:err.localizedDescription ?: TBL(@"unknown")];
    }
}

- (UIButton *)makeButton:(NSString *)title y:(CGFloat)y color:(UIColor *)color action:(SEL)sel {
    CGFloat w = self.view.bounds.size.width;
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(20, y, w - 40, 52);
    [b setTitle:title forState:UIControlStateNormal];
    [b setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    b.backgroundColor = color;
    b.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    b.layer.cornerRadius = 12;
    [b addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:b];
    return b;
}

#pragma mark - Preview

- (void)refreshPreview {
    // Preview badge carries the opacity so the user sees the icon show
    // through at < 100%. The swatch button below keeps the solid hue.
    self.badgeDot.backgroundColor = [self effectiveColor];
    // Match the upstream heuristic: badge size × (radius / 24) controls how
    // round the pill looks. Our badge is 38 px in the preview.
    self.badgeDot.layer.cornerRadius = 19.0 * MAX(1.0, self.chosenRadius) / kBCCircleRadius;
    // Keep the chosen-colour button in sync too.
    UIButton *colBtn = [self.contentView viewWithTag:1001];
    colBtn.backgroundColor = self.chosenColor;
}

- (void)refreshStatus {
    BOOL present = [[NSFileManager defaultManager] fileExistsAtPath:kBadgeBitmapPath];
    if (present) {
        self.statusLabel.text = TBL(@"Badge bitmap currently overridden.");
        self.statusLabel.textColor = [UIColor systemGreenColor];
    } else {
        self.statusLabel.text = TBL(@"No override — iOS is drawing the default badge.");
        self.statusLabel.textColor = [TBTheme secondaryText];
    }
}

#pragma mark - Actions

- (void)didChangeRadius:(UISlider *)s {
    self.chosenRadius = s.value;
    [self refreshPreview];
}

- (void)didChangeAlpha:(UISlider *)s {
    self.chosenAlpha = s.value;
    UILabel *opVal = (UILabel *)[self.contentView viewWithTag:1004];
    if ([opVal isKindOfClass:[UILabel class]]) {
        opVal.text = [NSString stringWithFormat:@"%d%%", (int)lround(self.chosenAlpha * 100)];
    }
    [self refreshPreview];
}

- (void)didTapPickColor {
    [self presentColorPickerWith:self.chosenColor];
}

- (void)presentColorPickerWith:(UIColor *)initial {
    if (@available(iOS 14.0, *)) {
        UIColorPickerViewController *pc = [[UIColorPickerViewController alloc] init];
        pc.selectedColor = initial;
        pc.supportsAlpha = NO;
        pc.delegate = (id<UIColorPickerViewControllerDelegate>)self;
        [self presentViewController:pc animated:YES completion:nil];
    } else {
        // iOS 12/13 (ios12 build): no system colour picker — RGB sliders.
        TBLegacyColorPicker *pc = [[TBLegacyColorPicker alloc] initWithColor:initial];
        __weak typeof(self) ws = self;
        pc.onPick = ^(UIColor *c) {
            ws.chosenColor = c;
            [ws refreshPreview];
        };
        UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:pc];
        [self presentViewController:nav animated:YES completion:nil];
    }
}

- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)vc
                                       API_AVAILABLE(ios(14.0)) {
    self.chosenColor = vc.selectedColor;
    [self refreshPreview];
}

- (void)didTapApply {
    // Cowabunga BadgeChanger.change(to:with:): circle(radius:) at the raw
    // slider value (×2 on iPad). The slider value is the IMAGE size, and
    // that's what shapes the badge once SpringBoard stretches it (verified on
    // device: square→circle gradient over 1…12). Do NOT swap it for a
    // fixed-size rounded rect — that only ever gave square OR circle.
    // Cowabunga: radius 24 (its default) = round badge; its preview draws
    // 0…24 as square→circle (cornerRadius = side * radius / 48). On device
    // only 12…24 actually changes the badge — below 12 every value gives the
    // same shape — so Cowabunga's left half previewed shapes SpringBoard never
    // draws. Our slider 1 (square) … 12 (circle) covers just the working
    // range: draw sizes 13 … 24, preview square → circle over it.
    CGFloat t = MIN(MAX(self.chosenRadius, 1.0), kBCCircleRadius);   // 1…12
    CGFloat drawSize = 12.0 + t;                                     // 13…24
    if (UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad) drawSize *= 2.0;
    UIImage *circle = [self circleImageOfSize:drawSize color:[self effectiveColor]];
    if (!circle) {
        [self alert:TBL(@"Draw failed") message:TBL(@"Couldn't render the badge image.")];
        return;
    }

    // Wipe then write — same order as Cowabunga's BadgeChanger.
    NSError *rmErr = nil;
    [[NSFileManager defaultManager] removeItemAtPath:kBadgeBitmapPath error:&rmErr];
    if (rmErr && rmErr.code != NSFileNoSuchFileError) {
        NSLog(@"[TrollBox/Badge] pre-remove err=%@", rmErr);
    }

    if (![circle respondsToSelector:@selector(writeToCPBitmapFile:flags:)]) {
        [self alert:TBL(@"Write unavailable")
            message:TBL(@"The private UIImage CPBitmap writer isn't exposed on "
                    @"this iOS version.")];
        return;
    }
    [circle writeToCPBitmapFile:kBadgeBitmapPath flags:1];
#if TB_LEGACY
    // iOS 12: the badge cache may carry another size in its name — rewrite
    // every BadgeBackground bitmap SpringBoard already left in the folder.
    NSString *dir = [kBadgeBitmapPath stringByDeletingLastPathComponent];
    for (NSString *n in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]) {
        if (![n containsString:@"BadgeBackground"] || ![n hasSuffix:@".cpbitmap"]) continue;
        NSString *p = [dir stringByAppendingPathComponent:n];
        if ([p isEqualToString:kBadgeBitmapPath]) continue;
        [[NSFileManager defaultManager] removeItemAtPath:p error:nil];
        [circle writeToCPBitmapFile:p flags:1];
        NSLog(@"[TrollBox/Badge] iOS 12: also wrote %@", n);
    }
#endif

    BOOL wrote = [[NSFileManager defaultManager] fileExistsAtPath:kBadgeBitmapPath];
    [self refreshStatus];

    // Persist-on-apply: remember THIS choice so reopening the section shows
    // the user's last confirmed look instead of the defaults.
    if (wrote) {
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        [d setObject:BCColorToHex(self.chosenColor) forKey:kBCPersistHexKey];
        [d setDouble:self.chosenRadius              forKey:kBCPersistRadiusKey];
        [d setDouble:self.chosenAlpha               forKey:kBCPersistAlphaKey];
        [d synchronize];
    }
    if (!wrote) {
        [self alert:TBL(@"Write didn't take")
            message:TBLF(@"The file wasn't created at:\n%@",
                     kBadgeBitmapPath)];
        return;
    }

    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:TBL(@"Applied")
                              message:TBL(@"Respring now to see the new badge?")
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Later")
                                           style:UIAlertActionStyleCancel
                                         handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"Respring now")
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        [TBProcessUtils forceRespring];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)didTapReset {
    NSError *err = nil;
    BOOL ok = [[NSFileManager defaultManager] removeItemAtPath:kBadgeBitmapPath
                                                          error:&err];
    if (!ok && err && err.code != NSFileNoSuchFileError) {
        [self alert:TBL(@"Remove failed")
            message:err.localizedDescription ?: TBL(@"unknown")];
        return;
    }
    // Clear the persisted choice too, so a fresh open of the section comes
    // back to the stock red + perfect-circle defaults.
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d removeObjectForKey:kBCPersistHexKey];
    [d removeObjectForKey:kBCPersistRadiusKey];
    [d removeObjectForKey:kBCPersistAlphaKey];
    [d synchronize];

    // Snap the in-memory state and every visible control back to the stock
    // defaults immediately. Without this the slider and color button stayed
    // on the previously-applied values until the user left the screen and
    // came back — which triggered viewDidLoad and re-read the (now empty)
    // NSUserDefaults. Refresh in place instead.
    self.chosenColor  = [UIColor systemRedColor];
    self.chosenRadius = kBCCircleRadius;   // slider back to the centre (the circle)
    self.chosenAlpha  = 1.0;               // back to fully opaque
    UIButton *colBtn = (UIButton *)[self.contentView viewWithTag:1001];
    if ([colBtn isKindOfClass:[UIButton class]]) {
        colBtn.backgroundColor = self.chosenColor;
    }
    UISlider *radSlider = (UISlider *)[self.contentView viewWithTag:1002];
    if ([radSlider isKindOfClass:[UISlider class]]) {
        radSlider.value = (float)self.chosenRadius;
    }
    UISlider *opSlider = (UISlider *)[self.contentView viewWithTag:1005];
    if ([opSlider isKindOfClass:[UISlider class]]) {
        opSlider.value = (float)self.chosenAlpha;
    }
    UILabel *opVal = (UILabel *)[self.contentView viewWithTag:1004];
    if ([opVal isKindOfClass:[UILabel class]]) {
        opVal.text = @"100%";
    }
    [self refreshPreview];
    [self refreshStatus];

    [self alert:TBL(@"Reset") message:TBL(@"Badge override removed. Respring to see the default badge.")];
}

#pragma mark - Drawing

// Cowabunga UIImage.circle(radius:color:) ported verbatim: a filled ellipse
// the size of the slider value. SpringBoard resizes this into the badge
// background, so the slider value (= image size) controls how round the badge
// looks. Device scale (0) matches Cowabunga.
// The chosen colour with the opacity slider folded in. Used everywhere the
// badge is actually drawn or previewed so the two stay in sync.
- (UIColor *)effectiveColor {
    return [self.chosenColor colorWithAlphaComponent:self.chosenAlpha];
}

- (UIImage *)circleImageOfSize:(CGFloat)size color:(UIColor *)color {
    if (size < 1) size = 1;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(size, size), NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) { UIGraphicsEndImageContext(); return nil; }
    CGContextSaveGState(ctx);
    CGContextSetFillColorWithColor(ctx, color.CGColor);
    CGContextFillEllipseInRect(ctx, CGRectMake(0, 0, size, size));
    CGContextRestoreGState(ctx);
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return img;
}

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:TBL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

@end
