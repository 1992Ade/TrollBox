#import "BCMainViewController.h"
#import "TBTheme.h"
#import "TBL10n.h"
#import "TBProcessUtils.h"
#import "TBSpringBoardPrefs.h"
#import "TBTweakInstaller.h"
#import "TBBootstrapDetect.h"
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
// Number (digit) colour. Written to the SHARED prefs key the SpringBoard
// hook reads (TBBadgeNumberColor), plus a persist mirror for the UI. The
// background colour needs no jailbreak (.cpbitmap); the digit colour is
// drawn live by SpringBoard, so it needs libBadgeColorHook.
static NSString * const kBCPersistNumHexKey = @"TBBadgeNumberColorLastHex";
static NSString * const kBCSharedNumKey     = @"TBBadgeNumberColor";
static NSString * const kHookBadgeColor     = @"libBadgeColorHook.dylib";
#define BCH_NOTIFY_PREFS  "com.rockylabs.trollbox.badge.prefs"

// 2.0.7: perfect-circle lock. badgeDot is 38px wide and we draw with
// cornerRadius = 38 * (radius / 24). radius = 12 → cornerRadius = 19 =
// half the width = perfect circle. The slider snaps to 12 with haptic
// feedback within a ±0.4 window on either side so dragging past it
// feels like a detent.
static const CGFloat kBCCircleRadius     = 12.0;
static const CGFloat kBCCircleLockWindow = 0.4;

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
@property (strong, nonatomic) UIColor *chosenNumberColor;   // digit colour (default white)
@property (assign, nonatomic) BOOL pickingNumber;
@property (assign, nonatomic) CGFloat  chosenRadius;  // 1…24, same range as upstream
@property (assign, nonatomic) CGFloat  chosenAlpha;   // 0…1 badge opacity (Cowabunga)

