#import "CSMainViewController.h"
#import "CSInstaller.h"
#import "CSBootstrapFeaturesViewController.h"
#import "TBProcessUtils.h"
#import <objc/runtime.h>
#import "CSRecordSettingsViewController.h"
#import "TFInjector.h"
#import "TBSpringBoardPrefs.h"
#import "TBBootstrapDetect.h"
#import "TBURLHandler.h"

@interface CSMainViewController ()
@property (strong, nonatomic) UIScrollView *scrollView;
@property (strong, nonatomic) UILabel *statusLabel;
@property (strong, nonatomic) UIButton *installBtn;
@property (strong, nonatomic) UIButton *respringBtn;
@property (strong, nonatomic) UIButton *openSettingsBtn;
@property (strong, nonatomic) UIButton *testCaptureBtn;
@property (strong, nonatomic) UIButton *nativeHookBtn;
@property (assign, nonatomic) BOOL bootstrapAvailable;
@end

@implementation CSMainViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.12 alpha:1.0];
    // Bootstrap detection drives whether the Native-gesture-bypass button
    // is grey or active. Captured once here and refreshed on every
    // viewWillAppear in case the user went off to install Bootstrap.
    self.bootstrapAvailable = [TBBootstrapDetect isInstalled];
    [self buildUI];
    [self refreshStatus];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.bootstrapAvailable = [TBBootstrapDetect isInstalled];
    [self refreshNativeHookButton];
    [self refreshStatus];
}

