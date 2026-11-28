#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// 2.0.7 — pushed to the top of About. The About screen embeds this VC's
// view at the head of its own layout, so the first thing the user sees
// on About is the theme picker (Auto / Light / Dark) and the language
// picker (8 languages). Opening it as its own screen also works — the
// Home grid can route to it directly if needed.
@interface TBAppSettingsViewController : UITableViewController
@end

NS_ASSUME_NONNULL_END