// Haptic generator for the perfect-circle detent. Kept as a property so
// we can prepare() it once (reduces first-fire latency) and then reuse.
@property (strong, nonatomic) UIImpactFeedbackGenerator *circleHaptic;
@property (assign, nonatomic) BOOL circleLockFiredThisDrag;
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
    NSString *savedNum = [d stringForKey:kBCPersistNumHexKey];
    self.chosenNumberColor = (savedNum ? BCHexToColor(savedNum) : nil) ?: [UIColor whiteColor];
    CGFloat savedRadius = [d doubleForKey:kBCPersistRadiusKey];
    // Default = the centre of the slider, the perfect-circle detent.
    self.chosenRadius = (savedRadius > 0 ? savedRadius : kBCCircleRadius);
    // Opacity: 0 is a legitimate value (fully transparent), so a missing key
    // can't be told from a saved 0 by the value alone — gate on the key's
    // presence and default to fully opaque.
    self.chosenAlpha = ([d objectForKey:kBCPersistAlphaKey] != nil)
                        ? [d doubleForKey:kBCPersistAlphaKey] : 1.0;

    if (@available(iOS 10.0, *)) {
        self.circleHaptic = [[UIImpactFeedbackGenerator alloc]
                              initWithStyle:UIImpactFeedbackStyleMedium];
        [self.circleHaptic prepare];
    }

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
    self.badgeCount.textColor = self.chosenNumberColor;   // white, like the real badge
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

    // Number colour row — a jailbreak feature (libBadgeColorHook). Greyed out
    // and white when no jailbreak is active; no note needed when it is (it's
    // obvious it works then).
    BOOL jb = [TBBootstrapDetect isActive];
    UIColor *numDisplay = jb ? self.chosenNumberColor : [UIColor whiteColor];

    UILabel *numLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40 - 56, 44)];
    numLabel.text = TBL(@"Number colour");
    numLabel.textColor = jb ? [TBTheme primaryText]
                            : [[TBTheme secondaryText] colorWithAlphaComponent:0.6];
    numLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [self.contentView addSubview:numLabel];

    UIButton *numBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    numBtn.frame = CGRectMake(w - 20 - 44, y, 44, 44);
    numBtn.backgroundColor = numDisplay;
    numBtn.layer.cornerRadius = 10;
    numBtn.layer.borderColor = [UIColor grayColor].CGColor;
    numBtn.layer.borderWidth = 1;
    numBtn.tag = 1003;
    numBtn.enabled = jb;
    numBtn.alpha = jb ? 1.0 : 0.5;
    [numBtn addTarget:self action:@selector(didTapPickNumberColor) forControlEvents:UIControlEventTouchUpInside];
    [self.contentView addSubview:numBtn];
    y += 48;

    if (!jb) {
        UILabel *numNote = [[UILabel alloc] init];
        numNote.text = TBL(@"Jailbreak feature — inactive without a jailbreak. The badge number stays white.");
        numNote.textColor = [TBTheme secondaryText];
        numNote.font = [UIFont systemFontOfSize:12];
        numNote.numberOfLines = 0;
        numNote.textAlignment = NSTextAlignmentJustified;
        CGSize nf = [numNote sizeThatFits:CGSizeMake(w - 40, CGFLOAT_MAX)];
        numNote.frame = CGRectMake(20, y, w - 40, ceil(nf.height));
        [self.contentView addSubview:numNote];
        y += ceil(nf.height) + 12;
    } else {
        y += 4;
    }

    // Radius slider row. Upstream clamps to 0…24 but passes max(1, radius)
    // into drawing, so 1…24 is the effective range. The slider has a soft
    // detent at value 12 (perfect circle) — see didChangeRadius: for the
    // snap + haptic logic.
    UILabel *radLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, y, 240, 20)];
    radLabel.text = TBL(@"Corner radius (12 = perfect circle)");
    radLabel.textColor = [TBTheme primaryText];
    radLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    [self.contentView addSubview:radLabel];

    UISlider *radSlider = [[UISlider alloc] initWithFrame:CGRectMake(20, y + 22, w - 40, 32)];
    radSlider.minimumValue = 1;
    radSlider.maximumValue = 24;
    radSlider.value = self.chosenRadius;
    radSlider.tintColor = [UIColor systemPinkColor];
    radSlider.tag = 1002;   // read by -didTapReset to snap the slider back to default
    [radSlider addTarget:self action:@selector(didChangeRadius:)
         forControlEvents:UIControlEventValueChanged];
    // The lock resets on every new drag so the haptic fires once per pass
    // through 12, not once per change notification when the slider lands
    // inside the window.
    [radSlider addTarget:self action:@selector(didStartRadiusDrag:)
         forControlEvents:UIControlEventTouchDown];
    [self.contentView addSubview:radSlider];

    // Tick marks at 1 / 12 / 24 for visual reference — the 12 one gets a
    // brighter colour so the detent is visible as well as felt.
    CGFloat sliderUsableWidth = radSlider.frame.size.width - 32; // thumb inset
    CGFloat tickY = y + 22 + 32 + 2;
    NSArray *ticks = @[@1.0, @12.0, @24.0];
    for (NSNumber *tick in ticks) {
        CGFloat ratio = ([tick floatValue] - 1.0) / (24.0 - 1.0);
        CGFloat tickX = radSlider.frame.origin.x + 16 + ratio * sliderUsableWidth;
        BOOL isCenter = ([tick floatValue] == kBCCircleRadius);
        UIView *tickV = [[UIView alloc] initWithFrame:CGRectMake(tickX - 1, tickY, 2, 6)];
        tickV.backgroundColor = isCenter
            ? [UIColor systemPinkColor]
            : [UIColor colorWithWhite:0.5 alpha:1.0];
        [self.contentView addSubview:tickV];
    }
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
        [self alert:TBL(@"Write failed") message:err.localizedDescription ?: @"unknown"];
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
    self.badgeDot.layer.cornerRadius = 38.0 * self.chosenRadius / 24.0;
    // Keep the chosen-colour button in sync too.
    UIButton *colBtn = [self.contentView viewWithTag:1001];
    colBtn.backgroundColor = self.chosenColor;
    // Number colour only applies with a jailbreak; otherwise the badge number
    // is white, so show white in the preview and the swatch.
    UIColor *numDisplay = [TBBootstrapDetect isActive] ? self.chosenNumberColor : [UIColor whiteColor];
    self.badgeCount.textColor = numDisplay;
    UIButton *numBtn = [self.contentView viewWithTag:1003];
    numBtn.backgroundColor = numDisplay;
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

