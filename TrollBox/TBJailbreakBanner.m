#import "TBJailbreakBanner.h"
#import "TBBootstrapDetect.h"
#import "TBTheme.h"
#import "TBL10n.h"

@implementation TBJailbreakBanner

+ (instancetype)bannerWithWidth:(CGFloat)width {
    TBJailbreakBanner *b = [[TBJailbreakBanner alloc] initWithFrame:CGRectMake(0, 0, width, 10)];
    [b build];
    return b;
}

- (void)build {
    BOOL active = [TBBootstrapDetect isActive];
    BOOL installed = [TBBootstrapDetect isInstalled];
    UIColor *accent = active ? [UIColor systemGreenColor]
                    : installed ? [UIColor systemOrangeColor]
                                : [UIColor systemRedColor];

    CGFloat w = self.bounds.size.width;
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, 12, w - 32, 10)];
    card.backgroundColor = [accent colorWithAlphaComponent:0.15];
    card.layer.cornerRadius = 12;
    card.layer.borderWidth = 1;
    card.layer.borderColor = [accent colorWithAlphaComponent:0.6].CGColor;
    [self addSubview:card];

    CGFloat iw = card.bounds.size.width - 28;
    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(14, 12, iw, 22)];
    title.text = [NSString stringWithFormat:@"%@  %@", active ? @"✅" : @"⚠️", TBL(@"Requires a jailbreak")];
    title.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    title.textColor = [TBTheme primaryText];
    [card addSubview:title];

    NSString *status;
    if (active) {
        status = [NSString stringWithFormat:@"%@ (%@)", TBL(@"Jailbreak active"),
                  [TBBootstrapDetect installedVariant] ?: @"jailbreak"];
    } else if (installed) {
        status = TBL(@"Jailbreak installed but not active — re-jailbreak with your jailbreak app, then re-open TrollBox.");
    } else {
        status = TBL(@"No jailbreak detected. Options below stay greyed out.");
    }
    NSString *body = [NSString stringWithFormat:@"%@\n\n%@", status,
        TBL(@"You choose your jailbreak; Dopamine-roothide (github.com/roothide/Dopamine-roothide) is the one recommended for TrollStore devices.")];

    UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(14, 40, iw, 10)];
    lbl.text = body;
    lbl.numberOfLines = 0;
    lbl.font = [UIFont systemFontOfSize:13];
    lbl.textColor = [TBTheme secondaryText];
    CGSize fit = [lbl sizeThatFits:CGSizeMake(iw, CGFLOAT_MAX)];
    lbl.frame = CGRectMake(14, 40, iw, ceil(fit.height));
    [card addSubview:lbl];

    CGRect cf = card.frame;
    cf.size.height = CGRectGetMaxY(lbl.frame) + 12;
    card.frame = cf;
    CGRect f = self.frame;
    f.size.height = CGRectGetMaxY(cf) + 8;
    self.frame = f;
}

@end
