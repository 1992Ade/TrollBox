#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Card shown at the top of jailbreak-only sections (ClearShot,
// SpringBoard Tweaks → Jailbreak): "Requires a jailbreak" + live status.
// Green when a jailbreak is active, orange when installed but inactive
// (after a reboot), red when none is detected.
@interface TBJailbreakBanner : UIView
// Builds a banner sized for `width`; height is computed from content.
+ (instancetype)bannerWithWidth:(CGFloat)width;
@end

NS_ASSUME_NONNULL_END
