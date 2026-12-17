#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 2.0.7 — TBTheme centralises light / dark / auto across every screen.
// Before this, each view controller hard-coded a dark palette
// (background 0.08/0.08/0.12, cells 0.14 white, label white, detail
// lightGray). TBTheme reads a single NSUserDefaults key and returns
// the colour set for the currently-active mode, so a screen can ask
// [TBTheme background] and get the right one.
//
// Modes:
//   TBThemeAuto   — follows UITraitCollection.userInterfaceStyle
//   TBThemeLight  — forces light palette regardless of iOS setting
//   TBThemeDark   — forces dark palette (default on 2.0.6 and prior)
//
// A view controller opts in by calling -[TBTheme applyToViewController:]
// from viewDidLoad and -[TBTheme applyToTableCell:] inside
// cellForRowAtIndexPath:. It can read individual colours directly too.
//
// Theme changes post TBThemeDidChangeNotification; opened VCs observe
// and re-apply.
typedef NS_ENUM(NSInteger, TBThemeMode) {
    TBThemeAuto  = 0,
    TBThemeLight = 1,
    TBThemeDark  = 2,
};

extern NSString * const TBThemeDidChangeNotification;

@interface TBTheme : NSObject

+ (TBThemeMode)currentMode;
+ (void)setMode:(TBThemeMode)mode;

// Resolved against currentMode (and, for Auto, the trait collection
// of the key window — if there isn't one yet, falls back to Dark).
+ (BOOL)isDark;

// Palette. Each one is one allocation per call; fine for setup time.
+ (UIColor *)background;        // view background
+ (UIColor *)cellBackground;    // table cell background
+ (UIColor *)primaryText;       // UILabel.textColor
+ (UIColor *)secondaryText;     // UILabel.textColor for subtitles
+ (UIColor *)tint;              // accent
+ (UIColor *)border;            // subtle divider

// Sugar.
+ (void)applyToViewController:(UIViewController *)vc;
+ (void)applyToTableCell:(UITableViewCell *)cell;

// systemMintColor / systemCyanColor are iOS 15+: calling them on iOS 14
// throws (unrecognized selector) — these return the same colours there.
+ (UIColor *)mint;
+ (UIColor *)cyan;

@end

NS_ASSUME_NONNULL_END