// 2.0.7: slider detent at radius=12 (perfect circle). The slider has no
// native snap, so we clamp the value to 12 within a ±kBCCircleLockWindow
// window, fire a medium impact haptic once per drag the first time we
// enter the window, and resume free motion once the user pulls out past
// the window — the lock "sticks" visually by holding at 12 until the
// tap has travelled a noticeable distance.
- (void)didStartRadiusDrag:(UISlider *)s {
    self.circleLockFiredThisDrag = NO;
}

- (void)didChangeRadius:(UISlider *)s {
    CGFloat raw = s.value;
    CGFloat delta = fabs(raw - kBCCircleRadius);
    if (delta <= kBCCircleLockWindow) {
        // Inside the detent window: snap the slider to exactly 12 so the
        // thumb visibly locks, and fire the haptic the first time per drag.
        if (!self.circleLockFiredThisDrag) {
            self.circleLockFiredThisDrag = YES;
            if (@available(iOS 10.0, *)) {
                [self.circleHaptic impactOccurred];
                // Re-prepare so the next drag's haptic fires with low latency.
                [self.circleHaptic prepare];
            }
        }
        s.value = kBCCircleRadius;
        self.chosenRadius = kBCCircleRadius;
    } else {
        // Outside the window — free motion. Reset the fired-this-drag
        // flag so the next pass through 12 re-fires the haptic.
        self.circleLockFiredThisDrag = NO;
        self.chosenRadius = raw;
    }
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

- (void)didTapPickNumberColor {
    self.pickingNumber = YES;
    [self presentColorPickerWith:self.chosenNumberColor];
}

- (void)didTapPickColor {
    self.pickingNumber = NO;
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
        [self alert:TBL(@"Needs iOS 14+")
            message:TBL(@"System colour picker requires iOS 14 or later.")];
    }
}

- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)vc
                                       API_AVAILABLE(ios(14.0)) {
    if (self.pickingNumber) self.chosenNumberColor = vc.selectedColor;
    else                    self.chosenColor       = vc.selectedColor;
    [self refreshPreview];
}

// Digit colour: write the shared key the SpringBoard hook reads, install the
// hook when a non-white colour is chosen (jailbreak only), notify the hook.
// Returns a short note for the Applied alert, or nil.
- (NSString *)applyNumberColor {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSString *hex = BCColorToHex(self.chosenNumberColor);
    BOOL isWhite = [hex isEqualToString:@"#FFFFFF"];
    [d setObject:hex forKey:kBCPersistNumHexKey];
    if (isWhite) [d removeObjectForKey:kBCSharedNumKey];
    else         [d setObject:hex forKey:kBCSharedNumKey];
    [d synchronize];
    notify_post(BCH_NOTIFY_PREFS);
    if (isWhite) return nil;
    if (![TBBootstrapDetect isActive]) {
        return TBL(@"Number colour not applied: it requires an active jailbreak.");
    }
    if (![TBTweakInstaller isInstalled:kHookBadgeColor]) {
        NSError *err = nil;
        if (![TBTweakInstaller installDylibLeaf:kHookBadgeColor
                                  filterBundles:@[@"com.apple.springboard"] error:&err]) {
            return TBLF(@"Number colour tweak install failed: %@", err.localizedDescription ?: @"?");
        }
    }
    return nil;
}