- (void)buildUI {
    // Wrap everything in a scroll view so the Diagnostics button fits on
    // the iPhone SE 1st-gen screen (4-inch).
    self.scrollView = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    self.scrollView.autoresizingMask = UIViewAutoresizingFlexibleWidth |
                                       UIViewAutoresizingFlexibleHeight;
    self.scrollView.alwaysBounceVertical = YES;
    [self.view addSubview:self.scrollView];

    CGFloat w = self.view.bounds.size.width;
    CGFloat y = 70;

    UILabel *title = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 44)];
    title.text = @"ClearShot";
    title.textColor = [UIColor whiteColor];
    title.font = [UIFont systemFontOfSize:34 weight:UIFontWeightBold];
    [self.scrollView addSubview:title];
    y += 50;

    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 80)];
    sub.text = @"Control Center screenshot that bypasses the FLAG_SECURE / "
               @"protected-content filter used by banking, auth and messenger apps.";
    sub.textColor = [UIColor lightGrayColor];
    sub.font = [UIFont systemFontOfSize:14];
    sub.numberOfLines = 0;
    [self.scrollView addSubview:sub];
    y += 90;

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(20, y, w - 40, 110)];
    card.backgroundColor = [UIColor colorWithWhite:0.15 alpha:1.0];
    card.layer.cornerRadius = 14;
    [self.scrollView addSubview:card];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, card.bounds.size.width - 28, 90)];
    self.statusLabel.textColor = [UIColor whiteColor];
    self.statusLabel.font = [UIFont systemFontOfSize:14];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    [card addSubview:self.statusLabel];
    y += 124;

    self.installBtn = [self makeButton:@"1 · Install Control Center module"
                                     y:y
                                 color:[UIColor systemBlueColor]
                                action:@selector(didTapInstall)];
    y += 62;

    self.respringBtn = [self makeButton:@"2 · Respring now"
                                      y:y
                                  color:[UIColor systemOrangeColor]
                                 action:@selector(didTapRespring)];
    y += 62;

    self.openSettingsBtn = [self makeButton:@"3 · Open Control Center settings"
                                          y:y
                                      color:[UIColor colorWithWhite:0.22 alpha:1.0]
                                     action:@selector(didTapOpenSettings)];
    y += 62;

    self.testCaptureBtn = [self makeButton:@"Test · Capture current screen"
                                         y:y
                                     color:[UIColor colorWithWhite:0.18 alpha:1.0]
                                    action:@selector(didTapTestCapture)];
    y += 62;

    // Bootstrap features submenu — pushes to CSBootstrapFeaturesViewController
    // where CC module installs, SpringBoard hook, swipe gesture params and
    // record settings all live. Grisé (via the destination VC's own gating)
    // when Bootstrap isn't detected.
    [self makeButton:@"Bootstrap features…"
                   y:y
               color:[UIColor colorWithRed:0.18 green:0.14 blue:0.28 alpha:1.0]
              action:@selector(didTapBootstrapFeatures)];
    y += 62;

    [self makeButton:@"Record settings…"
                   y:y
               color:[UIColor colorWithWhite:0.18 alpha:1.0]
              action:@selector(didTapRecordSettings)];
    y += 62;

    self.nativeHookBtn = [self makeButton:@"Native gesture bypass (via Tweaks)"
                   y:y
               color:[UIColor colorWithRed:0.18 green:0.14 blue:0.28 alpha:1.0]
              action:@selector(didTapNativeHook)];
    [self refreshNativeHookButton];
    y += 72;

    // Three persistent toggles that gate ClearShot behaviors. Wired
    // to NSUserDefaults keys that TBURLHandler and the hook dylib
    // consult at runtime.
    [self appendToggleRow:@"Bypass forbidden screenshot (Power+Home)"
                       key:@"TBCSBypassPowerHome"
                         y:&y
                         w:w];
    [self appendToggleRow:@"Back Tap double-tap capture"
                       key:@"TBCSBackTapCaptureEnabled"
                         y:&y
                         w:w];
    [self appendToggleRow:@"Bypass forbidden content on Back Tap"
                       key:@"TBCSBackTapBypass"
                         y:&y
                         w:w];
    y += 8;

    // Back Tap bridge card. Tells the user how to wire up double-tap
    // for the capture flow (trollbox://capture) and triple-tap for killall
    // (trollbox://killall), since Shortcuts isn't available from the
    // Accessibility Shortcut dialog on 15.8.8 (user confirmed).
    UILabel *backTapTitle = [[UILabel alloc] initWithFrame:
                              CGRectMake(20, y, w - 40, 22)];
    backTapTitle.text = @"Back Tap bridge";
    backTapTitle.textColor = [UIColor whiteColor];
    backTapTitle.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
    [self.scrollView addSubview:backTapTitle];
    y += 26;

    UILabel *backTapBody = [[UILabel alloc] initWithFrame:
                             CGRectMake(20, y, w - 40, 110)];
    backTapBody.text = @"Settings → Accessibility → Touch → Back Tap:\n"
                       @"  • Double Tap → Open URL — trollbox://capture\n"
                       @"  • Triple Tap → Open URL — trollbox://killall\n"
                       @"iOS launches TrollBox with the URL in launch options; "
                       @"CARenderServer reads the display buffer before our "
                       @"launch screen takes over, saves the frame to Photos "
                       @"and suspends. FLAG_SECURE-protected content comes "
                       @"through.";
    backTapBody.textColor = [UIColor lightGrayColor];
    backTapBody.font = [UIFont systemFontOfSize:12];
    backTapBody.numberOfLines = 0;
    [self.scrollView addSubview:backTapBody];
    y += 110;

    // Don't-lock-after-respring mirror. ClearShot's "Install Control Center
    // module" triggers a respring; same toggle lives in ResSetter, Badge
    // Color and SpringBoard Tweaks. TBSpringBoardPrefs keeps them in sync.
    UILabel *dlLabel = [[UILabel alloc] initWithFrame:
                         CGRectMake(20, y, w - 40 - 60, 32)];
    dlLabel.text = @"Don't lock after respring";
    dlLabel.textColor = [UIColor whiteColor];
    dlLabel.font = [UIFont systemFontOfSize:14];
    [self.scrollView addSubview:dlLabel];

    UISwitch *dlSwitch = [[UISwitch alloc] initWithFrame:
                           CGRectMake(w - 20 - 50, y, 50, 32)];
    dlSwitch.on = [TBSpringBoardPrefs dontLockActive];
    [dlSwitch addTarget:self action:@selector(didToggleDontLock:)
         forControlEvents:UIControlEventValueChanged];
    [self.scrollView addSubview:dlSwitch];
    y += 42;

    UILabel *footer = [[UILabel alloc] initWithFrame:CGRectMake(20, y, w - 40, 160)];
    footer.text = @"After step 1 + 2, open Settings → Control Center and add "
                  @"'ClearShot' and 'ClearShot Record' to your included "
                  @"controls. Swipe into Control Center from any app and tap "
                  @"the tile to capture or start a video.\n\n"
                  @"Native gesture bypass injects libClearShotHook.dylib into "
                  @"SpringBoard via the Tweaks engine, so Power + Home "
                  @"screenshots bypass FLAG_SECURE system-wide. ⚠ Before "
                  @"updating iOS, uninject the hook via Tweaks → SpringBoard.\n\n"
                  @"Full diagnostics for every section live in About Device "
                  @"→ Diagnostics.";
    footer.textColor = [UIColor grayColor];
    footer.font = [UIFont systemFontOfSize:12];
    footer.numberOfLines = 0;
    [self.scrollView addSubview:footer];
    y += 90;

    self.scrollView.contentSize = CGSizeMake(w, y);
}

