#import "TBAboutViewController.h"
#import "TBAppSettingsViewController.h"
#import "TBSectionOrderViewController.h"
#import "TBTheme.h"
#import "TBL10n.h"

@implementation TBAboutViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = TBL(@"About.Title");

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    scroll.alwaysBounceVertical = YES;
    scroll.backgroundColor = [TBTheme background];
    [self.view addSubview:scroll];

    CGFloat w = self.view.bounds.size.width;
    CGFloat y = 80;

    // 2.0.7 — App settings (theme + language) sit at the TOP of About,
    // before the version blurb. Embedded as a child view controller so
    // row selection + check-mark state is handled by the dedicated
    // table controller instead of recreated here.
    TBAppSettingsViewController *settings = [[TBAppSettingsViewController alloc] init];
    [self addChildViewController:settings];
    // Fit two sections' worth of inset-grouped cells: 3 (theme) + 8
    // (languages) × 44 + headers + inset padding ≈ 630 px. Tune up
    // if a language name wraps on narrow screens.
    CGFloat settingsHeight = 630;
    settings.view.frame = CGRectMake(0, y, w, settingsHeight);
    settings.view.backgroundColor = [TBTheme background];
    settings.view.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    // Inner table should scroll with the outer scroll view (the
    // about screen owns the vertical scroll), not independently.
    if ([settings.view isKindOfClass:[UIScrollView class]]) {
        [(UIScrollView *)settings.view setScrollEnabled:NO];
    } else {
        for (UIView *sub in settings.view.subviews) {
            if ([sub isKindOfClass:[UIScrollView class]]) {
                [(UIScrollView *)sub setScrollEnabled:NO];
            }
        }
    }
    [scroll addSubview:settings.view];
    [settings didMoveToParentViewController:self];
    y += settingsHeight + 20;

    // Tappable row: reorder the Home screen cards.
    UIButton *orderBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    orderBtn.frame = CGRectMake(16, y, w - 32, 50);
    orderBtn.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    orderBtn.layer.cornerRadius = 10;
    if (@available(iOS 13.0, *)) {
        orderBtn.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
    } else {
        orderBtn.backgroundColor = [TBTheme background];
    }
    [orderBtn setTitle:TBL(@"Order of sections") forState:UIControlStateNormal];
    [orderBtn setTitleColor:[TBTheme primaryText] forState:UIControlStateNormal];
    orderBtn.titleLabel.font = [UIFont systemFontOfSize:17];
    orderBtn.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
    orderBtn.contentEdgeInsets = UIEdgeInsetsMake(0, 16, 0, 16);
    if (@available(iOS 13.0, *)) {
        UIImageView *chev = [[UIImageView alloc] initWithImage:
            [UIImage systemImageNamed:@"chevron.right"]];
        chev.tintColor = [UIColor tertiaryLabelColor];
        chev.frame = CGRectMake(orderBtn.frame.size.width - 28, 17, 10, 16);
        chev.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [orderBtn addSubview:chev];
    }
    [orderBtn addTarget:self action:@selector(openSectionOrder)
       forControlEvents:UIControlEventTouchUpInside];
    [scroll addSubview:orderBtn];
    y += 50 + 20;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 40)];
    title.text = TBL(@"TrollBox");
    title.textColor = [TBTheme primaryText];
    title.font = [UIFont systemFontOfSize:34 weight:UIFontWeightBold];
    [scroll addSubview:title];
    y += 44;

    NSDictionary *info = [NSBundle mainBundle].infoDictionary;
    NSString *ver = info[@"CFBundleShortVersionString"] ?: @"?";
    NSString *build = info[@"CFBundleVersion"] ?: @"?";
    UILabel *verLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 20)];
    verLabel.text = [NSString stringWithFormat:@"%@ %@ (build %@)",
                     TBL(@"About.Version"), ver, build];
    verLabel.textColor = [TBTheme secondaryText];
    verLabel.font = [UIFont systemFontOfSize:13];
    [scroll addSubview:verLabel];
    y += 30;

    UILabel *blurb = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 120)];
    blurb.text = TBL(@"TrollBox is a re-bundle of various TrollStore utilities that work on iOS 14 to 16 and that I use daily on an iPhone SE 1st-gen. Other similar tools exist; these are the ones I use and judge useful and functional. Everything runs with TrollStore alone, except the options marked \"Requires a jailbreak\" (ClearShot, Clear All in the app switcher, badge number colour). Those are tuned for roothide Dopamine (ElleKit injection) and work on iOS 15.0–18.7.1; they stay greyed out until a jailbreak is active.");
    blurb.textColor = [TBTheme secondaryText];
    blurb.font = [UIFont systemFontOfSize:14];
    blurb.numberOfLines = 0;
    [blurb sizeToFit];
    CGRect bf = blurb.frame; bf.size.width = w - 40; blurb.frame = bf;
    [scroll addSubview:blurb];
    y += blurb.frame.size.height + 20;

    // Sections included (post-2026-11-28 reorg).
    y = [self appendSection:TBL(@"Sections included")
                       body:TBL(@"• App settings — theme (Auto / Light / Dark) and language, at the top of this screen\n"
                            @"• LocSim — simplified Andromeda LocSim: spoof a fixed location (tap/long-press), favourites; see Andromeda for routes\n"
                            @"• Ad Blocking — MYbloXX mechanism, list from GitHub or served locally by TrollBox\n"
                            @"• Reclaim Memory — Clear All (frees RAM) + delete logs, caches, orphan containers iOS forgets\n"
                            @"• AppRepack — MuffinStore: add an app to your purchases, pick a version, patch an IPA\n"
                            @"• SpringBoard Tweaks — Badge Color, Don't lock; Clear All in the app switcher (jailbreak)\n"
                            @"• ResSetter — haoict's method (reverts at every reboot) + factor slider\n"
                            @"• ClearShot — unprotected screenshots / recordings (jailbreak)\n"
                            @"• Supervise — toggle IsSupervised / OrganizationName\n"
                            @"• Tweaks — dylib / bundle injection (TrollFools engine ported)\n"
                            @"• Saved WiFi — WiFiList: passwords, QR code, share\n"
                            @"• About Device — battery, CPU, RAM, storage, network, diagnostics")
                      intoScroll:scroll
                               y:y
                               w:w];

    // Credits — upstream + collaborators. One entry per source, with what
    // we took from it.
    y = [self appendSection:TBL(@"Credits & upstream sources")
                       body:@"TrollBox ports, adapts or reuses work from these projects. Thanks to their authors.\n\n"
                            @"• TrollStore (opa334) — platform-application ecosystem\n"
                            @"  github.com/opa334/TrollStore\n\n"
                            @"• TrollInstallerDark (rockylabs-dev) — TrollStore installer for iOS 15.8.x\n"
                            @"  github.com/rockylabs-dev/TrollInstallerDark\n\n"
                            @"• Andromeda / Geranium (Son3ra1n) — the LocSim screen (reused as-is, GPL-3.0), Supervise, respring, setuid(0) pattern\n"
                            @"  github.com/Son3ra1n/Andromeda\n\n"
                            @"• TrollFools (Lessica) — Tweaks injection engine (TFInjector / TFMachO / TFCodesign ports)\n"
                            @"  github.com/Lessica/TrollFools\n\n"
                            @"• ResolutionSetterSwift (haoict) — ResSetter mechanism (/var/tmp + symlink)\n"
                            @"  github.com/haoict/ResolutionSetterSwift\n\n"
                            @"• NiceBattery — About Device battery metrics + auto-refresh pattern\n\n"
                            @"• MYbloXX for iOS (pegakmupyem) — Ad Blocking mechanism + base PACs\n"
                            @"  github.com/pegakmupyem/myxxdev\n\n"
                            @"• StevenBlack/hosts — fresh blocklists merged into the PACs at build\n"
                            @"  github.com/StevenBlack/hosts\n\n"
                            @"• Muffinstore (mineek) — AppRepack mechanism\n"
                            @"  github.com/mineek/muffinstore\n\n"
                            @"• Cowabunga (leminlimez, BadgeChanger by exerhythm) — Badge Color\n"
                            @"  github.com/leminlimez/Cowabunga\n\n"
                            @"• Jaility (haxi0) — SBDontLockAfterCrash mechanism migrated into ResSetter\n\n"
                            @"• WiFiList (EthanArbuckle) — Saved WiFi (WiFiManager API, password, QR code)\n\n"
                            @"• Dopamine-roothide / roothide Bootstrap (roothide) — the jailbreak cited for jailbreak-only options\n"
                            @"  github.com/roothide/Dopamine-roothide\n\n"
                            @"• Three Finger Swipe (hxreborn) — model for ClearShot's swipe settings\n"
                            @"  github.com/hxreborn/three-finger-swipe\n\n"
                            @"• YTLite (dayanch96), BHInstagram, BHTwitter (BandarHL) — example tweak sources referenced in Tweaks\n\n"
                            @"• Apple Configurator 2 — documented path for non-TrollStore supervision (free, Mac App Store)\n\n"
                            @"• Amy While — SpringBoard respring-by-snapshot trick\n\n"
                            @"• c22dev/TrollBox — the app icon (GPL v3, re-used with attribution)\n"
                            @"  github.com/c22dev/TrollBox\n\n"
                            @"• Claude (Anthropic) — development assistance across the refactor:\n"
                            @"  large section rewrites (ResSetter, AppRepack, Reclaim Space),\n"
                            @"  TBDiagnosticsManager, Saved WiFi, README + About, bug hunting.\n"
                            @"  claude.com\n"
                      intoScroll:scroll
                               y:y
                               w:w];

    y = [self appendSection:TBL(@"License")
                       body:@"GNU General Public License v3.0.\n\n"
                            @"TrollBox is distributed under the terms of the GPLv3 to preserve "
                            @"the licensing of its upstream components (Andromeda, TrollFools, "
                            @"TrollStore are also GPL-family). See LICENSE in the repository."
                      intoScroll:scroll
                               y:y
                               w:w];

    y = [self appendSection:@"Disclaimer"
                       body:@"Provided for personal use, research and accessibility. Some features "
                            @"(screen capture of other apps' protected content, simulated locations, "
                            @"supervision toggles, binary modification) can violate third-party "
                            @"terms of service and, depending on content and jurisdiction, local law. "
                            @"Use responsibly on devices you own."
                      intoScroll:scroll
                               y:y
                               w:w];

    scroll.contentSize = CGSizeMake(w, y + 40);
}

- (CGFloat)appendSection:(NSString *)heading
                    body:(NSString *)body
              intoScroll:(UIScrollView *)scroll
                       y:(CGFloat)y
                       w:(CGFloat)w {
    UILabel *h = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 24)];
    h.text = heading;
    h.textColor = [TBTheme primaryText];
    h.font = [UIFont systemFontOfSize:18 weight:UIFontWeightBold];
    [scroll addSubview:h];
    y += 28;

    UILabel *b = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 0)];
    b.text = body;
    b.textColor = [TBTheme secondaryText];
    b.font = [UIFont systemFontOfSize:13];
    b.numberOfLines = 0;
    [b sizeToFit];
    CGRect bf = b.frame; bf.size.width = w - 40; b.frame = bf;
    [scroll addSubview:b];
    return y + b.frame.size.height + 24;
}

- (void)openSectionOrder {
    [self.navigationController pushViewController:[[TBSectionOrderViewController alloc] init]
                                        animated:YES];
}

@end