- (void)didTapApply {
    // Cowabunga BadgeChanger.change(to:with:): circle(radius:) at the raw slider
    // value (×2 on iPad). The slider value is the IMAGE size; that's what makes
    // the badge rounder/flatter once SpringBoard stretches it — do not swap it
    // for a fixed-size rounded rect (that produced an invalid :26:26 cpbitmap
    // and the badge vanished).
    // Corner fraction 0…1: reaches a perfect circle at the detent (radius 12)
    // and stays circular above it, exactly like the live preview below. Values
    // under 12 square the badge off progressively.
    CGFloat frac = MIN(MAX(1, self.chosenRadius), kBCCircleRadius) / kBCCircleRadius;
    UIImage *circle = [self badgeImageWithColor:[self effectiveColor] cornerFraction:frac];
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
    NSString *numNote = wrote ? [self applyNumberColor] : nil;
    if (!wrote) {
        [self alert:TBL(@"Write didn't take")
            message:[NSString stringWithFormat:@"The file wasn't created at:\n%@",
                     kBadgeBitmapPath]];
        return;
    }

    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:TBL(@"Applied")
                              message:numNote
                                  ? [NSString stringWithFormat:@"%@\n\n%@", numNote, TBL(@"Respring now to see the new badge?")]
                                  : TBL(@"Respring now to see the new badge?")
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
            message:err.localizedDescription ?: @"unknown"];
        return;
    }
    // Clear the persisted choice too, so a fresh open of the section comes
    // back to the stock red + perfect-circle defaults.
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    [d removeObjectForKey:kBCPersistHexKey];
    [d removeObjectForKey:kBCPersistRadiusKey];
    [d removeObjectForKey:kBCPersistAlphaKey];
    [d removeObjectForKey:kBCPersistNumHexKey];
    [d removeObjectForKey:kBCSharedNumKey];
    [d synchronize];
    notify_post(BCH_NOTIFY_PREFS);
    if ([TBTweakInstaller isInstalled:kHookBadgeColor]) {
        [TBTweakInstaller removeDylibLeaf:kHookBadgeColor error:nil];
    }

    // Snap the in-memory state and every visible control back to the stock
    // defaults immediately. Without this the slider and color button stayed
    // on the previously-applied values until the user left the screen and
    // came back — which triggered viewDidLoad and re-read the (now empty)
    // NSUserDefaults. Refresh in place instead.
    self.chosenColor  = [UIColor systemRedColor];
    self.chosenRadius = kBCCircleRadius;   // slider back to the centre (the circle)
    self.chosenAlpha  = 1.0;               // back to fully opaque
    self.chosenNumberColor = [UIColor whiteColor];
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

// Real shape control: square (frac 0) ⇄ perfect circle (frac 1), drawn as a
// rounded rect. The OLD circleImageOfSize: only ever drew an ellipse, so the
// slider changed the image *size* but never the shape on the real badge —
// only the preview moved. Here the corner radius itself tracks the slider so
// the written .cpbitmap changes shape too.
//
// Canvas is fixed at kBCCircleRadius*2 (= 24 pt), the top of the size range
// Cowabunga's method already wrote successfully. A larger 60-pt canvas once
// produced an invalid :26:26 bitmap and the badge vanished, so the size is
// deliberately kept inside that proven envelope. SpringBoard stretches this
// into the badge capsule. Uses the device scale (scale 0) like upstream.
- (UIImage *)badgeImageWithColor:(UIColor *)color cornerFraction:(CGFloat)frac {
    if (frac < 0) frac = 0;
    if (frac > 1) frac = 1;
    const CGFloat S = kBCCircleRadius * 2.0;      // 24 pt square
    CGFloat corner = frac * (S / 2.0);            // S/2 == perfect circle
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(S, S), NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    if (!ctx) { UIGraphicsEndImageContext(); return nil; }
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, S, S)
                                                   cornerRadius:corner];
    [color setFill];
    [path fill];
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
