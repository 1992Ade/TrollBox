#import "TBJailbreakBanner.h"
#import "TBBootstrapDetect.h"
#import "TBTweakInstaller.h"
#import "TBTheme.h"
#import "TBL10n.h"

// Horizontal inset of the card from the view edges. Matches the inset of
// inset-grouped cells closely enough and, crucially, is applied in
// layoutSubviews from the REAL width so the card can never spill past the
// right edge (the 2.1.0 bug came from sizing the card once at creation with
// a width that didn't match the laid-out header).
// 20pt matches the horizontal margin of inset-grouped cells and of the
// intro labels above the banner, so the card lines up with the content on
// both edges instead of poking ~4pt wider on the right.
static const CGFloat kCardInset = 20.0;
static const CGFloat kCardPad   = 14.0;
static const CGFloat kTitleH    = 24.0;
// Clear gap below the card so it never touches the first row/option under it.
static const CGFloat kBottomGap = 20.0;

@interface TBJailbreakBanner ()
@property (strong, nonatomic) UIView *card;
@property (strong, nonatomic) UILabel *titleLabel;
@property (strong, nonatomic) UILabel *bodyLabel;
@end

@implementation TBJailbreakBanner

+ (instancetype)bannerWithWidth:(CGFloat)width {
    TBJailbreakBanner *b = [[TBJailbreakBanner alloc] initWithFrame:CGRectMake(0, 0, width, 10)];
    b.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [b build];
    CGFloat h = [b sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)].height;
    b.frame = CGRectMake(0, 0, width, h);
    [b setNeedsLayout];
    return b;
}

- (void)build {
    BOOL active = [TBBootstrapDetect isActive];
    BOOL installed = [TBBootstrapDetect isInstalled];
    // A jailbreak alone doesn't load tweaks — an injector (ElleKit, or
    // Substrate/Substitute) must be present and loaded into processes.
    // "Ready" (green) means both are there; jailbreak-but-no-injector is a
    // distinct warning, because that's exactly when a tweak installs yet
    // never runs.
    NSString *injector = active ? [TBTweakInstaller detectedInjector] : nil;
    BOOL ready = active && injector != nil;
    UIColor *accent = ready ? [UIColor systemGreenColor]
                    : (active || installed) ? [UIColor systemOrangeColor]
                                            : [UIColor systemRedColor];

    self.card = [[UIView alloc] init];
    self.card.backgroundColor = [accent colorWithAlphaComponent:0.15];
    self.card.layer.cornerRadius = 12;
    self.card.layer.borderWidth = 1;
    self.card.layer.borderColor = [accent colorWithAlphaComponent:0.6].CGColor;
    [self addSubview:self.card];

    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.text = [NSString stringWithFormat:@"%@  %@",
        ready ? @"✅" : @"⚠️", TBL(@"Requires a jailbreak + tweak injector")];
    self.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    self.titleLabel.textColor = [TBTheme primaryText];
    [self.card addSubview:self.titleLabel];

    NSString *status;
    if (ready) {
        status = [NSString stringWithFormat:@"%@ (%@) — %@: %@",
                  TBL(@"Jailbreak active"),
                  [TBBootstrapDetect installedVariant] ?: @"jailbreak",
                  TBL(@"injector"), injector];   // injector = ElleKit / Substrate
    } else if (active && !injector) {
        status = TBL(@"Jailbreak active, but no tweak injector found. Tweaks install but won't load — install ElleKit (or any tweak from Sileo / your package manager, which pulls it in), then re-open TrollBox.");
    } else if (installed) {
        status = TBL(@"Jailbreak installed but not active — re-jailbreak with your jailbreak app, then re-open TrollBox.");
    } else {
        status = TBL(@"No jailbreak detected. Options below stay greyed out.");
    }
    self.bodyLabel = [[UILabel alloc] init];
    self.bodyLabel.text = [NSString stringWithFormat:@"%@\n\n%@", status,
        TBL(@"You choose your jailbreak; Dopamine-roothide (github.com/roothide/Dopamine-roothide) is the one recommended for TrollStore devices. The tweak injector (ElleKit) comes in with your first Sileo tweak.")];
    self.bodyLabel.numberOfLines = 0;
    self.bodyLabel.font = [UIFont systemFontOfSize:13];
    self.bodyLabel.textColor = [TBTheme secondaryText];
    self.bodyLabel.textAlignment = NSTextAlignmentJustified;
    [self.card addSubview:self.bodyLabel];
}

// inner content width available to the labels, for a given banner width.
- (CGFloat)innerWidthForWidth:(CGFloat)width {
    CGFloat inset = kCardInset + self.safeAreaInsets.left;
    CGFloat insetR = kCardInset + self.safeAreaInsets.right;
    return MAX(40.0, width - inset - insetR - 2 * kCardPad);
}

- (CGSize)sizeThatFits:(CGSize)size {
    // The active banner's body is one short line; the inactive states wrap to
    // several, so their height depends on the width. heightForHeaderInSection
    // measures a throwaway banner at the table's width, which can be stale
    // (wider) during the first layout pass — the long body then reserves too
    // few lines and the first row overlaps it (the active state never shows
    // this because one line fits at any width). So measure DEFENSIVELY: a
    // narrower width than layoutSubviews will use, which can only over-reserve
    // (a little extra bottom gap), never under-reserve. kMeasureSafety covers
    // the stale-width case and any rounding.
    const CGFloat kMeasureSafety = 16.0;
    CGFloat iw = [self innerWidthForWidth:size.width];
    CGFloat measureW = MAX(40.0, iw - kMeasureSafety);
    self.bodyLabel.preferredMaxLayoutWidth = measureW;
    CGFloat bodyH = ceil([self.bodyLabel sizeThatFits:CGSizeMake(measureW, CGFLOAT_MAX)].height);
    CGFloat cardH = 12 + kTitleH + 6 + bodyH + 12;
    return CGSizeMake(size.width, 12 + cardH + kBottomGap);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width;
    CGFloat left = kCardInset + self.safeAreaInsets.left;
    CGFloat right = kCardInset + self.safeAreaInsets.right;
    CGFloat cardW = MAX(60.0, w - left - right);
    CGFloat iw = cardW - 2 * kCardPad;

    self.bodyLabel.preferredMaxLayoutWidth = iw;
    CGFloat bodyH = ceil([self.bodyLabel sizeThatFits:CGSizeMake(iw, CGFLOAT_MAX)].height);
    CGFloat cardH = 12 + kTitleH + 6 + bodyH + 12;

    self.card.frame = CGRectMake(left, 12, cardW, cardH);
    self.titleLabel.frame = CGRectMake(kCardPad, 12, iw, kTitleH);
    self.bodyLabel.frame = CGRectMake(kCardPad, 12 + kTitleH + 6, iw, bodyH);
}

@end
