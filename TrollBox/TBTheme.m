#import "TBTheme.h"

NSString * const TBThemeDidChangeNotification = @"TBThemeDidChangeNotification";

static NSString * const kTBThemeModeKey = @"TBThemeMode";

@implementation TBTheme

+ (TBThemeMode)currentMode {
    NSNumber *n = [[NSUserDefaults standardUserDefaults] objectForKey:kTBThemeModeKey];
    if (!n) return TBThemeDark;   // 2.0.6-and-prior default
    TBThemeMode m = (TBThemeMode)n.integerValue;
    if (m < TBThemeAuto || m > TBThemeDark) return TBThemeDark;
    return m;
}

+ (void)setMode:(TBThemeMode)mode {
    [[NSUserDefaults standardUserDefaults] setInteger:mode forKey:kTBThemeModeKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [[NSNotificationCenter defaultCenter]
        postNotificationName:TBThemeDidChangeNotification object:nil];
}

+ (BOOL)isDark {
    TBThemeMode m = [self currentMode];
    if (m == TBThemeLight) return NO;
    if (m == TBThemeDark)  return YES;
    // Auto — follow the trait collection of the key window.
    if (@available(iOS 13.0, *)) {
        UIWindow *w = nil;
        for (UIWindow *candidate in [UIApplication sharedApplication].windows) {
            if (candidate.isKeyWindow) { w = candidate; break; }
        }
        if (!w) w = [UIApplication sharedApplication].windows.firstObject;
        if (w.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark) return YES;
        return NO;
    }
    return YES;
}

+ (UIColor *)background {
    return [self isDark]
        ? [UIColor colorWithRed:0.08 green:0.08 blue:0.12 alpha:1.0]
        : [UIColor colorWithRed:0.96 green:0.96 blue:0.98 alpha:1.0];
}
+ (UIColor *)cellBackground {
    return [self isDark]
        ? [UIColor colorWithWhite:0.14 alpha:1.0]
        : [UIColor whiteColor];
}
+ (UIColor *)primaryText {
    return [self isDark] ? [UIColor whiteColor] : [UIColor blackColor];
}
+ (UIColor *)secondaryText {
    return [self isDark] ? [UIColor lightGrayColor]
                          : [UIColor colorWithWhite:0.35 alpha:1.0];
}
+ (UIColor *)tint {
    return [UIColor systemBlueColor];
}
+ (UIColor *)border {
    return [self isDark]
        ? [UIColor colorWithWhite:0.25 alpha:1.0]
        : [UIColor colorWithWhite:0.80 alpha:1.0];
}

+ (void)applyToViewController:(UIViewController *)vc {
    vc.view.backgroundColor = [self background];
    if (@available(iOS 13.0, *)) {
        vc.overrideUserInterfaceStyle = [self isDark]
            ? UIUserInterfaceStyleDark : UIUserInterfaceStyleLight;
    } else {
        // iOS 12 (ios12 build) has no dark mode: style the bars by hand.
        UINavigationBar *bar = vc.navigationController.navigationBar;
        if (bar) {
            bar.barStyle = [self isDark] ? UIBarStyleBlack : UIBarStyleDefault;
            bar.titleTextAttributes = @{ NSForegroundColorAttributeName: [self primaryText] };
            bar.largeTitleTextAttributes = @{ NSForegroundColorAttributeName: [self primaryText] };
        }
    }
}
+ (void)applyToTableCell:(UITableViewCell *)cell {
    cell.backgroundColor = [self cellBackground];
    cell.textLabel.textColor = [self primaryText];
    cell.detailTextLabel.textColor = [self secondaryText];
}

@end
