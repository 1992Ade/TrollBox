#import "TBJailbreakBanner.h"
#import "TBBootstrapDetect.h"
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
    UIColor *accent = active ? [UIColor systemGreenColor]
                    : installed ? [UIColor systemOrangeColor]
                                : [UIColor systemRedColor];

    self.card = [[UIView alloc] init];
    self.card.backgroundColor = [accent colorWithAlphaComponent:0.15];
    self.card.layer.cornerRadius = 12;
    self.card.layer.borderWidth = 1;
    self.card.layer.borderColor = [accent colorWithAlphaComponent:0.6].CGColor;
    [self addSubview:self.card];

    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.text = [NSString stringWithFormat:@"%@  %@",
        active ? @"✅" : @"⚠️", TBL(@"Requires a jailbreak")];
    self.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    self.titleLabel.textColor = [TBTheme primaryText];
    [self.card addSubview:self.titleLabel];

    NSString *status;
    if (active) {
        status = [NSString stringWithFormat:@"%@ (%@)", TBL(@"Jailbreak active"),
                  [TBBootstrapDetect installedVariant] ?: @"jailbreak"];
    } else if (installed) {
        status = TBL(@"Jailbreak installed but not active — re-jailbreak with your jailbreak app, then re-open TrollBox.");
    } else {
        status = TBL(@"No jailbreak detected. Options below stay greyed out.");
    }
    self.bodyLabel = [[UILabel alloc] init];
    self.bodyLabel.text = [NSString stringWithFormat:@"%@\n\n%@", status,
        TBL(@"You choose your jailbreak; Dopamine-roothide (github.com/roothide/Dopamine-roothide) is the one recommended for TrollStore devices.")];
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
    CGFloat iw = [self innerWidthForWidth:size.width];
    // Pin the wrap width before measuring, or a multi-line label under-reports
    // its height (it assumes fewer line breaks). The active banner's body is
    // one short line and measured fine either way; the inactive states have a
    // longer, wrapping body that otherwise under-reserved and overlapped the
    // first row below. Measure with the same width layoutSubviews will use.
    self.bodyLabel.preferredMaxLayoutWidth = iw;
    CGFloat bodyH = ceil([self.bodyLabel sizeThatFits:CGSizeMake(iw, CGFLOAT_MAX)].height);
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
