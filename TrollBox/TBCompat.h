// ============================================================================
// TBCompat — iOS 12 compatibility layer (branch ios12).
//
// The ios12 build (Makefile: -DTB_LEGACY=1, deployment target 12.0) runs on
// jailbroken iOS 12 devices, installed through AppSync Unified. This file
// keeps the rest of the code base untouched where possible:
//
//   • TBInsetGroupedStyle() — UITableViewStyleInsetGrouped is iOS 13+;
//     iOS 12 gets UITableViewStyleGrouped.
//   • +load shims (TBCompat.m), only installed when the API is missing:
//       +[UIImage systemImageNamed:]   → bundled PNG templates (SFCompat/)
//       +[UIColor systemBrownColor] / systemMintColor / systemCyanColor
//   • TBLegacyColorPicker — RGB sliders replacing UIColorPickerViewController
//     (iOS 14+) for Badge Color.
// ============================================================================
#import <UIKit/UIKit.h>

#ifndef TB_LEGACY
#define TB_LEGACY 0
#endif

static inline UITableViewStyle TBInsetGroupedStyle(void) {
    if (@available(iOS 13.0, *)) return UITableViewStyleInsetGrouped;
    return UITableViewStyleGrouped;
}

// Minimal colour picker for iOS 12/13: three sliders + preview + Done.
@interface TBLegacyColorPicker : UIViewController
@property (copy, nonatomic) void (^onPick)(UIColor *color);
- (instancetype)initWithColor:(UIColor *)initial;
@end
