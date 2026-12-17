#import "TBCompat.h"
#import "TBTheme.h"
#import "TBL10n.h"
#import <objc/runtime.h>

#pragma mark - Runtime shims (only where the API is missing)

// +[UIImage systemImageNamed:] on iOS 12: SF Symbols don't exist, so the
// ios12 build ships PNG templates under TrollBox.app/SFCompat/<name>.png
// (Material Design Icons, Apache-2.0 — see Resources/SFCompat/README.md).
// Template rendering keeps the callers' tintColor working.
static UIImage *TBCompatSystemImageNamed(id self, SEL _cmd, NSString *name) {
    if (!name.length) return nil;
    static NSCache *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSCache new]; });
    UIImage *img = [cache objectForKey:name];
    if (img) return img;
    NSString *path = [[[NSBundle mainBundle] bundlePath]
        stringByAppendingPathComponent:[NSString stringWithFormat:@"SFCompat/%@.png", name]];
    img = [UIImage imageWithContentsOfFile:path];
    if (!img) return nil;
    // PNGs are 96 px for a 32 pt box (@3x).
    img = [UIImage imageWithCGImage:img.CGImage scale:3.0 orientation:UIImageOrientationUp];
    img = [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    [cache setObject:img forKey:name];
    return img;
}

static UIColor *TBCompatBrown(id self, SEL _cmd) { return [UIColor colorWithRed:0.635 green:0.518 blue:0.369 alpha:1]; }
static UIColor *TBCompatMint(id self, SEL _cmd)  { return [UIColor colorWithRed:0.000 green:0.780 blue:0.745 alpha:1]; }
static UIColor *TBCompatCyan(id self, SEL _cmd)  { return [UIColor colorWithRed:0.196 green:0.678 blue:0.902 alpha:1]; }
static UIColor *TBCompatIndigo(id self, SEL _cmd) { return [UIColor colorWithRed:0.345 green:0.337 blue:0.839 alpha:1]; }

static void TBAddClassMethodIfMissing(Class cls, SEL sel, IMP imp, const char *types) {
    Class meta = object_getClass(cls);
    if (class_respondsToSelector(meta, sel)) return;
    class_addMethod(meta, sel, imp, types);
}

__attribute__((constructor)) static void TBCompatInstall(void) {
    // Before iOS 13, ALWAYS install ours: iOS 12's UIKit already answers
    // +systemImageNamed: privately (returning nil), so an "if missing" check
    // skipped the shim and the app had no icons at all (tested on iOS 12.5.8).
    if (![[NSProcessInfo processInfo] isOperatingSystemAtLeastVersion:
          (NSOperatingSystemVersion){13, 0, 0}]) {
        class_replaceMethod(object_getClass([UIImage class]), @selector(systemImageNamed:),
                            (IMP)TBCompatSystemImageNamed, "@@:@");
    }
    TBAddClassMethodIfMissing([UIColor class], @selector(systemBrownColor), (IMP)TBCompatBrown, "@@:");
    TBAddClassMethodIfMissing([UIColor class], @selector(systemMintColor),  (IMP)TBCompatMint,  "@@:");
    TBAddClassMethodIfMissing([UIColor class], @selector(systemCyanColor),  (IMP)TBCompatCyan,  "@@:");
    TBAddClassMethodIfMissing([UIColor class], @selector(systemIndigoColor), (IMP)TBCompatIndigo, "@@:");
}

#pragma mark - TBLegacyColorPicker

@interface TBLegacyColorPicker ()
@property (strong, nonatomic) UIColor *initial;
@property (strong, nonatomic) NSArray<UISlider *> *sliders;
@property (strong, nonatomic) NSArray<UILabel *> *values;
@property (strong, nonatomic) UIView *preview;
@end

@implementation TBLegacyColorPicker

- (instancetype)initWithColor:(UIColor *)initial {
    if ((self = [super init])) _initial = initial ?: [UIColor redColor];
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [TBTheme applyToViewController:self];
    self.title = TBL(@"Colour");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done)];

    CGFloat r = 1, g = 0, b = 0, a = 1;
    if (![self.initial getRed:&r green:&g blue:&b alpha:&a]) {
        CGFloat w = 0;
        if ([self.initial getWhite:&w alpha:&a]) { r = g = b = w; }
    }

    CGFloat W = self.view.bounds.size.width;
    self.preview = [[UIView alloc] initWithFrame:CGRectMake((W - 120) / 2, 110, 120, 120)];
    self.preview.layer.cornerRadius = 60;
    self.preview.layer.borderWidth = 1;
    self.preview.layer.borderColor = [TBTheme border].CGColor;
    self.preview.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [self.view addSubview:self.preview];

    NSArray *names = @[ @"R", @"G", @"B" ];
    NSArray *tints = @[ [UIColor systemRedColor], [UIColor systemGreenColor], [UIColor systemBlueColor] ];
    CGFloat init[3] = { r, g, b };
    NSMutableArray *sl = [NSMutableArray array], *vl = [NSMutableArray array];
    for (int i = 0; i < 3; i++) {
        CGFloat y = 270 + i * 56;
        UILabel *n = [[UILabel alloc] initWithFrame:CGRectMake(20, y, 24, 30)];
        n.text = names[i]; n.textColor = [TBTheme primaryText];
        n.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
        [self.view addSubview:n];
        UISlider *s = [[UISlider alloc] initWithFrame:CGRectMake(50, y, W - 50 - 70, 30)];
        s.minimumValue = 0; s.maximumValue = 255;
        s.value = (float)lround(init[i] * 255);
        s.minimumTrackTintColor = tints[i];
        s.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [s addTarget:self action:@selector(changed) forControlEvents:UIControlEventValueChanged];
        [self.view addSubview:s];
        UILabel *v = [[UILabel alloc] initWithFrame:CGRectMake(W - 62, y, 46, 30)];
        v.textAlignment = NSTextAlignmentRight;
        v.textColor = [TBTheme secondaryText];
        v.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
        v.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
        [self.view addSubview:v];
        [sl addObject:s]; [vl addObject:v];
    }
    self.sliders = sl; self.values = vl;
    [self changed];
}

- (UIColor *)currentColor {
    return [UIColor colorWithRed:lroundf(self.sliders[0].value) / 255.0
                           green:lroundf(self.sliders[1].value) / 255.0
                            blue:lroundf(self.sliders[2].value) / 255.0
                           alpha:1];
}

- (void)changed {
    for (int i = 0; i < 3; i++)
        self.values[i].text = [NSString stringWithFormat:@"%ld", lroundf(self.sliders[i].value)];
    self.preview.backgroundColor = [self currentColor];
}

- (void)cancel { [self dismissViewControllerAnimated:YES completion:nil]; }

- (void)done {
    UIColor *c = [self currentColor];
    void (^cb)(UIColor *) = self.onPick;
    [self dismissViewControllerAnimated:YES completion:^{ if (cb) cb(c); }];
}

@end