// Renders one `Label   [switch]` row at *y, persists state in NSUserDefaults,
// advances *y to the row below. Other code reads the key via
// [NSUserDefaults standardUserDefaults] boolForKey:…] at runtime.
- (void)appendToggleRow:(NSString *)label
                     key:(NSString *)defaultsKey
                       y:(CGFloat *)yRef
                       w:(CGFloat)w {
    CGFloat y = *yRef;
    UILabel *lbl = [[UILabel alloc] initWithFrame:
                      CGRectMake(20, y, w - 40 - 60, 36)];
    lbl.text = label;
    lbl.textColor = [UIColor whiteColor];
    lbl.font = [UIFont systemFontOfSize:14];
    lbl.numberOfLines = 2;
    [self.scrollView addSubview:lbl];

    UISwitch *sw = [[UISwitch alloc] initWithFrame:
                      CGRectMake(w - 20 - 50, y + 2, 50, 32)];
    sw.on = [[NSUserDefaults standardUserDefaults] boolForKey:defaultsKey];
    objc_setAssociatedObject(sw, "tbDefaultsKey", defaultsKey, OBJC_ASSOCIATION_RETAIN);
    [sw addTarget:self action:@selector(didToggleCSSwitch:)
       forControlEvents:UIControlEventValueChanged];
    [self.scrollView addSubview:sw];
    *yRef = y + 42;
}

- (void)didToggleCSSwitch:(UISwitch *)sw {
    NSString *key = objc_getAssociatedObject(sw, "tbDefaultsKey");
    if (key.length) {
        [[NSUserDefaults standardUserDefaults] setBool:sw.on forKey:key];
        [[NSUserDefaults standardUserDefaults] synchronize];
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
    [self.scrollView addSubview:b];
    return b;
}

#pragma mark - Status

- (void)refreshStatus {
    BOOL cap = [CSInstaller isModuleInstalled];
    BOOL rec = [CSInstaller isRecordModuleInstalled];
    if (cap && rec) {
        self.statusLabel.text = @"✅ Capture + Record modules installed in\n/Library/ControlCenter/Bundles/\n\nIf they don't appear in Settings yet, respring.";
        self.statusLabel.textColor = [UIColor systemGreenColor];
    } else if (cap) {
        self.statusLabel.text = @"✅ Capture module installed.\n⚠️ Record module missing — tap step 1 again.";
        self.statusLabel.textColor = [UIColor systemYellowColor];
    } else {
        self.statusLabel.text = @"⚠️ Modules not installed yet.\n\nTap step 1 to copy ClearShotModule + ClearShotRecordModule to the system Control Center directory.";
        self.statusLabel.textColor = [UIColor systemOrangeColor];
    }
}

#pragma mark - Actions

- (void)didTapInstall {
    NSError *err = nil;
    BOOL ok = [CSInstaller installModuleReturningError:&err];
    if (ok) {
        [self alert:@"Installed"
            message:@"Module copied to /Library/ControlCenter/Bundles/.\n\nNow respring (step 2)."];
    } else {
        // Verbose error — the user can screenshot the whole thing.
        [self longMessageSheet:@"Install failed"
                       message:(err.localizedDescription ?: @"unknown")];
    }
    [self refreshStatus];
}

- (void)didTapRespring {
    [self alert:@"Respring"
         message:@"SpringBoard will be restarted. Your screen will go black for ~3 s."
    confirmTitle:@"Respring"
   confirmHandler:^{
        [CSInstaller respring];
    }];
}

- (void)didTapOpenSettings {
    NSURL *u = [NSURL URLWithString:@"App-Prefs:root=ControlCenter"];
    if ([[UIApplication sharedApplication] canOpenURL:u]) {
        [[UIApplication sharedApplication] openURL:u options:@{} completionHandler:nil];
    } else {
        [[UIApplication sharedApplication] openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString]
                                           options:@{}
                                 completionHandler:nil];
    }
}

- (void)didTapTestCapture {
    NSString *path = nil;
    UIImage *shot = [CSInstaller captureCurrentScreenReportingPath:&path];
    if (!shot) {
        [self longMessageSheet:@"Capture failed"
                       message:[NSString stringWithFormat:
                                @"No capture method produced an image.\n\n%@\n\n"
                                @"If this persists, tap Diagnostics for details.",
                                path ?: @"(no path)"]];
        return;
    }
    [CSInstaller saveImageToPhotos:shot completion:^(BOOL ok, NSError *err) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *title = ok ? @"Saved" : @"Save failed";
            NSString *msg;
            if (ok) {
                msg = [NSString stringWithFormat:
                       @"Screenshot saved to your Photos library.\n\nPath used:\n%@",
                       path];
            } else {
                msg = [NSString stringWithFormat:
                       @"Photos save error: %@\n\nCapture path used:\n%@",
                       err.localizedDescription ?: @"unknown", path];
            }
            [self longMessageSheet:title message:msg];
        });
    }];
}

- (void)didTapRecordSettings {
    CSRecordSettingsViewController *vc = [[CSRecordSettingsViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)didTapBootstrapFeatures {
    CSBootstrapFeaturesViewController *vc = [[CSBootstrapFeaturesViewController alloc] init];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)didToggleDontLock:(UISwitch *)sw {
    NSError *err = nil;
    if (![TBSpringBoardPrefs setDontLockActive:sw.on error:&err]) {
        sw.on = !sw.on;
        [self alert:@"Write failed" message:err.localizedDescription ?: @"unknown"];
    }
}

// 2.0.7 — Native-gesture-bypass button state. Bootstrap-only on 15.8.8:
// without roothide the TFInjector call to SpringBoard will fail because
// the sealed system volume blocks writing to the cache the injector
// stages dylibs through. We grey the button out and swap its title to
// hint at the requirement, instead of letting it fail silently.
- (void)refreshNativeHookButton {
    if (!self.nativeHookBtn) return;
    if (self.bootstrapAvailable) {
        [self.nativeHookBtn setTitle:@"Native gesture bypass (via Tweaks)"
                            forState:UIControlStateNormal];
        self.nativeHookBtn.enabled = YES;
        self.nativeHookBtn.alpha = 1.0;
        self.nativeHookBtn.backgroundColor =
            [UIColor colorWithRed:0.18 green:0.14 blue:0.28 alpha:1.0];
    } else {
        [self.nativeHookBtn setTitle:
            @"Native bypass — requires Bootstrap" forState:UIControlStateNormal];
        self.nativeHookBtn.enabled = NO;
        self.nativeHookBtn.alpha = 0.5;
        self.nativeHookBtn.backgroundColor =
            [UIColor colorWithWhite:0.22 alpha:1.0];
    }
}

- (void)didTapNativeHook {
    // Belt-and-braces: viewWillAppear already greys the button out, but
    // if the state slipped we catch it here too.
    if (!self.bootstrapAvailable) {
        [self longMessageSheet:@"Bootstrap required"
                       message:[TBBootstrapDetect requirementMessage]];
        return;
    }

    // The hook dylib lives in our bundle as libClearShotHook.dylib. We
    // hand it off to TFInjector targeting SpringBoard. The user gets a
    // status alert with what happened.
    //
    // No fileExistsAtPath: pre-check here — Filza confirmed the dylib
    // IS in the bundle but NSFileManager was returning NO on SE1 /
    // 15.8.8. TFInjector resolves the path itself; we surface the exact
    // path in the error message if inject fails.
    NSString *src = [[[NSBundle mainBundle] bundlePath]
                      stringByAppendingPathComponent:@"libClearShotHook.dylib"];

    UIAlertController *ac = [UIAlertController
                              alertControllerWithTitle:@"Native gesture bypass"
                              message:@"Inject libClearShotHook.dylib into SpringBoard?\n\n"
                                      @"Every subsequent Power + Home screenshot will "
                                      @"bypass FLAG_SECURE system-wide. A respring "
                                      @"happens right after.\n\n"
                                      @"⚠ Install Ad Blocking's \"Block iOS updates\" "
                                      @"first to keep the hook safe through future iOS "
                                      @"software update prompts."
                              preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                           style:UIAlertActionStyleCancel handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:@"Inject + respring"
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction *a) {
        NSError *err = nil;
        NSString *leaf = [TFInjector injectDylibAtPath:src
                                             intoAppID:@"com.apple.springboard"
                                                 error:&err];
        if (!leaf) {
            NSString *msg = [NSString stringWithFormat:@"%@\n\nPath tried:\n%@",
                             err.localizedDescription ?: @"unknown", src];
            [self longMessageSheet:@"Inject failed" message:msg];
            return;
        }
        [TBProcessUtils forceRespring];
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

#pragma mark - Helpers

- (void)alert:(NSString *)title message:(NSString *)msg {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:ac animated:YES completion:nil];
}

- (void)alert:(NSString *)title
       message:(NSString *)msg
  confirmTitle:(NSString *)confirmTitle
confirmHandler:(void (^)(void))handler {
    UIAlertController *ac = [UIAlertController alertControllerWithTitle:title
                                                                message:msg
                                                         preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"Cancel"
                                           style:UIAlertActionStyleCancel
                                         handler:nil]];
    [ac addAction:[UIAlertAction actionWithTitle:confirmTitle
                                           style:UIAlertActionStyleDestructive
                                         handler:^(UIAlertAction * _Nonnull action) {
        if (handler) handler();
    }]];
    [self presentViewController:ac animated:YES completion:nil];
}

// For diagnostics / install errors: a full-height modal with the message in
// a scrollable UITextView so even long reports are readable (UIAlertController
// truncates long bodies on small screens).
- (void)longMessageSheet:(NSString *)title message:(NSString *)msg {
    UIViewController *vc = [[UIViewController alloc] init];
    vc.view.backgroundColor = [UIColor colorWithRed:0.08 green:0.08 blue:0.12 alpha:1.0];

    UILabel *header = [[UILabel alloc] init];
    header.text = title;
    header.textColor = [UIColor whiteColor];
    header.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:header];

    UITextView *tv = [[UITextView alloc] init];
    tv.text = msg;
    tv.editable = NO;
    tv.backgroundColor = [UIColor colorWithWhite:0.1 alpha:1.0];
    tv.textColor = [UIColor whiteColor];
    tv.font = [UIFont fontWithName:@"Menlo" size:12];
    tv.layer.cornerRadius = 8;
    tv.textContainerInset = UIEdgeInsetsMake(10, 10, 10, 10);
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    [vc.view addSubview:tv];

    UIButton *copy = [UIButton buttonWithType:UIButtonTypeSystem];
    [copy setTitle:@"Copy" forState:UIControlStateNormal];
    [copy setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    copy.backgroundColor = [UIColor systemBlueColor];
    copy.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    copy.layer.cornerRadius = 10;
    copy.translatesAutoresizingMaskIntoConstraints = NO;
    [copy addTarget:self action:@selector(copyFromTextView:) forControlEvents:UIControlEventTouchUpInside];
    copy.accessibilityValue = msg;    // stash the text for the action handler
    [vc.view addSubview:copy];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"Close" forState:UIControlStateNormal];
    [close setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    close.backgroundColor = [UIColor colorWithWhite:0.25 alpha:1.0];
    close.titleLabel.font = [UIFont systemFontOfSize:16 weight:UIFontWeightSemibold];
    close.layer.cornerRadius = 10;
    close.translatesAutoresizingMaskIntoConstraints = NO;
    [close addTarget:self action:@selector(dismissSheet:) forControlEvents:UIControlEventTouchUpInside];
    [vc.view addSubview:close];

    UILayoutGuide *g = vc.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor      constraintEqualToAnchor:g.topAnchor constant:20],
        [header.leadingAnchor  constraintEqualToAnchor:g.leadingAnchor constant:20],
        [header.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],

        [tv.topAnchor      constraintEqualToAnchor:header.bottomAnchor constant:16],
        [tv.leadingAnchor  constraintEqualToAnchor:g.leadingAnchor constant:16],
        [tv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [tv.bottomAnchor   constraintEqualToAnchor:copy.topAnchor constant:-12],

        [copy.leadingAnchor  constraintEqualToAnchor:g.leadingAnchor constant:16],
        [copy.trailingAnchor constraintEqualToAnchor:close.leadingAnchor constant:-12],
        [copy.heightAnchor   constraintEqualToConstant:48],
        [copy.widthAnchor    constraintEqualToAnchor:close.widthAnchor],

        [close.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [close.heightAnchor   constraintEqualToConstant:48],
        [close.bottomAnchor   constraintEqualToAnchor:g.bottomAnchor constant:-16],
    ]];

    vc.modalPresentationStyle = UIModalPresentationFullScreen;
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)copyFromTextView:(UIButton *)sender {
    NSString *txt = sender.accessibilityValue;
    if (txt) [UIPasteboard generalPasteboard].string = txt;
    // Flash button to confirm.
    UIColor *orig = sender.backgroundColor;
    [UIView animateWithDuration:0.1 animations:^{
        sender.backgroundColor = [UIColor systemGreenColor];
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.3 delay:0.2 options:0 animations:^{
            sender.backgroundColor = orig;
        } completion:nil];
    }];
}

- (void)dismissSheet:(UIButton *)sender {
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
